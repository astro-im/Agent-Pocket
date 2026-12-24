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

class _PairingSpySdk implements ImRelaySdk {
  final StreamController<CustomMessageEvent> _incoming =
      StreamController<CustomMessageEvent>.broadcast();
  final StreamController<ConnectionSnapshot> _conn =
      StreamController<ConnectionSnapshot>.broadcast();
  final StreamController<ContactPresenceEvent> _presence =
      StreamController<ContactPresenceEvent>.broadcast();
  final List<Map<String, dynamic>> sent = [];
  final List<String> addedFriends = [];
  final List<String> deletedConversations = [];
  List<ConversationRow> conversations = [];
  Map<String, bool> batchOnlineResult = {};
  bool failNextSend = false;

  @override
  Stream<CustomMessageEvent> get customMessages => _incoming.stream;

  @override
  Stream<ConnectionSnapshot> get connectionSnapshots => _conn.stream;

  @override
  Stream<ContactPresenceEvent> get presenceEvents => _presence.stream;

  void emitCustom(CustomMessageEvent ev) => _incoming.add(ev);
  void emitSnapshot(ConnectionSnapshot snap) => _conn.add(snap);
  void emitPresence(ContactPresenceEvent ev) => _presence.add(ev);

  @override
  String sdkVersion() => 'spy-1.0';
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
  Future<void> logout() async {}
  @override
  Future<void> disconnect() async {}
  @override
  Future<void> createUser(String account, String password, String nickname) async {}
  @override
  Future<AuthSessionResult> signInWithSession(String account, String password) async =>
      AuthSessionResult(
        userId: 'u_owner',
        accessToken: 'at',
        refreshToken: 'rt',
        expiresAt: DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
      );
  @override
  Future<AuthSessionResult> authWithToken(String accessToken) async =>
      signInWithSession('a', 'p');
  @override
  Future<AuthSessionResult> refreshToken(String userId, String refreshToken) async =>
      signInWithSession('a', 'p');
  @override
  Future<String> signIn(String account, String password) async => 'u_owner';
  @override
  Future<void> allowEveryoneMessages() async {}

  @override
  Future<void> sendCustom({
    required String toUid,
    required Map<String, dynamic> envelope,
    bool needPersist = true,
  }) async {
    if (failNextSend) {
      failNextSend = false;
      throw StateError('network down');
    }
    sent.add({'toUid': toUid, 'envelope': envelope});
  }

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
  Future<List<ConversationRow>> refreshConversations() async =>
      List<ConversationRow>.from(conversations);
  @override
  Future<void> deleteConversation(String conversationId) async {
    deletedConversations.add(conversationId);
  }
  @override
  Future<void> addFriend(String targetUserId) async {
    addedFriends.add(targetUserId);
  }
  @override
  Future<Map<String, bool>> batchCheckOnlineStatus(List<String> userIds) async =>
      Map<String, bool>.from(batchOnlineResult);
  @override
  void dispose() {
    _incoming.close();
    _conn.close();
    _presence.close();
  }
}

