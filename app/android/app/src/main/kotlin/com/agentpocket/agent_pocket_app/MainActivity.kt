package com.agentpocket.agent_pocket_app

import android.content.Context
import android.media.AudioAttributes
import android.media.SoundPool
import android.os.Build
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import io.flutter.FlutterInjector
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var soundPool: SoundPool? = null
    private val loadedSounds = HashMap<String, Int>()
    private val readySoundIds = HashSet<Int>()
    private val pendingPlayIds = HashSet<Int>()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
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

    override fun onDestroy() {
        soundPool?.release()
        soundPool = null
        loadedSounds.clear()
        readySoundIds.clear()
        pendingPlayIds.clear()
        super.onDestroy()
    }
}
