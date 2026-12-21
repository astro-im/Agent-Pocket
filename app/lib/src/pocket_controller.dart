import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_l10n.dart';
import 'env_config.dart';
import 'im_sdk_ffi.dart';

class PairedMachine {
  final String nodeUid;
  String hostName;
  bool online;
  String os;
  String connectorVersion;
  String connectorCommit;
  String latestCommit;
  bool updateAvailable;
  bool updating;
  String updateStatus;

  PairedMachine({
    required this.nodeUid,
    required this.hostName,
    this.online = true,
    this.os = '',
    this.connectorVersion = '',
    this.connectorCommit = '',
    this.latestCommit = '',
    this.updateAvailable = false,
    this.updating = false,
    this.updateStatus = '',
  });

  Map<String, dynamic> toJson() => {
        'node_uid': nodeUid,
        'host_name': hostName,
      };

  factory PairedMachine.fromJson(Map<String, dynamic> j) => PairedMachine(
        nodeUid: (j['node_uid'] ?? '').toString(),
        hostName: (j['host_name'] ?? j['node_uid'] ?? 'Mac').toString(),
      );
}

class ToolBadge {
  final String id;
  final String name;
  final String state; // ready | needs_setup | not_installed
  final String mode;
  final int sessionCount;
  final String detail;
  final String fixHint;

  ToolBadge({
    required this.id,
    required this.name,
    required this.state,
    required this.mode,
    required this.sessionCount,
    required this.detail,
    required this.fixHint,
  });

  factory ToolBadge.fromJson(Map<String, dynamic> j) => ToolBadge(
        id: (j['id'] ?? '').toString(),
        name: (j['name'] ?? '').toString(),
        state: (j['state'] ?? '').toString(),
        mode: (j['mode'] ?? '').toString(),
        sessionCount: (j['session_count'] as num?)?.toInt() ?? 0,
        detail: (j['detail'] ?? '').toString(),
        fixHint: (j['fix_hint'] ?? '').toString(),
      );
}

class RemoteDirEntry {
  final String name;
  final String path;
  RemoteDirEntry({required this.name, required this.path});
}

class RemoteDirListing {
  final String os;
  final String sep;
  final String home;
  final String path;
  final String parent;
  final List<RemoteDirEntry> dirs;

  RemoteDirListing({
    required this.os,
    required this.sep,
    required this.home,
    required this.path,
    required this.parent,
    required this.dirs,
  });
}

class ProjectItem {
  final String toolId;
  final String id;
  final String name;
  final String path;

  ProjectItem({
    required this.toolId,
    required this.id,
    required this.name,
    required this.path,
  });

  factory ProjectItem.fromJson(Map<String, dynamic> j) => ProjectItem(
        toolId: (j['tool_id'] ?? '').toString(),
        id: (j['id'] ?? '').toString(),
        name: (j['name'] ?? '').toString(),
        path: (j['path'] ?? '').toString(),
      );
}

enum PairState { idle, connecting, timeout, failed }

enum MessageKind { user, assistant, status, cli, error, question, diff }

class ChatEntry {
  final MessageKind kind;
  String text;
  bool streaming;
  final List<String> options;
  final bool canReplyRemotely;
  String? selectedOption;
  final String gitBranch;
  final int changedFiles;
  final DateTime at;

  ChatEntry({
    required this.kind,
    required this.text,
    this.streaming = false,
    this.options = const [],
    this.canReplyRemotely = true,
    this.selectedOption,
    this.gitBranch = '',
    this.changedFiles = 0,
    DateTime? at,
  }) : at = at ?? DateTime.now();
}

class PocketNotice {
  final PocketSession session;
  final String title;
  final String body;
  final bool isQuestion;

  PocketNotice({
    required this.session,
    required this.title,
    required this.body,
    this.isQuestion = false,
  });
}

class PocketSession {
  final String localId;
  String runtimeSessionId;
  final String machineUid;
  final String machineName;
  final String toolId;
  final String projectName;
  final String cwd;
  String title;
  String updatedAt;
  final List<ChatEntry> messages;
  bool running;
  bool loadingHistory;
  int unreadCount;
  String lastPreview;
  bool needsAttention;

  PocketSession({
    required this.localId,
    this.runtimeSessionId = '',
    this.machineUid = '',
    this.machineName = '',
    required this.toolId,
    this.projectName = '',
    required this.cwd,
    required this.title,
    this.updatedAt = '',
    List<ChatEntry>? messages,
    this.running = false,
    this.loadingHistory = false,
    this.unreadCount = 0,
    this.lastPreview = '',
    this.needsAttention = false,
  }) : messages = messages ?? [];

  bool get hasUnansweredQuestion =>
      needsAttention ||
      messages.any((m) => m.kind == MessageKind.question && m.selectedOption == null);
}

class PocketController extends ChangeNotifier {
  static const _appId = EnvConfig.imAppId;
  static const _clientSecret = EnvConfig.imClientSecret;
  static const _navUrl = EnvConfig.imNavUrl;

  final ImSdkFfi _sdk = ImSdkFfi();
  StreamSubscription<CustomMessageEvent>? _sub;
  final StreamController<PocketNotice> _noticeCtrl =
      StreamController<PocketNotice>.broadcast();

  Stream<PocketNotice> get notices => _noticeCtrl.stream;

  String sdkVersion = '';
  String phoneUid = '';
  String accountName = '';
  bool initializing = true;
  bool sdkInitialized = false;
  bool relayReady = false;
  bool busy = false;
  bool syncing = false;
  bool isDarkMode = true;
  bool notifyBannerEnabled = true;
  bool isViewingDetail = false;
  AppLocaleMode localeMode = AppLocaleMode.system;

  AppL10n get l10n => AppL10n.resolve(localeMode, PlatformDispatcher.instance.locale);

