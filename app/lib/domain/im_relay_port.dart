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
