import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agent_pocket_app/domain/im_relay_port.dart';
import 'package:agent_pocket_app/main.dart';
import 'package:agent_pocket_app/src/app_l10n.dart';
import 'package:agent_pocket_app/src/pocket_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _TestRelaySdk implements ImRelaySdk {
  final _customCtrl = StreamController<CustomMessageEvent>.broadcast();
  final _connCtrl = StreamController<ConnectionSnapshot>.broadcast();
  final _presenceCtrl = StreamController<ContactPresenceEvent>.broadcast();
  final List<Map<String, dynamic>> sent = [];

  @override
  Stream<CustomMessageEvent> get customMessages => _customCtrl.stream;
  @override
  Stream<ConnectionSnapshot> get connectionSnapshots => _connCtrl.stream;
  @override
  Stream<ContactPresenceEvent> get presenceEvents => _presenceCtrl.stream;

  void emitIncoming(String senderUid, Map<String, dynamic> envelope) {
    _customCtrl.add(CustomMessageEvent(
      messageId: 'm_${DateTime.now().microsecondsSinceEpoch}',
      conversationId: 'conv_$senderUid',
      senderUserId: senderUid,
      targetId: 'phone_u1',
      customData: jsonEncode(envelope),
      serverSeq: 1,
      isPersistent: true,
    ));
  }

  @override
  Future<void> sendCustom({
    required String toUid,
    required Map<String, dynamic> envelope,
    bool needPersist = true,
  }) async {
    sent.add({'toUid': toUid, 'envelope': envelope});
  }

  @override
  Future<void> sendPrivateMedia(
    PrivateMediaUploadRequest request, {
    int timeoutMs = 120000,
    void Function(MediaUploadProgress progress)? onProgress,
  }) async {}

  @override
  String sdkVersion() => 'test-1.0';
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
  String loggedInUser() => 'phone_u1';
  @override
  Future<void> connect() async {}
  @override
  Future<EnsureConnectionOutcome> ensureConnection({int reason = 0, int timeoutMs = 12000}) async =>
      EnsureConnectionOutcome.healthy;
  @override
  Future<void> logout() async {}
  @override
  Future<void> disconnect() async {}
  @override
  Future<void> createUser(String account, String password, String nickname) async {}
  @override
  Future<AuthSessionResult> signInWithSession(String account, String password) async =>
      const AuthSessionResult(userId: 'phone_u1');
  @override
  Future<AuthSessionResult> authWithToken(String accessToken) async =>
      const AuthSessionResult(userId: 'phone_u1');
  @override
  Future<AuthSessionResult> refreshToken(String userId, String refreshToken) async =>
      const AuthSessionResult(userId: 'phone_u1');
  @override
  Future<String> signIn(String account, String password) async => 'phone_u1';
  @override
  Future<void> configureFriendOnlyPrivacy() async {}
  @override
  bool cancelSend(String clientMsgId) => false;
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
    _customCtrl.close();
    _connCtrl.close();
    _presenceCtrl.close();
  }
}

