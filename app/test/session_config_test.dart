import 'dart:async';

import 'package:agent_pocket_app/src/im_sdk_ffi.dart';
import 'package:agent_pocket_app/src/pocket_controller.dart';
import 'package:flutter_test/flutter_test.dart';

class _RecordingRelaySdk implements ImRelaySdk {
  final StreamController<CustomMessageEvent> _incoming =
      StreamController<CustomMessageEvent>.broadcast();
  final StreamController<ConnectionSnapshot> _conn =
      StreamController<ConnectionSnapshot>.broadcast();
  final List<Map<String, dynamic>> sent = [];

  @override
  Stream<CustomMessageEvent> get customMessages => _incoming.stream;

  @override
  Stream<ConnectionSnapshot> get connectionSnapshots => _conn.stream;

  @override
  Future<void> sendCustom({
    required String toUid,
    required Map<String, dynamic> envelope,
    bool needPersist = true,
    bool needPush = false,
  }) async {
    sent.add({'toUid': toUid, 'envelope': envelope});
  }

  @override
  Future<void> resendMessage(String messageId) async {
    throw StateError('not in outbox');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  group('ToolBadge & PocketSession model/permission config', () {
    test('ToolBadge round-trips models and permissionModes', () {
      final raw = {
        'id': 'antigravity',
        'name': 'Antigravity',
        'state': 'ready',
        'app_running': true,
        'mode': 'desktop_live',
        'session_count': 3,
        'detail': 'ok',
        'fix_hint': '',
        'models': ['flash', 'pro', 'flash_lite'],
        'default_model': 'flash',
        'permission_modes': ['ask', 'auto', 'plan'],
        'default_permission_mode': 'ask',
        'supports_session_config': true,
        'supports_model_switch_in_session': false,
      };
      final badge = ToolBadge.fromJson(raw);
      expect(badge.models, ['flash', 'pro', 'flash_lite']);
      expect(badge.defaultModel, 'flash');
      expect(badge.permissionModes, ['ask', 'auto', 'plan']);
      expect(badge.defaultPermissionMode, 'ask');
      expect(badge.supportsSessionConfig, isTrue);
      expect(badge.supportsModelSwitchInSession, isFalse);

      final roundTripped = ToolBadge.fromJson(badge.toJson());
      expect(roundTripped.models, badge.models);
      expect(roundTripped.permissionModes, badge.permissionModes);
      expect(roundTripped.supportsSessionConfig, isTrue);
    });

    test('createSession and updateSessionConfig send model and permission_mode', () async {
      final sdk = _RecordingRelaySdk();
      final ctrl = PocketController(sdk: sdk);
      ctrl.pairedNodeUid = 'pc_1';
      ctrl.pairedHostName = 'MacBook';

      final sess = await ctrl.createSession(
        toolId: 'cursor',
        cwd: '/Users/dylan/workspace/Agent-Pocket',
        prompt: 'Analyze repo',
        model: 'gpt-5.3-codex',
        permissionMode: 'plan',
      );
      expect(sess, isNotNull);
      expect(sess!.model, 'gpt-5.3-codex');
      expect(sess.permissionMode, 'plan');
      expect(sdk.sent.length, 1);
      final createEnv = sdk.sent.first['envelope'] as Map<String, dynamic>;
      expect(createEnv['kind'], 'session.create');
      expect(createEnv['model'], 'gpt-5.3-codex');
      expect(createEnv['permission_mode'], 'plan');

      sess.runtimeSessionId = 'rs_123';
      await ctrl.updateSessionConfig(sess, permissionMode: 'auto', model: 'auto');
      expect(sess.permissionMode, 'auto');
      expect(sess.model, 'auto');
      expect(sdk.sent.length, 2);
      final cfgEnv = sdk.sent[1]['envelope'] as Map<String, dynamic>;
      expect(cfgEnv['kind'], 'session.config');
      expect(cfgEnv['runtime_session_id'], 'rs_123');
      expect(cfgEnv['permission_mode'], 'auto');
      expect(cfgEnv['model'], 'auto');
    });

    test('resendFailedMessage fallback preserves model and permission_mode', () async {
      final sdk = _RecordingRelaySdk();
      final ctrl = PocketController(sdk: sdk);
      ctrl.pairedNodeUid = 'pc_1';
      ctrl.pairedHostName = 'MacBook';

      final uncreatedSess = PocketSession(
        localId: 'local_new',
        runtimeSessionId: '',
        machineUid: 'pc_1',
        toolId: 'codex',
        cwd: '/Users/dylan/workspace/NewApp',
        title: 'Init app',
        model: 'gpt-5.4',
        permissionMode: 'plan',
      );
      final failedCreateEntry = ChatEntry(
        kind: MessageKind.user,
        text: 'Init app',
        status: 3,
        clientNonce: 'nonce_create_1',
      );
      uncreatedSess.messages.add(failedCreateEntry);

      await ctrl.resendFailedMessage(uncreatedSess, failedCreateEntry);
      expect(sdk.sent.length, 1);
      final resentCreate = sdk.sent.first['envelope'] as Map<String, dynamic>;
      expect(resentCreate['kind'], 'session.create');
      expect(resentCreate['model'], 'gpt-5.4');
      expect(resentCreate['permission_mode'], 'plan');

      final existingSess = PocketSession(
        localId: 'local_existing',
        runtimeSessionId: 'rt_99',
        machineUid: 'pc_1',
        toolId: 'cursor',
        cwd: '/Users/dylan/workspace/NewApp',
        title: 'Follow up',
        model: 'claude-3.7-sonnet',
        permissionMode: 'auto',
      );
      final failedSubmitEntry = ChatEntry(
        kind: MessageKind.user,
        text: 'Fix tests',
        status: 4,
        clientNonce: 'nonce_submit_1',
      );
      existingSess.messages.add(failedSubmitEntry);

      await ctrl.resendFailedMessage(existingSess, failedSubmitEntry);
      expect(sdk.sent.length, 2);
      final resentSubmit = sdk.sent[1]['envelope'] as Map<String, dynamic>;
      expect(resentSubmit['kind'], 'task.submit');
      expect(resentSubmit['runtime_session_id'], 'rt_99');
      expect(resentSubmit['model'], 'claude-3.7-sonnet');
      expect(resentSubmit['permission_mode'], 'auto');
    });
  });
}
