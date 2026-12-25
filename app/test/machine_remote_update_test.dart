import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agent_pocket_app/domain/im_relay_port.dart';
import 'package:agent_pocket_app/main.dart' show AgentPocketApp;
import 'package:agent_pocket_app/src/app_l10n.dart';
import 'package:agent_pocket_app/src/pocket_controller.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _UpdateFakeSdk implements ImRelaySdk {
  final _customCtrl = StreamController<CustomMessageEvent>.broadcast();
  final _connCtrl = StreamController<ConnectionSnapshot>.broadcast();
  final _presenceCtrl = StreamController<ContactPresenceEvent>.broadcast();

  final List<({String toUid, Map<String, dynamic> envelope})> sent = [];
  int _seq = 1;

  @override
  Stream<CustomMessageEvent> get customMessages => _customCtrl.stream;
  @override
  Stream<ConnectionSnapshot> get connectionSnapshots => _connCtrl.stream;
  @override
  Stream<ContactPresenceEvent> get presenceEvents => _presenceCtrl.stream;

  void emitIncoming(String senderUid, Map<String, dynamic> envelope) {
    final seq = _seq++;
    _customCtrl.add(CustomMessageEvent(
      messageId: 'm_$seq',
      conversationId: 'conv_$senderUid',
      senderUserId: senderUid,
      targetId: 'phone_u1',
      customData: jsonEncode(envelope),
      serverSeq: seq,
      isPersistent: true,
    ));
  }

  @override
  Future<void> sendCustom({
    required String toUid,
    required Map<String, dynamic> envelope,
    bool needPersist = true,
  }) async {
    sent.add((toUid: toUid, envelope: envelope));
  }

  @override
  Future<void> sendPrivateMedia(
    PrivateMediaUploadRequest request, {
    int timeoutMs = 120000,
    void Function(MediaUploadProgress progress)? onProgress,
  }) async {}

  @override
  Future<Map<String, bool>> batchCheckOnlineStatus(List<String> userIds) async => const {};
  @override
  String sdkVersion() => 'test';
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
  Future<void> setContactRemark(String targetUserId, String remark) async {}
  @override
  Future<void> removeContact(String targetUserId) async {}
  @override
  Future<List<ContactEntry>> listContacts() async => const [];
  @override
  Future<List<SentFriendRequestEntry>> listSentFriendRequests({int status = 2}) async => const [];
  @override
  void dispose() {
    _customCtrl.close();
    _connCtrl.close();
    _presenceCtrl.close();
  }
}

Future<PocketController> _createBootstrappedController(
  _UpdateFakeSdk sdk,
  Directory tmpDir, {
  Duration updateCommandTimeout = const Duration(seconds: 90),
  Duration updateRestartGraceTimeout = const Duration(seconds: 25),
}) async {
  SharedPreferences.setMockInitialValues({
    'phone_account': 'alice',
    'phone_uid': 'phone_u1',
    'im_access_token': 'tok',
  });
  final ctrl = PocketController(
    sdk: sdk,
    docsDirProvider: () async => tmpDir,
    clientSecretOverride: 'test_secret',
    updateCommandTimeout: updateCommandTimeout,
    updateRestartGraceTimeout: updateRestartGraceTimeout,
  );
  await ctrl.bootstrap();
  ctrl.machines.addAll([
    PairedMachine(
      nodeUid: 'pc_active',
      hostName: 'main.local',
      online: true,
      os: 'macos',
      connectorVersion: '0.3.13',
      connectorCommit: '9709658',
    ),
    PairedMachine(
      nodeUid: 'pc_dy',
      hostName: 'dy.local',
      online: true,
      os: 'macos',
      connectorVersion: '0.3.12',
      connectorCommit: 'aaa1111',
      latestCommit: '9709658',
      updateAvailable: true,
    ),
    PairedMachine(
      nodeUid: 'pc_nio',
      hostName: 'niodeMacBook-Pro.local',
      online: true,
      os: 'macos',
      connectorVersion: '0.3.12',
      connectorCommit: 'aaa1111',
      latestCommit: '9709658',
      updateAvailable: true,
    ),
  ]);
  ctrl.pairedNodeUid = 'pc_active';
  ctrl.pairedHostName = 'main.local';
  ctrl.selectedMachineFilter = 'pc_active';
  return ctrl;
}

