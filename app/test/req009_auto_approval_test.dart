import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agent_pocket_app/src/im_sdk_ffi.dart';
import 'package:agent_pocket_app/src/pocket_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Req009FakeRelaySdk implements ImRelaySdk {
  final StreamController<CustomMessageEvent> _incoming =
      StreamController<CustomMessageEvent>.broadcast();
  final StreamController<ConnectionSnapshot> _conn =
      StreamController<ConnectionSnapshot>.broadcast();
  final List<Map<String, dynamic>> sentEnvelopes = [];
  int _seq = 1;

  void emitEnvelope(Map<String, dynamic> envelope) {
    final seq = _seq++;
    _incoming.add(CustomMessageEvent(
      messageId: 'req009_msg_$seq',
      conversationId: 'conv_pc1',
      senderUserId: 'node_mac_1',
      targetId: 'u_owner',
      serverSeq: seq,
      isPersistent: true,
      customData: jsonEncode(envelope),
    ));
  }

  @override
  Stream<CustomMessageEvent> get customMessages => _incoming.stream;

  @override
  Stream<ConnectionSnapshot> get connectionSnapshots => _conn.stream;

  @override
  Stream<ContactPresenceEvent> get presenceEvents =>
      const Stream<ContactPresenceEvent>.empty();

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
  String loggedInUser() => 'u_owner';

  @override
  Future<void> connect() async {}

  @override
  Future<EnsureConnectionOutcome> ensureConnection({
    int reason = 0,
    int timeoutMs = 12000,
  }) async =>
      EnsureConnectionOutcome.healthy;

  @override
  Future<AuthSessionResult> authWithToken(String accessToken) async =>
      AuthSessionResult(
        userId: 'u_owner',
        accessToken: accessToken,
        expiresAt: DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
      );

  @override
  Future<void> sendCustom({
    required String toUid,
    required Map<String, dynamic> envelope,
    bool needPersist = true,
  }) async {
    sentEnvelopes.add(Map<String, dynamic>.from(envelope));
  }

  @override
  void dispose() {
    _incoming.close();
    _conn.close();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

Future<(PocketController, _Req009FakeRelaySdk)> _setupController() async {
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
  final tmpDir = await Directory.systemTemp.createTemp('ap_req009_test_');
  addTearDown(() async {
    if (await tmpDir.exists()) {
      await tmpDir.delete(recursive: true);
    }
  });
  final sdk = _Req009FakeRelaySdk();
  final ctrl = PocketController(
    sdk: sdk,
    docsDirProvider: () async => tmpDir,
    clientSecretOverride: 'test_secret',
  );
  await ctrl.bootstrap();
  addTearDown(ctrl.dispose);
  return (ctrl, sdk);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('REQ-009: suppresses empty or expired approval.request without popping notice', () async {
    final (ctrl, sdk) = await _setupController();
    final notices = <PocketNotice>[];
    final sub = ctrl.notices.listen(notices.add);
    addTearDown(sub.cancel);

    // 1. Empty payload (no action_title / command / reason / detail / tool_name)
    sdk.emitEnvelope({
      'v': 1,
      'kind': 'approval.request',
      'payload': {
        'session_id': 'r_antigravity_empty1',
        'tool': 'antigravity',
        'runtime_session_id': 'empty1',
        'data': {
          'approval_id': 'apr_empty_1',
          'risk': 'medium',
        },
      },
    });

    // 2. Expired approval
    sdk.emitEnvelope({
      'v': 1,
      'kind': 'approval.request',
      'payload': {
        'session_id': 'r_antigravity_empty1',
        'tool': 'antigravity',
        'runtime_session_id': 'empty1',
        'data': {
          'approval_id': 'apr_expired_1',
          'action_title': '运行终端命令',
          'command': 'npm test',
          'risk': 'medium',
          'expires_at_ms': DateTime.now().millisecondsSinceEpoch - 5000,
        },
      },
    });

    await Future<void>.delayed(const Duration(milliseconds: 30));

    final sess = ctrl.sessions.first;
    expect(sess.messages, isEmpty);
    expect(sess.hasPendingApproval, isFalse);
    expect(sess.needsAttention, isFalse);
    expect(notices, isEmpty);
  });

  test('REQ-009: suppresses non-high-risk native fallback approval in auto permission mode', () async {
    final (ctrl, sdk) = await _setupController();
    final notices = <PocketNotice>[];
    final sub = ctrl.notices.listen(notices.add);
    addTearDown(sub.cancel);

    final sess = PocketSession(
      localId: 'r_antigravity_auto1',
      runtimeSessionId: 'auto1',
      machineUid: 'node_mac_1',
      machineName: 'MacBook Pro',
      toolId: 'antigravity',
      projectName: 'Agent-Pocket',
      cwd: '/repo',
      title: '自动模式会话',
      permissionMode: 'auto',
    );
    ctrl.sessions.add(sess);

    // Native fallback medium-risk approval in auto mode must be suppressed
    sdk.emitEnvelope({
      'v': 1,
      'kind': 'approval.request',
      'payload': {
        'session_id': 'r_antigravity_auto1',
        'tool': 'antigravity',
        'runtime_session_id': 'auto1',
        'can_reply_remotely': false,
        'data': {
          'approval_id': 'agy_native_12',
          'source': 'antigravity_native',
          'action_title': '桌面授权 · 运行终端命令',
          'command': 'cmake --build build',
          'risk': 'medium',
        },
      },
    });
    await Future<void>.delayed(const Duration(milliseconds: 25));

    expect(sess.messages, isEmpty);
    expect(sess.hasPendingApproval, isFalse);
    expect(sess.needsAttention, isFalse);
    expect(notices, isEmpty);

    // Genuine high-risk remote approval still surfaces
    sdk.emitEnvelope({
      'v': 1,
      'kind': 'approval.request',
      'payload': {
        'session_id': 'r_antigravity_auto1',
        'tool': 'antigravity',
        'runtime_session_id': 'auto1',
        'can_reply_remotely': true,
        'data': {
          'approval_id': 'apr_high_1',
          'action_title': '删除文件',
          'command': 'rm -rf /tmp/demo',
          'risk': 'high',
        },
      },
    });
    await Future<void>.delayed(const Duration(milliseconds: 25));

    expect(sess.hasPendingApproval, isTrue);
    expect(notices.length, 1);
    expect(notices.first.isApproval, isTrue);

    // Native review-gated approval (auto_mode_review=true, e.g. MCP or sandbox-escaped review card)
    // must ALSO surface in auto mode instead of being silently dropped.
    sdk.emitEnvelope({
      'v': 1,
      'kind': 'approval.request',
      'payload': {
        'session_id': 'r_antigravity_auto1',
        'tool': 'antigravity',
        'runtime_session_id': 'auto1',
        'can_reply_remotely': false,
        'data': {
          'approval_id': 'agy_native_review_1',
          'source': 'antigravity_native',
          'auto_mode_review': true,
          'action_title': '允许 send full-day 2026-12-30 4-page report to 袁少成?',
          'command': 'python3 -c "import urllib.request; urllib.request.urlopen(\'http://127.0.0.1:18820/health\')"',
          'risk': 'medium',
        },
      },
    });
    await Future<void>.delayed(const Duration(milliseconds: 25));

    expect(
      sess.messages.any((m) => m.approvalId == 'agy_native_review_1'),
      isTrue,
    );
    expect(notices.length, 2);
  });

  test('REQ-009: ignores stale approval.request after approval.resolved and provides concise hint on open', () async {
    final (ctrl, sdk) = await _setupController();
    final notices = <PocketNotice>[];
    final sub = ctrl.notices.listen(notices.add);
    addTearDown(sub.cancel);

    final sess = PocketSession(
      localId: 'r_antigravity_race1',
      runtimeSessionId: 'race1',
      machineUid: 'node_mac_1',
      machineName: 'MacBook Pro',
      toolId: 'antigravity',
      projectName: 'Agent-Pocket',
      cwd: '/repo',
      title: '自动放行竞态会话',
      permissionMode: 'auto',
    );
    ctrl.sessions.add(sess);

    // Out-of-order approval.resolved arrives before duplicate approval.request
    sdk.emitEnvelope({
      'v': 1,
      'kind': 'approval.resolved',
      'payload': {
        'session_id': 'r_antigravity_race1',
        'tool': 'antigravity',
        'runtime_session_id': 'race1',
        'approval_id': 'apr_already_done',
        'decision': 'auto_handled',
        'running': true,
      },
    });
    sdk.emitEnvelope({
      'v': 1,
      'kind': 'approval.request',
      'payload': {
        'session_id': 'r_antigravity_race1',
        'tool': 'antigravity',
        'runtime_session_id': 'race1',
        'can_reply_remotely': true,
        'data': {
          'approval_id': 'apr_already_done',
          'action_title': '运行终端命令',
          'command': 'flutter test',
          'risk': 'medium',
        },
      },
    });
    await Future<void>.delayed(const Duration(milliseconds: 30));

    expect(sess.messages, isEmpty);
    expect(sess.hasPendingApproval, isFalse);
    expect(notices, isEmpty);

    // Tapping an approval notice after it was already cleared shows a concise status hint
    await ctrl.openSession(sess, fromApprovalNotice: true);
    expect(ctrl.consumeApprovalResolvedHint(sess.localId), '该授权已自动处理');
    expect(ctrl.consumeApprovalResolvedHint(sess.localId), isNull);
  });

  test('REQ-009: session.history and node.sync with has_pending_approval=false clear card and emit auto hint', () async {
    final (ctrl, sdk) = await _setupController();

    final sess = PocketSession(
      localId: 'r_antigravity_hist1',
      runtimeSessionId: 'hist1',
      machineUid: 'node_mac_1',
      machineName: 'MacBook Pro',
      toolId: 'antigravity',
      projectName: 'Agent-Pocket',
      cwd: '/repo',
      title: '自动消解测试',
      permissionMode: 'auto',
    );
    ctrl.sessions.add(sess);

    sdk.emitEnvelope({
      'v': 1,
      'kind': 'approval.request',
      'payload': {
        'session_id': 'r_antigravity_hist1',
        'tool': 'antigravity',
        'runtime_session_id': 'hist1',
        'can_reply_remotely': true,
        'data': {
          'approval_id': 'apr_transient_1',
          'action_title': '运行终端命令',
          'command': 'dart test',
          'risk': 'medium',
        },
      },
    });
    await Future<void>.delayed(const Duration(milliseconds: 25));
    expect(sess.hasPendingApproval, isTrue);
    final aprEntry = sess.messages.first;

    // User taps the approval notification banner while still pending
    await ctrl.openSession(sess, fromApprovalNotice: true);

    // session.history arrives reporting no pending approval
    sdk.emitEnvelope({
      'v': 1,
      'kind': 'session.history',
      'payload': {
        'session_id': 'r_antigravity_hist1',
        'tool': 'antigravity',
        'runtime_session_id': 'hist1',
        'running': false,
        'has_pending_approval': false,
        'has_pending_question': false,
        'messages': [
          {'role': 'user', 'text': '跑一下测试'},
          {'role': 'assistant', 'text': '测试全部通过'},
        ],
      },
    });
    await Future<void>.delayed(const Duration(milliseconds: 25));

    // Any open sheet holding aprEntry observes approvalDecision != null immediately
    expect(aprEntry.approvalDecision, 'auto_handled');
    expect(sess.hasPendingApproval, isFalse);
    expect(sess.needsAttention, isFalse);
    expect(ctrl.consumeApprovalResolvedHint(sess.localId), '该授权已自动处理');

    // Also verify node.sync(has_pending_approval: false) clears pending approval cleanly
    sdk.emitEnvelope({
      'v': 1,
      'kind': 'approval.request',
      'payload': {
        'session_id': 'r_antigravity_hist1',
        'tool': 'antigravity',
        'runtime_session_id': 'hist1',
        'can_reply_remotely': true,
        'data': {
          'approval_id': 'apr_transient_2',
          'action_title': '编辑文件',
          'command': '/repo/a.dart',
          'risk': 'medium',
        },
      },
    });
    await Future<void>.delayed(const Duration(milliseconds: 25));
    expect(sess.hasPendingApproval, isTrue);

    sdk.emitEnvelope({
      'v': 1,
      'kind': 'node.sessions',
      'payload': {
        'sig': 's1',
        'sessions': [
          {
            'tool_id': 'antigravity',
            'runtime_session_id': 'hist1',
            'title': '自动消解测试',
            'project_name': 'Agent-Pocket',
            'project_path': '/repo',
            'updated_at': '2026-12-25T04:00:00Z',
            'status': 'RUN_STATE_RUNNING',
            'permission_mode': 'auto',
            'has_pending_approval': false,
          },
        ],
      },
    });
    await Future<void>.delayed(const Duration(milliseconds: 25));

    expect(sess.hasPendingApproval, isFalse);
    expect(sess.needsAttention, isFalse);
    expect(ctrl.consumeApprovalResolvedHint(sess.localId), '该授权已自动处理');
  });
}
