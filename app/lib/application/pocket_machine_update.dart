part of '../src/pocket_controller.dart';

class _MachineVersionSnapshot {
  final String version;
  final String commit;

  const _MachineVersionSnapshot({
    required this.version,
    required this.commit,
  });
}

/// Manages remote desktop Connector update lifecycle, version-sync status
/// reconciliation, restart grace timers, and manual dismissal for paired
/// machines (both active and non-active).
extension PocketMachineUpdateExtension on PocketController {
  /// Returns true when [status] is a transient progress/restart/completion
  /// message rather than a failure, timeout, or unsupported-version error.
  static bool isTransitionalUpdateStatus(String status) {
    final trimmed = status.trim();
    if (trimmed.isEmpty) return false;
    final lower = trimmed.toLowerCase();
    const errorMarkers = <String>[
      '失败',
      '超时',
      '暂不支持',
      '错误',
      '异常',
      'error',
      'fail',
      'timeout',
    ];
    for (final marker in errorMarkers) {
      if (lower.contains(marker)) return false;
    }
    const transitionalMarkers = <String>[
      '正在自动重启',
      '自动重启',
      '正在电脑端更新',
      '正在执行更新',
      '已下发更新指令',
      '已触发远程更新',
      '已更新完成',
      '更新完成',
      'restarting',
      'updating',
    ];
    for (final marker in transitionalMarkers) {
      if (lower.contains(marker)) return true;
    }
    return false;
  }

  static bool _hasVersionOrCommitChanged({
    required String prevVersion,
    required String prevCommit,
    required String nextVersion,
    required String nextCommit,
  }) {
    final verChanged = nextVersion.isNotEmpty && nextVersion != prevVersion;
    final commitChanged = nextCommit.isNotEmpty && nextCommit != prevCommit;
    return verChanged || commitChanged;
  }

  static const String _kConnectorLatestUrl =
      'https://agent-pocket-9h6wm4-public-bj.oss-cn-beijing.aliyuncs.com/releases/connector-latest.json';

