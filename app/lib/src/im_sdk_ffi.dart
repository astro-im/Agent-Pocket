import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:math';

import 'package:ffi/ffi.dart';

// ---- Native structs matching include/im_sdk/message.h & user.h ----

final class ImSdkHeaderEntry extends Struct {
  external Pointer<Utf8> key;
  external Pointer<Utf8> value;
}

final class ImSdkUserSettingsPatch extends Struct {
  @Uint32()
  external int structSize;
  @Int32()
  external int hasAllowAddById;
  @Int32()
  external int allowAddById;
  @Int32()
  external int hasFriendNeedVerify;
  @Int32()
  external int friendNeedVerify;
  @Int32()
  external int hasStrangerCanSeeBio;
  @Int32()
  external int strangerCanSeeBio;
  @Int32()
  external int hasWhoCanMessage;
  @Int32()
  external int whoCanMessage;
}

final class ImSdkCustomMessageEvent extends Struct {
  @Uint32()
  external int structSize;
  external Pointer<Utf8> messageId;
  external Pointer<Utf8> conversationId;
  external Pointer<Utf8> clientNonce;
  external Pointer<Utf8> senderUserId;
  external Pointer<Utf8> targetId;
  @Int32()
  external int direction;
  @Int32()
  external int conversationType;
  external Pointer<Utf8> customData;
  external Pointer<Utf8> ext;
  @Int64()
  external int serverSeq;
  @Int64()
  external int createdAtMs;
  @Int32()
  external int isPersistent;
}

// ---- Native callback typedefs ----

typedef _OpCbNative = Void Function(
  Uint64 reqId,
  Int32 code,
  Pointer<Utf8> message,
  Pointer<Uint8> payload,
  Uint32 payloadLen,
  Pointer<Void> userData,
);

typedef _SessionCbNative = Void Function(
  Uint64 opId,
  Int32 code,
  Pointer<Utf8> message,
  Pointer<Utf8> userId,
  Pointer<Utf8> accessToken,
  Pointer<Utf8> refreshToken,
  Int64 expiresAt,
  Int64 refreshExpiresAt,
  Pointer<Void> userData,
);

typedef _SettingsCbNative = Void Function(
  Uint64 reqId,
  Int32 code,
  Pointer<Utf8> message,
  Pointer<Void> settings,
  Pointer<Void> userData,
);

typedef _CustomMsgCbNative = Void Function(
  Pointer<ImSdkCustomMessageEvent> ev,
  Pointer<Void> userData,
);

class CustomMessageEvent {
  final String messageId;
  final String senderUserId;
  final String targetId;
  final String customData;
  final int serverSeq;
  final bool isPersistent;

  CustomMessageEvent({
    required this.messageId,
    required this.senderUserId,
    required this.targetId,
    required this.customData,
    required this.serverSeq,
    required this.isPersistent,
  });
}

class ImSdkFfi {
  final DynamicLibrary _lib;
  final DynamicLibrary _bridgeLib;
  Pointer<Void> _client = nullptr;
  Pointer<Void> _listenHandle = nullptr;
  NativeCallable<_CustomMsgCbNative>? _customCallable;
  final _customController = StreamController<CustomMessageEvent>.broadcast();

  Stream<CustomMessageEvent> get customMessages => _customController.stream;

