part of '../src/pocket_controller.dart';

extension PocketAuthPairingExtension on PocketController {
  Future<void> bootstrap() async {
    busy = true;
    initializing = true;
    _emitChange();
    try {
      final prefs = await SharedPreferences.getInstance();
      localeMode = AppLocaleMode.fromStorage(prefs.getString('app_locale_mode'));
      themeMode = AppThemeMode.fromStorage(prefs.getString('app_theme_mode'));
      notifyBannerEnabled = prefs.getBool('notify_banner_enabled') ?? true;
      notifySoundEnabled = prefs.getBool('notify_sound_enabled') ?? true;
      notifyHapticEnabled = prefs.getBool('notify_haptic_enabled') ?? true;
      sdkVersion = _sdk.sdkVersion();
      final effSecret = _clientSecretOverride ?? PocketController._clientSecret;
      if (effSecret.isEmpty) {
        statusBanner = l10n.t(
          '缺少 IM_CLIENT_SECRET（请通过 --dart-define 传入）',
          'Missing IM_CLIENT_SECRET (pass via --dart-define)',
        );
        initializing = false;
        busy = false;
        _emitChange();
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
        _emitChange();
      }

      final docs = await _resolveAppDocsDir();
      final storageDir = '${docs.path}/agent_pocket_sdk';
      await Directory(storageDir).create(recursive: true);

      await _sdk.initialize(
        storageDir: storageDir,
        appId: PocketController._appId,
        clientSecret: effSecret,
        navUrl: PocketController._navUrl,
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
      _emitChange();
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
      _emitChange();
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
          _emitChange();
        }
        return;
      }
      if (outcome == EnsureConnectionOutcome.recovered) {
        relayReady = true;
        sdkAvailability = SdkAvailability.online;
        _emitChange();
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
    _emitChange();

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
        _emitChange();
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
      _emitChange();
      return;
    }
    busy = true;
    authError = '';
    _emitChange();
    try {
      await _completeSignIn(acc, password, createIfMissing: false);
    } catch (e) {
      authError = '登录失败：$e';
    } finally {
      busy = false;
      _emitChange();
    }
  }

  Future<void> registerWithAccount(String account, String password) async {
    final acc = account.trim();
    if (acc.length < 3 || password.length < 6) {
      authError = '账号至少 3 位，密码至少 6 位';
      _emitChange();
      return;
    }
    busy = true;
    authError = '';
    _emitChange();
    try {
      await _sdk.connect();
      await _sdk.createUser(acc, password, acc);
      await _completeSignIn(acc, password, createIfMissing: false);
    } catch (e) {
      authError = '注册失败：$e';
    } finally {
      busy = false;
      _emitChange();
    }
  }

