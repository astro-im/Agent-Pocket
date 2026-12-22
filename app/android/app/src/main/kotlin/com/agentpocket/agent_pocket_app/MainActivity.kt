package com.agentpocket.agent_pocket_app

import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.media.SoundPool
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.FlutterInjector
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import java.security.MessageDigest

class MainActivity : FlutterActivity() {
    companion object {
        init {
            try {
                System.loadLibrary("agent_pocket_bridge")
            } catch (_: Throwable) {
            }
        }

        @JvmStatic
        private external fun nativeNotifyEngineCreated(): Int

        @JvmStatic
        private external fun nativeReleaseImClientForEpoch(epoch: Int)
    }

    private var activityEpoch: Int = 0
    private var soundPool: SoundPool? = null
    private val loadedSounds = HashMap<String, Int>()
    private val readySoundIds = HashSet<Int>()
    private val pendingPlayIds = HashSet<Int>()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        try {
            activityEpoch = nativeNotifyEngineCreated()
        } catch (_: Throwable) {
        }
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.agentpocket/feedback"
        ).setMethodCallHandler { call, result ->
            if (call.method != "trigger") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val sound = call.argument<Boolean>("sound") ?: false
            val haptic = call.argument<Boolean>("haptic") ?: false
            val kind = call.argument<String>("kind") ?: "done"
            val asset = call.argument<String>("asset") ?: "assets/sounds/agent_done.wav"

            if (haptic) {
                triggerHaptic(kind)
            }
            if (sound) {
                playAssetSound(asset)
            }
            result.success(null)
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.agentpocket/updater"
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "getAppVersion" -> {
                    try {
                        val pInfo = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                            packageManager.getPackageInfo(
                                packageName,
                                PackageManager.PackageInfoFlags.of(0)
                            )
                        } else {
                            @Suppress("DEPRECATION")
                            packageManager.getPackageInfo(packageName, 0)
                        }
                        val buildNum = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                            pInfo.longVersionCode
                        } else {
                            @Suppress("DEPRECATION")
                            pInfo.versionCode.toLong()
                        }
                        result.success(
                            mapOf(
                                "version" to (pInfo.versionName ?: "0.0.0"),
                                "build" to buildNum
                            )
                        )
                    } catch (e: Exception) {
                        result.error("VERSION_ERR", e.message, null)
                    }
                }
                "sha256File" -> {
                    val path = call.argument<String>("path")
                    if (path.isNullOrEmpty()) {
                        result.error("ARG_ERR", "path is required", null)
                        return@setMethodCallHandler
                    }
                    Thread {
                        try {
                            val digest = MessageDigest.getInstance("SHA-256")
                            FileInputStream(File(path)).use { fis ->
                                val buf = ByteArray(64 * 1024)
                                var read = fis.read(buf)
                                while (read > 0) {
                                    digest.update(buf, 0, read)
                                    read = fis.read(buf)
                                }
                            }
                            val hex = digest.digest().joinToString("") { "%02x".format(it) }
                            Handler(Looper.getMainLooper()).post { result.success(hex) }
                        } catch (e: Exception) {
                            Handler(Looper.getMainLooper()).post {
                                result.error("HASH_ERR", e.message, null)
                            }
                        }
                    }.start()
                }
                "canRequestPackageInstalls" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        result.success(packageManager.canRequestPackageInstalls())
                    } else {
                        result.success(true)
                    }
                }
                "openInstallPermissionSettings" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        val intent = Intent(
                            Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                            Uri.parse("package:$packageName")
                        ).apply {
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        startActivity(intent)
                    }
                    result.success(null)
                }
                "installApk" -> {
                    val path = call.argument<String>("path")
                    if (path.isNullOrEmpty()) {
                        result.error("ARG_ERR", "path is required", null)
                        return@setMethodCallHandler
                    }
                    try {
                        val file = File(path)
                        if (!file.exists()) {
                            result.error("FILE_NOT_FOUND", "APK not found: $path", null)
                            return@setMethodCallHandler
                        }
                        val uri = FileProvider.getUriForFile(
                            this,
                            "$packageName.fileprovider",
                            file
                        )
                        val intent = Intent(Intent.ACTION_VIEW).apply {
                            setDataAndType(uri, "application/vnd.android.package-archive")
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        startActivity(intent)
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("INSTALL_ERR", e.message, null)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun ensureSoundPool(): SoundPool {
        soundPool?.let { return it }
        val attrs = AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_NOTIFICATION_EVENT)
            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
            .build()
        val pool = SoundPool.Builder()
            .setMaxStreams(2)
            .setAudioAttributes(attrs)
            .build()
        pool.setOnLoadCompleteListener { sp, sampleId, status ->
            if (status == 0) {
                readySoundIds.add(sampleId)
                if (pendingPlayIds.remove(sampleId)) {
                    sp.play(sampleId, 0.85f, 0.85f, 1, 0, 1.0f)
                }
            } else {
                pendingPlayIds.remove(sampleId)
            }
        }
        soundPool = pool
        return pool
    }

    private fun playAssetSound(asset: String) {
        try {
            val pool = ensureSoundPool()
            val existingId = loadedSounds[asset]
            if (existingId != null) {
                if (readySoundIds.contains(existingId)) {
                    pool.play(existingId, 0.85f, 0.85f, 1, 0, 1.0f)
                } else {
                    pendingPlayIds.add(existingId)
                }
                return
            }
            val lookupPath = FlutterInjector.instance().flutterLoader().getLookupKeyForAsset(asset)
            val afd = assets.openFd(lookupPath)
            val soundId = pool.load(afd, 1)
            afd.close()
            if (soundId > 0) {
                loadedSounds[asset] = soundId
                pendingPlayIds.add(soundId)
            }
        } catch (_: Exception) {
            // Ignore audio playback failures so messaging never breaks.
        }
    }

    @Suppress("DEPRECATION")
    private fun triggerHaptic(kind: String) {
        try {
            val vibrator: Vibrator? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                val vm = getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as? VibratorManager
                vm?.defaultVibrator
            } else {
                getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
            }
            if (vibrator == null || !vibrator.hasVibrator()) return

            val timings = if (kind == "question") {
                longArrayOf(0L, 28L, 80L, 38L)
            } else {
                longArrayOf(0L, 34L, 66L, 54L)
            }
            val amplitudes = if (kind == "question") {
                intArrayOf(0, 160, 0, 210)
            } else {
                intArrayOf(0, 180, 0, 255)
            }

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val effect = if (vibrator.hasAmplitudeControl()) {
                    VibrationEffect.createWaveform(timings, amplitudes, -1)
                } else {
                    VibrationEffect.createWaveform(timings, -1)
                }
                vibrator.vibrate(effect)
            } else {
                vibrator.vibrate(timings, -1)
            }
        } catch (_: Exception) {
            // Ignore vibration failures on devices without haptic hardware.
        }
    }

    override fun popSystemNavigator(): Boolean {
        // Keep the FlutterEngine and IM connection alive in background on root back press,
        // matching standard mobile IM behavior instead of destroying the Activity.
        if (moveTaskToBack(true)) {
            return true
        }
        return super.popSystemNavigator()
    }

    override fun onDestroy() {
        // Release the C++ IM client ONLY if it still belongs to this Activity's epoch
        // (prevents an overlapping old Activity's onDestroy from killing a newly created engine).
        if (activityEpoch != 0) {
            try {
                nativeReleaseImClientForEpoch(activityEpoch)
            } catch (_: Throwable) {
            }
        }
        soundPool?.release()
        soundPool = null
        loadedSounds.clear()
        readySoundIds.clear()
        pendingPlayIds.clear()
        super.onDestroy()
    }
}