  late final int Function(Pointer<Utf8>, int) _clientVersion;
  late final int Function(int) _setLogLevel;
  late final int Function(Pointer<Utf8>, Pointer<Utf8>) _setStorageDir;
  late final int Function() _clearNavSources;
  late final int Function(Pointer<Utf8>, Pointer<Utf8>, int) _addNavSource;
  late final int Function(Pointer<Utf8>, Pointer<Utf8>) _init;
  late final Pointer<Void> Function() _create;
  late final void Function(Pointer<Void>) _shutdown;
  late final void Function(Pointer<Void>) _destroy;
  late final void Function(Pointer<Void>) _freeBuf;
  late final void Function(Pointer<Void>, Pointer<Void>) _unlisten;
  late final int Function(
    Pointer<Void>,
    int,
    Pointer<NativeFunction<_OpCbNative>>,
    Pointer<Void>,
  ) _connect;
  late final int Function(
    Pointer<Void>,
    Pointer<Utf8>,
    Pointer<Utf8>,
    Pointer<Utf8>,
    Pointer<Utf8>,
    Pointer<Utf8>,
    int,
    Pointer<NativeFunction<_OpCbNative>>,
    Pointer<Void>,
  ) _createUser;
  late final int Function(
    Pointer<Void>,
    Pointer<NativeFunction<_OpCbNative>>,
    Pointer<Void>,
  ) _disconnect;
  late final int Function(
    Pointer<Void>,
    Pointer<NativeFunction<_OpCbNative>>,
    Pointer<Void>,
  ) _logout;
  late final int Function(
    Pointer<Void>,
    Pointer<Utf8>,
    Pointer<Utf8>,
    int,
    Pointer<NativeFunction<_SessionCbNative>>,
    Pointer<Void>,
  ) _signIn;
  late final int Function(
    Pointer<Void>,
    Pointer<ImSdkUserSettingsPatch>,
    int,
    Pointer<NativeFunction<_SettingsCbNative>>,
    Pointer<Void>,
  ) _updateSettings;
  late final int Function(
    Pointer<Void>,
    Pointer<NativeFunction<_CustomMsgCbNative>>,
    Pointer<Pointer<Void>>,
  ) _listenCustom;
  late final void Function(Pointer<ImSdkCustomMessageEvent>) _freeCustomEvent;
  late final int Function(
    Pointer<Void>,
    Pointer<Utf8>,
    int,
    Pointer<Utf8>,
    Pointer<Utf8>,
    Pointer<Utf8>,
    Pointer<ImSdkHeaderEntry>,
    int,
    int,
    Pointer<NativeFunction<_OpCbNative>>,
    Pointer<Void>,
  ) _sendCustom;

