// Domain models and port interface for the IM Relay SDK (`im_net_sdk`).
// Pure Dart — zero `dart:ffi` dependency.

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
  final int convMaxSeq;

  ConversationRow({
    required this.conversationId,
    required this.targetId,
    required this.conversationType,
    required this.updatedAtMs,
    required this.source,
    this.convMaxSeq = 0,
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

class ContactPresenceEvent {
  final String userId;
  final bool isOnline;

  const ContactPresenceEvent({
    required this.userId,
    required this.isOnline,
  });
}

class ContactEntry {
  final String userId;
  final String nickname;
  final String remark;
  final bool online;

  const ContactEntry({
    required this.userId,
    this.nickname = '',
    this.remark = '',
    this.online = false,
  });
}

class SentFriendRequestEntry {
  final int requestId;
  final String targetId;
  final String message;
  final String reason;
  final int status; // 0 PENDING, 1 ACCEPTED, 2 REJECTED, 3 EXPIRED, 4 CANCELLED
  final int requestTimeMs;

  const SentFriendRequestEntry({
    required this.requestId,
    required this.targetId,
    this.message = '',
    this.reason = '',
    this.status = 0,
    this.requestTimeMs = 0,
  });
}

/// Matches `im_sdk_private_media_t.kind` in `im_sdk/file.h`.
enum PrivateMediaKind {
  file(1, 'file'),
  image(2, 'image'),
  video(3, 'video'),
  voice(4, 'voice');

  const PrivateMediaKind(this.sdkCode, this.wireName);
  final int sdkCode;
  final String wireName;

  static PrivateMediaKind fromWireName(String raw) {
    for (final v in values) {
      if (v.wireName == raw) return v;
    }
    return PrivateMediaKind.file;
  }
}

/// Progress snapshot reported by `im_sdk_file_private_progress`.
class MediaUploadProgress {
  /// 0 = preparing, 1 = original, 2 = thumbnail.
  final int role;
  final int transferred;
  final int total;

  const MediaUploadProgress({
    required this.role,
    required this.transferred,
    required this.total,
  });

  double get fraction => total > 0 ? (transferred / total).clamp(0.0, 1.0) : 0.0;
}

/// Remote coordinates returned after uploading an ordinary chat attachment
/// via `FILE/prepareUpload` + OSS upload + `CONTACT/send` (`FILE_MESSAGE`).
class UploadedMediaDescriptor {
  final String fileUrl;
  final String serverMsgId;
  final int conversationSeq;
  final String conversationId;
  final String mediaRole;

  const UploadedMediaDescriptor({
    this.fileUrl = '',
    this.serverMsgId = '',
    this.conversationSeq = 0,
    this.conversationId = '',
    this.mediaRole = 'fileUrl',
  });

  bool get hasChatAttachmentRef =>
      fileUrl.isNotEmpty && serverMsgId.isNotEmpty && conversationSeq > 0;
}

/// Parameters for `ImRelaySdk.sendPrivateMedia` (ordinary chat OSS attachment channel).
class PrivateMediaUploadRequest {
  final PrivateMediaKind kind;
  final String peer;
  final String conversationId;
  final String clientMsgId;
  final String sourcePath;
  final String displayName;
  final String mimeType;
  final String thumbnailPath;
  final String thumbnailMimeType;
  final int width;
  final int height;
  final int durationMs;
  final void Function(UploadedMediaDescriptor uploaded)? onUploaded;

  const PrivateMediaUploadRequest({
    required this.kind,
    required this.peer,
    required this.conversationId,
    required this.clientMsgId,
    required this.sourcePath,
    required this.displayName,
    required this.mimeType,
    this.thumbnailPath = '',
    this.thumbnailMimeType = '',
    this.width = 0,
    this.height = 0,
    this.durationMs = 0,
    this.onUploaded,
  });
}

/// Local draft attachment queued in the composer before uploading.
class OutgoingAttachment {
  final String localId;
  final PrivateMediaKind kind;
  final String localPath;
  final String name;
  final String mime;
  final int size;
  final int width;
  final int height;
  final int durationMs;

  const OutgoingAttachment({
    required this.localId,
    required this.kind,
    required this.localPath,
    required this.name,
    required this.mime,
    this.size = 0,
    this.width = 0,
    this.height = 0,
    this.durationMs = 0,
  });

  bool get isImage => kind == PrivateMediaKind.image;
  bool get isVideo => kind == PrivateMediaKind.video;
}

/// Attachment persisted on a chat message and sent in `task.submit` / `session.create`.
class ChatAttachment {
  final String kind; // "image" | "video" | "file"
  final String clientMsgId;
  final String senderId;
  final String conversationId;
  final String peer;
  final String name;
  final String mime;
  final int size;
  final int width;
  final int height;
  final int durationMs;
  final String localPath;
  final String fileUrl;
  final String serverMsgId;
  final int conversationSeq;
  final String mediaRole;

  const ChatAttachment({
    required this.kind,
    required this.clientMsgId,
    required this.senderId,
    required this.conversationId,
    required this.peer,
    required this.name,
    required this.mime,
    this.size = 0,
    this.width = 0,
    this.height = 0,
    this.durationMs = 0,
    this.localPath = '',
    this.fileUrl = '',
    this.serverMsgId = '',
    this.conversationSeq = 0,
    this.mediaRole = '',
  });

  bool get isImage => kind == 'image';
  bool get isVideo => kind == 'video';

  /// Wire payload for `task.submit` / `session.create` `attachments[]` contract.
  Map<String, dynamic> toWireJson() => {
        'kind': kind,
        'client_msg_id': clientMsgId,
        'sender_id': senderId,
        'conversation_id': conversationId,
        'peer': peer,
        'name': name,
        'mime': mime,
        if (size > 0) 'size': size,
        if (width > 0) 'width': width,
        if (height > 0) 'height': height,
        if (durationMs > 0) 'duration_ms': durationMs,
        if (fileUrl.isNotEmpty) 'file_url': fileUrl,
        if (serverMsgId.isNotEmpty) 'server_msg_id': serverMsgId,
        if (conversationSeq > 0) 'conversation_seq': conversationSeq,
        if (mediaRole.isNotEmpty) 'media_role': mediaRole,
      };

  /// Local cache JSON (retains `local_path` for offline thumbnail preview).
  Map<String, dynamic> toJson() => {
        ...toWireJson(),
        if (localPath.isNotEmpty) 'local_path': localPath,
      };

  factory ChatAttachment.fromJson(Map<String, dynamic> j) => ChatAttachment(
        kind: (j['kind'] ?? 'file').toString(),
        clientMsgId: (j['client_msg_id'] ?? '').toString(),
        senderId: (j['sender_id'] ?? '').toString(),
        conversationId: (j['conversation_id'] ?? '').toString(),
        peer: (j['peer'] ?? '').toString(),
        name: (j['name'] ?? '').toString(),
        mime: (j['mime'] ?? '').toString(),
        size: (j['size'] as num?)?.toInt() ?? 0,
        width: (j['width'] as num?)?.toInt() ?? 0,
        height: (j['height'] as num?)?.toInt() ?? 0,
        durationMs: (j['duration_ms'] as num?)?.toInt() ?? 0,
        localPath: (j['local_path'] ?? '').toString(),
        fileUrl: (j['file_url'] ?? '').toString(),
        serverMsgId: (j['server_msg_id'] ?? '').toString(),
        conversationSeq: (j['conversation_seq'] as num?)?.toInt() ?? 0,
        mediaRole: (j['media_role'] ?? '').toString(),
      );
}

/// Active media upload status observed by the session composer UI.
class MediaUploadStatus {
  final String sessionLocalId;
  final int currentIndex;
  final int totalCount;
  final String currentName;
  final double progress;
  final String phaseLabel;

  const MediaUploadStatus({
    required this.sessionLocalId,
    required this.currentIndex,
    required this.totalCount,
    required this.currentName,
    required this.progress,
    required this.phaseLabel,
  });
}

/// Outcome returned when sending a message with media attachments.
class MediaSendResult {
  final bool ok;
  final String errorMessage;
  final bool entryAdded;

  const MediaSendResult({
    required this.ok,
    this.errorMessage = '',
    this.entryAdded = false,
  });
}

/// Optional capability implemented by real native SDK transports to propagate
/// OS-level network reachability (`im_sdk_client_set_system_network_available`)
/// and write Flutter-side trace lines into the unified native rolling `relay.log`.
abstract interface class SystemNetworkAwareRelay {
  void setSystemNetworkAvailable(bool available);
  void appendRelayLog(String line);
}

/// Optional capability implemented by real native SDK transports to pull missed
/// persisted `CUSTOM` messages after a cursor (`im_sdk_message_pull_messages`)
/// and replay them into `customMessages`.
abstract interface class OfflineCustomPullRelay {
  int pullCustomMessages({
    required String peerUid,
    String conversationId = '',
    required int lastConvSeq,
    int limit = 50,
    int timeoutMs = 10000,
  });
}

abstract interface class ImRelaySdk {
  Stream<CustomMessageEvent> get customMessages;
  Stream<ConnectionSnapshot> get connectionSnapshots;
  Stream<ContactPresenceEvent> get presenceEvents;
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
  Future<void> configureFriendOnlyPrivacy();
  Future<void> sendCustom({
    required String toUid,
    required Map<String, dynamic> envelope,
    bool needPersist = true,
  });
  Future<void> sendPrivateMedia(
    PrivateMediaUploadRequest request, {
    int timeoutMs = 120000,
    void Function(MediaUploadProgress progress)? onProgress,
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
  Future<void> sendFriendRequest(String targetUserId, String message);
  Future<void> removeContact(String targetUserId);
  Future<void> setContactRemark(String targetUserId, String remark);
  Future<List<ContactEntry>> listContacts();
  Future<List<SentFriendRequestEntry>> listSentFriendRequests({int status = 2});
  Future<Map<String, bool>> batchCheckOnlineStatus(List<String> userIds);
  void dispose();
}
