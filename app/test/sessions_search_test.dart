import 'dart:async';
import 'dart:io';

import 'package:agent_pocket_app/domain/im_relay_port.dart';
import 'package:agent_pocket_app/main.dart';
import 'package:agent_pocket_app/src/app_l10n.dart';
import 'package:agent_pocket_app/src/pocket_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _StubRelaySdk implements ImRelaySdk {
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
  Future<void> configureFriendOnlyPrivacy() async {}
  @override
  Future<void> sendCustom({
    required String toUid,
    required Map<String, dynamic> envelope,
    bool needPersist = true,
  }) async {}
  @override
  void dispose() {
    _customCtrl.close();
    _connCtrl.close();
    _presenceCtrl.close();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

PocketController _buildController(Directory tmpDir, {AppLocaleMode locale = AppLocaleMode.zh}) {
  final ctrl = PocketController(
    sdk: _StubRelaySdk(),
    docsDirProvider: () async => tmpDir,
    clientSecretOverride: 'test_secret',
  );
  ctrl.initializing = false;
  ctrl.sdkInitialized = true;
  ctrl.relayReady = true;
  ctrl.sdkAvailability = SdkAvailability.online;
  ctrl.phoneUid = 'phone_u1';
  ctrl.accountName = 'Tester';
  ctrl.localeMode = locale;
  ctrl.machines.addAll([
    PairedMachine(nodeUid: 'pc_mac', hostName: 'Dylan-MacBook', remark: '主力 Mac', online: true),
    PairedMachine(nodeUid: 'pc_win', hostName: 'Win-Studio', online: true),
  ]);
  ctrl.pairedNodeUid = 'pc_mac';
  ctrl.pairedHostName = '主力 Mac';
  ctrl.selectedMachineFilter = 'all';
  ctrl.tools = [
    ToolBadge(id: 'antigravity', name: 'Antigravity', state: 'ready', appRunning: true, mode: 'ide', sessionCount: 1, detail: 'ok', fixHint: ''),
    ToolBadge(id: 'codex', name: 'Codex', state: 'ready', appRunning: true, mode: 'cli', sessionCount: 1, detail: 'ok', fixHint: ''),
    ToolBadge(id: 'cursor', name: 'Grok Build', state: 'ready', appRunning: true, mode: 'ide', sessionCount: 1, detail: 'ok', fixHint: ''),
    ToolBadge(id: 'qwen', name: 'Qwen', state: 'ready', appRunning: true, mode: 'cli', sessionCount: 1, detail: 'ok', fixHint: ''),
  ];
  ctrl.sessions.addAll([
    PocketSession(
      localId: 's_need',
      machineUid: 'pc_mac',
      machineName: 'Dylan-MacBook',
      toolId: 'antigravity',
      projectName: 'Agent-Pocket',
      cwd: '/Users/dylan/workspace/Agent-Pocket',
      title: '重构路由与审批流',
      lastPreview: '请确认是否继续执行发布脚本',
      needsAttention: true,
    ),
    PocketSession(
      localId: 's_run',
      machineUid: 'pc_mac',
      machineName: 'Dylan-MacBook',
      toolId: 'codex',
      projectName: 'RelayCore',
      cwd: '/Users/dylan/workspace/relay-core',
      title: 'Fix WebSocket Reconnect',
      lastPreview: 'running integration benchmark',
      running: true,
    ),
    PocketSession(
      localId: 's_grok',
      machineUid: 'pc_win',
      machineName: 'Win-Studio',
      toolId: 'cursor',
      projectName: 'BillingPortal',
      cwd: r'C:\dev\billing-portal',
      title: 'Invoice Export Pipeline',
      lastPreview: 'export csv finished cleanly',
    ),
    PocketSession(
      localId: 's_qwen',
      machineUid: 'pc_win',
      machineName: 'Win-Studio',
      toolId: 'qwen',
      projectName: 'DocsHub',
      cwd: r'C:\dev\docs-hub',
      title: '同步接口文档',
      lastPreview: '已更新 Swagger schema',
    ),
  ]);
  return ctrl;
}

Future<void> _settleFrame(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmpDir;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tmpDir = await Directory.systemTemp.createTemp('sessions_search_test_');
  });

  tearDown(() async {
    if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
  });

  group('REQ-006: Sessions list search', () {
    testWidgets('filters case-insensitively across title, project, tool, cwd, machine, and preview',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final ctrl = _buildController(tmpDir);
      addTearDown(ctrl.dispose);

      await tester.pumpWidget(AgentPocketApp(controllerOverride: ctrl));
      await _settleFrame(tester);

      final searchField = find.byKey(const ValueKey('sessions_search_field'));
      final clearBtn = find.byKey(const ValueKey('sessions_search_clear'));
      expect(searchField, findsOneWidget);
      expect(find.text('搜索会话、项目或工具…'), findsOneWidget);
      expect(clearBtn, findsNothing);

      // 1. Match title (case-insensitive) and preserve status section
      await tester.enterText(searchField, 'WEBSOCKET');
      await _settleFrame(tester);
      expect(clearBtn, findsOneWidget);
      expect(find.text('Fix WebSocket Reconnect'), findsOneWidget);
      expect(find.text('进行中'), findsOneWidget);
      expect(find.text('重构路由与审批流'), findsNothing);
      expect(find.text('Invoice Export Pipeline'), findsNothing);

      // 2. Match tool display name ("Grok Build" -> cursor)
      await tester.enterText(searchField, 'grok build');
      await _settleFrame(tester);
      expect(find.text('Invoice Export Pipeline'), findsOneWidget);
      expect(find.text('Fix WebSocket Reconnect'), findsNothing);

      // 3. Match Qwen display alias (QwenWork / 千问 / qwen)
      await tester.enterText(searchField, 'qwenwork');
      await _settleFrame(tester);
      expect(find.text('同步接口文档'), findsOneWidget);
      expect(find.text('Invoice Export Pipeline'), findsNothing);

      // 4. Match effectiveProjectName & cwd path
      await tester.enterText(searchField, 'relay-core');
      await _settleFrame(tester);
      expect(find.text('Fix WebSocket Reconnect'), findsOneWidget);
      expect(find.text('同步接口文档'), findsNothing);

      // 5. Match machine remark (machineDisplayName)
      await tester.enterText(searchField, '主力 mac');
      await _settleFrame(tester);
      expect(find.text('重构路由与审批流'), findsOneWidget);
      expect(find.text('Fix WebSocket Reconnect'), findsOneWidget);
      expect(find.text('Invoice Export Pipeline'), findsNothing);

      // 6. Match lastPreview
      await tester.enterText(searchField, 'swagger schema');
      await _settleFrame(tester);
      expect(find.text('同步接口文档'), findsOneWidget);
      expect(find.text('重构路由与审批流'), findsNothing);

      // 7. Clear button clears query, restores all sessions, and unfocuses field
      await tester.tap(clearBtn);
      await _settleFrame(tester);
      expect(clearBtn, findsNothing);
      expect(tester.widget<TextField>(searchField).focusNode?.hasFocus, isFalse);
      expect(find.text('重构路由与审批流'), findsOneWidget);
      expect(find.text('Fix WebSocket Reconnect'), findsOneWidget);
      expect(find.text('Invoice Export Pipeline'), findsOneWidget);
      expect(find.text('同步接口文档'), findsOneWidget);
    });

    testWidgets('stacks with machine, project, and tool filters and handles empty state + reset',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final ctrl = _buildController(tmpDir);
      addTearDown(ctrl.dispose);

      await tester.pumpWidget(AgentPocketApp(controllerOverride: ctrl));
      await _settleFrame(tester);

      final searchField = find.byKey(const ValueKey('sessions_search_field'));

      // Combine machine filter (pc_mac) + search ("主力 mac")
      ctrl.selectedMachineFilter = 'pc_mac';
      ctrl.notifyListeners();
      await _settleFrame(tester);
      await tester.enterText(searchField, '主力 mac');
      await _settleFrame(tester);
      expect(find.text('重构路由与审批流'), findsOneWidget);
      expect(find.text('Fix WebSocket Reconnect'), findsOneWidget);
      expect(find.text('Invoice Export Pipeline'), findsNothing);

      // Stack tool filter ("GPT Codex") on top of machine + search
      await tester.ensureVisible(find.text('GPT Codex'));
      await _settleFrame(tester);
      await tester.tap(find.text('GPT Codex'));
      await _settleFrame(tester);
      expect(find.text('Fix WebSocket Reconnect'), findsOneWidget);
      expect(find.text('重构路由与审批流'), findsNothing);

      // Stack project filter (RelayCore) + unmatched search -> empty state
      final relayGroup = ctrl.projectFilterGroups.firstWhere((g) => g.name == 'RelayCore');
      ctrl.setProjectFilter(relayGroup.key);
      await _settleFrame(tester);
      await tester.enterText(searchField, 'nonexistent_xyz');
      await _settleFrame(tester);
      expect(find.text('未找到匹配“nonexistent_xyz”的会话'), findsOneWidget);
      expect(find.byKey(const ValueKey('sessions_search_empty_clear')), findsOneWidget);
      expect(find.byKey(const ValueKey('sessions_search_reset_filters')), findsOneWidget);

      // Tap "清空搜索" restores project+tool-filtered session
      await tester.tap(find.byKey(const ValueKey('sessions_search_empty_clear')));
      await _settleFrame(tester);
      expect(find.text('Fix WebSocket Reconnect'), findsOneWidget);
      expect(find.text('重构路由与审批流'), findsNothing);

      // Enter unmatched again and tap "重置全部筛选" -> clears search, project, and tool filters
      await tester.enterText(searchField, 'nope');
      await _settleFrame(tester);
      await tester.tap(find.byKey(const ValueKey('sessions_search_reset_filters')));
      await _settleFrame(tester);
      expect(find.text('重构路由与审批流'), findsOneWidget);
      expect(find.text('Fix WebSocket Reconnect'), findsOneWidget);

      // Drain 600ms workspace cache save debounce timer before test exit.
      await tester.pump(const Duration(milliseconds: 700));
    });

    testWidgets('dismisses keyboard on drag and renders cleanly in iPad sidebar & English locale',
        (tester) async {
      // 1024x768 uses the 332px narrow iPad sidebar width.
      tester.view.physicalSize = const Size(1024, 768);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final ctrl = _buildController(tmpDir, locale: AppLocaleMode.en);
      ctrl.activeSession = ctrl.sessions.last;
      addTearDown(ctrl.dispose);

      await tester.pumpWidget(AgentPocketApp(controllerOverride: ctrl));
      await _settleFrame(tester);

      final searchField = find.byKey(const ValueKey('sessions_search_field'));
      expect(searchField, findsOneWidget);
      expect(find.text('Search sessions, projects, or tools…'), findsOneWidget);

      await tester.tap(searchField);
      await _settleFrame(tester);
      expect(tester.widget<TextField>(searchField).focusNode?.hasFocus, isTrue);

      // Dragging the session list dismisses keyboard via ScrollViewKeyboardDismissBehavior.onDrag
      await tester.drag(find.text('Fix WebSocket Reconnect'), const Offset(0, -120));
      await _settleFrame(tester);
      expect(tester.widget<TextField>(searchField).focusNode?.hasFocus, isFalse);
      expect(tester.takeException(), isNull);
    });
  });
}
