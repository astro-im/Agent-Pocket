import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import '../domain/im_relay_port.dart';

export '../domain/im_relay_port.dart';

part '../infrastructure/im/im_sdk_native_types.dart';
part '../infrastructure/im/im_sdk_bindings.dart';
part '../infrastructure/im/im_sdk_auth_ops.dart';
part '../infrastructure/im/im_sdk_messaging_ops.dart';
part '../infrastructure/im/im_sdk_media_ops.dart';
part '../infrastructure/im/im_sdk_presence_ops.dart';

abstract class _ImSdkBase {
  final _ImSdkBindings _b = _ImSdkBindings();
  Pointer<Void> _client = nullptr;

  String _takeStr(Pointer<Utf8> ptr) {
    if (ptr == nullptr) return '';
    try {
      final bytes = ptr.cast<Uint8>();
      int len = 0;
      while (bytes[len] != 0) {
        len++;
      }
      return len == 0
          ? ''
          : utf8.decode(bytes.asTypedList(len), allowMalformed: true);
    } finally {
      _b.freeBuf(ptr.cast());
    }
  }

  void _cancelNativeId(int id) {
    if (_client == nullptr || id == 0) return;
    _b.cancelNativeId(_client, id);
  }

  /// Runs a native `_OpCbNative` call guarded by a C bridge generation slot so
  /// isolate teardown or timeout cancellation never hits a closed [NativeCallable].
  Future<void> _runGuardedOp({
    required String opName,
    required Duration timeout,
    required int Function(
      Pointer<NativeFunction<_OpCbNative>> trampoline,
      Pointer<Void> slot,
    ) start,
    bool throwOnZeroId = true,
    bool swallowTimeout = false,
    bool ignoreErrorCode = false,
  }) async {
    if (_client == nullptr) {
      if (throwOnZeroId) throw StateError('$opName: client not initialized');
      return;
    }
    final completer = Completer<void>();
    late final NativeCallable<_OpCbNative> cb;
    cb = NativeCallable<_OpCbNative>.listener((
      int reqId,
      int code,
      Pointer<Utf8> msg,
      Pointer<Uint8> payload,
      int len,
      Pointer<Void> _,
    ) {
      final errText = _takeStr(msg);
      if (payload != nullptr) _b.freeBuf(payload.cast());
      scheduleMicrotask(cb.close);
      if (completer.isCompleted) return;
      if (code == 0 || ignoreErrorCode) {
        completer.complete();
      } else {
        completer.completeError(StateError('$opName failed ($code): $errText'));
      }
    });
    final slot = _b.allocCbSlot(cb.nativeFunction.cast());
    final id = start(_b.opTrampoline, slot);
    if (id == 0) {
      _b.freeCbSlot(slot);
      scheduleMicrotask(cb.close);
      if (throwOnZeroId) {
        throw StateError('$opName returned 0');
      }
      return;
    }
    try {
      await completer.future.timeout(timeout);
    } on TimeoutException {
      _b.freeCbSlot(slot);
      _cancelNativeId(id);
      scheduleMicrotask(cb.close);
      if (!swallowTimeout) rethrow;
    }
  }
}

