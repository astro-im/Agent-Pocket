import 'dart:async';
import 'dart:io';

import 'package:agent_pocket_app/main.dart';
import 'package:agent_pocket_app/src/im_sdk_ffi.dart';
import 'package:agent_pocket_app/src/pocket_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _QrFakeSdk implements ImRelaySdk {
  final StreamController<CustomMessageEvent> _incoming =
      StreamController<CustomMessageEvent>.broadcast();
  final StreamController<ConnectionSnapshot> _conn =
      StreamController<ConnectionSnapshot>.broadcast();
  final List<Map<String, dynamic>> sent = [];
  final List<({String toUid, String message})> friendRequests = [];

  @override
  Stream<CustomMessageEvent> get customMessages => _incoming.stream;
  @override
  Stream<ConnectionSnapshot> get connectionSnapshots => _conn.stream;
  @override
  String sdkVersion() => 'qr-test-1.0';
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
  String loggedInUser() => 'u_phone';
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
  Future<void> createUser(
      String account, String password, String nickname) async {}
  @override
  Future<AuthSessionResult> signInWithSession(
          String account, String password) async =>
      AuthSessionResult(
        userId: 'u_phone',
        accessToken: 'tok_a',
        refreshToken: 'tok_r',
        expiresAt: DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
      );
  @override
  Future<AuthSessionResult> authWithToken(String accessToken) async =>
      signInWithSession('a', 'p');
  @override
  Future<AuthSessionResult> refreshToken(
          String userId, String refreshToken) async =>
      signInWithSession('a', 'p');
  @override
  Future<String> signIn(String account, String password) async => 'u_phone';
  @override
  Future<void> configureFriendOnlyPrivacy() async {}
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
  bool cancelSend(String clientMsgId) => true;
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
  Stream<ContactPresenceEvent> get presenceEvents => const Stream<ContactPresenceEvent>.empty();
  @override
  Future<void> sendFriendRequest(String targetUserId, String message) async {
    friendRequests.add((toUid: targetUserId, message: message));
  }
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
    _incoming.close();
    _conn.close();
  }
}

