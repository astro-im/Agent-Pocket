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
import '../domain/pairing_qr_parser.dart';

export '../domain/im_relay_port.dart'
    show ChatAttachment, MediaSendResult, MediaUploadProgress, MediaUploadStatus, OutgoingAttachment, PrivateMediaKind;
export '../domain/pairing_qr_parser.dart';

part '../domain/pocket_models.dart';
part '../application/pocket_auth_pairing.dart';
part '../application/pocket_session_actions.dart';
part '../application/pocket_media_actions.dart';
part '../application/pocket_interaction_sync.dart';
part '../application/pocket_incoming_handler.dart';
part '../application/pocket_delivery_tracker.dart';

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
    @visibleForTesting Duration deliveryAckTimeout = const Duration(seconds: 12),
  })  : _sdk = sdk ?? ImSdkFfi(),
        _docsDirProvider = docsDirProvider,
        _clientSecretOverride = clientSecretOverride,
        _deliveryAckTimeout = deliveryAckTimeout;

  final ImRelaySdk _sdk;
  final Future<Directory> Function()? _docsDirProvider;
  final String? _clientSecretOverride;
  final Duration _deliveryAckTimeout;
  Directory? _appDocsDirCache;
  Timer? _cacheSaveTimer;
  Timer? _syncTimeoutTimer;
  final Map<String, Timer> _historyTimers = <String, Timer>{};
  final Map<String, Timer> _deliveryAckTimers = <String, Timer>{};
  final _ApprovalSyncState _approvalSync = _ApprovalSyncState();
  Future<void>? _activeCacheWrite;
  bool _cacheWriteDirty = false;
  String _loadedCacheUid = '';
  StreamSubscription<CustomMessageEvent>? _sub;
  StreamSubscription<ConnectionSnapshot>? _connSub;
  StreamSubscription<ContactPresenceEvent>? _presenceSub;
  int reconnectAttempt = 0;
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
  MediaUploadStatus? activeMediaUpload;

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

  RelayConnectionState get connectionState {
    if (relayReady && sdkAvailability == SdkAvailability.online) {
      return RelayConnectionState(
        status: RelayConnStatus.online,
        detail: statusBanner,
      );
    }
    if (sdkAvailability == SdkAvailability.reconnecting) {
      return RelayConnectionState(
        status: RelayConnStatus.reconnecting,
        reconnectAttempt: reconnectAttempt,
        detail: reconnectAttempt > 1
            ? '中转服务重连中（第 $reconnectAttempt 次）…'
            : '中转服务正在自动重连…',
      );
    }
    if (initializing || sdkAvailability == SdkAvailability.connecting) {
      return RelayConnectionState(
        status: RelayConnStatus.connecting,
        detail: '正在连接中转服务…',
      );
    }
    return RelayConnectionState(
      status: RelayConnStatus.offline,
      detail: '与中转服务已断开',
    );
  }

  bool isMachineOnline(String nodeUid) {
    if (!relayReady || nodeUid.isEmpty) return false;
    for (final m in machines) {
      if (m.nodeUid == nodeUid) return m.online;
    }
    return false;
  }

  int get onlineMachineCount =>
      relayReady ? machines.where((m) => m.online).length : 0;

  Future<void> reconnectRelay() async {
    final ok = await _ensureRelayForManualSync();
    if (!ok) return;
    unawaited(refreshMachinePresence(ensureFriends: true));
    await syncVisibleMachines();
  }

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

  void _notifyNewReply(
    PocketSession target,
    String preview, {
    bool isQuestion = false,
    bool isApproval = false,
  }) {
    if (isApproval && !target.hasPendingApproval) return;
    final clean = stripMarkdownForPreview(preview);
    target.lastPreview = clean.length > 60 ? '${clean.substring(0, 60)}...' : clean;
    target.updatedAt = '刚刚';
    // Move session with fresh activity to top of list
    final idx = sessions.indexOf(target);
    if (idx > 0) {
      sessions.removeAt(idx);
      sessions.insert(0, target);
    }
    final currentlyViewing = isViewingDetail && activeSession?.localId == target.localId;
    final attention = isQuestion || isApproval;
    unawaited(CompletionFeedback.play(
      sound: notifySoundEnabled,
      haptic: notifyHapticEnabled,
      isQuestion: attention,
    ));
    if (!currentlyViewing) {
      target.unreadCount += 1;
      _noticeCtrl.add(PocketNotice(
        session: target,
        title: isApproval
            ? '需要你审批 · ${target.title}'
            : (isQuestion ? '等待你的选择 · ${target.title}' : '新回复 · ${target.title}'),
        body: target.lastPreview.isEmpty ? '收到电脑端新消息' : target.lastPreview,
        isQuestion: attention,
        isApproval: isApproval,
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
  String selectedProjectFilter = ProjectFilterGroup.allKey; // 'all' or ProjectFilterGroup.key
  List<ToolBadge> tools = [];
  List<ProjectItem> projects = [];
  final Map<String, List<ToolBadge>> _toolsByMachine = {};
  final Map<String, List<ProjectItem>> _projectsByMachine = {};
  final Set<String> _projectLoadedSessionKeys = {};
  final List<PocketSession> sessions = [];
  PocketSession? activeSession;

  String get machineFilterLabel {
    if (selectedMachineFilter == 'all') {
      if (machines.length > 1) return l10n.t('全部电脑 (${machines.length})', 'All computers (${machines.length})');
      return pairedHostName ?? l10n.t('我的电脑', 'My computer');
    }
    for (final m in machines) {
      if (m.nodeUid == selectedMachineFilter) return m.displayName;
    }
    return pairedHostName ?? l10n.t('我的电脑', 'My computer');
  }

  List<PocketSession> get sessionsForSelectedMachine {
    if (selectedMachineFilter == 'all') return sessions;
    return sessions
        .where((s) => s.machineUid.isEmpty || s.machineUid == selectedMachineFilter)
        .toList();
  }

  static int _toolStateRank(String state) {
    switch (state) {
      case 'ready':
        return 3;
      case 'not_running':
        return 2;
      case 'needs_setup':
        return 1;
      default:
        return 0;
    }
  }

  /// Installed tools for the currently selected machine (or aggregated across all
  /// paired machines when viewing "All computers"). Tools reported as
  /// `not_installed` are always excluded.
  List<ToolBadge> get toolsForSelectedContext {
    if (selectedMachineFilter != 'all') {
      final list = _toolsByMachine[selectedMachineFilter] ??
          (selectedMachineFilter == pairedNodeUid ? tools : const <ToolBadge>[]);
      return list.where((t) => !t.isNotInstalled).toList();
    }
    if (_toolsByMachine.isEmpty) {
      return tools.where((t) => !t.isNotInstalled).toList();
    }
    final merged = <String, ToolBadge>{};
    final order = <String>[];
    final sources = machines.isNotEmpty
        ? machines.map((m) => _toolsByMachine[m.nodeUid]).whereType<List<ToolBadge>>()
        : _toolsByMachine.values;
    for (final list in sources) {
      for (final t in list) {
        if (t.isNotInstalled) continue;
        final prev = merged[t.id];
        if (prev == null) {
          order.add(t.id);
          merged[t.id] = t;
        } else if (_toolStateRank(t.state) > _toolStateRank(prev.state)) {
          merged[t.id] = t;
        }
      }
    }
    if (order.isEmpty) {
      return tools.where((t) => !t.isNotInstalled).toList();
    }
    return order.map((id) => merged[id]!).toList();
  }

  bool get isAllMachinesMultiView =>
      selectedMachineFilter == 'all' && machines.length > 1;

  String machineDisplayName(String uid, {String fallback = ''}) {
    final trimmed = uid.trim();
    if (trimmed.isNotEmpty) {
      for (final m in machines) {
        if (m.nodeUid == trimmed && m.displayName.trim().isNotEmpty) {
          return m.displayName.trim();
        }
      }
    }
    final fb = fallback.trim();
    if (fb.isNotEmpty) return fb;
    return trimmed;
  }

  List<ProjectFilterGroup> get projectFilterGroups {
    final source = sessionsForSelectedMachine;
    final order = <String>[];
    final names = <String, String>{};
    final paths = <String, String>{};
    final machineUids = <String, String>{};
    final machineNames = <String, String>{};
    final counts = <String, int>{};
    final needs = <String, int>{};
    final runnings = <String, int>{};

    for (final s in source) {
      final key = s.projectGroupKey;
      final isUnassigned = key == ProjectFilterGroup.unassignedKey;
      if (!counts.containsKey(key)) {
        order.add(key);
        counts[key] = 0;
        needs[key] = 0;
        runnings[key] = 0;
        names[key] = isUnassigned
            ? l10n.t('未归属项目', 'Unassigned')
            : (s.effectiveProjectName.isNotEmpty ? s.effectiveProjectName : key);
        paths[key] = s.normalizedProjectPath;
        machineUids[key] = isUnassigned ? '' : s.machineUid.trim();
        machineNames[key] = isUnassigned
            ? ''
            : machineDisplayName(s.machineUid, fallback: s.machineName);
      } else {
        if ((paths[key] ?? '').isEmpty && s.normalizedProjectPath.isNotEmpty) {
          paths[key] = s.normalizedProjectPath;
        }
        if (!isUnassigned && (machineNames[key] ?? '').isEmpty) {
          machineNames[key] = machineDisplayName(s.machineUid, fallback: s.machineName);
        }
      }
      counts[key] = (counts[key] ?? 0) + 1;
      if (s.hasUnansweredQuestion) {
        needs[key] = (needs[key] ?? 0) + 1;
      } else if (s.running) {
        runnings[key] = (runnings[key] ?? 0) + 1;
      }
    }

    final indexMap = <String, int>{
      for (var i = 0; i < order.length; i++) order[i]: i,
    };
    final groups = order
        .map(
          (k) => ProjectFilterGroup(
            key: k,
            name: names[k] ?? k,
            path: paths[k] ?? '',
            machineUid: machineUids[k] ?? '',
            machineName: machineNames[k] ?? '',
            sessionCount: counts[k] ?? 0,
            needCount: needs[k] ?? 0,
            runningCount: runnings[k] ?? 0,
            isUnassigned: k == ProjectFilterGroup.unassignedKey,
          ),
        )
        .toList();

    groups.sort((a, b) {
      if (a.isUnassigned != b.isUnassigned) return a.isUnassigned ? 1 : -1;
      if (a.needCount != b.needCount) return b.needCount.compareTo(a.needCount);
      if (a.runningCount != b.runningCount) return b.runningCount.compareTo(a.runningCount);
      return (indexMap[a.key] ?? 0).compareTo(indexMap[b.key] ?? 0);
    });
    return groups;
  }

  String get activeProjectFilterKey {
    if (selectedProjectFilter == ProjectFilterGroup.allKey) {
      return ProjectFilterGroup.allKey;
    }
    final exists = sessionsForSelectedMachine.any((s) => s.projectGroupKey == selectedProjectFilter);
    return exists ? selectedProjectFilter : ProjectFilterGroup.allKey;
  }

  ProjectFilterGroup? get activeProjectFilterGroup {
    final key = activeProjectFilterKey;
    if (key == ProjectFilterGroup.allKey) return null;
    for (final g in projectFilterGroups) {
      if (g.key == key) return g;
    }
    return null;
  }

  List<PocketSession> get sessionsForSelectedContext {
    final machineSessions = sessionsForSelectedMachine;
    final key = activeProjectFilterKey;
    if (key == ProjectFilterGroup.allKey) return machineSessions;
    return machineSessions.where((s) => s.projectGroupKey == key).toList();
  }

  void setProjectFilter(String value) {
    if (selectedProjectFilter == value) return;
    selectedProjectFilter = value;
    _scheduleSaveWorkspaceCache();
    notifyListeners();
    unawaited(_fetchSessionsForActiveProject());
  }

  Future<void> setMachineFilter(String value) async {
    selectedMachineFilter = value;
    selectedProjectFilter = ProjectFilterGroup.allKey;
    if (value != 'all') {
      if (value != pairedNodeUid) {
        await selectMachine(value);
        return;
      }
      _scheduleSaveWorkspaceCache();
      notifyListeners();
      await syncNode();
      return;
    }
    _scheduleSaveWorkspaceCache();
    notifyListeners();
    await syncVisibleMachines();
  }

  void _armSyncTimeout() {
    _syncTimeoutTimer?.cancel();
    _syncTimeoutTimer = Timer(const Duration(seconds: 10), () {
      if (!syncing) return;
      syncing = false;
      if (relayReady && isPaired) {
        lastSyncLabel = '电脑暂未响应';
        if (selectedMachineFilter != 'all') {
          for (final m in machines) {
            if (m.nodeUid == pairedNodeUid) {
              m.online = false;
              break;
            }
          }
        }
      }
      notifyListeners();
    });
  }

  Future<bool> _ensureRelayForManualSync() async {
    if (relayReady) return true;
    if (!sdkInitialized || !isSignedIn) return false;
    syncing = true;
    _armSyncTimeout();
    notifyListeners();
    try {
      final outcome = await _sdk.ensureConnection(reason: 1, timeoutMs: 8000);
      if (outcome == EnsureConnectionOutcome.healthy ||
          outcome == EnsureConnectionOutcome.recovered) {
        relayReady = true;
        sdkAvailability = SdkAvailability.online;
        notifyListeners();
        return true;
      }
    } catch (_) {}
    syncing = false;
    _syncTimeoutTimer?.cancel();
    lastSyncLabel = '中转连接已断开';
    statusBanner = '中转连接已断开，请检查网络后重试';
    notifyListeners();
    return false;
  }

  Future<void> syncVisibleMachines() async {
    if (!await _ensureRelayForManualSync()) return;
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

  bool get isCurrentMachineUnauthorized {
    if (selectedMachineFilter != 'all') {
      return machines.any(
        (m) => m.nodeUid == selectedMachineFilter && m.unauthorized,
      );
    }
    final cur = activeMachine;
    if (cur != null && cur.unauthorized) return true;
    return machines.isNotEmpty && machines.every((m) => m.unauthorized);
  }

  String? get currentUnauthorizedMachineUid {
    if (selectedMachineFilter != 'all') {
      for (final m in machines) {
        if (m.nodeUid == selectedMachineFilter && m.unauthorized) return m.nodeUid;
      }
    }
    final cur = activeMachine;
    if (cur != null && cur.unauthorized) return cur.nodeUid;
    for (final m in machines) {
      if (m.unauthorized) return m.nodeUid;
    }
    return pairedNodeUid;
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
      pairedHostName = sel.displayName;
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
      'selected_project_filter': selectedProjectFilter,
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
      final projFilter = (data['selected_project_filter'] ?? ProjectFilterGroup.allKey).toString();
      selectedProjectFilter = projFilter.isNotEmpty ? projFilter : ProjectFilterGroup.allKey;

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
    final switched = pairedNodeUid != match.first.nodeUid;
    pairedNodeUid = match.first.nodeUid;
    pairedHostName = match.first.displayName;
    if (selectedMachineFilter != 'all') {
      selectedMachineFilter = pairedNodeUid!;
    }
    if (switched) {
      selectedProjectFilter = ProjectFilterGroup.allKey;
      tools = List<ToolBadge>.from(_toolsByMachine[pairedNodeUid!] ?? const []);
      projects = List<ProjectItem>.from(_projectsByMachine[pairedNodeUid!] ?? const []);
      lastSyncLabel = match.first.unauthorized ? '无权访问（需重新配对）' : '等待同步';
    }
    await _saveMachinesToPrefs();
    _scheduleSaveWorkspaceCache();
    notifyListeners();
    await syncNode();
  }

  List<ToolBadge> toolsForMachine(String? nodeUid) {
    final uid = nodeUid?.trim() ?? '';
    if (uid.isNotEmpty) {
      final cached = _toolsByMachine[uid];
      if (cached != null) return cached;
      if (uid == pairedNodeUid) return tools;
      return const <ToolBadge>[];
    }
    return tools;
  }

  ToolBadge? toolBadgeFor(String toolId, {String machineUid = ''}) {
    final uid = machineUid.trim();
    if (uid.isNotEmpty) {
      for (final t in toolsForMachine(uid)) {
        if (t.id == toolId) return t;
      }
    }
    for (final t in tools) {
      if (t.id == toolId) return t;
    }
    for (final list in _toolsByMachine.values) {
      for (final t in list) {
        if (t.id == toolId) return t;
      }
    }
    return null;
  }

  List<ProjectItem> projectsForTool(String toolId) =>
      projects.where((p) => p.toolId == toolId).toList();

  /// Persists the unsent composer draft for a specific session without triggering
  /// a full controller notification on every keystroke.
  void updateSessionDraft(String localId, String text, {bool immediate = false}) {
    if (localId.isEmpty) return;
    for (final s in sessions) {
      if (s.localId == localId) {
        if (s.draftText == text) return;
        s.draftText = text;
        _scheduleSaveWorkspaceCache(immediate: immediate);
        return;
      }
    }
    if (activeSession?.localId == localId && activeSession!.draftText != text) {
      activeSession!.draftText = text;
      _scheduleSaveWorkspaceCache(immediate: immediate);
    }
  }

  String? _pendingPairUid;
  Timer? _pairTimer;
  Timer? _pairRejectPollTimer;
  int _pairSentAtMs = 0;
  PairState pairState = PairState.idle;
  String pairMessage = '';
  int pairSuccessSeq = 0;
  String lastPairedHostName = '';
  final Set<String> _seenMessageKeys = {};

  bool get isPaired => pairedNodeUid != null && pairedNodeUid!.isNotEmpty;


  final Map<String, Completer<RemoteDirListing>> _fsPending = {};
  final Map<String, Completer<RemoteFileContent>> _fileReadPending = {};
  final Set<String> _launchingTools = {};
  final Map<String, Timer> _launchTimers = {};
  final Set<String> _loggingInTools = {};
  final Map<String, Timer> _loginTimers = {};

  void _emitChange() => notifyListeners();

  @override
  void dispose() {
    _cacheSaveTimer?.cancel();
    _syncTimeoutTimer?.cancel();
    for (final t in _historyTimers.values) { t.cancel(); }
    _historyTimers.clear();
    _clearAllDeliveryAckTimers();
    _pairTimer?.cancel();
    _pairRejectPollTimer?.cancel();
    for (final t in _updateTimers.values) { t.cancel(); }
    _updateTimers.clear();
    for (final t in _launchTimers.values) { t.cancel(); }
    _launchTimers.clear();
    _launchingTools.clear();
    for (final t in _loginTimers.values) { t.cancel(); }
    _loginTimers.clear();
    _loggingInTools.clear();
    _sub?.cancel();
    _connSub?.cancel();
    _presenceSub?.cancel();
    _noticeCtrl.close();
    _sdk.dispose();
    super.dispose();
  }
}
