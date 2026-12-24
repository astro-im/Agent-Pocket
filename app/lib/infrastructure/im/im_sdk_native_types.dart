part of '../../src/im_sdk_ffi.dart';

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

final class ImSdkContactPresenceEvent extends Struct {
  @Uint32()
  external int structSize;
  external Pointer<Utf8> userId;
  @Int32()
  external int isOnline;
}

typedef _PresenceCbNative = Void Function(
  Pointer<ImSdkContactPresenceEvent> ev,
  Pointer<Void> userData,
);

typedef _EnsureConnCbNative = Void Function(
  Uint64 opId,
  Int32 outcome,
  Pointer<ImSdkConnectionSnapshot> snap,
  Pointer<Void> error,
  Pointer<Void> userData,
);

/// Matches `im_sdk_private_media_t` in `include/im_sdk/file.h`.
final class ImSdkPrivateMedia extends Struct {
  @Uint32()
  external int structSize;
  @Int32()
  external int kind;
  external Pointer<Utf8> peer;
  external Pointer<Utf8> conversationId;
  external Pointer<Utf8> clientMsgId;
  external Pointer<Utf8> sourcePath;
  external Pointer<Utf8> displayName;
  external Pointer<Utf8> mimeType;
  external Pointer<Utf8> thumbnailPath;
  external Pointer<Utf8> thumbnailMimeType;
  @Uint32()
  external int width;
  @Uint32()
  external int height;
  @Uint64()
  external int durationMs;
}
