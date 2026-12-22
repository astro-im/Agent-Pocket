import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_l10n.dart';
import 'completion_feedback.dart';
import 'env_config.dart';
import 'im_sdk_ffi.dart';

enum AppThemeMode {
  system,
  light,
  dark;

  String get storageKey => name;

  static AppThemeMode fromStorage(String? raw) {
    switch (raw) {
      case 'light':
        return AppThemeMode.light;
      case 'dark':
        return AppThemeMode.dark;
      case 'system':
        return AppThemeMode.system;
      default:
        return AppThemeMode.system;
    }
  }
}

class PairedMachine {
  final String nodeUid;
  String hostName;
  String conversationId;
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
    this.conversationId = '',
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
        if (conversationId.isNotEmpty) 'conversation_id': conversationId,
      };

  factory PairedMachine.fromJson(Map<String, dynamic> j) => PairedMachine(
        nodeUid: (j['node_uid'] ?? '').toString(),
        hostName: (j['host_name'] ?? j['node_uid'] ?? 'Mac').toString(),
        conversationId: (j['conversation_id'] ?? '').toString(),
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

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'state': state,
        'mode': mode,
        'session_count': sessionCount,
        'detail': detail,
        'fix_hint': fixHint,
      };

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

  Map<String, dynamic> toJson() => {
        'tool_id': toolId,
        'id': id,
        'name': name,
        'path': path,
      };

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
  /// IM server message ID (for recall / delete / edit / resend).
  String messageId;
  /// Client-generated envelope/message ID (for cancelSend / correlation).
  String clientNonce;
  /// Matches IM SDK status: 0 queued, 1 sending, 2 sent, 3 failed, 4 cancelled, 5 delivered, 6 read.
  int status;
  bool recalled;
  bool edited;

  ChatEntry({
    required this.kind,
    required this.text,
    this.streaming = false,
    this.options = const [],
    this.canReplyRemotely = true,
    this.selectedOption,
    this.gitBranch = '',
    this.changedFiles = 0,
    this.messageId = '',
    this.clientNonce = '',
    this.status = 2,
    this.recalled = false,
    this.edited = false,
    DateTime? at,
  }) : at = at ?? DateTime.now();

  Map<String, dynamic> toJson() => {
        'kind': kind.name,
        'text': text,
        if (options.isNotEmpty) 'options': options,
        if (!canReplyRemotely) 'can_reply_remotely': false,
        if (selectedOption != null) 'selected_option': selectedOption,
        if (gitBranch.isNotEmpty) 'git_branch': gitBranch,
        if (changedFiles != 0) 'changed_files': changedFiles,
        if (messageId.isNotEmpty) 'message_id': messageId,
        if (clientNonce.isNotEmpty) 'client_nonce': clientNonce,
        if (status != 2) 'status': status,
        if (recalled) 'recalled': true,
        if (edited) 'edited': true,
        'at_ms': at.millisecondsSinceEpoch,
      };

  factory ChatEntry.fromJson(Map<String, dynamic> j) {
    final kindRaw = (j['kind'] ?? 'assistant').toString();
    final kind = MessageKind.values.firstWhere(
      (k) => k.name == kindRaw,
      orElse: () => MessageKind.assistant,
    );
    final opts = (j['options'] is List)
        ? (j['options'] as List).map((e) => e.toString()).toList()
        : const <String>[];
    final atMs = (j['at_ms'] as num?)?.toInt();
    return ChatEntry(
      kind: kind,
      text: (j['text'] ?? '').toString(),
      streaming: false,
      options: opts,
      canReplyRemotely: j['can_reply_remotely'] != false,
      selectedOption: j['selected_option']?.toString(),
      gitBranch: (j['git_branch'] ?? '').toString(),
      changedFiles: (j['changed_files'] as num?)?.toInt() ?? 0,
      messageId: (j['message_id'] ?? '').toString(),
      clientNonce: (j['client_nonce'] ?? '').toString(),
      status: (j['status'] as num?)?.toInt() ?? 2,
      recalled: j['recalled'] == true,
      edited: j['edited'] == true,
      at: atMs != null ? DateTime.fromMillisecondsSinceEpoch(atMs) : null,
    );
  }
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
  String machineUid;
  String machineName;
  final String toolId;
  String projectName;
  String cwd;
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

  Map<String, dynamic> toJson({int maxMessages = 120}) {
    final slice = messages.length > maxMessages
        ? messages.sublist(messages.length - maxMessages)
        : messages;
    return {
      'local_id': localId,
      if (runtimeSessionId.isNotEmpty) 'runtime_session_id': runtimeSessionId,
      if (machineUid.isNotEmpty) 'machine_uid': machineUid,
      if (machineName.isNotEmpty) 'machine_name': machineName,
      'tool_id': toolId,
      if (projectName.isNotEmpty) 'project_name': projectName,
      'cwd': cwd,
      'title': title,
      if (updatedAt.isNotEmpty) 'updated_at': updatedAt,
      if (unreadCount > 0) 'unread_count': unreadCount,
      if (lastPreview.isNotEmpty) 'last_preview': lastPreview,
      if (needsAttention) 'needs_attention': true,
      if (slice.isNotEmpty) 'messages': slice.map((m) => m.toJson()).toList(),
    };
  }

  factory PocketSession.fromJson(Map<String, dynamic> j) {
    final rawMsgs = j['messages'];
    final parsedMsgs = <ChatEntry>[];
    if (rawMsgs is List) {
      for (final item in rawMsgs) {
        if (item is Map<String, dynamic>) {
          parsedMsgs.add(ChatEntry.fromJson(item));
        } else if (item is Map) {
          parsedMsgs.add(ChatEntry.fromJson(Map<String, dynamic>.from(item)));
        }
      }
    }
    return PocketSession(
      localId: (j['local_id'] ?? '').toString(),
      runtimeSessionId: (j['runtime_session_id'] ?? '').toString(),
      machineUid: (j['machine_uid'] ?? '').toString(),
      machineName: (j['machine_name'] ?? '').toString(),
      toolId: (j['tool_id'] ?? 'antigravity').toString(),
      projectName: (j['project_name'] ?? '').toString(),
      cwd: (j['cwd'] ?? '').toString(),
      title: (j['title'] ?? '').toString(),
      updatedAt: (j['updated_at'] ?? '').toString(),
      messages: parsedMsgs,
      running: false,
      loadingHistory: false,
      unreadCount: (j['unread_count'] as num?)?.toInt() ?? 0,
      lastPreview: (j['last_preview'] ?? '').toString(),
      needsAttention: j['needs_attention'] == true,
    );
  }
}