void main() {
  const restartingMsg = '桌面端 Connector 与插件已更新完成，正在自动重启生效（约 3 秒）…';

  group('BUG-016: Remote machine update status reconciliation', () {
    test('clears restarting status on non-active machines when post-update node.sync arrives', () async {
      final tmpDir = await Directory.systemTemp.createTemp('pocket_upd_sync_');
      addTearDown(() => tmpDir.delete(recursive: true));
      final sdk = _UpdateFakeSdk();
      final ctrl = await _createBootstrappedController(sdk, tmpDir);
      addTearDown(ctrl.dispose);

      // Trigger remote update on both non-active machines.
      await ctrl.triggerConnectorUpdate('pc_dy');
      await ctrl.triggerConnectorUpdate('pc_nio');
      final dy = ctrl.machines.firstWhere((m) => m.nodeUid == 'pc_dy');
      final nio = ctrl.machines.firstWhere((m) => m.nodeUid == 'pc_nio');
      expect(dy.updating, isTrue);
      expect(nio.updating, isTrue);

      // Desktop finishes install and announces auto-restart.
      sdk.emitIncoming('pc_dy', {
        'v': 1,
        'kind': 'connector.updated',
        'payload': {'ok': true, 'message': restartingMsg},
      });
      sdk.emitIncoming('pc_nio', {
        'v': 1,
        'kind': 'connector.updated',
        'payload': {'ok': true, 'message': restartingMsg},
      });
      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect(dy.updating, isFalse);
      expect(dy.updateAvailable, isFalse);
      expect(dy.updateStatus, restartingMsg);
      expect(nio.updateStatus, restartingMsg);

      // New connector versions come online and push node.sync.
      sdk.emitIncoming('pc_dy', {
        'v': 1,
        'kind': 'node.sync',
        'payload': {
          'host': 'dy.local',
          'os': 'macos',
          'connector_version': '0.3.13',
          'connector_commit': '9709658',
          'latest_commit': '9709658',
          'update_available': false,
          'tools': [],
          'projects': [],
          'sessions': [],
        },
      });
      sdk.emitIncoming('pc_nio', {
        'v': 1,
        'kind': 'node.sync',
        'payload': {
          'host': 'niodeMacBook-Pro.local',
          'os': 'macos',
          'connector_version': '0.3.13',
          'connector_commit': '9709658',
          'latest_commit': '9709658',
          'update_available': false,
          'tools': [],
          'projects': [],
          'sessions': [],
        },
      });
      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect(dy.connectorVersion, '0.3.13');
      expect(dy.connectorCommit, '9709658');
      expect(dy.online, isTrue);
      expect(dy.updateAvailable, isFalse);
      expect(dy.updateStatus, isEmpty);

      expect(nio.connectorVersion, '0.3.13');
      expect(nio.connectorCommit, '9709658');
      expect(nio.online, isTrue);
      expect(nio.updateAvailable, isFalse);
      expect(nio.updateStatus, isEmpty);
      expect(ctrl.statusBanner, isNot(restartingMsg));
    });

    test('does not clear on stale pre-restart node.sync, then clears on new version sync', () async {
      final tmpDir = await Directory.systemTemp.createTemp('pocket_upd_stale_');
      addTearDown(() => tmpDir.delete(recursive: true));
      final sdk = _UpdateFakeSdk();
      final ctrl = await _createBootstrappedController(sdk, tmpDir);
      addTearDown(ctrl.dispose);

      await ctrl.triggerConnectorUpdate('pc_dy');
      final dy = ctrl.machines.firstWhere((m) => m.nodeUid == 'pc_dy');

      // Stale node.sync from the old process while update is still running.
      sdk.emitIncoming('pc_dy', {
        'v': 1,
        'kind': 'node.sync',
        'payload': {
          'host': 'dy.local',
          'os': 'macos',
          'connector_version': '0.3.12',
          'connector_commit': 'aaa1111',
          'latest_commit': '9709658',
          'update_available': true,
          'tools': [],
          'projects': [],
          'sessions': [],
        },
      });
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(dy.updating, isTrue);
      expect(dy.updateStatus, contains('已下发更新指令'));

      // Even if connector.updated is dropped, receiving the new version clears updating + status.
      sdk.emitIncoming('pc_dy', {
        'v': 1,
        'kind': 'node.sync',
        'payload': {
          'host': 'dy.local',
          'os': 'macos',
          'connector_version': '0.3.13',
          'connector_commit': '9709658',
          'latest_commit': '9709658',
          'update_available': false,
          'tools': [],
          'projects': [],
          'sessions': [],
        },
      });
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(dy.updating, isFalse);
      expect(dy.updateAvailable, isFalse);
      expect(dy.updateStatus, isEmpty);
    });

    test('auto-clears transitional restart notice after grace period if node.sync never arrives', () async {
      final tmpDir = await Directory.systemTemp.createTemp('pocket_upd_grace_');
      addTearDown(() => tmpDir.delete(recursive: true));
      final sdk = _UpdateFakeSdk();
      final ctrl = await _createBootstrappedController(
        sdk,
        tmpDir,
        updateRestartGraceTimeout: const Duration(milliseconds: 120),
      );
      addTearDown(ctrl.dispose);

      final dy = ctrl.machines.firstWhere((m) => m.nodeUid == 'pc_dy');
      sdk.emitIncoming('pc_dy', {
        'v': 1,
        'kind': 'connector.updated',
        'payload': {'ok': true, 'message': restartingMsg},
      });
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(dy.updateStatus, restartingMsg);

      // Wait past grace timeout with no node.sync.
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(dy.updateStatus, isEmpty);
    });

    test('preserves error & timeout statuses across grace period and same-version sync, clears after manual upgrade', () async {
      final tmpDir = await Directory.systemTemp.createTemp('pocket_upd_err_');
      addTearDown(() => tmpDir.delete(recursive: true));
      final sdk = _UpdateFakeSdk();
      final ctrl = await _createBootstrappedController(
        sdk,
        tmpDir,
        updateCommandTimeout: const Duration(milliseconds: 80),
        updateRestartGraceTimeout: const Duration(milliseconds: 80),
      );
      addTearDown(ctrl.dispose);

      final dy = ctrl.machines.firstWhere((m) => m.nodeUid == 'pc_dy');
      final nio = ctrl.machines.firstWhere((m) => m.nodeUid == 'pc_nio');

      // Case 1: explicit update failure on dy.local
      await ctrl.triggerConnectorUpdate('pc_dy');
      const errMsg = '更新失败：curl: (28) Connection timed out';
      sdk.emitIncoming('pc_dy', {
        'v': 1,
        'kind': 'connector.updated',
        'payload': {'ok': false, 'message': errMsg},
      });

      // Case 2: update command timeout on niodeMacBook-Pro.local
      await ctrl.triggerConnectorUpdate('pc_nio');
      await Future<void>.delayed(const Duration(milliseconds: 150));

      expect(dy.updateStatus, errMsg);
      expect(nio.updateStatus, contains('远程更新等待超时'));

      // Periodic node.sync with unchanged version must NOT clear errors (even if update_available is false).
      sdk.emitIncoming('pc_dy', {
        'v': 1,
        'kind': 'node.sync',
        'payload': {
          'host': 'dy.local',
          'os': 'macos',
          'connector_version': '0.3.12',
          'connector_commit': 'aaa1111',
          'update_available': false,
          'tools': [],
          'projects': [],
          'sessions': [],
        },
      });
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(dy.updateStatus, errMsg);
      expect(nio.updateStatus, contains('远程更新等待超时'));

      // After user manually upgrades dy.local to 0.3.13, node.sync clears the obsolete error.
      sdk.emitIncoming('pc_dy', {
        'v': 1,
        'kind': 'node.sync',
        'payload': {
          'host': 'dy.local',
          'os': 'macos',
          'connector_version': '0.3.13',
          'connector_commit': '9709658',
          'update_available': false,
          'tools': [],
          'projects': [],
          'sessions': [],
        },
      });
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(dy.updateStatus, isEmpty);

      // Manual dismissal clears non-updating error banner on nio.
      ctrl.clearMachineUpdateStatus('pc_nio');
      expect(nio.updateStatus, isEmpty);
    });

    test('transitional status classifier distinguishes restarting vs error messages', () {
      expect(
        PocketMachineUpdateExtension.isTransitionalUpdateStatus(restartingMsg),
        isTrue,
      );
      expect(
        PocketMachineUpdateExtension.isTransitionalUpdateStatus(
          '已触发远程更新，Windows 桌面端正在后台下载安装并自动重启（约 10~15 秒）…',
        ),
        isTrue,
      );
      expect(
        PocketMachineUpdateExtension.isTransitionalUpdateStatus('更新完成'),
        isTrue,
      );
      expect(
        PocketMachineUpdateExtension.isTransitionalUpdateStatus('更新失败：网络异常'),
        isFalse,
      );
      expect(
        PocketMachineUpdateExtension.isTransitionalUpdateStatus('更新失败：已更新完成但重启失败'),
        isFalse,
      );
      expect(
        PocketMachineUpdateExtension.isTransitionalUpdateStatus('远程更新等待超时，请点「复制更新命令」在电脑终端手动执行。'),
        isFalse,
      );
      expect(
        PocketMachineUpdateExtension.isTransitionalUpdateStatus(
          '当前电脑运行的是旧版 Connector，暂不支持远程自更新。',
        ),
        isFalse,
      );
    });

    testWidgets('Settings machine card clears restarting banner on sync and allows dismissing errors', (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(430, 932);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final tmpDir = Directory.systemTemp.createTempSync('pocket_upd_ui_');
      addTearDown(() => tmpDir.deleteSync(recursive: true));
      final sdk = _UpdateFakeSdk();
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
          nodeUid: 'pc_active',
          hostName: 'main.local',
          online: true,
          os: 'macos',
          connectorVersion: '0.3.13',
          connectorCommit: '9709658',
        ),
        PairedMachine(
          nodeUid: 'pc_dy',
          hostName: 'dy.local',
          online: true,
          os: 'macos',
          connectorVersion: '0.3.13',
          connectorCommit: '9709658',
          updateAvailable: false,
          updateStatus: '更新失败：请稍后重试',
        ),
      ]);
      ctrl.pairedNodeUid = 'pc_active';
      ctrl.pairedHostName = 'main.local';
      addTearDown(ctrl.dispose);

      await tester.pumpWidget(AgentPocketApp(controllerOverride: ctrl));
      await tester.pump();

      // Switch to Settings view.
      await tester.tap(find.byTooltip('设置'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('更新失败：请稍后重试'), findsOneWidget);
      final dismissBtn = find.byTooltip('关闭提示');
      expect(dismissBtn, findsOneWidget);

      await tester.tap(dismissBtn);
      await tester.pump();

      expect(find.text('更新失败：请稍后重试'), findsNothing);
    });
  });
}
