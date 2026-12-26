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

class _RecallSpyRelaySdk implements ImRelaySdk {
  final StreamController<CustomMessageEvent> _incoming =
      StreamController<CustomMessageEvent>.broadcast();
  final StreamController<ConnectionSnapshot> _conn =
      StreamController<ConnectionSnapshot>.broadcast();

  final List<String> calls = [];
  final List<Map<String, dynamic>> sentEnvelopes = [];
  bool failNextSend = false;

  @override
  Stream<CustomMessageEvent> get customMessages => _incoming.stream;

  @override
  Stream<ConnectionSnapshot> get connectionSnapshots => _conn.stream;

  @override
  Stream<ContactPresenceEvent> get presenceEvents =>
      const Stream<ContactPresenceEvent>.empty();

  @override
  String sdkVersion() => 'spy-recall-1.0';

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
  String loggedInUser() => 'u_alice';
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
        userId: 'u_alice',
        accessToken: 'at_ok',
        expiresAt: DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
      );
  @override
  Future<AuthSessionResult> authWithToken(String accessToken) async =>
      AuthSessionResult(
        userId: 'u_alice',
        accessToken: accessToken,
        expiresAt: DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
      );
  @override
  Future<AuthSessionResult> refreshToken(String userId, String refreshToken) async =>
      AuthSessionResult(
        userId: userId,
        accessToken: 'at_ref',
        refreshToken: refreshToken,
        expiresAt: DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
      );
  @override
  Future<String> signIn(String account, String password) async => 'u_alice';
  @override
  Future<void> configureFriendOnlyPrivacy() async {}
  @override
  Future<void> sendCustom({
    required String toUid,
    required Map<String, dynamic> envelope,
    bool needPersist = true,
  }) async {
    if (failNextSend) {
      failNextSend = false;
      throw StateError('send failed');
    }
    sentEnvelopes.add({'to': toUid, 'envelope': envelope});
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
  Future<void> recallMessage(String serverMsgId) async => calls.add('recall:$serverMsgId');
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
  Future<List<SentFriendRequestEntry>> listSentFriendRequests({int status = 2}) async =>
      const [];
  @override
  Future<Map<String, bool>> batchCheckOnlineStatus(List<String> userIds) async => const {};
  @override
  void dispose() {
    _incoming.close();
    _conn.close();
  }
}

class _FakeRecallActions implements MessageActionCallbacks, RecallReEditCallback {
  final List<ChatEntry> reEdited = [];
  @override
  void onReEditRecalled(ChatEntry entry) => reEdited.add(entry);
  @override
  void onLongPressMessage(BuildContext context, ChatEntry entry) {}
  @override
  void onCancelSend(ChatEntry entry) {}
  @override
  void onResend(ChatEntry entry) {}
  @override
  void onRunCommand(String command) {}
  @override
  void onOpenQuickCommit(BuildContext context) {}
  @override
  Future<void> onReplyQuestion(ChatEntry entry, String answer, {List<String>? selectedOptions}) async {}
  @override
  void onSubmitApproval(ChatEntry entry, String decision) {}
  @override
  void onOpenApprovalSheet(BuildContext context, ChatEntry entry) {}
  @override
  void onOpenLink(BuildContext context, String href, String title) {}
}

