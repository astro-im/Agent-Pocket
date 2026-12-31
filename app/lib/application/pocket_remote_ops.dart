part of '../src/pocket_controller.dart';

/// Remote desktop filesystem, node sync, tool lifecycle (launch/login), and
/// paired-machine management operations (rename/revoke/forget).
extension PocketRemoteOpsExtension on PocketController {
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
      return RemoteFileContent(
        ok: false,
        path: path,
        name: '',
        error: l10n.t('未连接电脑', 'Computer not connected'),
      );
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

    final prevRemark = machines[idx].remark;
    try {
      await _sdk.setContactRemark(uid, cleaned);
      _traceLog(
        'contacts',
        'setContactRemark ok uid=$uid prev="$prevRemark" next="$cleaned"',
      );
    } catch (e) {
      _traceLog(
        'contacts',
        'setContactRemark failed uid=$uid next="$cleaned" err=$e',
      );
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

  /// Cleans up a computer locally after receiving a persistent `pair.revoked`
  /// (`uninstalled: true`) event initiated from the desktop Connector.
  Future<void> handleRemoteMachineUninstalled(String uid) async {
    if (uid.isEmpty || !_isPairedMachineUid(uid)) return;
    final targetMatch = machines.where((m) => m.nodeUid == uid);
    final removedName = targetMatch.isNotEmpty
        ? targetMatch.first.displayName
        : (uid == pairedNodeUid ? (pairedHostName ?? uid) : uid);
    final removedConvId =
        targetMatch.isNotEmpty ? targetMatch.first.conversationId : '';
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
      projects =
          List<ProjectItem>.from(_projectsByMachine[next.nodeUid] ?? const []);
      lastSyncLabel = next.unauthorized ? '无权访问（需重新配对）' : '等待同步';
      switchedToNext = true;
    }

    await _saveMachinesToPrefs();
    _scheduleSaveWorkspaceCache(immediate: true);
    statusBanner = l10n.t(
      '电脑「$removedName」已卸载，已自动从设备列表移除',
      'Computer "$removedName" was uninstalled and removed automatically',
    );
    _emitChange();
    if (switchedToNext) {
      await syncNode();
    }
  }
}