  ImSdkFfi()
      : _lib = Platform.isAndroid
            ? DynamicLibrary.open('libim_net_sdk.so')
            : DynamicLibrary.process(),
        _bridgeLib = Platform.isAndroid
            ? DynamicLibrary.open('libagent_pocket_bridge.so')
            : DynamicLibrary.process() {
    _clientVersion = _lib.lookupFunction<
        Int32 Function(Pointer<Utf8>, Uint32),
        int Function(Pointer<Utf8>, int)>('im_sdk_client_version');
    _setLogLevel = _lib.lookupFunction<Int32 Function(Int32), int Function(int)>(
        'im_sdk_client_set_log_level');
    _setStorageDir = _lib.lookupFunction<
        Int32 Function(Pointer<Utf8>, Pointer<Utf8>),
        int Function(Pointer<Utf8>, Pointer<Utf8>)>('im_sdk_client_set_storage_directory');
    _clearNavSources = _lib.lookupFunction<Int32 Function(), int Function()>(
        'im_sdk_client_clear_nav_sources');
    _addNavSource = _lib.lookupFunction<
        Int32 Function(Pointer<Utf8>, Pointer<Utf8>, Int32),
        int Function(Pointer<Utf8>, Pointer<Utf8>, int)>('im_sdk_client_add_nav_source');
    _init = _lib.lookupFunction<
        Int32 Function(Pointer<Utf8>, Pointer<Utf8>),
        int Function(Pointer<Utf8>, Pointer<Utf8>)>('im_sdk_client_init');
    _create = _lib.lookupFunction<Pointer<Void> Function(), Pointer<Void> Function()>(
        'im_sdk_client_create');
    _shutdown = _lib.lookupFunction<Void Function(Pointer<Void>), void Function(Pointer<Void>)>(
        'im_sdk_client_shutdown');
    _destroy = _lib.lookupFunction<Void Function(Pointer<Void>), void Function(Pointer<Void>)>(
        'im_sdk_client_destroy');
    _freeBuf = _lib.lookupFunction<Void Function(Pointer<Void>), void Function(Pointer<Void>)>(
        'im_sdk_client_free_callback_buffer');
    _unlisten = _lib.lookupFunction<
        Void Function(Pointer<Void>, Pointer<Void>),
        void Function(Pointer<Void>, Pointer<Void>)>('im_sdk_client_unlisten');
    _connect = _lib.lookupFunction<
        Uint64 Function(
          Pointer<Void>,
          Int64,
          Pointer<NativeFunction<_OpCbNative>>,
          Pointer<Void>,
        ),
        int Function(
          Pointer<Void>,
          int,
          Pointer<NativeFunction<_OpCbNative>>,
          Pointer<Void>,
        )>('im_sdk_client_connect');
    _disconnect = _lib.lookupFunction<
        Uint64 Function(
          Pointer<Void>,
          Pointer<NativeFunction<_OpCbNative>>,
          Pointer<Void>,
        ),
        int Function(
          Pointer<Void>,
          Pointer<NativeFunction<_OpCbNative>>,
          Pointer<Void>,
        )>('im_sdk_client_disconnect');
    _logout = _lib.lookupFunction<
        Uint64 Function(
          Pointer<Void>,
          Pointer<NativeFunction<_OpCbNative>>,
          Pointer<Void>,
        ),
        int Function(
          Pointer<Void>,
          Pointer<NativeFunction<_OpCbNative>>,
          Pointer<Void>,
        )>('im_sdk_user_logout');
    _createUser = _lib.lookupFunction<
        Uint64 Function(
          Pointer<Void>,
          Pointer<Utf8>,
          Pointer<Utf8>,
          Pointer<Utf8>,
          Pointer<Utf8>,
          Pointer<Utf8>,
          Int64,
          Pointer<NativeFunction<_OpCbNative>>,
          Pointer<Void>,
        ),
        int Function(
          Pointer<Void>,
          Pointer<Utf8>,
          Pointer<Utf8>,
          Pointer<Utf8>,
          Pointer<Utf8>,
          Pointer<Utf8>,
          int,
          Pointer<NativeFunction<_OpCbNative>>,
          Pointer<Void>,
        )>('im_sdk_user_create_user');
    _signIn = _lib.lookupFunction<
        Uint64 Function(
          Pointer<Void>,
          Pointer<Utf8>,
          Pointer<Utf8>,
          Int64,
          Pointer<NativeFunction<_SessionCbNative>>,
          Pointer<Void>,
        ),
        int Function(
          Pointer<Void>,
          Pointer<Utf8>,
          Pointer<Utf8>,
          int,
          Pointer<NativeFunction<_SessionCbNative>>,
          Pointer<Void>,
        )>('im_sdk_user_sign_in');
    _updateSettings = _lib.lookupFunction<
        Uint64 Function(
          Pointer<Void>,
          Pointer<ImSdkUserSettingsPatch>,
          Int64,
          Pointer<NativeFunction<_SettingsCbNative>>,
          Pointer<Void>,
        ),
        int Function(
          Pointer<Void>,
          Pointer<ImSdkUserSettingsPatch>,
          int,
          Pointer<NativeFunction<_SettingsCbNative>>,
          Pointer<Void>,
        )>('im_sdk_user_update_settings');
    _listenCustom = _bridgeLib.lookupFunction<
        Int32 Function(
          Pointer<Void>,
          Pointer<NativeFunction<_CustomMsgCbNative>>,
          Pointer<Pointer<Void>>,
        ),
        int Function(
          Pointer<Void>,
          Pointer<NativeFunction<_CustomMsgCbNative>>,
          Pointer<Pointer<Void>>,
        )>('agent_pocket_listen_custom_messages');
    _freeCustomEvent = _bridgeLib.lookupFunction<
        Void Function(Pointer<ImSdkCustomMessageEvent>),
        void Function(Pointer<ImSdkCustomMessageEvent>)>('agent_pocket_free_custom_event');
    _sendCustom = _lib.lookupFunction<
        Uint64 Function(
          Pointer<Void>,
          Pointer<Utf8>,
          Int32,
          Pointer<Utf8>,
          Pointer<Utf8>,
          Pointer<Utf8>,
          Pointer<ImSdkHeaderEntry>,
          Uint32,
          Int64,
          Pointer<NativeFunction<_OpCbNative>>,
          Pointer<Void>,
        ),
        int Function(
          Pointer<Void>,
          Pointer<Utf8>,
          int,
          Pointer<Utf8>,
          Pointer<Utf8>,
          Pointer<Utf8>,
          Pointer<ImSdkHeaderEntry>,
          int,
          int,
          Pointer<NativeFunction<_OpCbNative>>,
          Pointer<Void>,
        )>('im_sdk_message_send_custom');
  }

