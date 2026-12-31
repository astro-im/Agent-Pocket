import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agent_pocket_app/main.dart';
import 'package:agent_pocket_app/src/app_l10n.dart';
import 'package:agent_pocket_app/src/im_sdk_ffi.dart';
import 'package:agent_pocket_app/src/pocket_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _ReviewSheetFakeSdk implements ImRelaySdk {
  final StreamController<CustomMessageEvent> _incoming =
      StreamController<CustomMessageEvent>.broadcast();
  final StreamController<ConnectionSnapshot> _conn =
      StreamController<ConnectionSnapshot>.broadcast();
  final List<Map<String, dynamic>> sentEnvelopes = [];
  int _seq = 1;

  void emitEnvelope(Map<String, dynamic> envelope) {
    final seq = _seq++;
    _incoming.add(CustomMessageEvent(
      messageId: 'rev_msg_$seq',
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
  Future<List<ContactEntry>> listContacts() async => const [];

  @override
  Future<List<SentFriendRequestEntry>> listSentFriendRequests({int status = 2}) async =>
      const [];

  @override
  Future<Map<String, bool>> batchCheckOnlineStatus(List<String> userIds) async =>
      const {};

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

Future<(PocketController, _ReviewSheetFakeSdk)> _createBootstrappedController() async {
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
  final tmpDir = await Directory.systemTemp.createTemp('ap_review_sheet_test_');
  final sdk = _ReviewSheetFakeSdk();
  final ctrl = PocketController(
    sdk: sdk,
    docsDirProvider: () async => tmpDir,
    clientSecretOverride: 'test_secret',
  );
  await ctrl.bootstrap();
  addTearDown(() async {
    ctrl.dispose();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    try {
      if (await tmpDir.exists()) {
        await tmpDir.delete(recursive: true);
      }
    } catch (_) {}
  });
  return (ctrl, sdk);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory widgetTmpDir;

  setUp(() async {
    widgetTmpDir = await Directory.systemTemp.createTemp('ap_review_widget_');
  });

  tearDown(() async {
    try {
      if (await widgetTmpDir.exists()) {
        await widgetTmpDir.delete(recursive: true);
      }
    } catch (_) {}
  });

  test('Antigravity multi-option approval parses options and sends allow_command, skip, and deny with feedback', () async {
    final (ctrl, sdk) = await _createBootstrappedController();

    sdk.emitEnvelope({
      'v': 1,
      'kind': 'approval.request',
      'payload': {
        'session_id': 'r_antigravity_rev1',
        'tool': 'antigravity',
        'runtime_session_id': 'rev1',
        'can_reply_remotely': true,
        'data': {
          'approval_id': 'apr_agy_1',
          'action_type': 'run_command',
          'action_title': '允许 send full-day 2026-12-30 4-page report to 袁少成?',
          'command': 'python3 -c "import urllib.request; urllib.request.urlopen(\'http://127.0.0.1:18820/health\')"',
          'risk': 'high',
          'auto_mode_review': true,
          'impact': '沙盒外网络/本地服务调用',
          'options': [
            {'id': 'allow_once', 'label': '是，仅允许这一次'},
            {'id': 'allow_command', 'label': '是，并在此对话中始终允许“python3 -c ...”'},
            {'id': 'allow_session', 'label': '是，并在此对话中自动允许常规操作'},
            {'id': 'skip', 'label': '跳过此操作'},
            {'id': 'deny', 'label': '否（告诉智能体接下来该做什么）'},
          ],
        },
      },
    });
    await Future<void>.delayed(const Duration(milliseconds: 30));

    final sess = ctrl.sessions.first;
    await ctrl.openSession(sess);
    final apr1 = sess.messages.first;
    expect(apr1.options.any((s) => s.startsWith('allow_command::')), isTrue);

    await ctrl.submitApprovalDecision(apr1, 'allow_command');
    expect(apr1.approvalDecision, 'allow_command');
    expect(sess.running, isTrue);
    expect(
      sdk.sentEnvelopes.any(
        (e) =>
            e['kind'] == 'approval.decision' &&
            e['approval_id'] == 'apr_agy_1' &&
            e['decision'] == 'allow_command',
      ),
      isTrue,
    );

    sdk.emitEnvelope({
      'v': 1,
      'kind': 'approval.request',
      'payload': {
        'session_id': 'r_antigravity_rev1',
        'tool': 'antigravity',
        'runtime_session_id': 'rev1',
        'can_reply_remotely': true,
        'data': {
          'approval_id': 'apr_agy_2',
          'action_title': '允许发送报告?',
          'command': 'curl -X POST http://127.0.0.1:18820/send',
          'risk': 'high',
        },
      },
    });
    await Future<void>.delayed(const Duration(milliseconds: 30));
    final apr2 = sess.messages.last;
    await ctrl.submitApprovalDecision(
      apr2,
      'deny',
      reason: '先不要发给外部联系人，改存本地草稿',
    );
    expect(apr2.approvalDecision, 'deny');
    expect(
      sdk.sentEnvelopes.any(
        (e) =>
            e['kind'] == 'approval.decision' &&
            e['approval_id'] == 'apr_agy_2' &&
            e['decision'] == 'deny' &&
            e['reason'] == '先不要发给外部联系人，改存本地草稿',
      ),
      isTrue,
    );
  });

  testWidgets('Approval decision sheet renders 4 Antigravity choices, skip button, and deny feedback input', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final sdk = _ReviewSheetFakeSdk();
    final ctrl = PocketController(
      sdk: sdk,
      docsDirProvider: () async => widgetTmpDir,
      clientSecretOverride: 'test_secret',
    );
    addTearDown(ctrl.dispose);

    ctrl.initializing = false;
    ctrl.sdkInitialized = true;
    ctrl.relayReady = true;
    ctrl.sdkAvailability = SdkAvailability.online;
    ctrl.phoneUid = 'u_owner';
    ctrl.accountName = 'Tester';
    ctrl.localeMode = AppLocaleMode.zh;
    ctrl.machines.add(
      PairedMachine(
        nodeUid: 'node_mac_1',
        hostName: 'MacBook Pro',
        online: true,
        os: 'macos',
      ),
    );
    ctrl.pairedNodeUid = 'node_mac_1';
    ctrl.pairedHostName = 'MacBook Pro';

    final sess = PocketSession(
      localId: 'r_antigravity_ui1',
      runtimeSessionId: 'ui1',
      machineUid: 'node_mac_1',
      machineName: 'MacBook Pro',
      toolId: 'antigravity',
      projectName: 'Agent-Pocket',
      cwd: '/repo',
      title: '审查弹窗 UI 测试',
      needsAttention: true,
    );
    final apr = ChatEntry(
      kind: MessageKind.approval,
      text: '允许发送报告?',
      canReplyRemotely: true,
      approvalId: 'apr_ui_1',
      approvalActionType: 'run_command',
      approvalActionTitle: '允许 send full-day 2026-12-30 4-page report to 袁少成?',
      approvalCommand: 'python3 -c "urllib.request.urlopen(\'http://127.0.0.1:18820/health\')"',
      approvalRisk: 'high',
      approvalImpact: '沙盒外网络/本地服务调用',
    );
    sess.messages.add(apr);
    ctrl.sessions.add(sess);

    await tester.pumpWidget(AgentPocketApp(controllerOverride: ctrl));
    await tester.pump(const Duration(milliseconds: 200));

    await tester.tap(find.text('审查弹窗 UI 测试'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    await tester.tap(find.text('查看详情并处理'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('是，仅允许这一次'), findsOneWidget);
    expect(find.byKey(const ValueKey('apr_opt_allow_command')), findsOneWidget);
    expect(find.byKey(const ValueKey('apr_opt_allow_session')), findsOneWidget);
    expect(find.byKey(const ValueKey('apr_opt_deny')), findsOneWidget);
    expect(find.byKey(const ValueKey('apr_skip_button')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('apr_opt_deny')));
    await tester.pump(const Duration(milliseconds: 150));

    await tester.enterText(
      find.byKey(const ValueKey('apr_deny_reason_input')),
      '先发给测试群确认排版',
    );
    await tester.pump(const Duration(milliseconds: 100));

    await tester.tap(find.byKey(const ValueKey('apr_submit_button')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    expect(apr.approvalDecision, 'deny');
    expect(
      sdk.sentEnvelopes.any(
        (e) =>
            e['kind'] == 'approval.decision' &&
            e['approval_id'] == 'apr_ui_1' &&
            e['decision'] == 'deny' &&
            e['reason'] == '先发给测试群确认排版',
      ),
      isTrue,
    );
  });
}
