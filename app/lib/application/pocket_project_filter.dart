part of '../src/pocket_controller.dart';

/// Machine, tool, and project-drawer filtering use cases for [PocketController].
extension PocketProjectFilterExtension on PocketController {
  String get machineFilterLabel {
    if (selectedMachineFilter == 'all') {
      if (machines.length > 1) {
        return l10n.t(
          '全部电脑 (${machines.length})',
          'All computers (${machines.length})',
        );
      }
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

  List<ToolBadge> _sortToolsByActivityAndRecency(List<ToolBadge> raw) {
    if (raw.length <= 1) return raw;
    final ctxSessions = sessionsForSelectedContext;
    final activityTier = <String, int>{};
    final latestMs = <String, int>{};
    final earliestIdx = <String, int>{};

    for (var i = 0; i < ctxSessions.length; i++) {
      final s = ctxSessions[i];
      final tid = s.toolId;
      if (tid.isEmpty) continue;
      earliestIdx.putIfAbsent(tid, () => i);
      final prevMs = latestMs[tid] ?? 0;
      if (s.updatedAtMs > prevMs) latestMs[tid] = s.updatedAtMs;
      final tier = s.hasUnansweredQuestion ? 2 : (s.running ? 1 : 0);
      if (tier > (activityTier[tid] ?? 0)) {
        activityTier[tid] = tier;
      }
    }

    final indexed = raw.asMap().entries.toList();
    indexed.sort((a, b) {
      final ta = a.value;
      final tb = b.value;
      final tierCmp = (activityTier[tb.id] ?? 0).compareTo(activityTier[ta.id] ?? 0);
      if (tierCmp != 0) return tierCmp;

      final aHasSess = earliestIdx.containsKey(ta.id) ? 1 : 0;
      final bHasSess = earliestIdx.containsKey(tb.id) ? 1 : 0;
      if (aHasSess != bHasSess) return bHasSess.compareTo(aHasSess);

      final msCmp = (latestMs[tb.id] ?? 0).compareTo(latestMs[ta.id] ?? 0);
      if (msCmp != 0) return msCmp;

      final idxA = earliestIdx[ta.id] ?? (1 << 30);
      final idxB = earliestIdx[tb.id] ?? (1 << 30);
      if (idxA != idxB) return idxA.compareTo(idxB);

      final stateCmp = _toolStateRank(tb.state).compareTo(_toolStateRank(ta.state));
      if (stateCmp != 0) return stateCmp;

      return a.key.compareTo(b.key);
    });
    return indexed.map((e) => e.value).toList();
  }

  List<ToolBadge> get toolsForSelectedContext {
    if (selectedMachineFilter != 'all') {
      final cached = _toolsByMachine[selectedMachineFilter];
      List<ToolBadge> list;
      if (cached != null && cached.isNotEmpty) {
        list = cached;
      } else if (selectedMachineFilter == pairedNodeUid && tools.isNotEmpty) {
        list = tools;
      } else {
        // Fallback before node.tools arrives: infer tools from this machine's sessions
        // so the top IDE bar is never empty after a cold restart.
        final inferredIds = <String>{};
        final inferred = <ToolBadge>[];
        for (final s in sessionsForSelectedMachine) {
          if (s.toolId.isNotEmpty && inferredIds.add(s.toolId)) {
            inferred.add(ToolBadge(
              id: s.toolId,
              name: s.toolId,
              state: 'ready',
              mode: 'cli',
              detail: '',
              fixHint: '',
              sessionCount: 0,
            ));
          }
        }
        list = inferred;
      }
      return _sortToolsByActivityAndRecency(
        list.where((t) => !t.isNotInstalled).toList(),
      );
    }
    if (_toolsByMachine.isEmpty) {
      return _sortToolsByActivityAndRecency(
        tools.where((t) => !t.isNotInstalled).toList(),
      );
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
      return _sortToolsByActivityAndRecency(
        tools.where((t) => !t.isNotInstalled).toList(),
      );
    }
    return _sortToolsByActivityAndRecency(order.map((id) => merged[id]!).toList());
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

  List<(String, List<ProjectItem>)> _syncedProjectSourcesForFilter() {
    if (selectedMachineFilter != 'all') {
      final list = _projectsByMachine[selectedMachineFilter] ??
          (selectedMachineFilter == pairedNodeUid ? projects : const <ProjectItem>[]);
      return list.isEmpty ? const [] : [(selectedMachineFilter, list)];
    }
    if (_projectsByMachine.isNotEmpty) {
      final out = <(String, List<ProjectItem>)>[];
      final seenUids = <String>{};
      for (final m in machines) {
        final list = _projectsByMachine[m.nodeUid];
        if (list != null && list.isNotEmpty) {
          out.add((m.nodeUid, list));
          seenUids.add(m.nodeUid);
        }
      }
      for (final entry in _projectsByMachine.entries) {
        if (!seenUids.contains(entry.key) && entry.value.isNotEmpty) {
          out.add((entry.key, entry.value));
        }
      }
      return out;
    }
    if (projects.isNotEmpty) {
      return [(pairedNodeUid ?? '', projects)];
    }
    return const [];
  }

  void _mergeSyncedProjectsIntoFilterGroups({
    required List<String> order,
    required Map<String, String> names,
    required Map<String, String> paths,
    required Map<String, String> machineUids,
    required Map<String, String> machineNames,
    required Map<String, int> counts,
    required Map<String, int> needs,
    required Map<String, int> runnings,
  }) {
    for (final (rawUid, list) in _syncedProjectSourcesForFilter()) {
      final trimmedUid = rawUid.trim();
      for (final item in list) {
        final normPath = ProjectFilterGroup.normalizePath(item.path);
        final rawName = item.name.trim();
        final validName = rawName.isNotEmpty &&
            rawName != item.toolId &&
            rawName != '未归属项目' &&
            rawName != 'outside-of-project';
        if (normPath.isEmpty && !validName) continue;

        final baseKey = normPath.isNotEmpty ? normPath : 'name:$rawName';
        final key = trimmedUid.isEmpty ? baseKey : '$trimmedUid::$baseKey';
        if (counts.containsKey(key)) {
          if (validName && (names[key] == key || names[key] == baseKey)) {
            names[key] = rawName;
          }
          continue;
        }
        if (trimmedUid.isNotEmpty &&
            counts.containsKey(baseKey) &&
            (machineUids[baseKey] ?? '').isEmpty) {
          continue;
        }

        String displayName = validName ? rawName : '';
        if (displayName.isEmpty && normPath.isNotEmpty) {
          final segs = normPath.split(RegExp(r'[/\\]')).where((e) => e.isNotEmpty);
          if (segs.isNotEmpty) displayName = segs.last;
        }
        order.add(key);
        counts[key] = 0;
        needs[key] = 0;
        runnings[key] = 0;
        names[key] = displayName.isNotEmpty ? displayName : baseKey;
        paths[key] = normPath;
        machineUids[key] = trimmedUid;
        machineNames[key] = trimmedUid.isEmpty ? '' : machineDisplayName(trimmedUid);
      }
    }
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

    _mergeSyncedProjectsIntoFilterGroups(
      order: order,
      names: names,
      paths: paths,
      machineUids: machineUids,
      machineNames: machineNames,
      counts: counts,
      needs: needs,
      runnings: runnings,
    );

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
      final aHasSessions = a.sessionCount > 0;
      final bHasSessions = b.sessionCount > 0;
      if (aHasSessions != bHasSessions) return aHasSessions ? -1 : 1;
      return (indexMap[a.key] ?? 0).compareTo(indexMap[b.key] ?? 0);
    });
    return groups;
  }

  String get activeProjectFilterKey {
    if (selectedProjectFilter == ProjectFilterGroup.allKey) {
      return ProjectFilterGroup.allKey;
    }
    final exists = projectFilterGroups.any((g) => g.key == selectedProjectFilter);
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
    _emitChange();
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
      _emitChange();
      await syncNode();
      return;
    }
    _scheduleSaveWorkspaceCache();
    _emitChange();
    await syncVisibleMachines();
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

  List<ProjectItem> projectsForMachine(String? nodeUid) {
    final uid = nodeUid?.trim() ?? '';
    if (uid.isNotEmpty) {
      final cached = _projectsByMachine[uid];
      if (cached != null) return cached;
      if (uid == pairedNodeUid) return projects;
      return const <ProjectItem>[];
    }
    return projects;
  }

  List<ProjectItem> projectsForTool(String toolId, {String? machineUid}) =>
      projectsForMachine(machineUid).where((p) => p.toolId == toolId).toList();
}
