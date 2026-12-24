import 'dart:async';
import 'dart:io';

import 'package:agent_pocket_app/domain/im_relay_port.dart';
import 'package:agent_pocket_app/main.dart';
import 'package:agent_pocket_app/src/app_l10n.dart';
import 'package:agent_pocket_app/src/pocket_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _KeyboardTestRelaySdk implements ImRelaySdk {
  final _customCtrl = StreamController<CustomMessageEvent>.broadcast();
  final _connCtrl = StreamController<ConnectionSnapshot>.broadcast();
  final _presenceCtrl = StreamController<ContactPresenceEvent>.broadcast();

  @override
  Stream<CustomMessageEvent> get customMessages => _customCtrl.stream;
  @override
  Stream<ConnectionSnapshot> get connectionSnapshots => _connCtrl.stream;
  @override
  Stream<ContactPresenceEvent> get presenceEvents => _presenceCtrl.stream;

  @override
  Future<void> sendCustom({
    required String toUid,
    required Map<String, dynamic> envelope,
    bool needPersist = true,
  }) async {}

  @override
  Future<void> sendPrivateMedia(
    PrivateMediaUploadRequest request, {
    int timeoutMs = 120000,
    void Function(MediaUploadProgress progress)? onProgress,
  }) async {}

  @override
  String loggedInUser() => 'phone_u1';

  @override
  Future<List<ConversationRow>> refreshConversations() async => const [];

  @override
  void dispose() {
    _customCtrl.close();
    _connCtrl.close();
    _presenceCtrl.close();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

PocketController _buildController(
  _KeyboardTestRelaySdk sdk,
  Directory tmpDir, {
  required int messageCount,
}) {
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
  ctrl.machines.add(
    PairedMachine(
      nodeUid: 'pc_mac',
      hostName: 'Dylan-MacBook',
      online: true,
      os: 'macos',
    ),
  );
  ctrl.pairedNodeUid = 'pc_mac';
  ctrl.pairedHostName = 'Dylan-MacBook';

  final sess = PocketSession(
    localId: 'sess_kb_1',
    runtimeSessionId: 'rt_kb_1',
    machineUid: 'pc_mac',
    machineName: 'Dylan-MacBook',
    toolId: 'codex',
    cwd: '/Users/dylan/workspace/Agent-Pocket',
    title: 'Keyboard Scroll Test',
  );
  for (var i = 1; i <= messageCount; i++) {
    sess.messages.add(
      ChatEntry(
        kind: i.isOdd ? MessageKind.user : MessageKind.assistant,
        text: 'Message #$i — sample content line for keyboard scroll verification.',
      ),
    );
  }
  ctrl.sessions.add(sess);
  ctrl.activeSession = sess;
  return ctrl;
}

Future<void> _openPhoneSessionDetail(
  WidgetTester tester,
  PocketController ctrl,
) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = const Size(390, 844);
  tester.view.viewInsets = FakeViewPadding.zero;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
    tester.view.resetViewInsets();
  });

  await tester.pumpWidget(AgentPocketApp(controllerOverride: ctrl));
  await tester.pumpAndSettle();

  await tester.tap(find.text('Keyboard Scroll Test'));
  await tester.pumpAndSettle();
  // Drain _scrollToBottom's 90ms delayed second pass
  await tester.pump(const Duration(milliseconds: 120));
  await tester.pumpAndSettle();
}

