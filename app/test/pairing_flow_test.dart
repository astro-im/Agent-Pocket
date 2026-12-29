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
  final List<({String toUid, String message})> friendRequests = [];
  final List<String> removedContacts = [];
  final List<String> deletedConversations = [];
  final List<String> createdUsers = [];
  List<ContactEntry> contacts = [];
  List<SentFriendRequestEntry> sentRequests = [];
  Map<String, bool> batchOnlineResult = {};
  bool failNextFriendRequest = false;
  bool alreadyFriendOnce = false;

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
  Future<void> createUser(String account, String password, String nickname) async {
    createdUsers.add(account);
  }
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
  Future<void> deleteConversation(String conversationId) async {
    deletedConversations.add(conversationId);
  }
  @override
  Future<void> sendFriendRequest(String targetUserId, String message) async {
    if (failNextFriendRequest) {
      failNextFriendRequest = false;
      throw StateError('network down');
    }
    if (alreadyFriendOnce) {
      alreadyFriendOnce = false;
      throw StateError('already friend');
    }
    friendRequests.add((toUid: targetUserId, message: message));
  }
  @override
  Future<void> removeContact(String targetUserId) async {
    removedContacts.add(targetUserId);
  }
  @override
  Future<void> setContactRemark(String targetUserId, String remark) async {}
  @override
  Future<List<ContactEntry>> listContacts() async => List<ContactEntry>.from(contacts);
  @override
  Future<List<SentFriendRequestEntry>> listSentFriendRequests({int status = 2}) async =>
      sentRequests.where((r) => r.status == status).toList();
  int batchOnlineCallCount = 0;

  @override
  Future<Map<String, bool>> batchCheckOnlineStatus(List<String> userIds) async {
    batchOnlineCallCount++;
    return Map<String, bool>.from(batchOnlineResult);
  }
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
    expect(sdk.friendRequests.length, 1);
    expect(sdk.friendRequests.first.toUid, 'WU2XSR4A');
    expect(sdk.friendRequests.first.message, 'R4BG5N');
    ctrl.cancelPairing();
  });

  test('already-friend error auto-removes contact and retries friend request, and send failure sets failed',
      () async {
    ctrl.pairedNodeUid = 'HOST_A';
    ctrl.pairedHostName = 'Mac-A';
    ctrl.machines.add(PairedMachine(nodeUid: 'HOST_A', hostName: 'Mac-A', online: true));

    sdk.alreadyFriendOnce = true;
    await ctrl.pairWithCode('HOST_B-123456');
    expect(ctrl.pairState, PairState.connecting);
    expect(sdk.removedContacts, contains('HOST_B'));
    expect(sdk.friendRequests.single.toUid, 'HOST_B');
    expect(sdk.friendRequests.single.message, '123456');
    ctrl.cancelPairing();

    sdk.failNextFriendRequest = true;
    await ctrl.pairWithCode('HOST_B-123456');
    expect(ctrl.pairedHostName, 'Mac-A');
    expect(ctrl.pairState, PairState.failed);
    expect(ctrl.pairMessage, contains('配对请求发送失败'));
  });

  test('pair.ack completes friend-request pairing, increments pairSuccessSeq, and signOut resets state',
      () async {
    final beforeSeq = ctrl.pairSuccessSeq;
    await ctrl.pairWithCode('HOST_B-654321');
    expect(sdk.friendRequests.single.toUid, 'HOST_B');
    expect(sdk.friendRequests.single.message, '654321');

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
      'kind': 'node.tools',
      'payload': {
        'sig': 't1',
        'tools': [
          {'id': 'antigravity', 'state': 'ready', 'sessions': 10}
        ],
      },
    }, 10));
    sdk.emitCustom(_customEvent('HOST_A', {
      'v': 1,
      'kind': 'node.sessions',
      'payload': {
        'sig': 's1',
        'sessions': [
          {'tool_id': 'antigravity', 'runtime_session_id': 's_a', 'title': 'A Session'}
        ],
      },
    }, 11));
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
    await ctrl.refreshMachinePresence();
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

  test('onAppResumed and syncVisibleMachines refresh machine presence and dedupe in-flight calls',
      () async {
    ctrl.machines.addAll([
      PairedMachine(nodeUid: 'HOST_A', hostName: 'Mac-A', online: false),
      PairedMachine(nodeUid: 'HOST_B', hostName: 'Mac-B', online: true),
    ]);
    ctrl.pairedNodeUid = 'HOST_A';
    ctrl.selectedMachineFilter = 'all';

    // Concurrent calls share a single in-flight RPC.
    sdk.batchOnlineCallCount = 0;
    sdk.batchOnlineResult = {'HOST_A': true, 'HOST_B': false};
    await Future.wait([
      ctrl.refreshMachinePresence(),
      ctrl.refreshMachinePresence(),
    ]);
    expect(sdk.batchOnlineCallCount, 1);
    expect(ctrl.isMachineOnline('HOST_A'), isTrue);
    expect(ctrl.isMachineOnline('HOST_B'), isFalse);

    // Returning to foreground refreshes presence immediately for cached machines.
    sdk.batchOnlineCallCount = 0;
    sdk.batchOnlineResult = {'HOST_A': false, 'HOST_B': true};
    await ctrl.onAppResumed();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(sdk.batchOnlineCallCount, greaterThanOrEqualTo(1));
    expect(ctrl.isMachineOnline('HOST_A'), isFalse);
    expect(ctrl.isMachineOnline('HOST_B'), isTrue);

    // Manual syncVisibleMachines also triggers presence check immediately.
    sdk.batchOnlineCallCount = 0;
    sdk.batchOnlineResult = {'HOST_A': true, 'HOST_B': true};
    await ctrl.syncVisibleMachines();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(sdk.batchOnlineCallCount, 1);
    expect(ctrl.isMachineOnline('HOST_A'), isTrue);
    expect(ctrl.isMachineOnline('HOST_B'), isTrue);
  });

  test('syncMachinesFromContacts imports verified friends and rejected friend request surfaces exact reason',
      () async {
    expect(ctrl.isPaired, isFalse);
    await ctrl.pairWithCode('HOST_FAIL-000000');
    expect(ctrl.pairState, PairState.connecting);

    sdk.sentRequests = [
      SentFriendRequestEntry(
        requestId: 77,
        targetId: 'HOST_FAIL',
        message: '000000',
        reason: 'PAIR_CODE_ROTATED',
        status: 2,
        requestTimeMs: DateTime.now().millisecondsSinceEpoch,
      ),
    ];
    await Future<void>.delayed(const Duration(milliseconds: 1350));

    expect(ctrl.isPaired, isFalse);
    expect(ctrl.pairState, PairState.failed);
    expect(ctrl.pairMessage, contains('自动换新码'));

    // Multi-device sync pulls verified computers directly from IM friend list
    sdk.contacts = const [
      ContactEntry(userId: 'HOST_VALID', nickname: 'PC-Studio-Mac', online: true),
    ];
    await ctrl.syncMachinesFromContacts();
    expect(ctrl.isPaired, isTrue);
    expect(ctrl.pairedNodeUid, 'HOST_VALID');
    expect(ctrl.pairedHostName, 'Studio-Mac');
    expect(ctrl.isMachineOnline('HOST_VALID'), isTrue);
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

    // Re-entering pairing code for HOST_U clears unauthorized state on pair.ack
    await ctrl.pairWithCode('HOST_U-998877');
    sdk.emitCustom(_customEvent('HOST_U', {
      'v': 1,
      'kind': 'pair.ack',
      'payload': {'host': 'Mac-U', 'tools': [], 'projects': [], 'sessions': []},
    }, 32));
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(ctrl.isCurrentMachineUnauthorized, isFalse);
    expect(ctrl.machines.single.unauthorized, isFalse);

    // If unauthorized again, forgetUnauthorizedMachine removes contact & returns to ConnectPage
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
    expect(sdk.removedContacts, contains('HOST_U'));
  });

  testWidgets('Unauthorized empty state shows re-pair button and accepts 6-digit pairing code',
      (tester) async {
    ctrl.localeMode = AppLocaleMode.zh;
    ctrl.machines.add(
      PairedMachine(
        nodeUid: 'WU2XSR4A',
        hostName: 'Demo-Mac',
        conversationId: 'c_WU2XSR4A',
        online: true,
        unauthorized: true,
      ),
    );
    ctrl.pairedNodeUid = 'WU2XSR4A';
    ctrl.pairedHostName = 'Demo-Mac';
    ctrl.lastSyncLabel = '无权访问（需重新配对）';

    await tester.pumpWidget(AgentPocketApp(controllerOverride: ctrl));
    await tester.pump();

    expect(find.text('无权访问该电脑'), findsOneWidget);
    expect(find.text('重新输入配对码 / 扫码'), findsOneWidget);
    expect(find.text('返回配对页'), findsOneWidget);

    await tester.tap(find.text('重新输入配对码 / 扫码'));
    await tester.pumpAndSettle();

    expect(find.text('重新配对电脑'), findsOneWidget);

    sdk.friendRequests.clear();
    await tester.enterText(find.byType(TextField).last, 'r4bg5n');
    await tester.ensureVisible(find.text('确认连接电脑'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认连接电脑'));
    await tester.pump();

    expect(sdk.friendRequests.length, 1);
    expect(sdk.friendRequests.single.toUid, 'WU2XSR4A');
    expect(sdk.friendRequests.single.message, 'R4BG5N');

    ctrl.cancelPairing();
    await tester.pump();
  });

  test('registerWithAccount rejects reserved machine account prefixes', () async {
    for (final reserved in ['ap_node_mac_abc1234567', 'AP_NODE_win_123', 'pc_legacy01', 'PC_abc']) {
      await ctrl.registerWithAccount(reserved, '123456');
      expect(ctrl.authError, contains('ap_node_'));
      expect(sdk.createdUsers, isEmpty);
    }

    await ctrl.registerWithAccount('alice_01', '123456');
    expect(ctrl.authError, isEmpty);
    expect(sdk.createdUsers, ['alice_01']);
  });

  test('pair.revoked with uninstalled=true removes machine, sessions, contact, and switches to next',
      () async {
    ctrl.machines.addAll([
      PairedMachine(
        nodeUid: 'HOST_UNINST',
        hostName: 'Mac-Old',
        conversationId: 'c_HOST_UNINST',
        online: true,
      ),
      PairedMachine(
        nodeUid: 'HOST_KEEP',
        hostName: 'Mac-Keep',
        conversationId: 'c_HOST_KEEP',
        online: true,
      ),
    ]);
    ctrl.pairedNodeUid = 'HOST_UNINST';
    ctrl.pairedHostName = 'Mac-Old';
    sdk.emitCustom(_customEvent('HOST_UNINST', {
      'v': 1,
      'kind': 'node.sessions',
      'payload': {
        'sig': 's_uninst',
        'sessions': [
          {
            'tool_id': 'antigravity',
            'runtime_session_id': 's_old',
            'project_path': '/tmp/old',
            'title': 'Old Session',
          },
        ],
      },
    }, 9));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(ctrl.sessions.length, 1);

    // uninstalled=false should NOT remove the machine automatically.
    sdk.emitCustom(_customEvent('HOST_UNINST', {
      'v': 1,
      'kind': 'pair.revoked',
      'id': 'rev_1',
      'payload': {'stopped': true, 'uninstalled': false},
    }, 10));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(ctrl.machines.any((m) => m.nodeUid == 'HOST_UNINST'), isTrue);

    // uninstalled=true should remove machine, session, conversation, contact, and switch to HOST_KEEP.
    sdk.emitCustom(_customEvent('HOST_UNINST', {
      'v': 1,
      'kind': 'pair.revoked',
      'id': 'rev_2',
      'payload': {'stopped': true, 'uninstalled': true},
    }, 11));
    await Future<void>.delayed(const Duration(milliseconds: 40));

    expect(ctrl.machines.map((m) => m.nodeUid).toList(), ['HOST_KEEP']);
    expect(ctrl.pairedNodeUid, 'HOST_KEEP');
    expect(ctrl.sessions, isEmpty);
    expect(sdk.deletedConversations, contains('c_HOST_UNINST'));
    expect(sdk.removedContacts, contains('HOST_UNINST'));
  });

  test('sessions sort by true epoch timestamp across machines and year boundaries', () async {
    ctrl.machines.addAll([
      PairedMachine(nodeUid: 'MAC_MINI', hostName: 'Mac-mini', online: true),
      PairedMachine(nodeUid: 'MAC_BOOK', hostName: 'MacBook', online: true),
    ]);
    ctrl.pairedNodeUid = 'MAC_MINI';
    ctrl.pairedHostName = 'Mac-mini';

    // Mac mini has an older December 2026 session; MacBook has a newer January 2027 session.
    // Lexicographical MM-DD sort would wrongly put "12-29" ahead of "01-01".
    sdk.emitCustom(_customEvent('MAC_MINI', {
      'v': 1,
      'kind': 'node.sessions',
      'payload': {
        'sig': 's_mini',
        'sessions': [
          {
            'tool_id': 'antigravity',
            'runtime_session_id': 's_dec',
            'title': 'Dec 2026 Mini',
            'updated_at': '2026-12-29T10:00:00Z',
          },
        ],
      },
    }, 20));
    sdk.emitCustom(_customEvent('MAC_BOOK', {
      'v': 1,
      'kind': 'node.sessions',
      'payload': {
        'sig': 's_book',
        'sessions': [
          {
            'tool_id': 'antigravity',
            'runtime_session_id': 's_jan',
            'title': 'Jan 2027 Book',
            'updated_at': '2027-01-01T08:00:00Z',
          },
        ],
      },
    }, 21));
    await Future<void>.delayed(const Duration(milliseconds: 30));

    expect(ctrl.sessions.map((s) => s.runtimeSessionId).toList(), ['s_jan', 's_dec']);
    expect(ctrl.sessions.first.updatedAtMs, greaterThan(ctrl.sessions.last.updatedAtMs));

    // Verify updatedAtMs round-trips through JSON cache serialization.
    final roundTripped = PocketSession.fromJson(ctrl.sessions.first.toJson());
    expect(roundTripped.updatedAtMs, ctrl.sessions.first.updatedAtMs);
  });
}