class PocketController extends ChangeNotifier {
  static const _appId = EnvConfig.imAppId;
  static const _clientSecret = EnvConfig.imClientSecret;
  static const _navUrl = EnvConfig.imNavUrl;
  static const int _kMaxCachedSessions = 100;
  static const int _kMaxCachedMessagesPerSession = 120;

  PocketController({
    ImRelaySdk? sdk,
    Future<Directory> Function()? docsDirProvider,
    @visibleForTesting String? clientSecretOverride,
  })  : _sdk = sdk ?? ImSdkFfi(),
        _docsDirProvider = docsDirProvider,
        _clientSecretOverride = clientSecretOverride;

  final ImRelaySdk _sdk;
  final Future<Directory> Function()? _docsDirProvider;
  final String? _clientSecretOverride;
  Directory? _appDocsDirCache;
  Timer? _cacheSaveTimer;
  Timer? _syncTimeoutTimer;
  Future<void>? _activeCacheWrite;
  bool _cacheWriteDirty = false;
  String _loadedCacheUid = '';
  StreamSubscription<CustomMessageEvent>? _sub;
  StreamSubscription<ConnectionSnapshot>? _connSub;
  final StreamController<PocketNotice> _noticeCtrl =
      StreamController<PocketNotice>.broadcast();

  Stream<PocketNotice> get notices => _noticeCtrl.stream;

  String sdkVersion = '';
  String phoneUid = '';
  String accountName = '';
  bool initializing = true;
  bool sdkInitialized = false;
  bool relayReady = false;
  SdkAvailability sdkAvailability = SdkAvailability.offline;
  bool busy = false;
  bool syncing = false;

  /// True while the IM SDK is actively establishing or recovering its transport.
  bool get isRelayConnecting =>
      !relayReady &&
      (sdkAvailability == SdkAvailability.connecting ||
          sdkAvailability == SdkAvailability.reconnecting);

  /// True when the IM SDK reports an active online/degraded session or relayReady.
  bool get isRelayOnline =>
      relayReady &&
      (sdkAvailability == SdkAvailability.online ||
          sdkAvailability == SdkAvailability.degraded ||
          sdkAvailability == SdkAvailability.offline);
  AppThemeMode themeMode = AppThemeMode.system;
  bool notifyBannerEnabled = true;
  bool notifySoundEnabled = true;
  bool notifyHapticEnabled = true;
  bool isViewingDetail = false;
  AppLocaleMode localeMode = AppLocaleMode.system;

  bool get isDarkMode {
    switch (themeMode) {
      case AppThemeMode.dark:
        return true;
      case AppThemeMode.light:
        return false;
      case AppThemeMode.system:
        return PlatformDispatcher.instance.platformBrightness == Brightness.dark;
    }
  }