  Future<void> signOut() async {
    await flushWorkspaceCache();
    _syncTimeoutTimer?.cancel();
    for (final t in _historyTimers.values) {
      t.cancel();
    }
    _historyTimers.clear();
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
    selectedProjectFilter = ProjectFilterGroup.allKey;
    machines.clear();
    pairedNodeUid = null;
    pairedHostName = null;
    tools = [];
    projects = [];
    sessions.clear();
    activeSession = null;
    authError = '';
    statusBanner = '已退出登录';
    _emitChange();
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
    _emitChange();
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
      _emitChange();
    });
  }

  Future<void> pairWithCode(String rawInput) async {
    final trimmed = rawInput.trim().toUpperCase();
    final idx = trimmed.indexOf('-');
    if (idx <= 0 || idx >= trimmed.length - 1) {
      pairState = PairState.failed;
      pairMessage = '配对码格式应为 {电脑ID}-{6位码}，例如 WU2XSR4A-R4BG5N';
      statusBanner = pairMessage;
      _emitChange();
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
    _emitChange();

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
      _emitChange();
    }
  }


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

  Future<RemoteFileContent> readRemoteFile({
    required String path,
    String cwd = '',
    String? machineUid,
  }) async {
    final targetUid =
        (machineUid != null && machineUid.isNotEmpty) ? machineUid : pairedNodeUid;
    if (targetUid == null || targetUid.isEmpty) {
      return RemoteFileContent(ok: false, path: path, name: '', error: l10n.t('未连接电脑', 'Computer not connected'));
    }
    final reqId = 'fsr_${DateTime.now().millisecondsSinceEpoch}';
    final completer = Completer<RemoteFileContent>();
    _fileReadPending[reqId] = completer;
    await _sdk.sendCustom(
      toUid: targetUid,
      envelope: {
        'v': 1,
        'kind': 'fs.read',
        'id': reqId,
        'path': path,
        if (cwd.isNotEmpty) 'cwd': cwd,
      },
      needPersist: false,
    );
    try {
      return await completer.future.timeout(const Duration(seconds: 12));
    } on TimeoutException {
      return RemoteFileContent(
        ok: false,
        path: path,
        name: '',
        error: l10n.t('读取超时，请确认电脑在线', 'Timed out reading file; check computer connection'),
      );
    } finally {
      _fileReadPending.remove(reqId);
    }
  }

  Future<void> syncNode({bool silent = false}) async {
    if (!isPaired) return;
    if (!relayReady) {
      syncing = false;
      _syncTimeoutTimer?.cancel();
      _emitChange();
      return;
    }
    if (!silent) {
      syncing = true;
      _armSyncTimeout();
      _emitChange();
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
        _emitChange();
      }
    }
  }


  bool isLaunchingTool(String toolId) => _launchingTools.contains(toolId);
  bool isLoggingInTool(String toolId) => _loggingInTools.contains(toolId);

  Future<void> loginTool(String toolId) async {
    if (!isPaired || !relayReady || toolId.isEmpty) return;
    if (_loggingInTools.contains(toolId)) return;
    _loggingInTools.add(toolId);
    _loginTimers.remove(toolId)?.cancel();
    _loginTimers[toolId] = Timer(const Duration(seconds: 15), () {
      _loginTimers.remove(toolId);
      if (_loggingInTools.remove(toolId)) {
        _emitChange();
      }
    });
    _emitChange();
    try {
      await _sdk.sendCustom(
        toUid: pairedNodeUid!,
        envelope: {
          'v': 1,
          'kind': 'tool.login',
          'id': 'login_${toolId}_${DateTime.now().millisecondsSinceEpoch}',
          'tool': toolId,
        },
        needPersist: true,
      );
    } catch (e) {
      _loginTimers.remove(toolId)?.cancel();
      _loggingInTools.remove(toolId);
      statusBanner = '发起授权指令发送失败: $e';
      _emitChange();
    }
  }

  Future<void> launchTool(String toolId) async {
    if (!isPaired || !relayReady || toolId.isEmpty) return;
    if (_launchingTools.contains(toolId)) return;
    _launchingTools.add(toolId);
    _launchTimers.remove(toolId)?.cancel();
    _launchTimers[toolId] = Timer(const Duration(seconds: 12), () {
      _launchTimers.remove(toolId);
      if (_launchingTools.remove(toolId)) {
        _emitChange();
      }
    });
    _emitChange();
    try {
      await _sdk.sendCustom(
        toUid: pairedNodeUid!,
        envelope: {
          'v': 1,
          'kind': 'tool.launch',
          'id': 'launch_${toolId}_${DateTime.now().millisecondsSinceEpoch}',
          'tool': toolId,
        },
        needPersist: true,
      );
    } catch (e) {
      _launchTimers.remove(toolId)?.cancel();
      _launchingTools.remove(toolId);
      statusBanner = '启动指令发送失败: $e';
      _emitChange();
    }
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
    selectedProjectFilter = ProjectFilterGroup.allKey;
    }

    var switchedToNext = false;
    if (machines.isEmpty) {
      pairedNodeUid = null;
      pairedHostName = null;
      selectedMachineFilter = 'all';
    selectedProjectFilter = ProjectFilterGroup.allKey;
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
    _emitChange();
    if (switchedToNext) {
      await syncNode();
    }
  }

}
