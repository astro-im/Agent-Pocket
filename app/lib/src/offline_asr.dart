import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import 'offline_asr_worker.dart';

/// Offline high-accuracy Chinese/English ASR engine backed by sherpa-onnx
/// SenseVoice-Small (int8, ~239 MB, downloaded on first use).
class OfflineAsrEngine {
  OfflineAsrEngine._();
  static final OfflineAsrEngine instance = OfflineAsrEngine._();

  static const int _sampleRate = 16000;
  static const int _maxSamples = _sampleRate * 60; // 60s safety cap
  static const int _minPartialSamples = 6400; // 0.40s before first partial
  static const int _minPartialDelta = 4000; // 0.25s new audio per partial pass
  static const Duration _partialPollInterval = Duration(milliseconds: 450);
  static const String _modelFileName = 'model.int8.onnx';
  static const String _tokensFileName = 'tokens.txt';
  static const int _minModelBytes = 100 * 1024 * 1024; // sanity check (>100MB)
  static const int _minTokensBytes = 10 * 1024;

  static const List<String> _mirrorBases = [
    'https://hf-mirror.com/csukuangfj/sherpa-onnx-sense-voice-zh-en-ja-ko-yue-2024-07-17/resolve/main',
    'https://huggingface.co/csukuangfj/sherpa-onnx-sense-voice-zh-en-ja-ko-yue-2024-07-17/resolve/main',
  ];

  final AudioRecorder _recorder = AudioRecorder();
  final OfflineAsrWorker _worker = OfflineAsrWorker();
  StreamSubscription<Uint8List>? _audioSub;

  Future<bool>? _initFuture;
  bool _modelLoaded = false;
  bool _listening = false;
  String? _lastError;

  final List<Float32List> _chunks = <Float32List>[];
  int _totalSamples = 0;

  // Incremental live-preview state
  int _sessionId = 0;
  Timer? _partialTimer;
  bool _partialDecoding = false;
  int _lastDecodedSamples = 0;
  String _lastPartialText = '';
  void Function(String text)? _onPartialResult;

  bool _downloading = false;
  bool _downloadCancelled = false;
  bool _legacyMigrated = false;
  HttpClient? _activeHttpClient;

  String? get lastError => _lastError;
  bool get isReady => _modelLoaded && _worker.isSpawned;
  bool get isListening => _listening;
  bool get isDownloading => _downloading;

  Future<Directory> _modelDir() async {
    final docsDir = await getApplicationDocumentsDirectory();
    final dir = Directory('${docsDir.path}/agent_pocket_asr/sense-voice');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    if (!_legacyMigrated) {
      _legacyMigrated = true;
      await _migrateLegacyModelIfNeeded(dir);
    }
    return dir;
  }

  /// Migrates any previously downloaded model or `.part` resume file from the
  /// legacy `Application Support/asr/sense-voice` directory into persistent
  /// `Documents/agent_pocket_asr/sense-voice` so app updates never lose weights.
  Future<void> _migrateLegacyModelIfNeeded(Directory targetDir) async {
    try {
      final supportDir = await getApplicationSupportDirectory();
      final legacyDir = Directory('${supportDir.path}/asr/sense-voice');
      if (!await legacyDir.exists()) return;
      for (final name in <String>[
        _modelFileName,
        '$_modelFileName.part',
        _tokensFileName,
        '$_tokensFileName.part',
      ]) {
        final src = File('${legacyDir.path}/$name');
        final dst = File('${targetDir.path}/$name');
        if (await src.exists() && !await dst.exists()) {
          try {
            await src.rename(dst.path);
          } catch (_) {
            await src.copy(dst.path);
            await src.delete();
          }
        }
      }
    } catch (_) {
      // Non-fatal: keep using targetDir cleanly.
    }
  }

  /// Returns true if SenseVoice int8 weights and tokens are already stored locally.
  Future<bool> isModelDownloaded() async {
    try {
      final dir = await _modelDir();
      final modelFile = File('${dir.path}/$_modelFileName');
      final tokensFile = File('${dir.path}/$_tokensFileName');
      if (!await modelFile.exists() || !await tokensFile.exists()) {
        return false;
      }
      final mLen = await modelFile.length();
      final tLen = await tokensFile.length();
      return mLen >= _minModelBytes && tLen >= _minTokensBytes;
    } catch (_) {
      return false;
    }
  }

  /// Cancels an active model download; keeps `.part` file for future resume.
  void cancelDownload() {
    _downloadCancelled = true;
    try {
      _activeHttpClient?.close(force: true);
    } catch (_) {}
    _activeHttpClient = null;
  }

