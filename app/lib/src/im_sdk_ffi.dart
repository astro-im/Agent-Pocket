import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:math';

import 'package:ffi/ffi.dart';

// ---- Native structs matching include/im_sdk/client.h, message.h, conversation.h & user.h ----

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

final class ImSdkConversationState extends Struct {
  @Uint32()
  external int structSize;
  external Pointer<Utf8> conversationId;
  external Pointer<Utf8> targetId;
  @Int32()
  external int conversationType;
  @Int32()
  external int unread;
  @Int64()
  external int lastReadSeq;
  @Int64()
  external int convMaxSeq;
  @Int64()
  external int syncCursor;
  @Int64()
  external int updatedAtMs;
  @Int32()
  external int source;
  @Int32()
  external int stateFresh;
  @Int32()
  external int hasMore;
  @Int32()
  external int pin;
}

final class ImSdkConnectionSnapshot extends Struct {
  @Uint32()
  external int structSize;
  @Uint64()
  external int sessionEpoch;
  @Uint64()
  external int revision;
  @Int32()
  external int availability;
  @Int32()
  external int transport;
  @Int32()
  external int phase;
  @Int32()
  external int sessionState;
  @Int32()
  external int reconnectActive;
  @Int32()
  external int reconnectAttempt;
  @Int64()
  external int nextRetryAtMs;
  @Int32()
  external int lastDisconnect;
  @Array(32)
  external Array<Uint8> userId;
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

typedef _ConvRowCbNative = Void Function(
  Pointer<ImSdkConversationState> row,
  Pointer<Void> userData,
);

typedef _ConnWatchCbNative = Void Function(
  Pointer<ImSdkConnectionSnapshot> snap,
  Pointer<Void> userData,
);

typedef _EnsureConnCbNative = Void Function(
  Uint64 opId,
  Int32 outcome,
  Pointer<ImSdkConnectionSnapshot> snap,
  Pointer<Void> error,
  Pointer<Void> userData,
);

// ---- Dart domain models ----

/// Matches `astro::im::connection::Availability` in `im_net_sdk`.
enum SdkAvailability {
  offline(0),
  connecting(1),
  online(2),
  reconnecting(3),
  degraded(4),
  suspended(5);

  const SdkAvailability(this.code);
  final int code;

  static SdkAvailability fromCode(int code) {
    for (final v in values) {
      if (v.code == code) return v;
    }
    return SdkAvailability.offline;
  }
}

/// Matches `im_sdk_ensure_connection_outcome_t` in `client.h`.
enum EnsureConnectionOutcome {
  healthy(0),
  recovered(1),
  blocked(2),
  timeout(3),
  failed(4);

  const EnsureConnectionOutcome(this.code);
  final int code;

  static EnsureConnectionOutcome fromCode(int code) {
    for (final v in values) {
      if (v.code == code) return v;
    }
    return EnsureConnectionOutcome.failed;
  }

  bool get isOk => this == healthy || this == recovered;
}

class ConnectionSnapshot {
  final SdkAvailability availability;
  final int transport;
  final int phase;
  final int sessionState;
  final bool reconnectActive;
  final int reconnectAttempt;
  final int nextRetryAtMs;
  final int lastDisconnect;
  final String userId;

  const ConnectionSnapshot({
    required this.availability,
    this.transport = 0,
    this.phase = 0,
    this.sessionState = 0,
    this.reconnectActive = false,
    this.reconnectAttempt = 0,
    this.nextRetryAtMs = 0,
    this.lastDisconnect = 0,
    this.userId = '',
  });

  bool get isOnline =>
      availability == SdkAvailability.online ||
      availability == SdkAvailability.degraded;

  bool get isConnecting =>
      availability == SdkAvailability.connecting ||
      availability == SdkAvailability.reconnecting;
}

class AuthSessionResult {
  final String userId;
  final String accessToken;
  final String refreshToken;
  final int expiresAt;
  final int refreshExpiresAt;

