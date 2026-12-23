part of '../../main.dart';

class _SettingsPage extends StatelessWidget {
  final PocketController ctrl;
  const _SettingsPage({required this.ctrl});

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: ctrl,
      builder: (context, _) {
        final p = _PocketPalette.of(ctrl.isDarkMode);
        final l = ctrl.l10n;
        return Scaffold(
          backgroundColor: p.bg,
          appBar: AppBar(
            backgroundColor: p.bg,
            title: Text(
              l.t('设置', 'Settings'),
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: p.text),
            ),
            bottom: PreferredSize(
              preferredSize: const Size.fromHeight(1),
              child: Divider(height: 1, color: p.border),
            ),
          ),
          body: _SettingsTab(ctrl: ctrl, p: p),
        );
      },
    );
  }
}

/* ------------------------------------------------------------------ *
 * HOME-02 Sessions Tab: SyncBar + Filter Pills + 3 Demo Sections
 * ------------------------------------------------------------------ */

class _SessionsTab extends StatefulWidget {
  final PocketController ctrl;
  final _PocketPalette p;
  final bool isWide;
  const _SessionsTab({required this.ctrl, required this.p, required this.isWide});

  @override
  State<_SessionsTab> createState() => _SessionsTabState();
}

class _SessionsTabState extends State<_SessionsTab> {
  String _selectedTool = 'all';

