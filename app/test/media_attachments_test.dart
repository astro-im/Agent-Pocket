import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:agent_pocket_app/domain/im_relay_port.dart';
import 'package:agent_pocket_app/main.dart';
import 'package:agent_pocket_app/src/app_l10n.dart';
import 'package:agent_pocket_app/src/pocket_controller.dart';

class _MediaSpyRelaySdk implements ImRelaySdk {
  final customCtrl = StreamController<CustomMessageEvent>.broadcast();
  final connCtrl = StreamController<ConnectionSnapshot>.broadcast();
  final presenceCtrl = StreamController<ContactPresenceEvent>.broadcast();

  final List<PrivateMediaUploadRequest> uploadedMedia = [];
  final List<Map<String, dynamic>> sentEnvelopes = [];
  List<ConversationRow> conversationsToReturn = [];
  bool failNextUpload = false;
  Completer<void>? uploadGate;
  List<MediaUploadProgress> simulatedProgress = const [
    MediaUploadProgress(role: 0, transferred: 0, total: 1000),
    MediaUploadProgress(role: 1, transferred: 500, total: 1000),
    MediaUploadProgress(role: 1, transferred: 1000, total: 1000),
  ];

  @override
  Stream<CustomMessageEvent> get customMessages => customCtrl.stream;
  @override
  Stream<ConnectionSnapshot> get connectionSnapshots => connCtrl.stream;
  @override
  Stream<ContactPresenceEvent> get presenceEvents => presenceCtrl.stream;

  @override
  Future<void> sendPrivateMedia(
    PrivateMediaUploadRequest request, {
    int timeoutMs = 120000,
    void Function(MediaUploadProgress progress)? onProgress,
  }) async {
    uploadedMedia.add(request);
    if (uploadGate != null) {
      onProgress?.call(const MediaUploadProgress(role: 1, transferred: 300, total: 1000));
      await uploadGate!.future;
    }
    for (final p in simulatedProgress) {
      onProgress?.call(p);
    }
    if (failNextUpload) {
      failNextUpload = false;
      throw StateError('sendPrivateMedia failed (-5001): upload timeout');
    }
  }

  @override
  Future<void> sendCustom({
    required String toUid,
    required Map<String, dynamic> envelope,
    bool needPersist = true,
  }) async {
    sentEnvelopes.add({'toUid': toUid, 'envelope': envelope});
  }

  @override
  Future<List<ConversationRow>> refreshConversations() async =>
      conversationsToReturn;

  @override
  String loggedInUser() => 'phone_u1';

  @override
  void dispose() {
    customCtrl.close();
    connCtrl.close();
    presenceCtrl.close();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeMediaActions implements MessageActionCallbacks {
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
  Future<void> onReplyQuestion(
    ChatEntry entry,
    String answer, {
    List<String>? selectedOptions,
  }) async {}
  @override
  void onSubmitApproval(ChatEntry entry, String decision) {}
  @override
  void onOpenApprovalSheet(BuildContext context, ChatEntry entry) {}
  @override
  void onOpenLink(BuildContext context, String href, String title) {}
}

PocketController _makeConnectedController(_MediaSpyRelaySdk sdk) {
  final ctrl = PocketController(sdk: sdk);
  ctrl.initializing = false;
  ctrl.sdkInitialized = true;
  ctrl.relayReady = true;
  ctrl.phoneUid = 'phone_u1';
  ctrl.accountName = 'tester';
  ctrl.pairedNodeUid = 'pc_node_1';
  ctrl.pairedHostName = 'MacBook-Pro';
  ctrl.machines.add(
    PairedMachine(
      nodeUid: 'pc_node_1',
      hostName: 'MacBook-Pro',
      conversationId: 'conv_single_1',
      online: true,
    ),
  );
  final sess = PocketSession(
    localId: 's_media_1',
    runtimeSessionId: 'rt_99',
    machineUid: 'pc_node_1',
    machineName: 'MacBook-Pro',
    toolId: 'codex',
    projectName: 'Agent-Pocket',
    cwd: '/Users/dev/Agent-Pocket',
    title: '媒体联调测试',
  );
  ctrl.sessions.add(sess);
  ctrl.activeSession = sess;
  return ctrl;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    composerMediaPickerOverride = null;
  });