  Future<void> setThemeMode(AppThemeMode mode) async {
    if (themeMode == mode) return;
    themeMode = mode;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('app_theme_mode', mode.storageKey);
    } catch (_) {}
  }

  void notifyPlatformBrightnessChanged() {
    if (themeMode == AppThemeMode.system) {
      notifyListeners();
    }
  }

  AppL10n get l10n => AppL10n.resolve(localeMode, PlatformDispatcher.instance.locale);

  Locale? get materialLocale {
    switch (localeMode) {
      case AppLocaleMode.system:
        return null;
      case AppLocaleMode.zh:
        return const Locale('zh', 'CN');
      case AppLocaleMode.en:
        return const Locale('en', 'US');
    }
  }

  void notifyPlatformLocaleChanged() {
    if (localeMode == AppLocaleMode.system) {
      notifyListeners();
    }
  }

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

  final Map<String, Timer> _updateTimers = {};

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
    target.updateStatus = '已下发更新指令，正在电脑端更新并自动重启（约 5~15 秒）…';
    notifyListeners();
    await _sdk.sendCustom(
      toUid: nodeUid,
      envelope: {
        'v': 1,
        'kind': 'connector.update',
        'id': 'up_${DateTime.now().millisecondsSinceEpoch}',
      },
    );
    _updateTimers.remove(nodeUid)?.cancel();
    _updateTimers[nodeUid] = Timer(const Duration(seconds: 90), () {
      _updateTimers.remove(nodeUid);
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
    unawaited(CompletionFeedback.play(
      sound: notifySoundEnabled,
      haptic: notifyHapticEnabled,
      isQuestion: isQuestion,
    ));
    if (!currentlyViewing) {
      target.unreadCount += 1;
      _noticeCtrl.add(PocketNotice(
        session: target,
        title: isQuestion ? '等待你的选择 · ${target.title}' : '新回复 · ${target.title}',
        body: target.lastPreview.isEmpty ? '收到电脑端新消息' : target.lastPreview,
        isQuestion: isQuestion,
      ));
    }
  }

  void toggleTheme() {
    setThemeMode(isDarkMode ? AppThemeMode.light : AppThemeMode.dark);
  }

  void toggleNotifyBanner() {
    notifyBannerEnabled = !notifyBannerEnabled;
    notifyListeners();
    unawaited(_saveBoolPref('notify_banner_enabled', notifyBannerEnabled));
  }

  void toggleNotifySound() {
    notifySoundEnabled = !notifySoundEnabled;
    notifyListeners();
    unawaited(_saveBoolPref('notify_sound_enabled', notifySoundEnabled));
    if (notifySoundEnabled) {
      unawaited(CompletionFeedback.play(
        sound: true,
        haptic: false,
        force: true,
      ));
    }
  }

  void toggleNotifyHaptic() {
    notifyHapticEnabled = !notifyHapticEnabled;
    notifyListeners();
    unawaited(_saveBoolPref('notify_haptic_enabled', notifyHapticEnabled));
    if (notifyHapticEnabled) {
      unawaited(CompletionFeedback.play(
        sound: false,
        haptic: true,
        force: true,
      ));
    }
  }

  Future<void> previewCompletionFeedback({bool isQuestion = false}) {
    return CompletionFeedback.play(
      sound: notifySoundEnabled,
      haptic: notifyHapticEnabled,
      isQuestion: isQuestion,
      force: true,
    );
  }

  Future<void> _saveBoolPref(String key, bool value) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(key, value);
    } catch (_) {}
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
    _scheduleSaveWorkspaceCache();
    notifyListeners();
    if (value == 'all') {
      await syncVisibleMachines();
    }
  }

  void _armSyncTimeout() {
    _syncTimeoutTimer?.cancel();
    _syncTimeoutTimer = Timer(const Duration(seconds: 10), () {
      if (!syncing) return;
      syncing = false;
      if (relayReady && isPaired) {
        lastSyncLabel = '电脑暂未响应';
      }
      notifyListeners();
    });
  }

  Future<void> syncVisibleMachines() async {
    if (!relayReady) {
      syncing = false;
      _syncTimeoutTimer?.cancel();
      notifyListeners();
      return;
    }
    if (selectedMachineFilter == 'all' && machines.length > 1) {
      syncing = true;
      _armSyncTimeout();
      notifyListeners();
      try {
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
      } catch (e) {
        syncing = false;
        _syncTimeoutTimer?.cancel();
        statusBanner = '同步失败: $e';
        notifyListeners();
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

  Future<Directory> _resolveAppDocsDir() async {
    if (_appDocsDirCache != null) return _appDocsDirCache!;
    final dir = _docsDirProvider != null
        ? await _docsDirProvider()
        : await getApplicationDocumentsDirectory();
    _appDocsDirCache = dir;
    return dir;
  }

  Future<File> _workspaceCacheFile(String uid) async {
    final docs = await _resolveAppDocsDir();
    final safeUid = uid.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    return File('${docs.path}/agent_pocket_workspace_$safeUid.json');
  }

  Map<String, dynamic> _encodeWorkspaceCache() {
    final cachedSessions = sessions.length > _kMaxCachedSessions
        ? sessions.sublist(0, _kMaxCachedSessions)
        : sessions;
    return {
      'v': 1,
      'saved_at_ms': DateTime.now().millisecondsSinceEpoch,
      'selected_machine_filter': selectedMachineFilter,
      if (activeSession != null) 'active_session_id': activeSession!.localId,
      'tools': tools.map((t) => t.toJson()).toList(),
      'projects': projects.map((p) => p.toJson()).toList(),
      'sessions': cachedSessions
          .map((s) => s.toJson(maxMessages: _kMaxCachedMessagesPerSession))
          .toList(),
    };
  }

  void _scheduleSaveWorkspaceCache({bool immediate = false}) {
    if (phoneUid.isEmpty) return;
    _cacheSaveTimer?.cancel();
    if (immediate) {
      _cacheSaveTimer = null;
      unawaited(flushWorkspaceCache());
    } else {
      _cacheSaveTimer = Timer(const Duration(milliseconds: 600), () {
        _cacheSaveTimer = null;
        unawaited(flushWorkspaceCache());
      });
    }
  }

  Future<void> flushWorkspaceCache() {
    _cacheSaveTimer?.cancel();
    _cacheSaveTimer = null;
    if (phoneUid.isEmpty) return _activeCacheWrite ?? Future<void>.value();
    _cacheWriteDirty = true;
    if (_activeCacheWrite != null) return _activeCacheWrite!;

    late final Future<void> run;
    run = () async {
      try {
        while (_cacheWriteDirty && phoneUid.isNotEmpty) {
          _cacheWriteDirty = false;
          final uid = phoneUid;
          final payload = _encodeWorkspaceCache();
          try {
            final file = await _workspaceCacheFile(uid);
            await file.parent.create(recursive: true);
            final tmp = File('${file.path}.tmp');
            await tmp.writeAsString(jsonEncode(payload), flush: true);
            await tmp.rename(file.path);
          } catch (_) {
            // Non-fatal: cache write errors must never disrupt UI state.
          }
        }
      } finally {
        if (identical(_activeCacheWrite, run)) {
          _activeCacheWrite = null;
        }
      }
    }();
    _activeCacheWrite = run;
    return run;
  }

  @visibleForTesting
  Future<void> restoreWorkspaceCache() => _loadWorkspaceCache();

  Future<void> _loadWorkspaceCache() async {
    if (phoneUid.isEmpty || _loadedCacheUid == phoneUid) return;
    final uid = phoneUid;
    _loadedCacheUid = uid;
    try {
      final file = await _workspaceCacheFile(uid);
      if (!await file.exists()) return;
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      final data = Map<String, dynamic>.from(decoded);

      final rawTools = data['tools'];
      if (rawTools is List && tools.isEmpty) {
        _parseTools(rawTools);
      }
      final rawProjects = data['projects'];
      if (rawProjects is List && projects.isEmpty) {
        _parseProjects(rawProjects);
      }

      final filter = (data['selected_machine_filter'] ?? 'all').toString();
      if (filter == 'all' || machines.any((m) => m.nodeUid == filter)) {
        selectedMachineFilter = filter;
      } else {
        selectedMachineFilter = 'all';
      }

      final rawSessions = data['sessions'];
      if (rawSessions is List && sessions.isEmpty) {
        for (final item in rawSessions) {
          if (item is Map) {
            final s = PocketSession.fromJson(Map<String, dynamic>.from(item));
            if (s.localId.isNotEmpty) {
              sessions.add(s);
            }
          }
        }
      }

      final activeId = (data['active_session_id'] ?? '').toString();
      if (activeId.isNotEmpty && activeSession == null) {
        for (final s in sessions) {
          if (s.localId == activeId) {
            activeSession = s;
            break;
          }
        }
      }

      if (sessions.isNotEmpty && lastSyncLabel == '等待同步') {
        lastSyncLabel = '已加载本地缓存';
      }
    } catch (_) {
      // Ignore corrupt cache files and wait for fresh sync.
    }
  }

  Future<void> selectMachine(String nodeUid) async {
    final match = machines.where((m) => m.nodeUid == nodeUid);
    if (match.isEmpty) return;
    pairedNodeUid = match.first.nodeUid;
    pairedHostName = match.first.hostName;
    await _saveMachinesToPrefs();
    _scheduleSaveWorkspaceCache();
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
      themeMode = AppThemeMode.fromStorage(prefs.getString('app_theme_mode'));
      notifyBannerEnabled = prefs.getBool('notify_banner_enabled') ?? true;
      notifySoundEnabled = prefs.getBool('notify_sound_enabled') ?? true;
      notifyHapticEnabled = prefs.getBool('notify_haptic_enabled') ?? true;
      sdkVersion = _sdk.sdkVersion();
      final effSecret = _clientSecretOverride ?? _clientSecret;
      if (effSecret.isEmpty) {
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
      final savedAccessToken = prefs.getString('im_access_token') ?? '';
      final savedRefreshToken = prefs.getString('im_refresh_token') ?? '';
      final savedExpiresAt = prefs.getInt('im_token_expires_at') ?? 0;
      if (account.isNotEmpty && (savedUid.isNotEmpty || password.isNotEmpty)) {
        accountName = account;
        if (savedUid.isNotEmpty) {
          phoneUid = savedUid;
          await _loadMachinesFromPrefs(prefs);
          await _loadWorkspaceCache();
        }
        initializing = false;
        sdkAvailability = SdkAvailability.connecting;
        statusBanner = '正在恢复 Astro IM 会话…';
        notifyListeners();
      }

      final docs = await _resolveAppDocsDir();
      final storageDir = '${docs.path}/agent_pocket_sdk';
      await Directory(storageDir).create(recursive: true);

      await _sdk.initialize(
        storageDir: storageDir,
        appId: _appId,
        clientSecret: effSecret,
        navUrl: _navUrl,
      );
      sdkInitialized = true;
      _connSub = _sdk.connectionSnapshots.listen(_onConnectionSnapshot);
      _sub = _sdk.customMessages.listen(_onIncomingCustom);

      if (savedUid.isNotEmpty) {
        unawaited(_sdk.openUserDb(savedUid));
      }

      if (account.isNotEmpty &&
          (savedAccessToken.isNotEmpty || savedRefreshToken.isNotEmpty || password.isNotEmpty)) {
        await _restoreOrSignIn(
          account: account,
          password: password,
          savedUid: savedUid,
          accessToken: savedAccessToken,
          refreshToken: savedRefreshToken,
          expiresAt: savedExpiresAt,
          createIfMissing: true,
        );
      } else {
        relayReady = false;
        sdkAvailability = SdkAvailability.offline;
        statusBanner = '请登录或注册 Astro IM 账号';
      }
    } catch (e) {
      syncing = false;
      _syncTimeoutTimer?.cancel();
      sdkAvailability = SdkAvailability.offline;
      statusBanner = '中转连接失败: $e';
    } finally {
      initializing = false;
      busy = false;
      notifyListeners();
    }
  }

  void _onConnectionSnapshot(ConnectionSnapshot snap) {
    final prevAvail = sdkAvailability;
    final prevReady = relayReady;
    sdkAvailability = snap.availability;
    if (snap.isOnline && phoneUid.isNotEmpty) {
      relayReady = true;
      statusBanner = isPaired
          ? '已在线 · 已绑定 ${pairedHostName ?? pairedNodeUid}'
          : '已在线（$phoneUid）· 请连接电脑';
    } else if (snap.availability == SdkAvailability.reconnecting) {
      statusBanner = '网络波动，SDK 正在自动重连…';
    } else if (snap.availability == SdkAvailability.offline ||
        snap.availability == SdkAvailability.suspended) {
      if (phoneUid.isNotEmpty) {
        relayReady = false;
        statusBanner = '连接已断开，等待恢复…';
      }
    }
    if (prevAvail != sdkAvailability || prevReady != relayReady) {
      notifyListeners();
    }
  }

  /// Called when the app returns to foreground. Lets `im_net_sdk` verify or
  /// transparently recover its persistent connection without forcing re-login.
  Future<void> onAppResumed() async {
    if (!sdkInitialized || !isSignedIn) return;
    try {
      final outcome = await _sdk.ensureConnection(reason: 0, timeoutMs: 10000);
      if (outcome == EnsureConnectionOutcome.healthy) {
        if (!relayReady) {
          relayReady = true;
          sdkAvailability = SdkAvailability.online;
          notifyListeners();
        }
        return;
      }
      if (outcome == EnsureConnectionOutcome.recovered) {
        relayReady = true;
        sdkAvailability = SdkAvailability.online;
        notifyListeners();
        if (isPaired) {
          unawaited(syncNode(silent: true));
        }
      }
    } catch (_) {}
  }

  Future<void> _saveAuthTokens(SharedPreferences prefs, AuthSessionResult res) async {
    if (res.accessToken.isNotEmpty) {
      await prefs.setString('im_access_token', res.accessToken);
    }
    if (res.refreshToken.isNotEmpty) {
      await prefs.setString('im_refresh_token', res.refreshToken);
    }
    if (res.expiresAt > 0) {
      await prefs.setInt('im_token_expires_at', res.expiresAt);
    }
    if (res.refreshExpiresAt > 0) {
      await prefs.setInt('im_refresh_expires_at', res.refreshExpiresAt);
    }
  }

  Future<void> _restoreOrSignIn({
    required String account,
    required String password,
    required String savedUid,
    required String accessToken,
    required String refreshToken,
    required int expiresAt,
    bool createIfMissing = false,
  }) async {
    await _sdk.connect();
    AuthSessionResult? session;
    final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;

    // 1) Fast path: reuse non-expired access token via im_sdk_user_auth_token.
    if (accessToken.isNotEmpty && (expiresAt == 0 || expiresAt > nowSec + 60)) {
      try {
        session = await _sdk.authWithToken(accessToken);
      } catch (_) {}
    }

    // 2) Refresh token path: refresh then authenticate.
    if (session == null && refreshToken.isNotEmpty && savedUid.isNotEmpty) {
      try {
        final refreshed = await _sdk.refreshToken(savedUid, refreshToken);
        if (refreshed.accessToken.isNotEmpty) {
          session = await _sdk.authWithToken(refreshed.accessToken);
          session = AuthSessionResult(
            userId: session.userId,
            accessToken: session.accessToken,
            refreshToken: session.refreshToken.isNotEmpty
                ? session.refreshToken
                : refreshed.refreshToken,
            expiresAt: session.expiresAt > 0 ? session.expiresAt : refreshed.expiresAt,
            refreshExpiresAt: session.refreshExpiresAt > 0
                ? session.refreshExpiresAt
                : refreshed.refreshExpiresAt,
          );
        }
      } catch (_) {}
    }

    // 3) Fallback: password sign-in (first login or expired refresh token).
    if (session == null) {
      if (password.isEmpty) {
        throw StateError('登录态已过期，请重新登录');
      }
      try {
        session = await _sdk.signInWithSession(account, password);
      } catch (_) {
        if (!createIfMissing) rethrow;
        await _sdk.createUser(account, password, account);
        session = await _sdk.signInWithSession(account, password);
      }
    }

    await _finalizeSignedInSession(
      account: account,
      password: password,
      session: session,
      cacheAlreadyLoaded: savedUid.isNotEmpty && savedUid == session.userId,
    );
  }

  Future<void> _completeSignIn(
    String account,
    String password, {
    bool createIfMissing = false,
  }) async {
    await _sdk.connect();
    AuthSessionResult session;
    try {
      session = await _sdk.signInWithSession(account, password);
    } catch (_) {
      if (!createIfMissing) rethrow;
      await _sdk.createUser(account, password, account);
      session = await _sdk.signInWithSession(account, password);
    }
    await _finalizeSignedInSession(
      account: account,
      password: password,
      session: session,
      cacheAlreadyLoaded: false,
    );
  }

  Future<void> _finalizeSignedInSession({
    required String account,
    required String password,
    required AuthSessionResult session,
    required bool cacheAlreadyLoaded,
  }) async {
    phoneUid = session.userId;
    accountName = account;
    authError = '';
    relayReady = true;
    sdkAvailability = SdkAvailability.online;

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('phone_account', account);
    if (password.isNotEmpty) {
      await prefs.setString('phone_password', password);
    }
    await prefs.setString('phone_uid', phoneUid);
    await _saveAuthTokens(prefs, session);

    if (!cacheAlreadyLoaded) {
      await _loadMachinesFromPrefs(prefs);
      await _loadWorkspaceCache();
    }

    statusBanner = isPaired
        ? '已在线 · 已绑定 ${pairedHostName ?? pairedNodeUid}'
        : '已在线（$phoneUid）· 请连接电脑';
    notifyListeners();

    // Run non-blocking background housekeeping in parallel so startup stays instant.
    final allowKey = 'im_allow_everyone_done_$phoneUid';
    if (prefs.getBool(allowKey) != true) {
      unawaited(_sdk.allowEveryoneMessages().then((_) async {
        try {
          await prefs.setBool(allowKey, true);
        } catch (_) {}
      }).catchError((_) {}));
    }

    unawaited(syncMachinesFromConversations());

    if (isPaired) {
      unawaited(syncNode(silent: true));
    }
  }

  /// Syncs paired computers across devices using the IM server's single-chat
  /// conversation list (each paired computer has a 1:1 conversation with this account).
  Future<void> syncMachinesFromConversations() async {
    if (!relayReady || phoneUid.isEmpty) return;
    try {
      final rows = await _sdk.refreshConversations();
      final singleRows = rows
          .where((r) =>
              r.conversationType == 1 &&
              r.targetId.isNotEmpty &&
              r.targetId != phoneUid)
          .toList()
        ..sort((a, b) => b.updatedAtMs.compareTo(a.updatedAtMs));

      if (singleRows.isEmpty) return;

      var changed = false;
      final addedUids = <String>[];
      for (final row in singleRows) {
        final idx = machines.indexWhere((m) => m.nodeUid == row.targetId);
        if (idx >= 0) {
          if (row.conversationId.isNotEmpty &&
              machines[idx].conversationId != row.conversationId) {
            machines[idx].conversationId = row.conversationId;
            changed = true;
          }
        } else {
          machines.add(PairedMachine(
            nodeUid: row.targetId,
            hostName: '电脑 ${row.targetId}',
            conversationId: row.conversationId,
            online: true,
          ));
          addedUids.add(row.targetId);
          changed = true;
        }
      }

      if ((pairedNodeUid == null || pairedNodeUid!.isEmpty) &&
          machines.isNotEmpty) {
        pairedNodeUid = machines.first.nodeUid;
        pairedHostName = machines.first.hostName;
        changed = true;
      }

      if (changed) {
        await _saveMachinesToPrefs();
        notifyListeners();
      }

      // Ask newly discovered computers (and other machines) for fresh metadata & sessions.
      final ts = DateTime.now().millisecondsSinceEpoch;
      for (final m in machines) {
        if (m.nodeUid == pairedNodeUid && addedUids.isEmpty) continue;
        unawaited(_sdk
            .sendCustom(
              toUid: m.nodeUid,
              envelope: {
                'v': 1,
                'kind': 'node.sync',
                'id': 'sync_${m.nodeUid}_$ts',
              },
            )
            .catchError((_) {}));
      }
    } catch (_) {
      // Non-fatal: keep local machine cache if conversation sync fails.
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
    await flushWorkspaceCache();
    _syncTimeoutTimer?.cancel();
    syncing = false;
    try {
      await _sdk.logout();
      await _sdk.disconnect();
    } catch (_) {}
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('phone_account');
    await prefs.remove('phone_password');
    await prefs.remove('phone_uid');
    await prefs.remove('im_access_token');
    await prefs.remove('im_refresh_token');
    await prefs.remove('im_token_expires_at');
    await prefs.remove('im_refresh_expires_at');
    _loadedCacheUid = '';
    phoneUid = '';
    accountName = '';
    relayReady = false;
    sdkAvailability = SdkAvailability.offline;
    selectedMachineFilter = 'all';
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

  Future<void> syncNode({bool silent = false}) async {
    if (!isPaired) return;
    if (!relayReady) {
      syncing = false;
      _syncTimeoutTimer?.cancel();
      notifyListeners();
      return;
    }
    if (!silent) {
      syncing = true;
      _armSyncTimeout();
      notifyListeners();
    }
    try {
      await _sdk.sendCustom(
        toUid: pairedNodeUid!,
        envelope: {
          'v': 1,
          'kind': 'node.sync',
          'id': 'sync_${DateTime.now().millisecondsSinceEpoch}',
        },
        needPersist: false,
      );
    } catch (e) {
      syncing = false;
      _syncTimeoutTimer?.cancel();
      if (!silent) {
        statusBanner = '同步失败: $e';
        notifyListeners();
      }
    }
  }

  Future<void> _requestSessionHistory(PocketSession sess, {required bool showLoading}) async {
    final targetNodeUid = sess.machineUid.isNotEmpty ? sess.machineUid : (pairedNodeUid ?? '');
    if (!relayReady || targetNodeUid.isEmpty || sess.runtimeSessionId.isEmpty) return;
    if (showLoading) {
      sess.loadingHistory = true;
      notifyListeners();
    }
    try {
      await _sdk.sendCustom(
        toUid: targetNodeUid,
        envelope: {
          'v': 1,
          'kind': 'session.read',
          'id': 'read_${DateTime.now().millisecondsSinceEpoch}',
          'session_id': sess.localId,
          'tool': sess.toolId,
          'runtime_session_id': sess.runtimeSessionId,
        },
      );
    } catch (_) {
      if (sess.loadingHistory) {
        sess.loadingHistory = false;
        notifyListeners();
      }
    }
  }

  Future<void> openSession(PocketSession sess, {bool forceRefresh = false}) async {
    activeSession = sess;
    sess.unreadCount = 0;
    notifyListeners();
    _scheduleSaveWorkspaceCache();
    if (relayReady &&
        sess.runtimeSessionId.isNotEmpty &&
        isPaired &&
        (forceRefresh || !sess.running)) {
      await _requestSessionHistory(sess, showLoading: forceRefresh || sess.messages.isEmpty);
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
    _scheduleSaveWorkspaceCache(immediate: true);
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
    _scheduleSaveWorkspaceCache(immediate: true);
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

    final envId = '${clean.startsWith('/run ') ? 'cli' : (sess.runtimeSessionId.isEmpty ? 'create' : 'submit')}_${DateTime.now().millisecondsSinceEpoch}';
    if (clean.startsWith('/run ')) {
      final cmd = clean.substring(5).trim();
      final entry = ChatEntry(
        kind: MessageKind.cli,
        text: '\$ $cmd',
        clientNonce: envId,
        status: 1,
      );
      sess.messages.add(entry);
      sess.running = true;
      _scheduleSaveWorkspaceCache(immediate: true);
      notifyListeners();
      try {
        await _sdk.sendCustom(
          toUid: pairedNodeUid!,
          envelope: {
            'v': 1,
            'kind': 'cli.exec',
            'id': envId,
            'session_id': sess.localId,
            'cwd': sess.cwd,
            'cmd': cmd,
          },
        );
        if (entry.status == 1) entry.status = 2;
      } catch (_) {
        entry.status = 3;
        sess.running = false;
      }
      _scheduleSaveWorkspaceCache(immediate: true);
      notifyListeners();
      return;
    }

    final entry = ChatEntry(
      kind: MessageKind.user,
      text: clean,
      clientNonce: envId,
      status: 1,
    );
    sess.messages.add(entry);
    sess.running = true;
    _scheduleSaveWorkspaceCache(immediate: true);
    notifyListeners();

    try {
      if (sess.runtimeSessionId.isEmpty) {
        await _sdk.sendCustom(
          toUid: pairedNodeUid!,
          envelope: {
            'v': 1,
            'kind': 'session.create',
            'id': envId,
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
            'id': envId,
            'session_id': sess.localId,
            'tool': sess.toolId,
            'runtime_session_id': sess.runtimeSessionId,
            'cwd': sess.cwd,
            'prompt': clean,
          },
        );
      }
      if (entry.status == 1) entry.status = 2;
    } catch (_) {
      entry.status = 3;
      sess.running = false;
    }
    _scheduleSaveWorkspaceCache(immediate: true);
    notifyListeners();
  }

  /// Cancels an in-flight outgoing message via `im_sdk_message_cancel_send`.
  void cancelSendingMessage(PocketSession sess, ChatEntry entry) {
    if (entry.status != 0 && entry.status != 1) return;
    if (entry.clientNonce.isNotEmpty) {
      _sdk.cancelSend(entry.clientNonce);
    }
    entry.status = 4; // cancelled
    sess.running = false;
    _scheduleSaveWorkspaceCache(immediate: true);
    notifyListeners();
  }

  /// Resends a failed/cancelled outgoing message using IM SDK `resend` (or fallback re-send).
  Future<void> resendFailedMessage(PocketSession sess, ChatEntry entry) async {
    if (!isPaired || (entry.status != 3 && entry.status != 4)) return;
    entry.status = 1;
    sess.running = true;
    notifyListeners();
    final targetId = entry.messageId.isNotEmpty ? entry.messageId : entry.clientNonce;
    try {
      if (targetId.isNotEmpty) {
        await _sdk.resendMessage(targetId);
        entry.status = 2;
        _scheduleSaveWorkspaceCache(immediate: true);
        notifyListeners();
        return;
      }
    } catch (_) {
      // Fallback: re-submit envelope via sendCustom if local outbox row wasn't indexed by id.
    }
    try {
      final envId = entry.clientNonce.isNotEmpty
          ? entry.clientNonce
          : 'resend_${DateTime.now().millisecondsSinceEpoch}';
      entry.clientNonce = envId;
      await _sdk.sendCustom(
        toUid: pairedNodeUid!,
        envelope: sess.runtimeSessionId.isEmpty
            ? {
                'v': 1,
                'kind': 'session.create',
                'id': envId,
                'session_id': sess.localId,
                'tool': sess.toolId,
                'cwd': sess.cwd,
                'prompt': entry.text,
              }
            : {
                'v': 1,
                'kind': 'task.submit',
                'id': envId,
                'session_id': sess.localId,
                'tool': sess.toolId,
                'runtime_session_id': sess.runtimeSessionId,
                'cwd': sess.cwd,
                'prompt': entry.text,
              },
      );
      entry.status = 2;
    } catch (_) {
      entry.status = 3;
      sess.running = false;
    }
    _scheduleSaveWorkspaceCache(immediate: true);
    notifyListeners();
  }

  /// Recalls a message via IM SDK `im_sdk_message_recall`.
  Future<void> recallChatMessage(PocketSession sess, ChatEntry entry) async {
    if (entry.recalled) return;
    if (entry.messageId.isNotEmpty && relayReady) {
      try {
        await _sdk.recallMessage(entry.messageId);
      } catch (_) {}
    }
    entry.recalled = true;
    entry.text = l10n.t('已撤回一条消息', 'Message recalled');
    _scheduleSaveWorkspaceCache(immediate: true);
    notifyListeners();
  }

  /// Deletes a message via IM SDK `im_sdk_message_delete_message` and updates local view.
  Future<void> deleteChatMessage(PocketSession sess, ChatEntry entry) async {
    if (entry.messageId.isNotEmpty && relayReady) {
      try {
        await _sdk.deleteMessage(entry.messageId);
      } catch (_) {}
    }
    sess.messages.remove(entry);
    _scheduleSaveWorkspaceCache(immediate: true);
    notifyListeners();
  }

  /// Edits a sent message via IM SDK `im_sdk_message_edit_message`.
  Future<void> editChatMessage(
    PocketSession sess,
    ChatEntry entry,
    String newText,
  ) async {
    final clean = newText.trim();
    if (clean.isEmpty || clean == entry.text) return;
    if (entry.messageId.isNotEmpty && relayReady) {
      try {
        await _sdk.editMessage(entry.messageId, clean);
      } catch (_) {}
    }
    entry.text = clean;
    entry.edited = true;
    _scheduleSaveWorkspaceCache(immediate: true);
    notifyListeners();
  }

  Future<void> renameSession(PocketSession sess, String newTitle) async {
    final clean = newTitle.trim();
    if (clean.isEmpty) return;
    sess.title = clean;
    _scheduleSaveWorkspaceCache(immediate: true);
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
    _scheduleSaveWorkspaceCache(immediate: true);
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

  Future<void> revokePairedComputer([String? targetUid, bool uninstall = false]) async {
    final uid = targetUid ?? pairedNodeUid;
    if (uid == null || uid.isEmpty) return;
    final targetMatch = machines.where((m) => m.nodeUid == uid);
    final removedName = targetMatch.isNotEmpty
        ? targetMatch.first.hostName
        : (uid == pairedNodeUid ? (pairedHostName ?? uid) : uid);
    final removedConvId = targetMatch.isNotEmpty ? targetMatch.first.conversationId : '';
    try {
      await _sdk.sendCustom(
        toUid: uid,
        envelope: {
          'v': 1,
          'kind': 'pair.revoke',
          'id': 'revoke_${DateTime.now().millisecondsSinceEpoch}',
          'uninstall': uninstall,
        },
      );
    } catch (_) {}
    if (removedConvId.isNotEmpty) {
      try {
        await _sdk.deleteConversation(removedConvId);
      } catch (_) {}
    }

    final wasCurrent = pairedNodeUid == uid;
    machines.removeWhere((m) => m.nodeUid == uid);
    sessions.removeWhere((s) => s.machineUid == uid);
    if (activeSession?.machineUid == uid) {
      activeSession = null;
    }
    if (selectedMachineFilter == uid) {
      selectedMachineFilter = 'all';
    }

    var switchedToNext = false;
    if (machines.isEmpty) {
      pairedNodeUid = null;
      pairedHostName = null;
      selectedMachineFilter = 'all';
      tools = [];
      projects = [];
      sessions.clear();
      activeSession = null;
    } else if (wasCurrent) {
      pairedNodeUid = machines.first.nodeUid;
      pairedHostName = machines.first.hostName;
      tools = [];
      projects = [];
      switchedToNext = true;
    }
    await _saveMachinesToPrefs();
    _scheduleSaveWorkspaceCache(immediate: true);
    statusBanner = uninstall
        ? l10n.t(
            '已移除电脑「$removedName」并下发停机与卸载指令',
            'Removed "$removedName" and sent stop & uninstall command',
          )
        : l10n.t(
            '已移除电脑「$removedName」并下发停机指令',
            'Removed "$removedName" and sent stop command',
          );
    notifyListeners();
    if (switchedToNext) {
      await syncNode();
    }
  }

  void _onIncomingCustom(CustomMessageEvent ev) async {
    if (ev.senderUserId == phoneUid) {
      // Correlate persisted outgoing echo with local ChatEntry to attach IM server messageId.
      if (ev.messageId.isNotEmpty) {
        try {
          final raw = jsonDecode(ev.customData);
          if (raw is Map<String, dynamic>) {
            final envId = (raw['id'] ?? '').toString();
            if (envId.isNotEmpty) {
              for (final s in sessions) {
                for (int i = s.messages.length - 1; i >= 0; --i) {
                  final m = s.messages[i];
                  if (m.clientNonce == envId) {
                    if (m.messageId != ev.messageId) {
                      m.messageId = ev.messageId;
                      if (m.status == 0 || m.status == 1) m.status = 2;
                      _scheduleSaveWorkspaceCache();
                      notifyListeners();
                    }
                    return;
                  }
                }
              }
            }
          }
        } catch (_) {}
      }
      return;
    }
    if (ev.conversationId.isNotEmpty) {
      for (final m in machines) {
        if (m.nodeUid == ev.senderUserId && m.conversationId != ev.conversationId) {
          m.conversationId = ev.conversationId;
          unawaited(_saveMachinesToPrefs());
          break;
        }
      }
    }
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
        if (ev.conversationId.isNotEmpty) {
          existing.first.conversationId = ev.conversationId;
        }
      } else {
        machines.add(PairedMachine(
          nodeUid: ev.senderUserId,
          hostName: host,
          conversationId: ev.conversationId,
          online: true,
        ));
      }
      _applyMachineMeta(ev.senderUserId, payload);
      pairedNodeUid = ev.senderUserId;
      pairedHostName = host;
      _parseTools(payload['tools']);
      _parseProjects(payload['projects']);
      _mergeRemoteSessions(payload['sessions'], ev.senderUserId, host, true);
      await _saveMachinesToPrefs();
      busy = false;
      syncing = false;
      _syncTimeoutTimer?.cancel();
      lastSyncLabel = '刚同步';
      statusBanner = '已连接 $pairedHostName';
      _scheduleSaveWorkspaceCache(immediate: true);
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
      _mergeRemoteSessions(payload['sessions'], ev.senderUserId, host, true);
      unawaited(_saveMachinesToPrefs());
      _scheduleSaveWorkspaceCache();
      syncing = false;
      _syncTimeoutTimer?.cancel();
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
        if (rawMsgs is List && (!target.running || target.messages.isEmpty)) {
          final parsed = <ChatEntry>[];
          for (final item in rawMsgs) {
            if (item is Map<String, dynamic>) {
              final role = (item['role'] ?? '').toString();
              final text = (item['text'] ?? '').toString();
              if (text.trim().isEmpty) continue;
              parsed.add(ChatEntry(
                kind: role == 'user' ? MessageKind.user : MessageKind.assistant,
                text: text,
              ));
            }
          }
          if (parsed.isNotEmpty) {
            target.messages
              ..clear()
              ..addAll(parsed);
            _scheduleSaveWorkspaceCache();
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
        _scheduleSaveWorkspaceCache();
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
        _scheduleSaveWorkspaceCache();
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
          if (ev.messageId.isNotEmpty) streamingEntry.messageId = ev.messageId;
        } else {
          // Avoid duplicate assistant bubble only if no user message came after it
          ChatEntry? lastAssistant;
          for (int i = target.messages.length - 1; i >= 0; --i) {
            final k = target.messages[i].kind;
            if (k == MessageKind.user) break;
            if (k == MessageKind.assistant) {
              lastAssistant = target.messages[i];
              break;
            }
          }
          if (lastAssistant == null || lastAssistant.text != md) {
            target.messages.add(ChatEntry(
              kind: MessageKind.assistant,
              text: md,
              messageId: ev.messageId,
            ));
          } else if (ev.messageId.isNotEmpty && lastAssistant.messageId.isEmpty) {
            lastAssistant.messageId = ev.messageId;
          }
        }
        _notifyNewReply(target, md);
        _scheduleSaveWorkspaceCache(immediate: true);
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
            machineUid: ev.senderUserId,
            machineName: _machineNameForUid(ev.senderUserId),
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
        _scheduleSaveWorkspaceCache();
        notifyListeners();
        if (activeSession == target && !target.running) {
          unawaited(_requestSessionHistory(target, showLoading: false));
        }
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
            machineUid: ev.senderUserId,
            machineName: _machineNameForUid(ev.senderUserId),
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
          _scheduleSaveWorkspaceCache(immediate: true);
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
        _scheduleSaveWorkspaceCache(immediate: true);
        notifyListeners();
      }
      return;
    }

    if (kind == 'session.updated' && ev.senderUserId == pairedNodeUid) {
      final target = _findSession(payload);
      final newTitle = (payload['title'] ?? '').toString();
      if (target != null && newTitle.isNotEmpty) {
        target.title = newTitle;
        _scheduleSaveWorkspaceCache();
        notifyListeners();
      }
      return;
    }

    if (kind == 'connector.updated') {
      _updateTimers.remove(ev.senderUserId)?.cancel();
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
      if (ok && ev.senderUserId.isNotEmpty) {
        final targetUid = ev.senderUserId;
        for (final delaySec in const [4, 10]) {
          Timer(Duration(seconds: delaySec), () {
            if (!isSignedIn) return;
            _sdk.sendCustom(
              toUid: targetUid,
              envelope: {
                'v': 1,
                'kind': 'node.sync',
                'id': 'sync_post_update_${DateTime.now().millisecondsSinceEpoch}',
              },
            );
          });
        }
      }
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
      if (activeSession != null && !sessions.contains(activeSession)) {
        activeSession = null;
      }
      _scheduleSaveWorkspaceCache();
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
      _syncTimeoutTimer?.cancel();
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
        _scheduleSaveWorkspaceCache();
      }
      notifyListeners();
    }
  }

  String _machineNameForUid(String uid) {
    if (uid.isEmpty) return pairedHostName ?? '';
    for (final m in machines) {
      if (m.nodeUid == uid && m.hostName.isNotEmpty) return m.hostName;
    }
    if (uid == pairedNodeUid && (pairedHostName ?? '').isNotEmpty) {
      return pairedHostName!;
    }
    return uid;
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

  void _mergeRemoteSessions(
    dynamic raw, [
    String machineUid = '',
    String machineName = '',
    bool pruneMissing = false,
  ]) {
    if (raw is! List) return;
    final existingByKey = <String, PocketSession>{};
    for (final s in sessions) {
      if (s.runtimeSessionId.isNotEmpty) {
        existingByKey['${s.machineUid}:${s.toolId}:${s.runtimeSessionId}'] = s;
      }
    }
    final effUid = machineUid.isNotEmpty ? machineUid : (pairedNodeUid ?? '');
    final effName = machineName.isNotEmpty ? machineName : (pairedHostName ?? effUid);
    final seenKeys = <String>{};
    for (final item in raw) {
      if (item is! Map<String, dynamic>) continue;
      final tool = (item['tool_id'] ?? '').toString();
      final rsid = (item['runtime_session_id'] ?? '').toString();
      if (tool.isEmpty || rsid.isEmpty) continue;
      final title = (item['title'] ?? rsid).toString();
      final pName = (item['project_name'] ?? '').toString();
      final pPath = (item['project_path'] ?? '').toString();
      final updated = (item['updated_at'] ?? '').toString();
      final status = (item['status'] ?? '').toString();
      final key = '$effUid:$tool:$rsid';
      seenKeys.add(key);
      var existing = existingByKey[key];
      if (existing == null && effUid.isNotEmpty) {
        existing = existingByKey[':$tool:$rsid'];
        if (existing != null) {
          existing.machineUid = effUid;
          existing.machineName = effName;
          existingByKey[key] = existing;
        }
      }
      if (existing != null) {
        if (title.isNotEmpty) existing.title = title;
        if (pName.isNotEmpty) existing.projectName = pName;
        if (pPath.isNotEmpty) existing.cwd = pPath;
        final shortUpd = _shortTime(updated);
        if (shortUpd.isNotEmpty) existing.updatedAt = shortUpd;
        existing.running = status == 'RUN_STATE_RUNNING';
        continue;
      }
      final created = PocketSession(
        localId: 'r_${tool}_$rsid',
        runtimeSessionId: rsid,
        machineUid: effUid,
        machineName: effName,
        toolId: tool,
        projectName: pName,
        cwd: pPath,
        title: title,
        updatedAt: _shortTime(updated),
        running: status == 'RUN_STATE_RUNNING',
      );
      existingByKey[key] = created;
      sessions.add(created);
    }

    // Prune sessions that were deleted/archived on this computer since last sync.
    if (pruneMissing && effUid.isNotEmpty) {
      sessions.removeWhere((s) {
        if (s.machineUid != effUid) return false;
        if (s.runtimeSessionId.isEmpty) return false;
        if (s.running) return false;
        final key = '${s.machineUid}:${s.toolId}:${s.runtimeSessionId}';
        return !seenKeys.contains(key);
      });
      if (activeSession != null && !sessions.contains(activeSession)) {
        activeSession = null;
      }
    }

    // Keep most recently updated sessions on top.
    sessions.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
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
    _cacheSaveTimer?.cancel();
    _syncTimeoutTimer?.cancel();
    _pairTimer?.cancel();
    for (final t in _updateTimers.values) {
      t.cancel();
    }
    _updateTimers.clear();
    _sub?.cancel();
    _connSub?.cancel();
    _noticeCtrl.close();
    _sdk.dispose();
    super.dispose();
  }
}
