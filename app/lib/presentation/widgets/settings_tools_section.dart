part of '../../main.dart';

class _SettingsToolsSection extends StatefulWidget {
  final PocketController ctrl;
  final _PocketPalette p;
  final bool showSectionHeader;

  const _SettingsToolsSection({
    required this.ctrl,
    required this.p,
    this.showSectionHeader = true,
  });

  @override
  State<_SettingsToolsSection> createState() => _SettingsToolsSectionState();
}

class _SettingsToolsSectionState extends State<_SettingsToolsSection> {
  bool _showNotInstalled = false;

  int _sortPriority(ToolBadge t) {
    switch (t.state) {
      case 'ready':
        return 0;
      case 'not_running':
        return 1;
      case 'needs_setup':
        return 2;
      default:
        return 3;
    }
  }

  Widget _buildMachineContextHeader(
    PairedMachine? active,
    List<ToolBadge> tools,
    _PocketPalette p,
    AppL10n l,
  ) {
    final c = widget.ctrl;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
      color: p.surface2.withValues(alpha: p.isDark ? 0.55 : 0.72),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildActiveMachineRow(active, p, l),
          if (c.machines.length > 1) ...[
            const SizedBox(height: 10),
            _buildMachineSwitcherStrip(p),
          ],
          if (tools.isNotEmpty) ...[
            const SizedBox(height: 10),
            _buildStatusSummaryRow(tools, p, l),
          ],
        ],
      ),
    );
  }

  Widget _buildActiveMachineRow(PairedMachine? active, _PocketPalette p, AppL10n l) {
    final c = widget.ctrl;
    final online = active != null && c.isMachineOnline(active.nodeUid);
    final unauthorized = active?.unauthorized == true;
    final hasRemark = active != null &&
        active.remark.trim().isNotEmpty &&
        active.remark.trim() != active.hostName.trim();
    final metaLine = active == null
        ? l.t('尚未绑定电脑', 'No computer paired')
        : [
            if (hasRemark) active.hostName,
            if (active.os.isNotEmpty) active.os,
            if (active.connectorVersion.isNotEmpty) 'v${active.connectorVersion}',
          ].join(' · ');
    final statusColor = unauthorized ? p.danger : (online ? p.success : p.text3);
    final statusLabel = unauthorized
        ? l.t('无权访问', 'Unauthorized')
        : (online ? l.t('在线', 'Online') : l.t('离线', 'Offline'));

    return Row(
      children: [
        Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(color: p.accentSoft, borderRadius: BorderRadius.circular(9)),
          child: Icon(Icons.laptop_mac_rounded, size: 18, color: p.accent),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Flexible(
                    child: Text(
                      active?.displayName ?? l.t('当前电脑', 'Current Computer'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: p.text),
                    ),
                  ),
                  const SizedBox(width: 7),
                  _buildStatusBadgePill(statusLabel, statusColor, p),
                ],
              ),
              if (metaLine.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(
                  metaLine,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.5, color: p.text3),
                ),
              ],
            ],
          ),
        ),
        Tooltip(
          message: l.t('重新体检', 'Recheck tools'),
          child: IconButton(
            onPressed: c.syncing ? null : () => c.syncNode(),
            visualDensity: VisualDensity.compact,
            icon: c.syncing
                ? SizedBox(
                    width: 15,
                    height: 15,
                    child: CircularProgressIndicator(strokeWidth: 1.8, color: p.accent),
                  )
                : Icon(Icons.refresh_rounded, size: 18, color: p.text2),
          ),
        ),
      ],
    );
  }

  Widget _buildStatusBadgePill(String label, Color color, _PocketPalette p) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6.5, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: p.isDark ? 0.18 : 0.12),
        borderRadius: BorderRadius.circular(99),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(width: 5.5, height: 5.5, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
          const SizedBox(width: 4),
          Text(label, style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: color)),
        ],
      ),
    );
  }

  Widget _buildMachineSwitcherStrip(_PocketPalette p) {
    final c = widget.ctrl;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (int i = 0; i < c.machines.length; i++) ...[
            if (i > 0) const SizedBox(width: 7),
            _buildMachinePill(c.machines[i], p),
          ],
        ],
      ),
    );
  }

  Widget _buildStatusSummaryRow(List<ToolBadge> tools, _PocketPalette p, AppL10n l) {
    final readyCount = tools.where((t) => t.isReady).length;
    final notRunningCount = tools.where((t) => t.isNotRunning).length;
    final needsSetupCount = tools.where((t) => t.state == 'needs_setup').length;
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        _buildSummaryPill(l.t('$readyCount 就绪', '$readyCount ready'), readyCount > 0 ? p.success : p.text3, p),
        if (notRunningCount > 0)
          _buildSummaryPill(l.t('$notRunningCount 未启动', '$notRunningCount stopped'), p.text2, p),
        if (needsSetupCount > 0)
          _buildSummaryPill(l.t('$needsSetupCount 待补齐', '$needsSetupCount needs setup'), p.warning, p),
      ],
    );
  }

  Widget _buildMachinePill(PairedMachine m, _PocketPalette p) {
    final c = widget.ctrl;
    final selected = m.nodeUid == c.pairedNodeUid;
    final online = c.isMachineOnline(m.nodeUid);
    return GestureDetector(
      onTap: selected ? null : () => c.selectMachine(m.nodeUid),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? p.accentSoft : p.surface,
          borderRadius: BorderRadius.circular(9),
          border: Border.all(
            color: selected ? p.accent.withValues(alpha: 0.65) : p.border,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(
                color: m.unauthorized ? p.danger : (online ? p.success : p.text3),
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 6),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 150),
              child: Text(
                m.displayName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: selected ? p.accent : p.text2,
                ),
              ),
            ),
            if (selected) ...[
              const SizedBox(width: 4),
              Icon(Icons.check_rounded, size: 13.5, color: p.accent),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildSummaryPill(String text, Color color, _PocketPalette p) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7.5, vertical: 2.5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: p.isDark ? 0.16 : 0.10),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }

  Widget _buildEmptyBody(PairedMachine? active, _PocketPalette p, AppL10n l) {
    final c = widget.ctrl;
    final isUnauthorized = active?.unauthorized == true;
    final host = active?.displayName ?? l.t('当前电脑', 'current computer');
    final msg = isUnauthorized
        ? l.t('「$host」尚未授权当前账号，请重新配对后再查看工具状态', '"$host" is not authorized for this account.')
        : l.t('暂未收到「$host」的工具体检信息，请确认电脑在线后刷新', 'No tool diagnostics from "$host" yet. Tap refresh to sync.');
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 20),
      child: Column(
        children: [
          Icon(
            isUnauthorized ? Icons.lock_outline_rounded : Icons.build_circle_outlined,
            size: 26,
            color: isUnauthorized ? p.danger : p.text3,
          ),
          const SizedBox(height: 8),
          Text(
            msg,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12.5, height: 1.45, color: p.text2),
          ),
          if (!isUnauthorized) ...[
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: c.syncing ? null : () => c.syncNode(),
              style: OutlinedButton.styleFrom(
                foregroundColor: p.accent,
                side: BorderSide(color: p.accent.withValues(alpha: 0.45)),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 0),
                minimumSize: const Size(0, 32),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
              ),
              icon: const Icon(Icons.refresh_rounded, size: 15),
              label: Text(l.t('立即体检', 'Run Check'), style: const TextStyle(fontSize: 12)),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.ctrl;
    final p = widget.p;
    final l = c.l10n;
    final active = c.activeMachine;
    final tools = c.toolsForMachine(active?.nodeUid);
    final installed = tools.where((t) => !t.isNotInstalled).toList()
      ..sort((a, b) => _sortPriority(a).compareTo(_sortPriority(b)));
    final notInstalled = tools.where((t) => t.isNotInstalled).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.showSectionHeader)
          Padding(
            padding: const EdgeInsets.only(left: 4, right: 4, bottom: 8),
            child: Row(
              children: [
                Text(
                  l.t('电脑工具体检', 'Computer Tools'),
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.text2),
                ),
                if (c.machines.length > 1 && active != null) ...[
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '· ${active.displayName}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11.5, color: p.text3),
                    ),
                  ),
                ],
              ],
            ),
          ),
        Material(
          color: p.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: p.border),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildMachineContextHeader(active, tools, p, l),
              Divider(height: 1, color: p.border),
              if (tools.isEmpty)
                _buildEmptyBody(active, p, l)
              else ...[
                for (int i = 0; i < installed.length; i++) ...[
                  if (i > 0) Divider(height: 1, color: p.border),
                  _ToolRow(
                    tool: installed[i],
                    p: p,
                    launching: c.isLaunchingTool(installed[i].id),
                    onLaunch: () => c.launchTool(installed[i].id),
                    loggingIn: c.isLoggingInTool(installed[i].id),
                    onLogin: () => c.loginTool(installed[i].id),
                    rechecking: c.syncing,
                    onRecheck: () => c.syncNode(),
                  ),
                ],
                if (notInstalled.isNotEmpty) ...[
                  if (installed.isNotEmpty) Divider(height: 1, color: p.border),
                  InkWell(
                    onTap: () => setState(() => _showNotInstalled = !_showNotInstalled),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                      child: Row(
                        children: [
                          Icon(Icons.download_for_offline_outlined, size: 15, color: p.text3),
                          const SizedBox(width: 7),
                          Expanded(
                            child: Text(
                              l.t(
                                '未安装工具（${notInstalled.length}）',
                                'Not installed (${notInstalled.length})',
                              ),
                              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: p.text3),
                            ),
                          ),
                          Icon(
                            _showNotInstalled
                                ? Icons.keyboard_arrow_up_rounded
                                : Icons.keyboard_arrow_down_rounded,
                            size: 17,
                            color: p.text3,
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (_showNotInstalled)
                    for (int i = 0; i < notInstalled.length; i++) ...[
                      Divider(height: 1, color: p.border),
                      _ToolRow(
                        tool: notInstalled[i],
                        p: p,
                        rechecking: c.syncing,
                        onRecheck: () => c.syncNode(),
                      ),
                    ],
                ],
              ],
            ],
          ),
        ),
      ],
    );
  }
}