PocketController _buildSeededController(_TestRelaySdk sdk, Directory tmpDir) {
  final ctrl = PocketController(
    sdk: sdk,
    docsDirProvider: () async => tmpDir,
    clientSecretOverride: 'test_secret',
  );
  ctrl.initializing = false;
  ctrl.sdkInitialized = true;
  ctrl.relayReady = true;
  ctrl.sdkAvailability = SdkAvailability.online;
  ctrl.phoneUid = 'phone_u1';
  ctrl.accountName = 'Tester';
  ctrl.localeMode = AppLocaleMode.zh;
  ctrl.machines.addAll([
    PairedMachine(
      nodeUid: 'pc_mac',
      hostName: 'Demo-MacBook',
      remark: '主力 Mac',
      online: true,
      os: 'macos',
      connectorVersion: '0.3.6',
    ),
    PairedMachine(
      nodeUid: 'pc_win',
      hostName: 'Win-Workstation',
      online: true,
      os: 'windows',
      connectorVersion: '0.3.6',
    ),
  ]);
  ctrl.pairedNodeUid = 'pc_mac';
  ctrl.pairedHostName = '主力 Mac';
  return ctrl;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmpDir;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tmpDir = await Directory.systemTemp.createTemp('pocket_ux_test_');
  });

  tearDown(() async {
    if (await tmpDir.exists()) {
      await tmpDir.delete(recursive: true);
    }
  });

  group('REQ-001: Session detail model display & payload parsing', () {
    test('session.history & task.ack parse model and permission_mode', () async {
      final futureExp = DateTime.now().millisecondsSinceEpoch ~/ 1000 + 7200;
      SharedPreferences.setMockInitialValues({
        'phone_account': 'tester',
        'phone_password': 'secret',
        'phone_uid': 'phone_u1',
        'im_access_token': 'at_cached',
        'im_refresh_token': 'rt_cached',
        'im_token_expires_at': futureExp,
        'im_allow_everyone_done_phone_u1': true,
        'paired_machines_phone_u1': jsonEncode([
          {'node_uid': 'pc_mac', 'host_name': 'Mac'},
        ]),
        'paired_node_uid_phone_u1': 'pc_mac',
      });
      final sdk = _TestRelaySdk();
      final ctrl = PocketController(
        sdk: sdk,
        docsDirProvider: () async => tmpDir,
        clientSecretOverride: 'test_secret',
      );
      await ctrl.bootstrap();
      final sess = PocketSession(
        localId: 's_1',
        runtimeSessionId: 'rs_1',
        machineUid: 'pc_mac',
        toolId: 'codex',
        cwd: '/repo',
        title: 'Codex Session',
      );
      ctrl.sessions.add(sess);

      sdk.emitIncoming('pc_mac', {
        'v': 1,
        'kind': 'session.history',
        'payload': {
          'session_id': 's_1',
          'runtime_session_id': 'rs_1',
          'model': 'gpt-5.3-codex',
          'permission_mode': 'ask',
          'messages': [
            {'role': 'user', 'text': 'hello'},
          ],
        },
      });
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(sess.model, 'gpt-5.3-codex');
      expect(sess.permissionMode, 'ask');
      ctrl.dispose();
    });

    testWidgets('session info sheet renders explicit model, tool default fallback, and empty fallback',
        (tester) async {
      tester.view.physicalSize = const Size(430, 932);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final sdk = _TestRelaySdk();
      final ctrl = _buildSeededController(sdk, tmpDir);
      ctrl.tools = [
        ToolBadge(
          id: 'codex',
          name: 'Codex',
          state: 'ready',
          appRunning: true,
          mode: 'cli',
          sessionCount: 2,
          detail: 'ok',
          fixHint: '',
          defaultModel: 'o3-pro',
          models: const ['o3-pro', 'gpt-5.3-codex'],
        ),
        ToolBadge(
          id: 'dsh',
          name: 'DSH',
          state: 'ready',
          appRunning: true,
          mode: 'cli',
          sessionCount: 1,
          detail: 'ok',
          fixHint: '',
        ),
      ];
      final explicitSess = PocketSession(
        localId: 's_explicit',
        runtimeSessionId: 'rs_e',
        machineUid: 'pc_mac',
        toolId: 'codex',
        cwd: '/Users/demo/app',
        title: 'Explicit Model Session',
        model: 'gpt-5.3-codex',
      );
      final defaultSess = PocketSession(
        localId: 's_default',
        runtimeSessionId: 'rs_d',
        machineUid: 'pc_mac',
        toolId: 'codex',
        cwd: '/Users/demo/app',
        title: 'Default Model Session',
      );
      final unknownSess = PocketSession(
        localId: 's_unknown',
        runtimeSessionId: 'rs_u',
        machineUid: 'pc_mac',
        toolId: 'dsh',
        cwd: '/Users/demo/app',
        title: 'Unknown Model Session',
      );
      ctrl.sessions.addAll([explicitSess, defaultSess, unknownSess]);

      await tester.pumpWidget(AgentPocketApp(controllerOverride: ctrl));
      await tester.pumpAndSettle();

      // 1. Explicit model
      await tester.tap(find.text('Explicit Model Session'));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.more_vert_rounded));
      await tester.pumpAndSettle();
      await tester.tap(find.text('会话详情'));
      await tester.pumpAndSettle();
      expect(find.text('使用模型'), findsOneWidget);
      expect(find.text('gpt-5.3-codex'), findsOneWidget);
      Navigator.of(tester.element(find.text('使用模型'))).pop();
      await tester.pumpAndSettle();
      Navigator.of(tester.element(find.byIcon(Icons.more_vert_rounded))).pop();
      await tester.pumpAndSettle();

      // 2. Fallback to tool default model
      await tester.tap(find.text('Default Model Session'));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.more_vert_rounded));
      await tester.pumpAndSettle();
      await tester.tap(find.text('会话详情'));
      await tester.pumpAndSettle();
      expect(find.text('o3-pro'), findsOneWidget);
      expect(find.text('默认'), findsOneWidget);
      Navigator.of(tester.element(find.text('使用模型'))).pop();
      await tester.pumpAndSettle();
      Navigator.of(tester.element(find.byIcon(Icons.more_vert_rounded))).pop();
      await tester.pumpAndSettle();

      // 3. Fallback when neither session nor tool reports model
      await tester.tap(find.text('Unknown Model Session'));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.more_vert_rounded));
      await tester.pumpAndSettle();
      await tester.tap(find.text('会话详情'));
      await tester.pumpAndSettle();
      expect(find.text('未上报（跟随桌面端默认）'), findsOneWidget);
      ctrl.dispose();
    });
  });

  group('REQ-002: Settings computer tools diagnostics display', () {
    testWidgets('shows active computer header, switcher pills, summary counts, and collapsible not_installed',
        (tester) async {
      tester.view.physicalSize = const Size(430, 932);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final sdk = _TestRelaySdk();
      final ctrl = _buildSeededController(sdk, tmpDir);
      ctrl.tools = [
        ToolBadge(
          id: 'antigravity',
          name: 'Antigravity',
          state: 'ready',
          appRunning: true,
          mode: 'desktop_live',
          sessionCount: 3,
          detail: 'ok',
          fixHint: '',
        ),
        ToolBadge(
          id: 'codex',
          name: 'Codex',
          state: 'not_running',
          appRunning: false,
          mode: 'queue',
          sessionCount: 1,
          detail: '桌面端未启动',
          fixHint: '',
        ),
        ToolBadge(
          id: 'cursor',
          name: 'Grok Build',
          state: 'not_installed',
          appRunning: false,
          mode: 'cli',
          sessionCount: 0,
          detail: '',
          fixHint: '',
        ),
      ];

      await tester.pumpWidget(AgentPocketApp(controllerOverride: ctrl));
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.settings_outlined));
      await tester.pumpAndSettle();

      expect(find.text('本机工具体检'), findsNothing);
      expect(find.text('电脑工具体检'), findsOneWidget);
      expect(find.text('1 就绪'), findsOneWidget);
      expect(find.text('1 未启动'), findsOneWidget);
      expect(find.text('未安装工具（1）'), findsOneWidget);
      // Not installed tool is collapsed initially
      expect(find.text('Grok Build'), findsNothing);

      // Expand not installed
      await tester.ensureVisible(find.text('未安装工具（1）'));
      await tester.tap(find.text('未安装工具（1）'));
      await tester.pumpAndSettle();
      expect(find.text('Grok Build'), findsOneWidget);
      ctrl.dispose();
    });
  });

  group('BUG-002: Keyboard dismissal in session detail', () {
    testWidgets('tap blank area, scroll messages, and send button all dismiss focus without blocking send',
        (tester) async {
      tester.view.physicalSize = const Size(430, 932);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final sdk = _TestRelaySdk();
      final ctrl = _buildSeededController(sdk, tmpDir);
      final sess = PocketSession(
        localId: 's_kb',
        runtimeSessionId: 'rs_kb',
        machineUid: 'pc_mac',
        toolId: 'codex',
        cwd: '/repo',
        title: 'Keyboard Test Session',
        messages: List.generate(
          20,
          (i) => ChatEntry(
            kind: i.isEven ? MessageKind.user : MessageKind.assistant,
            text: 'Message line $i',
          ),
        ),
      );
      ctrl.sessions.add(sess);

      await tester.pumpWidget(AgentPocketApp(controllerOverride: ctrl));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Keyboard Test Session'));
      await tester.pumpAndSettle();

      final inputFinder = find.byType(TextField);
      expect(inputFinder, findsOneWidget);
      bool inputFocused() => tester.widget<TextField>(inputFinder).focusNode?.hasFocus ?? false;

      // 1. Focus composer, then tap blank area in message list -> composer loses focus
      await tester.tap(inputFinder);
      await tester.pumpAndSettle();
      expect(inputFocused(), isTrue);

      await tester.tapAt(const Offset(215, 220));
      await tester.pumpAndSettle();
      expect(inputFocused(), isFalse);

      // 2. Focus composer, then tap a message bubble -> composer also loses focus
      await tester.tap(inputFinder);
      await tester.pumpAndSettle();
      expect(inputFocused(), isTrue);

      await tester.tap(find.textContaining('Message line').last);
      await tester.pumpAndSettle();
      expect(inputFocused(), isFalse);

      // 3. Focus composer, then drag message list -> ScrollViewKeyboardDismissBehavior.onDrag unfocuses
      await tester.tap(inputFinder);
      await tester.pumpAndSettle();
      expect(inputFocused(), isTrue);

      await tester.drag(find.byType(ListView), const Offset(0, 180));
      await tester.pumpAndSettle();
      expect(inputFocused(), isFalse);

      // 4. Type text and tap Send button -> sends message AND dismisses composer focus
      await tester.enterText(inputFinder, 'Hello keyboard test');
      await tester.pumpAndSettle();
      expect(find.text('发送'), findsOneWidget);
      await tester.tap(find.text('发送'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(sess.messages.last.text, 'Hello keyboard test');
      expect(inputFocused(), isFalse);
      ctrl.dispose();
    });
  });

  group('REQ-003: Multi-question wizard card', () {
    testWidgets('single question keeps direct one-tap submit without wizard chrome', (tester) async {
      tester.view.physicalSize = const Size(430, 932);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final sdk = _TestRelaySdk();
      final ctrl = _buildSeededController(sdk, tmpDir);
      final sess = PocketSession(
        localId: 's_single_q',
        runtimeSessionId: 'rs_single_q',
        machineUid: 'pc_mac',
        toolId: 'antigravity',
        cwd: '/repo',
        title: 'Single Question Session',
        messages: [
          ChatEntry(
            kind: MessageKind.question,
            text: '是否继续执行？',
            options: const ['继续', '取消'],
          ),
        ],
      );
      ctrl.sessions.add(sess);

      await tester.pumpWidget(AgentPocketApp(controllerOverride: ctrl));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Single Question Session'));
      await tester.pumpAndSettle();

      expect(find.text('是否继续执行？'), findsOneWidget);
      expect(find.text('1 / 1'), findsNothing);
      expect(find.text('下一题'), findsNothing);

      await tester.tap(find.text('继续'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      final submits = sdk.sent.where((e) => (e['envelope'] as Map)['kind'] == 'task.submit').toList();
      expect(submits.length, 1);
      expect((submits.first['envelope'] as Map)['prompt'], '继续');
      expect(sess.messages.first.selectedOption, '继续');
      ctrl.dispose();
    });

    testWidgets('multi-question aggregates into step wizard, supports back-edit, and submits once',
        (tester) async {
      tester.view.physicalSize = const Size(430, 932);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final sdk = _TestRelaySdk();
      final ctrl = _buildSeededController(sdk, tmpDir);
      final sess = PocketSession(
        localId: 's_multi_q',
        runtimeSessionId: 'rs_multi_q',
        machineUid: 'pc_mac',
        toolId: 'antigravity',
        cwd: '/repo',
        title: 'Multi Question Session',
        messages: [
          ChatEntry(
            kind: MessageKind.question,
            text: '第一题：选择目标环境',
            options: const ['开发环境', '生产环境'],
            questionGroupId: 'qg_demo_1',
          ),
          ChatEntry(
            kind: MessageKind.question,
            text: '第二题：勾选需要构建的端',
            options: const ['iOS', 'Android', 'macOS'],
            isMultiSelect: true,
            questionGroupId: 'qg_demo_1',
          ),
          ChatEntry(
            kind: MessageKind.question,
            text: '第三题：补充发布策略',
            options: const ['立即发布', '仅生成产物'],
            questionGroupId: 'qg_demo_1',
          ),
        ],
      );
      ctrl.sessions.add(sess);

      await tester.pumpWidget(AgentPocketApp(controllerOverride: ctrl));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Multi Question Session'));
      await tester.pumpAndSettle();
      sdk.sent.clear();

      // Only question 1 is shown initially, with 1 / 3 progress indicator
      expect(find.text('1 / 3'), findsOneWidget);
      expect(find.text('第一题：选择目标环境'), findsOneWidget);
      expect(find.text('第二题：勾选需要构建的端'), findsNothing);
      expect(find.text('第三题：补充发布策略'), findsNothing);

      // Step 1: pick single-select -> auto advances to step 2 without sending task.submit yet
      await tester.tap(find.text('开发环境'));
      await tester.pumpAndSettle();

      expect(find.text('2 / 3'), findsOneWidget);
      expect(find.text('第二题：勾选需要构建的端'), findsOneWidget);
      expect(
        sdk.sent.where((e) => (e['envelope'] as Map)['kind'] == 'task.submit'),
        isEmpty,
      );

      // Step 2: pick two multi-select options
      await tester.tap(find.text('iOS'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Android'));
      await tester.pumpAndSettle();

      // Navigate back to step 1 and revise choice
      await tester.tap(find.text('上一题'));
      await tester.pumpAndSettle();
      expect(find.text('1 / 3'), findsOneWidget);
      await tester.tap(find.text('生产环境'));
      await tester.pumpAndSettle();

      // Auto-advanced back to step 2; step 2 picks are preserved, tap 下一题 -> step 3
      expect(find.text('2 / 3'), findsOneWidget);
      await tester.tap(find.text('下一题'));
      await tester.pumpAndSettle();
      expect(find.text('3 / 3'), findsOneWidget);
      expect(find.text('第三题：补充发布策略'), findsOneWidget);

      // Step 3: use custom reply
      await tester.tap(find.text('自定义回复'));
      await tester.pumpAndSettle();
      final customField = find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.hintText == '输入你的自定义选择或说明…',
      );
      expect(customField, findsOneWidget);
      await tester.enterText(customField, '灰度 10% 发布');
      await tester.pumpAndSettle();

      // Still no submit until tapping final submit button
      expect(
        sdk.sent.where((e) => (e['envelope'] as Map)['kind'] == 'task.submit'),
        isEmpty,
      );

      expect(find.text('提交全部 (3/3)'), findsOneWidget);
      await tester.tap(find.text('提交全部 (3/3)'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      // Unified single task.submit sent with all 3 answers
      final submits =
          sdk.sent.where((e) => (e['envelope'] as Map)['kind'] == 'task.submit').toList();
      expect(submits.length, 1);
      final prompt = (submits.first['envelope'] as Map)['prompt'].toString();
      expect(prompt, contains('1. 第一题：选择目标环境：生产环境'));
      expect(prompt, contains('2. 第二题：勾选需要构建的端：iOS；Android'));
      expect(prompt, contains('3. 第三题：补充发布策略：灰度 10% 发布'));

      // Card transitions into compact answered summary
      expect(find.text('已提交选择'), findsOneWidget);
      expect(find.text('共 3 题'), findsOneWidget);
      expect(sess.hasUnansweredQuestion, isFalse);
      ctrl.dispose();
    });
  });

  group('REQ-005: Explicit dismiss keyboard button in composer', () {
    testWidgets('shows hide keyboard button when focused or soft keyboard open, and dismisses on tap (phone & iPad)',
        (tester) async {
      // 1. Phone layout
      tester.view.physicalSize = const Size(430, 932);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final sdk = _TestRelaySdk();
      final ctrl = _buildSeededController(sdk, tmpDir);
      final sess = PocketSession(
        localId: 's_kb_btn',
        runtimeSessionId: 'rs_kb_btn',
        machineUid: 'pc_mac',
        toolId: 'codex',
        cwd: '/repo',
        title: 'Dismiss Btn Session',
        messages: [
          ChatEntry(kind: MessageKind.assistant, text: 'Ready for input'),
        ],
      );
      ctrl.sessions.add(sess);

      await tester.pumpWidget(AgentPocketApp(controllerOverride: ctrl));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Dismiss Btn Session'));
      await tester.pumpAndSettle();

      final btnFinder = find.byKey(const ValueKey('composer_dismiss_keyboard_btn'));
      final inputFinder = find.byType(TextField);
      bool inputFocused() => tester.widget<TextField>(inputFinder).focusNode?.hasFocus ?? false;

      // Initially hidden when keyboard closed & unfocused
      expect(btnFinder, findsNothing);

      // Focus input -> button appears with keyboard_hide_rounded icon
      await tester.tap(inputFinder);
      await tester.pumpAndSettle();
      expect(inputFocused(), isTrue);
      expect(btnFinder, findsOneWidget);
      expect(find.byIcon(Icons.keyboard_hide_rounded), findsOneWidget);

      // Type text -> both dismiss button and Send button are visible without interference
      await tester.enterText(inputFinder, 'Still typing');
      await tester.pumpAndSettle();
      expect(btnFinder, findsOneWidget);
      expect(find.text('发送'), findsOneWidget);

      // Tap explicit dismiss button -> unfocuses input and hides button
      await tester.tap(btnFinder);
      await tester.pumpAndSettle();
      expect(inputFocused(), isFalse);
      expect(btnFinder, findsNothing);

      // Soft keyboard viewInsets > 0 also reveals the button
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      expect(btnFinder, findsOneWidget);

      // 2. iPad split layout
      tester.view.resetViewInsets();
      tester.view.physicalSize = const Size(1024, 768);
      await tester.pumpAndSettle();
      expect(btnFinder, findsNothing);

      await tester.tap(inputFinder);
      await tester.pumpAndSettle();
      expect(inputFocused(), isTrue);
      expect(btnFinder, findsOneWidget);

      await tester.tap(btnFinder);
      await tester.pumpAndSettle();
      expect(inputFocused(), isFalse);
      expect(btnFinder, findsNothing);

      ctrl.dispose();
    });
  });

  group('In-app notice navigation deduplication', () {
    testWidgets('tapping top notice while already in a session detail switches in place without stacking duplicate detail routes',
        (tester) async {
      tester.view.physicalSize = const Size(430, 932);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final futureExp = DateTime.now().millisecondsSinceEpoch ~/ 1000 + 7200;
      SharedPreferences.setMockInitialValues({
        'phone_account': 'alice',
        'phone_password': 'secret',
        'phone_uid': 'phone_u1',
        'im_access_token': 'at_cached',
        'im_refresh_token': 'rt_cached',
        'im_token_expires_at': futureExp,
        'app_locale_mode': 'zh',
      });
      final sdk = _TestRelaySdk();
      final ctrl = _buildSeededController(sdk, tmpDir);
      await tester.runAsync(() => ctrl.bootstrap());
      ctrl.localeMode = AppLocaleMode.zh;
      if (ctrl.machines.isEmpty) {
        ctrl.machines.add(PairedMachine(
          nodeUid: 'pc_mac',
          hostName: 'Demo-MacBook',
          online: true,
        ));
      }
      ctrl.pairedNodeUid = 'pc_mac';
      ctrl.pairedHostName = 'Demo-MacBook';
      final sessA = PocketSession(
        localId: 's_notice_a',
        runtimeSessionId: 'rs_notice_a',
        machineUid: 'pc_mac',
        toolId: 'codex',
        cwd: '/repo',
        title: 'Session Alpha',
        messages: [
          ChatEntry(kind: MessageKind.assistant, text: 'Alpha reply body'),
        ],
      );
      final sessB = PocketSession(
        localId: 's_notice_b',
        runtimeSessionId: 'rs_notice_b',
        machineUid: 'pc_mac',
        toolId: 'codex',
        cwd: '/repo',
        title: 'Session Beta',
        messages: [
          ChatEntry(kind: MessageKind.assistant, text: 'Beta initial body'),
        ],
      );
      ctrl.sessions.addAll([sessA, sessB]);

      await tester.pumpWidget(AgentPocketApp(controllerOverride: ctrl));
      await tester.pumpAndSettle();

      // Open Session Alpha detail page
      await tester.tap(find.text('Session Alpha'));
      await tester.pumpAndSettle();
      expect(ctrl.isViewingDetail, isTrue);
      expect(ctrl.activeSession?.localId, 's_notice_a');
      expect(find.text('Alpha reply body'), findsOneWidget);

      // Receive a completion event on Session Beta -> top in-app notice banner appears
      sdk.emitIncoming('pc_mac', {
        'v': 1,
        'kind': 'stream.final',
        'payload': {
          'session_id': 's_notice_b',
          'runtime_session_id': 'rs_notice_b',
          'tool': 'codex',
          'markdown': 'Beta fresh reply from notice',
        },
      });
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.text('Beta fresh reply from notice'), findsOneWidget);

      // Tap the top notice banner to switch into Session Beta
      await tester.tap(find.text('Beta fresh reply from notice'));
      await tester.pumpAndSettle();

      expect(ctrl.activeSession?.localId, 's_notice_b');
      expect(ctrl.isViewingDetail, isTrue);

      // A single back navigation must return directly to the session list (no duplicate detail page)
      Navigator.of(tester.element(find.byType(TextField))).pop();
      await tester.pumpAndSettle();

      expect(ctrl.isViewingDetail, isFalse);
      expect(find.text('Session Alpha'), findsOneWidget);
      expect(find.text('Session Beta'), findsOneWidget);

      ctrl.dispose();
    });
  });

  group('Top IDE bar sorting', () {
    test('orders active/working IDEs first, then by most recently used session, then ready before stopped',
        () {
      final sdk = _TestRelaySdk();
      final ctrl = _buildSeededController(sdk, tmpDir);
      ctrl.tools = [
        ToolBadge(id: 'antigravity', name: 'Antigravity', state: 'not_running', mode: 'bridge', detail: '', fixHint: '', sessionCount: 0),
        ToolBadge(id: 'codex', name: 'Codex', state: 'ready', mode: 'cli', detail: '', fixHint: '', sessionCount: 0),
        ToolBadge(id: 'cursor', name: 'Cursor', state: 'ready', mode: 'cli', detail: '', fixHint: '', sessionCount: 0),
        ToolBadge(id: 'dsh', name: 'DSH', state: 'ready', mode: 'bridge', detail: '', fixHint: '', sessionCount: 0),
        ToolBadge(id: 'opencode', name: 'OpenCode', state: 'ready', mode: 'cli_native', detail: '', fixHint: '', sessionCount: 0),
        ToolBadge(id: 'qwen', name: 'Qwen', state: 'ready', mode: 'cli', detail: '', fixHint: '', sessionCount: 0),
      ];
      ctrl.sessions.addAll([
        PocketSession(
          localId: 's_old_codex',
          runtimeSessionId: 'rs_1',
          machineUid: 'pc_mac',
          toolId: 'codex',
          cwd: '/repo',
          title: 'Old Codex',
          updatedAtMs: 1000,
        ),
        PocketSession(
          localId: 's_recent_opencode',
          runtimeSessionId: 'rs_2',
          machineUid: 'pc_mac',
          toolId: 'opencode',
          cwd: '/repo',
          title: 'Recent OpenCode',
          updatedAtMs: 5000,
        ),
        PocketSession(
          localId: 's_running_cursor',
          runtimeSessionId: 'rs_3',
          machineUid: 'pc_mac',
          toolId: 'cursor',
          cwd: '/repo',
          title: 'Working Cursor',
          running: true,
          updatedAtMs: 2000,
        ),
        PocketSession(
          localId: 's_pending_dsh',
          runtimeSessionId: 'rs_4',
          machineUid: 'pc_mac',
          toolId: 'dsh',
          cwd: '/repo',
          title: 'Pending DSH',
          updatedAtMs: 1500,
          messages: [
            ChatEntry(
              kind: MessageKind.question,
              text: 'Choose one',
              options: const ['A', 'B'],
            ),
          ],
        ),
      ]);

      final orderedIds = ctrl.toolsForSelectedContext.map((t) => t.id).toList();
      expect(
        orderedIds,
        equals(['dsh', 'cursor', 'opencode', 'codex', 'qwen', 'antigravity']),
      );
      ctrl.dispose();
    });
  });
}
