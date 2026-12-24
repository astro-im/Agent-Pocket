part of '../../main.dart';

class _SettingsTab extends StatelessWidget {
  final PocketController ctrl;
  final _PocketPalette p;
  final int? padSection; // null on phone (all sections); 0..3 on iPad split view
  const _SettingsTab({required this.ctrl, required this.p, this.padSection});

  @override
  Widget build(BuildContext context) {
    final l = ctrl.l10n;
    final showAll = padSection == null;
    final showMachines = showAll || padSection == 0;
    final showTools = showAll || padSection == 1;
    final showPrefs = showAll || padSection == 2;
    final showAccount = showAll || padSection == 3;

    String? padHeaderTitle;
    String? padHeaderSubtitle;
    if (padSection == 0) {
      padHeaderTitle = l.t('我的电脑', 'My Computers');
      padHeaderSubtitle = l.t('管理已绑定的电脑、切换默认主机或一键远程更新 Connector', 'Manage paired computers, switch active host, or update Connector remotely');
    } else if (padSection == 1) {
      padHeaderTitle = l.t('本机工具体检', 'Desktop Tools');
      padHeaderSubtitle = l.t('查看当前主机上 Antigravity、Codex、DSH 与 Grok Build 的就绪状态', 'Check runtime status of Antigravity, Codex, DSH & Grok Build on this host');
    } else if (padSection == 2) {
      padHeaderTitle = l.t('外观、语言与通知', 'Appearance, Language & Notifications');
      padHeaderSubtitle = l.t('自定义 iPad 控制台主题、显示语言与顶部消息横幅', 'Customize theme, language, and top notification banners');
    } else if (padSection == 3) {
      padHeaderTitle = l.t('账号与多端同步', 'Account & Multi-Device Sync');
      padHeaderSubtitle = l.t('同一账号可在 iPhone 与 iPad 间实时同步已绑定电脑与会话', 'Use the same account to sync computers and sessions across iPhone & iPad');
    }

    final listView = ListView(
      padding: EdgeInsets.fromLTRB(
        showAll ? 16 : 28,
        showAll ? 16 : 24,
        showAll ? 16 : 28,
        28,
      ),
      children: [
        if (padHeaderTitle != null) ...[
          Text(
            padHeaderTitle,
            style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700, letterSpacing: -0.3, color: p.text),
          ),
          if (padHeaderSubtitle != null) ...[
            const SizedBox(height: 4),
            Text(padHeaderSubtitle, style: TextStyle(fontSize: 13.5, height: 1.4, color: p.text2)),
          ],
          const SizedBox(height: 20),
        ],
        if (showMachines) ...[
        // Paired Machines Card
        Row(
          children: [
            Padding(
              padding: const EdgeInsets.only(left: 4, bottom: 8),
              child: Text(
                l.t('我的电脑（${ctrl.machines.length}）', 'My Computers (${ctrl.machines.length})'),
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.text2),
              ),
            ),
            const Spacer(),
            GestureDetector(
              onTap: () => _showAddMachineDialog(context, ctrl, p),
              child: Padding(
                padding: const EdgeInsets.only(right: 4, bottom: 8),
                child: Text(
                  l.t('+ 添加电脑', '+ Add Computer'),
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.accent),
                ),
              ),
            ),
          ],
        ),
        Material(
          color: p.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: p.border),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (int i = 0; i < ctrl.machines.length; i++) ...[
                if (i > 0) Divider(height: 1, color: p.border),
                Builder(builder: (_) {
                  final m = ctrl.machines[i];
                  final isCurrent = m.nodeUid == ctrl.pairedNodeUid;
                  final verText = m.connectorVersion.isEmpty
                      ? l.t('旧版 Connector', 'Legacy Connector')
                      : 'v${m.connectorVersion}${m.connectorCommit.isNotEmpty ? " · ${m.connectorCommit}" : ""}';
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      ListTile(
                        onTap: () => ctrl.selectMachine(m.nodeUid),
                        leading: Container(
                          width: 38,
                          height: 38,
                          decoration: BoxDecoration(
                            color: isCurrent ? p.accentSoft : p.surface2,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Icon(
                            Icons.laptop_mac_rounded,
                            color: isCurrent ? p.accent : p.text2,
                            size: 20,
                          ),
                        ),
                        title: Row(
                          children: [
                            Container(
                              width: 7,
                              height: 7,
                              margin: const EdgeInsets.only(right: 7),
                              decoration: BoxDecoration(
                                color: ctrl.isMachineOnline(m.nodeUid) ? p.success : p.text3,
                                shape: BoxShape.circle,
                              ),
                            ),
                            Expanded(
                              child: Text(
                                m.displayName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w600,
                                  color: p.text,
                                ),
                              ),
                            ),
                            if (m.unauthorized) ...[
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: p.danger.withValues(alpha: p.isDark ? 0.18 : 0.10),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  l.t('无权访问', 'Unauthorized'),
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w600,
                                    color: p.danger,
                                  ),
                                ),
                              ),
                            ] else if (m.updateAvailable) ...[
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: p.warningSoft,
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  l.t('有更新', 'Update'),
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w600,
                                    color: p.warning,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        subtitle: Text(
                          '${m.remark.trim().isNotEmpty && m.remark.trim() != m.hostName ? "${m.hostName} · " : ""}${m.os.isNotEmpty ? "${m.os} · " : ""}$verText · ${l.t("端点", "Node")} ${m.nodeUid}',
                          style: TextStyle(fontSize: 11.5, color: p.text3),
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (isCurrent)
                              Icon(Icons.check_circle_rounded, size: 18, color: p.accent)
                            else
                              Text(l.t('切换', 'Switch'), style: TextStyle(fontSize: 12, color: p.text2)),
                            if (!m.unauthorized) ...[
                              const SizedBox(width: 2),
                              IconButton(
                                tooltip: l.t('重命名电脑', 'Rename Computer'),
                                icon: Icon(Icons.edit_outlined, size: 17, color: p.text2),
                                visualDensity: VisualDensity.compact,
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(minWidth: 30, minHeight: 32),
                                onPressed: () => _showRenameMachineDialog(context, ctrl, p, m),
                              ),
                            ],
                            const SizedBox(width: 2),
                            IconButton(
                              tooltip: l.t('移除电脑', 'Remove Computer'),
                              icon: Icon(Icons.delete_outline_rounded, size: 18, color: p.danger.withValues(alpha: 0.8)),
                              visualDensity: VisualDensity.compact,
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(minWidth: 30, minHeight: 32),
                              onPressed: () => _confirmRemoveMachineDialog(context, ctrl, p, m),
                            ),
                          ],
                        ),
                      ),
                      if (m.unauthorized)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
                          child: Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: p.danger.withValues(alpha: p.isDark ? 0.15 : 0.08),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: p.danger.withValues(alpha: 0.4)),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    l.t('当前账号尚未绑定此电脑或已在电脑端解绑', 'Not bound to this account or unpaired on desktop'),
                                    style: TextStyle(fontSize: 12, color: p.danger),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                FilledButton(
                                  onPressed: () => _showAddMachineDialog(
                                    context,
                                    ctrl,
                                    p,
                                    isRepair: true,
                                    initialUid: m.nodeUid,
                                  ),
                                  style: FilledButton.styleFrom(
                                    backgroundColor: p.accent,
                                    foregroundColor: Colors.white,
                                    padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 0),
                                    minimumSize: const Size(0, 29),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                  ),
                                  child: Text(
                                    l.t('重新输入配对码', 'Enter Pairing Code'),
                                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      if (!m.unauthorized && (m.updateAvailable || m.updateStatus.isNotEmpty))
                        Padding(
                          padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
                          child: Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: m.updateAvailable ? p.warningSoft : p.surface2,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: m.updateAvailable
                                    ? p.warning.withValues(alpha: 0.45)
                                    : p.border,
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  m.updateStatus.isNotEmpty
                                      ? m.updateStatus
                                      : (m.latestCommit.isNotEmpty
                                          ? '桌面端 Agent 有新版本（最新提交 ${m.latestCommit}），更新后可体验最新功能。'
                                          : '当前桌面端 Connector 版本较旧，建议更新到最新版。'),
                                  style: TextStyle(
                                    fontSize: 12,
                                    height: 1.4,
                                    color: m.updateAvailable ? p.warning : p.text2,
                                  ),
                                ),
                                if (m.updateAvailable) ...[
                                  const SizedBox(height: 8),
                                  Row(
                                    children: [
                                      FilledButton(
                                        onPressed: m.updating
                                            ? null
                                            : () => ctrl.triggerConnectorUpdate(m.nodeUid),
                                        style: FilledButton.styleFrom(
                                          backgroundColor: p.accent,
                                          foregroundColor: Colors.white,
                                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 0),
                                          minimumSize: const Size(0, 30),
                                          shape: RoundedRectangleBorder(
                                            borderRadius: BorderRadius.circular(8),
                                          ),
                                        ),
                                        child: Text(
                                          m.updating ? '更新中…' : '一键远程更新',
                                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      OutlinedButton(
                                        onPressed: () {
                                          final cmd = m.os == 'windows'
                                              ? _kInstallCliWindows
                                              : _kInstallCliUnix;
                                          Clipboard.setData(
                                            ClipboardData(text: cmd),
                                          );
                                          HapticFeedback.lightImpact();
                                          _showOverlayToast(context, p, '复制成功 · 桌面端更新命令');
                                        },
                                        style: OutlinedButton.styleFrom(
                                          foregroundColor: p.text,
                                          side: BorderSide(color: p.border),
                                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 0),
                                          minimumSize: const Size(0, 30),
                                          shape: RoundedRectangleBorder(
                                            borderRadius: BorderRadius.circular(8),
                                          ),
                                        ),
                                        child: const Text('复制更新命令', style: TextStyle(fontSize: 12)),
                                      ),
                                    ],
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                    ],
                  );
                }),
              ],
            ],
          ),
        ),
        const SizedBox(height: 16),
        ],

        // Tools status
        if (showTools && ctrl.tools.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 8),
            child: Text(
              l.t('本机工具体检', 'Desktop Tools'),
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.text2),
            ),
          ),
          Container(
            decoration: BoxDecoration(
              color: p.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: p.border),
            ),
            child: Column(
              children: [
                for (int i = 0; i < ctrl.tools.length; i++) ...[
                  if (i > 0) Divider(height: 1, color: p.border),
                  _ToolRow(
                    tool: ctrl.tools[i],
                    p: p,
                    launching: ctrl.isLaunchingTool(ctrl.tools[i].id),
                    onLaunch: () => ctrl.launchTool(ctrl.tools[i].id),
                    loggingIn: ctrl.isLoggingInTool(ctrl.tools[i].id),
                    onLogin: () => ctrl.loginTool(ctrl.tools[i].id),
                    onRecheck: () => ctrl.syncNode(),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 16),
        ] else if (showTools && !showAll) ...[
          Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: p.surface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: p.border),
            ),
            child: Column(
              children: [
                Icon(Icons.build_circle_outlined, size: 32, color: p.text3),
                const SizedBox(height: 10),
                Text(
                  l.t('暂未收到工具体检信息，请稍候或刷新同步', 'No desktop tool status yet. Try syncing again.'),
                  style: TextStyle(fontSize: 13.5, color: p.text2),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
        ],

        if (showPrefs) ...[
        // Appearance, Language & Notifications
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 8),
          child: Text(
            l.t('通知、语言与外观', 'Notifications, Language & Appearance'),
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.text2),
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
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.language_rounded, size: 17, color: p.accent),
                        const SizedBox(width: 7),
                        Text(
                          l.t('界面语言', 'Language'),
                          style: TextStyle(fontSize: 14, color: p.text),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(3),
                      decoration: BoxDecoration(
                        color: p.surface2,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: p.border),
                      ),
                      child: Row(
                        children: AppLocaleMode.values.map((m) {
                          final sel = ctrl.localeMode == m;
                          return Expanded(
                            child: GestureDetector(
                              onTap: () => ctrl.setLocaleMode(m),
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 140),
                                padding: const EdgeInsets.symmetric(vertical: 7),
                                decoration: BoxDecoration(
                                  color: sel ? p.surface : Colors.transparent,
                                  borderRadius: BorderRadius.circular(7),
                                  border: sel ? Border.all(color: p.accent.withValues(alpha: 0.45)) : null,
                                ),
                                child: Center(
                                  child: Text(
                                    l.modeDisplayName(m),
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: sel ? FontWeight.w600 : FontWeight.w400,
                                      color: sel ? p.accent : p.text2,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          );
                        }).toList(),
                      ),
                    ),
                  ],
                ),
              ),
              Divider(height: 1, color: p.border),
              SwitchListTile(
                value: ctrl.notifyBannerEnabled,
                onChanged: (_) => ctrl.toggleNotifyBanner(),
                activeThumbColor: p.accent,
                title: Text(l.t('新消息顶部通知横幅', 'Top Notification Banner'), style: TextStyle(fontSize: 14, color: p.text)),
                subtitle: Text(
                  l.t('收到新回复或待选择时在顶部弹出，支持上滑关闭', 'Show banner on new replies or prompts; swipe up to dismiss'),
                  style: TextStyle(fontSize: 12, color: p.text3),
                ),
              ),
              Divider(height: 1, color: p.border),
              SwitchListTile(
                value: ctrl.notifySoundEnabled,
                onChanged: (_) => ctrl.toggleNotifySound(),
                activeThumbColor: p.accent,
                title: Row(
                  children: [
                    Flexible(
                      child: Text(
                        l.t('完成提示音（Pocket Chime）', 'Completion Sound (Pocket Chime)'),
                        style: TextStyle(fontSize: 14, color: p.text),
                      ),
                    ),
                    const SizedBox(width: 8),
                    InkWell(
                      borderRadius: BorderRadius.circular(999),
                      onTap: () => ctrl.previewCompletionFeedback(),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: p.accentSoft,
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(color: p.accent.withValues(alpha: 0.35)),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.volume_up_rounded, size: 13, color: p.accent),
                            const SizedBox(width: 3),
                            Text(
                              l.t('试听', 'Preview'),
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: p.accent,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                subtitle: Text(
                  l.t('Agent 完成回复或等待选择时播放柔和双音提示，不打断音乐', 'Play a gentle chime when an agent finishes or asks a question'),
                  style: TextStyle(fontSize: 12, color: p.text3),
                ),
              ),
              Divider(height: 1, color: p.border),
              SwitchListTile(
                value: ctrl.notifyHapticEnabled,
                onChanged: (_) => ctrl.toggleNotifyHaptic(),
                activeThumbColor: p.accent,
                title: Text(l.t('完成震动反馈', 'Completion Haptics'), style: TextStyle(fontSize: 14, color: p.text)),
                subtitle: Text(
                  l.t('Agent 完成任务或需要确认时触发清脆双拍震动', 'Trigger a crisp double-tap haptic when an agent finishes'),
                  style: TextStyle(fontSize: 12, color: p.text3),
                ),
              ),
              Divider(height: 1, color: p.border),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          ctrl.isDarkMode ? Icons.dark_mode_outlined : Icons.light_mode_outlined,
                          size: 17,
                          color: p.accent,
                        ),
                        const SizedBox(width: 7),
                        Text(
                          l.t('外观模式（白天 / 黑夜）', 'Appearance (Light / Dark)'),
                          style: TextStyle(fontSize: 14, color: p.text),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(3),
                      decoration: BoxDecoration(
                        color: p.surface2,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: p.border),
                      ),
                      child: Row(
                        children: [
                          (AppThemeMode.system, Icons.brightness_auto_rounded, l.t('跟随系统', 'System')),
                          (AppThemeMode.light, Icons.light_mode_rounded, l.t('白天', 'Light')),
                          (AppThemeMode.dark, Icons.dark_mode_rounded, l.t('黑夜', 'Dark')),
                        ].map((item) {
                          final sel = ctrl.themeMode == item.$1;
                          return Expanded(
                            child: GestureDetector(
                              onTap: () => ctrl.setThemeMode(item.$1),
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 140),
                                padding: const EdgeInsets.symmetric(vertical: 7),
                                decoration: BoxDecoration(
                                  color: sel ? p.surface : Colors.transparent,
                                  borderRadius: BorderRadius.circular(7),
                                  border: sel ? Border.all(color: p.accent.withValues(alpha: 0.45)) : null,
                                ),
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Icon(
                                      item.$2,
                                      size: 14,
                                      color: sel ? p.accent : p.text2,
                                    ),
                                    const SizedBox(width: 5),
                                    Text(
                                      item.$3,
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: sel ? FontWeight.w600 : FontWeight.w400,
                                        color: sel ? p.accent : p.text2,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        }).toList(),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        ],

        if (showAccount) ...[
        // Account & IM Relay section (bottom on phone portrait)
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 8),
          child: Text(
            l.t('账号与中转通道', 'Account & Relay'),
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.text2),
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
            children: [
              // Account row
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 13, 10, 13),
                child: Row(
                  children: [
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: p.surface2,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(Icons.person_outline_rounded, color: p.text2, size: 20),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            ctrl.accountName.isEmpty ? l.t('本机账号', 'Local Account') : ctrl.accountName,
                            style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: p.text),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'IM UID: ${ctrl.phoneUid}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12, fontFamily: 'Menlo', color: p.text3),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: l.t('复制 IM UID', 'Copy IM UID'),
                      icon: Icon(Icons.copy_rounded, size: 16, color: p.text3),
                      visualDensity: VisualDensity.compact,
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: ctrl.phoneUid));
                        HapticFeedback.lightImpact();
                        _showOverlayToast(context, p, l.t('已复制 IM UID', 'Copied IM UID'));
                      },
                    ),
                  ],
                ),
              ),
              Divider(height: 1, color: p.border),
              // IM Relay status row
              Padding(
                padding: const EdgeInsets.all(14),
                child: Row(
                  children: [
                    _BrandLogoMark(size: 38, p: p),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            l.appNameBilingual,
                            style: TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w600,
                              letterSpacing: -0.2,
                              color: p.text,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            ctrl.sdkVersion.isNotEmpty
                                ? l.t(
                                    'Astro IM 中转 · im_net_sdk ${ctrl.sdkVersion}',
                                    'Astro IM Relay · im_net_sdk ${ctrl.sdkVersion}',
                                  )
                                : l.t('随时随地控制电脑上的 AI 助手', 'Control your desktop AI agents anywhere'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12, color: p.text3),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: p.successSoft,
                        borderRadius: BorderRadius.circular(99),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 6,
                            height: 6,
                            decoration: BoxDecoration(color: p.success, shape: BoxShape.circle),
                          ),
                          const SizedBox(width: 5),
                          Text(
                            l.t('已连接', 'Online'),
                            style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: p.success),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              if (AppUpdater.canCheckUpdate) ...[
                Divider(height: 1, color: p.border),
                _AppUpdateSettingsRow(p: p, l: l),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        // Standalone Sign Out action
        Material(
          color: p.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: p.border),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => _confirmSignOutDialog(context, ctrl, p),
            splashColor: p.danger.withValues(alpha: 0.08),
            highlightColor: p.danger.withValues(alpha: 0.05),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 13),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.logout_rounded, size: 17, color: p.danger),
                  const SizedBox(width: 7),
                  Text(
                    l.t('退出登录', 'Sign Out'),
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w600,
                      color: p.danger,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        ],
      ],
    );

    if (showAll) return listView;
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 740),
        child: listView,
      ),
    );
  }
}

