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
import '../application/relay_lifecycle_monitor.dart';
import '../domain/pairing_qr_parser.dart';
import '../infrastructure/logging/app_diag_logger.dart';

export '../domain/im_relay_port.dart'
    show ChatAttachment, MediaSendResult, MediaUploadProgress, MediaUploadStatus, OutgoingAttachment, PrivateMediaKind;
export '../domain/pairing_qr_parser.dart';

part '../domain/pocket_models.dart';
part '../application/pocket_auth_pairing.dart';
part '../application/pocket_remote_ops.dart';
part '../application/pocket_session_actions.dart';
part '../application/pocket_media_actions.dart';
part '../application/pocket_interaction_sync.dart';
part '../application/pocket_incoming_handler.dart';
part '../application/pocket_workspace_sync_parser.dart';
part '../application/pocket_project_filter.dart';
part '../application/pocket_delivery_tracker.dart';
part '../application/pocket_machine_update.dart';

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
    @visibleForTesting Duration updateCommandTimeout = const Duration(seconds: 90),
    @visibleForTesting Duration updateRestartGraceTimeout = const Duration(seconds: 25),
  })  : _sdk = sdk ?? ImSdkFfi(),
        _docsDirProvider = docsDirProvider,
        _clientSecretOverride = clientSecretOverride,
        _deliveryAckTimeout = deliveryAckTimeout,
        _updateCommandTimeout = updateCommandTimeout,
        _updateRestartGraceTimeout = updateRestartGraceTimeout;

  final ImRelaySdk _sdk;
  final Future<Directory> Function()? _docsDirProvider;
  final String? _clientSecretOverride;
  final Duration _deliveryAckTimeout;
  final Duration _updateCommandTimeout;
  final Duration _updateRestartGraceTimeout;
  Directory? _appDocsDirCache;
  Timer? _cacheSaveTimer;
  Timer? _syncTimeoutTimer;
  final Map<String, Timer> _historyTimers = <String, Timer>{};
  final Map<String, Timer> _historyDebounceTimers = <String, Timer>{};
  final Map<String, int> _lastHistorySendMs = <String, int>{};
  final Map<String, Timer> _deliveryAckTimers = <String, Timer>{};
  final _ApprovalSyncState _approvalSync = _ApprovalSyncState();
  Future<void>? _activeCacheWrite;
  bool _cacheWriteDirty = false;
  String _loadedCacheUid = '';
  StreamSubscription<CustomMessageEvent>? _sub;
  StreamSubscription<ConnectionSnapshot>? _connSub;
  StreamSubscription<ContactPresenceEvent>? _presenceSub;
  final AppDiagLogger _diagLogger = AppDiagLogger();
  RelayLifecycleMonitor? _relayLifecycle;
  int? _backgroundedAtMs;
  Future<void>? _presenceRefreshInFlight;
  final Map<String, int> _lastNodeSyncSentMs = <String, int>{};
  final Map<String, int> _historyReqSentAtMs = <String, int>{};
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
    if (relayReady &&
        (sdkAvailability == SdkAvailability.online ||
            sdkAvailability == SdkAvailability.degraded)) {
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
  final Map<String, Timer> _updateRestartGraceTimers = {};
  final Map<String, _MachineVersionSnapshot> _updatePreSnapshots = {};

  void _notifyNewReply(
    PocketSession target,
    String preview, {
    bool isQuestion = false,
    bool isApproval = false,
    int? eventTimeMs,
    bool suppressStaleAlert = false,
  }) {
    if (isApproval && !target.hasPendingApproval) return;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final effectiveMs =
        (eventTimeMs != null && eventTimeMs > 0) ? eventTimeMs : nowMs;
    final isStale = suppressStaleAlert && (nowMs - effectiveMs) > 5 * 60 * 1000;
    final clean = stripMarkdownForPreview(preview);
    final previewSnippet =
        clean.length > 60 ? '${clean.substring(0, 60)}...' : clean;
    if (effectiveMs >= target.updatedAtMs || target.lastPreview.isEmpty) {
      target.lastPreview = previewSnippet;
    }
    if (effectiveMs >= target.updatedAtMs) {
      target.updatedAtMs = effectiveMs;
      target.updatedAt = _formatEventTimeLabel(effectiveMs);
    }
    _sortSessionsByRecent();
    if (isStale) return;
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
    if (relayReady &&
        (sdkAvailability == SdkAvailability.online ||
            sdkAvailability == SdkAvailability.degraded)) {
      return true;
    }
    if (!sdkInitialized || !isSignedIn) return false;
    syncing = true;
    _armSyncTimeout();
    notifyListeners();
    final sw = Stopwatch()..start();
    try {
      // IM_CHECK_MANUAL_RETRY (2) interrupts SDK nav/reconnect backoff immediately.
      final outcome = await _sdk.ensureConnection(reason: 2, timeoutMs: 10000);
      sw.stop();
      _traceLog(
        'relay',
        'manualEnsure outcome=${outcome.name} elapsed=${sw.elapsedMilliseconds}ms',
      );
      if (outcome == EnsureConnectionOutcome.healthy ||
          outcome == EnsureConnectionOutcome.recovered) {
        relayReady = true;
        sdkAvailability = SdkAvailability.online;
        _relayLifecycle?.onOnlineStateChanged(true);
        notifyListeners();
        return true;
      }
    } catch (e) {
      sw.stop();
      _traceLog(
        'relay',
        'manualEnsure error after ${sw.elapsedMilliseconds}ms: $e',
      );
    }
    syncing = false;
    _syncTimeoutTimer?.cancel();
    lastSyncLabel = '中转连接已断开';
    statusBanner = '中转连接已断开，请检查网络后重试';
    _relayLifecycle?.scheduleRecoveryIfNeeded();
    notifyListeners();
    return false;
  }

  Future<void> syncVisibleMachines({bool silent = false}) async {
    if (!await _ensureRelayForManualSync()) return;
    unawaited(refreshMachinePresence());
    if (selectedMachineFilter == 'all' && machines.length > 1) {
      if (!silent) {
        syncing = true;
        _armSyncTimeout();
        notifyListeners();
      }
      try {
        final now = DateTime.now().millisecondsSinceEpoch;
        final futures = <Future<void>>[];
        for (final m in machines) {
          if (silent && !_shouldSendAutoNodeSync(m.nodeUid, now)) continue;
          _lastNodeSyncSentMs[m.nodeUid] = now;
          futures.add(_sdk.sendCustom(
            toUid: m.nodeUid,
            envelope: _buildNodeSyncEnvelope(m.nodeUid, force: !silent, nowMs: now),
            needPersist: false,
          ));
        }
        if (futures.isNotEmpty) {
          await Future.wait(futures);
        }
      } catch (e) {
        if (!silent) {
          syncing = false;
          _syncTimeoutTimer?.cancel();
          statusBanner = '同步失败: $e';
          notifyListeners();
        }
      }
      return;
    }
    await syncNode(silent: silent);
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
      'tools_by_machine': _toolsByMachine.map(
        (k, v) => MapEntry(k, v.map((t) => t.toJson()).toList()),
      ),
      'projects': projects.map((p) => p.toJson()).toList(),
      'projects_by_machine': _projectsByMachine.map(
        (k, v) => MapEntry(k, v.map((p) => p.toJson()).toList()),
      ),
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

      final rawToolsByMachine = data['tools_by_machine'];
      if (rawToolsByMachine is Map) {
        rawToolsByMachine.forEach((k, v) {
          final key = k.toString().trim();
          if (key.isNotEmpty && v is List && !_toolsByMachine.containsKey(key)) {
            final parsed = v
                .whereType<Map>()
                .map((e) => ToolBadge.fromJson(Map<String, dynamic>.from(e)))
                .where((t) => t.id.isNotEmpty)
                .toList();
            if (parsed.isNotEmpty) _toolsByMachine[key] = parsed;
          }
        });
      }
      final rawTools = data['tools'];
      if (rawTools is List && tools.isEmpty) {
        _parseTools(rawTools);
        if (pairedNodeUid != null &&
            pairedNodeUid!.isNotEmpty &&
            tools.isNotEmpty &&
            !_toolsByMachine.containsKey(pairedNodeUid)) {
          _toolsByMachine[pairedNodeUid!] = List<ToolBadge>.from(tools);
        }
      }
      final rawProjectsByMachine = data['projects_by_machine'];
      if (rawProjectsByMachine is Map) {
        rawProjectsByMachine.forEach((k, v) {
          final key = k.toString().trim();
          if (key.isNotEmpty && v is List && !_projectsByMachine.containsKey(key)) {
            final parsed = v
                .whereType<Map>()
                .map((e) => ProjectItem.fromJson(Map<String, dynamic>.from(e)))
                .where((p) => p.id.isNotEmpty)
                .toList();
            if (parsed.isNotEmpty) _projectsByMachine[key] = parsed;
          }
        });
      }
      final rawProjects = data['projects'];
      if (rawProjects is List && projects.isEmpty) {
        _parseProjects(rawProjects);
        if (pairedNodeUid != null &&
            pairedNodeUid!.isNotEmpty &&
            projects.isNotEmpty &&
            !_projectsByMachine.containsKey(pairedNodeUid)) {
          _projectsByMachine[pairedNodeUid!] = List<ProjectItem>.from(projects);
        }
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

  void _emitChange() {
    _reconcileMachineUpdateTimers();
    notifyListeners();
  }

  @override
  void dispose() {
    _cacheSaveTimer?.cancel();
    _syncTimeoutTimer?.cancel();
    for (final t in _historyTimers.values) { t.cancel(); }
    _historyTimers.clear();
    for (final t in _historyDebounceTimers.values) { t.cancel(); }
    _historyDebounceTimers.clear();
    _lastHistorySendMs.clear();
    _clearAllDeliveryAckTimers();
    _pairTimer?.cancel();
    _pairRejectPollTimer?.cancel();
    _clearAllMachineUpdateTrackers();
    for (final t in _launchTimers.values) { t.cancel(); }
    _launchTimers.clear();
    _launchingTools.clear();
    for (final t in _loginTimers.values) { t.cancel(); }
    _loginTimers.clear();
    _loggingInTools.clear();
    _sub?.cancel();
    _connSub?.cancel();
    _presenceSub?.cancel();
    _relayLifecycle?.dispose();
    _relayLifecycle = null;
    _diagLogger.dispose();
    _noticeCtrl.close();
    _sdk.dispose();
    super.dispose();
  }
}
