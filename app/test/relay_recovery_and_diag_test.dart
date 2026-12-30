import 'dart:async';
import 'dart:io';

import 'package:agent_pocket_app/infrastructure/logging/app_diag_logger.dart';
import 'package:agent_pocket_app/src/im_sdk_ffi.dart';
import 'package:agent_pocket_app/src/pocket_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _RecoverySpySdk implements ImRelaySdk, SystemNetworkAwareRelay {
  final _incoming = StreamController<CustomMessageEvent>.broadcast();
  final _conn = StreamController<ConnectionSnapshot>.broadcast();
  final _presence = StreamController<ContactPresenceEvent>.broadcast();

  final List<String> calls = <String>[];
  final List<bool> networkStates = <bool>[];
  final List<String> relayLogLines = <String>[];
  final List<Map<String, dynamic>> sentCustomEnvelopes = <Map<String, dynamic>>[];
  EnsureConnectionOutcome nextEnsureOutcome = EnsureConnectionOutcome.healthy;
  Completer<EnsureConnectionOutcome>? pendingEnsure;
  Object? failNextFriendRequestWith;

  void emitCustom(CustomMessageEvent ev) => _incoming.add(ev);

  @override
  Stream<CustomMessageEvent> get customMessages => _incoming.stream;

  @override
  Stream<ConnectionSnapshot> get connectionSnapshots => _conn.stream;

  @override
  Stream<ContactPresenceEvent> get presenceEvents => _presence.stream;

  void emitSnapshot(ConnectionSnapshot snap) => _conn.add(snap);

  @override
  void setSystemNetworkAvailable(bool available) {
    networkStates.add(available);
  }

  @override
  void appendRelayLog(String line) {
    relayLogLines.add(line);
  }

  @override
  String sdkVersion() => 'spy-1.1.5';

  @override
  Future<void> initialize({
    required String storageDir,
    required String appId,
    required String clientSecret,
    required String navUrl,
  }) async {
    calls.add('initialize');
  }

  @override
  Future<void> openUserDb(String userId) async {
    calls.add('openUserDb:$userId');
  }

  @override
  String loggedInUser() => 'U_TEST01';

  @override
  Future<void> connect() async {
    calls.add('connect');
  }

  @override
  Future<EnsureConnectionOutcome> ensureConnection({
    int reason = 0,
    int timeoutMs = 12000,
  }) async {
    calls.add('ensureConnection:$reason');
    final pending = pendingEnsure;
    if (pending != null) return pending.future;
    return nextEnsureOutcome;
  }

  @override
  Future<void> logout() async {}

  @override
  Future<void> disconnect() async {}

  @override
  Future<void> createUser(String account, String password, String nickname) async {}

  @override
  Future<AuthSessionResult> signInWithSession(String account, String password) async =>
      AuthSessionResult(
        userId: 'U_TEST01',
        accessToken: 'at_1',
        refreshToken: 'rt_1',
        expiresAt: DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
      );

  @override
  Future<AuthSessionResult> authWithToken(String accessToken) async => AuthSessionResult(
        userId: 'U_TEST01',
        accessToken: accessToken,
        expiresAt: DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
      );

  @override
  Future<AuthSessionResult> refreshToken(String userId, String refreshToken) async =>
      AuthSessionResult(
        userId: userId,
        accessToken: 'at_2',
        refreshToken: refreshToken,
        expiresAt: DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
      );

  @override
  Future<String> signIn(String account, String password) async => 'U_TEST01';

  @override
  Future<void> configureFriendOnlyPrivacy() async {}

  @override
  Future<void> sendCustom({
    required String toUid,
    required Map<String, dynamic> envelope,
    bool needPersist = true,
  }) async {
    sentCustomEnvelopes.add({'to': toUid, 'envelope': envelope});
  }

  @override
  Future<void> sendPrivateMedia(
    PrivateMediaUploadRequest request, {
    int timeoutMs = 120000,
    void Function(MediaUploadProgress progress)? onProgress,
  }) async {}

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
  Future<void> sendFriendRequest(String targetUserId, String message) async {
    calls.add('sendFriendRequest:$targetUserId:$message');
    final err = failNextFriendRequestWith;
    if (err != null) {
      failNextFriendRequestWith = null;
      throw err;
    }
  }

  @override
  Future<void> removeContact(String targetUserId) async {
    calls.add('removeContact:$targetUserId');
  }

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
    _presence.close();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('openUserDb runs after connect, manual retry uses reason 2, and connecting/degraded states map cleanly',
      () async {
    final tmpDir = await Directory.systemTemp.createTemp('ap_relay_test_');
    addTearDown(() => tmpDir.delete(recursive: true));

    SharedPreferences.setMockInitialValues({
      'phone_account': 'alice',
      'phone_password': 'secret',
      'phone_uid': 'U_TEST01',
      'im_access_token': 'at_cached',
      'im_token_expires_at': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
    });

    final sdk = _RecoverySpySdk();
    final ctrl = PocketController(
      sdk: sdk,
      docsDirProvider: () async => tmpDir,
      clientSecretOverride: 'test-secret',
    );
    addTearDown(ctrl.dispose);

    await ctrl.bootstrap();

    // 1. connect must run before openUserDb so large im.db never blocks dialing
    final connectIdx = sdk.calls.indexOf('connect');
    final openDbIdx = sdk.calls.indexOf('openUserDb:U_TEST01');
    expect(connectIdx, greaterThanOrEqualTo(0));
    expect(openDbIdx, greaterThan(connectIdx));

    // 2. degraded should still map to online (never offline banner)
    sdk.emitSnapshot(const ConnectionSnapshot(availability: SdkAvailability.degraded));
    await Future<void>.delayed(Duration.zero);
    expect(ctrl.relayReady, isTrue);
    expect(ctrl.connectionState.isOnline, isTrue);

    // 3. connecting must clear relayReady and manual reconnect must use IM_CHECK_MANUAL_RETRY (2)
    sdk.emitSnapshot(const ConnectionSnapshot(availability: SdkAvailability.connecting));
    await Future<void>.delayed(Duration.zero);
    expect(ctrl.relayReady, isFalse);
    expect(ctrl.connectionState.isConnecting, isTrue);

    sdk.nextEnsureOutcome = EnsureConnectionOutcome.recovered;
    await ctrl.reconnectRelay();
    expect(sdk.calls, contains('ensureConnection:2'));
    expect(ctrl.relayReady, isTrue);
    expect(ctrl.connectionState.isOnline, isTrue);

    // 4. diagnostic trace log is forwarded to unified relay.log sink
    expect(sdk.relayLogLines.any((l) => l.contains('manualEnsure outcome=recovered')), isTrue);

    // 5. >= 40s background suspend clears fake-online BEFORE ensureConnection finishes
    ctrl.onAppBackgrounded(markSuspended: true, nowMsOverride: 100000);
    sdk.pendingEnsure = Completer<EnsureConnectionOutcome>();
    final resumeFuture = ctrl.onAppResumed(nowMsOverride: 150000);
    await Future<void>.delayed(Duration.zero);
    expect(ctrl.relayReady, isFalse);
    expect(ctrl.sdkAvailability, SdkAvailability.reconnecting);
    expect(ctrl.statusBanner, '正在恢复中转连接…');
    sdk.pendingEnsure!.complete(EnsureConnectionOutcome.recovered);
    sdk.pendingEnsure = null;
    await resumeFuture;
    expect(ctrl.relayReady, isTrue);
    expect(ctrl.connectionState.isOnline, isTrue);
  });

  test('AppDiagLogger rotates relay.log and redacts sensitive secrets', () async {
    final tmpDir = await Directory.systemTemp.createTemp('ap_diag_rot_');
    addTearDown(() => tmpDir.delete(recursive: true));

    final logger = AppDiagLogger(maxBytes: 256);
    await logger.attachDirectory(tmpDir);
    logger.log(
      'relay',
      'token access_token=secret123 jwt=eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3OCJ9.signature123456',
    );
    for (int i = 0; i < 12; i++) {
      logger.log('relay', 'sample-diagnostic-line-number-$i-padding-payload');
    }
    await logger.flush();
    logger.dispose();

    final primary = File('${tmpDir.path}/logs/relay.log');
    final backup = File('${tmpDir.path}/logs/relay.log.1');
    expect(await primary.exists(), isTrue);
    expect(await backup.exists(), isTrue);
    final combined = '${await backup.readAsString()}\n${await primary.readAsString()}';
    expect(combined, isNot(contains('secret123')));
    expect(combined, isNot(contains('eyJhbGciOiJIUzI1NiJ9')));
  });

  test('pairWithCode recovers from 11011110 已经是好友 and completes on node.meta fallback',
      () async {
    final tmpDir = await Directory.systemTemp.createTemp('ap_pair_11011110_');
    addTearDown(() => tmpDir.delete(recursive: true));

    SharedPreferences.setMockInitialValues({
      'phone_account': 'alice',
      'phone_password': 'secret',
      'phone_uid': 'U_TEST01',
      'im_access_token': 'at_cached',
      'im_token_expires_at': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
    });

    final sdk = _RecoverySpySdk();
    final ctrl = PocketController(
      sdk: sdk,
      docsDirProvider: () async => tmpDir,
      clientSecretOverride: 'test-secret',
    );
    addTearDown(ctrl.dispose);

    await ctrl.bootstrap();

    sdk.failNextFriendRequestWith =
        StateError('sendFriendRequest failed (11011110): 已经是好友');
    final prevSeq = ctrl.pairSuccessSeq;
    await ctrl.pairWithCode('GZCZWPHT-PMLWJ6');

    expect(sdk.calls, contains('removeContact:GZCZWPHT'));
    expect(
      sdk.calls.where((c) => c == 'sendFriendRequest:GZCZWPHT:PMLWJ6').length,
      2,
    );
    expect(
      sdk.sentCustomEnvelopes.any((e) {
        final env = e['envelope'] as Map<String, dynamic>?;
        return e['to'] == 'GZCZWPHT' &&
            env != null &&
            env['kind'] == 'pair.verify' &&
            env['code'] == 'PMLWJ6';
      }),
      isTrue,
    );
    expect(ctrl.pairState, PairState.connecting);

    // Simulate desktop responding with node.meta (even if pair.ack was dropped)
    sdk.emitCustom(CustomMessageEvent(
      messageId: 'm_meta_1',
      conversationId: 'conv_new_pc',
      senderUserId: 'GZCZWPHT',
      targetId: 'U_TEST01',
      customData: '{"v":1,"kind":"node.meta","payload":{"host":"New-MacBook.local","sig":"abc"}}',
      serverSeq: 1,
      isPersistent: false,
    ));
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(ctrl.pairSuccessSeq, prevSeq + 1);
    expect(ctrl.pairState, PairState.idle);
    expect(ctrl.pairedNodeUid, 'GZCZWPHT');
    expect(ctrl.machines.any((m) => m.nodeUid == 'GZCZWPHT'), isTrue);
  });

  test('pair.verify error (PAIR_CODE_INVALID) fails pairing immediately', () async {
    final tmpDir = await Directory.systemTemp.createTemp('ap_pair_verify_err_');
    addTearDown(() => tmpDir.delete(recursive: true));

    SharedPreferences.setMockInitialValues({
      'phone_account': 'alice',
      'phone_password': 'secret',
      'phone_uid': 'U_TEST01',
      'im_access_token': 'at_cached',
      'im_token_expires_at': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
    });

    final sdk = _RecoverySpySdk();
    final ctrl = PocketController(
      sdk: sdk,
      docsDirProvider: () async => tmpDir,
      clientSecretOverride: 'test-secret',
    );
    addTearDown(ctrl.dispose);

    await ctrl.bootstrap();

    sdk.failNextFriendRequestWith =
        StateError('sendFriendRequest failed (11011110): 已经是好友');
    await ctrl.pairWithCode('GZCZWPHT-WRONG1');
    expect(ctrl.pairState, PairState.connecting);

    sdk.emitCustom(CustomMessageEvent(
      messageId: 'm_err_1',
      conversationId: 'conv_new_pc',
      senderUserId: 'GZCZWPHT',
      targetId: 'U_TEST01',
      customData: '{"v":1,"kind":"error","payload":{"code":"PAIR_CODE_INVALID","message":"配对码错误或已过期"}}',
      serverSeq: 2,
      isPersistent: true,
    ));
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(ctrl.pairState, PairState.failed);
    expect(ctrl.pairMessage, contains('配对码错误或已过期'));
  });
}