  String sdkVersion() {
    final buf = calloc<Uint8>(32).cast<Utf8>();
    try {
      return _clientVersion(buf, 32) == 0 ? buf.toDartString() : 'unknown';
    } finally {
      calloc.free(buf);
    }
  }

  String _takeStr(Pointer<Utf8> ptr) {
    if (ptr == nullptr) return '';
    final s = ptr.toDartString();
    _freeBuf(ptr.cast());
    return s;
  }

  Future<void> initialize({
    required String storageDir,
    required String appId,
    required String clientSecret,
    required String navUrl,
  }) async {
    _setLogLevel(2); // WARN
    final dirPtr = storageDir.toNativeUtf8();
    final envPtr = 'prod'.toNativeUtf8();
    final navTypePtr = 'http'.toNativeUtf8();
    final navUrlPtr = navUrl.toNativeUtf8();
    final wsTypePtr = 'ws'.toNativeUtf8();
    final wsUrl = navUrl.startsWith('https://')
        ? '${navUrl.replaceFirst('https://', 'wss://')}/nav-ws/'
        : (navUrl.startsWith('http://')
            ? '${navUrl.replaceFirst('http://', 'ws://')}/nav-ws/'
            : '');
    final wsUrlPtr = wsUrl.toNativeUtf8();
    final appIdPtr = appId.toNativeUtf8();
    final secretPtr = clientSecret.toNativeUtf8();
    try {
      if (_setStorageDir(dirPtr, envPtr) != 0) {
        throw StateError('im_sdk_client_set_storage_directory failed');
      }
      _clearNavSources();
      if (_addNavSource(navTypePtr, navUrlPtr, 0) != 0) {
        throw StateError('im_sdk_client_add_nav_source failed');
      }
      if (wsUrl.isNotEmpty) {
        _addNavSource(wsTypePtr, wsUrlPtr, 0);
      }
      if (_init(appIdPtr, secretPtr) != 0) {
        throw StateError('im_sdk_client_init failed');
      }
    } finally {
      calloc.free(dirPtr);
      calloc.free(envPtr);
      calloc.free(navTypePtr);
      calloc.free(navUrlPtr);
      calloc.free(wsTypePtr);
      calloc.free(wsUrlPtr);
      calloc.free(appIdPtr);
      calloc.free(secretPtr);
    }

    _client = _create();
    if (_client == nullptr) {
      throw StateError('im_sdk_client_create returned null');
    }

    _customCallable = NativeCallable<_CustomMsgCbNative>.listener(
      (Pointer<ImSdkCustomMessageEvent> evPtr, Pointer<Void> _) {
        if (evPtr == nullptr) return;
        try {
          final ev = evPtr.ref;
          final msgId = _takeStr(ev.messageId);
          _takeStr(ev.conversationId);
          _takeStr(ev.clientNonce);
          final sender = _takeStr(ev.senderUserId);
          final target = _takeStr(ev.targetId);
          final data = _takeStr(ev.customData);
          _takeStr(ev.ext);
          _customController.add(CustomMessageEvent(
            messageId: msgId,
            senderUserId: sender,
            targetId: target,
            customData: data,
            serverSeq: ev.serverSeq,
            isPersistent: ev.isPersistent != 0,
          ));
        } finally {
          _freeCustomEvent(evPtr);
        }
      },
    );

    final outListen = calloc<Pointer<Void>>();
    try {
      if (_listenCustom(_client, _customCallable!.nativeFunction, outListen) != 0) {
        throw StateError('agent_pocket_listen_custom_messages failed');
      }
      _listenHandle = outListen.value;
    } finally {
      calloc.free(outListen);
    }
  }

