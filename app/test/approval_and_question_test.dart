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
  String signedInUid = 'u_owner';

  void emitCustom(CustomMessageEvent ev) => _incoming.add(ev);

  @override
  Stream<CustomMessageEvent> get customMessages => _incoming.stream;

  @override
  Stream<ConnectionSnapshot> get connectionSnapshots => _conn.stream;

  @override
  String sdkVersion() => 'test-1.0.0';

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
  Future<void> connect() async {}

  @override
  Future<EnsureConnectionOutcome> ensureConnection({
    int reason = 0,
    int timeoutMs = 12000,
  }) async =>
      EnsureConnectionOutcome.healthy;

  @override
  Future<void> logout() async {}

  @override
  Future<void> disconnect() async {}

  @override
  Future<void> createUser(String account, String password, String nickname) async {}

  @override
  Future<AuthSessionResult> signInWithSession(String account, String password) async =>
      AuthSessionResult(
        userId: signedInUid,
        accessToken: 'at',
        refreshToken: 'rt',
        expiresAt: DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
      );

  @override
  Future<AuthSessionResult> authWithToken(String accessToken) async =>
      AuthSessionResult(
        userId: signedInUid,
        accessToken: accessToken,
        expiresAt: DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
      );

  @override
  Future<AuthSessionResult> refreshToken(String userId, String refreshToken) async =>
      AuthSessionResult(
        userId: userId,
        accessToken: 'at2',
        refreshToken: 'rt2',
        expiresAt: DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
      );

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
    sentEnvelopes.add(Map<String, dynamic>.from(envelope));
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

  late Directory tmpDir;
  late _FakeRelaySdk sdk;
  late PocketController ctrl;

  setUp(() async {
    final futureExp = DateTime.now().millisecondsSinceEpoch ~/ 1000 + 7200;
    SharedPreferences.setMockInitialValues({
      'phone_account': 'owner',
      'phone_password': 'secret',
      'phone_uid': 'u_owner',
      'im_access_token': 'at_cached',
      'im_refresh_token': 'rt_cached',
      'im_token_expires_at': futureExp,
      'im_allow_everyone_done_u_owner': true,
      'paired_machines_u_owner': jsonEncode([
        {'node_uid': 'node_mac_1', 'host_name': 'MacBook Pro'},
      ]),
      'paired_node_uid_u_owner': 'node_mac_1',
    });
    tmpDir = await Directory.systemTemp.createTemp('ap_appr_q_test_');
    sdk = _FakeRelaySdk();
    ctrl = PocketController(
      sdk: sdk,
      docsDirProvider: () async => tmpDir,
      clientSecretOverride: 'test_secret',
    );
    await ctrl.bootstrap();
  });

  tearDown(() async {
    ctrl.dispose();
    if (await tmpDir.exists()) {
      try {
        await tmpDir.delete(recursive: true);
      } on FileSystemException {
        await Future<void>.delayed(const Duration(milliseconds: 40));
        if (await tmpDir.exists()) {
          await tmpDir.delete(recursive: true);
        }
      }
    }
  });

  test('approval.request creates approval entry and submitApprovalDecision sends decision', () async {
    final notices = <PocketNotice>[];
    final sub = ctrl.notices.listen(notices.add);

    sdk.emitCustom(CustomMessageEvent(
      messageId: 'msg_test_${DateTime.now().microsecondsSinceEpoch}',
      conversationId: 'c_node_mac_1',
      senderUserId: 'node_mac_1',
      targetId: 'u_owner',
      serverSeq: 1,
      isPersistent: true,
      customData: jsonEncode({
        'v': 1,
        'kind': 'approval.request',
        'payload': {
          'session_id': 'r_antigravity_conv1',
          'tool': 'antigravity',
          'runtime_session_id': 'conv1',
          'title': '发布前检查',
          'project_name': 'Agent-Pocket',
          'project_path': '/Users/demo/workspace/Agent-Pocket',
          'can_reply_remotely': true,
          'data': {
            'approval_id': 'apr_123',
            'action_type': 'run_command',
            'action_title': '运行终端命令',
            'command': 'rm -rf build/',
            'cwd': '/Users/demo/workspace/Agent-Pocket',
            'risk': 'high',
            'reason': '清理旧产物',
            'impact': '将永久删除 build/ 目录',
            'detail': '{"CommandLine":"rm -rf build/"}',
            'expires_at_ms': DateTime.now().millisecondsSinceEpoch + 120000,
          },
        },
      }),
    ));

    await Future<void>.delayed(const Duration(milliseconds: 30));

    expect(ctrl.sessions.length, 1);
    final sess = ctrl.sessions.first;
    expect(sess.hasPendingApproval, isTrue);
    expect(sess.hasUnansweredQuestion, isTrue);
    expect(sess.messages.length, 1);
    final apr = sess.messages.first;
    expect(apr.kind, MessageKind.approval);
    expect(apr.approvalId, 'apr_123');
    expect(apr.approvalRisk, 'high');
    expect(apr.approvalCommand, 'rm -rf build/');
    expect(notices.length, 1);
    expect(notices.first.isApproval, isTrue);

    ctrl.openSession(sess);
    await ctrl.submitApprovalDecision(apr, 'allow_once');

    expect(apr.approvalDecision, 'allow_once');
    expect(sess.hasPendingApproval, isFalse);
    expect(
      sdk.sentEnvelopes.any(
        (e) =>
            e['kind'] == 'approval.decision' &&
            e['approval_id'] == 'apr_123' &&
            e['decision'] == 'allow_once' &&
            e['runtime_session_id'] == 'conv1',
      ),
      isTrue,
    );

    await sub.cancel();
  });

  test('question.request parses Codex title/object options/multi-select and submits answer', () async {
    sdk.emitCustom(CustomMessageEvent(
      messageId: 'msg_test_${DateTime.now().microsecondsSinceEpoch}',
      conversationId: 'c_node_mac_1',
      senderUserId: 'node_mac_1',
      targetId: 'u_owner',
      serverSeq: 1,
      isPersistent: true,
      customData: jsonEncode({
        'v': 1,
        'kind': 'question.request',
        'payload': {
          'session_id': 'r_codex_thread1',
          'tool': 'codex',
          'runtime_session_id': 'thread1',
          'title': 'Codex 任务',
          'can_reply_remotely': true,
          'data': {
            'questions': [
              {
                'title': '请选择需要同步更新的模块',
                'is_multi_select': true,
                'options': [
                  {'label': 'Connector', 'description': 'C++ 守护进程'},
                  {'label': 'Flutter App', 'description': '手机与 iPad 端'},
                ],
              },
            ],
          },
        },
      }),
    ));

    await Future<void>.delayed(const Duration(milliseconds: 30));

    expect(ctrl.sessions.length, 1);
    final sess = ctrl.sessions.first;
    expect(sess.toolId, 'codex');
    expect(sess.messages.length, 1);
    final q = sess.messages.first;
    expect(q.kind, MessageKind.question);
    expect(q.text, '请选择需要同步更新的模块');
    expect(q.isMultiSelect, isTrue);
    expect(q.options, [
      'Connector — C++ 守护进程',
      'Flutter App — 手机与 iPad 端',
    ]);

    ctrl.openSession(sess);
    await ctrl.replyToQuestion(
      q,
      'Connector — C++ 守护进程；Flutter App — 手机与 iPad 端',
      selectedOptions: q.options,
    );

    expect(q.selectedOption, 'Connector — C++ 守护进程；Flutter App — 手机与 iPad 端');
    expect(q.selectedOptions.length, 2);
    expect(sess.hasUnansweredQuestion, isFalse);
  });

  test('ChatEntry toJson/fromJson preserves approval and multi-select fields', () {
    final original = ChatEntry(
      kind: MessageKind.approval,
      text: '运行终端命令',
      approvalId: 'apr_999',
      approvalActionType: 'run_command',
      approvalActionTitle: '运行终端命令',
      approvalCommand: 'npm run build',
      approvalCwd: '/tmp/proj',
      approvalRisk: 'medium',
      approvalReason: '构建验证',
      approvalImpact: '写入 dist/',
      approvalDetail: '{"cmd":"npm run build"}',
      approvalExpiresAtMs: 123456789,
      approvalDecision: 'allow_session',
    );
    final restored = ChatEntry.fromJson(original.toJson());
    expect(restored.kind, MessageKind.approval);
    expect(restored.approvalId, 'apr_999');
    expect(restored.approvalCommand, 'npm run build');
    expect(restored.approvalRisk, 'medium');
    expect(restored.approvalDecision, 'allow_session');
    expect(restored.approvalExpiresAtMs, 123456789);
  });

  test('openSession fetches history & pending question even when Antigravity session is RUN_STATE_RUNNING', () async {
    // 1. node.sessions reports an Antigravity session paused on ask_question (runState stays RUN_STATE_RUNNING)
    sdk.emitCustom(CustomMessageEvent(
      messageId: 'msg_sync_1',
      conversationId: 'c_node_mac_1',
      senderUserId: 'node_mac_1',
      targetId: 'u_owner',
      serverSeq: 1,
      isPersistent: false,
      customData: jsonEncode({
        'v': 1,
        'kind': 'node.sessions',
        'payload': {
          'sig': 's1',
          'sessions': [
            {
              'tool_id': 'antigravity',
              'runtime_session_id': '0014f0f5-test',
              'title': 'Website Message Destination Inquiry',
              'project_name': 'promotion',
              'project_path': '/Users/demo/workspace/demo-site',
              'updated_at': '2026-12-22T07:14:46Z',
              'status': 'RUN_STATE_RUNNING',
            },
          ],
        },
      }),
    ));
    await Future<void>.delayed(const Duration(milliseconds: 30));

    expect(ctrl.sessions.length, 1);
    final sess = ctrl.sessions.first;
    expect(sess.running, isTrue);

    // 2. Opening the running session MUST still send session.read
    await ctrl.openSession(sess);
    expect(
      sdk.sentEnvelopes.any(
        (e) =>
            e['kind'] == 'session.read' &&
            e['runtime_session_id'] == '0014f0f5-test',
      ),
      isTrue,
    );

    // 3. Even if question.request arrives before session.history (and session is still marked running),
    // session.history updates messages without dropping the unanswered question card.
    sdk.emitCustom(CustomMessageEvent(
      messageId: 'msg_q_1',
      conversationId: 'c_node_mac_1',
      senderUserId: 'node_mac_1',
      targetId: 'u_owner',
      serverSeq: 2,
      isPersistent: true,
      customData: jsonEncode({
        'v': 1,
        'kind': 'question.request',
        'payload': {
          'session_id': 'r_antigravity_0014f0f5-test',
          'tool': 'antigravity',
          'runtime_session_id': '0014f0f5-test',
          'can_reply_remotely': false,
          'data': {
            'questions': [
              {
                'question': '新留言实时通知你希望发到哪里？',
                'is_multi_select': false,
                'options': ['推送到现有飞书告警群机器人', '飞书 + 邮件'],
              },
            ],
          },
        },
      }),
    ));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(sess.hasUnansweredQuestion, isTrue);

    sdk.emitCustom(CustomMessageEvent(
      messageId: 'msg_hist_1',
      conversationId: 'c_node_mac_1',
      senderUserId: 'node_mac_1',
      targetId: 'u_owner',
      serverSeq: 3,
      isPersistent: true,
      customData: jsonEncode({
        'v': 1,
        'kind': 'session.history',
        'payload': {
          'session_id': 'r_antigravity_0014f0f5-test',
          'tool': 'antigravity',
          'runtime_session_id': '0014f0f5-test',
          'has_pending_question': true,
          'has_pending_approval': false,
          'messages': [
            {'role': 'user', 'text': 'example.com 也加上'},
          ],
        },
      }),
    ));
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(sess.messages.length, 2);
    expect(sess.messages.first.kind, MessageKind.user);
    expect(sess.messages.last.kind, MessageKind.question);
    expect(sess.messages.last.options.length, 2);
    expect(sess.messages.last.canReplyRemotely, isFalse);

    // Desktop-blocked native questions must NOT trigger any handoff submission from mobile.
    final beforeSent = sdk.sentEnvelopes.length;
    await ctrl.replyToQuestion(sess.messages.last, '推送到现有飞书告警群机器人');
    expect(sess.messages.last.selectedOption, isNull);
    expect(sdk.sentEnvelopes.length, beforeSent);

    // 4. Once desktop resolves the question, session.history with has_pending_question=false clears it.
    sdk.emitCustom(CustomMessageEvent(
      messageId: 'msg_hist_2',
      conversationId: 'c_node_mac_1',
      senderUserId: 'node_mac_1',
      targetId: 'u_owner',
      serverSeq: 4,
      isPersistent: true,
      customData: jsonEncode({
        'v': 1,
        'kind': 'session.history',
        'payload': {
          'session_id': 'r_antigravity_0014f0f5-test',
          'tool': 'antigravity',
          'runtime_session_id': '0014f0f5-test',
          'has_pending_question': false,
          'has_pending_approval': false,
          'messages': [
            {'role': 'user', 'text': 'example.com 也加上'},
            {'role': 'assistant', 'text': '已配置完成'},
          ],
        },
      }),
    ));
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(sess.hasUnansweredQuestion, isFalse);
    expect(sess.messages.length, 2);
    expect(sess.messages.last.kind, MessageKind.assistant);
  });

  test('approval.resolved from Antigravity desktop clears pending state and marks handled_on_desktop', () async {
    sdk.emitCustom(CustomMessageEvent(
      messageId: 'msg_apr_req_desktop',
      conversationId: 'c_node_mac_1',
      senderUserId: 'node_mac_1',
      targetId: 'u_owner',
      serverSeq: 10,
      isPersistent: true,
      customData: jsonEncode({
        'v': 1,
        'kind': 'approval.request',
        'payload': {
          'session_id': 'r_antigravity_conv_desk',
          'tool': 'antigravity',
          'runtime_session_id': 'conv_desk',
          'title': '桌面联动审批',
          'can_reply_remotely': true,
          'data': {
            'approval_id': 'apr_desk_1',
            'action_type': 'edit_file',
            'action_title': '修改/写入文件',
            'command': '/Users/demo/workspace/demo/server.py',
            'risk': 'medium',
          },
        },
      }),
    ));
    await Future<void>.delayed(const Duration(milliseconds: 25));

    final sess = ctrl.sessions.first;
    await ctrl.openSession(sess);
    sdk.sentEnvelopes.clear();
    expect(sess.hasPendingApproval, isTrue);
    expect(sess.hasUnansweredQuestion, isTrue);
    expect(sess.running, isFalse);

    sdk.emitCustom(CustomMessageEvent(
      messageId: 'msg_apr_res_desktop',
      conversationId: 'c_node_mac_1',
      senderUserId: 'node_mac_1',
      targetId: 'u_owner',
      serverSeq: 11,
      isPersistent: true,
      customData: jsonEncode({
        'v': 1,
        'kind': 'approval.resolved',
        'payload': {
          'session_id': 'r_antigravity_conv_desk',
          'tool': 'antigravity',
          'runtime_session_id': 'conv_desk',
          'approval_id': 'apr_desk_1',
          'decision': 'handled_on_desktop',
          'running': true,
        },
      }),
    ));
    await Future<void>.delayed(const Duration(milliseconds: 25));

    expect(sess.messages.first.approvalDecision, 'handled_on_desktop');
    expect(sess.hasPendingApproval, isFalse);
    expect(sess.hasUnansweredQuestion, isFalse);
    expect(sess.needsAttention, isFalse);
    expect(sess.running, isTrue);
    expect(sdk.sentEnvelopes.any((e) => e['kind'] == 'session.read'), isTrue);
  });

  test('question.resolved and node.sync reconcile desktop-handled prompts and multi-device acks', () async {
    sdk.emitCustom(CustomMessageEvent(
      messageId: 'msg_q_desk_1',
      conversationId: 'c_node_mac_1',
      senderUserId: 'node_mac_1',
      targetId: 'u_owner',
      serverSeq: 20,
      isPersistent: true,
      customData: jsonEncode({
        'v': 1,
        'kind': 'question.request',
        'payload': {
          'session_id': 'r_antigravity_conv_q',
          'tool': 'antigravity',
          'runtime_session_id': 'conv_q',
          'title': '官网 C 位改造',
          'can_reply_remotely': false,
          'data': {
            'questions': [
              {
                'question': '首屏改版力度？',
                'options': ['方案 A', '方案 B'],
              },
            ],
          },
        },
      }),
    ));
    await Future<void>.delayed(const Duration(milliseconds: 20));

    final sess = ctrl.sessions.first;
    expect(sess.hasUnansweredQuestion, isTrue);
    expect(sess.running, isFalse);

    sdk.emitCustom(CustomMessageEvent(
      messageId: 'msg_q_desk_res',
      conversationId: 'c_node_mac_1',
      senderUserId: 'node_mac_1',
      targetId: 'u_owner',
      serverSeq: 21,
      isPersistent: true,
      customData: jsonEncode({
        'v': 1,
        'kind': 'question.resolved',
        'payload': {
          'session_id': 'r_antigravity_conv_q',
          'tool': 'antigravity',
          'runtime_session_id': 'conv_q',
          'resolved_by': 'desktop',
          'answer': 'A1: 方案 B',
          'running': true,
        },
      }),
    ));
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(sess.hasUnansweredQuestion, isFalse);
    expect(sess.needsAttention, isFalse);
    expect(sess.running, isTrue);
    expect(sess.messages.first.selectedOption, 'A1: 方案 B');

    // Add another approval and verify approval.ack (e.g. decided on peer device) clears needsAttention
    sdk.emitCustom(CustomMessageEvent(
      messageId: 'msg_apr_peer_1',
      conversationId: 'c_node_mac_1',
      senderUserId: 'node_mac_1',
      targetId: 'u_owner',
      serverSeq: 22,
      isPersistent: true,
      customData: jsonEncode({
        'v': 1,
        'kind': 'approval.request',
        'payload': {
          'session_id': 'r_antigravity_conv_q',
          'tool': 'antigravity',
          'runtime_session_id': 'conv_q',
          'data': {
            'approval_id': 'apr_peer_9',
            'action_title': '运行终端命令',
            'command': 'git status -s',
            'risk': 'low',
          },
        },
      }),
    ));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(sess.hasPendingApproval, isTrue);
    expect(sess.hasUnansweredQuestion, isTrue);

    sdk.emitCustom(CustomMessageEvent(
      messageId: 'msg_apr_peer_ack',
      conversationId: 'c_node_mac_1',
      senderUserId: 'node_mac_1',
      targetId: 'u_owner',
      serverSeq: 23,
      isPersistent: true,
      customData: jsonEncode({
        'v': 1,
        'kind': 'approval.ack',
        'payload': {
          'session_id': 'r_antigravity_conv_q',
          'tool': 'antigravity',
          'runtime_session_id': 'conv_q',
          'approval_id': 'apr_peer_9',
          'decision': 'allow_once',
          'ok': true,
        },
      }),
    ));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(sess.hasPendingApproval, isFalse);
    expect(sess.hasUnansweredQuestion, isFalse);
    expect(sess.running, isTrue);
  });

  test('REQ-003: multi-question request shares questionGroupId and replyToQuestionGroup sends once', () async {
    sdk.emitCustom(CustomMessageEvent(
      messageId: 'msg_q_batch_1',
      conversationId: 'c_node_mac_1',
      senderUserId: 'node_mac_1',
      targetId: 'u_owner',
      serverSeq: 30,
      isPersistent: true,
      customData: jsonEncode({
        'v': 1,
        'kind': 'question.request',
        'payload': {
          'session_id': 'r_antigravity_conv_batch',
          'tool': 'antigravity',
          'runtime_session_id': 'conv_batch',
          'title': '多题向导测试',
          'can_reply_remotely': true,
          'data': {
            'questions': [
              {
                'question': '请选择构建目标',
                'is_multi_select': false,
                'options': ['仅 App', 'App + Connector'],
              },
              {
                'question': '需要覆盖哪些平台',
                'is_multi_select': true,
                'options': ['iOS', 'Android', 'macOS'],
              },
              {
                'question': '发布方式',
                'is_multi_select': false,
                'options': ['内测包', '正式版'],
              },
            ],
          },
        },
      }),
    ));
    await Future<void>.delayed(const Duration(milliseconds: 25));

    expect(ctrl.sessions.length, 1);
    final sess = ctrl.sessions.first;
    expect(sess.messages.length, 3);
    final gid = sess.messages.first.questionGroupId;
    expect(gid, isNotEmpty);
    expect(sess.messages.every((m) => m.questionGroupId == gid), isTrue);

    // JSON round-trip preserves questionGroupId
    final restored = ChatEntry.fromJson(sess.messages.first.toJson());
    expect(restored.questionGroupId, gid);

    await ctrl.openSession(sess);
    sdk.sentEnvelopes.clear();

    await ctrl.replyToQuestionGroup(sess.messages.sublist(0, 3), const [
      QuestionAnswerSubmission(answer: 'App + Connector', selectedOptions: ['App + Connector']),
      QuestionAnswerSubmission(answer: 'iOS；Android', selectedOptions: ['iOS', 'Android']),
      QuestionAnswerSubmission(answer: '先发给测试群', selectedOptions: ['先发给测试群']),
    ]);

    expect(sess.hasUnansweredQuestion, isFalse);
    expect(sess.needsAttention, isFalse);
    expect(sess.messages[0].selectedOption, 'App + Connector');
    expect(sess.messages[1].selectedOptions, ['iOS', 'Android']);
    expect(sess.messages[2].selectedOption, '先发给测试群');

    final submits = sdk.sentEnvelopes.where((e) => e['kind'] == 'task.submit').toList();
    expect(submits.length, 1);
    final prompt = submits.first['prompt'].toString();
    expect(prompt, contains('1. 请选择构建目标：App + Connector'));
    expect(prompt, contains('2. 需要覆盖哪些平台：iOS；Android'));
    expect(prompt, contains('3. 发布方式：先发给测试群'));
  });

  test('desktop-only approval (can_reply_remotely=false) blocks remote submission', () async {
    sdk.emitCustom(CustomMessageEvent(
      messageId: 'msg_apr_native_1',
      conversationId: 'c_node_mac_1',
      senderUserId: 'node_mac_1',
      targetId: 'u_owner',
      serverSeq: 31,
      isPersistent: true,
      customData: jsonEncode({
        'v': 1,
        'kind': 'approval.request',
        'payload': {
          'session_id': 'r_antigravity_native_1',
          'tool': 'antigravity',
          'runtime_session_id': 'native_1',
          'can_reply_remotely': false,
          'data': {
            'approval_id': 'agy_native_12',
            'action_type': 'run_command',
            'action_title': '桌面授权 · 部署服务',
            'command': 'scp foo root@1.2.3.4:/opt/ && ssh root@1.2.3.4 "bash /opt/install.sh"',
            'risk': 'high',
            'source': 'antigravity_native',
          },
        },
      }),
    ));
    await Future<void>.delayed(const Duration(milliseconds: 25));

    final sess = ctrl.sessions.first;
    final apr = sess.messages.single;
    expect(apr.kind, MessageKind.approval);
    expect(apr.canReplyRemotely, isFalse);
    expect(apr.approvalDecision, isNull);

    await ctrl.openSession(sess);
    sdk.sentEnvelopes.clear();

    await ctrl.submitApprovalDecision(apr, 'allow_once');
    expect(sdk.sentEnvelopes.where((e) => e['kind'] == 'approval.decision'), isEmpty);
    expect(apr.approvalDecision, isNull);
    expect(sess.needsAttention, isTrue);
    expect(sess.running, isFalse);
  });

  test('failed approval.ack reverts optimistic decision and surfaces connector error', () async {
    sdk.emitCustom(CustomMessageEvent(
      messageId: 'msg_apr_fail_1',
      conversationId: 'c_node_mac_1',
      senderUserId: 'node_mac_1',
      targetId: 'u_owner',
      serverSeq: 32,
      isPersistent: true,
      customData: jsonEncode({
        'v': 1,
        'kind': 'approval.request',
        'payload': {
          'session_id': 'r_antigravity_fail_1',
          'tool': 'antigravity',
          'runtime_session_id': 'fail_1',
          'can_reply_remotely': true,
          'data': {
            'approval_id': 'apr_fail_1',
            'action_type': 'run_command',
            'action_title': '运行终端命令',
            'command': 'rm -rf /tmp/demo',
            'risk': 'high',
          },
        },
      }),
    ));
    await Future<void>.delayed(const Duration(milliseconds: 25));

    final sess = ctrl.sessions.first;
    final apr = sess.messages.single;
    await ctrl.openSession(sess);
    await ctrl.submitApprovalDecision(apr, 'allow_once');
    expect(apr.approvalDecision, 'allow_once');
    expect(sess.running, isTrue);

    sdk.emitCustom(CustomMessageEvent(
      messageId: 'msg_apr_fail_ack',
      conversationId: 'c_node_mac_1',
      senderUserId: 'node_mac_1',
      targetId: 'u_owner',
      serverSeq: 33,
      isPersistent: true,
      customData: jsonEncode({
        'v': 1,
        'kind': 'approval.ack',
        'payload': {
          'session_id': sess.localId,
          'tool': 'antigravity',
          'runtime_session_id': 'fail_1',
          'approval_id': 'apr_fail_1',
          'decision': 'allow_once',
          'ok': false,
          'code': 'DESKTOP_APPROVAL_ONLY',
          'message': '请在电脑 Antigravity 窗口点击确认或拒绝',
        },
      }),
    ));
    await Future<void>.delayed(const Duration(milliseconds: 25));

    expect(apr.approvalDecision, isNull);
    expect(sess.needsAttention, isTrue);
    expect(sess.running, isFalse);
    expect(
      sess.messages.any(
        (m) => m.kind == MessageKind.error && m.text.contains('请在电脑 Antigravity 窗口'),
      ),
      isTrue,
    );
  });

  test('expired approval.ack marks approval handled_on_desktop instead of pending forever', () async {
    sdk.emitCustom(CustomMessageEvent(
      messageId: 'msg_apr_exp_1',
      conversationId: 'c_node_mac_1',
      senderUserId: 'node_mac_1',
      targetId: 'u_owner',
      serverSeq: 34,
      isPersistent: true,
      customData: jsonEncode({
        'v': 1,
        'kind': 'approval.request',
        'payload': {
          'session_id': 'r_antigravity_exp_1',
          'tool': 'antigravity',
          'runtime_session_id': 'exp_1',
          'can_reply_remotely': true,
          'data': {
            'approval_id': 'apr_exp_1',
            'action_type': 'run_command',
            'action_title': '运行终端命令',
            'command': 'npm run build',
            'risk': 'medium',
          },
        },
      }),
    ));
    await Future<void>.delayed(const Duration(milliseconds: 25));

    final sess = ctrl.sessions.first;
    final apr = sess.messages.single;
    await ctrl.openSession(sess);
    await ctrl.submitApprovalDecision(apr, 'allow_once');

    sdk.emitCustom(CustomMessageEvent(
      messageId: 'msg_apr_exp_ack',
      conversationId: 'c_node_mac_1',
      senderUserId: 'node_mac_1',
      targetId: 'u_owner',
      serverSeq: 35,
      isPersistent: true,
      customData: jsonEncode({
        'v': 1,
        'kind': 'approval.ack',
        'payload': {
          'session_id': sess.localId,
          'tool': 'antigravity',
          'runtime_session_id': 'exp_1',
          'approval_id': 'apr_exp_1',
          'decision': 'allow_once',
          'ok': false,
          'code': 'APPROVAL_EXPIRED',
          'message': '该审批请求已超时或已在电脑端处理',
        },
      }),
    ));
    await Future<void>.delayed(const Duration(milliseconds: 25));

    expect(apr.approvalDecision, 'handled_on_desktop');
    expect(sess.needsAttention, isFalse);
  });
}