  void _open(BuildContext context, PocketSession s) {
    widget.ctrl.openSession(s);
    if (!widget.isWide) {
      Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => _SessionDetailPage(ctrl: widget.ctrl)),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = widget.ctrl;
    final p = widget.p;
    final l = ctrl.l10n;
    final contextSessions = ctrl.sessionsForSelectedContext;
    final activeProject = ctrl.activeProjectFilterGroup;
    final visibleTools = ctrl.tools
        .where((t) => !t.isNotInstalled || contextSessions.any((s) => s.toolId == t.id))
        .toList();
    final activeTool = (_selectedTool != 'all' && !visibleTools.any((t) => t.id == _selectedTool))
        ? 'all'
        : _selectedTool;
    final filtered = activeTool == 'all'
        ? contextSessions
        : contextSessions.where((s) => s.toolId == activeTool).toList();

    final needList = filtered.where((s) => s.hasUnansweredQuestion).toList();
    final runningList = filtered.where((s) => !s.hasUnansweredQuestion && s.running).toList();
    final recentList = filtered.where((s) => !s.hasUnansweredQuestion && !s.running).toList();

    final totalNeedCount = contextSessions.where((s) => s.hasUnansweredQuestion).length;
    final totalRunningCount = contextSessions.where((s) => !s.hasUnansweredQuestion && s.running).length;
    final readyToolsCount = ctrl.tools.where((t) => t.state == 'ready').length;

    return Column(
      children: [
        // Top IDE avatar & live work-status bar
        SizedBox(
          height: 68,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
            scrollDirection: Axis.horizontal,
            children: [
              _ToolAvatarPill(
                toolId: 'all',
                label: l.t('全部', 'All'),
                sessionCount: contextSessions.length,
                runningCount: totalRunningCount,
                needCount: totalNeedCount,
                status: totalNeedCount > 0
                    ? _ToolStatusKind.needsYou
                    : (totalRunningCount > 0 ? _ToolStatusKind.working : _ToolStatusKind.ready),
                statusLabel: totalNeedCount > 0
                    ? l.t('待处理 $totalNeedCount', '$totalNeedCount pending')
                    : (totalRunningCount > 0
                        ? l.t('工作中 $totalRunningCount', '$totalRunningCount working')
                        : l.t('$readyToolsCount 个就绪', '$readyToolsCount ready')),
                selected: activeTool == 'all',
                p: p,
                onTap: () => setState(() => _selectedTool = 'all'),
              ),
              ...visibleTools.map((t) {
                final ok = t.state == 'ready';
                final toolSessions = contextSessions.where((s) => s.toolId == t.id).toList();
                final count = activeProject != null
                    ? toolSessions.length
                    : (toolSessions.isNotEmpty ? toolSessions.length : t.sessionCount);
                final toolNeed = toolSessions.where((s) => s.hasUnansweredQuestion).length;
                final toolRunning = toolSessions.where((s) => !s.hasUnansweredQuestion && s.running).length;
                final _ToolStatusKind statusKind;
                final String statusLabel;
                if (toolNeed > 0) {
                  statusKind = _ToolStatusKind.needsYou;
                  statusLabel = l.t('待处理 $toolNeed', '$toolNeed pending');
                } else if (toolRunning > 0) {
                  statusKind = _ToolStatusKind.working;
                  statusLabel = l.t('工作中 $toolRunning', '$toolRunning working');
                } else if (ok) {
                  statusKind = _ToolStatusKind.ready;
                  statusLabel = l.t('就绪空闲', 'Ready');
                } else if (t.isNotRunning) {
                  statusKind = _ToolStatusKind.notRunning;
                  statusLabel = l.t('未启动', 'Stopped');
                } else if (t.isNotInstalled) {
                  statusKind = _ToolStatusKind.notRunning;
                  statusLabel = l.t('未安装', 'Not Installed');
                } else {
                  statusKind = _ToolStatusKind.needsSetup;
                  statusLabel = l.t('待配置', 'Setup');
                }
                return Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: _ToolAvatarPill(
                    toolId: t.id,
                    label: _toolDisplayName(t.id),
                    sessionCount: count,
                    runningCount: toolRunning,
                    needCount: toolNeed,
                    status: statusKind,
                    statusLabel: statusLabel,
                    dimmed: !ok && toolRunning == 0 && toolNeed == 0,
                    selected: activeTool == t.id,
                    p: p,
                    onTap: () => setState(() => _selectedTool = t.id),
                  ),
                );
              }),
            ],
          ),
        ),

        // Active project filter pill (shown only when a specific project is selected)
        if (activeProject != null)
          _ActiveProjectBanner(
            group: activeProject,
            visibleCount: filtered.length,
            showMachine: ctrl.isAllMachinesMultiView,
            p: p,
            l: l,
            onSwitch: () => Scaffold.maybeOf(context)?.openDrawer(),
            onClear: () => ctrl.setProjectFilter(ProjectFilterGroup.allKey),
          ),

        // Inline status/setup banner when the selected tool is not ready (not_running / needs_setup / not_installed)
        if (activeTool != 'all' &&
            ctrl.tools.any((t) => t.id == activeTool && t.state != 'ready'))
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
            child: _ToolSetupCard(
              tool: ctrl.tools.firstWhere((t) => t.id == activeTool),
              p: p,
              launching: ctrl.isLaunchingTool(activeTool),
              onLaunch: () => ctrl.launchTool(activeTool),
              loggingIn: ctrl.isLoggingInTool(activeTool),
              onLogin: () => ctrl.loginTool(activeTool),
              onRecheck: () => ctrl.syncNode(),
            ),
          ),

