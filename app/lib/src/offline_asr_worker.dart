import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa_onnx;

/// Dedicated background Isolate that owns [sherpa_onnx.OfflineRecognizer] so
/// model loading and periodic/final decoding never block the Flutter UI thread.
class OfflineAsrWorker {
  Isolate? _isolate;
  ReceivePort? _mainPort;
  SendPort? _workerSendPort;
  Future<void>? _spawnFuture;

  int _nextReqId = 1;
  final Map<int, Completer<Map<String, Object?>>> _pending =
      <int, Completer<Map<String, Object?>>>{};

  bool get isSpawned => _workerSendPort != null;

  Future<void> _ensureSpawned() async {
    if (_workerSendPort != null) return;
    if (_spawnFuture != null) return _spawnFuture!;

    final completer = Completer<void>();
    _spawnFuture = completer.future;

    try {
      final mainPort = ReceivePort();
      final readyCompleter = Completer<SendPort>();

      mainPort.listen((dynamic message) {
        if (message is SendPort) {
          if (!readyCompleter.isCompleted) {
            readyCompleter.complete(message);
          }
          return;
        }
        if (message is Map) {
          final id = message['id'] as int?;
          if (id != null) {
            final pending = _pending.remove(id);
            pending?.complete(message.cast<String, Object?>());
          }
        }
      }, onDone: _handleWorkerClosed);

      final isolate = await Isolate.spawn<SendPort>(
        _asrWorkerEntry,
        mainPort.sendPort,
        debugName: 'offline-asr-worker',
      );
      _isolate = isolate;
      _mainPort = mainPort;
      _workerSendPort = await readyCompleter.future;
      completer.complete();
    } catch (e, st) {
      _handleWorkerClosed();
      completer.completeError(e, st);
    } finally {
      _spawnFuture = null;
    }
  }

  void _handleWorkerClosed() {
    _workerSendPort = null;
    _isolate = null;
    try {
      _mainPort?.close();
    } catch (_) {}
    _mainPort = null;
    final pending = _pending.values.toList();
    _pending.clear();
    for (final c in pending) {
      if (!c.isCompleted) {
        c.complete(const <String, Object?>{
          'ok': false,
          'error': '语音识别后台线程已退出',
        });
      }
    }
  }

  Future<Map<String, Object?>> _request(Map<String, Object?> payload) async {
    await _ensureSpawned();
    final port = _workerSendPort;
    if (port == null) {
      return const <String, Object?>{'ok': false, 'error': '语音识别后台线程未就绪'};
    }
    final id = _nextReqId++;
    final completer = Completer<Map<String, Object?>>();
    _pending[id] = completer;
    port.send(<String, Object?>{...payload, 'id': id});
    return completer.future;
  }

  /// Loads SenseVoice-Small int8 model inside the worker isolate (idempotent).
  Future<({bool ok, String? error})> initModel({
    required String modelPath,
    required String tokensPath,
    required int sampleRate,
  }) async {
    final res = await _request(<String, Object?>{
      'cmd': 'init',
      'modelPath': modelPath,
      'tokensPath': tokensPath,
      'sampleRate': sampleRate,
    });
    return (
      ok: res['ok'] == true,
      error: res['error'] as String?,
    );
  }

  /// Decodes a PCM Float32 snapshot inside the worker isolate.
  Future<({bool ok, String text, String? error})> decode(
    Float32List samples, {
    required int sampleRate,
  }) async {
    final transferable = TransferableTypedData.fromList(<TypedData>[samples]);
    final res = await _request(<String, Object?>{
      'cmd': 'decode',
      'pcm': transferable,
      'sampleRate': sampleRate,
    });
    return (
      ok: res['ok'] == true,
      text: (res['text'] as String?) ?? '',
      error: res['error'] as String?,
    );
  }

  void dispose() {
    try {
      _workerSendPort?.send(const <String, Object?>{'cmd': 'dispose'});
    } catch (_) {}
    try {
      _isolate?.kill(priority: Isolate.immediate);
    } catch (_) {}
    _handleWorkerClosed();
  }
}

void _asrWorkerEntry(SendPort mainPort) {
  final workerPort = ReceivePort();
  mainPort.send(workerPort.sendPort);

  bool bindingsInited = false;
  sherpa_onnx.OfflineRecognizer? recognizer;

  workerPort.listen((dynamic raw) {
    if (raw is! Map) return;
    final cmd = raw['cmd'] as String?;
    final id = raw['id'] as int?;

    if (cmd == 'dispose') {
      try {
        recognizer?.free();
      } catch (_) {}
      recognizer = null;
      workerPort.close();
      return;
    }

    if (cmd == 'init') {
      try {
        if (recognizer == null) {
          if (!bindingsInited) {
            sherpa_onnx.initBindings();
            bindingsInited = true;
          }
          final modelPath = raw['modelPath'] as String;
          final tokensPath = raw['tokensPath'] as String;
          final sampleRate = raw['sampleRate'] as int;

          final config = sherpa_onnx.OfflineRecognizerConfig(
            feat: sherpa_onnx.FeatureConfig(
              sampleRate: sampleRate,
              featureDim: 80,
            ),
            model: sherpa_onnx.OfflineModelConfig(
              senseVoice: sherpa_onnx.OfflineSenseVoiceModelConfig(
                model: modelPath,
                language: 'auto',
                useInverseTextNormalization: true,
              ),
              tokens: tokensPath,
              numThreads: 2,
              debug: false,
              provider: 'cpu',
            ),
          );
          recognizer = sherpa_onnx.OfflineRecognizer(config);
        }
        mainPort.send(<String, Object?>{'id': id, 'ok': true});
      } catch (e) {
        mainPort.send(<String, Object?>{
          'id': id,
          'ok': false,
          'error': 'SenseVoice 模型加载失败（$e）',
        });
      }
      return;
    }

    if (cmd == 'decode') {
      final rec = recognizer;
      if (rec == null) {
        mainPort.send(<String, Object?>{
          'id': id,
          'ok': false,
          'error': '离线语音模型尚未初始化',
        });
        return;
      }

      sherpa_onnx.OfflineStream? stream;
      try {
        final transferable = raw['pcm'] as TransferableTypedData;
        final sampleRate = raw['sampleRate'] as int;
        final samples = transferable.materialize().asFloat32List();
        stream = rec.createStream();
        stream.acceptWaveform(samples: samples, sampleRate: sampleRate);
        rec.decode(stream);
        final rawText = rec.getResult(stream).text;
        final cleaned = rawText.replaceAll(RegExp(r'<\|[^|]*\|>'), '').trim();
        mainPort.send(<String, Object?>{
          'id': id,
          'ok': true,
          'text': cleaned,
        });
      } catch (e) {
        mainPort.send(<String, Object?>{
          'id': id,
          'ok': false,
          'error': '语音识别失败（$e）',
        });
      } finally {
        try {
          stream?.free();
        } catch (_) {}
      }
    }
  });
}
