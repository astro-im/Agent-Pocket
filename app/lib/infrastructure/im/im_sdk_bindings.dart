part of '../../src/im_sdk_ffi.dart';

/// Low-level C symbol lookup table for `libim_net_sdk` and `libagent_pocket_bridge`.
class _ImSdkBindings {
  final DynamicLibrary _lib;
  final DynamicLibrary _bridgeLib;

  late final int Function(Pointer<Utf8>, int) clientVersion;
  late final int Function(int) setLogLevel;
  late final int Function(Pointer<Utf8>, int) installSdkFileLog;
  late final void Function(Pointer<Utf8>) appendRelayLog;
  late final int Function(Pointer<Void>, int) setSystemNetworkAvailable;
  late final int Function(Pointer<Utf8>, Pointer<Utf8>) setStorageDir;
  late final int Function() clearNavSources;
  late final int Function(Pointer<Utf8>, Pointer<Utf8>, int) addNavSource;
  late final int Function(Pointer<Utf8>, Pointer<Utf8>) init;
  late final Pointer<Void> Function() createClient;
  late final void Function(Pointer<Void>) releaseClient;
  late final Pointer<Void> Function(Pointer<Void>) allocCbSlot;
  late final void Function(Pointer<Void>) freeCbSlot;
  late final Pointer<NativeFunction<_OpCbNative>> opTrampoline;
  late final Pointer<NativeFunction<_SessionCbNative>> sessionTrampoline;
  late final Pointer<NativeFunction<_SettingsCbNative>> settingsTrampoline;
  late final Pointer<NativeFunction<_EnsureConnCbNative>> ensureConnTrampoline;
  late final void Function(Pointer<Void>) freeBuf;
  late final void Function(Pointer<Void>, Pointer<Void>) unlisten;
  late final int Function(Pointer<Void>, Pointer<Utf8>, int) loggedInUser;
  late final void Function(Pointer<Void>, int) cancelNativeId;
  late final int Function(
    Pointer<Void>,
    Pointer<Utf8>,
    Pointer<Utf8>,
    Pointer<NativeFunction<_OpCbNative>>,
    Pointer<Void>,
  ) openUserDb;
  late final int Function(
    Pointer<Void>,
    int,
    Pointer<NativeFunction<_OpCbNative>>,
    Pointer<Void>,
  ) connect;
  late final int Function(
    Pointer<Void>,
    int,
    int,
    Pointer<NativeFunction<_EnsureConnCbNative>>,
    Pointer<Void>,
  ) ensureConnection;
  late final int Function(
    Pointer<Void>,
    Pointer<NativeFunction<_ConnWatchCbNative>>,
    Pointer<Pointer<Void>>,
  ) watchConnection;
  late final void Function(Pointer<ImSdkConnectionSnapshot>) freeConnSnapshot;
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
  ) createUser;
  late final int Function(
    Pointer<Void>,
    Pointer<NativeFunction<_OpCbNative>>,
    Pointer<Void>,
  ) disconnect;
  late final int Function(
    Pointer<Void>,
    Pointer<NativeFunction<_OpCbNative>>,
    Pointer<Void>,
  ) logout;
  late final int Function(
    Pointer<Void>,
    Pointer<Utf8>,
    Pointer<Utf8>,
    int,
    Pointer<NativeFunction<_SessionCbNative>>,
    Pointer<Void>,
  ) signIn;
  late final int Function(
    Pointer<Void>,
    Pointer<Utf8>,
    int,
    Pointer<NativeFunction<_SessionCbNative>>,
    Pointer<Void>,
  ) authToken;
  late final int Function(
    Pointer<Void>,
    Pointer<Utf8>,
    Pointer<Utf8>,
    int,
    Pointer<NativeFunction<_SessionCbNative>>,
    Pointer<Void>,
  ) refreshToken;
  late final int Function(
    Pointer<Void>,
    Pointer<ImSdkUserSettingsPatch>,
    int,
    Pointer<NativeFunction<_SettingsCbNative>>,
    Pointer<Void>,
  ) updateSettings;
  late final int Function(
    Pointer<Void>,
    Pointer<NativeFunction<_CustomMsgCbNative>>,
    Pointer<Pointer<Void>>,
  ) listenCustom;
  late final void Function(Pointer<ImSdkCustomMessageEvent>) freeCustomEvent;
  late final int Function(
    Pointer<Void>,
    Pointer<Utf8>,
    Pointer<Utf8>,
    int,
    int,
    int,
  ) pullCustomMessages;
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
  ) sendCustom;
  late final int Function(Pointer<Void>, Pointer<Utf8>) cancelSend;
  late final int Function(
    Pointer<Void>,
    Pointer<Utf8>,
    int,
    Pointer<NativeFunction<_OpCbNative>>,
    Pointer<Void>,
  ) resendMessage;
  late final int Function(
    Pointer<Void>,
    Pointer<Utf8>,
    int,
    Pointer<NativeFunction<_OpCbNative>>,
    Pointer<Void>,
  ) recallMessage;
  late final int Function(
    Pointer<Void>,
    Pointer<Utf8>,
    int,
    Pointer<NativeFunction<_OpCbNative>>,
    Pointer<Void>,
  ) deleteMessage;
  late final int Function(
    Pointer<Void>,
    Pointer<Utf8>,
    Pointer<Utf8>,
    int,
    Pointer<NativeFunction<_OpCbNative>>,
    Pointer<Void>,
  ) editMessage;
  late final int Function(
    Pointer<Void>,
    Pointer<Utf8>,
    Pointer<NativeFunction<_OpCbNative>>,
    Pointer<Void>,
  ) markConversationRead;
  late final int Function(
    Pointer<Void>,
    Pointer<NativeFunction<_ConvRowCbNative>>,
    Pointer<NativeFunction<_OpCbNative>>,
    Pointer<Pointer<Void>>,
  ) refreshConversations;
  late final void Function(Pointer<Void>) freeConvSlot;
  late final void Function(Pointer<ImSdkConversationState>) freeConvState;
  late final int Function(Pointer<Void>, Pointer<Utf8>, int, Pointer<NativeFunction<_OpCbNative>>, Pointer<Void>) deleteConversation;
  late final int Function(Pointer<Void>, Pointer<Utf8>, int, Pointer<Utf8>, Pointer<Utf8>, int, Pointer<NativeFunction<_OpCbNative>>, Pointer<Void>) addContact;
  late final int Function(Pointer<Void>, Pointer<Utf8>, Pointer<Utf8>, Pointer<Uint8>, int, int, Pointer<NativeFunction<_OpCbNative>>, Pointer<Void>) clientRequest;
  late final int Function(Pointer<Void>, Pointer<Utf8>, Pointer<Utf8>, Pointer<Utf8>, Pointer<Uint8>, int, int, Pointer<NativeFunction<_OpCbNative>>, Pointer<Void>) clientRequestTo;
  late final int Function(Pointer<Void>, Pointer<Pointer<Utf8>>, int, int, Pointer<NativeFunction<_OpCbNative>>, Pointer<Void>) batchCheckOnlineStatus;
  late final int Function(Pointer<Void>, Pointer<NativeFunction<_PresenceCbNative>>, Pointer<Pointer<Void>>) listenPresence;
  late final void Function(Pointer<ImSdkContactPresenceEvent>) freePresenceEvent;
  late final int Function(Pointer<Void>, Pointer<ImSdkPrivateMedia>, int, Pointer<NativeFunction<_OpCbNative>>, Pointer<Void>) fileSendPrivate;
  late final int Function(Pointer<Void>, int, Pointer<Uint32>, Pointer<Uint64>, Pointer<Uint64>) filePrivateProgress;

  _ImSdkBindings()
      : _lib = Platform.isAndroid
            ? DynamicLibrary.open('libim_net_sdk.so')
            : DynamicLibrary.process(),
        _bridgeLib = Platform.isAndroid
            ? DynamicLibrary.open('libagent_pocket_bridge.so')
            : DynamicLibrary.process() {
    clientVersion = _lib.lookupFunction<
        Int32 Function(Pointer<Utf8>, Uint32),
        int Function(Pointer<Utf8>, int)>('im_sdk_client_version');
    setLogLevel = _lib.lookupFunction<Int32 Function(Int32), int Function(int)>(
        'im_sdk_client_set_log_level');
    installSdkFileLog = _bridgeLib.lookupFunction<
        Int32 Function(Pointer<Utf8>, Int32),
        int Function(Pointer<Utf8>, int)>('agent_pocket_install_sdk_file_log');
    appendRelayLog = _bridgeLib.lookupFunction<
        Void Function(Pointer<Utf8>),
        void Function(Pointer<Utf8>)>('agent_pocket_append_relay_log');
    setSystemNetworkAvailable = _lib.lookupFunction<
        Int32 Function(Pointer<Void>, Int32),
        int Function(Pointer<Void>, int)>('im_sdk_client_set_system_network_available');
    setStorageDir = _lib.lookupFunction<
        Int32 Function(Pointer<Utf8>, Pointer<Utf8>),
        int Function(Pointer<Utf8>, Pointer<Utf8>)>('im_sdk_client_set_storage_directory');
    clearNavSources = _lib.lookupFunction<Int32 Function(), int Function()>(
        'im_sdk_client_clear_nav_sources');
    addNavSource = _lib.lookupFunction<
        Int32 Function(Pointer<Utf8>, Pointer<Utf8>, Int32),
        int Function(Pointer<Utf8>, Pointer<Utf8>, int)>('im_sdk_client_add_nav_source');
    init = _lib.lookupFunction<
        Int32 Function(Pointer<Utf8>, Pointer<Utf8>),
        int Function(Pointer<Utf8>, Pointer<Utf8>)>('im_sdk_client_init');
    createClient = _bridgeLib.lookupFunction<
        Pointer<Void> Function(),
        Pointer<Void> Function()>('agent_pocket_create_client');
    releaseClient = _bridgeLib.lookupFunction<
        Void Function(Pointer<Void>),
        void Function(Pointer<Void>)>('agent_pocket_release_client');
    allocCbSlot = _bridgeLib.lookupFunction<
        Pointer<Void> Function(Pointer<Void>),
        Pointer<Void> Function(Pointer<Void>)>('agent_pocket_alloc_cb_slot');
    freeCbSlot = _bridgeLib.lookupFunction<
        Void Function(Pointer<Void>),
        void Function(Pointer<Void>)>('agent_pocket_free_cb_slot');
    opTrampoline = _bridgeLib.lookup<NativeFunction<_OpCbNative>>('agent_pocket_op_trampoline');
    sessionTrampoline =
        _bridgeLib.lookup<NativeFunction<_SessionCbNative>>('agent_pocket_session_trampoline');
    settingsTrampoline =
        _bridgeLib.lookup<NativeFunction<_SettingsCbNative>>('agent_pocket_settings_trampoline');
    ensureConnTrampoline = _bridgeLib
        .lookup<NativeFunction<_EnsureConnCbNative>>('agent_pocket_ensure_conn_trampoline');
    freeBuf = _lib.lookupFunction<Void Function(Pointer<Void>), void Function(Pointer<Void>)>(
        'im_sdk_client_free_callback_buffer');
    unlisten = _lib.lookupFunction<
        Void Function(Pointer<Void>, Pointer<Void>),
        void Function(Pointer<Void>, Pointer<Void>)>('im_sdk_client_unlisten');
    loggedInUser = _lib.lookupFunction<
        Int32 Function(Pointer<Void>, Pointer<Utf8>, Uint32),
        int Function(Pointer<Void>, Pointer<Utf8>, int)>('im_sdk_client_logged_in_user');
    cancelNativeId = _bridgeLib.lookupFunction<
        Void Function(Pointer<Void>, Uint64),
        void Function(Pointer<Void>, int)>('agent_pocket_cancel_id');
    openUserDb = _lib.lookupFunction<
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
    connect = _lib.lookupFunction<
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
    ensureConnection = _lib.lookupFunction<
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
    watchConnection = _bridgeLib.lookupFunction<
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
    freeConnSnapshot = _bridgeLib.lookupFunction<
        Void Function(Pointer<ImSdkConnectionSnapshot>),
        void Function(Pointer<ImSdkConnectionSnapshot>)>('agent_pocket_free_conn_snapshot');
    disconnect = _lib.lookupFunction<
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
    logout = _lib.lookupFunction<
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
    createUser = _lib.lookupFunction<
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
    signIn = _lib.lookupFunction<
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
    authToken = _lib.lookupFunction<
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
    refreshToken = _lib.lookupFunction<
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
    updateSettings = _lib.lookupFunction<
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
    listenCustom = _bridgeLib.lookupFunction<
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
    freeCustomEvent = _bridgeLib.lookupFunction<
        Void Function(Pointer<ImSdkCustomMessageEvent>),
        void Function(Pointer<ImSdkCustomMessageEvent>)>('agent_pocket_free_custom_event');
    pullCustomMessages = _bridgeLib.lookupFunction<
        Uint64 Function(
          Pointer<Void>,
          Pointer<Utf8>,
          Pointer<Utf8>,
          Int64,
          Int32,
          Int64,
        ),
        int Function(
          Pointer<Void>,
          Pointer<Utf8>,
          Pointer<Utf8>,
          int,
          int,
          int,
        )>('agent_pocket_pull_custom_messages');
    sendCustom = _lib.lookupFunction<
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
    cancelSend = _lib.lookupFunction<
        Int32 Function(Pointer<Void>, Pointer<Utf8>),
        int Function(Pointer<Void>, Pointer<Utf8>)>('im_sdk_message_cancel_send');
    resendMessage = _lib.lookupFunction<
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
    recallMessage = _lib.lookupFunction<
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
    deleteMessage = _lib.lookupFunction<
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
    editMessage = _lib.lookupFunction<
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
    markConversationRead = _lib.lookupFunction<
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
    refreshConversations = _bridgeLib.lookupFunction<
        Uint64 Function(
          Pointer<Void>,
          Pointer<NativeFunction<_ConvRowCbNative>>,
          Pointer<NativeFunction<_OpCbNative>>,
          Pointer<Pointer<Void>>,
        ),
        int Function(
          Pointer<Void>,
          Pointer<NativeFunction<_ConvRowCbNative>>,
          Pointer<NativeFunction<_OpCbNative>>,
          Pointer<Pointer<Void>>,
        )>('agent_pocket_refresh_conversations');
    freeConvSlot = _bridgeLib.lookupFunction<
        Void Function(Pointer<Void>),
        void Function(Pointer<Void>)>('agent_pocket_free_conv_slot');
    freeConvState = _bridgeLib.lookupFunction<
        Void Function(Pointer<ImSdkConversationState>),
        void Function(Pointer<ImSdkConversationState>)>('agent_pocket_free_conv_state');
    deleteConversation = _lib.lookupFunction<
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
    addContact = _lib.lookupFunction<
        Uint64 Function(Pointer<Void>, Pointer<Utf8>, Int32, Pointer<Utf8>, Pointer<Utf8>, Int64, Pointer<NativeFunction<_OpCbNative>>, Pointer<Void>),
        int Function(Pointer<Void>, Pointer<Utf8>, int, Pointer<Utf8>, Pointer<Utf8>, int, Pointer<NativeFunction<_OpCbNative>>, Pointer<Void>)>('im_sdk_contact_add_contact');
    clientRequest = _lib.lookupFunction<
        Uint64 Function(Pointer<Void>, Pointer<Utf8>, Pointer<Utf8>, Pointer<Uint8>, Uint32, Int64, Pointer<NativeFunction<_OpCbNative>>, Pointer<Void>),
        int Function(Pointer<Void>, Pointer<Utf8>, Pointer<Utf8>, Pointer<Uint8>, int, int, Pointer<NativeFunction<_OpCbNative>>, Pointer<Void>)>('im_sdk_client_request');
    clientRequestTo = _lib.lookupFunction<
        Uint64 Function(Pointer<Void>, Pointer<Utf8>, Pointer<Utf8>, Pointer<Utf8>, Pointer<Uint8>, Uint32, Int64, Pointer<NativeFunction<_OpCbNative>>, Pointer<Void>),
        int Function(Pointer<Void>, Pointer<Utf8>, Pointer<Utf8>, Pointer<Utf8>, Pointer<Uint8>, int, int, Pointer<NativeFunction<_OpCbNative>>, Pointer<Void>)>('im_sdk_client_request_to');
    batchCheckOnlineStatus = _lib.lookupFunction<
        Uint64 Function(Pointer<Void>, Pointer<Pointer<Utf8>>, Uint32, Int64, Pointer<NativeFunction<_OpCbNative>>, Pointer<Void>),
        int Function(Pointer<Void>, Pointer<Pointer<Utf8>>, int, int, Pointer<NativeFunction<_OpCbNative>>, Pointer<Void>)>('im_sdk_contact_batch_check_online_status');
    listenPresence = _bridgeLib.lookupFunction<
        Int32 Function(Pointer<Void>, Pointer<NativeFunction<_PresenceCbNative>>, Pointer<Pointer<Void>>),
        int Function(Pointer<Void>, Pointer<NativeFunction<_PresenceCbNative>>, Pointer<Pointer<Void>>)>('agent_pocket_listen_presence');
    freePresenceEvent = _bridgeLib.lookupFunction<
        Void Function(Pointer<ImSdkContactPresenceEvent>),
        void Function(Pointer<ImSdkContactPresenceEvent>)>('agent_pocket_free_presence_event');
    fileSendPrivate = _lib.lookupFunction<
        Uint64 Function(Pointer<Void>, Pointer<ImSdkPrivateMedia>, Int64, Pointer<NativeFunction<_OpCbNative>>, Pointer<Void>),
        int Function(Pointer<Void>, Pointer<ImSdkPrivateMedia>, int, Pointer<NativeFunction<_OpCbNative>>, Pointer<Void>)>('im_sdk_file_send_private');
    filePrivateProgress = _lib.lookupFunction<
        Int32 Function(Pointer<Void>, Uint64, Pointer<Uint32>, Pointer<Uint64>, Pointer<Uint64>),
        int Function(Pointer<Void>, int, Pointer<Uint32>, Pointer<Uint64>, Pointer<Uint64>)>('im_sdk_file_private_progress');
  }
}