  Future<void> connect() async {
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
      if (payload != nullptr) _freeBuf(payload.cast());
      scheduleMicrotask(cb.close);
      if (code == 0) {
        completer.complete();
      } else {
        completer.completeError(StateError('connect failed ($code): $errText'));
      }
    });
    final id = _connect(_client, 15000, cb.nativeFunction, nullptr);
    if (id == 0) {
      cb.close();
      throw StateError('im_sdk_client_connect returned 0');
    }
    await completer.future.timeout(const Duration(seconds: 20));
  }

  Future<void> logout() async {
    if (_client == nullptr) return;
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
      _takeStr(msg);
      if (payload != nullptr) _freeBuf(payload.cast());
      scheduleMicrotask(cb.close);
      if (!completer.isCompleted) completer.complete();
    });
    final id = _logout(_client, cb.nativeFunction, nullptr);
    if (id == 0) {
      cb.close();
      return;
    }
    try {
      await completer.future.timeout(const Duration(seconds: 5));
    } catch (_) {}
  }

  Future<void> disconnect() async {
    if (_client == nullptr) return;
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
      _takeStr(msg);
      if (payload != nullptr) _freeBuf(payload.cast());
      scheduleMicrotask(cb.close);
      if (!completer.isCompleted) completer.complete();
    });
    final id = _disconnect(_client, cb.nativeFunction, nullptr);
    if (id == 0) {
      cb.close();
      return;
    }
    try {
      await completer.future.timeout(const Duration(seconds: 5));
    } catch (_) {}
  }

  Future<void> createUser(String account, String password, String nickname) async {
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
      if (payload != nullptr) _freeBuf(payload.cast());
      scheduleMicrotask(cb.close);
      if (code == 0) {
        completer.complete();
      } else {
        completer.completeError(StateError('createUser failed ($code): $errText'));
      }
    });
    final a = account.toNativeUtf8();
    final p = password.toNativeUtf8();
    final n = nickname.toNativeUtf8();
    final empty = ''.toNativeUtf8();
    try {
      final id = _createUser(_client, a, p, n, empty, empty, 15000, cb.nativeFunction, nullptr);
      if (id == 0) {
        cb.close();
        throw StateError('im_sdk_user_create_user returned 0');
      }
      await completer.future.timeout(const Duration(seconds: 20));
    } finally {
      calloc.free(a);
      calloc.free(p);
      calloc.free(n);
      calloc.free(empty);
    }
  }

  Future<String> signIn(String account, String password) async {
    final completer = Completer<String>();
    late final NativeCallable<_SessionCbNative> cb;
    cb = NativeCallable<_SessionCbNative>.listener((
      int opId,
      int code,
      Pointer<Utf8> msg,
      Pointer<Utf8> uid,
      Pointer<Utf8> at,
      Pointer<Utf8> rt,
      int exp,
      int rexp,
      Pointer<Void> _,
    ) {
        final errText = _takeStr(msg);
        final userId = _takeStr(uid);
        _takeStr(at);
        _takeStr(rt);
        scheduleMicrotask(cb.close);
        if (code == 0 && userId.isNotEmpty) {
          completer.complete(userId);
        } else {
          completer.completeError(StateError('signIn failed ($code): $errText'));
        }
      },
    );
    final a = account.toNativeUtf8();
    final p = password.toNativeUtf8();
    try {
      final id = _signIn(_client, a, p, 15000, cb.nativeFunction, nullptr);
      if (id == 0) {
        cb.close();
        throw StateError('im_sdk_user_sign_in returned 0');
      }
      return await completer.future.timeout(const Duration(seconds: 20));
    } finally {
      calloc.free(a);
      calloc.free(p);
    }
  }

  Future<void> allowEveryoneMessages() async {
    final completer = Completer<void>();
    late final NativeCallable<_SettingsCbNative> cb;
    cb = NativeCallable<_SettingsCbNative>.listener((
      int reqId,
      int code,
      Pointer<Utf8> msg,
      Pointer<Void> _,
      Pointer<Void> __,
    ) {
      _takeStr(msg);
      cb.close();
      completer.complete();
    });
    final patch = calloc<ImSdkUserSettingsPatch>();
    try {
      patch.ref.structSize = sizeOf<ImSdkUserSettingsPatch>();
      patch.ref.hasWhoCanMessage = 1;
      patch.ref.whoCanMessage = 1; // IM_WHO_CAN_MESSAGE_EVERYONE
      final id = _updateSettings(_client, patch, 10000, cb.nativeFunction, nullptr);
      if (id == 0) {
        cb.close();
        return;
      }
      await completer.future.timeout(const Duration(seconds: 12));
    } finally {
      calloc.free(patch);
    }
  }

  Future<void> sendCustom({
    required String toUid,
    required Map<String, dynamic> envelope,
    bool needPersist = true,
  }) async {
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
      if (payload != nullptr) _freeBuf(payload.cast());
      cb.close();
      if (code == 0) {
        completer.complete();
      } else {
        completer.completeError(StateError('sendCustom failed ($code): $errText'));
      }
    });

    final toPtr = toUid.toNativeUtf8();
    final emptyPtr = ''.toNativeUtf8();
    final dataPtr = jsonEncode(envelope).toNativeUtf8();
    final headers = calloc<ImSdkHeaderEntry>(2);
    final k1 = 'need_persist'.toNativeUtf8();
    final v1 = (needPersist ? 'true' : 'false').toNativeUtf8();
    final k2 = 'need_push'.toNativeUtf8();
    final v2 = 'true'.toNativeUtf8();
    headers[0]
      ..key = k1
      ..value = v1;
    headers[1]
      ..key = k2
      ..value = v2;
    try {
      final id = _sendCustom(
        _client,
        toPtr,
        1, // SINGLE
        emptyPtr,
        dataPtr,
        emptyPtr,
        headers,
        2,
        10000,
        cb.nativeFunction,
        nullptr,
      );
      if (id == 0) {
        cb.close();
        throw StateError('im_sdk_message_send_custom returned 0');
      }
      await completer.future.timeout(const Duration(seconds: 15));
    } finally {
      calloc.free(toPtr);
      calloc.free(emptyPtr);
      calloc.free(dataPtr);
      calloc.free(k1);
      calloc.free(v1);
      calloc.free(k2);
      calloc.free(v2);
      calloc.free(headers);
    }
  }

  static String randomAlphaNum(int len) {
    const chars = 'abcdefghijklmnopqrstuvwxyz0123456789';
    final r = Random.secure();
    return List.generate(len, (_) => chars[r.nextInt(chars.length)]).join();
  }

  void dispose() {
    if (_listenHandle != nullptr && _client != nullptr) {
      _unlisten(_client, _listenHandle);
      _listenHandle = nullptr;
    }
    _customCallable?.close();
    if (_client != nullptr) {
      _shutdown(_client);
      _destroy(_client);
      _client = nullptr;
    }
    _customController.close();
  }
}