        Expanded(
          child: RefreshIndicator(
            color: p.accent,
            onRefresh: () => ctrl.syncNode(),
            child: filtered.isEmpty
                ? ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    children: [
                      const SizedBox(height: 76),
                      Center(child: _BrandLogoMark(size: 56, p: p, glow: true)),
                      const SizedBox(height: 8),
                      Center(
                        child: Text(
                          ctrl.syncing
                              ? l.t('正在同步电脑上的会话列表…', 'Syncing sessions from computer…')
                              : l.t('还没有会话', 'No Sessions Yet'),
                          style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: p.text),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Center(
                        child: Text(
                          activeProject != null
                              ? l.t('当前筛选条件下没有会话', 'No sessions match this filter')
                              : l.t('点右上角 + 开一个新会话，或下拉刷新同步电脑记录', 'Tap + to start a session, or pull down to sync'),
                          style: TextStyle(fontSize: 13, color: p.text3),
                        ),
                      ),
                      if (activeProject != null) ...[
                        const SizedBox(height: 14),
                        Center(
                          child: OutlinedButton.icon(
                            onPressed: () {
                              setState(() => _selectedTool = 'all');
                              ctrl.setProjectFilter(ProjectFilterGroup.allKey);
                            },
                            style: OutlinedButton.styleFrom(
                              foregroundColor: p.accent,
                              side: BorderSide(color: p.accent.withValues(alpha: 0.45)),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                            ),
                            icon: const Icon(Icons.layers_outlined, size: 16),
                            label: Text(l.t('查看全部项目', 'Show All Projects')),
                          ),
                        ),
                      ],
                    ],
                  )
                : ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                    children: [
                      // Section 1: 需要你
                      if (needList.isNotEmpty) ...[
                        _SectionHead(title: l.t('需要你', 'Needs You'), count: needList.length, p: p),
                        const SizedBox(height: 8),
                        for (final s in needList) ...[
                          _NeedCard(
                            session: s,
                            machineLabel: ctrl.isAllMachinesMultiView
                                ? ctrl.machineDisplayName(s.machineUid, fallback: s.machineName)
                                : '',
                            p: p,
                            onTap: () => _open(context, s),
                          ),
                          const SizedBox(height: 8),
                        ],
                        const SizedBox(height: 10),
                      ],

                      // Section 2: 进行中
                      if (runningList.isNotEmpty) ...[
                        _SectionHead(title: l.t('进行中', 'Running'), count: runningList.length, p: p),
                        const SizedBox(height: 8),
                        for (final s in runningList) ...[
                          _SessionCard(
                            session: s,
                            machineLabel: ctrl.isAllMachinesMultiView
                                ? ctrl.machineDisplayName(s.machineUid, fallback: s.machineName)
                                : '',
                            selected: widget.isWide && ctrl.activeSession?.localId == s.localId,
                            p: p,
                            onTap: () => _open(context, s),
                            onRename: () => _showRenameSessionDialog(context, ctrl, s, p),
                            onDelete: () => _showDeleteSessionDialog(context, ctrl, s, p),
                          ),
                          const SizedBox(height: 8),
                        ],
                        const SizedBox(height: 10),
                      ],

                      // Section 3: 最近
                      if (recentList.isNotEmpty) ...[
                        _SectionHead(title: l.t('最近', 'Recent'), count: recentList.length, p: p),
                        const SizedBox(height: 8),
                        for (final s in recentList) ...[
                          _SessionCard(
                            session: s,
                            machineLabel: ctrl.isAllMachinesMultiView
                                ? ctrl.machineDisplayName(s.machineUid, fallback: s.machineName)
                                : '',
                            selected: widget.isWide && ctrl.activeSession?.localId == s.localId,
                            p: p,
                            onTap: () => _open(context, s),
                            onRename: () => _showRenameSessionDialog(context, ctrl, s, p),
                            onDelete: () => _showDeleteSessionDialog(context, ctrl, s, p),
                          ),
                          const SizedBox(height: 8),
                        ],
                      ],
                    ],
                  ),
          ),
        ),
      ],
    );
  }
}

class _SectionHead extends StatelessWidget {
  final String title;
  final int count;
  final _PocketPalette p;
  const _SectionHead({required this.title, required this.count, required this.p});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Text(
          title,
          style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: p.text2),
        ),
        const SizedBox(width: 6),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
          decoration: BoxDecoration(
            color: p.surface2,
            borderRadius: BorderRadius.circular(99),
          ),
          child: Text('$count', style: TextStyle(fontSize: 11, color: p.text3)),
        ),
      ],
    );
  }
}