  /// Downloads SenseVoice-Small (int8) with HTTP Range resume and mirror fallback.
  Future<bool> downloadModel({
    void Function(double progress, String status)? onProgress,
  }) async {
    if (await isModelDownloaded()) {
      onProgress?.call(1.0, '模型已就绪');
      return true;
    }
    if (_downloading) return false;
    _downloading = true;
    _downloadCancelled = false;
    _lastError = null;

    try {
      final dir = await _modelDir();

      onProgress?.call(0.01, '正在下载词表 (tokens.txt)…');
      final tokensOk = await _downloadFileWithMirrors(
        fileName: _tokensFileName,
        destPath: '${dir.path}/$_tokensFileName',
        minBytes: _minTokensBytes,
        onBytes: (_, __) {},
      );
      if (!tokensOk) {
        if (_downloadCancelled) {
          _lastError = '已取消下载';
        }
        return false;
      }

      onProgress?.call(0.02, '正在连接镜像下载语音模型…');
      final modelOk = await _downloadFileWithMirrors(
        fileName: _modelFileName,
        destPath: '${dir.path}/$_modelFileName',
        minBytes: _minModelBytes,
        onBytes: (received, total) {
          final mbGot = received / (1024 * 1024);
          if (total > 0) {
            final mbTotal = total / (1024 * 1024);
            final p = (received / total).clamp(0.02, 0.99);
            onProgress?.call(
              p,
              '已下载 ${mbGot.toStringAsFixed(1)} / ${mbTotal.toStringAsFixed(1)} MB (${(p * 100).toStringAsFixed(0)}%)',
            );
          } else {
            onProgress?.call(0.1, '已下载 ${mbGot.toStringAsFixed(1)} MB…');
          }
        },
      );
      if (!modelOk) {
        if (_downloadCancelled) {
          _lastError = '已取消下载（已保留断点，下次可续传）';
        }
        return false;
      }

      onProgress?.call(1.0, '下载完成，正在加载模型…');
      return true;
    } finally {
      _downloading = false;
      _activeHttpClient = null;
    }
  }

  Future<bool> _downloadFileWithMirrors({
    required String fileName,
    required String destPath,
    required int minBytes,
    required void Function(int received, int total) onBytes,
  }) async {
    final destFile = File(destPath);
    if (await destFile.exists() && await destFile.length() >= minBytes) {
      return true;
    }

    String? lastErr;
    for (final base in _mirrorBases) {
      if (_downloadCancelled) return false;
      final url = '$base/$fileName';
      try {
        final ok = await _downloadSingleFile(
          url: url,
          destFile: destFile,
          minBytes: minBytes,
          onBytes: onBytes,
        );
        if (ok) return true;
      } catch (e) {
        lastErr = e.toString();
      }
    }
    _lastError = '下载失败：${lastErr ?? '网络异常，请重试'}';
    return false;
  }

  Future<bool> _downloadSingleFile({
    required String url,
    required File destFile,
    required int minBytes,
    required void Function(int received, int total) onBytes,
  }) async {
    final partFile = File('${destFile.path}.part');
    int existingBytes = 0;
    if (await partFile.exists()) {
      existingBytes = await partFile.length();
    }

    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20)
      ..idleTimeout = const Duration(seconds: 30);
    _activeHttpClient = client;

