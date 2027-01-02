part of '../../main.dart';

extension _HomeShellSheets on _HomeShellState {
  void _openMachineFilterSheet(BuildContext context, PocketController c, _PocketPalette p) {
    _showAdaptiveSheet(
      context: context,
      p: p,
      maxDialogWidth: 460,
      builder: (ctx) => AnimatedBuilder(
        animation: c,
        builder: (ctx, _) => SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 14, 18, 18),
            child: SingleChildScrollView(
              child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!_isPadLayout(ctx)) ...[
                  Center(
                    child: Container(
                      width: 36,
                      height: 4,
                      decoration: BoxDecoration(
                        color: p.border,
                        borderRadius: BorderRadius.circular(99),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
              Row(
                children: [
                  Text(c.l10n.t('按电脑筛选', 'Filter by Computer'), style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: p.text)),
                  const Spacer(),
                  TextButton.icon(
                    onPressed: () {
                      Navigator.pop(ctx);
                      _showAddMachineDialog(context, c, p);
                    },
                    icon: Icon(Icons.add_rounded, size: 16, color: p.accent),
                    label: Text(c.l10n.t('添加电脑', 'Add Computer'), style: TextStyle(fontSize: 13, color: p.accent)),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 10),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                tileColor: c.selectedMachineFilter == 'all' ? p.accentSoft : Colors.transparent,
                leading: Icon(
                  Icons.devices_rounded,
                  size: 20,
                  color: c.selectedMachineFilter == 'all' ? p.accent : p.text2,
                ),
                title: Text(
                  c.l10n.t('全部电脑（${c.machines.length}）', 'All Computers (${c.machines.length})'),
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: c.selectedMachineFilter == 'all' ? FontWeight.w600 : FontWeight.w400,
                    color: c.selectedMachineFilter == 'all' ? p.accent : p.text,
                  ),
                ),
                trailing: c.selectedMachineFilter == 'all'
                    ? Icon(Icons.check_rounded, size: 18, color: p.accent)
                    : null,
                onTap: () {
                  Navigator.pop(ctx);
                  c.setMachineFilter('all');
                },
              ),
              for (final m in c.machines) ...[
                const SizedBox(height: 4),
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 10),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  tileColor: c.selectedMachineFilter == m.nodeUid ? p.accentSoft : Colors.transparent,
                  leading: Icon(
                    Icons.laptop_mac_rounded,
                    size: 20,
                    color: c.selectedMachineFilter == m.nodeUid ? p.accent : p.text2,
                  ),
                  title: Text(
                    m.displayName,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: c.selectedMachineFilter == m.nodeUid ? FontWeight.w600 : FontWeight.w400,
                      color: c.selectedMachineFilter == m.nodeUid ? p.accent : p.text,
                    ),
                  ),
                  subtitle: Text(
                    '${m.remark.trim().isNotEmpty && m.remark.trim() != m.hostName ? "${m.hostName} · " : ""}端点 ${m.nodeUid}',
                    style: TextStyle(fontSize: 11.5, color: p.text3),
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (c.selectedMachineFilter == m.nodeUid)
                        Icon(Icons.check_rounded, size: 18, color: p.accent)
                      else
                        Container(
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(
                            color: c.isMachineOnline(m.nodeUid) ? p.success : p.text3,
                            shape: BoxShape.circle,
                          ),
                        ),
                      if (!m.unauthorized) ...[
                        const SizedBox(width: 4),
                        IconButton(
                          tooltip: c.l10n.t('重命名电脑', 'Rename Computer'),
                          icon: Icon(Icons.edit_outlined, size: 17, color: p.text3),
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(minWidth: 30, minHeight: 32),
                          onPressed: () => _showRenameMachineDialog(ctx, c, p, m),
                        ),
                      ],
                      const SizedBox(width: 2),
                      IconButton(
                        tooltip: c.l10n.t('移除电脑', 'Remove Computer'),
                        icon: Icon(Icons.delete_outline_rounded, size: 18, color: p.text3),
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(minWidth: 30, minHeight: 32),
                        onPressed: () async {
                          final removed = await _confirmRemoveMachineDialog(ctx, c, p, m);
                          if (removed && ctx.mounted) {
                            Navigator.pop(ctx);
                          }
                        },
                      ),
                    ],
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    c.setMachineFilter(m.nodeUid);
                  },
                ),
              ],
            ],
          ),
        ),
        ),
        ),
      ),
    );
  }

  void _openNewSessionSheet(
    BuildContext context,
    PocketController c,
    _PocketPalette p, {
    required bool isWide,
  }) {
    final activeProj = c.activeProjectFilterGroup;
    final activeProjMachine = (activeProj != null &&
            activeProj.machineUid.isNotEmpty &&
            c.machines.any((m) => m.nodeUid == activeProj.machineUid))
        ? activeProj.machineUid
        : '';
    final filteredMachine = (c.selectedMachineFilter != 'all' &&
            c.machines.any((m) => m.nodeUid == c.selectedMachineFilter))
        ? c.selectedMachineFilter
        : '';
    String selectedMachineUid = activeProjMachine.isNotEmpty
        ? activeProjMachine
        : (filteredMachine.isNotEmpty
            ? filteredMachine
            : (c.pairedNodeUid ?? (c.machines.isNotEmpty ? c.machines.first.nodeUid : '')));
    final bool switchedMachine =
        selectedMachineUid.isNotEmpty && selectedMachineUid != c.pairedNodeUid;
    if (switchedMachine) {
      unawaited(c.selectMachine(selectedMachineUid));
    }
    final installedTools = c.tools.where((t) => !t.isNotInstalled).toList();
    final readyToolIds = installedTools.where((t) => t.state == 'ready').map((t) => t.id).toList();
    String selectedTool = readyToolIds.contains('antigravity')
        ? 'antigravity'
        : (readyToolIds.isNotEmpty
            ? readyToolIds.first
            : (installedTools.isNotEmpty
                ? installedTools.first.id
                : (c.tools.isNotEmpty ? c.tools.first.id : 'antigravity')));

    final initialProjects = c.projectsForTool(selectedTool, machineUid: selectedMachineUid);
    final bool activeMatchesSelectedMachine = !switchedMachine ||
        (activeProj != null &&
            activeProj.machineUid.isNotEmpty &&
            activeProj.machineUid == selectedMachineUid);
    final String sameMachineActivePath = (activeMatchesSelectedMachine &&
            activeProj != null &&
            !activeProj.isUnassigned &&
            activeProj.path.isNotEmpty)
        ? activeProj.path
        : '';
    ProjectItem? matchedInitial;
    if (activeMatchesSelectedMachine && activeProj != null && !activeProj.isUnassigned) {
      for (final item in initialProjects) {
        final normItemPath = ProjectFilterGroup.normalizePath(item.path);
        if ((activeProj.path.isNotEmpty && normItemPath == activeProj.path) ||
            item.name == activeProj.name) {
          matchedInitial = item;
          break;
        }
      }
    }
    String selectedProjectId = matchedInitial?.id ??
        (initialProjects.isNotEmpty ? initialProjects.first.id : '');
    final defaultPath = matchedInitial?.path ??
        (sameMachineActivePath.isNotEmpty
            ? sameMachineActivePath
            : (initialProjects.isNotEmpty ? initialProjects.first.path : ''));
    final cwdCtrl = TextEditingController(text: defaultPath);
    String dirError = '';
    bool useNewDir = matchedInitial == null &&
        (initialProjects.isEmpty || sameMachineActivePath.isNotEmpty);
    final initialToolBadge = _findToolBadge(c, selectedTool, machineUid: selectedMachineUid);
    final initialPerms = _effectivePermissionModesForTool(initialToolBadge, selectedTool);
    String selectedModel = initialToolBadge?.defaultModel ??
        (initialToolBadge != null && initialToolBadge.models.isNotEmpty
            ? initialToolBadge.models.first
            : '');
    String selectedPermission = initialToolBadge?.defaultPermissionMode.isNotEmpty == true
        ? initialToolBadge!.defaultPermissionMode
        : (initialPerms.isNotEmpty ? initialPerms.first : '');
    final promptCtrl = TextEditingController();
    final pendingImages = <OutgoingAttachment>[];

    Future<void> pickWorkspace(
      BuildContext sheetCtx,
      List<ProjectItem> projects,
      void Function(void Function()) setSheet,
    ) async {
      final picked = await _showWorkspacePickerSheet(
        sheetCtx,
        projects: projects,
        currentProjectId: selectedProjectId,
        toolName: _toolDisplayName(selectedTool),
        p: p,
      );
      if (picked != null) {
        setSheet(() {
          useNewDir = false;
          selectedProjectId = picked.id;
          cwdCtrl.text = picked.path;
          dirError = '';
        });
      }
    }

    _showAdaptiveSheet(
      context: context,
      p: p,
      maxDialogWidth: 580,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => AnimatedBuilder(
          animation: c,
          builder: (ctx, _) {
          final toolProjects = c.projectsForTool(selectedTool, machineUid: selectedMachineUid);
          if (selectedProjectId.isNotEmpty &&
              !toolProjects.any((item) => item.id == selectedProjectId)) {
            selectedProjectId = '';
          }
          final padDialog = _isPadLayout(ctx);
          return GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: _dismissKeyboard,
            child: Padding(
            padding: EdgeInsets.fromLTRB(
              padDialog ? 24 : 20,
              padDialog ? 20 : 14,
              padDialog ? 24 : 20,
              (padDialog ? 24 : MediaQuery.of(ctx).viewInsets.bottom + 24),
            ),
            child: SingleChildScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (!padDialog) ...[
                    Center(
                      child: Container(
                        width: 36,
                        height: 4,
                        decoration: BoxDecoration(
                          color: p.border,
                          borderRadius: BorderRadius.circular(99),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                  ],
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          c.l10n.t('新建会话', 'New Session'),
                          style: TextStyle(fontSize: padDialog ? 18 : 17, fontWeight: FontWeight.w600, color: p.text),
                        ),
                      ),
                      if (padDialog)
                        IconButton(
                          onPressed: () => Navigator.pop(ctx),
                          icon: Icon(Icons.close_rounded, size: 20, color: p.text2),
                          visualDensity: VisualDensity.compact,
                        ),
                    ],
                  ),
                  const SizedBox(height: 14),

                  // 1. 选择电脑 (Machine selector matching Demo)
                  Text(
                    c.l10n.t('1. 选择电脑（${c.machines.length}）', '1. Select Computer (${c.machines.length})'),
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: p.text2),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      ...c.machines.map((m) {
                        final selected = selectedMachineUid == m.nodeUid;
                        return GestureDetector(
                          onTap: () {
                            if (selectedMachineUid == m.nodeUid) return;
                            setSheet(() {
                              selectedMachineUid = m.nodeUid;
                              final mBadge = _findToolBadge(c, selectedTool, machineUid: m.nodeUid);
                              final mPerms = _effectivePermissionModesForTool(mBadge, selectedTool);
                              selectedModel = mBadge?.defaultModel ??
                                  (mBadge != null && mBadge.models.isNotEmpty ? mBadge.models.first : '');
                              selectedPermission = mBadge?.defaultPermissionMode.isNotEmpty == true
                                  ? mBadge!.defaultPermissionMode
                                  : (mPerms.isNotEmpty ? mPerms.first : '');
                              final mProjects = c.projectsForTool(selectedTool, machineUid: m.nodeUid);
                              if (mProjects.isNotEmpty) {
                                useNewDir = false;
                                selectedProjectId = mProjects.first.id;
                                cwdCtrl.text = mProjects.first.path;
                              } else {
                                selectedProjectId = '';
                                useNewDir = true;
                                cwdCtrl.text = '';
                              }
                              dirError = '';
                            });
                            if (m.nodeUid != c.pairedNodeUid) {
                              c.selectMachine(m.nodeUid);
                            }
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
                            decoration: BoxDecoration(
                              color: selected ? p.accentSoft : p.surface2,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: selected ? p.accent : p.border),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.laptop_mac_rounded,
                                  size: 14,
                                  color: selected ? p.accent : p.text2,
                                ),
                                const SizedBox(width: 6),
                                Container(
                                  width: 6,
                                  height: 6,
                                  decoration: BoxDecoration(
                                    color: c.isMachineOnline(m.nodeUid) ? p.success : p.text3,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  m.displayName,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                                    color: selected ? p.accent : p.text,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      }),
                      GestureDetector(
                        onTap: () {
                          Navigator.pop(ctx);
                          _showAddMachineDialog(context, c, p);
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                          decoration: BoxDecoration(
                            color: p.surface,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: p.border),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.add_rounded, size: 14, color: p.text2),
                              const SizedBox(width: 4),
                              Text('添加电脑', style: TextStyle(fontSize: 12.5, color: p.text2)),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (!c.connectionState.isOnline || !c.isMachineOnline(selectedMachineUid)) ...[
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
                      decoration: BoxDecoration(
                        color: !c.connectionState.isOnline
                            ? p.danger.withValues(alpha: p.isDark ? 0.16 : 0.09)
                            : p.warningSoft,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: (!c.connectionState.isOnline ? p.danger : p.warning)
                              .withValues(alpha: 0.45),
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            !c.connectionState.isOnline
                                ? Icons.cloud_off_rounded
                                : Icons.computer_rounded,
                            size: 15,
                            color: !c.connectionState.isOnline ? p.danger : p.warning,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              !c.connectionState.isOnline
                                  ? c.l10n.t('中转服务未连接，请先重连后再创建会话', 'Relay disconnected. Reconnect before starting a session.')
                                  : c.l10n.t('所选电脑当前离线，请确认电脑已运行 agent-pocket start', 'Selected computer is offline. Ensure agent-pocket start is running.'),
                              style: TextStyle(
                                fontSize: 12,
                                color: !c.connectionState.isOnline ? p.danger : p.warning,
                              ),
                            ),
                          ),
                          if (!c.connectionState.isOnline)
                            GestureDetector(
                              onTap: c.reconnectRelay,
                              child: Padding(
                                padding: const EdgeInsets.only(left: 8),
                                child: Text(
                                  c.l10n.t('重连', 'Retry'),
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: p.danger,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],

                  // 2. 选择工具
                  Text(c.l10n.t('2. 选择工具', '2. Select Tool'), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: p.text2)),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: (() {
                      const fallbackIds = [
                        'antigravity',
                        'dsh',
                        'codex',
                        'cursor',
                        'workbuddy',
                        'qwen',
                        'opencode',
                      ];
                      if (c.tools.isEmpty) return fallbackIds;
                      final installed = c.tools
                          .where((t) => !t.isNotInstalled)
                          .map((t) => t.id)
                          .toList();
                      return installed.isNotEmpty
                          ? installed
                          : c.tools.map((t) => t.id).toList();
                    })().map((id) {
                      final match = c.tools.where((t) => t.id == id);
                      final toolInfo = match.isNotEmpty ? match.first : null;
                      final ready = toolInfo != null && toolInfo.state == 'ready';
                      final notRunning = toolInfo != null && toolInfo.state == 'not_running';
                      final selected = selectedTool == id;
                      return GestureDetector(
                        onTap: () {
                          setSheet(() {
                            selectedTool = id;
                            final nextBadge = _findToolBadge(c, id, machineUid: selectedMachineUid);
                            final nextPerms = _effectivePermissionModesForTool(nextBadge, id);
                            selectedModel = nextBadge?.defaultModel ??
                                (nextBadge != null && nextBadge.models.isNotEmpty
                                    ? nextBadge.models.first
                                    : '');
                            selectedPermission = nextBadge?.defaultPermissionMode.isNotEmpty == true
                                ? nextBadge!.defaultPermissionMode
                                : (nextPerms.isNotEmpty ? nextPerms.first : '');
                            final prevProjects = toolProjects;
                            final nextProjects = c.projectsForTool(id, machineUid: selectedMachineUid);
                            if (nextProjects.isNotEmpty) {
                              useNewDir = false;
                              selectedProjectId = nextProjects.first.id;
                              cwdCtrl.text = nextProjects.first.path;
                            } else {
                              final wasPrevProjectPath =
                                  prevProjects.any((item) => item.path == cwdCtrl.text.trim());
                              useNewDir = true;
                              selectedProjectId = '';
                              if (activeProj != null &&
                                  !activeProj.isUnassigned &&
                                  activeProj.path.isNotEmpty &&
                                  (activeProj.machineUid.isEmpty ||
                                      activeProj.machineUid == selectedMachineUid)) {
                                cwdCtrl.text = activeProj.path;
                              } else if (wasPrevProjectPath) {
                                cwdCtrl.text = '';
                              }
                            }
                            dirError = '';
                          });
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                          decoration: BoxDecoration(
                            color: selected ? p.accentSoft : p.surface2,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: selected ? p.accent : p.border),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _ToolAvatar(
                                toolId: id,
                                size: 20,
                                p: p,
                                status: (!c.connectionState.isOnline || !c.isMachineOnline(selectedMachineUid))
                                    ? _ToolStatusKind.notRunning
                                    : (ready
                                        ? _ToolStatusKind.ready
                                        : (notRunning
                                            ? _ToolStatusKind.notRunning
                                            : _ToolStatusKind.needsSetup)),
                                showStatusDot: c.connectionState.isOnline && c.isMachineOnline(selectedMachineUid),
                                dimmed: !ready || !c.connectionState.isOnline || !c.isMachineOnline(selectedMachineUid),
                              ),
                              const SizedBox(width: 7),
                              Text(
                                _toolDisplayName(id),
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                                  color: selected ? p.accent : p.text,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                  if (c.tools.any((t) => t.id == selectedTool && t.state != 'ready')) ...[
                    const SizedBox(height: 10),
                    _ToolSetupCard(
                      tool: c.tools.firstWhere((t) => t.id == selectedTool),
                      p: p,
                      compact: true,
                      launching: c.isLaunchingTool(selectedTool),
                      onLaunch: () => c.launchTool(selectedTool),
                      loggingIn: c.isLoggingInTool(selectedTool),
                      onLogin: () => c.loginTool(selectedTool),
                      rechecking: c.syncing,
                      onRecheck: () => c.syncNode(),
                    ),
                  ],
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Text(
                        c.l10n.t('3. 工区与工作目录', '3. Workspace & Directory'),
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: p.text2),
                      ),
                      const Spacer(),
                      Container(
                        padding: const EdgeInsets.all(2),
                        decoration: BoxDecoration(
                          color: p.surface2,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: p.border),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            GestureDetector(
                              onTap: toolProjects.isEmpty
                                  ? null
                                  : () => setSheet(() {
                                        useNewDir = false;
                                        if (selectedProjectId.isEmpty && toolProjects.isNotEmpty) {
                                          selectedProjectId = toolProjects.first.id;
                                          cwdCtrl.text = toolProjects.first.path;
                                        }
                                        dirError = '';
                                      }),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                                decoration: BoxDecoration(
                                  color: !useNewDir ? p.surface : Colors.transparent,
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  '复用工区 (${toolProjects.length})',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: !useNewDir ? FontWeight.w600 : FontWeight.w400,
                                    color: !useNewDir
                                        ? p.text
                                        : (toolProjects.isEmpty ? p.text3 : p.text2),
                                  ),
                                ),
                              ),
                            ),
                            GestureDetector(
                              onTap: () => setSheet(() {
                                useNewDir = true;
                                selectedProjectId = '';
                              }),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                                decoration: BoxDecoration(
                                  color: useNewDir ? p.surface : Colors.transparent,
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  '新建目录',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: useNewDir ? FontWeight.w600 : FontWeight.w400,
                                    color: useNewDir ? p.text : p.text2,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  if (!useNewDir && toolProjects.isNotEmpty) ...[
                    Builder(builder: (_) {
                      final cur = toolProjects.firstWhere(
                        (e) => e.id == selectedProjectId,
                        orElse: () => toolProjects.first,
                      );
                      return InkWell(
                        borderRadius: BorderRadius.circular(11),
                        onTap: () => pickWorkspace(ctx, toolProjects, setSheet),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                          decoration: BoxDecoration(
                            color: p.surface2,
                            borderRadius: BorderRadius.circular(11),
                            border: Border.all(color: p.border),
                          ),
                          child: Row(
                            children: [
                              Icon(Icons.folder_outlined, size: 18, color: p.accent),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      cur.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w600,
                                        color: p.text,
                                      ),
                                    ),
                                    if (cur.path.isNotEmpty) ...[
                                      const SizedBox(height: 2),
                                      Text(
                                        cur.path,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          fontFamily: 'Menlo',
                                          color: p.text3,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text('切换', style: TextStyle(fontSize: 12, color: p.accent)),
                              Icon(Icons.chevron_right_rounded, size: 18, color: p.accent),
                            ],
                          ),
                        ),
                      );
                    }),
                  ] else ...[
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: TextField(
                            controller: cwdCtrl,
                            onChanged: (_) {
                              if (dirError.isNotEmpty) {
                                setSheet(() => dirError = '');
                              }
                            },
                            style: TextStyle(fontSize: 12.5, fontFamily: 'Menlo', color: p.text),
                            decoration: InputDecoration(
                              labelText: '工作目录路径（支持 Mac / Windows）',
                              hintText: '/Users/... 或 C:\\Users\\...',
                              errorText: dirError.isEmpty ? null : dirError,
                              labelStyle: TextStyle(color: p.text2, fontSize: 12),
                              hintStyle: TextStyle(color: p.text3, fontSize: 12),
                              filled: true,
                              fillColor: p.surface2,
                              isDense: true,
                              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(10),
                                borderSide: BorderSide(color: p.border),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(10),
                                borderSide: BorderSide(color: p.accent),
                              ),
                              errorBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(10),
                                borderSide: BorderSide(color: p.danger),
                              ),
                              focusedErrorBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(10),
                                borderSide: BorderSide(color: p.danger),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        SizedBox(
                          height: 44,
                          child: OutlinedButton.icon(
                            onPressed: (!c.connectionState.isOnline || !c.isMachineOnline(selectedMachineUid))
                                ? null
                                : () async {
                              final pickedPath = await _showRemoteDirectoryPicker(
                                ctx,
                                ctrl: c,
                                machineUid: selectedMachineUid,
                                initialPath: cwdCtrl.text.trim(),
                                p: p,
                              );
                              if (pickedPath != null && pickedPath.isNotEmpty) {
                                setSheet(() {
                                  cwdCtrl.text = pickedPath;
                                  dirError = '';
                                });
                              }
                            },
                            style: OutlinedButton.styleFrom(
                              foregroundColor: p.accent,
                              side: BorderSide(color: p.accent.withValues(alpha: 0.5)),
                              padding: const EdgeInsets.symmetric(horizontal: 11),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                            ),
                            icon: const Icon(Icons.folder_open_rounded, size: 16),
                            label: const Text('浏览', style: TextStyle(fontSize: 12.5)),
                          ),
                        ),
                      ],
                    ),
                    if (selectedTool == 'antigravity') ...[
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        decoration: BoxDecoration(
                          color: p.warningSoft,
                          borderRadius: BorderRadius.circular(9),
                          border: Border.all(color: p.warning.withValues(alpha: 0.4)),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(Icons.info_outline_rounded, size: 15, color: p.warning),
                            const SizedBox(width: 7),
                            Expanded(
                              child: Text(
                                c.l10n.t(
                                  '提示：受 Antigravity 官方安全权限限制，新项目需先在电脑端 Antigravity 左侧 Projects 点 + 创建；此处仅支持填入已在 Antigravity 创建过的项目目录（或切回「复用工区」直接选择）。',
                                  'Note: Antigravity restricts external apps from creating new projects. Add new folders in Antigravity Desktop (Projects -> +) first, then pick them under Existing Workspace.',
                                ),
                                style: TextStyle(fontSize: 11.5, color: p.warning, height: 1.35),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                  const SizedBox(height: 12),
                  _SessionConfigPickerRow(
                    tool: _findToolBadge(c, selectedTool, machineUid: selectedMachineUid),
                    toolId: selectedTool,
                    selectedModel: selectedModel,
                    selectedPermission: selectedPermission,
                    p: p,
                    l: c.l10n,
                    onModelChanged: (m) => setSheet(() => selectedModel = m),
                    onPermissionChanged: (pm) => setSheet(() => selectedPermission = pm),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: promptCtrl,
                    maxLines: 3,
                    minLines: 2,
                    style: TextStyle(fontSize: 14, color: p.text),
                    decoration: InputDecoration(
                      labelText: c.l10n.t('首条任务', 'First Prompt'),
                      hintText: c.l10n.t('例如：帮我看一下当前分支改动并总结（可附带图片）', 'e.g. Review my current branch changes (images optional)'),
                      labelStyle: TextStyle(color: p.text2, fontSize: 13),
                      hintStyle: TextStyle(color: p.text3, fontSize: 13),
                      filled: true,
                      fillColor: p.surface2,
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: BorderSide(color: p.border),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: BorderSide(color: p.accent),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      OutlinedButton.icon(
                        key: const ValueKey('new_session_pick_gallery'),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: p.text2,
                          side: BorderSide(color: p.border),
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                          visualDensity: VisualDensity.compact,
                        ),
                        onPressed: () async {
                          final picked = await _pickComposerMedia(ComposerMediaSource.galleryImages);
                          if (picked.isNotEmpty) {
                            setSheet(() => pendingImages.addAll(picked));
                          }
                        },
                        icon: Icon(Icons.photo_library_outlined, size: 15, color: p.accent),
                        label: Text(c.l10n.t('添加图片', 'Add Images'), style: const TextStyle(fontSize: 12)),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton.icon(
                        key: const ValueKey('new_session_pick_camera'),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: p.text2,
                          side: BorderSide(color: p.border),
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                          visualDensity: VisualDensity.compact,
                        ),
                        onPressed: () async {
                          final picked = await _pickComposerMedia(ComposerMediaSource.cameraPhoto);
                          if (picked.isNotEmpty) {
                            setSheet(() => pendingImages.addAll(picked));
                          }
                        },
                        icon: Icon(Icons.photo_camera_outlined, size: 15, color: p.accent),
                        label: Text(c.l10n.t('拍照', 'Camera'), style: const TextStyle(fontSize: 12)),
                      ),
                      if (pendingImages.isNotEmpty) ...[
                        const Spacer(),
                        Text(
                          c.l10n.t('已选 ${pendingImages.length} 张', '${pendingImages.length} selected'),
                          style: TextStyle(fontSize: 11.5, color: p.text3),
                        ),
                      ],
                    ],
                  ),
                  if (pendingImages.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    SizedBox(
                      height: 70,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: pendingImages.length,
                        separatorBuilder: (_, __) => const SizedBox(width: 8),
                        itemBuilder: (_, idx) => _DraftAttachmentThumb(
                          attachment: pendingImages[idx],
                          palette: p,
                          uploading: false,
                          onRemove: () => setSheet(() => pendingImages.removeAt(idx)),
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  _BrandPrimaryButton(
                    p: p,
                    onPressed: (!c.connectionState.isOnline || !c.isMachineOnline(selectedMachineUid))
                        ? null
                        : () async {
                      final effectiveCwd = cwdCtrl.text.trim();
                      if (useNewDir && effectiveCwd.isEmpty) {
                        setSheet(() {
                          dirError = c.l10n.t(
                            '请选择或输入工作目录路径',
                            'Please select or enter a working directory',
                          );
                        });
                        return;
                      }
                      if (promptCtrl.text.trim().isEmpty && pendingImages.isEmpty) return;
                      final pickedImages = List<OutgoingAttachment>.from(pendingImages);
                      Navigator.pop(ctx);
                      final sess = await c.createSession(
                        toolId: selectedTool,
                        projectId: useNewDir ? '' : selectedProjectId,
                        cwd: effectiveCwd,
                        prompt: promptCtrl.text.trim(),
                        machineUid: selectedMachineUid,
                        model: selectedModel,
                        permissionMode: selectedPermission,
                        attachments: pickedImages,
                      );
                      if (sess != null && context.mounted && !isWide) {
                        _openSessionDetailRoute(context, c);
                      }
                    },
                    child: Text(
                      !c.connectionState.isOnline
                          ? c.l10n.t('中转服务未连接', 'Relay Disconnected')
                          : (!c.isMachineOnline(selectedMachineUid)
                              ? c.l10n.t('所选电脑离线', 'Computer Offline')
                              : c.l10n.t('开始会话', 'Start Session')),
                    ),
                  ),
                ],
              ),
            ),
          ),
          );
        },
        ),
      ),
    );
  }
}