  tearDown(() {
    composerMediaPickerOverride = null;
  });

  test('ChatAttachment & ChatEntry serialize and deserialize attachments cleanly', () {
    final img = ChatAttachment(
      kind: 'image',
      clientMsgId: 'pm_1001',
      senderId: 'phone_u1',
      conversationId: 'conv_single_1',
      peer: 'pc_node_1',
      name: 'photo.jpg',
      mime: 'image/jpeg',
      size: 123456,
      width: 1080,
      height: 1920,
      localPath: '/tmp/photo.jpg',
    );
    final wire = img.toWireJson();
    expect(wire['kind'], 'image');
    expect(wire['client_msg_id'], 'pm_1001');
    expect(wire['sender_id'], 'phone_u1');
    expect(wire['conversation_id'], 'conv_single_1');
    expect(wire['peer'], 'pc_node_1');
    expect(wire['name'], 'photo.jpg');
    expect(wire['mime'], 'image/jpeg');
    expect(wire['size'], 123456);
    expect(wire['width'], 1080);
    expect(wire['height'], 1920);
    expect(wire.containsKey('local_path'), isFalse);
    expect(wire.containsKey('duration_ms'), isFalse);

    final entry = ChatEntry(
      kind: MessageKind.user,
      text: '',
      attachments: [
        img,
        const ChatAttachment(
          kind: 'video',
          clientMsgId: 'pm_1002',
          senderId: 'phone_u1',
          conversationId: 'conv_single_1',
          peer: 'pc_node_1',
          name: 'demo.mp4',
          mime: 'video/mp4',
          size: 2048000,
          durationMs: 12500,
          localPath: '/tmp/demo.mp4',
        ),
      ],
    );
    final restored = ChatEntry.fromJson(entry.toJson());
    expect(restored.text, '');
    expect(restored.attachments, hasLength(2));
    expect(restored.attachments[0].name, 'photo.jpg');
    expect(restored.attachments[0].localPath, '/tmp/photo.jpg');
    expect(restored.attachments[0].width, 1080);
    expect(restored.attachments[1].kind, 'video');
    expect(restored.attachments[1].durationMs, 12500);
  });

  test('sendInActiveSessionWithMedia sends image-only (empty text) and attaches wire payload', () async {
    final sdk = _MediaSpyRelaySdk();
    final ctrl = _makeConnectedController(sdk);
    final progressSnapshots = <double>[];
    ctrl.addListener(() {
      if (ctrl.activeMediaUpload != null) {
        progressSnapshots.add(ctrl.activeMediaUpload!.progress);
      }
    });

    final result = await ctrl.sendInActiveSessionWithMedia(
      text: '',
      attachments: const [
        OutgoingAttachment(
          localId: 'att_1',
          kind: PrivateMediaKind.image,
          localPath: '/tmp/screenshot.png',
          name: 'screenshot.png',
          mime: 'image/png',
          size: 4096,
          width: 800,
          height: 600,
        ),
      ],
    );

    expect(result.ok, isTrue);
    expect(ctrl.activeMediaUpload, isNull);
    expect(progressSnapshots, containsAll([0.0, 0.5, 1.0]));

    expect(sdk.uploadedMedia, hasLength(1));
    final uploadReq = sdk.uploadedMedia.first;
    expect(uploadReq.kind, PrivateMediaKind.image);
    expect(uploadReq.kind.sdkCode, 2);
    expect(uploadReq.peer, 'pc_node_1');
    expect(uploadReq.conversationId, 'conv_single_1');
    expect(uploadReq.sourcePath, '/tmp/screenshot.png');
    expect(uploadReq.displayName, 'screenshot.png');
    expect(uploadReq.mimeType, 'image/png');
    expect(uploadReq.width, 800);
    expect(uploadReq.height, 600);

    expect(sdk.sentEnvelopes, hasLength(1));
    final env = sdk.sentEnvelopes.first['envelope'] as Map<String, dynamic>;
    expect(env['kind'], 'task.submit');
    expect(env['prompt'], '');
    final atts = env['attachments'] as List<dynamic>;
    expect(atts, hasLength(1));
    final attMap = atts.first as Map<String, dynamic>;
    expect(attMap['kind'], 'image');
    expect(attMap['client_msg_id'], uploadReq.clientMsgId);
    expect(attMap['sender_id'], 'phone_u1');
    expect(attMap['conversation_id'], 'conv_single_1');
    expect(attMap['peer'], 'pc_node_1');
    expect(attMap['name'], 'screenshot.png');
    expect(attMap['mime'], 'image/png');

    expect(ctrl.activeSession!.messages, hasLength(1));
    expect(ctrl.activeSession!.messages.first.attachments, hasLength(1));
    expect(ctrl.activeSession!.lastPreview, '[图片]');
    ctrl.dispose();
  });