  /// Fetches the published OSS `connector-latest.json` manifest so the App can
  /// independently flag outdated Connectors even across protocol upgrades.
  Future<void> checkLatestConnectorRelease() async {
    if (machines.isEmpty) return;
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      final req = await client
          .getUrl(Uri.parse(_kConnectorLatestUrl))
          .timeout(const Duration(seconds: 5));
      final resp = await req.close().timeout(const Duration(seconds: 5));
      if (resp.statusCode != 200) return;
      final body = await resp.transform(utf8.decoder).join();
      final json = jsonDecode(body);
      if (json is! Map<String, dynamic>) return;
      final latestTag = (json['tag'] ?? '').toString().trim().replaceFirst(RegExp(r'^v'), '');
      final latestCommit = (json['commit'] ?? '').toString().trim();
      if (latestTag.isEmpty && latestCommit.isEmpty) return;
      var changed = false;
      for (final m in machines) {
        if (m.unauthorized) continue;
        if (latestCommit.isNotEmpty && m.latestCommit != latestCommit) {
          m.latestCommit = latestCommit;
          changed = true;
        }
        final verMismatch =
            latestTag.isNotEmpty && (m.connectorVersion.isEmpty || m.connectorVersion != latestTag);
        final commitMismatch = latestCommit.isNotEmpty &&
            m.connectorCommit.isNotEmpty &&
            m.connectorCommit != latestCommit;
        final needsUpdate = verMismatch || commitMismatch;
        if (needsUpdate && !m.updateAvailable) {
          m.updateAvailable = true;
          changed = true;
        }
      }
      if (changed) _emitChange();
    } catch (_) {
      // Non-fatal: keep existing update state when OSS check is unreachable.
    } finally {
      client.close(force: true);
    }
  }

  Future<void> triggerConnectorUpdate(String nodeUid) async {
    PairedMachine? target;
    for (final m in machines) {
      if (m.nodeUid == nodeUid) {
        target = m;
        break;
      }
    }
    if (target == null) return;
    _updateRestartGraceTimers.remove(nodeUid)?.cancel();
    _updatePreSnapshots[nodeUid] = _MachineVersionSnapshot(
      version: target.connectorVersion,
      commit: target.connectorCommit,
    );
    // Always dispatch the frozen v1 `connector.update` control command even when
    // `connectorVersion` is unknown/empty (e.g. after a business protocol upgrade).
    target.updating = true;
    target.updateStatus = '已下发更新指令，正在电脑端更新并自动重启（约 5~15 秒）…';
    _emitChange();
    await _sdk.sendCustom(
      toUid: nodeUid,
      envelope: {
        'v': 1,
        'kind': 'connector.update',
        'id': 'up_${DateTime.now().millisecondsSinceEpoch}',
      },
    );
    _updateTimers.remove(nodeUid)?.cancel();
    _updateTimers[nodeUid] = Timer(_updateCommandTimeout, () {
      _updateTimers.remove(nodeUid);
      if (target != null && target.updating) {
        target.updating = false;
        target.updateStatus = '远程更新等待超时，请点「复制更新命令」在电脑终端手动执行。';
        _emitChange();
      }
    });
  }

  /// Manually dismisses a non-active update notice banner on a machine card.
  void clearMachineUpdateStatus(String nodeUid) {
    for (final m in machines) {
      if (m.nodeUid != nodeUid) continue;
      if (m.updating || m.updateStatus.isEmpty) return;
      final prevStatus = m.updateStatus;
      m.updateStatus = '';
      _updateRestartGraceTimers.remove(nodeUid)?.cancel();
      _updatePreSnapshots.remove(nodeUid);
      if (statusBanner == prevStatus && m.online) {
        statusBanner = '已在线 · ${m.displayName}';
      }
      _emitChange();
      return;
    }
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
      if (m.nodeUid != nodeUid) continue;
      final snapshot = _updatePreSnapshots[nodeUid];
      final versionAdvanced = _hasVersionOrCommitChanged(
        prevVersion: snapshot?.version ?? m.connectorVersion,
        prevCommit: snapshot?.commit ?? m.connectorCommit,
        nextVersion: ver,
        nextCommit: commit,
      );
      if (host.isNotEmpty) m.hostName = host;
      if (os.isNotEmpty) m.os = os;
      m.connectorVersion = ver;
      m.connectorCommit = commit;
      m.latestCommit = latest;
      m.updateAvailable = hasUpdate;
      m.online = true;
      _reconcileMachineUpdateAfterSync(
        m,
        hasUpdate: hasUpdate,
        versionAdvanced: versionAdvanced,
      );
    }
  }

  void _reconcileMachineUpdateAfterSync(
    PairedMachine m, {
    required bool hasUpdate,
    required bool versionAdvanced,
  }) {
    if (!m.updating && m.updateStatus.isEmpty) {
      _updateRestartGraceTimers.remove(m.nodeUid)?.cancel();
      _updatePreSnapshots.remove(m.nodeUid);
      return;
    }
    final isTransitional = isTransitionalUpdateStatus(m.updateStatus);
    final upToDate = !hasUpdate && m.connectorVersion.isNotEmpty;
    final shouldClear = m.updating
        ? (versionAdvanced || upToDate)
        : (isTransitional
            ? (upToDate || versionAdvanced)
            : (versionAdvanced && upToDate));
    if (!shouldClear) return;

    final prevStatus = m.updateStatus;
    m.updating = false;
    m.updateStatus = '';
    _updateTimers.remove(m.nodeUid)?.cancel();
    _updateRestartGraceTimers.remove(m.nodeUid)?.cancel();
    _updatePreSnapshots.remove(m.nodeUid);
    if (prevStatus.isNotEmpty && statusBanner == prevStatus) {
      statusBanner = '已在线 · ${m.displayName}';
    }
  }

  /// Arms a restart grace timer whenever any machine enters a post-update
  /// transitional state (e.g. after `connector.updated`), and cancels timers
  /// once status clears, fails, or the machine is removed.
  void _reconcileMachineUpdateTimers() {
    final activeUids = <String>{};
    for (final m in machines) {
      activeUids.add(m.nodeUid);
      final needsGraceTimer = !m.updating &&
          m.updateStatus.isNotEmpty &&
          isTransitionalUpdateStatus(m.updateStatus);
      if (needsGraceTimer) {
        _updateRestartGraceTimers.putIfAbsent(
          m.nodeUid,
          () => Timer(
            _updateRestartGraceTimeout,
            () => _onUpdateRestartGraceExpired(m.nodeUid),
          ),
        );
      } else {
        _updateRestartGraceTimers.remove(m.nodeUid)?.cancel();
      }
    }
    final staleUids = _updateRestartGraceTimers.keys
        .where((uid) => !activeUids.contains(uid))
        .toList();
    for (final uid in staleUids) {
      _updateRestartGraceTimers.remove(uid)?.cancel();
      _updatePreSnapshots.remove(uid);
    }
  }

  void _onUpdateRestartGraceExpired(String nodeUid) {
    _updateRestartGraceTimers.remove(nodeUid);
    for (final m in machines) {
      if (m.nodeUid != nodeUid) continue;
      if (m.updating ||
          m.updateStatus.isEmpty ||
          !isTransitionalUpdateStatus(m.updateStatus)) {
        return;
      }
      final prevStatus = m.updateStatus;
      m.updateStatus = '';
      _updatePreSnapshots.remove(nodeUid);
      if (statusBanner == prevStatus && m.online) {
        statusBanner = '已在线 · ${m.displayName}';
      }
      _emitChange();
      return;
    }
  }

  void _clearAllMachineUpdateTrackers() {
    for (final t in _updateTimers.values) {
      t.cancel();
    }
    _updateTimers.clear();
    for (final t in _updateRestartGraceTimers.values) {
      t.cancel();
    }
    _updateRestartGraceTimers.clear();
    _updatePreSnapshots.clear();
  }
}