  Future<void> setLocaleMode(AppLocaleMode mode) async {
    if (localeMode == mode) return;
    localeMode = mode;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('app_locale_mode', mode.storageKey);
    } catch (_) {}
  }
  String statusBanner = '正在连接 Astro IM 中转层...';
  String lastSyncLabel = '等待同步';
  String authError = '';

  bool get isSignedIn => phoneUid.isNotEmpty;

  int get totalUnread => sessions.fold(0, (sum, s) => sum + s.unreadCount);
  bool get anyMachineUpdateAvailable => machines.any((m) => m.updateAvailable);

  Future<void> triggerConnectorUpdate(String nodeUid) async {
    PairedMachine? target;
    for (final m in machines) {
      if (m.nodeUid == nodeUid) {
        target = m;
        break;
      }
    }
    if (target == null) return;
    if (target.connectorVersion.isEmpty) {
      target.updating = false;
      target.updateStatus =
          '当前电脑运行的是旧版 Connector，暂不支持远程自更新。请点右侧「复制更新命令」在电脑终端执行一次，升级到 v0.2.0 后即可一键远程更新。';
      notifyListeners();
      return;
    }
    target.updating = true;
    target.updateStatus = '已下发更新指令，正在电脑端增量更新（约 3~10 秒）…';
    notifyListeners();
    await _sdk.sendCustom(
      toUid: nodeUid,
      envelope: {
        'v': 1,
        'kind': 'connector.update',
        'id': 'up_${DateTime.now().millisecondsSinceEpoch}',
      },
    );
    Timer(const Duration(seconds: 30), () {
      if (target != null && target.updating) {
        target.updating = false;
        target.updateStatus = '远程更新等待超时，请点「复制更新命令」在电脑终端手动执行。';
        notifyListeners();
      }
    });
  }

  void _applyMachineMeta(String nodeUid, Map<String, dynamic> payload) {
    final host = (payload['host'] ?? '').toString();
    final os = (payload['os'] ?? '').toString();
    final ver = (payload['connector_version'] ?? '').toString();
    final commit = (payload['connector_commit'] ?? '').toString();
    final latest = (payload['latest_commit'] ?? '').toString();
    // If an older connector didn't report connector_version at all, mark update available!
    final hasUpdate = ver.isEmpty ? true : (payload['update_available'] == true);
    for (final m in machines) {
      if (m.nodeUid == nodeUid) {
        if (host.isNotEmpty) m.hostName = host;
        if (os.isNotEmpty) m.os = os;
        m.connectorVersion = ver;
        m.connectorCommit = commit;
        m.latestCommit = latest;
        m.updateAvailable = hasUpdate;
        m.online = true;
      }
    }
  }

  void _notifyNewReply(PocketSession target, String preview, {bool isQuestion = false}) {
    final clean = preview.replaceAll(RegExp(r'\s+'), ' ').trim();
    target.lastPreview = clean.length > 60 ? '${clean.substring(0, 60)}...' : clean;
    target.updatedAt = '刚刚';
    // Move session with fresh activity to top of list
    final idx = sessions.indexOf(target);
    if (idx > 0) {
      sessions.removeAt(idx);
      sessions.insert(0, target);
    }
    final currentlyViewing = isViewingDetail && activeSession?.localId == target.localId;
    if (!currentlyViewing) {
      target.unreadCount += 1;
      HapticFeedback.mediumImpact();
      _noticeCtrl.add(PocketNotice(
        session: target,
        title: isQuestion ? '等待你的选择 · ${target.title}' : '新回复 · ${target.title}',
        body: target.lastPreview.isEmpty ? '收到电脑端新消息' : target.lastPreview,
        isQuestion: isQuestion,
      ));
    } else {
      HapticFeedback.selectionClick();
    }
  }

  void toggleTheme() {
    isDarkMode = !isDarkMode;
    notifyListeners();
  }

  void toggleNotifyBanner() {
    notifyBannerEnabled = !notifyBannerEnabled;
    notifyListeners();
  }

  // Paired computer nodes (supports multi-machine selection & filtering)
  final List<PairedMachine> machines = [];
  String? pairedNodeUid;
  String? pairedHostName;
  String selectedMachineFilter = 'all'; // 'all' or specific nodeUid
  List<ToolBadge> tools = [];
  List<ProjectItem> projects = [];
  final List<PocketSession> sessions = [];
  PocketSession? activeSession;

  String get machineFilterLabel {
    if (selectedMachineFilter == 'all') {
      if (machines.length > 1) return l10n.t('全部电脑 (${machines.length})', 'All computers (${machines.length})');
      return pairedHostName ?? l10n.t('我的电脑', 'My computer');
    }
    for (final m in machines) {
      if (m.nodeUid == selectedMachineFilter) return m.hostName;
    }
    return pairedHostName ?? l10n.t('我的电脑', 'My computer');
  }

  List<PocketSession> get sessionsForSelectedMachine {
    if (selectedMachineFilter == 'all') return sessions;
    return sessions
        .where((s) => s.machineUid.isEmpty || s.machineUid == selectedMachineFilter)
        .toList();
  }

  Future<void> setMachineFilter(String value) async {
    selectedMachineFilter = value;
    if (value != 'all' && value != pairedNodeUid) {
      await selectMachine(value);
      return;
    }
    notifyListeners();
    if (value == 'all') {
      await syncVisibleMachines();
    }
  }

  Future<void> syncVisibleMachines() async {
    if (selectedMachineFilter == 'all' && machines.length > 1) {
      syncing = true;
      notifyListeners();
      for (final m in machines) {
        await _sdk.sendCustom(
          toUid: m.nodeUid,
          envelope: {
            'v': 1,
            'kind': 'node.sync',
            'id': 'sync_${m.nodeUid}_${DateTime.now().millisecondsSinceEpoch}',
          },
        );
      }
      return;
    }
    await syncNode();
  }

  PairedMachine? get activeMachine {
    if (machines.isEmpty) return null;
    for (final m in machines) {
      if (m.nodeUid == pairedNodeUid) return m;
    }
    return machines.first;
  }

  String get _machinesPrefKey => 'paired_machines_$phoneUid';
  String get _activeNodePrefKey => 'paired_node_uid_$phoneUid';

  Future<void> _loadMachinesFromPrefs(SharedPreferences prefs) async {
    machines.clear();
    if (phoneUid.isEmpty) {
      pairedNodeUid = null;
      pairedHostName = null;
      return;
    }
    // Clear legacy global keys so accounts never cross-contaminate.
    await prefs.remove('paired_machines_json');
    await prefs.remove('paired_node_uid');
    await prefs.remove('paired_host_name');

    final raw = prefs.getString(_machinesPrefKey) ?? '';
    if (raw.isNotEmpty) {
      try {
        final list = jsonDecode(raw);
        if (list is List) {
          for (final item in list) {
            if (item is Map<String, dynamic>) {
              final m = PairedMachine.fromJson(item);
              if (m.nodeUid.isNotEmpty) machines.add(m);
            }
          }
        }
      } catch (_) {}
    }
    final activeUid = prefs.getString(_activeNodePrefKey) ?? '';
    if (machines.isNotEmpty) {
      final sel = machines.firstWhere(
        (m) => m.nodeUid == activeUid,
        orElse: () => machines.first,
      );
      pairedNodeUid = sel.nodeUid;
      pairedHostName = sel.hostName;
    } else {
      pairedNodeUid = null;
      pairedHostName = null;
    }
  }

  Future<void> _saveMachinesToPrefs() async {
    if (phoneUid.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _machinesPrefKey,
      jsonEncode(machines.map((m) => m.toJson()).toList()),
    );
    if (pairedNodeUid != null && pairedNodeUid!.isNotEmpty) {
      await prefs.setString(_activeNodePrefKey, pairedNodeUid!);
    } else {
      await prefs.remove(_activeNodePrefKey);
    }
  }

  Future<void> selectMachine(String nodeUid) async {
    final match = machines.where((m) => m.nodeUid == nodeUid);
    if (match.isEmpty) return;
    pairedNodeUid = match.first.nodeUid;
    pairedHostName = match.first.hostName;
    await _saveMachinesToPrefs();
    notifyListeners();
    await syncNode();
  }

  List<ProjectItem> projectsForTool(String toolId) =>
      projects.where((p) => p.toolId == toolId).toList();

  String? _pendingPairUid;
  String? _pendingPairCode;
  Timer? _pairTimer;
  PairState pairState = PairState.idle;
  String pairMessage = '';
  final Set<String> _seenMessageKeys = {};

  bool get isPaired => pairedNodeUid != null && pairedNodeUid!.isNotEmpty;

  Future<void> bootstrap() async {
    busy = true;
    initializing = true;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      localeMode = AppLocaleMode.fromStorage(prefs.getString('app_locale_mode'));
      sdkVersion = _sdk.sdkVersion();
      if (_clientSecret.isEmpty) {
        statusBanner = l10n.t(
          '缺少 IM_CLIENT_SECRET（请通过 --dart-define 传入）',
          'Missing IM_CLIENT_SECRET (pass via --dart-define)',
        );
        initializing = false;
        busy = false;
        notifyListeners();
        return;
      }

      // Fast path: check saved account first so already-signed-in users never see the Login screen.
      final account = prefs.getString('phone_account') ?? '';
      final password = prefs.getString('phone_password') ?? '';
      final savedUid = prefs.getString('phone_uid') ?? '';
      if (account.isNotEmpty && password.isNotEmpty && savedUid.isNotEmpty) {
        accountName = account;
        phoneUid = savedUid;
        await _loadMachinesFromPrefs(prefs);
        initializing = false;
        syncing = isPaired;
        statusBanner = '正在重连 Astro IM…';
        notifyListeners();
      }

      final docs = await getApplicationDocumentsDirectory();
      final storageDir = '${docs.path}/agent_pocket_sdk';
      await Directory(storageDir).create(recursive: true);

      await _sdk.initialize(
        storageDir: storageDir,
        appId: _appId,
        clientSecret: _clientSecret,
        navUrl: _navUrl,
      );
      sdkInitialized = true;
      _sub = _sdk.customMessages.listen(_onIncomingCustom);

      if (account.isNotEmpty && password.isNotEmpty) {
        await _completeSignIn(account, password, createIfMissing: true);
      } else {
        relayReady = false;
        statusBanner = '请登录或注册 Astro IM 账号';
      }
    } catch (e) {
      statusBanner = '中转连接失败: $e';
    } finally {
      initializing = false;
      busy = false;
      notifyListeners();
    }
  }

  Future<void> _completeSignIn(
    String account,
    String password, {
    bool createIfMissing = false,
  }) async {
    // Match Astro im-flutter PersistentSession.signIn: always ensure transport is connected first.
    await _sdk.connect();
    try {
      phoneUid = await _sdk.signIn(account, password);
    } catch (_) {
      if (!createIfMissing) rethrow;
      await _sdk.createUser(account, password, account);
      phoneUid = await _sdk.signIn(account, password);
    }
    await _sdk.allowEveryoneMessages();
    accountName = account;
    authError = '';
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('phone_account', account);
    await prefs.setString('phone_password', password);
    await prefs.setString('phone_uid', phoneUid);
    await _loadMachinesFromPrefs(prefs);
    relayReady = true;
    statusBanner = isPaired
        ? '已在线 · 已绑定 ${pairedHostName ?? pairedNodeUid}'
        : '已在线（$phoneUid）· 请连接电脑';
    if (isPaired) {
      unawaited(syncNode());
    }
  }

  Future<void> signInWithAccount(String account, String password) async {
    final acc = account.trim();
    if (acc.isEmpty || password.isEmpty) {
      authError = '请输入账号和密码';
      notifyListeners();
      return;
    }
    busy = true;
    authError = '';
    notifyListeners();
    try {
      await _completeSignIn(acc, password, createIfMissing: false);
    } catch (e) {
      authError = '登录失败：$e';
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<void> registerWithAccount(String account, String password) async {
    final acc = account.trim();
    if (acc.length < 3 || password.length < 6) {
      authError = '账号至少 3 位，密码至少 6 位';
      notifyListeners();
      return;
    }
    busy = true;
    authError = '';
    notifyListeners();
    try {
      await _sdk.connect();
      await _sdk.createUser(acc, password, acc);
      await _completeSignIn(acc, password, createIfMissing: false);
    } catch (e) {
      authError = '注册失败：$e';
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<void> signOut() async {
    try {
      await _sdk.logout();
      await _sdk.disconnect();
    } catch (_) {}
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('phone_account');
    await prefs.remove('phone_password');
    await prefs.remove('phone_uid');
    phoneUid = '';
    accountName = '';
    relayReady = false;
    machines.clear();
    pairedNodeUid = null;
    pairedHostName = null;
    tools = [];
    projects = [];
    sessions.clear();
    activeSession = null;
    authError = '';
    statusBanner = '已退出登录';
    notifyListeners();
  }

  void cancelPairing() {
    _pairTimer?.cancel();
    _pairTimer = null;
    _pendingPairUid = null;
    _pendingPairCode = null;
    busy = false;
    pairState = PairState.idle;
    pairMessage = '';
    statusBanner = '已取消连接，可重新输入配对码';
    notifyListeners();
  }

  void _armPairTimeout(String uid, {int seconds = 15}) {
    _pairTimer?.cancel();
    _pairTimer = Timer(Duration(seconds: seconds), () {
      if (pairState != PairState.connecting) return;
      _pendingPairUid = null;
      _pendingPairCode = null;
      busy = false;
      pairState = PairState.timeout;
      pairMessage = '连接超时（电脑 $uid 未响应）。请确认电脑已启动 agent-pocket up，且配对码未过期后重试。';
      statusBanner = pairMessage;
      notifyListeners();
    });
  }

  Future<void> pairWithCode(String rawInput) async {
    final trimmed = rawInput.trim().toUpperCase();
    final idx = trimmed.indexOf('-');
    if (idx <= 0 || idx >= trimmed.length - 1) {
      pairState = PairState.failed;
      pairMessage = '配对码格式应为 {电脑ID}-{6位码}，例如 WU2XSR4A-R4BG5N';
      statusBanner = pairMessage;
      notifyListeners();
      return;
    }
    final uid = trimmed.substring(0, idx);
    final code = trimmed.substring(idx + 1);
    _pendingPairUid = uid;
    _pendingPairCode = code;
    busy = true;
    pairState = PairState.connecting;
    pairMessage = '正在向 $uid 发送配对握手，等待电脑响应…';
    statusBanner = pairMessage;
    _armPairTimeout(uid, seconds: 15);
    notifyListeners();

    try {
      await _sdk.sendCustom(
        toUid: uid,
        envelope: {
          'v': 1,
          'kind': 'pair.hello',
          'id': 'hello_${DateTime.now().millisecondsSinceEpoch}',
          'code': code,
        },
      );
    } catch (e) {
      _pairTimer?.cancel();
      _pendingPairUid = null;
      _pendingPairCode = null;
      busy = false;
      pairState = PairState.failed;
      pairMessage = '配对发送失败: $e';
      statusBanner = pairMessage;
      notifyListeners();
    }
  }

  final Map<String, Completer<RemoteDirListing>> _fsPending = {};

  Future<RemoteDirListing> listRemoteDir({
    String path = '',
    String? machineUid,
    bool createDir = false,
  }) async {
    final targetUid =
        (machineUid != null && machineUid.isNotEmpty) ? machineUid : pairedNodeUid;
    if (targetUid == null || targetUid.isEmpty) {
      throw StateError('未连接电脑');
    }
    final reqId = 'fs_${DateTime.now().millisecondsSinceEpoch}';
    final completer = Completer<RemoteDirListing>();
    _fsPending[reqId] = completer;
    await _sdk.sendCustom(
      toUid: targetUid,
      envelope: {
        'v': 1,
        'kind': createDir ? 'fs.mkdir' : 'fs.list',
        'id': reqId,
        'path': path,
      },
    );
    try {
      return await completer.future.timeout(const Duration(seconds: 10));
    } finally {
      _fsPending.remove(reqId);
    }
  }

  Future<void> syncNode() async {
    if (!isPaired) return;
    syncing = true;
    notifyListeners();
    await _sdk.sendCustom(
      toUid: pairedNodeUid!,
      envelope: {
        'v': 1,
        'kind': 'node.sync',
        'id': 'sync_${DateTime.now().millisecondsSinceEpoch}',
      },
    );
  }

  Future<void> openSession(PocketSession sess) async {
    activeSession = sess;
    sess.unreadCount = 0;
    if (sess.messages.isEmpty && sess.runtimeSessionId.isNotEmpty && isPaired) {
      sess.loadingHistory = true;
      notifyListeners();
      await _sdk.sendCustom(
        toUid: pairedNodeUid!,
        envelope: {
          'v': 1,
          'kind': 'session.read',
          'id': 'read_${DateTime.now().millisecondsSinceEpoch}',
          'session_id': sess.localId,
          'tool': sess.toolId,
          'runtime_session_id': sess.runtimeSessionId,
        },
      );
    } else {
      notifyListeners();
    }
  }

  PocketSession? _findSessionExact(Map<String, dynamic> payload) {
    final sid = (payload['session_id'] ?? '').toString();
    final rsid = (payload['runtime_session_id'] ?? '').toString();
    if (sid.isNotEmpty) {
      for (final s in sessions) {
        if (s.localId == sid) return s;
      }
    }
    if (rsid.isNotEmpty) {
      for (final s in sessions) {
        if (s.runtimeSessionId == rsid) return s;
      }
    }
    return null;
  }

  PocketSession? _findSession(Map<String, dynamic> payload) {
    return _findSessionExact(payload) ?? activeSession;
  }

  Future<PocketSession?> createSession({
    required String toolId,
    required String cwd,
    required String prompt,
    String projectId = '',
    String? machineUid,
  }) async {
    final targetNodeUid = (machineUid != null && machineUid.isNotEmpty) ? machineUid : pairedNodeUid;
    if (targetNodeUid == null || targetNodeUid.isEmpty) return null;
    if (targetNodeUid != pairedNodeUid) {
      await selectMachine(targetNodeUid);
    }
    final projName = cwd.isNotEmpty
        ? cwd.split(RegExp(r'[/\\]')).where((e) => e.isNotEmpty).last
        : toolId;
    final hostLabel = machines
        .where((m) => m.nodeUid == targetNodeUid)
        .map((m) => m.hostName)
        .firstOrNull ?? (pairedHostName ?? targetNodeUid);
    final sess = PocketSession(
      localId: 's_${DateTime.now().millisecondsSinceEpoch}',
      machineUid: targetNodeUid,
      machineName: hostLabel,
      toolId: toolId,
      projectName: projName,
      cwd: cwd,
      title: prompt.length > 24 ? '${prompt.substring(0, 24)}...' : prompt,
      updatedAt: '刚刚',
      messages: [ChatEntry(kind: MessageKind.user, text: prompt)],
      running: true,
    );
    sessions.insert(0, sess);
    activeSession = sess;
    notifyListeners();

    await _sdk.sendCustom(
      toUid: targetNodeUid,
      envelope: {
        'v': 1,
        'kind': 'session.create',
        'id': 'create_${DateTime.now().millisecondsSinceEpoch}',
        'session_id': sess.localId,
        'tool': toolId,
        'project_id': projectId,
        'cwd': cwd,
        'prompt': prompt,
      },
    );
    return sess;
  }

  Future<void> replyToQuestion(ChatEntry entry, String option) async {
    final sess = activeSession;
    if (!isPaired || sess == null || entry.selectedOption != null) return;
    entry.selectedOption = option;
    sess.needsAttention = false;
    notifyListeners();
    final prompt = entry.canReplyRemotely
        ? option
        : '针对问题「${entry.text}」，我的选择是：$option。请直接按此选择继续执行后续步骤。';
    await sendInActiveSession(prompt);
  }

  Future<void> sendInActiveSession(String text) async {
    final sess = activeSession;
    if (!isPaired || sess == null || text.trim().isEmpty) return;
    final clean = text.trim();

    if (clean.startsWith('/run ')) {
      final cmd = clean.substring(5).trim();
      sess.messages.add(ChatEntry(kind: MessageKind.cli, text: '\$ $cmd'));
      sess.running = true;
      notifyListeners();
      await _sdk.sendCustom(
        toUid: pairedNodeUid!,
        envelope: {
          'v': 1,
          'kind': 'cli.exec',
          'id': 'cli_${DateTime.now().millisecondsSinceEpoch}',
          'session_id': sess.localId,
          'cwd': sess.cwd,
          'cmd': cmd,
        },
      );
      return;
    }

    sess.messages.add(ChatEntry(kind: MessageKind.user, text: clean));
    sess.running = true;
    notifyListeners();

    if (sess.runtimeSessionId.isEmpty) {
      await _sdk.sendCustom(
        toUid: pairedNodeUid!,
        envelope: {
          'v': 1,
          'kind': 'session.create',
          'id': 'create_${DateTime.now().millisecondsSinceEpoch}',
          'session_id': sess.localId,
          'tool': sess.toolId,
          'cwd': sess.cwd,
          'prompt': clean,
        },
      );
    } else {
      await _sdk.sendCustom(
        toUid: pairedNodeUid!,
        envelope: {
          'v': 1,
          'kind': 'task.submit',
          'id': 'submit_${DateTime.now().millisecondsSinceEpoch}',
          'session_id': sess.localId,
          'tool': sess.toolId,
          'runtime_session_id': sess.runtimeSessionId,
          'cwd': sess.cwd,
          'prompt': clean,
        },
      );
    }
  }

  Future<void> renameSession(PocketSession sess, String newTitle) async {
    final clean = newTitle.trim();
    if (clean.isEmpty) return;
    sess.title = clean;
    notifyListeners();
    if (!isPaired || sess.runtimeSessionId.isEmpty) return;
    await _sdk.sendCustom(
      toUid: pairedNodeUid!,
      envelope: {
        'v': 1,
        'kind': 'session.update',
        'id': 'upd_${DateTime.now().millisecondsSinceEpoch}',
        'session_id': sess.localId,
        'tool': sess.toolId,
        'runtime_session_id': sess.runtimeSessionId,
        'title': clean,
      },
    );
  }

  Future<void> deleteSession(PocketSession sess) async {
    sessions.remove(sess);
    if (activeSession?.localId == sess.localId) {
      activeSession = null;
    }
    notifyListeners();
    if (!isPaired || sess.runtimeSessionId.isEmpty) return;
    await _sdk.sendCustom(
      toUid: pairedNodeUid!,
      envelope: {
        'v': 1,
        'kind': 'session.delete',
        'id': 'del_${DateTime.now().millisecondsSinceEpoch}',
        'session_id': sess.localId,
        'tool': sess.toolId,
        'runtime_session_id': sess.runtimeSessionId,
      },
    );
  }

  Future<void> revokePairedComputer([String? targetUid]) async {
    final uid = targetUid ?? pairedNodeUid;
    if (uid == null || uid.isEmpty) return;
    try {
      await _sdk.sendCustom(
        toUid: uid,
        envelope: {
          'v': 1,
          'kind': 'pair.revoke',
          'id': 'revoke_${DateTime.now().millisecondsSinceEpoch}',
        },
      );
    } catch (_) {}
    machines.removeWhere((m) => m.nodeUid == uid);
    if (machines.isNotEmpty) {
      pairedNodeUid = machines.first.nodeUid;
      pairedHostName = machines.first.hostName;
    } else {
      pairedNodeUid = null;
      pairedHostName = null;
      tools = [];
      projects = [];
      sessions.clear();
      activeSession = null;
    }
    await _saveMachinesToPrefs();
    statusBanner = '已移除电脑并下发停机指令';
    notifyListeners();
  }

  void _onIncomingCustom(CustomMessageEvent ev) async {
    if (ev.senderUserId == phoneUid) return;
    final dedupKey = ev.messageId.isNotEmpty
        ? ev.messageId
        : (ev.serverSeq > 0 ? '${ev.senderUserId}:${ev.serverSeq}' : '');
    if (dedupKey.isNotEmpty) {
      if (_seenMessageKeys.contains(dedupKey)) return;
      if (_seenMessageKeys.length > 2048) _seenMessageKeys.clear();
      _seenMessageKeys.add(dedupKey);
    }
    Map<String, dynamic> data;
    try {
      data = jsonDecode(ev.customData) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    final kind = (data['kind'] ?? '').toString();
    final payload = (data['payload'] is Map<String, dynamic>)
        ? data['payload'] as Map<String, dynamic>
        : <String, dynamic>{};

    if (kind == 'pair.meta' && ev.senderUserId == _pendingPairUid) {
      pairedHostName = (payload['host'] ?? ev.senderUserId).toString();
      pairMessage = '校验通过（$pairedHostName），正在确认绑定…';
      statusBanner = pairMessage;
      _armPairTimeout(_pendingPairUid!, seconds: 12);
      notifyListeners();
      await _sdk.sendCustom(
        toUid: _pendingPairUid!,
        envelope: {
          'v': 1,
          'kind': 'pair.confirm',
          'id': 'confirm_${DateTime.now().millisecondsSinceEpoch}',
          'code': _pendingPairCode ?? '',
          'owner_pub': 'ed25519_flutter_sim',
        },
      );
      return;
    }

    if (kind == 'pair.ack' && ev.senderUserId == _pendingPairUid) {
      _pairTimer?.cancel();
      _pairTimer = null;
      _pendingPairUid = null;
      _pendingPairCode = null;
      pairState = PairState.idle;
      pairMessage = '';
      final host = (payload['host'] ?? ev.senderUserId).toString();
      final existing = machines.where((m) => m.nodeUid == ev.senderUserId);
      if (existing.isNotEmpty) {
        existing.first.hostName = host;
        existing.first.online = true;
      } else {
        machines.add(PairedMachine(nodeUid: ev.senderUserId, hostName: host, online: true));
      }
      _applyMachineMeta(ev.senderUserId, payload);
      pairedNodeUid = ev.senderUserId;
      pairedHostName = host;
      _parseTools(payload['tools']);
      _parseProjects(payload['projects']);
      _mergeRemoteSessions(payload['sessions'], ev.senderUserId, host);
      await _saveMachinesToPrefs();
      busy = false;
      syncing = false;
      lastSyncLabel = '刚同步';
      statusBanner = '已连接 $pairedHostName';
      notifyListeners();
      return;
    }

    if (kind == 'node.sync' &&
        (ev.senderUserId == pairedNodeUid ||
            machines.any((m) => m.nodeUid == ev.senderUserId))) {
      final host = (payload['host'] ?? pairedHostName ?? ev.senderUserId).toString();
      _applyMachineMeta(ev.senderUserId, payload);
      if (ev.senderUserId == pairedNodeUid) {
        pairedHostName = host;
        _parseTools(payload['tools']);
        _parseProjects(payload['projects']);
      }
      _mergeRemoteSessions(payload['sessions'], ev.senderUserId, host);
      syncing = false;
      lastSyncLabel = '刚同步';
      statusBanner = '已在线 · $host';
      notifyListeners();
      return;
    }

    if (kind == 'session.history' && ev.senderUserId == pairedNodeUid) {
      final target = _findSession(payload);
      final rawMsgs = payload['messages'];
      if (target != null) {
        target.loadingHistory = false;
        if (rawMsgs is List && target.messages.isEmpty) {
          for (final item in rawMsgs) {
            if (item is Map<String, dynamic>) {
              final role = (item['role'] ?? '').toString();
              final text = (item['text'] ?? '').toString();
              if (text.trim().isEmpty) continue;
              target.messages.add(ChatEntry(
                kind: role == 'user' ? MessageKind.user : MessageKind.assistant,
                text: text,
              ));
            }
          }
        }
        notifyListeners();
      }
      return;
    }

    if (kind == 'task.ack' && ev.senderUserId == pairedNodeUid) {
      final target = _findSession(payload);
      final sid = (payload['runtime_session_id'] ?? '').toString();
      final mode = (payload['mode'] ?? '').toString();
      if (target != null) {
        if (sid.isNotEmpty) target.runtimeSessionId = sid;
        target.running = true;
        target.messages.add(ChatEntry(
          kind: MessageKind.status,
          text: '已受理（$mode · 等待电脑 Agent 回复中...）',
        ));
        notifyListeners();
      }
      return;
    }

    if (kind == 'stream.delta' && ev.senderUserId == pairedNodeUid) {
      final target = _findSession(payload);
      final md = (payload['markdown'] ?? '').toString();
      final sid = (payload['runtime_session_id'] ?? '').toString();
      if (target != null && md.isNotEmpty) {
        if (sid.isNotEmpty) target.runtimeSessionId = sid;
        ChatEntry? streamingEntry;
        for (int i = target.messages.length - 1; i >= 0; --i) {
          if (target.messages[i].streaming) {
            streamingEntry = target.messages[i];
            break;
          }
        }
        if (streamingEntry != null) {
          streamingEntry.text = md;
        } else {
          target.messages.add(ChatEntry(
            kind: MessageKind.assistant,
            text: md,
            streaming: true,
          ));
        }
        notifyListeners();
      }
      return;
    }

    if (kind == 'stream.final' && ev.senderUserId == pairedNodeUid) {
      final target = _findSession(payload);
      final md = (payload['markdown'] ?? '').toString();
      final sid = (payload['runtime_session_id'] ?? '').toString();
      if (target != null) {
        if (sid.isNotEmpty) target.runtimeSessionId = sid;
        target.running = false;
        ChatEntry? streamingEntry;
        for (int i = target.messages.length - 1; i >= 0; --i) {
          if (target.messages[i].streaming) {
            streamingEntry = target.messages[i];
            break;
          }
        }
        if (streamingEntry != null) {
          streamingEntry.text = md;
          streamingEntry.streaming = false;
        } else {
          // Avoid duplicate assistant bubble if identical text was just appended
          ChatEntry? lastAssistant;
          for (int i = target.messages.length - 1; i >= 0; --i) {
            if (target.messages[i].kind == MessageKind.assistant) {
              lastAssistant = target.messages[i];
              break;
            }
          }
          if (lastAssistant == null || lastAssistant.text != md) {
            target.messages.add(ChatEntry(kind: MessageKind.assistant, text: md));
          }
        }
        final gd = payload['git_diff'];
        if (gd is Map<String, dynamic> && gd['has_changes'] == true) {
          final stat = (gd['stat'] ?? '').toString();
          final branch = (gd['branch'] ?? '').toString();
          final count = (gd['changed_files'] as num?)?.toInt() ?? 0;
          if (stat.isNotEmpty) {
            target.messages.add(ChatEntry(
              kind: MessageKind.diff,
              text: stat,
              gitBranch: branch,
              changedFiles: count,
            ));
          }
        }
        _notifyNewReply(target, md);
        notifyListeners();
      }
      return;
    }

    if (kind == 'session.notify' && ev.senderUserId == pairedNodeUid) {
      final tool = (payload['tool_id'] ?? payload['tool'] ?? '').toString();
      final rsid = (payload['runtime_session_id'] ?? '').toString();
      final md = (payload['markdown'] ?? '').toString();
      if (tool.isNotEmpty && rsid.isNotEmpty) {
        var target = _findSessionExact(payload);
        if (target == null) {
          final title = (payload['title'] ?? rsid).toString();
          final pName = (payload['project_name'] ?? tool).toString();
          final pPath = (payload['project_path'] ?? '').toString();
          target = PocketSession(
            localId: 'r_${tool}_$rsid',
            runtimeSessionId: rsid,
            toolId: tool,
            projectName: pName.isNotEmpty ? pName : tool,
            cwd: pPath,
            title: title,
            updatedAt: '刚刚',
          );
          sessions.insert(0, target);
        }
        target.running = false;
        if (md.isNotEmpty && target.messages.isNotEmpty) {
          ChatEntry? lastAssistant;
          for (int i = target.messages.length - 1; i >= 0; --i) {
            if (target.messages[i].kind == MessageKind.assistant) {
              lastAssistant = target.messages[i];
              break;
            }
          }
          if (lastAssistant == null || lastAssistant.text != md) {
            target.messages.add(ChatEntry(kind: MessageKind.assistant, text: md));
          }
        }
        _notifyNewReply(target, md.isEmpty ? '电脑端会话有新进展' : md);
        notifyListeners();
      }
      return;
    }

    if (kind == 'question.request' && ev.senderUserId == pairedNodeUid) {
      var target = _findSessionExact(payload) ?? _findSession(payload);
      if (target == null) {
        final tool = (payload['tool'] ?? 'antigravity').toString();
        final rsid = (payload['runtime_session_id'] ?? '').toString();
        if (rsid.isNotEmpty) {
          target = PocketSession(
            localId: 'r_${tool}_$rsid',
            runtimeSessionId: rsid,
            toolId: tool,
            projectName: (payload['project_name'] ?? tool).toString(),
            cwd: (payload['project_path'] ?? '').toString(),
            title: (payload['title'] ?? rsid).toString(),
            updatedAt: '刚刚',
          );
          sessions.insert(0, target);
        }
      }
      final canReply = payload['can_reply_remotely'] != false;
      final dataObj = payload['data'];
      if (target != null && dataObj is Map<String, dynamic>) {
        target.running = false;
        target.loadingHistory = false;
        target.needsAttention = true;
        final qs = dataObj['questions'];
        if (qs is List && qs.isNotEmpty) {
          String firstQ = '';
          bool addedAny = false;
          for (final item in qs) {
            if (item is Map<String, dynamic>) {
              final qText = (item['question'] ?? '请选择一项').toString();
              if (firstQ.isEmpty) firstQ = qText;
              final opts = (item['options'] is List)
                  ? (item['options'] as List).map((e) => e.toString()).toList()
                  : <String>[];
              final dup = target.messages.any(
                (m) => m.kind == MessageKind.question && m.text == qText,
              );
              if (!dup) {
                addedAny = true;
                target.messages.add(ChatEntry(
                  kind: MessageKind.question,
                  text: qText,
                  options: opts,
                  canReplyRemotely: canReply,
                ));
              }
            }
          }
          if (addedAny) {
            _notifyNewReply(target, firstQ, isQuestion: true);
          }
          notifyListeners();
        }
      }
      return;
    }

    if (kind == 'cli.event' && ev.senderUserId == pairedNodeUid) {
      final target = _findSession(payload);
      final code = payload['exit_code'];
      final out = (payload['output'] ?? '').toString();
      if (target != null) {
        target.running = false;
        target.messages.add(ChatEntry(
          kind: MessageKind.cli,
          text: 'exit=$code\n$out',
        ));
        _notifyNewReply(target, '命令执行完成 (exit=$code)');
        notifyListeners();
      }
      return;
    }

    if (kind == 'session.updated' && ev.senderUserId == pairedNodeUid) {
      final target = _findSession(payload);
      final newTitle = (payload['title'] ?? '').toString();
      if (target != null && newTitle.isNotEmpty) {
        target.title = newTitle;
        notifyListeners();
      }
      return;
    }

    if (kind == 'connector.updated') {
      final ok = payload['ok'] == true;
      final msg = (payload['message'] ?? (ok ? '更新完成' : '更新失败')).toString();
      for (final m in machines) {
        if (m.nodeUid == ev.senderUserId) {
          m.updating = false;
          m.updateStatus = msg;
          if (ok) m.updateAvailable = false;
        }
      }
      statusBanner = msg;
      notifyListeners();
      return;
    }

    if (kind == 'fs.entries') {
      final reqId = (payload['req_id'] ?? '').toString();
      final dirsRaw = payload['dirs'];
      final dirs = <RemoteDirEntry>[];
      if (dirsRaw is List) {
        for (final item in dirsRaw) {
          if (item is Map<String, dynamic>) {
            final name = (item['name'] ?? '').toString();
            final path = (item['path'] ?? '').toString();
            if (name.isNotEmpty && path.isNotEmpty) {
              dirs.add(RemoteDirEntry(name: name, path: path));
            }
          }
        }
      }
      final listing = RemoteDirListing(
        os: (payload['os'] ?? 'macos').toString(),
        sep: (payload['sep'] ?? '/').toString(),
        home: (payload['home'] ?? '').toString(),
        path: (payload['path'] ?? '').toString(),
        parent: (payload['parent'] ?? '').toString(),
        dirs: dirs,
      );
      final waiter = _fsPending.remove(reqId);
      if (waiter != null && !waiter.isCompleted) {
        waiter.complete(listing);
      } else if (_fsPending.isNotEmpty) {
        final firstKey = _fsPending.keys.first;
        final w = _fsPending.remove(firstKey);
        if (w != null && !w.isCompleted) w.complete(listing);
      }
      return;
    }

    if (kind == 'session.deleted' && ev.senderUserId == pairedNodeUid) {
      final sid = (payload['session_id'] ?? '').toString();
      final rsid = (payload['runtime_session_id'] ?? '').toString();
      sessions.removeWhere(
        (s) => (sid.isNotEmpty && s.localId == sid) || (rsid.isNotEmpty && s.runtimeSessionId == rsid),
      );
      notifyListeners();
      return;
    }

    if (kind == 'error') {
      final target = _findSession(payload);
      final code = (payload['code'] ?? '').toString();
      final msg = (payload['message'] ?? payload['code'] ?? '未知错误').toString();
      final hint = (payload['fix_hint'] ?? '').toString();
      busy = false;
      syncing = false;
      if (pairState == PairState.connecting ||
          code == 'PAIR_CODE_INVALID' ||
          code == 'ALREADY_PAIRED') {
        _pairTimer?.cancel();
        _pendingPairUid = null;
        _pendingPairCode = null;
        pairState = PairState.failed;
        if (code == 'PAIR_CODE_INVALID') {
          final rotated = payload['rotated'] == true;
          pairMessage = rotated
              ? '配对码错误或已过期，电脑端已自动换新码，请重新查看后输入。'
              : '配对码错误或已过期，请核对电脑端显示的 6 位配对码后重试。';
        } else if (code == 'ALREADY_PAIRED') {
          pairMessage = '该电脑已绑定其他账号。请在电脑终端执行 agent-pocket unpair 后重新连接。';
        } else {
          pairMessage = hint.isEmpty ? msg : '$msg（$hint）';
        }
        statusBanner = pairMessage;
      } else if (code == 'AUTH_REQUIRED' || code == 'TOOL_NOT_READY') {
        statusBanner = hint.isEmpty ? '需要先完成工具授权：$msg' : '$msg\n👉 $hint';
      } else {
        statusBanner = hint.isEmpty ? '错误: $msg' : '错误: $msg（$hint）';
      }
      if (code == 'UNAUTHORIZED_OWNER') {
        lastSyncLabel = '无权访问（需重新配对）';
      }
      if (target != null) {
        target.running = false;
        target.loadingHistory = false;
        target.messages.add(ChatEntry(kind: MessageKind.error, text: statusBanner));
      }
      notifyListeners();
    }
  }

  void _parseTools(dynamic raw) {
    if (raw is List) {
      tools = raw
          .whereType<Map<String, dynamic>>()
          .map(ToolBadge.fromJson)
          .toList();
    }
  }

  void _parseProjects(dynamic raw) {
    if (raw is List) {
      projects = raw
          .whereType<Map<String, dynamic>>()
          .map(ProjectItem.fromJson)
          .toList();
    }
  }

  void _mergeRemoteSessions(dynamic raw, [String machineUid = '', String machineName = '']) {
    if (raw is! List) return;
    final existingRuntimeIds = sessions
        .where((s) => s.runtimeSessionId.isNotEmpty)
        .map((s) => '${s.machineUid}:${s.toolId}:${s.runtimeSessionId}')
        .toSet();
    final effUid = machineUid.isNotEmpty ? machineUid : (pairedNodeUid ?? '');
    final effName = machineName.isNotEmpty ? machineName : (pairedHostName ?? effUid);
    for (final item in raw) {
      if (item is! Map<String, dynamic>) continue;
      final tool = (item['tool_id'] ?? '').toString();
      final rsid = (item['runtime_session_id'] ?? '').toString();
      if (tool.isEmpty || rsid.isEmpty) continue;
      final key = '$effUid:$tool:$rsid';
      if (existingRuntimeIds.contains(key)) continue;
      existingRuntimeIds.add(key);
      final title = (item['title'] ?? rsid).toString();
      final pName = (item['project_name'] ?? '').toString();
      final pPath = (item['project_path'] ?? '').toString();
      final updated = (item['updated_at'] ?? '').toString();
      final status = (item['status'] ?? '').toString();
      sessions.add(PocketSession(
        localId: 'r_${tool}_$rsid',
        runtimeSessionId: rsid,
        machineUid: effUid,
        machineName: effName,
        toolId: tool,
        projectName: pName.isNotEmpty ? pName : tool,
        cwd: pPath,
        title: title,
        updatedAt: _shortTime(updated),
        running: status == 'RUN_STATE_RUNNING',
      ));
    }
  }

  String _shortTime(String iso) {
    final trimmed = iso.trim();
    if (trimmed.isEmpty) return '';
    final parsed = DateTime.tryParse(trimmed);
    if (parsed != null) {
      final local = parsed.toLocal();
      String two(int n) => n < 10 ? '0$n' : '$n';
      return '${two(local.month)}-${two(local.day)} ${two(local.hour)}:${two(local.minute)}';
    }
    if (trimmed.length >= 16) {
      return '${trimmed.substring(5, 10)} ${trimmed.substring(11, 16)}';
    }
    return trimmed;
  }

  @override
  void dispose() {
    _pairTimer?.cancel();
    _sub?.cancel();
    _noticeCtrl.close();
    _sdk.dispose();
    super.dispose();
  }
}
