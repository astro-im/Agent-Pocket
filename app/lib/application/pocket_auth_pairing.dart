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
      _presenceSub = _sdk.presenceEvents.listen(_onContactPresence);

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
    return {
      'v': 1,
      'kind': 'node.sync',
      'id': 'sync_${nodeUid}_$nowMs',
      'force': force,
      if (!force && machine != null) ...{
        if (machine.metaSig.isNotEmpty) 'meta_sig': machine.metaSig,
        if (machine.toolsSig.isNotEmpty) 'tools_sig': machine.toolsSig,
        if (machine.projectsSig.isNotEmpty) 'projects_sig': machine.projectsSig,
        if (machine.sessionsSig.isNotEmpty) 'sessions_sig': machine.sessionsSig,
      },
    };
  }

  void _traceLog(String tag, String msg) {
    final now = DateTime.now();
    final ts =
        '${now.hour.toString().padLeft(2, '0')}:'
        '${now.minute.toString().padLeft(2, '0')}:'
        '${now.second.toString().padLeft(2, '0')}.'
        '${now.millisecond.toString().padLeft(3, '0')}';
    debugPrint('[$ts][$tag] $msg');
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
        if (isPaired) {
          unawaited(syncVisibleMachines(silent: true));
        }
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
    if (prevAvail != sdkAvailability ||
        prevReady != relayReady ||
        prevAttempt != reconnectAttempt) {
      _emitChange();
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

  /// Called when the app returns to foreground. Lets `im_net_sdk` verify or
  /// transparently recover its persistent connection without forcing re-login.
  Future<void> onAppResumed() async {
    if (!sdkInitialized || !isSignedIn) return;
    final sw = Stopwatch()..start();
    _traceLog(
      'relay',
      'onAppResumed start relayReady=$relayReady avail=${sdkAvailability.name}',
    );
    try {
      final outcome = await _sdk.ensureConnection(reason: 0, timeoutMs: 10000);
      sw.stop();
      _traceLog(
        'relay',
        'onAppResumed ensureConnection outcome=${outcome.name} '
        'elapsed=${sw.elapsedMilliseconds}ms',
      );
      if (outcome == EnsureConnectionOutcome.healthy) {
        if (!relayReady) {
          relayReady = true;
          sdkAvailability = SdkAvailability.online;
          _emitChange();
        }
        unawaited(refreshMachinePresence());
        unawaited(syncMachinesFromContacts());
        final active = activeSession;
        if (isViewingDetail && active != null && active.runtimeSessionId.isNotEmpty) {
          unawaited(_requestSessionHistory(active, showLoading: active.messages.isEmpty));
        }
        return;
      }
      if (outcome == EnsureConnectionOutcome.recovered) {
        relayReady = true;
        sdkAvailability = SdkAvailability.online;
        _emitChange();
        unawaited(refreshMachinePresence());
        unawaited(syncMachinesFromContacts());
        if (isPaired) {
          unawaited(syncNode(silent: true));
        }
        final active = activeSession;
        if (isViewingDetail && active != null && active.runtimeSessionId.isNotEmpty) {
          unawaited(_requestSessionHistory(active, showLoading: active.messages.isEmpty));
        }
      }
    } catch (e) {
      sw.stop();
      _traceLog(
        'relay',
        'onAppResumed ensureConnection error after ${sw.elapsedMilliseconds}ms: $e',
      );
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
    try {
      final contacts = await _sdk.listContacts();
      final validContacts = contacts
          .where((c) => c.userId.isNotEmpty && c.userId != phoneUid)
          .toList();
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
    } catch (_) {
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
    } catch (_) {}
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
      try {
        await _sdk.sendFriendRequest(uid, code);
      } catch (e) {
        final lower = e.toString().toLowerCase();
        if (lower.contains('already') || lower.contains('exist') || lower.contains('已是好友')) {
          await _sdk.removeContact(uid);
          await _sdk.sendFriendRequest(uid, code);
        } else {
          rethrow;
        }
      }
      if (pairState == PairState.connecting && _pendingPairUid == uid) {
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
      if (silent || !await _ensureRelayForManualSync()) {
        syncing = false;
        _syncTimeoutTimer?.cancel();
        _emitChange();
        return;
      }
    }
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    if (silent && !_shouldSendAutoNodeSync(pairedNodeUid!, nowMs)) {
      return;
    }
    _lastNodeSyncSentMs[pairedNodeUid!] = nowMs;
    if (!silent) {
      syncing = true;
      _armSyncTimeout();
      _emitChange();
    }
    unawaited(refreshMachinePresence());
    _traceLog('sync', 'send node.sync to=${pairedNodeUid!} silent=$silent');
    try {
      await _sdk.sendCustom(
        toUid: pairedNodeUid!,
        envelope: _buildNodeSyncEnvelope(
          pairedNodeUid!,
          force: !silent,
          nowMs: nowMs,
        ),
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


  /// Renames a paired computer by updating its IM contact remark (`CONTACT/{uid}/remark`).
  /// Passing an empty or whitespace-only string clears the remark and restores the original host name.
  Future<String?> renameMachine(String nodeUid, String rawRemark) async {
    final uid = nodeUid.trim();
    if (uid.isEmpty) return l10n.t('无效的电脑标识', 'Invalid computer ID');
    final idx = machines.indexWhere((m) => m.nodeUid == uid);
    if (idx < 0) return l10n.t('未找到该电脑', 'Computer not found');

    var cleaned = rawRemark.replaceAll(RegExp(r'[\r\n\t]+'), ' ').trim();
    if (cleaned.runes.length > 100) {
      cleaned = String.fromCharCodes(cleaned.runes.take(100)).trim();
    }
    final initialHost = machines[idx].hostName.trim();
    if (cleaned == initialHost) {
      cleaned = '';
    }

    try {
      await _sdk.setContactRemark(uid, cleaned);
    } catch (e) {
      return l10n.t('重命名失败：$e', 'Rename failed: $e');
    }

    final currentIdx = machines.indexWhere((item) => item.nodeUid == uid);
    if (currentIdx < 0) return null;
    final m = machines[currentIdx];
    m.remark = cleaned;
    final effective = m.displayName;
    if (pairedNodeUid == uid) {
      pairedHostName = effective;
      if (relayReady) {
        statusBanner = '已在线 · $effective';
      }
    }
    for (final s in sessions) {
      if (s.machineUid == uid) {
        s.machineName = effective;
      }
    }
    await _saveMachinesToPrefs();
    _scheduleSaveWorkspaceCache();
    _emitChange();
    return null;
  }

  Future<void> revokePairedComputer([String? targetUid, bool uninstall = false]) async {
    final uid = targetUid ?? pairedNodeUid;
    if (uid == null || uid.isEmpty) return;
    final targetMatch = machines.where((m) => m.nodeUid == uid);
    final removedName = targetMatch.isNotEmpty
        ? targetMatch.first.displayName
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
    try {
      await _sdk.removeContact(uid);
    } catch (_) {}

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
      pairedHostName = machines.first.displayName;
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

  /// Removes an unauthorized or stale computer entry locally (and cleans up its
  /// IM 1:1 conversation) so the user can return to the pairing screen or re-pair.
  Future<void> forgetUnauthorizedMachine([String? targetUid]) async {
    final uid = targetUid ?? currentUnauthorizedMachineUid ?? pairedNodeUid;
    if (uid == null || uid.isEmpty) return;
    final targetMatch = machines.where((m) => m.nodeUid == uid);
    final removedName = targetMatch.isNotEmpty
        ? targetMatch.first.displayName
        : (uid == pairedNodeUid ? (pairedHostName ?? uid) : uid);
    final removedConvId = targetMatch.isNotEmpty ? targetMatch.first.conversationId : '';
    if (removedConvId.isNotEmpty) {
      try {
        await _sdk.deleteConversation(removedConvId);
      } catch (_) {}
    }
    try {
      await _sdk.removeContact(uid);
    } catch (_) {}

    final wasCurrent = pairedNodeUid == uid;
    machines.removeWhere((m) => m.nodeUid == uid);
    _toolsByMachine.remove(uid);
    _projectsByMachine.remove(uid);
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
      lastSyncLabel = '等待同步';
      clearPairFeedback();
    } else if (wasCurrent) {
      final next = machines.first;
      pairedNodeUid = next.nodeUid;
      pairedHostName = next.displayName;
      tools = List<ToolBadge>.from(_toolsByMachine[next.nodeUid] ?? const []);
      projects = List<ProjectItem>.from(_projectsByMachine[next.nodeUid] ?? const []);
      lastSyncLabel = next.unauthorized ? '无权访问（需重新配对）' : '等待同步';
      switchedToNext = true;
    } else if (!isCurrentMachineUnauthorized && lastSyncLabel.contains('无权访问')) {
      lastSyncLabel = '等待同步';
    }

    await _saveMachinesToPrefs();
    _scheduleSaveWorkspaceCache(immediate: true);
    statusBanner = l10n.t(
      '已移除未授权电脑「$removedName」，请重新扫码或输入配对码连接',
      'Removed unauthorized computer "$removedName". Scan QR or enter pairing code to connect.',
    );
    _emitChange();
    if (switchedToNext) {
      await syncNode();
    }
  }

}