class _NeedCard extends StatelessWidget {
  final PocketSession session;
  final String machineLabel;
  final _PocketPalette p;
  final VoidCallback onTap;
  const _NeedCard({
    required this.session,
    this.machineLabel = '',
    required this.p,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final s = session;
    final hasProj = s.effectiveProjectName.isNotEmpty;
    final hasTag = hasProj || machineLabel.isNotEmpty;
    final tagText = hasProj
        ? (machineLabel.isNotEmpty ? '$machineLabel · ${s.effectiveProjectName}' : s.effectiveProjectName)
        : machineLabel;
    return Material(
      color: p.surface,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: p.warning.withValues(alpha: 0.55)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  _ToolAvatar(
                    toolId: s.toolId,
                    size: 24,
                    p: p,
                    status: _ToolStatusKind.needsYou,
                    showStatusDot: true,
                    ringColor: p.warning.withValues(alpha: 0.7),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      s.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: p.text),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(
                      color: p.warningSoft,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      '待处理',
                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: p.warning),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  if (hasTag) ...[
                    Flexible(
                      flex: 0,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 168),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                          decoration: BoxDecoration(
                            color: p.surface2,
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: p.border),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                hasProj ? Icons.folder_outlined : Icons.laptop_mac_rounded,
                                size: 11.5,
                                color: p.text2,
                              ),
                              const SizedBox(width: 4),
                              Flexible(
                                child: Text(
                                  tagText,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w500,
                                    color: p.text2,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                  ],
                  Expanded(
                    child: Text(
                      s.lastPreview.isNotEmpty ? s.lastPreview : '等待你的选择确认',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12.5, color: p.text2),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: onTap,
                    style: FilledButton.styleFrom(
                      backgroundColor: p.warning,
                      foregroundColor: Colors.black87,
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 0),
                      minimumSize: const Size(0, 30),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                    child: const Text('处理', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ToolAvatarPill extends StatelessWidget {
  final String toolId;
  final String label;
  final int sessionCount;
  final int runningCount;
  final int needCount;
  final _ToolStatusKind status;
  final String statusLabel;
  final bool dimmed;
  final bool selected;
  final _PocketPalette p;
  final VoidCallback onTap;

  const _ToolAvatarPill({
    required this.toolId,
    required this.label,
    required this.sessionCount,
    this.runningCount = 0,
    this.needCount = 0,
    required this.status,
    required this.statusLabel,
    this.dimmed = false,
    required this.selected,
    required this.p,
    required this.onTap,
  });

  Color _statusTextColor() {
    switch (status) {
      case _ToolStatusKind.needsYou:
        return p.warning;
      case _ToolStatusKind.working:
        return p.accent;
      case _ToolStatusKind.ready:
        return p.success;
      case _ToolStatusKind.notRunning:
        return p.text3;
      case _ToolStatusKind.needsSetup:
        return p.warning;
      case _ToolStatusKind.none:
        return p.text3;
    }
  }

  @override
  Widget build(BuildContext context) {
    final statusColor = _statusTextColor();
    final isActive = runningCount > 0 || needCount > 0;
    final borderColor = selected
        ? p.accent
        : (needCount > 0
            ? p.warning.withValues(alpha: 0.48)
            : (runningCount > 0 ? p.accent.withValues(alpha: 0.42) : p.border));

    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.fromLTRB(8, 6, 11, 6),
        decoration: BoxDecoration(
          color: selected ? p.accentSoft : p.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: borderColor, width: selected ? 1.35 : 1),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _ToolAvatar(
              toolId: toolId,
              size: 32,
              p: p,
              status: status,
              showStatusDot: true,
              dimmed: dimmed,
              ringColor: needCount > 0
                  ? p.warning
                  : (runningCount > 0 ? p.accent : null),
            ),
            const SizedBox(width: 9),
            Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      label,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                        color: selected ? p.accent : p.text,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 5.5, vertical: 1),
                      decoration: BoxDecoration(
                        color: selected
                            ? p.accent.withValues(alpha: p.isDark ? 0.24 : 0.16)
                            : p.surface2,
                        borderRadius: BorderRadius.circular(99),
                      ),
                      child: Text(
                        '$sessionCount',
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                          color: selected ? p.accent : p.text2,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2.5),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (status == _ToolStatusKind.working) ...[
                      SizedBox(
                        width: 9,
                        height: 9,
                        child: CircularProgressIndicator(
                          strokeWidth: 1.6,
                          color: p.accent,
                        ),
                      ),
                      const SizedBox(width: 4),
                    ],
                    Text(
                      statusLabel,
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: isActive ? FontWeight.w600 : FontWeight.w500,
                        color: isActive
                            ? statusColor
                            : (status == _ToolStatusKind.needsSetup ? p.warning : p.text3),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