void main() {
  group('PairingQrParser domain parsing', () {
    test('parses canonical AGENTPOCKET://PAIR/{UID}-{CODE} QR URIs', () {
      final p1 =
          PairingQrParser.tryParse('AGENTPOCKET://PAIR/WU2XSR4A-R4BG5N');
      expect(p1, isNotNull);
      expect(p1!.nodeUid, 'WU2XSR4A');
      expect(p1.oneTimeCode, 'R4BG5N');
      expect(p1.formatted, 'WU2XSR4A-R4BG5N');

      final p2 = PairingQrParser.tryParse('ap://pair/104829-k7m4q2');
      expect(p2?.formatted, '104829-K7M4Q2');
    });

    test('parses query and fragment pairing URLs', () {
      expect(
        PairingQrParser.tryParse(
                'agentpocket://pair?u=wu2xsr4a&c=r4bg5n')
            ?.formatted,
        'WU2XSR4A-R4BG5N',
      );
      expect(
        PairingQrParser.tryParse(
                'agentpocket://pair?code=WU2XSR4A-R4BG5N')
            ?.formatted,
        'WU2XSR4A-R4BG5N',
      );
      expect(
        PairingQrParser.tryParse(
                'https://pocket.astro/pair#u=104829&c=K7M4Q2&pk=ed25519_demo')
            ?.formatted,
        '104829-K7M4Q2',
      );
      expect(
        PairingQrParser.tryParse('pocket.astro/pair#WU2XSR4A-R4BG5N')
            ?.formatted,
        'WU2XSR4A-R4BG5N',
      );
      expect(
        PairingQrParser.tryParse('https://pocket.astro/pair#/WU2XSR4A-R4BG5N/')
            ?.formatted,
        'WU2XSR4A-R4BG5N',
      );
    });

    test('allowEmbeddedInText extracts code from copied terminal lines only when enabled',
        () {
      const terminalLine = '    配对码    W9VKBTY4-R4BG5N     10 分钟后失效';
      // Strict camera mode must reject arbitrary prose
      expect(PairingQrParser.tryParse(terminalLine), isNull);
      // Clipboard mode extracts the embedded pairing token
      expect(
        PairingQrParser.tryParse(terminalLine, allowEmbeddedInText: true)
            ?.formatted,
        'W9VKBTY4-R4BG5N',
      );
      // URLs from unrelated domains are still rejected even with allowEmbeddedInText
      expect(
        PairingQrParser.tryParse(
          'https://example.com/W9VKBTY4-R4BG5N',
          allowEmbeddedInText: true,
        ),
        isNull,
      );
    });

    test('parses JSON pairing payloads and manual codes with quotes or Unicode dashes', () {
      expect(
        PairingQrParser.tryParse(
                '{"endpoint_short_id":"104829","one_time_code":"DDSG2P"}')
            ?.formatted,
        '104829-DDSG2P',
      );
      expect(
        PairingQrParser.tryParse('` wu2xsr4a — r4bg5n `')?.formatted,
        'WU2XSR4A-R4BG5N',
      );
    });

    test('rejects unrelated QR payloads and malformed strings', () {
      expect(PairingQrParser.tryParse(''), isNull);
      expect(
        PairingQrParser.tryParse('https://github.com/astro-im/Agent-Pocket'),
        isNull,
      );
      expect(
        PairingQrParser.tryParse('https://example.com/WU2XSR4A-R4BG5N'),
        isNull,
      );
      expect(
        PairingQrParser.tryParse('WIFI:S:Office-5G;T:WPA;P:12345678;;'),
        isNull,
      );
      expect(PairingQrParser.tryParse('mailto:foo-bar@example.com'), isNull);
      expect(PairingQrParser.tryParse('A-B-C'), isNull);
      expect(PairingQrParser.tryParse('WU2XSR4A-12'), isNull);
    });
  });

  group('QR Scanner UI & Controller integration', () {
    late Directory tmpDir;
    late _QrFakeSdk sdk;
    late PocketController ctrl;

    setUp(() async {
      tmpDir = await Directory.systemTemp.createTemp('pocket_qr_ui_test_');
      SharedPreferences.setMockInitialValues({
        'app_locale_mode': 'zh',
        'phone_account': 'bob',
        'phone_password': 'secret',
        'phone_uid': 'u_phone',
      });
      sdk = _QrFakeSdk();
      ctrl = PocketController(
        sdk: sdk,
        docsDirProvider: () async => tmpDir,
        clientSecretOverride: 'test_secret',
      );
      await ctrl.bootstrap();
    });

    tearDown(() async {
      debugQrScannerInvokerOverride = null;
      debugQrCameraStageOverride = null;
      ctrl.dispose();
      sdk.dispose();
      if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
    });

    test('pairWithCode accepts full AGENTPOCKET://PAIR/... QR URI directly', () async {
      await ctrl.pairWithCode('AGENTPOCKET://PAIR/QRHOST99-7M8N9P');
      expect(ctrl.pairState, PairState.connecting);
      expect(sdk.friendRequests.length, 1);
      expect(sdk.friendRequests.single.toUid, 'QRHOST99');
      expect(sdk.friendRequests.single.message, '7M8N9P');
      ctrl.cancelPairing();
    });

    testWidgets('QR scanner rejects invalid QR with hint, then auto-pairs on valid QR',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      void Function(String raw)? triggerScan;
      debugQrCameraStageOverride = (onSimulateRawScan) {
        triggerScan = onSimulateRawScan;
        return const ColoredBox(color: Colors.black);
      };

      await tester.pumpWidget(AgentPocketApp(controllerOverride: ctrl));
      await tester.pump();

      final scanBtn = find.byKey(const ValueKey('scan_qr_pair_button'));
      expect(scanBtn, findsOneWidget);
      await tester.tap(scanBtn);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(triggerScan, isNotNull);

      // 1) Non-Agent-Pocket QR code shows warning banner without closing modal
      triggerScan!('https://example.com/not-a-pairing-qr');
      await tester.pump();
      expect(find.textContaining('未识别到有效的语兜配对码'), findsOneWidget);
      expect(sdk.friendRequests, isEmpty);

      // 2) Valid Agent-Pocket QR URI shows checkmark, closes scanner & sends friend request with code
      triggerScan!('AGENTPOCKET://PAIR/QRHOST01-9X8Y7Z');
      await tester.pump();
      expect(find.text('已识别配对码'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 350));

      expect(ctrl.pairState, PairState.connecting);
      expect(sdk.friendRequests.length, 1);
      expect(sdk.friendRequests.single.toUid, 'QRHOST01');
      expect(sdk.friendRequests.single.message, '9X8Y7Z');
      ctrl.cancelPairing();
      await tester.pump();
      // Elapse the remaining 2600ms invalidHint timer cleanly
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('iPad ConnectPage opens QR dialog and auto-pairs on scan',
        (tester) async {
      tester.view.physicalSize = const Size(1180, 820);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      debugQrScannerInvokerOverride = (_) async => 'PADHOST8-A2B3C4';

      await tester.pumpWidget(AgentPocketApp(controllerOverride: ctrl));
      await tester.pump();

      final scanBtn = find.byKey(const ValueKey('scan_qr_pair_button'));
      expect(scanBtn, findsOneWidget);
      await tester.tap(scanBtn);
      await tester.pump();

      expect(ctrl.pairState, PairState.connecting);
      expect(sdk.friendRequests.length, 1);
      expect(sdk.friendRequests.single.toUid, 'PADHOST8');
      expect(sdk.friendRequests.single.message, 'A2B3C4');
      ctrl.cancelPairing();
      await tester.pump();
    });

    testWidgets('AddMachineSheet (+ 添加电脑) supports QR scan to pair a second computer',
        (tester) async {
      tester.view.physicalSize = const Size(1180, 820);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      ctrl.pairedNodeUid = 'HOST_1';
      ctrl.pairedHostName = 'Mac-Studio';
      ctrl.machines.add(
        PairedMachine(nodeUid: 'HOST_1', hostName: 'Mac-Studio', online: true),
      );
      debugQrScannerInvokerOverride = (_) async => 'HOST_2ND-K9L8M7';

      await tester.pumpWidget(AgentPocketApp(controllerOverride: ctrl));
      await tester.pump();

      // Open Settings tab on iPad -> click "+ 添加电脑"
      await tester.tap(find.byTooltip('设置'));
      await tester.pump();
      await tester.tap(find.text('+ 添加电脑'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      final scanBtn = find.byKey(const ValueKey('scan_qr_pair_button'));
      expect(scanBtn, findsOneWidget);
      await tester.tap(scanBtn);
      await tester.pump();

      expect(ctrl.pairState, PairState.connecting);
      expect(sdk.friendRequests.last.toUid, 'HOST_2ND');
      expect(sdk.friendRequests.last.message, 'K9L8M7');
      ctrl.cancelPairing();
      await tester.pump();
    });

    testWidgets('offline QR scan surfaces clear relay-not-ready error banner instead of silent no-op',
        (tester) async {
      tester.view.physicalSize = const Size(1180, 820);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      ctrl.relayReady = false;
      debugQrScannerInvokerOverride = (_) async => 'OFFHOST1-9A8B7C';

      await tester.pumpWidget(AgentPocketApp(controllerOverride: ctrl));
      await tester.pump();

      await tester.tap(find.byKey(const ValueKey('scan_qr_pair_button')));
      await tester.pump();

      expect(ctrl.pairState, PairState.failed);
      expect(ctrl.pairMessage, contains('中转通道尚未就绪'));
      expect(find.textContaining('中转通道尚未就绪'), findsWidgets);
    });
  });
}
