import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agent_pocket_app/src/im_sdk_ffi.dart';
import 'package:agent_pocket_app/src/pocket_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _SpyRelaySdk implements ImRelaySdk {
  final StreamController<CustomMessageEvent> _incoming =
      StreamController<CustomMessageEvent>.broadcast();
  final StreamController<ConnectionSnapshot> _conn =
      StreamController<ConnectionSnapshot>.broadcast();

  final List<String> calls = [];
  final List<Map<String, dynamic>> sentEnvelopes = [];

  String signedInUid = 'u_alice';
  bool failNextSend = false;
  EnsureConnectionOutcome nextEnsureOutcome = EnsureConnectionOutcome.healthy;

  @override
  Stream<CustomMessageEvent> get customMessages => _incoming.stream;

  @override
  Stream<ConnectionSnapshot> get connectionSnapshots => _conn.stream;

  void emitSnapshot(ConnectionSnapshot snap) => _conn.add(snap);

  void emitCustom(CustomMessageEvent ev) => _incoming.add(ev);

  @override
  String sdkVersion() => 'spy-1.0.0';

  @override
  Future<void> initialize({
    required String storageDir,
    required String appId,
    required String clientSecret,
    required String navUrl,
  }) async {
    calls.add('initialize');
  }

  @override
  Future<void> openUserDb(String userId) async {
    calls.add('openUserDb:$userId');
  }

  @override
  String loggedInUser() => signedInUid;

  @override
  Future<void> connect() async {
    calls.add('connect');
  }

  @override
  Future<EnsureConnectionOutcome> ensureConnection({
    int reason = 0,
    int timeoutMs = 12000,
  }) async {
    calls.add('ensureConnection:$reason');
    return nextEnsureOutcome;
  }

  @override
  Future<void> logout() async => calls.add('logout');

  @override
  Future<void> disconnect() async => calls.add('disconnect');

  @override
  Future<void> createUser(String account, String password, String nickname) async =>
      calls.add('createUser');

  @override
  Future<AuthSessionResult> signInWithSession(String account, String password) async {
    calls.add('signInWithSession:$account');
    return AuthSessionResult(
      userId: signedInUid,
      accessToken: 'at_pw',
      refreshToken: 'rt_pw',
      expiresAt: DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
    );
  }

  @override
  Future<AuthSessionResult> authWithToken(String accessToken) async {
    calls.add('authWithToken:$accessToken');
    return AuthSessionResult(
      userId: signedInUid,
      accessToken: accessToken,
      expiresAt: DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
    );
  }

  @override
  Future<AuthSessionResult> refreshToken(String userId, String refreshToken) async {
    calls.add('refreshToken:$refreshToken');
    return AuthSessionResult(
      userId: userId,
      accessToken: 'at_refreshed',
      refreshToken: 'rt_refreshed',
      expiresAt: DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
    );
  }

  @override
  Future<String> signIn(String account, String password) async =>
      (await signInWithSession(account, password)).userId;

  @override
  Future<void> configureFriendOnlyPrivacy() async {
    calls.add('configureFriendOnlyPrivacy');
  }

  @override
  Future<void> sendCustom({
    required String toUid,
    required Map<String, dynamic> envelope,
    bool needPersist = true,
  }) async {
    if (failNextSend) {
      failNextSend = false;
      throw StateError('network down');
    }
    sentEnvelopes.add({'to': toUid, 'envelope': envelope, 'needPersist': needPersist});
  }

  @override
  Future<void> sendPrivateMedia(
    PrivateMediaUploadRequest request, {
    int timeoutMs = 120000,
    void Function(MediaUploadProgress progress)? onProgress,
  }) async {}

  @override
  bool cancelSend(String clientMsgId) {
    calls.add('cancelSend:$clientMsgId');
    return true;
  }

  @override
  void cancelOperation(int operationId) => calls.add('cancelOp:$operationId');

  @override
  Future<void> resendMessage(String messageId) async => calls.add('resend:$messageId');

  @override
  Future<void> recallMessage(String serverMsgId) async => calls.add('recall:$serverMsgId');

  @override
  Future<void> deleteMessage(String serverMsgId) async => calls.add('delete:$serverMsgId');

  @override
  Future<void> editMessage(String originalMsgId, String editedContent) async =>
      calls.add('edit:$originalMsgId:$editedContent');

  @override
  Future<void> markConversationRead(String conversationId) async =>
      calls.add('markRead:$conversationId');

  @override
  Future<List<ConversationRow>> refreshConversations() async => const [];

  @override
  Future<void> deleteConversation(String conversationId) async {}

  @override
  Stream<ContactPresenceEvent> get presenceEvents => const Stream<ContactPresenceEvent>.empty();

  @override
  Future<void> sendFriendRequest(String targetUserId, String message) async {}
  @override
  Future<void> removeContact(String targetUserId) async {}
  @override
  Future<void> setContactRemark(String targetUserId, String remark) async {}
  @override
  Future<List<ContactEntry>> listContacts() async => const [];
  @override
  Future<List<SentFriendRequestEntry>> listSentFriendRequests({int status = 2}) async => const [];

  @override
  Future<Map<String, bool>> batchCheckOnlineStatus(List<String> userIds) async => const {};

  @override
  void dispose() {
    _incoming.close();
    _conn.close();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('agent_pocket_im_test_');
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() async {
    await Future<void>.delayed(const Duration(milliseconds: 25));
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('reuses valid access token on cold start without password sign-in and stays non-syncing', () async {
    final futureExp = DateTime.now().millisecondsSinceEpoch ~/ 1000 + 7200;
    SharedPreferences.setMockInitialValues({
      'phone_account': 'alice',
      'phone_password': 'secret',
      'phone_uid': 'u_alice',
      'im_access_token': 'at_cached',
      'im_refresh_token': 'rt_cached',
      'im_token_expires_at': futureExp,
      'im_friend_only_privacy_done_u_alice': true,
      'paired_machines_u_alice': jsonEncode([
        {'node_uid': 'mac_1', 'host_name': 'MacBook'},
      ]),
      'paired_node_uid_u_alice': 'mac_1',
    });

    final sdk = _SpyRelaySdk();
    final ctrl = PocketController(
      sdk: sdk,
      docsDirProvider: () async => tempDir,
      clientSecretOverride: 'test_secret',
    );
    await ctrl.bootstrap();

    expect(ctrl.relayReady, isTrue);
    expect(ctrl.syncing, isFalse);
    expect(sdk.calls, contains('openUserDb:u_alice'));
    expect(sdk.calls, contains('authWithToken:at_cached'));
    expect(sdk.calls.where((c) => c.startsWith('signInWithSession')), isEmpty);
    expect(sdk.calls.where((c) => c == 'configureFriendOnlyPrivacy'), isEmpty);

    // Foreground resume when connection is healthy does not trigger re-login or syncing spinner.
    sdk.nextEnsureOutcome = EnsureConnectionOutcome.healthy;
    await ctrl.onAppResumed();
    expect(sdk.calls, contains('ensureConnection:0'));
    expect(ctrl.syncing, isFalse);

    // Connection watch snapshot drives real availability state.
    sdk.emitSnapshot(const ConnectionSnapshot(availability: SdkAvailability.reconnecting));
    await Future<void>.delayed(Duration.zero);
    expect(ctrl.sdkAvailability, SdkAvailability.reconnecting);

    sdk.emitSnapshot(const ConnectionSnapshot(availability: SdkAvailability.online));
    await Future<void>.delayed(Duration.zero);
    expect(ctrl.sdkAvailability, SdkAvailability.online);
    expect(ctrl.relayReady, isTrue);

    ctrl.dispose();
  });

  test('refreshes expired access token using refresh_token before falling back', () async {
    final pastExp = DateTime.now().millisecondsSinceEpoch ~/ 1000 - 120;
    SharedPreferences.setMockInitialValues({
      'phone_account': 'alice',
      'phone_password': 'secret',
      'phone_uid': 'u_alice',
      'im_access_token': 'at_old',
      'im_refresh_token': 'rt_valid',
      'im_token_expires_at': pastExp,
    });

    final sdk = _SpyRelaySdk();
    final ctrl = PocketController(
      sdk: sdk,
      docsDirProvider: () async => tempDir,
      clientSecretOverride: 'test_secret',
    );
    await ctrl.bootstrap();

    expect(sdk.calls, contains('refreshToken:rt_valid'));
    expect(sdk.calls, contains('authWithToken:at_refreshed'));
    expect(sdk.calls.where((c) => c.startsWith('signInWithSession')), isEmpty);
    ctrl.dispose();
  });

  test('supports IM message lifecycle: correlate server id, cancel, resend, edit, recall, delete', () async {
    SharedPreferences.setMockInitialValues({
      'phone_account': 'alice',
      'phone_password': 'secret',
      'phone_uid': 'u_alice',
      'im_access_token': 'at_ok',
      'im_token_expires_at': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
      'paired_machines_u_alice': jsonEncode([
        {'node_uid': 'mac_1', 'host_name': 'MacBook'},
      ]),
      'paired_node_uid_u_alice': 'mac_1',
    });

    final sdk = _SpyRelaySdk();
    final ctrl = PocketController(
      sdk: sdk,
      docsDirProvider: () async => tempDir,
      clientSecretOverride: 'test_secret',
    );
    await ctrl.bootstrap();

    final sess = PocketSession(
      localId: 's_1',
      runtimeSessionId: 'rt_1',
      machineUid: 'mac_1',
      machineName: 'MacBook',
      toolId: 'codex',
      projectName: 'Demo',
      cwd: '/tmp',
      title: 'Demo',
      updatedAt: '刚刚',
    );
    ctrl.sessions.add(sess);
    ctrl.activeSession = sess;

    // 1) Failed send -> resend via IM SDK
    sdk.failNextSend = true;
    await ctrl.sendInActiveSession('first prompt');
    final failedMsg = sess.messages.last;
    expect(failedMsg.status, 3);
    await ctrl.resendFailedMessage(sess, failedMsg);
    expect(failedMsg.status, 2);
    expect(sdk.calls.any((c) => c.startsWith('resend:')), isTrue);

    // 2) Correlate outgoing echo to attach IM server messageId -> edit -> recall -> delete
    sdk.emitCustom(CustomMessageEvent(
      messageId: 'srv_msg_99',
      conversationId: 'conv_1',
      clientNonce: failedMsg.clientNonce,
      senderUserId: 'u_alice',
      targetId: 'mac_1',
      direction: 0,
      customData: jsonEncode({'id': failedMsg.clientNonce, 'kind': 'task.submit'}),
      serverSeq: 42,
      isPersistent: true,
    ));
    await Future<void>.delayed(Duration.zero);
    expect(failedMsg.messageId, 'srv_msg_99');

    await ctrl.editChatMessage(sess, failedMsg, 'edited prompt');
    expect(failedMsg.text, 'edited prompt');
    expect(failedMsg.edited, isTrue);
    expect(sdk.calls, contains('edit:srv_msg_99:edited prompt'));

    await ctrl.recallChatMessage(sess, failedMsg);
    expect(failedMsg.recalled, isTrue);
    expect(sdk.calls, contains('recall:srv_msg_99'));

    await ctrl.deleteChatMessage(sess, failedMsg);
    expect(sess.messages, isNot(contains(failedMsg)));
    expect(sdk.calls, contains('delete:srv_msg_99'));

    // 3) Cancel sending message
    final sendingMsg = ChatEntry(
      kind: MessageKind.user,
      text: 'pending',
      clientNonce: 'submit_123',
      status: 1,
    );
    sess.messages.add(sendingMsg);
    ctrl.cancelSendingMessage(sess, sendingMsg);
    expect(sendingMsg.status, 4);
    expect(sdk.calls, contains('cancelSend:submit_123'));

    ctrl.dispose();
  });

  test('createSession marks first message failed on send error and supports resend', () async {
    SharedPreferences.setMockInitialValues({
      'phone_account': 'alice',
      'phone_password': 'secret',
      'phone_uid': 'u_alice',
      'im_access_token': 'at_ok',
      'im_token_expires_at': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
      'paired_machines_u_alice': jsonEncode([
        {'node_uid': 'mac_1', 'host_name': 'MacBook'},
      ]),
      'paired_node_uid_u_alice': 'mac_1',
    });

    final sdk = _SpyRelaySdk();
    final ctrl = PocketController(
      sdk: sdk,
      docsDirProvider: () async => tempDir,
      clientSecretOverride: 'test_secret',
    );
    await ctrl.bootstrap();

    sdk.failNextSend = true;
    final sess = await ctrl.createSession(
      toolId: 'codex',
      cwd: '/tmp/demo',
      prompt: 'hello create',
    );
    expect(sess, isNotNull);
    expect(sess!.messages.length, 1);
    expect(sess.messages.first.status, 3);
    expect(sess.messages.first.clientNonce, startsWith('create_'));
    expect(sess.running, isFalse);

    await ctrl.resendFailedMessage(sess, sess.messages.first);
    expect(sess.messages.first.status, 2);
    expect(sess.running, isTrue);

    ctrl.dispose();
  });

  test('marks message failed if desktop does not ack in time, and upgrades to delivered on task.ack', () async {
    SharedPreferences.setMockInitialValues({
      'phone_account': 'alice',
      'phone_password': 'secret',
      'phone_uid': 'u_alice',
      'im_access_token': 'at_ok',
      'im_token_expires_at': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
      'paired_machines_u_alice': jsonEncode([
        {'node_uid': 'mac_1', 'host_name': 'MacBook'},
      ]),
      'paired_node_uid_u_alice': 'mac_1',
    });

    final sdk = _SpyRelaySdk();
    final ctrl = PocketController(
      sdk: sdk,
      docsDirProvider: () async => tempDir,
      clientSecretOverride: 'test_secret',
      deliveryAckTimeout: const Duration(milliseconds: 60),
    );
    await ctrl.bootstrap();

    final sess = PocketSession(
      localId: 's_ack',
      runtimeSessionId: 'rt_ack',
      machineUid: 'mac_1',
      machineName: 'MacBook',
      toolId: 'codex',
      projectName: 'Demo',
      cwd: '/tmp',
      title: 'Demo',
      updatedAt: '刚刚',
    );
    ctrl.sessions.add(sess);
    ctrl.activeSession = sess;

    // 1) No desktop ack within timeout -> status transitions 2 -> 3 (failed)
    await ctrl.sendInActiveSession('sent while mac asleep');
    final timedOutMsg = sess.messages.last;
    expect(timedOutMsg.status, 2);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(timedOutMsg.status, 3);
    expect(sess.running, isFalse);

    // 2) Desktop replies task.ack before timeout -> status transitions 2 -> 5 (delivered)
    await ctrl.sendInActiveSession('sent while mac awake');
    final ackedMsg = sess.messages.last;
    expect(ackedMsg.status, 2);
    sdk.emitCustom(CustomMessageEvent(
      messageId: 'ack_1',
      conversationId: 'conv_1',
      clientNonce: '',
      senderUserId: 'mac_1',
      targetId: 'u_alice',
      direction: 1,
      customData: jsonEncode({
        'v': 1,
        'kind': 'task.ack',
        'payload': {
          'session_id': 's_ack',
          'runtime_session_id': 'rt_ack',
          'mode': 'cli',
        },
      }),
      serverSeq: 50,
      isPersistent: false,
    ));
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(ackedMsg.status, 5);

    ctrl.dispose();
  });

  test('session.history preserves unsynced local failed/pending messages and deduplicates synced ones', () async {
    SharedPreferences.setMockInitialValues({
      'phone_account': 'alice',
      'phone_password': 'secret',
      'phone_uid': 'u_alice',
      'im_access_token': 'at_ok',
      'im_token_expires_at': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
      'paired_machines_u_alice': jsonEncode([
        {'node_uid': 'mac_1', 'host_name': 'MacBook'},
      ]),
      'paired_node_uid_u_alice': 'mac_1',
    });

    final sdk = _SpyRelaySdk();
    final ctrl = PocketController(
      sdk: sdk,
      docsDirProvider: () async => tempDir,
      clientSecretOverride: 'test_secret',
      deliveryAckTimeout: const Duration(seconds: 5),
    );
    await ctrl.bootstrap();

    final sess = PocketSession(
      localId: 's_hist',
      runtimeSessionId: 'rt_hist',
      machineUid: 'mac_1',
      machineName: 'MacBook',
      toolId: 'codex',
      projectName: 'Demo',
      cwd: '/tmp',
      title: 'Demo',
      updatedAt: '刚刚',
    );
    ctrl.sessions.add(sess);
    ctrl.activeSession = sess;

    sdk.failNextSend = true;
    await ctrl.sendInActiveSession('failed prompt');
    expect(sess.messages.last.status, 3);

    await ctrl.sendInActiveSession('awaiting ack prompt');
    expect(sess.messages.last.status, 2);

    // Remote history only has an older turn -> both local unsynced messages must survive
    sdk.emitCustom(CustomMessageEvent(
      messageId: 'hist_1',
      conversationId: 'conv_1',
      clientNonce: '',
      senderUserId: 'mac_1',
      targetId: 'u_alice',
      direction: 1,
      customData: jsonEncode({
        'v': 1,
        'kind': 'session.history',
        'payload': {
          'session_id': 's_hist',
          'runtime_session_id': 'rt_hist',
          'running': false,
          'messages': [
            {'role': 'user', 'text': 'old question'},
            {'role': 'assistant', 'text': 'old answer'},
          ],
        },
      }),
      serverSeq: 60,
      isPersistent: false,
    ));
    await Future<void>.delayed(Duration.zero);

    expect(
      sess.messages.map((m) => m.text).toList(),
      ['old question', 'old answer', 'failed prompt', 'awaiting ack prompt'],
    );
    expect(sess.messages[2].status, 3);
    expect(sess.running, isTrue);

    // Next remote history includes 'awaiting ack prompt' -> deduplicated, while failed prompt stays
    sdk.emitCustom(CustomMessageEvent(
      messageId: 'hist_2',
      conversationId: 'conv_1',
      clientNonce: '',
      senderUserId: 'mac_1',
      targetId: 'u_alice',
      direction: 1,
      customData: jsonEncode({
        'v': 1,
        'kind': 'session.history',
        'payload': {
          'session_id': 's_hist',
          'runtime_session_id': 'rt_hist',
          'running': false,
          'messages': [
            {'role': 'user', 'text': 'old question'},
            {'role': 'assistant', 'text': 'old answer'},
            {'role': 'user', 'text': 'awaiting ack prompt'},
          ],
        },
      }),
      serverSeq: 61,
      isPersistent: false,
    ));
    await Future<void>.delayed(Duration.zero);

    expect(
      sess.messages.map((m) => m.text).toList(),
      ['old question', 'old answer', 'awaiting ack prompt', 'failed prompt'],
    );
    expect(sess.messages.last.status, 3);
    expect(sess.running, isFalse);

    ctrl.dispose();
  });
}
