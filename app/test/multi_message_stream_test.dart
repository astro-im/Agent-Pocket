import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agent_pocket_app/src/im_sdk_ffi.dart';
import 'package:agent_pocket_app/src/pocket_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _StreamTestRelaySdk implements ImRelaySdk {
  final StreamController<CustomMessageEvent> _incoming =
      StreamController<CustomMessageEvent>.broadcast();
  final StreamController<ConnectionSnapshot> _conn =
      StreamController<ConnectionSnapshot>.broadcast();
  final List<Map<String, dynamic>> sent = [];
  int _seq = 1;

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
  Future<void> connect() async {}

  @override
  Future<void> openUserDb(String userId) async {}

  @override
  String loggedInUser() => 'u_owner';

  @override
  Future<AuthSessionResult> authWithToken(String accessToken) async =>
      AuthSessionResult(
        userId: 'u_owner',
        accessToken: accessToken,
        expiresAt: DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
      );

  void emitCustom(Map<String, dynamic> envelope, {String msgId = ''}) {
    final seq = _seq++;
    _incoming.add(CustomMessageEvent(
      messageId: msgId.isEmpty ? 'msg_$seq' : msgId,
      conversationId: 'conv_1',
      clientNonce: '',
      senderUserId: 'pc_1',
      targetId: 'u_owner',
      direction: 1,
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
    bool needPush = false,
  }) async {
    sent.add({'toUid': toUid, 'envelope': envelope});
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

Future<(PocketController, _StreamTestRelaySdk, PocketSession)> _setupSession() async {
  SharedPreferences.setMockInitialValues({
    'im_uid': 'u_owner',
    'im_access_token': 'at_test',
    'im_token_expires_at': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
  });
  final tempDir = await Directory.systemTemp.createTemp('ap_multi_stream_test');
  addTearDown(() async {
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });
  final sdk = _StreamTestRelaySdk();
  final ctrl = PocketController(
    sdk: sdk,
    docsDirProvider: () async => tempDir,
    clientSecretOverride: 'test_secret',
  );
  await ctrl.bootstrap();
  ctrl.relayReady = true;
  ctrl.pairedNodeUid = 'pc_1';
  ctrl.pairedHostName = 'MacBook';
  ctrl.machines.add(PairedMachine(nodeUid: 'pc_1', hostName: 'MacBook', online: true));
  final sess = PocketSession(
    localId: 's_multi',
    runtimeSessionId: 'rt_multi',
    machineUid: 'pc_1',
    machineName: 'MacBook',
    toolId: 'antigravity',
    projectName: 'Agent-Pocket',
    cwd: '/repo',
    title: 'Multi-message turn',
    updatedAt: '刚刚',
  );
  sess.messages.add(ChatEntry(kind: MessageKind.user, text: '请帮我排查并修复'));
  ctrl.sessions.add(sess);
  ctrl.activeSession = sess;
  sdk.sent.clear();
  return (ctrl, sdk, sess);
}

void main() {
  test('splits multi-message turn into sequential bubbles via stream.message + stream.final', () async {
    final (ctrl, sdk, sess) = await _setupSession();

    // 1. First message starts streaming at seq=0
    sdk.emitCustom({
      'v': 1,
      'kind': 'stream.delta',
      'payload': {
        'session_id': 's_multi',
        'tool': 'antigravity',
        'runtime_session_id': 'rt_multi',
        'message_seq': 0,
        'markdown': '我先读取配置文件…',
      },
    });
    await Future<void>.delayed(Duration.zero);
    expect(sess.messages.length, 2);
    expect(sess.messages.last.text, '我先读取配置文件…');
    expect(sess.messages.last.streaming, isTrue);

    // 2. First message finalizes via stream.message(seq=0), second starts streaming at seq=1
    sdk.emitCustom({
      'v': 1,
      'kind': 'stream.message',
      'payload': {
        'session_id': 's_multi',
        'tool': 'antigravity',
        'runtime_session_id': 'rt_multi',
        'message_seq': 0,
        'markdown': '我先读取配置文件，定位到根因了。',
      },
    }, msgId: 'm_0');
    sdk.emitCustom({
      'v': 1,
      'kind': 'stream.delta',
      'payload': {
        'session_id': 's_multi',
        'tool': 'antigravity',
        'runtime_session_id': 'rt_multi',
        'message_seq': 1,
        'markdown': '正在修改代码并跑测试…',
      },
    });
    await Future<void>.delayed(Duration.zero);
    expect(sess.running, isTrue);
    expect(sess.messages.length, 3);
    expect(sess.messages[1].text, '我先读取配置文件，定位到根因了。');
    expect(sess.messages[1].streaming, isFalse);
    expect(sess.messages[2].text, '正在修改代码并跑测试…');
    expect(sess.messages[2].streaming, isTrue);

    // 3. Second message finalizes and third message arrives as stream.final(seq=2)
    sdk.emitCustom({
      'v': 1,
      'kind': 'stream.message',
      'payload': {
        'session_id': 's_multi',
        'tool': 'antigravity',
        'runtime_session_id': 'rt_multi',
        'message_seq': 1,
        'markdown': '已修改代码并跑完测试。',
      },
    }, msgId: 'm_1');
    sdk.emitCustom({
      'v': 1,
      'kind': 'stream.final',
      'payload': {
        'session_id': 's_multi',
        'tool': 'antigravity',
        'runtime_session_id': 'rt_multi',
        'message_seq': 2,
        'markdown': '全部修复完成，测试全部通过。',
      },
    }, msgId: 'm_2');
    await Future<void>.delayed(Duration.zero);

    expect(sess.running, isFalse);
    expect(
      sess.messages.map((m) => m.text).toList(),
      [
        '请帮我排查并修复',
        '我先读取配置文件，定位到根因了。',
        '已修改代码并跑完测试。',
        '全部修复完成，测试全部通过。',
      ],
    );
    expect(sess.messages.any((m) => m.streaming), isFalse);

    ctrl.dispose();
  });

  test('desktop multi-message session.notify appends each message in order and only refreshes on non-silent tail', () async {
    final (ctrl, sdk, sess) = await _setupSession();

    sdk.emitCustom({
      'v': 1,
      'kind': 'session.notify',
      'payload': {
        'session_id': 's_multi',
        'tool_id': 'antigravity',
        'runtime_session_id': 'rt_multi',
        'running': true,
        'message_seq': 0,
        'silent': true,
        'markdown': '第一步：分析依赖',
      },
    });
    sdk.emitCustom({
      'v': 1,
      'kind': 'session.notify',
      'payload': {
        'session_id': 's_multi',
        'tool_id': 'antigravity',
        'runtime_session_id': 'rt_multi',
        'running': false,
        'message_seq': 1,
        'silent': false,
        'markdown': '第二步：完成构建',
      },
    });
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(
      sess.messages.map((m) => m.text).toList(),
      ['请帮我排查并修复', '第一步：分析依赖', '第二步：完成构建'],
    );
    // Only the non-silent tail triggers session.read
    final readCalls = sdk.sent
        .where((e) => (e['envelope'] as Map<String, dynamic>)['kind'] == 'session.read')
        .toList();
    expect(readCalls.length, 1);

    ctrl.dispose();
  });

  test('session.history with running=false recovers from stale local streaming bubble', () async {
    final (ctrl, sdk, sess) = await _setupSession();

    sdk.emitCustom({
      'v': 1,
      'kind': 'stream.delta',
      'payload': {
        'session_id': 's_multi',
        'tool': 'antigravity',
        'runtime_session_id': 'rt_multi',
        'message_seq': 0,
        'markdown': '正在处理（半截草稿）…',
      },
    });
    await Future<void>.delayed(Duration.zero);
    expect(sess.messages.last.streaming, isTrue);

    // Suppose stream.final was lost; user refreshes and receives authoritative session.history.
    sdk.emitCustom({
      'v': 1,
      'kind': 'session.history',
      'payload': {
        'session_id': 's_multi',
        'tool': 'antigravity',
        'runtime_session_id': 'rt_multi',
        'running': false,
        'messages': [
          {'role': 'user', 'text': '请帮我排查并修复'},
          {'role': 'assistant', 'text': '已定位并修复完成，这是最终完整回复。'},
        ],
      },
    });
    await Future<void>.delayed(Duration.zero);

    expect(sess.running, isFalse);
    expect(sess.messages.any((m) => m.streaming), isFalse);
    expect(
      sess.messages.map((m) => m.text).toList(),
      ['请帮我排查并修复', '已定位并修复完成，这是最终完整回复。'],
    );

    ctrl.dispose();
  });

  test('desktop session.notify does not overwrite unrelated finalized bubble on colliding seq', () async {
    final (ctrl, sdk, sess) = await _setupSession();

    sdk.emitCustom({
      'v': 1,
      'kind': 'session.notify',
      'payload': {
        'session_id': 's_multi',
        'tool_id': 'antigravity',
        'runtime_session_id': 'rt_multi',
        'running': false,
        'message_seq': 110,
        'silent': true,
        'markdown': '第一条推送：预检全通过，开始分发',
      },
    });
    sdk.emitCustom({
      'v': 1,
      'kind': 'session.notify',
      'payload': {
        'session_id': 's_multi',
        'tool_id': 'antigravity',
        'runtime_session_id': 'rt_multi',
        'running': false,
        'message_seq': 110,
        'silent': true,
        'markdown': '第二条推送：B站已发布成功，正在跑最后 4 个平台',
      },
    });
    await Future<void>.delayed(Duration.zero);

    expect(
      sess.messages.map((m) => m.text).toList(),
      [
        '请帮我排查并修复',
        '第一条推送：预检全通过，开始分发',
        '第二条推送：B站已发布成功，正在跑最后 4 个平台',
      ],
    );

    ctrl.dispose();
  });

  test('out-of-order stream.message(seq=0) arriving after stream.delta(seq=1) stays ordered', () async {
    final (ctrl, sdk, sess) = await _setupSession();

    sdk.emitCustom({
      'v': 1,
      'kind': 'stream.delta',
      'payload': {
        'session_id': 's_multi',
        'tool': 'antigravity',
        'runtime_session_id': 'rt_multi',
        'message_seq': 1,
        'markdown': '第二步正在执行…',
      },
    });
    sdk.emitCustom({
      'v': 1,
      'kind': 'stream.message',
      'payload': {
        'session_id': 's_multi',
        'tool': 'antigravity',
        'runtime_session_id': 'rt_multi',
        'message_seq': 0,
        'markdown': '第一步已完成',
      },
    });
    sdk.emitCustom({
      'v': 1,
      'kind': 'stream.final',
      'payload': {
        'session_id': 's_multi',
        'tool': 'antigravity',
        'runtime_session_id': 'rt_multi',
        'message_seq': 1,
        'markdown': '第二步也已完成',
      },
    });
    await Future<void>.delayed(Duration.zero);

    expect(
      sess.messages.map((m) => m.text).toList(),
      ['请帮我排查并修复', '第一步已完成', '第二步也已完成'],
    );
    expect(sess.messages.any((m) => m.streaming), isFalse);

    ctrl.dispose();
  });

  test('stale offline session.notify preserves real updated_at order and suppresses alert', () async {
    final (ctrl, sdk, sess) = await _setupSession();
    final now = DateTime.now().toUtc();
    final recentTime = now.subtract(const Duration(seconds: 10));
    final staleTime = now.subtract(const Duration(hours: 3));

    sess.updatedAtMs = recentTime.millisecondsSinceEpoch;
    sess.updatedAt = '刚刚';
    ctrl.activeSession = null;
    ctrl.isViewingDetail = false;

    final notices = <PocketNotice>[];
    final sub = ctrl.notices.listen(notices.add);
    addTearDown(sub.cancel);

    sdk.emitCustom({
      'v': 1,
      'kind': 'session.notify',
      'payload': {
        'session_id': 'r_cursor_old_1',
        'tool_id': 'cursor',
        'runtime_session_id': 'old_1',
        'title': 'Project analysis',
        'project_name': 'workspace',
        'updated_at': staleTime.toIso8601String(),
        'running': false,
        'silent': false,
        'markdown': '三小时前的历史 Grok Build 回复',
      },
    });
    await Future<void>.delayed(Duration.zero);

    expect(ctrl.sessions.length, 2);
    // Newer session stays on top; stale replayed session is sorted strictly by its real timestamp.
    expect(ctrl.sessions.first.localId, sess.localId);
    final oldSess = ctrl.sessions.last;
    expect(oldSess.runtimeSessionId, 'old_1');
    expect(oldSess.updatedAtMs, staleTime.millisecondsSinceEpoch);
    expect(oldSess.updatedAt, isNot('刚刚'));
    expect(oldSess.unreadCount, 0);
    expect(notices, isEmpty);

    // A genuinely fresh session.notify still sorts to the top and triggers notice.
    final freshTime = now;
    sdk.emitCustom({
      'v': 1,
      'kind': 'session.notify',
      'payload': {
        'session_id': 'r_cursor_fresh_1',
        'tool_id': 'cursor',
        'runtime_session_id': 'fresh_1',
        'title': 'Fresh task',
        'project_name': 'workspace',
        'updated_at': freshTime.toIso8601String(),
        'running': false,
        'silent': false,
        'markdown': '刚刚完成的新回复',
      },
    });
    await Future<void>.delayed(Duration.zero);

    expect(ctrl.sessions.first.runtimeSessionId, 'fresh_1');
    expect(ctrl.sessions.first.updatedAt, '刚刚');
    expect(ctrl.sessions.first.unreadCount, 1);
    expect(notices.length, 1);

    ctrl.dispose();
  });
}