    try {
      Uri currentUri = Uri.parse(url);
      HttpClientResponse? response;

      // Follow up to 6 redirects manually so Range header is preserved cleanly.
      for (int hop = 0; hop < 6; hop++) {
        if (_downloadCancelled) return false;
        final req = await client.getUrl(currentUri);
        req.followRedirects = false;
        req.headers.set(HttpHeaders.userAgentHeader, 'Agent-Pocket/1.0');
        if (existingBytes > 0) {
          req.headers.set(HttpHeaders.rangeHeader, 'bytes=$existingBytes-');
        }
        final res = await req.close();
        if (res.statusCode == HttpStatus.movedTemporarily ||
            res.statusCode == HttpStatus.movedPermanently ||
            res.statusCode == HttpStatus.seeOther ||
            res.statusCode == HttpStatus.temporaryRedirect ||
            res.statusCode == HttpStatus.permanentRedirect) {
          final loc = res.headers.value(HttpHeaders.locationHeader);
          await res.drain<void>();
          if (loc == null || loc.isEmpty) {
            throw HttpException('Empty redirect location');
          }
          currentUri = currentUri.resolve(loc);
          continue;
        }
        response = res;
        break;
      }

      if (response == null) {
        throw HttpException('Too many redirects');
      }

      int received = 0;
      int total = -1;
      FileMode mode = FileMode.write;

      if (response.statusCode == HttpStatus.partialContent) {
        mode = FileMode.append;
        received = existingBytes;
        final contentRange = response.headers.value(HttpHeaders.contentRangeHeader);
        if (contentRange != null && contentRange.contains('/')) {
          final parsed = int.tryParse(contentRange.split('/').last.trim());
          if (parsed != null && parsed > 0) total = parsed;
        }
        if (total <= 0 && response.contentLength > 0) {
          total = existingBytes + response.contentLength;
        }
      } else if (response.statusCode == HttpStatus.ok) {
        mode = FileMode.write;
        received = 0;
        total = response.contentLength;
      } else if (response.statusCode == HttpStatus.requestedRangeNotSatisfiable &&
          existingBytes >= minBytes) {
        await response.drain<void>();
        await partFile.rename(destFile.path);
        return true;
      } else {
        await response.drain<void>();
        throw HttpException('HTTP ${response.statusCode}');
      }

      final sink = partFile.openWrite(mode: mode);
      int lastReported = 0;
      try {
        await for (final chunk in response) {
          if (_downloadCancelled) {
            await sink.flush();
            await sink.close();
            return false;
          }
          sink.add(chunk);
          received += chunk.length;
          if (received - lastReported >= 256 * 1024 ||
              (total > 0 && received >= total)) {
            lastReported = received;
            onBytes(received, total);
          }
        }
        await sink.flush();
      } finally {
        await sink.close();
      }

      final finalLen = await partFile.length();
      if (finalLen < minBytes) {
        throw HttpException('Incomplete file ($finalLen bytes)');
      }
      if (await destFile.exists()) {
        await destFile.delete();
      }
      await partFile.rename(destFile.path);
      return true;
    } finally {
      client.close(force: true);
      if (identical(_activeHttpClient, client)) {
        _activeHttpClient = null;
      }
    }
  }

  /// Loads SenseVoice model into memory (if already downloaded) and checks mic permission.
  Future<bool> ensureReady({bool requestPermission = true}) async {
    _lastError = null;
    if (!await isModelDownloaded()) {
      _lastError = '尚未下载离线语音模型';
      return false;
    }
    final modelOk = await _ensureModelLoaded();
    if (!modelOk) return false;
    if (requestPermission) {
      try {
        final granted = await _recorder.hasPermission();
        if (!granted) {
          _lastError = '未授予麦克风权限';
          return false;
        }
      } catch (e) {
        _lastError = '检查麦克风权限失败（$e）';
        return false;
      }
    }
    return true;
  }

  Future<bool> _ensureModelLoaded() async {
    if (_modelLoaded && _worker.isSpawned) return true;
    if (_initFuture != null) return _initFuture!;
    final future = () async {
      try {
        final dir = await _modelDir();
        final modelPath = '${dir.path}/$_modelFileName';
        final tokensPath = '${dir.path}/$_tokensFileName';

        final res = await _worker.initModel(
          modelPath: modelPath,
          tokensPath: tokensPath,
          sampleRate: _sampleRate,
        );
        if (!res.ok) {
          _modelLoaded = false;
          _lastError = res.error ?? 'SenseVoice 模型加载失败';
          return false;
        }
        _modelLoaded = true;
        return true;
      } catch (e) {
        _modelLoaded = false;
        _lastError = 'SenseVoice 模型加载失败（$e）';
        return false;
      } finally {
        _initFuture = null;
      }
    }();
    _initFuture = future;
    return future;
  }

  /// Starts capturing 16kHz PCM audio and runs periodic background decoding
  /// via [OfflineAsrWorker] so [onPartialResult] streams live text while speaking.
  Future<bool> start({
    void Function(String text)? onPartialResult,
    void Function(double level)? onSoundLevel,
    void Function(String error)? onError,
  }) async {
    await cancel();
    final sid = ++_sessionId;
    final ok = await ensureReady(requestPermission: true);
    if (!ok || !isReady) {
      onError?.call(_lastError ?? '离线语音引擎未就绪');
      return false;
    }
    if (sid != _sessionId) return false;

    try {
      _chunks.clear();
      _totalSamples = 0;
      _lastDecodedSamples = 0;
      _lastPartialText = '';
      _partialDecoding = false;
      _onPartialResult = onPartialResult;
      _listening = true;

      const recordConfig = RecordConfig(
        encoder: AudioEncoder.pcm16bits,
        sampleRate: _sampleRate,
        numChannels: 1,
      );
      final pcmStream = await _recorder.startStream(recordConfig);
      if (sid != _sessionId || !_listening) {
        await _stopAudio();
        return false;
      }

      _audioSub = pcmStream.listen(
        (Uint8List chunk) {
          if (!_listening || sid != _sessionId || chunk.lengthInBytes < 2) return;
          final samples = _pcm16ToFloat32(chunk);
          if (samples.isEmpty) return;

          if (_totalSamples < _maxSamples) {
            _chunks.add(samples);
            _totalSamples += samples.length;
          }

          if (onSoundLevel != null) {
            onSoundLevel(_computeLevel(samples));
          }
        },
        onError: (Object err) {
          _lastError = '录音流异常（$err）';
          onError?.call(_lastError!);
        },
      );

      _partialTimer = Timer.periodic(_partialPollInterval, (_) {
        unawaited(_runPartialDecode(sid));
      });
      return true;
    } catch (e) {
      _listening = false;
      _partialTimer?.cancel();
      _partialTimer = null;
      _chunks.clear();
      _totalSamples = 0;
      _lastError = '启动录音失败（$e）';
      onError?.call(_lastError!);
      return false;
    }
  }

  Future<void> _runPartialDecode(int sid) async {
    if (!_listening || sid != _sessionId || _partialDecoding || !isReady) return;
    final sampleCount = _totalSamples;
    if (sampleCount < _minPartialSamples) return;
    if (sampleCount - _lastDecodedSamples < _minPartialDelta) return;

    final merged = _snapshotSamples(sampleCount);
    if (merged.isEmpty) return;

    _partialDecoding = true;
    try {
      final res = await _worker.decode(merged, sampleRate: _sampleRate);
      if (!_listening || sid != _sessionId) return;
      if (res.ok) {
        _lastDecodedSamples = sampleCount;
        final text = res.text;
        if (text.isNotEmpty && text != _lastPartialText) {
          _lastPartialText = text;
          _onPartialResult?.call(text);
        }
      }
    } finally {
      _partialDecoding = false;
    }
  }

  Float32List _snapshotSamples(int targetCount) {
    final count = targetCount.clamp(0, _totalSamples);
    if (count <= 0) return Float32List(0);
    final merged = Float32List(count);
    int offset = 0;
    for (final c in _chunks) {
      final remaining = count - offset;
      if (remaining <= 0) break;
      final take = c.length <= remaining ? c.length : remaining;
      merged.setRange(offset, offset + take, c);
      offset += take;
    }
    return merged;
  }

  /// Stops recording and runs final SenseVoice-Small decode in the worker isolate.
  Future<String> stop() async {
    final sid = _sessionId;
    _listening = false;
    _partialTimer?.cancel();
    _partialTimer = null;
    _onPartialResult = null;
    await _stopAudio();

    final sampleCount = _totalSamples;
    final cachedPartial = _lastPartialText;
    if (!isReady || sampleCount < 2400) {
      // Too short (< 0.15s)
      _chunks.clear();
      _totalSamples = 0;
      _lastDecodedSamples = 0;
      _lastPartialText = '';
      return cachedPartial;
    }

    // If audio hasn't grown since the last completed partial decode, reuse it instantly.
    if (sampleCount == _lastDecodedSamples &&
        cachedPartial.isNotEmpty &&
        !_partialDecoding) {
      _chunks.clear();
      _totalSamples = 0;
      _lastDecodedSamples = 0;
      _lastPartialText = '';
      return cachedPartial;
    }

    final merged = _snapshotSamples(sampleCount);
    _chunks.clear();
    _totalSamples = 0;
    _lastDecodedSamples = 0;
    _lastPartialText = '';

    final res = await _worker.decode(merged, sampleRate: _sampleRate);
    if (sid != _sessionId) return '';
    if (!res.ok) {
      _lastError = res.error ?? '语音识别失败';
      return cachedPartial;
    }
    return res.text.isNotEmpty ? res.text : cachedPartial;
  }

  /// Immediately stops recording and discards buffered audio.
  Future<void> cancel() async {
    _sessionId++;
    _listening = false;
    _partialTimer?.cancel();
    _partialTimer = null;
    _onPartialResult = null;
    _partialDecoding = false;
    _lastDecodedSamples = 0;
    _lastPartialText = '';
    await _stopAudio();
    _chunks.clear();
    _totalSamples = 0;
  }

  Future<void> _stopAudio() async {
    final sub = _audioSub;
    _audioSub = null;
    if (sub != null) {
      try {
        await sub.cancel();
      } catch (_) {}
    }
    try {
      if (await _recorder.isRecording()) {
        await _recorder.stop();
      }
    } catch (_) {}
  }

  static Float32List _pcm16ToFloat32(Uint8List bytes) {
    final usableLen = bytes.lengthInBytes & ~1;
    if (usableLen <= 0) return Float32List(0);
    final aligned = (bytes.offsetInBytes % 2 == 0)
        ? bytes
        : Uint8List.fromList(bytes);
    final int16 = Int16List.view(
      aligned.buffer,
      aligned.offsetInBytes,
      usableLen ~/ 2,
    );
    final out = Float32List(int16.length);
    for (int i = 0; i < int16.length; i++) {
      out[i] = int16[i] / 32768.0;
    }
    return out;
  }

  static double _computeLevel(Float32List samples) {
    double sumSq = 0;
    for (int i = 0; i < samples.length; i++) {
      final v = samples[i];
      sumSq += v * v;
    }
    final rms = math.sqrt(sumSq / samples.length);
    return (rms * 42.0).clamp(0.0, 10.0);
  }
}
