import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agent_pocket_app/src/im_sdk_ffi.dart';
import 'package:agent_pocket_app/src/pocket_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _DummyRelaySdk implements ImRelaySdk {
  final StreamController<CustomMessageEvent> _incoming =
      StreamController<CustomMessageEvent>.broadcast();
  final StreamController<ConnectionSnapshot> _conn =
      StreamController<ConnectionSnapshot>.broadcast();
  final List<({String toUid, Map<String, dynamic> envelope})> sent = [];
  int _seq = 1;

  void emitIncoming(String senderUid, Map<String, dynamic> envelope) {
    final seq = _seq++;
    _incoming.add(CustomMessageEvent(
      messageId: 'msg_$seq',
      conversationId: 'conv_$senderUid',
      senderUserId: senderUid,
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
  Future<void> configureFriendOnlyPrivacy() async {}

  @override
  Future<void> sendCustom({
    required String toUid,
    required Map<String, dynamic> envelope,
    bool needPersist = true,
  }) async {
    sent.add((toUid: toUid, envelope: envelope));
  }

  @override
  void dispose() {
    _incoming.close();
    _conn.close();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  group('ProjectFilterGroup & PocketController project filtering', () {
    test('normalizes trailing slashes and aggregates cross-tool sessions by path', () {
      final ctrl = PocketController(sdk: _DummyRelaySdk());
      ctrl.sessions.addAll([
        PocketSession(
          localId: 's1',
          toolId: 'antigravity',
          projectName: 'Agent-Pocket',
          cwd: '/Users/dylan/workspace/Agent-Pocket/',
          title: 'Fix drawer',
          running: true,
        ),
        PocketSession(
          localId: 's2',
          toolId: 'codex',
          projectName: '',
          cwd: '/Users/dylan/workspace/Agent-Pocket',
          title: 'Add unit tests',
        ),
        PocketSession(
          localId: 's3',
          toolId: 'cursor',
          projectName: 'OtherRepo',
          cwd: '/Users/dylan/workspace/OtherRepo',
          title: 'Need approval',
          needsAttention: true,
        ),
        PocketSession(
          localId: 's4',
          toolId: 'antigravity',
          projectName: 'outside-of-project',
          cwd: '',
          title: 'Quick chat',
        ),
      ]);

      final groups = ctrl.projectFilterGroups;
      expect(groups.length, 3);

      // Sorted: needsAttention first, then running, then unassigned last.
      expect(groups[0].name, 'OtherRepo');
      expect(groups[0].needCount, 1);
      expect(groups[0].sessionCount, 1);

      expect(groups[1].name, 'Agent-Pocket');
      expect(groups[1].key, '/Users/dylan/workspace/Agent-Pocket');
      expect(groups[1].sessionCount, 2);
      expect(groups[1].runningCount, 1);

      expect(groups[2].isUnassigned, isTrue);
      expect(groups[2].key, ProjectFilterGroup.unassignedKey);
      expect(groups[2].sessionCount, 1);

      // Filter by Agent-Pocket returns both antigravity and codex sessions.
      ctrl.setProjectFilter('/Users/dylan/workspace/Agent-Pocket');
      expect(ctrl.activeProjectFilterKey, '/Users/dylan/workspace/Agent-Pocket');
      expect(ctrl.sessionsForSelectedContext.map((s) => s.localId).toList(), ['s1', 's2']);

      // Fallback to 'all' if selected project no longer exists.
      ctrl.setProjectFilter('/nonexistent/path');
      expect(ctrl.activeProjectFilterKey, ProjectFilterGroup.allKey);
      expect(ctrl.sessionsForSelectedContext.length, 4);
    });

    test('shortPath abbreviates home directories', () {
      expect(
        ProjectFilterGroup.shortPath('/Users/dylan/workspace/Agent-Pocket/'),
        '~/workspace/Agent-Pocket',
      );
      expect(
        ProjectFilterGroup.shortPath('/home/dev/repo'),
        '~/repo',
      );
    });

    test('keeps same-name and same-path projects separated across machines', () {
      final ctrl = PocketController(sdk: _DummyRelaySdk());
      ctrl.machines.addAll([
        PairedMachine(nodeUid: 'node_mac_work', hostName: 'Work MacBook'),
        PairedMachine(nodeUid: 'node_mac_home', hostName: 'Home Mac Studio'),
      ]);
      ctrl.selectedMachineFilter = 'all';

      ctrl.sessions.addAll([
        PocketSession(
          localId: 's_work_1',
          machineUid: 'node_mac_work',
          machineName: 'Work MacBook',
          toolId: 'antigravity',
          projectName: 'Agent-Pocket',
          cwd: '/Users/dylan/workspace/Agent-Pocket',
          title: 'Work session',
        ),
        PocketSession(
          localId: 's_home_1',
          machineUid: 'node_mac_home',
          machineName: 'Home Mac Studio',
          toolId: 'codex',
          projectName: 'Agent-Pocket',
          cwd: '/Users/dylan/workspace/Agent-Pocket',
          title: 'Home session',
        ),
        PocketSession(
          localId: 's_home_2',
          machineUid: 'node_mac_home',
          machineName: 'Home Mac Studio',
          toolId: 'cursor',
          projectName: 'Agent-Pocket',
          cwd: '/Users/dylan/workspace/Agent-Pocket/',
          title: 'Home session 2',
        ),
      ]);

      expect(ctrl.isAllMachinesMultiView, isTrue);

      final groups = ctrl.projectFilterGroups;
      expect(groups.length, 2);

      final workGroup = groups.firstWhere((g) => g.machineUid == 'node_mac_work');
      final homeGroup = groups.firstWhere((g) => g.machineUid == 'node_mac_home');

      expect(workGroup.name, 'Agent-Pocket');
      expect(workGroup.machineName, 'Work MacBook');
      expect(workGroup.sessionCount, 1);
      expect(
        workGroup.displaySubtitle(showMachine: true),
        'Work MacBook · ~/workspace/Agent-Pocket',
      );
      expect(
        workGroup.displaySubtitle(showMachine: false),
        '~/workspace/Agent-Pocket',
      );

      expect(homeGroup.name, 'Agent-Pocket');
      expect(homeGroup.machineName, 'Home Mac Studio');
      expect(homeGroup.sessionCount, 2);
      expect(workGroup.key, isNot(homeGroup.key));

      // Selecting Work MacBook's project only shows its session.
      ctrl.setProjectFilter(workGroup.key);
      expect(
        ctrl.sessionsForSelectedContext.map((s) => s.localId).toList(),
        ['s_work_1'],
      );

      // Selecting Home Mac Studio's project shows both of its sessions.
      ctrl.setProjectFilter(homeGroup.key);
      expect(
        ctrl.sessionsForSelectedContext.map((s) => s.localId).toList(),
        ['s_home_1', 's_home_2'],
      );
    });

    test('routes send and incoming events for non-primary machine sessions', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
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
          {'node_uid': 'node_mac_work', 'host_name': 'Work MacBook'},
          {'node_uid': 'node_mac_home', 'host_name': 'Home Mac Studio'},
        ]),
        'paired_node_uid_u_owner': 'node_mac_work',
      });
      final tmpDir = await Directory.systemTemp.createTemp('ap_multi_machine_test_');
      addTearDown(() async {
        if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
      });

      final sdk = _DummyRelaySdk();
      final ctrl = PocketController(
        sdk: sdk,
        docsDirProvider: () async => tmpDir,
        clientSecretOverride: 'test-secret',
      );
      addTearDown(ctrl.dispose);
      await ctrl.bootstrap();

      final workSess = PocketSession(
        localId: 's_work',
        runtimeSessionId: 'rt_shared_id',
        machineUid: 'node_mac_work',
        machineName: 'Work MacBook',
        toolId: 'codex',
        projectName: 'Agent-Pocket',
        cwd: '/Users/dylan/workspace/Agent-Pocket',
        title: 'Work session',
      );
      final homeSess = PocketSession(
        localId: 's_home',
        runtimeSessionId: 'rt_shared_id',
        machineUid: 'node_mac_home',
        machineName: 'Home Mac Studio',
        toolId: 'codex',
        projectName: 'Agent-Pocket',
        cwd: '/Users/dylan/workspace/Agent-Pocket',
        title: 'Home session',
      );
      ctrl.sessions.addAll([workSess, homeSess]);

      // Open and send message in Home Mac Studio session while pairedNodeUid is Work MacBook.
      await ctrl.openSession(homeSess);
      await ctrl.sendInActiveSession('ping home');

      final submit = sdk.sent.firstWhere((e) => e.envelope['kind'] == 'task.submit');
      expect(submit.toUid, 'node_mac_home');

      // Incoming stream.final from Home Mac Studio updates homeSess (not workSess).
      sdk.emitIncoming('node_mac_home', {
        'v': 1,
        'kind': 'stream.final',
        'payload': {
          'runtime_session_id': 'rt_shared_id',
          'markdown': 'pong from home',
        },
      });
      await Future<void>.delayed(Duration.zero);

      expect(homeSess.messages.any((m) => m.text == 'pong from home'), isTrue);
      expect(workSess.messages.any((m) => m.text == 'pong from home'), isFalse);
    });

    test('toolsForSelectedContext excludes not_installed tools per machine and in all-machines view', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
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
          {'node_uid': 'node_mac_work', 'host_name': 'Work MacBook'},
          {'node_uid': 'node_mac_home', 'host_name': 'Home Mac Studio'},
        ]),
        'paired_node_uid_u_owner': 'node_mac_work',
      });
      final tmpDir = await Directory.systemTemp.createTemp('ap_tool_vis_test_');
      addTearDown(() async {
        if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
      });

      final sdk = _DummyRelaySdk();
      final ctrl = PocketController(
        sdk: sdk,
        docsDirProvider: () async => tmpDir,
        clientSecretOverride: 'test-secret',
      );
      addTearDown(ctrl.dispose);
      await ctrl.bootstrap();

      sdk.emitIncoming('node_mac_work', {
        'v': 1,
        'kind': 'node.tools',
        'payload': {
          'sig': 't1',
          'tools': [
            {'id': 'antigravity', 'name': 'Antigravity', 'state': 'ready', 'session_count': 5},
            {'id': 'dsh', 'name': 'DSH', 'state': 'not_installed', 'session_count': 0},
            {'id': 'cursor', 'name': 'Cursor', 'state': 'not_installed', 'session_count': 0},
          ],
        },
      });
      sdk.emitIncoming('node_mac_work', {
        'v': 1,
        'kind': 'node.sessions',
        'payload': {
          'sig': 's1',
          'sessions': [
            {'tool': 'cursor', 'session_id': 'stale_cursor', 'title': 'Stale cached session'},
          ],
        },
      });
      sdk.emitIncoming('node_mac_home', {
        'v': 1,
        'kind': 'node.tools',
        'payload': {
          'sig': 't2',
          'tools': [
            {'id': 'antigravity', 'name': 'Antigravity', 'state': 'ready', 'session_count': 3},
            {'id': 'dsh', 'name': 'DSH', 'state': 'not_running', 'session_count': 1},
            {'id': 'cursor', 'name': 'Cursor', 'state': 'not_installed', 'session_count': 0},
          ],
        },
      });
      await Future<void>.delayed(Duration.zero);

      // All-machines view: includes antigravity + dsh (installed on home), excludes cursor (not_installed everywhere).
      expect(ctrl.toolsForSelectedContext.map((t) => t.id).toList(), ['antigravity', 'dsh']);

      // Single-machine view (Work MacBook): excludes both dsh and cursor even though cursor has a cached session.
      await ctrl.setMachineFilter('node_mac_work');
      expect(ctrl.toolsForSelectedContext.map((t) => t.id).toList(), ['antigravity']);

      // Single-machine view (Home Mac Studio): shows antigravity + dsh, hides cursor.
      await ctrl.setMachineFilter('node_mac_home');
      expect(ctrl.toolsForSelectedContext.map((t) => t.id).toList(), ['antigravity', 'dsh']);
    });

    test('BUG-012: selecting a project requests sessions.list, merges sessions.list.ack, and survives truncated node.sync', () async {
      final futureExp = DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600;
      SharedPreferences.setMockInitialValues({
        'phone_account': 'owner@example.com',
        'phone_password': 'secret',
        'phone_uid': 'u_owner',
        'im_access_token': 'at_cached',
        'im_refresh_token': 'rt_cached',
        'im_token_expires_at': futureExp,
        'im_allow_everyone_done_u_owner': true,
        'paired_machines_u_owner': jsonEncode([
          {'node_uid': 'node_mac', 'host_name': 'Mac Studio'},
        ]),
        'paired_node_uid_u_owner': 'node_mac',
      });
      final tmpDir = await Directory.systemTemp.createTemp('ap_bug012_test_');
      addTearDown(() async {
        if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
      });

      final sdk = _DummyRelaySdk();
      final ctrl = PocketController(
        sdk: sdk,
        docsDirProvider: () async => tmpDir,
        clientSecretOverride: 'test-secret',
      );
      addTearDown(ctrl.dispose);
      await ctrl.bootstrap();
      ctrl.relayReady = true;

      // Initial truncated node.sessions has only 1 Astro antigravity session + 1 Agent-Pocket session.
      sdk.emitIncoming('node_mac', {
        'v': 1,
        'kind': 'node.sessions',
        'payload': {
          'sig': 's_init',
          'sessions': [
            {
              'tool_id': 'antigravity',
              'runtime_session_id': 'agy_astro_1',
              'title': '社群压力测试评估',
              'project_name': 'Astro',
              'project_path': '/Users/dylan/workspace/Astro',
              'updated_at': '2026-12-24T04:58:33Z',
              'status': 'RUN_STATE_IDLE',
            },
            {
              'tool_id': 'antigravity',
              'runtime_session_id': 'agy_ap_1',
              'title': '需求bug记录',
              'project_name': 'Agent-Pocket',
              'project_path': '/Users/dylan/workspace/Agent-Pocket',
              'updated_at': '2026-12-24T14:59:23Z',
              'status': 'RUN_STATE_IDLE',
            },
          ],
        },
      });
      await Future<void>.delayed(Duration.zero);

      sdk.sent.clear();
      ctrl.setProjectFilter('node_mac::/Users/dylan/workspace/Astro');
      await Future<void>.delayed(Duration.zero);

      // Should have sent on-demand sessions.list for /Users/dylan/workspace/Astro.
      final listReq = sdk.sent.where((e) => e.envelope['kind'] == 'sessions.list').toList();
      expect(listReq.length, 1);
      expect(listReq.first.toUid, 'node_mac');
      expect(listReq.first.envelope['project_path'], '/Users/dylan/workspace/Astro');

      // Connector replies with full Astro sessions (including older ones not in node.sync).
      sdk.emitIncoming('node_mac', {
        'v': 1,
        'kind': 'sessions.list.ack',
        'payload': {
          'project_path': '/Users/dylan/workspace/Astro',
          'sessions': [
            {
              'tool_id': 'antigravity',
              'runtime_session_id': 'agy_astro_1',
              'title': '社群压力测试评估',
              'project_name': 'Astro',
              'project_path': '/Users/dylan/workspace/Astro',
              'updated_at': '2026-12-24T04:58:33Z',
              'status': 'RUN_STATE_IDLE',
            },
            {
              'tool_id': 'antigravity',
              'runtime_session_id': 'agy_astro_2',
              'title': '单一社群产品',
              'project_name': 'Astro',
              'project_path': '/Users/dylan/workspace/Astro',
              'updated_at': '2026-12-21T16:43:06Z',
              'status': 'RUN_STATE_IDLE',
            },
            {
              'tool_id': 'antigravity',
              'runtime_session_id': 'agy_astro_3',
              'title': 'Git Pull Code',
              'project_name': 'Astro',
              'project_path': '/Users/dylan/workspace/Astro',
              'updated_at': '2026-12-20T09:48:36Z',
              'status': 'RUN_STATE_IDLE',
            },
          ],
        },
      });
      await Future<void>.delayed(Duration.zero);

      expect(
        ctrl.sessionsForSelectedContext.map((s) => s.runtimeSessionId).toSet(),
        {'agy_astro_1', 'agy_astro_2', 'agy_astro_3'},
      );
      // Other projects' sessions must remain intact.
      expect(ctrl.sessions.any((s) => s.runtimeSessionId == 'agy_ap_1'), isTrue);

      // A subsequent truncated node.sync must NOT wipe out agy_astro_2/3 while Astro is active,
      // and should trigger a fresh sessions.list refresh.
      sdk.sent.clear();
      sdk.emitIncoming('node_mac', {
        'v': 1,
        'kind': 'node.sessions',
        'payload': {
          'sig': 's_trunc',
          'sessions': [
            {
              'tool_id': 'antigravity',
              'runtime_session_id': 'agy_astro_1',
              'title': '社群压力测试评估',
              'project_name': 'Astro',
              'project_path': '/Users/dylan/workspace/Astro',
              'updated_at': '2026-12-24T04:58:33Z',
              'status': 'RUN_STATE_IDLE',
            },
            {
              'tool_id': 'antigravity',
              'runtime_session_id': 'agy_ap_1',
              'title': '需求bug记录',
              'project_name': 'Agent-Pocket',
              'project_path': '/Users/dylan/workspace/Agent-Pocket',
              'updated_at': '2026-12-24T14:59:23Z',
              'status': 'RUN_STATE_IDLE',
            },
          ],
        },
      });
      await Future<void>.delayed(Duration.zero);

      expect(
        ctrl.sessionsForSelectedContext.map((s) => s.runtimeSessionId).toSet(),
        {'agy_astro_1', 'agy_astro_2', 'agy_astro_3'},
      );
      expect(sdk.sent.any((e) => e.envelope['kind'] == 'sessions.list'), isTrue);

      // Authoritative sessions.list.ack with agy_astro_3 deleted removes agy_astro_3 cleanly.
      sdk.emitIncoming('node_mac', {
        'v': 1,
        'kind': 'sessions.list.ack',
        'payload': {
          'project_path': '/Users/dylan/workspace/Astro',
          'sessions': [
            {
              'tool_id': 'antigravity',
              'runtime_session_id': 'agy_astro_1',
              'title': '社群压力测试评估',
              'project_name': 'Astro',
              'project_path': '/Users/dylan/workspace/Astro',
              'updated_at': '2026-12-24T04:58:33Z',
              'status': 'RUN_STATE_IDLE',
            },
            {
              'tool_id': 'antigravity',
              'runtime_session_id': 'agy_astro_2',
              'title': '单一社群产品',
              'project_name': 'Astro',
              'project_path': '/Users/dylan/workspace/Astro',
              'updated_at': '2026-12-21T16:43:06Z',
              'status': 'RUN_STATE_IDLE',
            },
          ],
        },
      });
      await Future<void>.delayed(Duration.zero);

      expect(
        ctrl.sessionsForSelectedContext.map((s) => s.runtimeSessionId).toSet(),
        {'agy_astro_1', 'agy_astro_2'},
      );
      expect(ctrl.sessions.any((s) => s.runtimeSessionId == 'agy_ap_1'), isTrue);
    });

    test('merges 0-session node.projects into projectFilterGroups above unassigned and fetches sessions.list on tap', () async {
      final futureExp = DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600;
      SharedPreferences.setMockInitialValues({
        'phone_account': 'owner@example.com',
        'phone_password': 'secret',
        'phone_uid': 'u_owner',
        'im_access_token': 'at_cached',
        'im_refresh_token': 'rt_cached',
        'im_token_expires_at': futureExp,
        'im_allow_everyone_done_u_owner': true,
        'paired_machines_u_owner': jsonEncode([
          {'node_uid': 'node_mac', 'host_name': 'Mac Studio'},
        ]),
        'paired_node_uid_u_owner': 'node_mac',
      });
      final tmpDir = await Directory.systemTemp.createTemp('ap_zero_proj_test_');
      addTearDown(() async {
        if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
      });

      final sdk = _DummyRelaySdk();
      final ctrl = PocketController(
        sdk: sdk,
        docsDirProvider: () async => tmpDir,
        clientSecretOverride: 'test-secret',
      );
      addTearDown(ctrl.dispose);
      await ctrl.bootstrap();
      ctrl.relayReady = true;

      sdk.emitIncoming('node_mac', {
        'v': 1,
        'kind': 'node.projects',
        'payload': {
          'sig': 'p_1',
          'projects': [
            {
              'tool_id': 'antigravity',
              'id': 'pid_active',
              'name': 'ActiveRepo',
              'path': '/Users/dylan/workspace/ActiveRepo',
            },
            {
              'tool_id': 'codex',
              'id': 'pid_empty',
              'name': 'BrandNewRepo',
              'path': '/Users/dylan/workspace/BrandNewRepo/',
            },
          ],
        },
      });
      sdk.emitIncoming('node_mac', {
        'v': 1,
        'kind': 'node.sessions',
        'payload': {
          'sig': 's_1',
          'sessions': [
            {
              'tool_id': 'antigravity',
              'runtime_session_id': 'rs_active',
              'title': 'Active task',
              'project_name': 'ActiveRepo',
              'project_path': '/Users/dylan/workspace/ActiveRepo',
              'updated_at': '2026-12-26T10:00:00Z',
              'status': 'RUN_STATE_IDLE',
            },
            {
              'tool_id': 'antigravity',
              'runtime_session_id': 'rs_unassigned',
              'title': 'Loose chat',
              'project_name': 'outside-of-project',
              'project_path': '',
              'updated_at': '2026-12-26T09:00:00Z',
              'status': 'RUN_STATE_IDLE',
            },
          ],
        },
      });
      await Future<void>.delayed(Duration.zero);

      final groups = ctrl.projectFilterGroups;
      expect(groups.length, 3);
      expect(groups[0].name, 'ActiveRepo');
      expect(groups[0].sessionCount, 1);
      expect(groups[1].name, 'BrandNewRepo');
      expect(groups[1].key, 'node_mac::/Users/dylan/workspace/BrandNewRepo');
      expect(groups[1].sessionCount, 0);
      expect(groups[2].isUnassigned, isTrue);

      sdk.sent.clear();
      ctrl.setProjectFilter('node_mac::/Users/dylan/workspace/BrandNewRepo');
      await Future<void>.delayed(Duration.zero);

      expect(ctrl.activeProjectFilterKey, 'node_mac::/Users/dylan/workspace/BrandNewRepo');
      expect(ctrl.sessionsForSelectedContext, isEmpty);
      final reqs = sdk.sent.where((e) => e.envelope['kind'] == 'sessions.list').toList();
      expect(reqs.length, 1);
      expect(reqs.first.envelope['project_path'], '/Users/dylan/workspace/BrandNewRepo');
    });

    test('listRemoteDir surfaces fs.mkdir failure error and keeps parent path', () async {
      final futureExp = DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600;
      SharedPreferences.setMockInitialValues({
        'phone_account': 'owner@example.com',
        'phone_password': 'secret',
        'phone_uid': 'u_owner',
        'im_access_token': 'at_cached',
        'im_refresh_token': 'rt_cached',
        'im_token_expires_at': futureExp,
        'im_allow_everyone_done_u_owner': true,
        'paired_machines_u_owner': jsonEncode([
          {'node_uid': 'node_mac', 'host_name': 'Mac Studio'},
        ]),
        'paired_node_uid_u_owner': 'node_mac',
      });
      final tmpDir = await Directory.systemTemp.createTemp('ap_mkdir_err_test_');
      addTearDown(() async {
        if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
      });

      final sdk = _DummyRelaySdk();
      final ctrl = PocketController(
        sdk: sdk,
        docsDirProvider: () async => tmpDir,
        clientSecretOverride: 'test-secret',
      );
      addTearDown(ctrl.dispose);
      await ctrl.bootstrap();
      ctrl.relayReady = true;

      final fut = ctrl.listRemoteDir(
        path: '/System/readonly_dir',
        machineUid: 'node_mac',
        createDir: true,
      );
      await Future<void>.delayed(Duration.zero);
      final sentMkdir = sdk.sent.last.envelope;
      expect(sentMkdir['kind'], 'fs.mkdir');
      sdk.emitIncoming('node_mac', {
        'v': 1,
        'kind': 'fs.entries',
        'payload': {
          'req_id': sentMkdir['id'],
          'ok': false,
          'error': '无法创建文件夹 (Read-only file system)',
          'os': 'macos',
          'sep': '/',
          'home': '/Users/demo',
          'path': '/System',
          'parent': '/',
          'dirs': const [],
        },
      });
      final listing = await fut;
      expect(listing.ok, isFalse);
      expect(listing.error, contains('Read-only file system'));
      expect(listing.path, '/System');
    });
  });
}