Future<PocketController> _createReadyController(
  _RecallSpyRelaySdk sdk,
  Directory tempDir,
) async {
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
  final ctrl = PocketController(
    sdk: sdk,
    docsDirProvider: () async => tempDir,
    clientSecretOverride: 'test_secret',
  );
  await ctrl.bootstrap();
  ctrl.localeMode = AppLocaleMode.zh;
  return ctrl;
}

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('agent_pocket_recall_test_');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      try {
        await tempDir.delete(recursive: true);
      } on FileSystemException {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      }
    }
  });

  test('ChatEntry JSON preserves recalled original text and attachments with backward compatibility', () {
    final att = ChatAttachment(
      kind: 'image',
      clientMsgId: 'pm_1',
      senderId: 'u_alice',
      conversationId: 'conv_1',
      peer: 'mac_1',
      name: 'shot.png',
      mime: 'image/png',
      localPath: '/tmp/shot.png',
      size: 2048,
    );
    final recalled = ChatEntry(
      kind: MessageKind.user,
      text: '已撤回一条消息',
      recalled: true,
      recalledOriginalText: '请帮我排查线上日志',
      recalledOriginalAttachments: [att],
    );

    final encoded = recalled.toJson();
    final decoded = ChatEntry.fromJson(encoded);

    expect(decoded.recalled, isTrue);
    expect(decoded.recalledOriginalText, '请帮我排查线上日志');
    expect(decoded.recalledOriginalAttachments.length, 1);
    expect(decoded.recalledOriginalAttachments.first.localPath, '/tmp/shot.png');
    expect(decoded.canReEditRecalled, isTrue);

    // Backward compatibility: legacy JSON without recalled_original_* fields
    final legacy = ChatEntry.fromJson({
      'kind': 'user',
      'text': '已撤回一条消息',
      'recalled': true,
      'at_ms': 1700000000000,
    });
    expect(legacy.recalled, isTrue);
    expect(legacy.recalledOriginalText, isEmpty);
    expect(legacy.recalledOriginalAttachments, isEmpty);
    expect(legacy.canReEditRecalled, isFalse);

    // Assistant recalled entry must never allow re-edit
    final assistantRecalled = ChatEntry(
      kind: MessageKind.assistant,
      text: '已撤回一条消息',
      recalled: true,
      recalledOriginalText: 'assistant text',
    );
    expect(assistantRecalled.canReEditRecalled, isFalse);
  });

  test('recallChatMessage saves original text/attachments and does not send task.cancel when idle', () async {
    final sdk = _RecallSpyRelaySdk();
    final ctrl = await _createReadyController(sdk, tempDir);
    addTearDown(ctrl.dispose);

    final att = ChatAttachment(
      kind: 'image',
      clientMsgId: 'pm_2',
      senderId: 'u_alice',
      conversationId: 'conv_1',
      peer: 'mac_1',
      name: 'ui.png',
      mime: 'image/png',
      localPath: '${tempDir.path}/ui.png',
    );
    final entry = ChatEntry(
      kind: MessageKind.user,
      text: '检查这个界面布局',
      attachments: [att],
      messageId: 'srv_10',
      clientNonce: 'submit_10',
      status: 6,
    );
    final sess = PocketSession(
      localId: 's_idle',
      runtimeSessionId: 'rt_idle',
      machineUid: 'mac_1',
      machineName: 'MacBook',
      toolId: 'codex',
      cwd: '/tmp/demo',
      title: 'Idle Session',
      messages: [entry],
      running: false,
    );
    ctrl.sessions.add(sess);
    ctrl.activeSession = sess;

    final res = await ctrl.recallChatMessage(sess, entry);

    expect(res.recalled, isTrue);
    expect(res.cancelRequested, isFalse);
    expect(entry.recalled, isTrue);
    expect(entry.text, '已撤回一条消息');
    expect(entry.recalledOriginalText, '检查这个界面布局');
    expect(entry.recalledOriginalAttachments.length, 1);
    expect(entry.recalledOriginalAttachments.first.name, 'ui.png');
    expect(entry.attachments, isEmpty);
    expect(entry.canReEditRecalled, isTrue);
    expect(sdk.calls, contains('recall:srv_10'));
    expect(
      sdk.sentEnvelopes.where((e) => (e['envelope'] as Map)['kind'] == 'task.cancel'),
      isEmpty,
    );
  });

  test('recallChatMessage sends task.cancel when running on latest user turn, but not on older turn', () async {
    final sdk = _RecallSpyRelaySdk();
    final ctrl = await _createReadyController(sdk, tempDir);
    addTearDown(ctrl.dispose);

    final olderMsg = ChatEntry(
      kind: MessageKind.user,
      text: '第一轮消息',
      messageId: 'srv_1',
      clientNonce: 'submit_1',
      status: 6,
    );
    final replyMsg = ChatEntry(
      kind: MessageKind.assistant,
      text: '第一轮回复',
    );
    final latestMsg = ChatEntry(
      kind: MessageKind.user,
      text: '第二轮正在执行的任务',
      messageId: 'srv_2',
      clientNonce: 'submit_2',
      status: 6,
    );
    final sess = PocketSession(
      localId: 's_run',
      runtimeSessionId: 'rt_run',
      machineUid: 'mac_1',
      machineName: 'MacBook',
      toolId: 'antigravity',
      cwd: '/tmp/demo',
      title: 'Running Session',
      messages: [olderMsg, replyMsg, latestMsg],
      running: true,
    );
    ctrl.sessions.add(sess);
    ctrl.activeSession = sess;

    // 1) Recalling an older turn must NOT cancel the unrelated active turn
    final olderRes = await ctrl.recallChatMessage(sess, olderMsg);
    expect(olderRes.recalled, isTrue);
    expect(olderRes.cancelRequested, isFalse);
    expect(olderMsg.recalledOriginalText, '第一轮消息');
    expect(
      sdk.sentEnvelopes.where((e) => (e['envelope'] as Map)['kind'] == 'task.cancel'),
      isEmpty,
    );

    // 2) Recalling the latest user message while running MUST emit task.cancel
    final latestRes = await ctrl.recallChatMessage(sess, latestMsg);
    expect(latestRes.recalled, isTrue);
    expect(latestRes.cancelRequested, isTrue);
    expect(latestRes.cancelSendFailed, isFalse);
    expect(latestMsg.recalledOriginalText, '第二轮正在执行的任务');
    // Honest state: do NOT falsely mark running=false before computer confirms
    expect(sess.running, isTrue);

    final cancelEnvelopes = sdk.sentEnvelopes
        .where((e) => (e['envelope'] as Map)['kind'] == 'task.cancel')
        .toList();
    expect(cancelEnvelopes.length, 1);
    expect(cancelEnvelopes.first['to'], 'mac_1');
    final env = cancelEnvelopes.first['envelope'] as Map<String, dynamic>;
    expect(env['session_id'], 's_run');
    expect(env['runtime_session_id'], 'rt_run');
    expect(env['tool'], 'antigravity');
    expect(env['target_command_id'], 'submit_2');
    expect(
      sess.messages.any((m) => m.kind == MessageKind.status && m.text.contains('取消请求')),
      isTrue,
    );
  });

  testWidgets('RecalledMessageRenderer shows Re-edit only when user recalled entry has snapshot', (
    tester,
  ) async {
    final actions = _FakeRecallActions();
    final l10n = AppL10n.resolve(AppLocaleMode.zh, const Locale('zh'));

    final withSnapshot = ChatEntry(
      kind: MessageKind.user,
      text: '已撤回一条消息',
      recalled: true,
      recalledOriginalText: '重新编辑我',
    );
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData.dark(),
      home: Scaffold(
        body: MessageRowShell(
          entry: withSnapshot,
          toolId: 'codex',
          l10n: l10n,
          actions: actions,
        ),
      ),
    ));

    expect(find.text('已撤回一条消息'), findsOneWidget);
    expect(find.text('重新编辑'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('recalled_reedit_btn')));
    await tester.pump();
    expect(actions.reEdited, [withSnapshot]);

    // Without snapshot -> no Re-edit button
    final withoutSnapshot = ChatEntry(
      kind: MessageKind.user,
      text: '已撤回一条消息',
      recalled: true,
    );
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData.dark(),
      home: Scaffold(
        body: MessageRowShell(
          entry: withoutSnapshot,
          toolId: 'codex',
          l10n: l10n,
          actions: actions,
        ),
      ),
    ));
    expect(find.text('已撤回一条消息'), findsOneWidget);
    expect(find.text('重新编辑'), findsNothing);
  });

  testWidgets('tapping Re-edit in session detail restores text, surviving local attachment, and focuses input', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(390, 844);
    tester.view.viewInsets = FakeViewPadding.zero;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.view.resetViewInsets();
    });

    final existingFile = File('${tempDir.path}/surviving.png');
    // Minimal valid 1x1 transparent PNG
    existingFile.writeAsBytesSync(const <int>[
      0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
      0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
      0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
      0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
      0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
      0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
      0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
      0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
      0x42, 0x60, 0x82,
    ]);
    final missingPath = '${tempDir.path}/deleted.png';

    final sdk = _RecallSpyRelaySdk();
    final ctrl = PocketController(
      sdk: sdk,
      docsDirProvider: () async => tempDir,
      clientSecretOverride: 'test_secret',
    )
      ..initializing = false
      ..sdkInitialized = true
      ..relayReady = true
      ..sdkAvailability = SdkAvailability.online
      ..phoneUid = 'u_alice'
      ..accountName = 'Alice'
      ..localeMode = AppLocaleMode.zh
      ..pairedNodeUid = 'mac_1'
      ..pairedHostName = 'MacBook';
    ctrl.machines.add(PairedMachine(
      nodeUid: 'mac_1',
      hostName: 'MacBook',
      online: true,
      os: 'macos',
    ));
    addTearDown(ctrl.dispose);

    final recalledEntry = ChatEntry(
      kind: MessageKind.user,
      text: '已撤回一条消息',
      recalled: true,
      recalledOriginalText: '帮我重构一下登录校验',
      recalledOriginalAttachments: [
        ChatAttachment(
          kind: 'image',
          clientMsgId: 'pm_ok',
          senderId: 'u_alice',
          conversationId: 'conv_1',
          peer: 'mac_1',
          name: 'surviving.png',
          mime: 'image/png',
          localPath: existingFile.path,
          size: 8,
        ),
        ChatAttachment(
          kind: 'image',
          clientMsgId: 'pm_missing',
          senderId: 'u_alice',
          conversationId: 'conv_1',
          peer: 'mac_1',
          name: 'deleted.png',
          mime: 'image/png',
          localPath: missingPath,
          size: 16,
        ),
      ],
    );
    final sess = PocketSession(
      localId: 's_reedit_ui',
      runtimeSessionId: 'rt_reedit_ui',
      machineUid: 'mac_1',
      machineName: 'MacBook',
      toolId: 'codex',
      cwd: '/tmp/demo',
      title: 'ReEdit UI Test',
      messages: [recalledEntry],
    );
    ctrl.sessions.add(sess);
    ctrl.activeSession = sess;

    await tester.pumpWidget(AgentPocketApp(controllerOverride: ctrl));
    await tester.pumpAndSettle();

    await tester.tap(find.text('ReEdit UI Test'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 120));
    await tester.pumpAndSettle();

    expect(find.text('重新编辑'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('recalled_reedit_btn')));
    await tester.pump();
    await tester.pump();

    final textField = tester.widget<TextField>(find.byType(TextField));
    expect(textField.controller?.text, '帮我重构一下登录校验');
    expect(textField.focusNode?.hasFocus, isTrue);
    expect(sess.draftText, '帮我重构一下登录校验');

    // Existing attachment is restored in composer strip; missing attachment triggers warning SnackBar
    expect(find.text('已回填原文，但有 1 个原附件本地文件已丢失'), findsOneWidget);
    expect(find.byIcon(Icons.close_rounded), findsOneWidget);
  });
}