class ImSdkFfi extends _ImSdkBase
    with _ImSdkAuthOps, _ImSdkMessagingOps, _ImSdkMediaOps, _ImSdkPresenceOps
    implements ImRelaySdk, SystemNetworkAwareRelay, OfflineCustomPullRelay {
  NativeCallable<_CustomMsgCbNative>? _customCallable;
  NativeCallable<_ConnWatchCbNative>? _connWatchCallable;
  NativeCallable<_PresenceCbNative>? _presenceCallable;
  final _customController = StreamController<CustomMessageEvent>.broadcast();
  final _connController = StreamController<ConnectionSnapshot>.broadcast();
  final _presenceController = StreamController<ContactPresenceEvent>.broadcast();

  @override
  Stream<CustomMessageEvent> get customMessages => _customController.stream;

  @override
  Stream<ConnectionSnapshot> get connectionSnapshots => _connController.stream;

  @override
  Stream<ContactPresenceEvent> get presenceEvents => _presenceController.stream;

  @override
  String sdkVersion() {
    final buf = calloc<Uint8>(32).cast<Utf8>();
    try {
      return _b.clientVersion(buf, 32) == 0 ? buf.toDartString() : 'unknown';
    } finally {
      calloc.free(buf);
    }
  }

  static String _readFixedCString(Array<Uint8> arr, int maxLen) {
    final bytes = <int>[];
    for (int i = 0; i < maxLen; i++) {
      final b = arr[i];
      if (b == 0) break;
      bytes.add(b);
    }
    if (bytes.isEmpty) return '';
    return utf8.decode(bytes, allowMalformed: true);
  }

  static ConnectionSnapshot _decodeSnapshot(ImSdkConnectionSnapshot s) {
    return ConnectionSnapshot(
      availability: SdkAvailability.fromCode(s.availability),
      transport: s.transport,
      phase: s.phase,
      sessionState: s.sessionState,
      reconnectActive: s.reconnectActive != 0,
      reconnectAttempt: s.reconnectAttempt,
      nextRetryAtMs: s.nextRetryAtMs,
      lastDisconnect: s.lastDisconnect,
      userId: _readFixedCString(s.userId, 32),
    );
  }

  @override
  Future<void> initialize({
    required String storageDir,
    required String appId,
    required String clientSecret,
    required String navUrl,
  }) async {
    final logDir = Directory('${Directory(storageDir).parent.path}/logs');
    try {
      await logDir.create(recursive: true);
      final logPathPtr = '${logDir.path}/relay.log'.toNativeUtf8();
      try {
        _b.installSdkFileLog(logPathPtr, 512 * 1024);
      } finally {
        calloc.free(logPathPtr);
      }
    } catch (_) {}
    // Keep INFO level so [ensure]/[nav]/[KEEPALIVE] timings land in the bounded
    // 512 KB rotating relay.log even on release builds (filtered in native sink).
    _b.setLogLevel(1);
    final dirPtr = storageDir.toNativeUtf8();
    final envPtr = 'prod'.toNativeUtf8();
    final navTypePtr = 'http'.toNativeUtf8();
    final appIdPtr = appId.toNativeUtf8();
    final secretPtr = clientSecret.toNativeUtf8();
    try {
      if (_b.setStorageDir(dirPtr, envPtr) != 0) {
        throw StateError('im_sdk_client_set_storage_directory failed');
      }
      _b.clearNavSources();
      final urls = navUrl
          .split(',')
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();
      if (urls.isEmpty) {
        throw StateError('im_sdk_client_add_nav_source failed: empty navUrl');
      }
      for (var i = 0; i < urls.length; i++) {
        final uPtr = urls[i].toNativeUtf8();
        try {
          if (_b.addNavSource(navTypePtr, uPtr, i) != 0) {
            throw StateError('im_sdk_client_add_nav_source failed: ${urls[i]}');
          }
        } finally {
          calloc.free(uPtr);
        }
      }
      if (_b.init(appIdPtr, secretPtr) != 0) {
        throw StateError('im_sdk_client_init failed');
      }
    } finally {
      calloc.free(dirPtr);
      calloc.free(envPtr);
      calloc.free(navTypePtr);
      calloc.free(appIdPtr);
      calloc.free(secretPtr);
    }

    // Releases any orphan C++ client from a previous FlutterEngine in the same OS process.
    _client = _b.createClient();
    if (_client == nullptr) {
      throw StateError('agent_pocket_create_client returned null');
    }

    _connWatchCallable?.close();
    _connWatchCallable = NativeCallable<_ConnWatchCbNative>.listener(
      (Pointer<ImSdkConnectionSnapshot> snapPtr, Pointer<Void> _) {
        if (snapPtr == nullptr) return;
        try {
          if (!_connController.isClosed) {
            _connController.add(_decodeSnapshot(snapPtr.ref));
          }
        } finally {
          _b.freeConnSnapshot(snapPtr);
        }
      },
    );
    final outWatch = calloc<Pointer<Void>>();
    try {
      _b.watchConnection(_client, _connWatchCallable!.nativeFunction, outWatch);
    } finally {
      calloc.free(outWatch);
    }

    _customCallable?.close();
    _customCallable = NativeCallable<_CustomMsgCbNative>.listener(
      (Pointer<ImSdkCustomMessageEvent> evPtr, Pointer<Void> _) {
        if (evPtr == nullptr) return;
        try {
          final ev = evPtr.ref;
          final msgId = _takeStr(ev.messageId);
          final convId = _takeStr(ev.conversationId);
          final nonce = _takeStr(ev.clientNonce);
          final sender = _takeStr(ev.senderUserId);
          final target = _takeStr(ev.targetId);
          final data = _takeStr(ev.customData);
          _takeStr(ev.ext);
          if (!_customController.isClosed) {
            _customController.add(CustomMessageEvent(
              messageId: msgId,
              conversationId: convId,
              clientNonce: nonce,
              senderUserId: sender,
              targetId: target,
              direction: ev.direction,
              customData: data,
              serverSeq: ev.serverSeq,
              createdAtMs: ev.createdAtMs,
              isPersistent: ev.isPersistent != 0,
            ));
          }
        } finally {
          _b.freeCustomEvent(evPtr);
        }
      },
    );

    final outListen = calloc<Pointer<Void>>();
    try {
      if (_b.listenCustom(_client, _customCallable!.nativeFunction, outListen) != 0) {
        throw StateError('agent_pocket_listen_custom_messages failed');
      }
    } finally {
      calloc.free(outListen);
    }

    _presenceCallable?.close();
    _presenceCallable = NativeCallable<_PresenceCbNative>.listener(
      (Pointer<ImSdkContactPresenceEvent> evPtr, Pointer<Void> _) {
        if (evPtr == nullptr) return;
        try {
          final uid = _takeStr(evPtr.ref.userId);
          final online = evPtr.ref.isOnline != 0;
          if (uid.isNotEmpty && !_presenceController.isClosed) {
            _presenceController.add(ContactPresenceEvent(userId: uid, isOnline: online));
          }
        } finally {
          _b.freePresenceEvent(evPtr);
        }
      },
    );
    final outPresence = calloc<Pointer<Void>>();
    try {
      _b.listenPresence(_client, _presenceCallable!.nativeFunction, outPresence);
    } finally {
      calloc.free(outPresence);
    }
  }

  @override
  Future<void> openUserDb(String userId) async {
    if (_client == nullptr || userId.isEmpty) return;
    final uidPtr = userId.toNativeUtf8();
    try {
      await _runGuardedOp(
        opName: 'openUserDb',
        timeout: const Duration(seconds: 5),
        throwOnZeroId: false,
        swallowTimeout: true,
        ignoreErrorCode: true,
        start: (tramp, slot) => _b.openUserDb(_client, uidPtr, nullptr, tramp, slot),
      );
    } finally {
      calloc.free(uidPtr);
    }
  }

  @override
  String loggedInUser() {
    if (_client == nullptr) return '';
    final buf = calloc<Uint8>(64).cast<Utf8>();
    try {
      return _b.loggedInUser(_client, buf, 64) == 0 ? buf.toDartString() : '';
    } finally {
      calloc.free(buf);
    }
  }

  @override
  Future<void> connect() => _runGuardedOp(
        opName: 'connect',
        timeout: const Duration(seconds: 20),
        start: (tramp, slot) => _b.connect(_client, 15000, tramp, slot),
      );

  @override
  Future<EnsureConnectionOutcome> ensureConnection({
    int reason = 0,
    int timeoutMs = 12000,
  }) async {
    if (_client == nullptr) return EnsureConnectionOutcome.failed;
    final completer = Completer<EnsureConnectionOutcome>();
    late final NativeCallable<_EnsureConnCbNative> cb;
    cb = NativeCallable<_EnsureConnCbNative>.listener((
      int opId,
      int outcome,
      Pointer<ImSdkConnectionSnapshot> snapPtr,
      Pointer<Void> errPtr,
      Pointer<Void> _,
    ) {
      if (snapPtr != nullptr) {
        if (!_connController.isClosed) {
          _connController.add(_decodeSnapshot(snapPtr.ref));
        }
        _b.freeBuf(snapPtr.cast());
      }
      if (errPtr != nullptr) {
        _b.freeBuf(errPtr);
      }
      scheduleMicrotask(cb.close);
      if (!completer.isCompleted) {
        completer.complete(EnsureConnectionOutcome.fromCode(outcome));
      }
    });
    final slot = _b.allocCbSlot(cb.nativeFunction.cast());
    final opId =
        _b.ensureConnection(_client, reason, timeoutMs, _b.ensureConnTrampoline, slot);
    final waitDur = opId == 0
        ? const Duration(milliseconds: 500)
        : Duration(milliseconds: timeoutMs + 3000);
    return completer.future.timeout(
      waitDur,
      onTimeout: () {
        _b.freeCbSlot(slot);
        _cancelNativeId(opId);
        scheduleMicrotask(cb.close);
        return opId == 0 ? EnsureConnectionOutcome.failed : EnsureConnectionOutcome.timeout;
      },
    );
  }

  @override
  void setSystemNetworkAvailable(bool available) {
    if (_client == nullptr) return;
    _b.setSystemNetworkAvailable(_client, available ? 1 : 0);
  }

  @override
  void appendRelayLog(String line) {
    if (line.isEmpty) return;
    final ptr = line.toNativeUtf8();
    try {
      _b.appendRelayLog(ptr);
    } finally {
      calloc.free(ptr);
    }
  }

  @override
  Future<void> disconnect() async {
    if (_client == nullptr) return;
    try {
      await _runGuardedOp(
        opName: 'disconnect',
        timeout: const Duration(seconds: 5),
        throwOnZeroId: false,
        swallowTimeout: true,
        ignoreErrorCode: true,
        start: (tramp, slot) => _b.disconnect(_client, tramp, slot),
      );
    } catch (_) {}
  }

  static String randomAlphaNum(int len) {
    const chars = 'abcdefghijklmnopqrstuvwxyz0123456789';
    final r = Random.secure();
    return List.generate(len, (_) => chars[r.nextInt(chars.length)]).join();
  }

  @override
  void dispose() {
    if (_client != nullptr) {
      _b.releaseClient(_client);
      _client = nullptr;
    }
    _connWatchCallable?.close();
    _connWatchCallable = null;
    _customCallable?.close();
    _customCallable = null;
    _presenceCallable?.close();
    _presenceCallable = null;
    _connController.close();
    _customController.close();
    _presenceController.close();
  }
}