  test('sendInActiveSessionWithMedia resolves missing conversationId via refreshConversations', () async {
    final sdk = _MediaSpyRelaySdk()
      ..conversationsToReturn = [
        ConversationRow(
          conversationId: 'conv_synced_9',
          targetId: 'pc_node_1',
          conversationType: 1,
          updatedAtMs: 1000,
          source: 1,
        ),
      ];
    final ctrl = _makeConnectedController(sdk);
    ctrl.machines.first.conversationId = '';
    ctrl.activeSession!.runtimeSessionId = ''; // exercises session.create path

    final res = await ctrl.sendInActiveSessionWithMedia(
      text: '帮我分析这段录屏',
      attachments: const [
        OutgoingAttachment(
          localId: 'att_v1',
          kind: PrivateMediaKind.video,
          localPath: '/tmp/clip.mp4',
          name: 'clip.mp4',
          mime: 'video/mp4',
          size: 512000,
          durationMs: 9000,
        ),
      ],
    );

    expect(res.ok, isTrue);
    expect(ctrl.machines.first.conversationId, 'conv_synced_9');
    expect(sdk.uploadedMedia.first.kind, PrivateMediaKind.video);
    expect(sdk.uploadedMedia.first.kind.sdkCode, 3);
    expect(sdk.uploadedMedia.first.conversationId, 'conv_synced_9');

    final env = sdk.sentEnvelopes.first['envelope'] as Map<String, dynamic>;
    expect(env['kind'], 'session.create');
    expect(env['prompt'], '帮我分析这段录屏');
    expect((env['attachments'] as List).first['conversation_id'], 'conv_synced_9');
    ctrl.dispose();
  });

  test('upload failure returns error and does not add chat entry so drafts stay intact', () async {
    final sdk = _MediaSpyRelaySdk()..failNextUpload = true;
    final ctrl = _makeConnectedController(sdk);

    final res = await ctrl.sendInActiveSessionWithMedia(
      text: '看这张图',
      attachments: const [
        OutgoingAttachment(
          localId: 'att_err',
          kind: PrivateMediaKind.image,
          localPath: '/tmp/err.jpg',
          name: 'err.jpg',
          mime: 'image/jpeg',
        ),
      ],
    );

    expect(res.ok, isFalse);
    expect(res.entryAdded, isFalse);
    expect(res.errorMessage, contains('err.jpg'));
    expect(ctrl.activeSession!.messages, isEmpty);
    expect(sdk.sentEnvelopes, isEmpty);
    expect(ctrl.activeMediaUpload, isNull);
    ctrl.dispose();
  });

