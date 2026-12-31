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
      await _diagLogger.attachDirectory(docs);
      final storageDir = '${docs.path}/agent_pocket_sdk';
      await Directory(storageDir).create(recursive: true);

      await _sdk.initialize(
        storageDir: storageDir,
        appId: PocketController._appId,
        clientSecret: effSecret,
        navUrl: PocketController._navUrl,
      );
      final Object rawSdk = _sdk;
      if (rawSdk is SystemNetworkAwareRelay) {
        _diagLogger.attachNativeWriter(rawSdk.appendRelayLog);
      }
      sdkInitialized = true;
      _connSub = _sdk.connectionSnapshots.listen(_onConnectionSnapshot);
      _sub = _sdk.customMessages.listen(_onIncomingCustom);
      _presenceSub = _sdk.presenceEvents.listen(_onContactPresence);
      _initRelayLifecycleMonitor();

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

  static const int _kAutoNodeSyncCooldownMs = 2500;

  bool _shouldSendAutoNodeSync(String nodeUid, int nowMs) {
    final prev = _lastNodeSyncSentMs[nodeUid];
    return prev == null || (nowMs - prev) >= _kAutoNodeSyncCooldownMs;
  }

  Map<String, dynamic> _buildNodeSyncEnvelope(
    String nodeUid, {
    required bool force,
    required int nowMs,
  }) {
    PairedMachine? machine;
    for (final m in machines) {
      if (m.nodeUid == nodeUid) {
        machine = m;
        break;
      }
    }
    final hasCachedTools = (_toolsByMachine[nodeUid]?.isNotEmpty ?? false);
    final hasCachedProjects = (_projectsByMachine[nodeUid]?.isNotEmpty ?? false);
    return {
      'v': 1,
      'kind': 'node.sync',
      'id': 'sync_${nodeUid}_$nowMs',
      'force': force,
      if (!force && machine != null) ...{
        if (machine.metaSig.isNotEmpty) 'meta_sig': machine.metaSig,
        if (machine.toolsSig.isNotEmpty && hasCachedTools) 'tools_sig': machine.toolsSig,
        if (machine.projectsSig.isNotEmpty && hasCachedProjects)
          'projects_sig': machine.projectsSig,
        if (machine.sessionsSig.isNotEmpty) 'sessions_sig': machine.sessionsSig,
      },
    };
  }

  void _traceLog(String tag, String msg) {
    _diagLogger.log(tag, msg);
  }

  void _initRelayLifecycleMonitor() {
    _relayLifecycle?.dispose();
    final monitor = RelayLifecycleMonitor(
      onSystemNetworkChanged: (available) {
        final Object sdk = _sdk;
        if (sdk is SystemNetworkAwareRelay) {
          sdk.setSystemNetworkAvailable(available);
        }
      },
      onTriggerEnsure: (reason) => _runEnsureAndRecover(
        reason: reason,
        timeoutMs: 10000,
        label: 'lifecycle',
      ),
      isOnline: () =>
          relayReady &&
          (sdkAvailability == SdkAvailability.online ||
              sdkAvailability == SdkAvailability.degraded),
      isSignedIn: () => isSignedIn,
      log: _traceLog,
    );
    _relayLifecycle = monitor;
    unawaited(monitor.start());
  }

  void _onConnectionSnapshot(ConnectionSnapshot snap) {
    final prevAvail = sdkAvailability;
    final prevReady = relayReady;
    final prevAttempt = reconnectAttempt;
    sdkAvailability = snap.availability;
    reconnectAttempt = snap.reconnectAttempt;
    _traceLog(
      'relay',
      'snapshot avail=${snap.availability.name} transport=${snap.transport} '
      'phase=${snap.phase} session=${snap.sessionState} '
      'reconnActive=${snap.reconnectActive} attempt=${snap.reconnectAttempt} '
      'lastDisc=${snap.lastDisconnect} prevReady=$prevReady',
    );
    if (snap.isOnline && phoneUid.isNotEmpty) {
      relayReady = true;
      reconnectAttempt = 0;
      statusBanner = isPaired
          ? '已在线 · 已绑定 ${pairedHostName ?? pairedNodeUid}'
          : '已在线（$phoneUid）· 请连接电脑';
      if (!prevReady) {
        unawaited(refreshMachinePresence(ensureFriends: true));
        unawaited(syncMachinesFromContacts());
        if (isPaired) {
          unawaited(syncVisibleMachines(silent: true));
          unawaited(_pullMissedCustomMessages());
        }
      }
    } else if (snap.availability == SdkAvailability.connecting) {
      if (phoneUid.isNotEmpty) {
        relayReady = false;
        statusBanner = '正在连接中转服务…';
      }
    } else if (snap.availability == SdkAvailability.reconnecting) {
      if (phoneUid.isNotEmpty) {
        relayReady = false;
        statusBanner = '网络波动，SDK 正在自动重连…';
      }
    } else if (snap.availability == SdkAvailability.offline ||
        snap.availability == SdkAvailability.suspended) {
      if (phoneUid.isNotEmpty) {
        relayReady = false;
        statusBanner = '连接已断开，等待恢复…';
      }
    }
    _relayLifecycle?.onOnlineStateChanged(snap.isOnline && phoneUid.isNotEmpty);
    if (prevAvail != sdkAvailability ||
        prevReady != relayReady ||
        prevAttempt != reconnectAttempt) {
      _emitChange();
    }
  }

  Future<void> _pullMissedCustomMessages() async {
    if (!relayReady || machines.isEmpty) return;
    final Object sdk = _sdk;
    if (sdk is! OfflineCustomPullRelay) return;
    final needBootstrap = machines.any((m) => m.lastCustomSeq <= 0);
    final convMaxByTarget = <String, int>{};
    if (needBootstrap) {
      try {
        final rows = await _sdk.refreshConversations();
        for (final r in rows) {
          if (r.targetId.isNotEmpty && r.convMaxSeq > 0) {
            convMaxByTarget[r.targetId] = r.convMaxSeq;
          }
        }
      } catch (e) {
        _traceLog('sync', 'pullMissed bootstrap refreshConversations failed: $e');
      }
    }
    var prefsDirty = false;
    for (final m in List<PairedMachine>.from(machines)) {
      if (m.nodeUid.isEmpty) continue;
      int afterSeq = m.lastCustomSeq;
      if (afterSeq <= 0) {
        final maxSeq = convMaxByTarget[m.nodeUid] ?? 0;
        if (maxSeq <= 0) continue;
        afterSeq = maxSeq > 30 ? maxSeq - 30 : 0;
        m.lastCustomSeq = maxSeq;
        prefsDirty = true;
      }
      final reqId = sdk.pullCustomMessages(
        peerUid: m.nodeUid,
        conversationId: m.conversationId,
        lastConvSeq: afterSeq,
        limit: 50,
      );
      _traceLog(
        'sync',
        'pull missed custom to=${m.nodeUid} afterSeq=$afterSeq reqId=$reqId',
      );
    }
    if (prefsDirty) {
      unawaited(_saveMachinesToPrefs());
    }
  }

  void _onContactPresence(ContactPresenceEvent ev) {
    if (ev.userId.isEmpty) return;
    var changed = false;
    for (final m in machines) {
      if (m.nodeUid == ev.userId && m.online != ev.isOnline) {
        m.online = ev.isOnline;
        changed = true;
      }
    }
    _traceLog(
      'presence',
      'push uid=${ev.userId} online=${ev.isOnline} changed=$changed',
    );
    if (changed) _emitChange();
  }

  Future<void> refreshMachinePresence({bool ensureFriends = false}) async {
    if (!relayReady || machines.isEmpty) return;
    final inFlight = _presenceRefreshInFlight;
    if (inFlight != null) return inFlight;
    final uids = machines.map((m) => m.nodeUid).where((id) => id.isNotEmpty).toList();
    if (uids.isEmpty) return;
    final task = () async {
      final sw = Stopwatch()..start();
      try {
        final statuses = await _sdk.batchCheckOnlineStatus(uids);
        sw.stop();
        var changed = false;
        for (final m in machines) {
          final next = statuses[m.nodeUid];
          if (next != null && m.online != next) {
            m.online = next;
            changed = true;
          }
        }
        _traceLog(
          'presence',
          'batchCheckOnlineStatus(${uids.length}) '
          'elapsed=${sw.elapsedMilliseconds}ms result=$statuses changed=$changed',
        );
        if (changed) _emitChange();
      } catch (e) {
        sw.stop();
        _traceLog(
          'presence',
          'batchCheckOnlineStatus(${uids.length}) '
          'failed after ${sw.elapsedMilliseconds}ms: $e',
        );
      } finally {
        _presenceRefreshInFlight = null;
      }
    }();
    _presenceRefreshInFlight = task;
    return task;
  }

  static const int _kStaleBackgroundMs = 40 * 1000;

  /// Called when the app returns to foreground. Lets `im_net_sdk` verify or
  /// transparently recover its persistent connection without forcing re-login.
  Future<void> onAppResumed({@visibleForTesting int? nowMsOverride}) async {
    _relayLifecycle?.setForeground(true);
    if (!sdkInitialized || !isSignedIn) return;
    final nowMs = nowMsOverride ?? DateTime.now().millisecondsSinceEpoch;
    final bgAt = _backgroundedAtMs;
    _backgroundedAtMs = null;
    final bgDurationMs = bgAt != null && nowMs >= bgAt ? (nowMs - bgAt) : 0;
    final needsRecoveryUi = bgDurationMs >= _kStaleBackgroundMs ||
        (sdkAvailability != SdkAvailability.online &&
            sdkAvailability != SdkAvailability.degraded);
    if (needsRecoveryUi) {
      relayReady = false;
      sdkAvailability = SdkAvailability.reconnecting;
      statusBanner = '正在恢复中转连接…';
      _emitChange();
    }
    _traceLog(
      'relay',
      'onAppResumed bgDuration=${bgDurationMs}ms needsRecoveryUi=$needsRecoveryUi',
    );
    await _relayLifecycle?.refreshSystemNetwork();
    final ok = await _runEnsureAndRecover(
      reason: 0,
      timeoutMs: 10000,
      label: 'onAppResumed',
    );
    if (!ok) {
      _relayLifecycle?.scheduleRecoveryIfNeeded();
    }
  }

  void onAppBackgrounded({
    bool markSuspended = false,
    @visibleForTesting int? nowMsOverride,
  }) {
    if (markSuspended) {
      _backgroundedAtMs ??= nowMsOverride ?? DateTime.now().millisecondsSinceEpoch;
    }
    _relayLifecycle?.setForeground(false);
    unawaited(flushWorkspaceCache());
    unawaited(_diagLogger.flush());
  }

  Future<bool> _runEnsureAndRecover({
    required int reason,
    required int timeoutMs,
    required String label,
  }) async {
    if (!sdkInitialized || !isSignedIn) return false;
    final sw = Stopwatch()..start();
    _traceLog(
      'relay',
      '$label start reason=$reason relayReady=$relayReady avail=${sdkAvailability.name}',
    );
    try {
      final outcome = await _sdk.ensureConnection(reason: reason, timeoutMs: timeoutMs);
      sw.stop();
      _traceLog(
        'relay',
        '$label ensureConnection outcome=${outcome.name} '
        'elapsed=${sw.elapsedMilliseconds}ms',
      );
      if (outcome == EnsureConnectionOutcome.healthy) {
        if (!relayReady) {
          relayReady = true;
          sdkAvailability = SdkAvailability.online;
          _emitChange();
        }
        _relayLifecycle?.onOnlineStateChanged(true);
        unawaited(refreshMachinePresence());
        unawaited(syncMachinesFromContacts());
        final active = activeSession;
        if (isViewingDetail && active != null && active.runtimeSessionId.isNotEmpty) {
          unawaited(_requestSessionHistory(
            active,
            showLoading: active.messages.isEmpty,
            coalesce: active.messages.isNotEmpty,
          ));
        }
        return true;
      }
      if (outcome == EnsureConnectionOutcome.recovered) {
        // `_onConnectionSnapshot` already triggered presence + node.sync if it
        // transitioned `!prevReady && snap.isOnline` during ensureConnection.
        final alreadySyncedBySnapshot = relayReady;
        if (!relayReady) {
          relayReady = true;
          sdkAvailability = SdkAvailability.online;
          _emitChange();
        }
        _relayLifecycle?.onOnlineStateChanged(true);
        if (!alreadySyncedBySnapshot) {
          unawaited(refreshMachinePresence());
          if (isPaired) {
            unawaited(syncNode(silent: true));
          }
        }
        unawaited(syncMachinesFromContacts());
        final active = activeSession;
        if (isViewingDetail && active != null && active.runtimeSessionId.isNotEmpty) {
          unawaited(_requestSessionHistory(
            active,
            showLoading: active.messages.isEmpty,
            coalesce: active.messages.isNotEmpty,
          ));
        }
        return true;
      }
      return false;
    } catch (e) {
      sw.stop();
      _traceLog(
        'relay',
        '$label ensureConnection error after ${sw.elapsedMilliseconds}ms: $e',
      );
      return false;
    }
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
    final connSw = Stopwatch()..start();
    await _sdk.connect();
    connSw.stop();
    _traceLog('relay', 'bootstrap connect elapsed=${connSw.elapsedMilliseconds}ms');
    // Open local user DB after transport connect so opening a large im.db/signal
    // store never queues ahead of connect() on the single-threaded SDK executor.
    if (savedUid.isNotEmpty) {
      unawaited(_sdk.openUserDb(savedUid));
    }
    AuthSessionResult? session;
    final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;

    // 1) Fast path: reuse non-expired access token via im_sdk_user_auth_token.
    if (accessToken.isNotEmpty && (expiresAt == 0 || expiresAt > nowSec + 60)) {
      final authSw = Stopwatch()..start();
      try {
        session = await _sdk.authWithToken(accessToken);
        authSw.stop();
        _traceLog('relay', 'authWithToken ok elapsed=${authSw.elapsedMilliseconds}ms');
      } catch (e) {
        authSw.stop();
        _traceLog('relay', 'authWithToken failed elapsed=${authSw.elapsedMilliseconds}ms: $e');
      }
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
        if (_isReservedMachineAccountPrefix(account)) {
          throw StateError('账号不能以 ap_node_ 或 pc_ 开头（系统电脑节点保留前缀）');
        }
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
      if (_isReservedMachineAccountPrefix(account)) {
        throw StateError('账号不能以 ap_node_ 或 pc_ 开头（系统电脑节点保留前缀）');
      }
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
    final privacyKey = 'im_friend_only_privacy_done_$phoneUid';
    if (prefs.getBool(privacyKey) != true) {
      unawaited(_sdk.configureFriendOnlyPrivacy().then((_) async {
        try {
          await prefs.setBool(privacyKey, true);
        } catch (_) {}
      }).catchError((_) {}));
    }

    unawaited(syncMachinesFromContacts());
    unawaited(refreshMachinePresence());
    unawaited(checkLatestConnectorRelease());

    if (isPaired) {
      unawaited(syncNode(silent: true));
    }
  }

  /// Syncs paired computers across devices using the IM server's verified friend list
  /// (pairing is completed by verified friend request, so contacts == paired computers).
  Future<void> syncMachinesFromContacts() async {
    if (!relayReady || phoneUid.isEmpty) return;
    final sw = Stopwatch()..start();
    try {
      final contacts = await _sdk.listContacts();
      sw.stop();
      final validContacts = contacts
          .where((c) => c.userId.isNotEmpty && c.userId != phoneUid)
          .toList();
      _traceLog(
        'contacts',
        'listContacts count=${validContacts.length} elapsed=${sw.elapsedMilliseconds}ms',
      );
      if (validContacts.isEmpty) return;

      var changed = false;
      final addedUids = <String>[];
      for (final c in validContacts) {
        final displayName = c.nickname.startsWith('PC-') && c.nickname.length > 3
            ? c.nickname.substring(3)
            : (c.nickname.isNotEmpty ? c.nickname : '电脑 ${c.userId}');
        final cleanRemark = c.remark.trim();
        final idx = machines.indexWhere((m) => m.nodeUid == c.userId);
        if (idx >= 0) {
          final m = machines[idx];
          if (c.online && !m.online) {
            m.online = true;
            changed = true;
          }
          if (m.hostName == '电脑 ${c.userId}' && displayName != m.hostName) {
            m.hostName = displayName;
            changed = true;
          }
          if (m.remark != cleanRemark) {
            _traceLog(
              'contacts',
              'remark sync uid=${m.nodeUid} prev="${m.remark}" next="$cleanRemark"',
            );
            m.remark = cleanRemark;
            changed = true;
            for (final s in sessions) {
              if (s.machineUid == m.nodeUid) {
                s.machineName = m.displayName;
              }
            }
            if (pairedNodeUid == m.nodeUid) {
              pairedHostName = m.displayName;
            }
          }
        } else {
          _traceLog(
            'contacts',
            'discovered machine uid=${c.userId} host="$displayName" remark="$cleanRemark"',
          );
          machines.add(PairedMachine(
            nodeUid: c.userId,
            hostName: displayName,
            remark: cleanRemark,
            online: c.online,
          ));
          addedUids.add(c.userId);
          changed = true;
        }
      }

      if ((pairedNodeUid == null || pairedNodeUid!.isEmpty) &&
          machines.isNotEmpty) {
        pairedNodeUid = machines.first.nodeUid;
        pairedHostName = machines.first.displayName;
        changed = true;
      }

      if (changed) {
        await _saveMachinesToPrefs();
        _emitChange();
      }
      if (addedUids.isNotEmpty) {
        unawaited(refreshMachinePresence());
      }

      final ts = DateTime.now().millisecondsSinceEpoch;
      for (final m in machines) {
        if (m.nodeUid == pairedNodeUid && addedUids.isEmpty) continue;
        if (!_shouldSendAutoNodeSync(m.nodeUid, ts)) continue;
        _lastNodeSyncSentMs[m.nodeUid] = ts;
        unawaited(_sdk
            .sendCustom(
              toUid: m.nodeUid,
              envelope: _buildNodeSyncEnvelope(m.nodeUid, force: false, nowMs: ts),
              needPersist: false,
            )
            .catchError((_) {}));
      }
    } catch (e) {
      sw.stop();
      _traceLog(
        'contacts',
        'syncMachinesFromContacts failed after ${sw.elapsedMilliseconds}ms: $e',
      );
      // Non-fatal: keep local machine cache if contact sync fails.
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

  static bool _isReservedMachineAccountPrefix(String account) {
    final lower = account.trim().toLowerCase();
    return lower.startsWith('ap_node_') || lower.startsWith('pc_');
  }

  Future<void> registerWithAccount(String account, String password) async {
    final acc = account.trim();
    if (acc.length < 3 || password.length < 6) {
      authError = '账号至少 3 位，密码至少 6 位';
      _emitChange();
      return;
    }
    if (_isReservedMachineAccountPrefix(acc)) {
      authError = '账号不能以 ap_node_ 或 pc_ 开头（系统电脑节点保留前缀）';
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
    _pairTimer?.cancel();
    _pairTimer = null;
    _pairRejectPollTimer?.cancel();
    _pairRejectPollTimer = null;
    _pendingPairUid = null;
    pairState = PairState.idle;
    pairMessage = '';
    lastPairedHostName = '';
    for (final t in _historyTimers.values) {
      t.cancel();
    }
    _historyTimers.clear();
    for (final t in _historyDebounceTimers.values) {
      t.cancel();
    }
    _historyDebounceTimers.clear();
    _lastHistorySendMs.clear();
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
    _toolsByMachine.clear();
    _projectsByMachine.clear();
    sessions.clear();
    activeSession = null;
    _pairTimer?.cancel();
    _pairTimer = null;
    _pendingPairUid = null;
    pairState = PairState.idle;
    pairMessage = '';
    lastPairedHostName = '';
    authError = '';
    statusBanner = '已退出登录';
    _emitChange();
  }

  void clearPairFeedback() {
    if (pairState == PairState.connecting) return;
    if (pairState == PairState.idle && pairMessage.isEmpty) return;
    pairState = PairState.idle;
    pairMessage = '';
    _emitChange();
  }

  void cancelPairing() {
    _pairTimer?.cancel();
    _pairTimer = null;
    _pairRejectPollTimer?.cancel();
    _pairRejectPollTimer = null;
    _pendingPairUid = null;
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
      _pairRejectPollTimer?.cancel();
      _pairRejectPollTimer = null;
      _pendingPairUid = null;
      busy = false;
      pairState = PairState.timeout;
      pairMessage = '连接超时（电脑 $uid 未响应）。请确认电脑已运行 agent-pocket start（或 agent-pocket up），且配对码未过期后重试。';
      statusBanner = pairMessage;
      _emitChange();
    });
  }

  void _startPairRejectPoll(String uid, String code) {
    _pairRejectPollTimer?.cancel();
    _pairRejectPollTimer = Timer.periodic(const Duration(milliseconds: 1200), (_) {
      if (pairState != PairState.connecting || _pendingPairUid != uid) {
        _pairRejectPollTimer?.cancel();
        _pairRejectPollTimer = null;
        return;
      }
      unawaited(_checkPairRejection(uid, code));
    });
  }

  Future<void> _checkPairRejection(String uid, String code) async {
    try {
      final rejected = await _sdk.listSentFriendRequests(status: 2);
      if (pairState != PairState.connecting || _pendingPairUid != uid) return;
      for (final req in rejected) {
        if (req.targetId != uid) continue;
        if (req.message.isNotEmpty && req.message.toUpperCase() != code.toUpperCase()) continue;
        if (req.requestTimeMs > 0 && _pairSentAtMs > 0 && req.requestTimeMs < _pairSentAtMs - 10000) {
          continue;
        }
        _pairTimer?.cancel();
        _pairTimer = null;
        _pairRejectPollTimer?.cancel();
        _pairRejectPollTimer = null;
        _pendingPairUid = null;
        busy = false;
        pairState = PairState.failed;
        if (req.reason == 'PAIR_CODE_ROTATED') {
          pairMessage = '配对码错误或已过期，电脑端已自动换新码，请重新查看后输入。';
        } else if (req.reason == 'ALREADY_PAIRED') {
          pairMessage = '该电脑已绑定其他账号。请在电脑终端执行 agent-pocket unpair && agent-pocket restart 后重新连接。';
        } else {
          pairMessage = '配对码错误或已过期，请核对电脑端显示的 6 位配对码后重试。';
        }
        statusBanner = pairMessage;
        _emitChange();
        return;
      }
      // Fallback: if the peer already accepted the friend request (or IM
      // auto-restored a one-sided friendship without pushing FriendRequest),
      // send CUSTOM(pair.verify) carrying the 6-char pairing code so an
      // unpaired desktop can verify & lock owner directly, plus node.sync
      // for legacy desktops whose pair.ack was dropped after locking owner.
      try {
        final contacts = await _sdk.listContacts();
        if (pairState != PairState.connecting || _pendingPairUid != uid) return;
        final isFriend = contacts.any((c) => c.userId == uid);
        if (isFriend) {
          final nowMs = DateTime.now().millisecondsSinceEpoch;
          if (_shouldSendAutoNodeSync(uid, nowMs)) {
            _lastNodeSyncSentMs[uid] = nowMs;
            _traceLog('pair', 'contact $uid already in friends -> sending pair.verify + node.sync');
            _sendPairVerifyEnvelope(uid, code);
            unawaited(_sdk
                .sendCustom(
                  toUid: uid,
                  envelope: _buildNodeSyncEnvelope(uid, force: true, nowMs: nowMs),
                  needPersist: false,
                )
                .catchError((_) {}));
          }
        }
      } catch (_) {}
    } catch (_) {}
  }

  void _sendPairVerifyEnvelope(String uid, String code) {
    final attemptTs = _pairSentAtMs > 0
        ? _pairSentAtMs
        : DateTime.now().millisecondsSinceEpoch;
    unawaited(_sdk
        .sendCustom(
          toUid: uid,
          envelope: {
            'v': 1,
            'kind': 'pair.verify',
            'id': 'pair_verify_${uid}_$attemptTs',
            'code': code.trim().toUpperCase(),
          },
          needPersist: false,
        )
        .catchError((_) {}));
  }

  Future<void> pairWithCode(String rawInput) async {
    final parsed = PairingQrParser.tryParse(rawInput);
    if (parsed == null) {
      pairState = PairState.failed;
      pairMessage = '配对码格式应为 {电脑ID}-{6位码}，例如 WU2XSR4A-R4BG5N';
      statusBanner = pairMessage;
      _emitChange();
      return;
    }
    if (!relayReady) {
      pairState = PairState.failed;
      pairMessage = '中转通道尚未就绪，请检查网络连接后重试。';
      statusBanner = pairMessage;
      _emitChange();
      return;
    }
    final uid = parsed.nodeUid;
    final code = parsed.oneTimeCode;
    _pendingPairUid = uid;
    _pairSentAtMs = DateTime.now().millisecondsSinceEpoch;
    busy = true;
    pairState = PairState.connecting;
    pairMessage = '正在向 $uid 发送好友配对验证，等待电脑通过…';
    statusBanner = pairMessage;
    _armPairTimeout(uid, seconds: 15);
    _emitChange();

    try {
      var retriedAlreadyFriend = false;
      try {
        await _sdk.sendFriendRequest(uid, code);
      } catch (e) {
        final lower = e.toString().toLowerCase();
        if (lower.contains('11011110') ||
            lower.contains('already') ||
            lower.contains('exist') ||
            lower.contains('已是好友') ||
            lower.contains('已经是好友')) {
          _traceLog('pair', 'sendFriendRequest reported already-friend for $uid; removing & retrying');
          await _sdk.removeContact(uid);
          await _sdk.sendFriendRequest(uid, code);
          retriedAlreadyFriend = true;
        } else {
          rethrow;
        }
      }
      if (pairState == PairState.connecting && _pendingPairUid == uid) {
        if (retriedAlreadyFriend) {
          // One-sided removeContact + re-add may be auto-accepted by IM without
          // pushing FriendRequest to desktop; send direct pair.verify immediately.
          final nowMs = DateTime.now().millisecondsSinceEpoch;
          _lastNodeSyncSentMs[uid] = nowMs;
          _traceLog('pair', 'already-friend retry succeeded for $uid -> sending direct pair.verify');
          _sendPairVerifyEnvelope(uid, code);
        }
        _startPairRejectPoll(uid, code);
      }
    } catch (e) {
      _pairTimer?.cancel();
      _pairTimer = null;
      _pairRejectPollTimer?.cancel();
      _pairRejectPollTimer = null;
      _pendingPairUid = null;
      busy = false;
      pairState = PairState.failed;
      pairMessage = '配对请求发送失败: $e';
      statusBanner = pairMessage;
      _emitChange();
    }
  }
}
