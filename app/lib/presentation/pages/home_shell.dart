part of '../../main.dart';

class _HomeShell extends StatefulWidget {
  final PocketController ctrl;
  final _PocketPalette p;
  const _HomeShell({required this.ctrl, required this.p});

  @override
  State<_HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<_HomeShell> {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  int _tab = 0;
  int _settingsSection = 0; // 0: computers, 1: tools, 2: preferences, 3: account
  StreamSubscription<PocketNotice>? _noticeSub;
  OverlayEntry? _noticeOverlay;
  PocketNotice? _activeNotice;
  Timer? _noticeTimer;
  bool _otaAutoChecked = false;

  @override
  void initState() {
    super.initState();
    _noticeSub = widget.ctrl.notices.listen(_onNotice);
    widget.ctrl.addListener(_onControllerChanged);
    _scheduleSilentOtaCheck();
  }

  void _onControllerChanged() {
    final active = _activeNotice;
    if (active != null && active.isApproval && !active.session.hasPendingApproval) {
      _dismissNotice();
    }
  }

  void _scheduleSilentOtaCheck() {
    if (_otaAutoChecked || !AppUpdater.canCheckUpdate) return;
    _otaAutoChecked = true;
    Future<void>.delayed(const Duration(seconds: 2), () async {
      if (!mounted) return;
      final res = await AppUpdater.checkForUpdate();
      if (!mounted || !res.hasUpdate || res.latest == null) return;
      final p = _PocketPalette.of(widget.ctrl.isDarkMode);
      await _showAppUpdateDialog(
        context,
        p,
        widget.ctrl.l10n,
        res.current,
        res.latest!,
      );
    });
  }

  @override
  void dispose() {
    _dismissNotice();
    widget.ctrl.removeListener(_onControllerChanged);
    _noticeSub?.cancel();
    super.dispose();
  }

  void _dismissNotice() {
    _noticeTimer?.cancel();
    _noticeTimer = null;
    _noticeOverlay?.remove();
    _noticeOverlay = null;
    _activeNotice = null;
  }

  void _onNotice(PocketNotice n) {
    if (!mounted || !widget.ctrl.notifyBannerEnabled) return;
    if (n.isApproval && !n.session.hasPendingApproval) return;
    _dismissNotice();
    final overlay = Overlay.maybeOf(context);
    if (overlay == null) return;
    final p = _PocketPalette.of(widget.ctrl.isDarkMode);
    _activeNotice = n;

    _noticeOverlay = OverlayEntry(
      builder: (ctx) => _TopNoticeBanner(
        notice: n,
        p: p,
        onDismiss: _dismissNotice,
        onOpen: () {
          _dismissNotice();
          widget.ctrl.openSession(n.session, fromApprovalNotice: n.isApproval);
          if (!mounted) return;
          final isWide = MediaQuery.of(context).size.width >= 768;
          if (!isWide) {
            Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => _SessionDetailPage(ctrl: widget.ctrl)),
            );
          }
        },
      ),
    );
    overlay.insert(_noticeOverlay!);
    _noticeTimer = Timer(const Duration(seconds: 4), _dismissNotice);
  }

  Widget _buildSettingsIconButton({
    required PocketController c,
    required _PocketPalette p,
    required AppL10n l,
    required VoidCallback onTap,
    bool active = false,
  }) {
    final hasUpdate = c.anyMachineUpdateAvailable;
    return Tooltip(
      message: l.t('设置', 'Settings'),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: active ? p.accentSoft : p.surface,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: active ? p.accent.withValues(alpha: 0.45) : p.border,
                ),
              ),
              child: Icon(
                Icons.settings_outlined,
                size: 18,
                color: active ? p.accent : p.text2,
              ),
            ),
            if (hasUpdate)
              Positioned(
                right: -2,
                top: -2,
                child: Container(
                  width: 9,
                  height: 9,
                  decoration: BoxDecoration(
                    color: p.danger,
                    shape: BoxShape.circle,
                    border: Border.all(color: p.bg, width: 1.5),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildPadSettingsSidebar(PocketController c, _PocketPalette p, AppL10n l) {
    final activeMachine = c.activeMachine;
    final activeTools = c.toolsForMachine(activeMachine?.nodeUid);
    final installedTools = activeTools.where((t) => !t.isNotInstalled).toList();
    final readyToolsCount = installedTools.where((t) => t.isReady).length;
    final hasToolsNeedsSetup = installedTools.any((t) => t.state == 'needs_setup');
    final toolsSubtitle = activeMachine == null
        ? l.t('未绑定电脑', 'No computer')
        : (installedTools.isEmpty
            ? '${activeMachine.displayName} · ${l.t("等待同步", "Syncing")}'
            : '${activeMachine.displayName} · ${l.t("$readyToolsCount/${installedTools.length} 就绪", "$readyToolsCount/${installedTools.length} ready")}');
    final items = [
      (
        icon: Icons.laptop_mac_rounded,
        title: l.t('我的电脑', 'My Computers'),
        subtitle: l.t('${c.machines.length} 台已连接', '${c.machines.length} paired'),
        badge: c.anyMachineUpdateAvailable,
      ),
      (
        icon: Icons.build_circle_outlined,
        title: l.t('电脑工具体检', 'Computer Tools'),
        subtitle: toolsSubtitle,
        badge: hasToolsNeedsSetup,
      ),
      (
        icon: Icons.tune_rounded,
        title: l.t('外观、语言与通知', 'Appearance & Alerts'),
        subtitle: l.t(c.isDarkMode ? '深色模式 · ${l.modeShortLabel}' : '浅色模式 · ${l.modeShortLabel}', c.isDarkMode ? 'Dark · ${l.modeShortLabel}' : 'Light · ${l.modeShortLabel}'),
        badge: false,
      ),
      (
        icon: Icons.person_outline_rounded,
        title: l.t('账号与多端同步', 'Account & Sync'),
        subtitle: c.accountName.isEmpty ? c.phoneUid : c.accountName,
        badge: false,
      ),
    ];

    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 16),
      children: [
        for (int i = 0; i < items.length; i++) ...[
          if (i > 0) const SizedBox(height: 6),
          Material(
            color: _settingsSection == i ? p.accentSoft : Colors.transparent,
            borderRadius: BorderRadius.circular(12),
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () {
                _dismissKeyboard();
                setState(() => _settingsSection = i);
              },
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: _settingsSection == i
                        ? p.accent.withValues(alpha: 0.4)
                        : Colors.transparent,
                  ),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color: _settingsSection == i ? p.accent.withValues(alpha: 0.16) : p.surface,
                        borderRadius: BorderRadius.circular(9),
                        border: Border.all(color: p.border),
                      ),
                      child: Icon(
                        items[i].icon,
                        size: 18,
                        color: _settingsSection == i ? p.accent : p.text2,
                      ),
                    ),
                    const SizedBox(width: 11),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  items[i].title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: _settingsSection == i ? FontWeight.w600 : FontWeight.w500,
                                    color: _settingsSection == i ? p.accent : p.text,
                                  ),
                                ),
                              ),
                              if (items[i].badge)
                                Container(
                                  width: 7,
                                  height: 7,
                                  decoration: BoxDecoration(color: p.warning, shape: BoxShape.circle),
                                ),
                            ],
                          ),
                          const SizedBox(height: 2),
                          Text(
                            items[i].subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 11.5, color: p.text3),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildPadEmptyDetail(BuildContext context, PocketController c, _PocketPalette p, AppL10n l) {
    final onlineCount = c.onlineMachineCount;
    final pendingCount = c.sessions.where((s) => s.hasUnansweredQuestion).length;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _BrandLogoMark(size: 64, p: p, glow: true),
              const SizedBox(height: 10),
              Text(
                l.appName,
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.3,
                  color: p.text,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                l.t('在左侧选择一个会话继续，或直接发起新的 AI 任务', 'Pick a session on the left, or start a new AI task'),
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13.5, height: 1.45, color: p.text2),
              ),
              const SizedBox(height: 18),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: p.surface,
                      borderRadius: BorderRadius.circular(99),
                      border: Border.all(color: p.border),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(
                            color: onlineCount > 0 ? p.success : p.text3,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          l.t('$onlineCount/${c.machines.length} 台电脑在线', '$onlineCount/${c.machines.length} online'),
                          style: TextStyle(fontSize: 12, color: p.text2),
                        ),
                      ],
                    ),
                  ),
                  if (pendingCount > 0)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: p.warningSoft,
                        borderRadius: BorderRadius.circular(99),
                        border: Border.all(color: p.warning.withValues(alpha: 0.4)),
                      ),
                      child: Text(
                        l.t('$pendingCount 项等待你处理', '$pendingCount awaiting input'),
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.warning),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 22),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  SizedBox(
                    width: 152,
                    child: _BrandPrimaryButton(
                      p: p,
                      onPressed: () => _openNewSessionSheet(context, c, p, isWide: true),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.add_rounded, size: 18),
                          const SizedBox(width: 6),
                          Text(l.t('新建会话', 'New Session')),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  SizedBox(
                    height: 48,
                    child: OutlinedButton.icon(
                      onPressed: () => _showAddMachineDialog(context, c, p),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: p.text,
                        side: BorderSide(color: p.border),
                        backgroundColor: p.surface,
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                      icon: Icon(Icons.laptop_mac_rounded, size: 16, color: p.text2),
                      label: Text(l.t('添加电脑', 'Add Computer'), style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500)),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPadShell(BuildContext context, PocketController c, _PocketPalette p, AppL10n l) {
    final screenW = MediaQuery.sizeOf(context).width;
    final sidebarWidth = screenW >= 1180 ? 360.0 : 332.0;

    return Scaffold(
      key: _scaffoldKey,
      backgroundColor: p.bg,
      drawer: _tab == 0 ? _ProjectDrawer(ctrl: c, p: p) : null,
      drawerEdgeDragWidth: 28,
      body: SafeArea(
        child: Row(
          children: [
            // Left Sidebar (iPadOS classic two-pane)
            Container(
              width: sidebarWidth,
              decoration: BoxDecoration(
                color: p.sidebarBg,
                border: Border(right: BorderSide(color: p.border)),
              ),
              child: Column(
                children: [
                  // Sidebar top bar
                  Container(
                    height: 58,
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    child: Row(
                      children: [
                        if (_tab == 1) ...[
                          InkWell(
                            borderRadius: BorderRadius.circular(10),
                            onTap: () {
                              _dismissKeyboard();
                              setState(() => _tab = 0);
                            },
                            child: Container(
                              width: 34,
                              height: 34,
                              decoration: BoxDecoration(
                                color: p.surface,
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: p.border),
                              ),
                              child: Icon(Icons.arrow_back_ios_new_rounded, size: 15, color: p.text2),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              l.t('设置', 'Settings'),
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.3,
                                color: p.text,
                              ),
                            ),
                          ),
                          _ThemeTogglePill(ctrl: c, p: p),
                        ] else ...[
                          _ProjectDrawerTriggerButton(
                            ctrl: c,
                            p: p,
                            onTap: () {
                              _dismissKeyboard();
                              _scaffoldKey.currentState?.openDrawer();
                            },
                          ),
                          const SizedBox(width: 9),
                          _BrandLogoMark(size: 24, p: p),
                          const SizedBox(width: 7),
                          Expanded(
                            child: Text(
                              l.appName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.3,
                                color: p.text,
                              ),
                            ),
                          ),
                          InkWell(
                            borderRadius: BorderRadius.circular(10),
                            onTap: c.syncing ? null : () => c.syncVisibleMachines(),
                            child: Container(
                              width: 34,
                              height: 34,
                              decoration: BoxDecoration(
                                color: p.surface,
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: p.border),
                              ),
                              child: Center(
                                child: c.syncing
                                    ? SizedBox(
                                        width: 13,
                                        height: 13,
                                        child: CircularProgressIndicator(strokeWidth: 1.8, color: p.accent),
                                      )
                                    : Icon(Icons.refresh_rounded, size: 17, color: p.text2),
                              ),
                            ),
                          ),
                          const SizedBox(width: 7),
                          _buildSettingsIconButton(
                            c: c,
                            p: p,
                            l: l,
                            onTap: () {
                              _dismissKeyboard();
                              setState(() => _tab = 1);
                            },
                          ),
                          const SizedBox(width: 7),
                          InkWell(
                            borderRadius: BorderRadius.circular(10),
                            onTap: () => _openNewSessionSheet(context, c, p, isWide: true),
                            child: Container(
                              width: 34,
                              height: 34,
                              decoration: BoxDecoration(
                                gradient: p.brandGradient,
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: Colors.white.withValues(alpha: 0.22), width: 1),
                                boxShadow: [
                                  BoxShadow(
                                    color: p.accent.withValues(alpha: p.isDark ? 0.30 : 0.22),
                                    blurRadius: 8,
                                    offset: const Offset(0, 2),
                                  ),
                                ],
                              ),
                              child: const Icon(Icons.add_rounded, size: 20, color: Colors.white),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  // Compact machine filter bar (Sessions tab)
                  if (_tab == 0)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                      child: GestureDetector(
                        onTap: () => _openMachineFilterSheet(context, c, p),
                        child: Container(
                          height: 36,
                          padding: const EdgeInsets.symmetric(horizontal: 11),
                          decoration: BoxDecoration(
                            color: p.surface,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: c.selectedMachineFilter != 'all' && c.machines.length > 1
                                  ? p.accent.withValues(alpha: 0.55)
                                  : p.border,
                            ),
                          ),
                          child: Row(
                            children: [
                              Container(
                                width: 7,
                                height: 7,
                                decoration: BoxDecoration(
                                  color: _relayOrMachineDotColor(c, p),
                                  shape: BoxShape.circle,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  c.machineFilterLabel,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500, color: p.text2),
                                ),
                              ),
                              Icon(Icons.unfold_more_rounded, size: 16, color: p.text3),
                            ],
                          ),
                        ),
                      ),
                    ),
                  Divider(height: 1, color: p.border),
                  // Sidebar main content (full height to bottom)
                  Expanded(
                    child: _tab == 0
                        ? _SessionsTab(ctrl: c, p: p, isWide: true)
                        : _buildPadSettingsSidebar(c, p, l),
                  ),
                ],
              ),
            ),
            // Right Detail Workspace
            Expanded(
              child: _tab == 1
                  ? _SettingsTab(ctrl: c, p: p, padSection: _settingsSection)
                  : (c.activeSession == null
                      ? _buildPadEmptyDetail(context, c, p, l)
                      : _SessionDetailBody(ctrl: c, embedded: true)),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.ctrl;
    final p = widget.p;
    final l = c.l10n;
    final isWide = _isPadLayout(context);

    if (isWide) {
      return PopScope(
        canPop: _tab == 0,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && _tab != 0) {
            setState(() => _tab = 0);
          }
        },
        child: _buildPadShell(context, c, p, l),
      );
    }

    return Scaffold(
      key: _scaffoldKey,
      drawer: _ProjectDrawer(ctrl: c, p: p),
      drawerEdgeDragWidth: 28,
      appBar: AppBar(
        automaticallyImplyLeading: false,
        centerTitle: false,
        toolbarHeight: 56,
        titleSpacing: 16,
        title: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            _ProjectDrawerTriggerButton(
              ctrl: c,
              p: p,
              size: 34,
              onTap: () => _scaffoldKey.currentState?.openDrawer(),
            ),
            const SizedBox(width: 9),
            _BrandLogoMark(size: 24, p: p),
            const SizedBox(width: 7),
            Text(
              l.appName,
              style: TextStyle(
                fontSize: 18.5,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.3,
                height: 1.0,
                color: p.text,
              ),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: GestureDetector(
                onTap: () => _openMachineFilterSheet(context, c, p),
                child: Container(
                  height: 34,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  decoration: BoxDecoration(
                    color: p.surface,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: c.selectedMachineFilter != 'all' && c.machines.length > 1
                          ? p.accent.withValues(alpha: 0.55)
                          : p.border,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          color: _relayOrMachineDotColor(c, p),
                          shape: BoxShape.circle,
                          boxShadow: [
                            BoxShadow(
                              color: _relayOrMachineDotColor(c, p).withValues(alpha: 0.45),
                              blurRadius: 5,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          c.machineFilterLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12, height: 1.1, color: p.text2),
                        ),
                      ),
                      const SizedBox(width: 2),
                      Icon(Icons.keyboard_arrow_down_rounded, size: 15, color: p.text3),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
          ],
        ),
        actions: [
          Center(
            child: Tooltip(
              message: l.t('刷新同步', 'Refresh'),
              child: InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: c.syncing ? null : () => c.syncVisibleMachines(),
                child: Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: p.surface,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: p.border),
                  ),
                  child: Center(
                    child: c.syncing
                        ? SizedBox(
                            width: 13,
                            height: 13,
                            child: CircularProgressIndicator(strokeWidth: 1.8, color: p.accent),
                          )
                        : Icon(Icons.refresh_rounded, size: 17, color: p.text2),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 6),
          Center(
            child: _buildSettingsIconButton(
              c: c,
              p: p,
              l: l,
              onTap: () {
                _dismissKeyboard();
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => _SettingsPage(ctrl: c)),
                );
              },
            ),
          ),
          const SizedBox(width: 6),
          Padding(
            padding: const EdgeInsets.only(right: 16),
            child: Center(
              child: InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: () => _openNewSessionSheet(context, c, p, isWide: false),
                child: Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    gradient: p.brandGradient,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Colors.white.withValues(alpha: 0.22), width: 1),
                    boxShadow: [
                      BoxShadow(
                        color: p.accent.withValues(alpha: p.isDark ? 0.30 : 0.22),
                        blurRadius: 8,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  child: const Icon(Icons.add_rounded, size: 20, color: Colors.white),
                ),
              ),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          _ConnectionStatusBanner(ctrl: c, p: p),
          Expanded(child: _SessionsTab(ctrl: c, p: p, isWide: false)),
        ],
      ),
    );
  }
}