  testWidgets('UserMediaMessageRenderer renders image & video bubbles via MessageRendererRegistry', (
    tester,
  ) async {
    final entry = ChatEntry(
      kind: MessageKind.user,
      text: '请看截图和录屏',
      attachments: const [
        ChatAttachment(
          kind: 'image',
          clientMsgId: 'pm_img',
          senderId: 'phone_u1',
          conversationId: 'conv_1',
          peer: 'pc_1',
          name: 'ui_bug.png',
          mime: 'image/png',
          size: 20480,
          width: 1080,
          height: 1920,
        ),
        ChatAttachment(
          kind: 'video',
          clientMsgId: 'pm_vid',
          senderId: 'phone_u1',
          conversationId: 'conv_1',
          peer: 'pc_1',
          name: 'repro.mp4',
          mime: 'video/mp4',
          size: 3145728,
          durationMs: 15000,
        ),
      ],
    );

    expect(
      defaultMessageRendererRegistry.resolve(entry),
      isA<UserMediaMessageRenderer>(),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: MessageRowShell(
              entry: entry,
              toolId: 'codex',
              l10n: AppL10n.resolve(AppLocaleMode.zh, const Locale('zh')),
              actions: _FakeMediaActions(),
            ),
          ),
        ),
      ),
    );

    expect(find.text('ui_bug.png'), findsOneWidget);
    expect(find.text('repro.mp4'), findsOneWidget);
    expect(find.textContaining('00:15'), findsOneWidget);
    expect(find.byIcon(Icons.play_circle_filled_rounded), findsOneWidget);
    expect(find.text('请看截图和录屏'), findsOneWidget);

    // Tapping the image tile opens fullscreen viewer dialog
    await tester.tap(find.text('ui_bug.png'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.close_rounded), findsOneWidget);
    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pumpAndSettle();
  });

  testWidgets('Composer + menu picks media, previews strip, and sends with empty text', (
    tester,
  ) async {
    final sdk = _MediaSpyRelaySdk();
    final ctrl = _makeConnectedController(sdk);
    ctrl.localeMode = AppLocaleMode.zh;

    composerMediaPickerOverride = (source) async {
      if (source == ComposerMediaSource.galleryImages) {
        return const [
          OutgoingAttachment(
            localId: 'draft_img_1',
            kind: PrivateMediaKind.image,
            localPath: '/nonexistent/design.png',
            name: 'design.png',
            mime: 'image/png',
            size: 10240,
          ),
        ];
      }
      return const [];
    };

    // Open app on iPad split layout so SessionDetailBody renders directly on screen
    tester.view.physicalSize = const Size(1100, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(AgentPocketApp(controllerOverride: ctrl));
    await tester.pumpAndSettle();

    // Tap + button in composer
    await tester.tap(find.byKey(const ValueKey('composer_plus_btn')));
    await tester.pumpAndSettle();

    expect(find.text('相册图片'), findsOneWidget);
    expect(find.text('拍照'), findsOneWidget);
    expect(find.text('视频'), findsOneWidget);
    expect(find.text('单次 CLI 命令'), findsOneWidget);

    // Pick photo from gallery
    await tester.tap(find.byKey(const ValueKey('plus_menu_gallery')));
    await tester.pumpAndSettle();

    // Preview strip appears & Send button is visible even with empty text
    expect(find.byKey(const ValueKey('composer_attachment_strip')), findsOneWidget);
    expect(find.text('design.png'), findsOneWidget);
    expect(find.byKey(const ValueKey('composer_send_btn')), findsOneWidget);

    // Tap Send with empty text box (session enters running state with indeterminate progress bar)
    await tester.tap(find.byKey(const ValueKey('composer_send_btn')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));

    expect(sdk.uploadedMedia, hasLength(1));
    expect(sdk.sentEnvelopes, hasLength(1));
    expect(find.byKey(const ValueKey('composer_attachment_strip')), findsNothing);
    expect(ctrl.activeSession!.messages, hasLength(1));
    expect(ctrl.activeSession!.messages.first.attachments.first.name, 'design.png');

    // Also verify remove × button works on a newly drafted video attachment
    composerMediaPickerOverride = (source) async => const [
          OutgoingAttachment(
            localId: 'draft_vid_2',
            kind: PrivateMediaKind.video,
            localPath: '/nonexistent/screen.mp4',
            name: 'screen.mp4',
            mime: 'video/mp4',
            size: 1024000,
          ),
        ];
    await tester.tap(find.byKey(const ValueKey('composer_plus_btn')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byKey(const ValueKey('plus_menu_video')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('screen.mp4'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('remove_attachment_draft_vid_2')));
    await tester.pump();
    expect(find.byKey(const ValueKey('composer_attachment_strip')), findsNothing);

    ctrl.dispose();
  });

  testWidgets('BUG-013: sending image+text clears composer and draft immediately, even if user leaves mid-upload', (
    tester,
  ) async {
    final gate = Completer<void>();
    final sdk = _MediaSpyRelaySdk()..uploadGate = gate;
    final ctrl = _makeConnectedController(sdk);
    ctrl.localeMode = AppLocaleMode.zh;

    composerMediaPickerOverride = (source) async => const [
          OutgoingAttachment(
            localId: 'draft_img_bug013',
            kind: PrivateMediaKind.image,
            localPath: '/nonexistent/bug013.png',
            name: 'bug013.png',
            mime: 'image/png',
            size: 8192,
          ),
        ];

    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(AgentPocketApp(controllerOverride: ctrl));
    await tester.pumpAndSettle();

    // Open session detail on phone
    await tester.tap(find.text('媒体联调测试'));
    await tester.pumpAndSettle();

    // Type text and pick an image
    final composerField = find.byWidgetPredicate(
      (w) => w is TextField && w.decoration?.hintText == '发消息…',
    );
    await tester.enterText(composerField, '请帮我分析这张报错截图');
    await tester.pump();
    expect(ctrl.activeSession!.draftText, '请帮我分析这张报错截图');

    await tester.tap(find.byKey(const ValueKey('composer_plus_btn')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('plus_menu_gallery')));
    await tester.pumpAndSettle();
    expect(find.text('bug013.png'), findsOneWidget);

    // Tap Send while upload is still in flight
    await tester.tap(find.byKey(const ValueKey('composer_send_btn')));
    await tester.pump();

    // Editor text, attachment draft thumbnail, and session draft must be cleared immediately
    final tfDuringUpload = tester.widget<TextField>(composerField);
    expect(tfDuringUpload.controller!.text, isEmpty);
    expect(ctrl.activeSession!.draftText, isEmpty);
    expect(find.byKey(const ValueKey('remove_attachment_draft_img_bug013')), findsNothing);

    // User pops back to session list BEFORE upload finishes
    Navigator.of(tester.element(composerField)).pop();
    await tester.pumpAndSettle();

    // Complete upload after detail page is disposed
    gate.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));

    expect(ctrl.activeSession!.draftText, isEmpty);
    expect(ctrl.activeSession!.messages, hasLength(1));
    expect(ctrl.activeSession!.messages.first.text, '请帮我分析这张报错截图');
    expect(ctrl.activeSession!.messages.first.attachments.first.name, 'bug013.png');

    // Re-entering session detail must have empty composer and no leftover draft
    await tester.tap(find.text('媒体联调测试'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final tfAfterReopen = tester.widget<TextField>(composerField);
    expect(tfAfterReopen.controller!.text, isEmpty);
    expect(ctrl.activeSession!.draftText, isEmpty);

    ctrl.dispose();
  });

  testWidgets('BUG-013: switching session mid-upload clears sent session draft without wiping target draft', (
    tester,
  ) async {
    final gate = Completer<void>();
    final sdk = _MediaSpyRelaySdk()..uploadGate = gate;
    final ctrl = _makeConnectedController(sdk);
    ctrl.localeMode = AppLocaleMode.zh;

    final sessA = ctrl.sessions.first;
    final sessB = PocketSession(
      localId: 's_media_2',
      runtimeSessionId: 'rt_100',
      machineUid: 'pc_node_1',
      machineName: 'MacBook-Pro',
      toolId: 'codex',
      projectName: 'Agent-Pocket',
      cwd: '/Users/dev/Agent-Pocket',
      title: '另一个会话B',
      draftText: '会话B已有草稿',
    );
    ctrl.sessions.add(sessB);

    composerMediaPickerOverride = (source) async => const [
          OutgoingAttachment(
            localId: 'draft_img_split',
            kind: PrivateMediaKind.image,
            localPath: '/nonexistent/split.png',
            name: 'split.png',
            mime: 'image/png',
            size: 2048,
          ),
        ];

    tester.view.physicalSize = const Size(1100, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(AgentPocketApp(controllerOverride: ctrl));
    await tester.pumpAndSettle();

    final composerField = find.byWidgetPredicate(
      (w) => w is TextField && w.decoration?.hintText == '发消息…',
    );
    await tester.enterText(composerField, '发给A的图片说明');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('composer_plus_btn')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('plus_menu_gallery')));
    await tester.pumpAndSettle();

    // Send on session A, then switch to session B while upload is still in flight
    await tester.tap(find.byKey(const ValueKey('composer_send_btn')));
    await tester.pump();
    expect(sessA.draftText, isEmpty);

    await tester.tap(find.text('另一个会话B'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(tester.widget<TextField>(composerField).controller!.text, '会话B已有草稿');

    // Finish upload for session A
    gate.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(sessA.draftText, isEmpty);
    expect(sessA.messages, hasLength(1));
    expect(sessB.draftText, '会话B已有草稿');
    expect(tester.widget<TextField>(composerField).controller!.text, '会话B已有草稿');

    ctrl.dispose();
  });

  testWidgets('BUG-013: failed media upload restores unsent text and attachment draft cleanly', (
    tester,
  ) async {
    final sdk = _MediaSpyRelaySdk()..failNextUpload = true;
    final ctrl = _makeConnectedController(sdk);
    ctrl.localeMode = AppLocaleMode.zh;

    composerMediaPickerOverride = (source) async => const [
          OutgoingAttachment(
            localId: 'draft_img_retry',
            kind: PrivateMediaKind.image,
            localPath: '/nonexistent/retry.png',
            name: 'retry.png',
            mime: 'image/png',
            size: 4096,
          ),
        ];

    tester.view.physicalSize = const Size(1100, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(AgentPocketApp(controllerOverride: ctrl));
    await tester.pumpAndSettle();

    final composerField = find.byWidgetPredicate(
      (w) => w is TextField && w.decoration?.hintText == '发消息…',
    );
    await tester.enterText(composerField, '重试这条图文消息');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('composer_plus_btn')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('plus_menu_gallery')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('composer_send_btn')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));

    expect(ctrl.activeSession!.messages, isEmpty);
    expect(tester.widget<TextField>(composerField).controller!.text, '重试这条图文消息');
    expect(ctrl.activeSession!.draftText, '重试这条图文消息');
    expect(find.text('retry.png'), findsOneWidget);

    ctrl.dispose();
  });

  testWidgets('REQ-007: tapping pending image thumbnail opens fullscreen preview without breaking remove button', (
    tester,
  ) async {
    final sdk = _MediaSpyRelaySdk();
    final ctrl = _makeConnectedController(sdk);
    ctrl.localeMode = AppLocaleMode.zh;

    composerMediaPickerOverride = (source) async => const [
          OutgoingAttachment(
            localId: 'draft_img_preview',
            kind: PrivateMediaKind.image,
            localPath: '/nonexistent/preview_me.png',
            name: 'preview_me.png',
            mime: 'image/png',
            size: 12345,
          ),
          OutgoingAttachment(
            localId: 'draft_vid_nopreview',
            kind: PrivateMediaKind.video,
            localPath: '/nonexistent/clip.mp4',
            name: 'clip.mp4',
            mime: 'video/mp4',
            size: 54321,
          ),
        ];

    tester.view.physicalSize = const Size(1100, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(AgentPocketApp(controllerOverride: ctrl));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('composer_plus_btn')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('plus_menu_gallery')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('composer_attachment_strip')), findsOneWidget);

    // Tapping a video thumbnail must NOT open the fullscreen image viewer
    await tester.tap(find.byKey(const ValueKey('preview_attachment_draft_vid_nopreview')));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);

    // Tapping the pending image thumbnail opens the fullscreen image viewer
    await tester.tap(find.byKey(const ValueKey('preview_attachment_draft_img_preview')));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsOneWidget);
    expect(find.byTooltip('关闭'), findsOneWidget);

    // Close the fullscreen viewer
    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);

    // Tapping the top-right × button removes the image without opening the viewer
    await tester.tap(find.byKey(const ValueKey('remove_attachment_draft_img_preview')));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    expect(find.byKey(const ValueKey('preview_attachment_draft_img_preview')), findsNothing);
    expect(find.byKey(const ValueKey('preview_attachment_draft_vid_nopreview')), findsOneWidget);

    ctrl.dispose();
  });
}
