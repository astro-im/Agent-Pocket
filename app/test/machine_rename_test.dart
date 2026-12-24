import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agent_pocket_app/domain/im_relay_port.dart';
import 'package:agent_pocket_app/src/pocket_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _RenameFakeSdk implements ImRelaySdk {
  final _customCtrl = StreamController<CustomMessageEvent>.broadcast();
  final _connCtrl = StreamController<ConnectionSnapshot>.broadcast();
  final _presenceCtrl = StreamController<ContactPresenceEvent>.broadcast();

  final List<ContactEntry> contacts = [];
  final Map<String, String> savedRemarks = {};

  @override
  Stream<CustomMessageEvent> get customMessages => _customCtrl.stream;
  @override
  Stream<ConnectionSnapshot> get connectionSnapshots => _connCtrl.stream;
  @override
  Stream<ContactPresenceEvent> get presenceEvents => _presenceCtrl.stream;

  void emitIncoming(String senderUid, Map<String, dynamic> envelope) {
    _customCtrl.add(CustomMessageEvent(
      messageId: 'm_${DateTime.now().microsecondsSinceEpoch}',
      conversationId: 'conv_$senderUid',
      senderUserId: senderUid,
      targetId: 'phone_u1',
      customData: jsonEncode(envelope),
      serverSeq: 1,
      isPersistent: true,
    ));
  }

  @override
  Future<void> setContactRemark(String targetUserId, String remark) async {
    savedRemarks[targetUserId] = remark;
  }

  @override
  Future<List<ContactEntry>> listContacts() async => List<ContactEntry>.from(contacts);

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
  Future<void> removeContact(String targetUserId) async {}
  @override
  Future<List<SentFriendRequestEntry>> listSentFriendRequests({int status = 2}) async => const [];
  @override
  void dispose() {
    _customCtrl.close();
    _connCtrl.close();
    _presenceCtrl.close();
  }
}

void main() {
  test('renameMachine updates IM contact remark and survives node.sync', () async {
    SharedPreferences.setMockInitialValues({
      'phone_account': 'alice',
      'phone_uid': 'phone_u1',
      'im_access_token': 'tok',
    });
    final tmpDir = await Directory.systemTemp.createTemp('pocket_rename_test_');
    addTearDown(() => tmpDir.delete(recursive: true));

    final sdk = _RenameFakeSdk();
    final ctrl = PocketController(
      sdk: sdk,
      docsDirProvider: () async => tmpDir,
      clientSecretOverride: 'test_secret',
    );
    addTearDown(ctrl.dispose);

    await ctrl.bootstrap();
    ctrl.machines.add(PairedMachine(nodeUid: 'pc_1', hostName: 'MacBook-Pro.local', online: true));
    ctrl.pairedNodeUid = 'pc_1';
    ctrl.pairedHostName = 'MacBook-Pro.local';
    ctrl.sessions.add(PocketSession(
      localId: 's1',
      machineUid: 'pc_1',
      machineName: 'MacBook-Pro.local',
      toolId: 'antigravity',
      projectName: 'demo',
      cwd: '/tmp/demo',
      title: 'hello',
      updatedAt: '刚刚',
    ));

    // 1. Rename via IM contact remark
    final err = await ctrl.renameMachine('pc_1', '公司主力 Mac');
    expect(err, isNull);
    expect(sdk.savedRemarks['pc_1'], '公司主力 Mac');
    expect(ctrl.machines.first.remark, '公司主力 Mac');
    expect(ctrl.machines.first.displayName, '公司主力 Mac');
    expect(ctrl.pairedHostName, '公司主力 Mac');
    expect(ctrl.sessions.first.machineName, '公司主力 Mac');
    expect(ctrl.machineDisplayName('pc_1'), '公司主力 Mac');

    // 2. Subsequent node.sync updates hostName but preserves remark
    sdk.emitIncoming('pc_1', {
      'v': 1,
      'kind': 'node.sync',
      'payload': {
        'host': 'MacBook-Pro-2.local',
        'os': 'macos',
        'connector_version': '0.3.4',
        'tools': [],
        'projects': [],
        'sessions': [],
      },
    });
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(ctrl.machines.first.hostName, 'MacBook-Pro-2.local');
    expect(ctrl.machines.first.remark, '公司主力 Mac');
    expect(ctrl.machines.first.displayName, '公司主力 Mac');
    expect(ctrl.pairedHostName, '公司主力 Mac');

    // 3. Multi-device sync via CONTACT/list pulls updated remark
    sdk.contacts
      ..clear()
      ..add(const ContactEntry(
        userId: 'pc_1',
        nickname: 'PC-MacBook-Pro-2.local',
        remark: '家里 Studio',
        online: true,
      ));
    ctrl.relayReady = true;
    await ctrl.syncMachinesFromContacts();
    expect(ctrl.machines.first.remark, '家里 Studio');
    expect(ctrl.machines.first.displayName, '家里 Studio');
    expect(ctrl.sessions.first.machineName, '家里 Studio');

    // 4. Clearing remark restores original hostName
    final resetErr = await ctrl.renameMachine('pc_1', '   ');
    expect(resetErr, isNull);
    expect(sdk.savedRemarks['pc_1'], '');
    expect(ctrl.machines.first.remark, '');
    expect(ctrl.machines.first.displayName, 'MacBook-Pro-2.local');
    expect(ctrl.pairedHostName, 'MacBook-Pro-2.local');
  });
}
