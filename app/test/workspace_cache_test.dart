import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agent_pocket_app/src/im_sdk_ffi.dart';
import 'package:agent_pocket_app/src/pocket_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeRelaySdk implements ImRelaySdk {
  final StreamController<CustomMessageEvent> _incoming =
      StreamController<CustomMessageEvent>.broadcast();
  final StreamController<ConnectionSnapshot> _conn =
      StreamController<ConnectionSnapshot>.broadcast();
  final List<Map<String, dynamic>> sentEnvelopes = [];

  bool failConnect = false;
  String signedInUid = 'phone_u1';
  List<ConversationRow> conversations = [];

  @override
  Stream<CustomMessageEvent> get customMessages => _incoming.stream;

  @override
  Stream<ConnectionSnapshot> get connectionSnapshots => _conn.stream;

  void emitCustom({
    required String senderUserId,
    required Map<String, dynamic> envelope,
    String messageId = '',
    String conversationId = 'conv_1',
    int serverSeq = 1,
  }) {
    _incoming.add(CustomMessageEvent(
      messageId: messageId,
      conversationId: conversationId,
      senderUserId: senderUserId,
      targetId: signedInUid,
      customData: jsonEncode(envelope),
      serverSeq: serverSeq,
      isPersistent: true,
    ));
  }

  @override
  String sdkVersion() => 'fake-1.0.0';

  @override
  Future<void> initialize({
    required String storageDir,
    required String appId,
    required String clientSecret,
    required String navUrl,
  }) async {}

  @override
  Future<void> openUserDb(String userId) async {}

  @override
  String loggedInUser() => signedInUid;

  @override
  Future<void> connect() async {
    if (failConnect) {
      throw const SocketException('offline');
    }
  }

  @override
  Future<EnsureConnectionOutcome> ensureConnection({
    int reason = 0,
    int timeoutMs = 12000,
  }) async =>
      failConnect ? EnsureConnectionOutcome.failed : EnsureConnectionOutcome.healthy;

  @override
  Future<void> logout() async {}

  @override
  Future<void> disconnect() async {}

  @override
  Future<void> createUser(String account, String password, String nickname) async {}

  @override
  Future<AuthSessionResult> signInWithSession(String account, String password) async =>
      AuthSessionResult(userId: signedInUid, accessToken: 'at_1', refreshToken: 'rt_1');

  @override
  Future<AuthSessionResult> authWithToken(String accessToken) async =>
      AuthSessionResult(userId: signedInUid, accessToken: accessToken);

  @override
  Future<AuthSessionResult> refreshToken(String userId, String refreshToken) async =>
      AuthSessionResult(userId: userId, accessToken: 'at_refreshed', refreshToken: refreshToken);

  @override
  Future<String> signIn(String account, String password) async => signedInUid;

  @override
  Future<void> configureFriendOnlyPrivacy() async {}

  @override
  Future<void> sendCustom({
    required String toUid,
    required Map<String, dynamic> envelope,
    bool needPersist = true,
  }) async {
    sentEnvelopes.add({'to': toUid, 'envelope': envelope, 'needPersist': needPersist});
  }

  @override
  Future<void> sendPrivateMedia(
    PrivateMediaUploadRequest request, {
    int timeoutMs = 120000,
    void Function(MediaUploadProgress progress)? onProgress,
  }) async {}

  @override
  bool cancelSend(String clientMsgId) => true;

  @override
  void cancelOperation(int operationId) {}

  @override
  Future<void> resendMessage(String messageId) async {}

  @override
  Future<void> recallMessage(String serverMsgId) async {}

  @override
  Future<void> deleteMessage(String serverMsgId) async {}

  @override
  Future<void> editMessage(String originalMsgId, String editedContent) async {}

  @override
  Future<void> markConversationRead(String conversationId) async {}

  @override
  Future<List<ConversationRow>> refreshConversations() async => conversations;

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
    tempDir = await Directory.systemTemp.createTemp('agent_pocket_cache_test_');
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('persists sessions, messages, tools, projects, and activeSession across app restart even when offline', () async {
    SharedPreferences.setMockInitialValues({
      'phone_account': 'alice',
      'phone_password': 'secret123',
      'phone_uid': 'u_alice',
      'paired_machines_u_alice': jsonEncode([
        {'node_uid': 'mac_1', 'host_name': 'MacBook-Pro', 'conversation_id': 'c_mac_1'},
      ]),
      'paired_node_uid_u_alice': 'mac_1',
    });

    final sdk1 = _FakeRelaySdk()..signedInUid = 'u_alice';
    final ctrl1 = PocketController(
      sdk: sdk1,
      docsDirProvider: () async => tempDir,
      clientSecretOverride: 'test_secret',
    );
    await ctrl1.bootstrap();

    // Receive 4-topic updates (meta, tools, projects, sessions)
    sdk1.emitCustom(
      senderUserId: 'mac_1',
      messageId: 'm1_meta',
      envelope: {
        'v': 1,
        'kind': 'node.meta',
        'payload': {'sig': 'ms1', 'host': 'MacBook-Pro'},
      },
    );
    sdk1.emitCustom(
      senderUserId: 'mac_1',
      messageId: 'm1_tools',
      envelope: {
        'v': 1,
        'kind': 'node.tools',
        'payload': {
          'sig': 'ts1',
          'tools': [
            {
              'id': 'codex',
              'name': 'Codex',
              'state': 'ready',
              'mode': 'cli',
              'session_count': 1,
              'detail': 'ok',
              'fix_hint': '',
            },
          ],
        },
      },
    );
    sdk1.emitCustom(
      senderUserId: 'mac_1',
      messageId: 'm1_projects',
      envelope: {
        'v': 1,
        'kind': 'node.projects',
        'payload': {
          'sig': 'ps1',
          'projects': [
            {
              'tool_id': 'codex',
              'id': 'p1',
              'name': 'Agent-Pocket',
              'path': '/Users/alice/Agent-Pocket',
            },
          ],
        },
      },
    );
    sdk1.emitCustom(
      senderUserId: 'mac_1',
      messageId: 'm1_sessions',
      envelope: {
        'v': 1,
        'kind': 'node.sessions',
        'payload': {
          'sig': 'ss1',
          'sessions': [
            {
              'tool_id': 'codex',
              'runtime_session_id': 'rs_100',
              'title': 'Fix cache bug',
              'project_name': 'Agent-Pocket',
              'project_path': '/Users/alice/Agent-Pocket',
              'updated_at': '2026-12-21T15:00:00Z',
              'status': 'RUN_STATE_IDLE',
            },
          ],
        },
      },
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(ctrl1.sessions.length, 1);
    final remoteSess = ctrl1.sessions.first;
    await ctrl1.openSession(remoteSess);

    // Send a prompt and receive streaming + final reply + question
    await ctrl1.sendInActiveSession('Please inspect cache');
    sdk1.emitCustom(
      senderUserId: 'mac_1',
      messageId: 'm2',
      envelope: {
        'v': 1,
        'kind': 'stream.delta',
        'payload': {
          'session_id': remoteSess.localId,
          'runtime_session_id': 'rs_100',
          'markdown': 'Partial streaming answer...',
        },
      },
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));

    // Also test a local unsynced session created right before closing
    final localSess = await ctrl1.createSession(
      toolId: 'antigravity',
      cwd: '/Users/alice/Demo',
      prompt: 'Bootstrap new module',
    );
    expect(localSess, isNotNull);

    // Finalize the first session and also add an unanswered question
    await ctrl1.openSession(remoteSess);
    sdk1.emitCustom(
      senderUserId: 'mac_1',
      messageId: 'm3',
      envelope: {
        'v': 1,
        'kind': 'stream.final',
        'payload': {
          'session_id': remoteSess.localId,
          'runtime_session_id': 'rs_100',
          'markdown': 'Final completed answer.',
        },
      },
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));

    await ctrl1.flushWorkspaceCache();
    ctrl1.dispose();

    // Simulate cold restart while network/relay is offline!
    final sdk2 = _FakeRelaySdk()
      ..signedInUid = 'u_alice'
      ..failConnect = true;
    final ctrl2 = PocketController(
      sdk: sdk2,
      docsDirProvider: () async => tempDir,
      clientSecretOverride: 'test_secret',
    );
    await ctrl2.bootstrap();

    expect(ctrl2.initializing, isFalse);
    expect(ctrl2.syncing, isFalse);
    expect(ctrl2.isSignedIn, isTrue);
    expect(ctrl2.isPaired, isTrue);
    expect(ctrl2.tools.length, 1);
    expect(ctrl2.tools.first.id, 'codex');
    expect(ctrl2.projects.length, 1);
    expect(ctrl2.projects.first.name, 'Agent-Pocket');

    // Both the remote session and the unsynced local session are immediately preserved
    expect(ctrl2.sessions.length, 2);
    final restoredRemote =
        ctrl2.sessions.firstWhere((s) => s.runtimeSessionId == 'rs_100');
    expect(restoredRemote.title, 'Fix cache bug');
    expect(restoredRemote.running, isFalse);
    expect(restoredRemote.messages.length, 2);
    expect(restoredRemote.messages[0].kind, MessageKind.user);
    expect(restoredRemote.messages[0].text, 'Please inspect cache');
    expect(restoredRemote.messages[1].kind, MessageKind.assistant);
    expect(restoredRemote.messages[1].text, 'Final completed answer.');
    expect(restoredRemote.messages[1].streaming, isFalse);

    final restoredLocal =
        ctrl2.sessions.firstWhere((s) => s.localId == localSess!.localId);
    expect(restoredLocal.running, isFalse);
    expect(restoredLocal.messages.single.text, 'Bootstrap new module');
    expect(ctrl2.activeSession?.localId, remoteSess.localId);

    // Opening a cached session offline must not hang loadingHistory
    await ctrl2.openSession(restoredRemote);
    expect(restoredRemote.loadingHistory, isFalse);

    ctrl2.dispose();
  });

  test('merges remote node.sync without losing cached messages and persists delete/revoke', () async {
    SharedPreferences.setMockInitialValues({
      'phone_account': 'alice',
      'phone_password': 'secret123',
      'phone_uid': 'u_alice',
      'paired_machines_u_alice': jsonEncode([
        {'node_uid': 'mac_1', 'host_name': 'MacBook', 'conversation_id': 'c1'},
      ]),
      'paired_node_uid_u_alice': 'mac_1',
    });

    final sdk1 = _FakeRelaySdk()..signedInUid = 'u_alice';
    final ctrl1 = PocketController(
      sdk: sdk1,
      docsDirProvider: () async => tempDir,
      clientSecretOverride: 'test_secret',
    );
    await ctrl1.bootstrap();

    ctrl1.sessions.addAll([
      PocketSession(
        localId: 'r_codex_rs1',
        runtimeSessionId: 'rs1',
        machineUid: 'mac_1',
        machineName: 'MacBook',
        toolId: 'codex',
        cwd: '/repo',
        title: 'Old title',
        updatedAt: '12-21 10:00',
        lastPreview: 'Cached reply',
        messages: [
          ChatEntry(kind: MessageKind.user, text: 'Hi'),
          ChatEntry(kind: MessageKind.assistant, text: 'Cached reply'),
        ],
      ),
      PocketSession(
        localId: 'r_codex_rs2',
        runtimeSessionId: 'rs2',
        machineUid: 'mac_1',
        machineName: 'MacBook',
        toolId: 'codex',
        cwd: '/repo',
        title: 'To delete',
      ),
    ]);
    await ctrl1.deleteSession(ctrl1.sessions.last);
    await ctrl1.flushWorkspaceCache();
    ctrl1.dispose();

    // Restart online and receive node.sync for rs1 with updated title
    final sdk2 = _FakeRelaySdk()..signedInUid = 'u_alice';
    final ctrl2 = PocketController(
      sdk: sdk2,
      docsDirProvider: () async => tempDir,
      clientSecretOverride: 'test_secret',
    );
    await ctrl2.bootstrap();
    expect(ctrl2.sessions.length, 1);
    expect(ctrl2.sessions.first.messages.length, 2);

    sdk2.emitCustom(
      senderUserId: 'mac_1',
      messageId: 'sync_after_restart',
      envelope: {
        'v': 1,
        'kind': 'node.sessions',
        'payload': {
          'sig': 'ss2',
          'sessions': [
            {
              'tool_id': 'codex',
              'runtime_session_id': 'rs1',
              'title': 'Updated remote title',
              'project_name': 'repo',
              'project_path': '/repo',
              'updated_at': '2026-12-21T16:00:00Z',
              'status': 'RUN_STATE_IDLE',
            },
          ],
        },
      },
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(ctrl2.sessions.length, 1);
    expect(ctrl2.sessions.first.title, 'Updated remote title');
    expect(ctrl2.sessions.first.messages.length, 2);
    expect(ctrl2.sessions.first.messages.last.text, 'Cached reply');

    // Revoking machine clears its cached sessions from disk
    await ctrl2.revokePairedComputer('mac_1');
    await ctrl2.flushWorkspaceCache();
    ctrl2.dispose();

    final sdk3 = _FakeRelaySdk()..signedInUid = 'u_alice';
    final ctrl3 = PocketController(
      sdk: sdk3,
      docsDirProvider: () async => tempDir,
      clientSecretOverride: 'test_secret',
    );
    await ctrl3.bootstrap();
    expect(ctrl3.sessions, isEmpty);
    ctrl3.dispose();
  });

  test('isolates workspace cache per phoneUid across signOut and different accounts', () async {
    SharedPreferences.setMockInitialValues({
      'phone_account': 'alice',
      'phone_password': 'secret123',
      'phone_uid': 'u_alice',
      'paired_machines_u_alice': jsonEncode([
        {'node_uid': 'mac_1', 'host_name': 'AliceMac', 'conversation_id': 'c1'},
      ]),
      'paired_node_uid_u_alice': 'mac_1',
    });

    final sdk1 = _FakeRelaySdk()..signedInUid = 'u_alice';
    final ctrl1 = PocketController(
      sdk: sdk1,
      docsDirProvider: () async => tempDir,
      clientSecretOverride: 'test_secret',
    );
    await ctrl1.bootstrap();
    await ctrl1.createSession(toolId: 'codex', cwd: '/a', prompt: 'Alice task');
    await ctrl1.signOut();
    expect(ctrl1.sessions, isEmpty);
    ctrl1.dispose();

    // Sign in as Bob -> must not see Alice's sessions
    final sdk2 = _FakeRelaySdk()..signedInUid = 'u_bob';
    final ctrl2 = PocketController(
      sdk: sdk2,
      docsDirProvider: () async => tempDir,
      clientSecretOverride: 'test_secret',
    );
    await ctrl2.bootstrap();
    await ctrl2.signInWithAccount('bob', 'secret456');
    expect(ctrl2.phoneUid, 'u_bob');
    expect(ctrl2.sessions, isEmpty);
    ctrl2.dispose();

    // Sign back in as Alice -> Alice's session is still preserved!
    final sdk3 = _FakeRelaySdk()..signedInUid = 'u_alice';
    final ctrl3 = PocketController(
      sdk: sdk3,
      docsDirProvider: () async => tempDir,
      clientSecretOverride: 'test_secret',
    );
    await ctrl3.bootstrap();
    await ctrl3.signInWithAccount('alice', 'secret123');
    expect(ctrl3.phoneUid, 'u_alice');
    expect(ctrl3.sessions.length, 1);
    expect(ctrl3.sessions.first.messages.single.text, 'Alice task');
    ctrl3.dispose();
  });
}