  const AuthSessionResult({
    required this.userId,
    this.accessToken = '',
    this.refreshToken = '',
    this.expiresAt = 0,
    this.refreshExpiresAt = 0,
  });
}

class ConversationRow {
  final String conversationId;
  final String targetId;
  final int conversationType;
  final int updatedAtMs;
  final int source; // 0 = local, 1 = synced from server

  ConversationRow({
    required this.conversationId,
    required this.targetId,
    required this.conversationType,
    required this.updatedAtMs,
    required this.source,
  });
}

class CustomMessageEvent {
  final String messageId;
  final String conversationId;
  final String clientNonce;
  final String senderUserId;
  final String targetId;
  final int direction; // 0 = outgoing, 1 = incoming
  final String customData;
  final int serverSeq;
  final int createdAtMs;
  final bool isPersistent;

  CustomMessageEvent({
    required this.messageId,
    required this.conversationId,
    this.clientNonce = '',
    required this.senderUserId,
    required this.targetId,
    this.direction = 1,
    required this.customData,
    required this.serverSeq,
    this.createdAtMs = 0,
    required this.isPersistent,
  });
}

abstract interface class ImRelaySdk {
  Stream<CustomMessageEvent> get customMessages;
  Stream<ConnectionSnapshot> get connectionSnapshots;
  String sdkVersion();
  Future<void> initialize({
    required String storageDir,
    required String appId,
    required String clientSecret,
    required String navUrl,
  });
  Future<void> openUserDb(String userId);
  String loggedInUser();
  Future<void> connect();
  Future<EnsureConnectionOutcome> ensureConnection({
    int reason = 0,
    int timeoutMs = 12000,
  });
  Future<void> logout();
  Future<void> disconnect();
  Future<void> createUser(String account, String password, String nickname);
  Future<AuthSessionResult> signInWithSession(String account, String password);
  Future<AuthSessionResult> authWithToken(String accessToken);
  Future<AuthSessionResult> refreshToken(String userId, String refreshToken);
  Future<String> signIn(String account, String password);
  Future<void> allowEveryoneMessages();
  Future<void> sendCustom({
    required String toUid,
    required Map<String, dynamic> envelope,
    bool needPersist = true,
  });
  bool cancelSend(String clientMsgId);
  void cancelOperation(int operationId);
  Future<void> resendMessage(String messageId);
  Future<void> recallMessage(String serverMsgId);
  Future<void> deleteMessage(String serverMsgId);
  Future<void> editMessage(String originalMsgId, String editedContent);
  Future<void> markConversationRead(String conversationId);
  Future<List<ConversationRow>> refreshConversations();
  Future<void> deleteConversation(String conversationId);
  void dispose();
}

class ImSdkFfi implements ImRelaySdk {
  final DynamicLibrary _lib;
  final DynamicLibrary _bridgeLib;
  Pointer<Void> _client = nullptr;
  Pointer<Void> _listenHandle = nullptr;
  Pointer<Void> _connWatchHandle = nullptr;
  NativeCallable<_CustomMsgCbNative>? _customCallable;
  NativeCallable<_ConnWatchCbNative>? _connWatchCallable;
  final _customController = StreamController<CustomMessageEvent>.broadcast();
  final _connController = StreamController<ConnectionSnapshot>.broadcast();

  @override
  Stream<CustomMessageEvent> get customMessages => _customController.stream;