ScrollController _detailListController(WidgetTester tester) {
  final listViews = tester.widgetList<ListView>(find.byType(ListView)).toList();
  expect(listViews, isNotEmpty);
  final ctrl = listViews.last.controller;
  expect(ctrl, isNotNull);
  return ctrl!;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmpDir;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tmpDir = await Directory.systemTemp.createTemp('pocket_kb_scroll_test_');
  });

  tearDown(() async {
    if (await tmpDir.exists()) {
      await tmpDir.delete(recursive: true);
    }
  });

  testWidgets('Phone: opening keyboard pushes bottom messages above composer', (
    tester,
  ) async {
    final sdk = _KeyboardTestRelaySdk();
    final ctrl = _buildController(sdk, tmpDir, messageCount: 24);
    addTearDown(ctrl.dispose);

    await _openPhoneSessionDetail(tester, ctrl);

    final scrollCtrl = _detailListController(tester);
    final initialMax = scrollCtrl.position.maxScrollExtent;
    expect(initialMax, greaterThan(0));
    expect(scrollCtrl.offset, closeTo(initialMax, 2.0));

    // Tap composer TextField and simulate multi-step keyboard slide-up
    await tester.tap(find.byType(TextField));
    await tester.pump();

    tester.view.viewInsets = const FakeViewPadding(bottom: 160);
    await tester.pump();
    await tester.pump();

    tester.view.viewInsets = const FakeViewPadding(bottom: 320);
    await tester.pump();
    await tester.pump();

    final keyboardMax = scrollCtrl.position.maxScrollExtent;
    expect(keyboardMax, greaterThan(initialMax + 250));
    expect(scrollCtrl.offset, closeTo(keyboardMax, 2.0));

    // Latest message must be visible above the TextField (not covered by keyboard)
    final lastMsgFinder = find.textContaining('Message #24');
    expect(lastMsgFinder, findsOneWidget);
    final lastMsgRect = tester.getRect(lastMsgFinder);
    final inputRect = tester.getRect(find.byType(TextField));
    expect(lastMsgRect.bottom, lessThanOrEqualTo(inputRect.top));
  });

  testWidgets('Phone: short list that overflows only when keyboard opens scrolls to bottom', (
    tester,
  ) async {
    final sdk = _KeyboardTestRelaySdk();
    final ctrl = _buildController(sdk, tmpDir, messageCount: 4);
    addTearDown(ctrl.dispose);

    await _openPhoneSessionDetail(tester, ctrl);

    final scrollCtrl = _detailListController(tester);
    expect(scrollCtrl.position.maxScrollExtent, equals(0));

    await tester.tap(find.byType(TextField));
    await tester.pump();
    tester.view.viewInsets = const FakeViewPadding(bottom: 420);
    await tester.pump();
    await tester.pump();

    expect(scrollCtrl.position.maxScrollExtent, greaterThan(0));
    expect(scrollCtrl.offset, closeTo(scrollCtrl.position.maxScrollExtent, 2.0));

    final lastMsgRect = tester.getRect(find.textContaining('Message #4'));
    final inputRect = tester.getRect(find.byType(TextField));
    expect(lastMsgRect.bottom, lessThanOrEqualTo(inputRect.top));
  });

  testWidgets('Phone: viewing history far from bottom without focus is not yanked down', (
    tester,
  ) async {
    final sdk = _KeyboardTestRelaySdk();
    final ctrl = _buildController(sdk, tmpDir, messageCount: 28);
    addTearDown(ctrl.dispose);

    await _openPhoneSessionDetail(tester, ctrl);

    final scrollCtrl = _detailListController(tester);
    scrollCtrl.jumpTo(0);
    await tester.pumpAndSettle();
    expect(scrollCtrl.offset, closeTo(0, 1.0));

    // External inset increase while user is reading top history without focusing composer
    tester.view.viewInsets = const FakeViewPadding(bottom: 280);
    await tester.pump();
    await tester.pump();

    expect(scrollCtrl.offset, lessThan(40.0));
  });

  testWidgets('Phone: focusing composer from history position scrolls to bottom on keyboard open', (
    tester,
  ) async {
    final sdk = _KeyboardTestRelaySdk();
    final ctrl = _buildController(sdk, tmpDir, messageCount: 24);
    addTearDown(ctrl.dispose);

    await _openPhoneSessionDetail(tester, ctrl);

    final scrollCtrl = _detailListController(tester);
    scrollCtrl.jumpTo(0);
    await tester.pumpAndSettle();
    expect(scrollCtrl.offset, closeTo(0, 1.0));

    await tester.tap(find.byType(TextField));
    await tester.pump();
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pump();
    await tester.pump();
    await tester.pump();

    expect(scrollCtrl.offset, closeTo(scrollCtrl.position.maxScrollExtent, 2.0));
  });

  testWidgets('iPad split view (embedded): opening keyboard scrolls detail list to bottom', (
    tester,
  ) async {
    final sdk = _KeyboardTestRelaySdk();
    final ctrl = _buildController(sdk, tmpDir, messageCount: 24);
    addTearDown(ctrl.dispose);

    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.viewInsets = FakeViewPadding.zero;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.view.resetViewInsets();
    });

    await tester.pumpWidget(AgentPocketApp(controllerOverride: ctrl));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 120));
    await tester.pumpAndSettle();

    final scrollCtrl = _detailListController(tester);
    final initialMax = scrollCtrl.position.maxScrollExtent;
    expect(initialMax, greaterThan(0));
    expect(scrollCtrl.offset, closeTo(initialMax, 2.0));

    final composerField = find.byWidgetPredicate(
      (w) => w is TextField && w.decoration?.hintText == '发消息…',
    );
    expect(composerField, findsOneWidget);

    await tester.tap(composerField);
    await tester.pump();
    tester.view.viewInsets = const FakeViewPadding(bottom: 340);
    await tester.pump();
    await tester.pump();

    final keyboardMax = scrollCtrl.position.maxScrollExtent;
    expect(keyboardMax, greaterThan(initialMax + 250));
    expect(scrollCtrl.offset, closeTo(keyboardMax, 2.0));

    final lastMsgRect = tester.getRect(find.textContaining('Message #24'));
    final inputRect = tester.getRect(composerField);
    expect(lastMsgRect.bottom, lessThanOrEqualTo(inputRect.top));
  });

  testWidgets('Phone: dragging up to read history after opening keyboard is not pulled back', (
    tester,
  ) async {
    final sdk = _KeyboardTestRelaySdk();
    final ctrl = _buildController(sdk, tmpDir, messageCount: 28);
    addTearDown(ctrl.dispose);

    await _openPhoneSessionDetail(tester, ctrl);

    final scrollCtrl = _detailListController(tester);
    await tester.tap(find.byType(TextField));
    await tester.pump();
    tester.view.viewInsets = const FakeViewPadding(bottom: 280);
    await tester.pump();
    await tester.pump();
    expect(scrollCtrl.offset, closeTo(scrollCtrl.position.maxScrollExtent, 2.0));

    // User manually drags down (scrolls up toward older history)
    await tester.drag(find.byType(ListView).last, const Offset(0, 420));
    await tester.pumpAndSettle();
    final offsetAfterDrag = scrollCtrl.offset;
    expect(scrollCtrl.position.maxScrollExtent - offsetAfterDrag, greaterThan(200));

    // Keyboard height grows slightly (e.g. candidate bar) while user reads history
    tester.view.viewInsets = const FakeViewPadding(bottom: 320);
    await tester.pump();
    await tester.pump();

    expect(scrollCtrl.offset, closeTo(offsetAfterDrag, 5.0));
  });

  testWidgets('BUG-011: Phone frame-by-frame timedDrag toward history is never locked or yanked back', (
    tester,
  ) async {
    final sdk = _KeyboardTestRelaySdk();
    final ctrl = _buildController(sdk, tmpDir, messageCount: 30);
    // Include Markdown code blocks and multi-line content like real sessions
    final sess = ctrl.activeSession!;
    for (int i = 0; i < sess.messages.length; i++) {
      if (i.isOdd) {
        sess.messages[i] = ChatEntry(
          kind: MessageKind.assistant,
          text: '### Reply #${i + 1}\n\n```dart\nfinal value = ${i + 1};\nprint(value);\n```\nExtra paragraph line for realistic height.',
        );
      }
    }
    addTearDown(ctrl.dispose);

    await _openPhoneSessionDetail(tester, ctrl);

    final scrollCtrl = _detailListController(tester);
    final initialMax = scrollCtrl.position.maxScrollExtent;
    expect(initialMax, greaterThan(800));
    expect(scrollCtrl.offset, closeTo(initialMax, 2.0));

    // Realistic slow multi-frame finger swipe down (scrolling UP toward older history)
    await tester.timedDrag(
      find.byType(ListView).last,
      const Offset(0, 360),
      const Duration(milliseconds: 400),
    );
    await tester.pumpAndSettle();

    final afterFirstSwipe = scrollCtrl.offset;
    expect(
      scrollCtrl.position.maxScrollExtent - afterFirstSwipe,
      greaterThan(200),
      reason: 'Slow multi-frame swipe toward history must not be yanked back to bottom',
    );

    // Second swipe continues scrolling further into history without sticking
    await tester.timedDrag(
      find.byType(ListView).last,
      const Offset(0, 360),
      const Duration(milliseconds: 400),
    );
    await tester.pumpAndSettle();

    expect(scrollCtrl.offset, lessThan(afterFirstSwipe - 150));

    // While reading history, streaming updates on the latest message must not yank user back
    final readingOffset = scrollCtrl.offset;
    sess.messages.last.text += '\nStreamed chunk 1\nStreamed chunk 2\nStreamed chunk 3';
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    ctrl.notifyListeners();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    expect(scrollCtrl.offset, closeTo(readingOffset, 20.0));

    // Return to bottom and verify BUG-009 keyboard auto-scroll still works
    scrollCtrl.jumpTo(scrollCtrl.position.maxScrollExtent);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(TextField));
    await tester.pump();
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pump();
    await tester.pump();

    expect(scrollCtrl.offset, closeTo(scrollCtrl.position.maxScrollExtent, 2.0));
  });
}