CustomMessageEvent _customEvent(String sender, Map<String, dynamic> body, int seq) {
  return CustomMessageEvent(
    messageId: 'm_$seq',
    conversationId: 'c_$sender',
    senderUserId: sender,
    targetId: 'u_owner',
    customData: jsonEncode(body),
    serverSeq: seq,
    isPersistent: true,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmpDir;
  late _PairingSpySdk sdk;
  late PocketController ctrl;

  setUp(() async {
    tmpDir = await Directory.systemTemp.createTemp('pocket_pair_test_');
    SharedPreferences.setMockInitialValues({
      'phone_account': 'alice',
      'phone_password': 'secret',
      'phone_uid': 'u_owner',
    });
    sdk = _PairingSpySdk();
    ctrl = PocketController(
      sdk: sdk,
      docsDirProvider: () async => tmpDir,
      clientSecretOverride: 'test_secret',
    );
    await ctrl.bootstrap();
  });

  tearDown(() async {
    ctrl.dispose();
    sdk.dispose();
    if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
  });

  test('normalizes whitespace and full-width dash, rejects offline relay', () async {
    await ctrl.pairWithCode('invalid_no_dash');
    expect(ctrl.pairState, PairState.failed);
    expect(ctrl.pairMessage, contains('配对码格式'));

    ctrl.relayReady = false;
    await ctrl.pairWithCode(' wu2xsr4a － r4bg5n ');
    expect(ctrl.pairState, PairState.failed);
    expect(ctrl.pairMessage, contains('中转通道尚未就绪'));
    expect(sdk.sent, isEmpty);

    ctrl.relayReady = true;
    await ctrl.pairWithCode(' wu2xsr4a — r4bg5n ');
    expect(ctrl.pairState, PairState.connecting);
    expect(sdk.sent.length, 1);
    expect(sdk.sent.first['toUid'], 'WU2XSR4A');
    expect(sdk.sent.first['envelope']['kind'], 'pair.hello');
    expect(sdk.sent.first['envelope']['code'], 'R4BG5N');
  });

  test('pair.meta does not overwrite existing pairedHostName and handles confirm send failure',
      () async {
    ctrl.pairedNodeUid = 'HOST_A';
    ctrl.pairedHostName = 'Mac-A';
    ctrl.machines.add(PairedMachine(nodeUid: 'HOST_A', hostName: 'Mac-A', online: true));

    await ctrl.pairWithCode('HOST_B-123456');
    expect(ctrl.pairState, PairState.connecting);

    sdk.failNextSend = true;
    sdk.emitCustom(_customEvent('HOST_B', {
      'v': 1,
      'kind': 'pair.meta',
      'payload': {'host': 'Mac-B'},
    }, 1));
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(ctrl.pairedHostName, 'Mac-A');
    expect(ctrl.pairState, PairState.failed);
    expect(ctrl.pairMessage, contains('配对确认发送失败'));
  });

  test('pair.ack increments pairSuccessSeq, updates lastPairedHostName, and signOut resets state',
      () async {
    final beforeSeq = ctrl.pairSuccessSeq;
    await ctrl.pairWithCode('HOST_B-654321');
    sdk.emitCustom(_customEvent('HOST_B', {
      'v': 1,
      'kind': 'pair.meta',
      'payload': {'host': 'Mac-B'},
    }, 2));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(sdk.sent.last['envelope']['kind'], 'pair.confirm');

    sdk.emitCustom(_customEvent('HOST_B', {
      'v': 1,
      'kind': 'pair.ack',
      'payload': {'host': 'Mac-B', 'tools': [], 'projects': [], 'sessions': []},
    }, 3));
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(ctrl.pairState, PairState.idle);
    expect(ctrl.pairSuccessSeq, beforeSeq + 1);
    expect(ctrl.lastPairedHostName, 'Mac-B');
    expect(ctrl.pairedNodeUid, 'HOST_B');
    expect(ctrl.pairedHostName, 'Mac-B');

    await ctrl.signOut();
    expect(ctrl.pairState, PairState.idle);
    expect(ctrl.pairMessage, isEmpty);
    expect(ctrl.lastPairedHostName, isEmpty);
  });

  test('switching machines isolates tools/projects and triggers node.sync even when already pairedNodeUid',
      () async {
    ctrl.machines.addAll([
      PairedMachine(nodeUid: 'HOST_A', hostName: 'Mac-A', online: true),
      PairedMachine(nodeUid: 'HOST_B', hostName: 'Mac-B', online: true),
    ]);
    ctrl.pairedNodeUid = 'HOST_A';
    ctrl.pairedHostName = 'Mac-A';
    ctrl.selectedMachineFilter = 'HOST_A';

    sdk.emitCustom(_customEvent('HOST_A', {
      'v': 1,
      'kind': 'node.sync',
      'payload': {
        'host': 'Mac-A',
        'tools': [
          {'id': 'antigravity', 'state': 'ready', 'sessions': 10}
        ],
        'projects': [],
        'sessions': [
          {'tool_id': 'antigravity', 'runtime_session_id': 's_a', 'title': 'A Session'}
        ],
      },
    }, 10));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(ctrl.tools.length, 1);

    sdk.sent.clear();
    await ctrl.setMachineFilter('HOST_B');
    expect(ctrl.pairedNodeUid, 'HOST_B');
    expect(ctrl.selectedMachineFilter, 'HOST_B');
    expect(ctrl.tools, isEmpty);
    expect(sdk.sent.any((e) => e['toUid'] == 'HOST_B' && e['envelope']['kind'] == 'node.sync'), isTrue);

    sdk.sent.clear();
    await ctrl.setMachineFilter('HOST_B');
    expect(sdk.sent.any((e) => e['toUid'] == 'HOST_B' && e['envelope']['kind'] == 'node.sync'), isTrue);
  });

  test('unified connectionState and SDK friend presence drive machine online status', () async {
    ctrl.machines.addAll([
      PairedMachine(nodeUid: 'HOST_A', hostName: 'Mac-A'),
      PairedMachine(nodeUid: 'HOST_B', hostName: 'Mac-B'),
    ]);
    expect(ctrl.isMachineOnline('HOST_A'), isFalse);
    expect(ctrl.onlineMachineCount, 0);

    sdk.batchOnlineResult = {'HOST_A': true, 'HOST_B': false};
    await ctrl.refreshMachinePresence(ensureFriends: true);
    expect(sdk.addedFriends, containsAll(['HOST_A', 'HOST_B']));
    expect(ctrl.isMachineOnline('HOST_A'), isTrue);
    expect(ctrl.isMachineOnline('HOST_B'), isFalse);
    expect(ctrl.onlineMachineCount, 1);

    // Real-time SDK presence push turns HOST_B online
    sdk.emitPresence(const ContactPresenceEvent(userId: 'HOST_B', isOnline: true));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(ctrl.isMachineOnline('HOST_B'), isTrue);
    expect(ctrl.onlineMachineCount, 2);

    // Relay disconnect overrides all machine online indicators to false
    sdk.emitSnapshot(const ConnectionSnapshot(
      availability: SdkAvailability.reconnecting,
      reconnectAttempt: 2,
    ));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(ctrl.connectionState.status, RelayConnStatus.reconnecting);
    expect(ctrl.connectionState.isConnecting, isTrue);
    expect(ctrl.isMachineOnline('HOST_A'), isFalse);
    expect(ctrl.onlineMachineCount, 0);
  });

  test('failed pairing cleans stray IM conversation and unverified conversation does not hijack paired state',
      () async {
    expect(ctrl.isPaired, isFalse);
    await ctrl.pairWithCode('HOST_FAIL-000000');
    expect(ctrl.pairState, PairState.connecting);

    sdk.emitCustom(_customEvent('HOST_FAIL', {
      'v': 1,
      'kind': 'error',
      'payload': {'code': 'PAIR_CODE_INVALID', 'rotated': false},
    }, 20));
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(ctrl.isPaired, isFalse);
    expect(ctrl.pairState, PairState.failed);
    expect(sdk.deletedConversations, contains('c_HOST_FAIL'));

    // Even if IM server still reports a 1:1 conversation from a failed attempt,
    // syncMachinesFromConversations probes first instead of blindly entering HomeShell.
    sdk.conversations = [
      ConversationRow(
        conversationId: 'c_STRAY',
        conversationType: 1,
        targetId: 'HOST_STRAY',
        updatedAtMs: 1000,
        source: 1,
      ),
      ConversationRow(
        conversationId: 'c_VALID',
        conversationType: 1,
        targetId: 'HOST_VALID',
        updatedAtMs: 2000,
        source: 1,
      ),
    ];
    await ctrl.syncMachinesFromConversations();
    // Still not paired until a computer confirms ownership via node.sync
    expect(ctrl.isPaired, isFalse);

    // Stray computer rejects probe with UNAUTHORIZED_OWNER -> cleaned up silently
    sdk.emitCustom(_customEvent('HOST_STRAY', {
      'v': 1,
      'kind': 'error',
      'payload': {'code': 'UNAUTHORIZED_OWNER', 'message': '当前账号未绑定此电脑'},
    }, 21));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(ctrl.isPaired, isFalse);
    expect(sdk.deletedConversations, contains('c_STRAY'));

    // Legitimately paired computer responds with node.sync -> admitted as paired machine
    sdk.emitCustom(_customEvent('HOST_VALID', {
      'v': 1,
      'kind': 'node.sync',
      'payload': {'host': 'Studio-Mac', 'tools': [], 'projects': [], 'sessions': []},
    }, 22));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(ctrl.isPaired, isTrue);
    expect(ctrl.pairedNodeUid, 'HOST_VALID');
    expect(ctrl.pairedHostName, 'Studio-Mac');
  });

  test('UNAUTHORIZED_OWNER marks machine unauthorized and supports re-pairing or forgetting back to ConnectPage',
      () async {
    ctrl.machines.add(
      PairedMachine(nodeUid: 'HOST_U', hostName: 'Mac-U', conversationId: 'c_HOST_U', online: true),
    );
    ctrl.pairedNodeUid = 'HOST_U';
    ctrl.pairedHostName = 'Mac-U';

    sdk.emitCustom(_customEvent('HOST_U', {
      'v': 1,
      'kind': 'error',
      'payload': {'code': 'UNAUTHORIZED_OWNER', 'message': '当前账号未绑定此电脑'},
    }, 30));
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(ctrl.isCurrentMachineUnauthorized, isTrue);
    expect(ctrl.currentUnauthorizedMachineUid, 'HOST_U');
    expect(ctrl.lastSyncLabel, contains('无权访问'));

    // Re-entering pairing code for HOST_U clears unauthorized state in place
    await ctrl.pairWithCode('HOST_U-998877');
    sdk.emitCustom(_customEvent('HOST_U', {
      'v': 1,
      'kind': 'pair.meta',
      'payload': {'host': 'Mac-U'},
    }, 31));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    sdk.emitCustom(_customEvent('HOST_U', {
      'v': 1,
      'kind': 'pair.ack',
      'payload': {'host': 'Mac-U', 'tools': [], 'projects': [], 'sessions': []},
    }, 32));
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(ctrl.isCurrentMachineUnauthorized, isFalse);
    expect(ctrl.machines.single.unauthorized, isFalse);

    // If unauthorized again, forgetUnauthorizedMachine removes it and returns to ConnectPage (isPaired == false)
    sdk.emitCustom(_customEvent('HOST_U', {
      'v': 1,
      'kind': 'error',
      'payload': {'code': 'UNAUTHORIZED_OWNER', 'message': '当前账号未绑定此电脑'},
    }, 33));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(ctrl.isCurrentMachineUnauthorized, isTrue);

    await ctrl.forgetUnauthorizedMachine('HOST_U');
    expect(ctrl.isPaired, isFalse);
    expect(ctrl.machines, isEmpty);
    expect(sdk.deletedConversations, contains('c_HOST_U'));
  });

  testWidgets('Unauthorized empty state shows re-pair button and accepts 6-digit pairing code',
      (tester) async {
    ctrl.localeMode = AppLocaleMode.zh;
    ctrl.machines.add(
      PairedMachine(
        nodeUid: 'WU2XSR4A',
        hostName: 'Dylan-Mac',
        conversationId: 'c_WU2XSR4A',
        online: true,
        unauthorized: true,
      ),
    );
    ctrl.pairedNodeUid = 'WU2XSR4A';
    ctrl.pairedHostName = 'Dylan-Mac';
    ctrl.lastSyncLabel = '无权访问（需重新配对）';

    await tester.pumpWidget(AgentPocketApp(controllerOverride: ctrl));
    await tester.pump();

    expect(find.text('无权访问该电脑'), findsOneWidget);
    expect(find.text('重新输入配对码 / 扫码'), findsOneWidget);
    expect(find.text('返回配对页'), findsOneWidget);

    await tester.tap(find.text('重新输入配对码 / 扫码'));
    await tester.pumpAndSettle();

    expect(find.text('重新配对电脑'), findsOneWidget);

    sdk.sent.clear();
    await tester.enterText(find.byType(TextField), 'r4bg5n');
    await tester.ensureVisible(find.text('确认连接电脑'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认连接电脑'));
    await tester.pump();

    expect(sdk.sent.length, 1);
    expect(sdk.sent.single['toUid'], 'WU2XSR4A');
    expect(sdk.sent.single['envelope']['kind'], 'pair.hello');
    expect(sdk.sent.single['envelope']['code'], 'R4BG5N');

    ctrl.cancelPairing();
    await tester.pump();
  });
}