  @override
  Stream<ConnectionSnapshot> get connectionSnapshots => _connController.stream;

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
  late final int Function(Pointer<Void>, Pointer<Utf8>, int) _loggedInUser;
  late final void Function(Pointer<Void>, int) _cancelOp;
  late final int Function(
    Pointer<Void>,
    Pointer<Utf8>,
    Pointer<Utf8>,
    Pointer<NativeFunction<_OpCbNative>>,
    Pointer<Void>,
  ) _openUserDb;
  late final int Function(
    Pointer<Void>,
    int,
    Pointer<NativeFunction<_OpCbNative>>,
    Pointer<Void>,
  ) _connect;
  late final int Function(
    Pointer<Void>,
    int,
    int,
    Pointer<NativeFunction<_EnsureConnCbNative>>,
    Pointer<Void>,
  ) _ensureConnection;
  late final int Function(
    Pointer<Void>,
    Pointer<NativeFunction<_ConnWatchCbNative>>,
    Pointer<Pointer<Void>>,
  ) _watchConnection;
  late final void Function(Pointer<ImSdkConnectionSnapshot>) _freeConnSnapshot;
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
    Pointer<Utf8>,
    int,
    Pointer<NativeFunction<_SessionCbNative>>,
    Pointer<Void>,
  ) _authToken;
  late final int Function(
    Pointer<Void>,
    Pointer<Utf8>,
    Pointer<Utf8>,
    int,
    Pointer<NativeFunction<_SessionCbNative>>,
    Pointer<Void>,
  ) _refreshToken;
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
  late final int Function(Pointer<Void>, Pointer<Utf8>) _cancelSend;
  late final int Function(
    Pointer<Void>,
    Pointer<Utf8>,
    int,
    Pointer<NativeFunction<_OpCbNative>>,
    Pointer<Void>,
  ) _resendMessage;
  late final int Function(
    Pointer<Void>,
    Pointer<Utf8>,
    int,
    Pointer<NativeFunction<_OpCbNative>>,
    Pointer<Void>,
  ) _recallMessage;
  late final int Function(
    Pointer<Void>,
    Pointer<Utf8>,
    int,
    Pointer<NativeFunction<_OpCbNative>>,
    Pointer<Void>,
  ) _deleteMessage;
  late final int Function(
    Pointer<Void>,
    Pointer<Utf8>,
    Pointer<Utf8>,
    int,
    Pointer<NativeFunction<_OpCbNative>>,
    Pointer<Void>,
  ) _editMessage;
  late final int Function(
    Pointer<Void>,
    Pointer<Utf8>,
    Pointer<NativeFunction<_OpCbNative>>,
    Pointer<Void>,
  ) _markConversationRead;
  late final int Function(
    Pointer<Void>,
    Pointer<NativeFunction<_ConvRowCbNative>>,
    Pointer<NativeFunction<_OpCbNative>>,
  ) _refreshConversations;
  late final void Function(Pointer<ImSdkConversationState>) _freeConvState;
  late final int Function(
    Pointer<Void>,
    Pointer<Utf8>,
    int,
    Pointer<NativeFunction<_OpCbNative>>,
    Pointer<Void>,
  ) _deleteConversation;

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
    _loggedInUser = _lib.lookupFunction<
        Int32 Function(Pointer<Void>, Pointer<Utf8>, Uint32),
        int Function(Pointer<Void>, Pointer<Utf8>, int)>('im_sdk_client_logged_in_user');
    _cancelOp = _lib.lookupFunction<
        Void Function(Pointer<Void>, Uint64),
        void Function(Pointer<Void>, int)>('im_sdk_client_cancel');
    _openUserDb = _lib.lookupFunction<
        Uint64 Function(
          Pointer<Void>,
          Pointer<Utf8>,
          Pointer<Utf8>,
          Pointer<NativeFunction<_OpCbNative>>,
          Pointer<Void>,
        ),
        int Function(
          Pointer<Void>,
          Pointer<Utf8>,
          Pointer<Utf8>,
          Pointer<NativeFunction<_OpCbNative>>,
          Pointer<Void>,
        )>('im_sdk_client_open_user_db');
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
    _ensureConnection = _lib.lookupFunction<
        Uint64 Function(
          Pointer<Void>,
          Int32,
          Int64,
          Pointer<NativeFunction<_EnsureConnCbNative>>,
          Pointer<Void>,
        ),
        int Function(
          Pointer<Void>,
          int,
          int,
          Pointer<NativeFunction<_EnsureConnCbNative>>,
          Pointer<Void>,
        )>('im_sdk_client_ensure_connection');
    _watchConnection = _bridgeLib.lookupFunction<
        Int32 Function(
          Pointer<Void>,
          Pointer<NativeFunction<_ConnWatchCbNative>>,
          Pointer<Pointer<Void>>,
        ),
        int Function(
          Pointer<Void>,
          Pointer<NativeFunction<_ConnWatchCbNative>>,
          Pointer<Pointer<Void>>,
        )>('agent_pocket_watch_connection');
    _freeConnSnapshot = _bridgeLib.lookupFunction<
        Void Function(Pointer<ImSdkConnectionSnapshot>),
        void Function(Pointer<ImSdkConnectionSnapshot>)>('agent_pocket_free_conn_snapshot');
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
    _authToken = _lib.lookupFunction<
        Uint64 Function(
          Pointer<Void>,
          Pointer<Utf8>,
          Int64,
          Pointer<NativeFunction<_SessionCbNative>>,
          Pointer<Void>,
        ),
        int Function(
          Pointer<Void>,
          Pointer<Utf8>,
          int,
          Pointer<NativeFunction<_SessionCbNative>>,
          Pointer<Void>,
        )>('im_sdk_user_auth_token');
    _refreshToken = _lib.lookupFunction<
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
        )>('im_sdk_user_refresh_token');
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
    _cancelSend = _lib.lookupFunction<
        Int32 Function(Pointer<Void>, Pointer<Utf8>),
        int Function(Pointer<Void>, Pointer<Utf8>)>('im_sdk_message_cancel_send');
    _resendMessage = _lib.lookupFunction<
        Uint64 Function(
          Pointer<Void>,
          Pointer<Utf8>,
          Int64,
          Pointer<NativeFunction<_OpCbNative>>,
          Pointer<Void>,
        ),
        int Function(
          Pointer<Void>,
          Pointer<Utf8>,
          int,
          Pointer<NativeFunction<_OpCbNative>>,
          Pointer<Void>,
        )>('im_sdk_message_resend');
    _recallMessage = _lib.lookupFunction<
        Uint64 Function(
          Pointer<Void>,
          Pointer<Utf8>,
          Int64,
          Pointer<NativeFunction<_OpCbNative>>,
          Pointer<Void>,
        ),
        int Function(
          Pointer<Void>,
          Pointer<Utf8>,
          int,
          Pointer<NativeFunction<_OpCbNative>>,
          Pointer<Void>,
        )>('im_sdk_message_recall');
    _deleteMessage = _lib.lookupFunction<
        Uint64 Function(
          Pointer<Void>,
          Pointer<Utf8>,
          Int64,
          Pointer<NativeFunction<_OpCbNative>>,
          Pointer<Void>,
        ),
        int Function(
          Pointer<Void>,
          Pointer<Utf8>,
          int,
          Pointer<NativeFunction<_OpCbNative>>,
          Pointer<Void>,
        )>('im_sdk_message_delete_message');
    _editMessage = _lib.lookupFunction<
        Uint64 Function(
          Pointer<Void>,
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
          int,
          Pointer<NativeFunction<_OpCbNative>>,
          Pointer<Void>,
        )>('im_sdk_message_edit_message');
    _markConversationRead = _lib.lookupFunction<
        Uint64 Function(
          Pointer<Void>,
          Pointer<Utf8>,
          Pointer<NativeFunction<_OpCbNative>>,
          Pointer<Void>,
        ),
        int Function(
          Pointer<Void>,
          Pointer<Utf8>,
          Pointer<NativeFunction<_OpCbNative>>,
          Pointer<Void>,
        )>('im_sdk_conversation_mark_conversation_read');
    _refreshConversations = _bridgeLib.lookupFunction<
        Uint64 Function(
          Pointer<Void>,
          Pointer<NativeFunction<_ConvRowCbNative>>,
          Pointer<NativeFunction<_OpCbNative>>,
        ),
        int Function(
          Pointer<Void>,
          Pointer<NativeFunction<_ConvRowCbNative>>,
          Pointer<NativeFunction<_OpCbNative>>,
        )>('agent_pocket_refresh_conversations');
    _freeConvState = _bridgeLib.lookupFunction<
        Void Function(Pointer<ImSdkConversationState>),
        void Function(Pointer<ImSdkConversationState>)>('agent_pocket_free_conv_state');
    _deleteConversation = _lib.lookupFunction<
        Uint64 Function(
          Pointer<Void>,
          Pointer<Utf8>,
          Int64,
          Pointer<NativeFunction<_OpCbNative>>,
          Pointer<Void>,
        ),
        int Function(
          Pointer<Void>,
          Pointer<Utf8>,
          int,
          Pointer<NativeFunction<_OpCbNative>>,
          Pointer<Void>,
        )>('im_sdk_conversation_delete_conversation');
  }

  @override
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
    _setLogLevel(2); // WARN
    final dirPtr = storageDir.toNativeUtf8();
    final envPtr = 'prod'.toNativeUtf8();
    final navTypePtr = 'http'.toNativeUtf8();
    final navUrlPtr = navUrl.toNativeUtf8();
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
      if (_init(appIdPtr, secretPtr) != 0) {
        throw StateError('im_sdk_client_init failed');
      }
    } finally {
      calloc.free(dirPtr);
      calloc.free(envPtr);
      calloc.free(navTypePtr);
      calloc.free(navUrlPtr);
      calloc.free(appIdPtr);
      calloc.free(secretPtr);
    }

    _client = _create();
    if (_client == nullptr) {
      throw StateError('im_sdk_client_create returned null');
    }

    // Subscribe to real SDK connection state machine snapshots.
    _connWatchCallable = NativeCallable<_ConnWatchCbNative>.listener(
      (Pointer<ImSdkConnectionSnapshot> snapPtr, Pointer<Void> _) {
        if (snapPtr == nullptr) return;
        try {
          if (!_connController.isClosed) {
            _connController.add(_decodeSnapshot(snapPtr.ref));
          }
        } finally {
          _freeConnSnapshot(snapPtr);
        }
      },
    );
    final outWatch = calloc<Pointer<Void>>();
    try {
      if (_watchConnection(_client, _connWatchCallable!.nativeFunction, outWatch) == 0) {
        _connWatchHandle = outWatch.value;
      }
    } finally {
      calloc.free(outWatch);
    }

    // Subscribe to live CUSTOM=9 messages (both persistent and transient).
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

  @override
  Future<void> openUserDb(String userId) async {
    if (_client == nullptr || userId.isEmpty) return;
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
    final uidPtr = userId.toNativeUtf8();
    try {
      final id = _openUserDb(_client, uidPtr, nullptr, cb.nativeFunction, nullptr);
      if (id == 0) {
        cb.close();
        return;
      }
      await completer.future.timeout(const Duration(seconds: 5), onTimeout: () {});
    } finally {
      calloc.free(uidPtr);
    }
  }

  @override
  String loggedInUser() {
    if (_client == nullptr) return '';
    final buf = calloc<Uint8>(64).cast<Utf8>();
    try {
      return _loggedInUser(_client, buf, 64) == 0 ? buf.toDartString() : '';
    } finally {
      calloc.free(buf);
    }
  }

  @override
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
        _freeBuf(snapPtr.cast());
      }
      if (errPtr != nullptr) {
        _freeBuf(errPtr);
      }
      scheduleMicrotask(cb.close);
      if (!completer.isCompleted) {
        completer.complete(EnsureConnectionOutcome.fromCode(outcome));
      }
    });
    final opId = _ensureConnection(_client, reason, timeoutMs, cb.nativeFunction, nullptr);
    if (opId == 0) {
      // Sync failure still invokes cb once per header docs; guard with short timeout.
      return completer.future.timeout(
        const Duration(milliseconds: 500),
        onTimeout: () {
          cb.close();
          return EnsureConnectionOutcome.failed;
        },
      );
    }
    return completer.future.timeout(
      Duration(milliseconds: timeoutMs + 3000),
      onTimeout: () => EnsureConnectionOutcome.timeout,
    );
  }

  @override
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

  @override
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

  @override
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

  @override
  Future<AuthSessionResult> signInWithSession(String account, String password) async {
    final completer = Completer<AuthSessionResult>();
    late final NativeCallable<_SessionCbNative> cb;
    cb = NativeCallable<_SessionCbNative>.listener(
      (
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
        final accessToken = _takeStr(at);
        final refreshToken = _takeStr(rt);
        scheduleMicrotask(cb.close);
        if (code == 0 && userId.isNotEmpty) {
          completer.complete(AuthSessionResult(
            userId: userId,
            accessToken: accessToken,
            refreshToken: refreshToken,
            expiresAt: exp,
            refreshExpiresAt: rexp,
          ));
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

  @override
  Future<AuthSessionResult> authWithToken(String accessToken) async {
    final completer = Completer<AuthSessionResult>();
    late final NativeCallable<_SessionCbNative> cb;
    cb = NativeCallable<_SessionCbNative>.listener(
      (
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
        final newAt = _takeStr(at);
        final newRt = _takeStr(rt);
        scheduleMicrotask(cb.close);
        if (code == 0 && userId.isNotEmpty) {
          completer.complete(AuthSessionResult(
            userId: userId,
            accessToken: newAt.isNotEmpty ? newAt : accessToken,
            refreshToken: newRt,
            expiresAt: exp,
            refreshExpiresAt: rexp,
          ));
        } else {
          completer.completeError(StateError('authWithToken failed ($code): $errText'));
        }
      },
    );
    final tPtr = accessToken.toNativeUtf8();
    try {
      final id = _authToken(_client, tPtr, 12000, cb.nativeFunction, nullptr);
      if (id == 0) {
        cb.close();
        throw StateError('im_sdk_user_auth_token returned 0');
      }
      return await completer.future.timeout(const Duration(seconds: 15));
    } finally {
      calloc.free(tPtr);
    }
  }

  @override
  Future<AuthSessionResult> refreshToken(String userId, String refreshToken) async {
    final completer = Completer<AuthSessionResult>();
    late final NativeCallable<_SessionCbNative> cb;
    cb = NativeCallable<_SessionCbNative>.listener(
      (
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
        final resolvedUid = _takeStr(uid);
        final newAt = _takeStr(at);
        final newRt = _takeStr(rt);
        scheduleMicrotask(cb.close);
        if (code == 0 && newAt.isNotEmpty) {
          completer.complete(AuthSessionResult(
            userId: resolvedUid.isNotEmpty ? resolvedUid : userId,
            accessToken: newAt,
            refreshToken: newRt.isNotEmpty ? newRt : refreshToken,
            expiresAt: exp,
            refreshExpiresAt: rexp,
          ));
        } else {
          completer.completeError(StateError('refreshToken failed ($code): $errText'));
        }
      },
    );
    final uPtr = userId.toNativeUtf8();
    final rPtr = refreshToken.toNativeUtf8();
    try {
      final id = _refreshToken(_client, uPtr, rPtr, 12000, cb.nativeFunction, nullptr);
      if (id == 0) {
        cb.close();
        throw StateError('im_sdk_user_refresh_token returned 0');
      }
      return await completer.future.timeout(const Duration(seconds: 15));
    } finally {
      calloc.free(uPtr);
      calloc.free(rPtr);
    }
  }

  @override
  Future<String> signIn(String account, String password) async {
    final res = await signInWithSession(account, password);
    return res.userId;
  }

  @override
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
      scheduleMicrotask(cb.close);
      if (!completer.isCompleted) completer.complete();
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

  @override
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
      scheduleMicrotask(cb.close);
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
    final v2 = (needPersist ? 'true' : 'false').toNativeUtf8();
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

  @override
  bool cancelSend(String clientMsgId) {
    if (_client == nullptr || clientMsgId.isEmpty) return false;
    final ptr = clientMsgId.toNativeUtf8();
    try {
      return _cancelSend(_client, ptr) != 0;
    } finally {
      calloc.free(ptr);
    }
  }

  @override
  void cancelOperation(int operationId) {
    if (_client == nullptr || operationId == 0) return;
    _cancelOp(_client, operationId);
  }

  Future<void> _runSingleStringOp(
    String opName,
    String arg,
    int Function(
      Pointer<Void>,
      Pointer<Utf8>,
      int,
      Pointer<NativeFunction<_OpCbNative>>,
      Pointer<Void>,
    ) nativeFn,
  ) async {
    if (_client == nullptr || arg.isEmpty) {
      throw StateError('$opName: invalid client or empty id');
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
      if (payload != nullptr) _freeBuf(payload.cast());
      scheduleMicrotask(cb.close);
      if (completer.isCompleted) return;
      if (code == 0) {
        completer.complete();
      } else {
        completer.completeError(StateError('$opName failed ($code): $errText'));
      }
    });
    final ptr = arg.toNativeUtf8();
    try {
      final id = nativeFn(_client, ptr, 10000, cb.nativeFunction, nullptr);
      if (id == 0) {
        cb.close();
        throw StateError('$opName returned 0');
      }
      await completer.future.timeout(const Duration(seconds: 12));
    } finally {
      calloc.free(ptr);
    }
  }

  @override
  Future<void> resendMessage(String messageId) =>
      _runSingleStringOp('resendMessage', messageId, _resendMessage);

  @override
  Future<void> recallMessage(String serverMsgId) =>
      _runSingleStringOp('recallMessage', serverMsgId, _recallMessage);

  @override
  Future<void> deleteMessage(String serverMsgId) =>
      _runSingleStringOp('deleteMessage', serverMsgId, _deleteMessage);

  @override
  Future<void> editMessage(String originalMsgId, String editedContent) async {
    if (_client == nullptr || originalMsgId.isEmpty) {
      throw StateError('editMessage: invalid client or empty id');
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
      if (payload != nullptr) _freeBuf(payload.cast());
      scheduleMicrotask(cb.close);
      if (completer.isCompleted) return;
      if (code == 0) {
        completer.complete();
      } else {
        completer.completeError(StateError('editMessage failed ($code): $errText'));
      }
    });
    final idPtr = originalMsgId.toNativeUtf8();
    final contentPtr = editedContent.toNativeUtf8();
    try {
      final id = _editMessage(_client, idPtr, contentPtr, 10000, cb.nativeFunction, nullptr);
      if (id == 0) {
        cb.close();
        throw StateError('im_sdk_message_edit_message returned 0');
      }
      await completer.future.timeout(const Duration(seconds: 12));
    } finally {
      calloc.free(idPtr);
      calloc.free(contentPtr);
    }
  }

  @override
  Future<void> markConversationRead(String conversationId) async {
    if (_client == nullptr || conversationId.isEmpty) return;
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
    final convPtr = conversationId.toNativeUtf8();
    try {
      final id = _markConversationRead(_client, convPtr, cb.nativeFunction, nullptr);
      if (id == 0) {
        cb.close();
        return;
      }
      await completer.future.timeout(const Duration(seconds: 8), onTimeout: () {});
    } finally {
      calloc.free(convPtr);
    }
  }

  @override
  Future<List<ConversationRow>> refreshConversations() async {
    if (_client == nullptr) return const [];
    final completer = Completer<List<ConversationRow>>();
    final localRows = <ConversationRow>[];
    final syncedRows = <ConversationRow>[];

    late final NativeCallable<_ConvRowCbNative> rowCb;
    late final NativeCallable<_OpCbNative> doneCb;

    rowCb = NativeCallable<_ConvRowCbNative>.listener(
      (Pointer<ImSdkConversationState> rowPtr, Pointer<Void> _) {
        if (rowPtr == nullptr) return;
        try {
          final r = rowPtr.ref;
          final convId = _takeStr(r.conversationId);
          final targetId = _takeStr(r.targetId);
          final item = ConversationRow(
            conversationId: convId,
            targetId: targetId,
            conversationType: r.conversationType,
            updatedAtMs: r.updatedAtMs,
            source: r.source,
          );
          if (r.source == 1) {
            syncedRows.add(item);
          } else {
            localRows.add(item);
          }
        } finally {
          _freeConvState(rowPtr);
        }
      },
    );

    doneCb = NativeCallable<_OpCbNative>.listener(
      (int reqId, int code, Pointer<Utf8> msg, Pointer<Uint8> payload, int len, Pointer<Void> _) {
        final errMsg = _takeStr(msg);
        if (payload != nullptr) _freeBuf(payload.cast());
        Future<void>.delayed(const Duration(milliseconds: 40), () {
          rowCb.close();
          doneCb.close();
          if (completer.isCompleted) return;
          if (code == 0) {
            completer.complete(syncedRows.isNotEmpty ? syncedRows : localRows);
          } else {
            if (localRows.isNotEmpty) {
              completer.complete(localRows);
            } else {
              completer.completeError(
                StateError('refreshConversations failed ($code): $errMsg'),
              );
            }
          }
        });
      },
    );

    final opId = _refreshConversations(
      _client,
      rowCb.nativeFunction,
      doneCb.nativeFunction,
    );
    if (opId == 0) {
      rowCb.close();
      doneCb.close();
      return const [];
    }
    return completer.future.timeout(
      const Duration(seconds: 15),
      onTimeout: () {
        rowCb.close();
        doneCb.close();
        return syncedRows.isNotEmpty ? syncedRows : localRows;
      },
    );
  }

  @override
  Future<void> deleteConversation(String conversationId) async {
    if (_client == nullptr || conversationId.isEmpty) return;
    final completer = Completer<void>();
    late final NativeCallable<_OpCbNative> cb;
    cb = NativeCallable<_OpCbNative>.listener(
      (int reqId, int code, Pointer<Utf8> msg, Pointer<Uint8> payload, int len, Pointer<Void> _) {
        final errMsg = _takeStr(msg);
        if (payload != nullptr) _freeBuf(payload.cast());
        scheduleMicrotask(cb.close);
        if (completer.isCompleted) return;
        if (code == 0) {
          completer.complete();
        } else {
          completer.completeError(
            StateError('deleteConversation failed ($code): $errMsg'),
          );
        }
      },
    );
    final convPtr = conversationId.toNativeUtf8();
    try {
      final opId = _deleteConversation(_client, convPtr, 10000, cb.nativeFunction, nullptr);
      if (opId == 0) {
        cb.close();
        return;
      }
      await completer.future.timeout(const Duration(seconds: 12));
    } finally {
      calloc.free(convPtr);
    }
  }

  static String randomAlphaNum(int len) {
    const chars = 'abcdefghijklmnopqrstuvwxyz0123456789';
    final r = Random.secure();
    return List.generate(len, (_) => chars[r.nextInt(chars.length)]).join();
  }

  @override
  void dispose() {
    if (_connWatchHandle != nullptr && _client != nullptr) {
      _unlisten(_client, _connWatchHandle);
      _connWatchHandle = nullptr;
    }
    _connWatchCallable?.close();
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
    _connController.close();
    _customController.close();
  }
}
