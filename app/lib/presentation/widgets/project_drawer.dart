part of '../../main.dart';

class _ProjectDrawerTriggerButton extends StatelessWidget {
  final PocketController ctrl;
  final _PocketPalette p;
  final VoidCallback onTap;
  final double size;

  const _ProjectDrawerTriggerButton({
    required this.ctrl,
    required this.p,
    required this.onTap,
    this.size = 34,
  });

  @override
  Widget build(BuildContext context) {
    final active = ctrl.activeProjectFilterKey != ProjectFilterGroup.allKey;
    return Tooltip(
      message: ctrl.l10n.t('按项目筛选', 'Filter by project'),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Container(
              width: size,
              height: size,
              decoration: BoxDecoration(
                color: active ? p.accentSoft : p.surface,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: active ? p.accent.withValues(alpha: 0.5) : p.border),
              ),
              child: Icon(Icons.menu_rounded, size: 18, color: active ? p.accent : p.text2),
            ),
            if (active)
              Positioned(
                right: -2,
                top: -2,
                child: Container(
                  width: 9,
                  height: 9,
                  decoration: BoxDecoration(
                    color: p.accent,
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
}

class _ActiveProjectBanner extends StatelessWidget {
  final ProjectFilterGroup group;
  final int visibleCount;
  final bool showMachine;
  final _PocketPalette p;
  final AppL10n l;
  final VoidCallback onSwitch;
  final VoidCallback onClear;

  const _ActiveProjectBanner({
    required this.group,
    required this.visibleCount,
    this.showMachine = false,
    required this.p,
    required this.l,
    required this.onSwitch,
    required this.onClear,
  });

  @override
  Widget build(BuildContext context) {
    final subtitle = group.displaySubtitle(showMachine: showMachine);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
      child: Container(
        height: 36,
        decoration: BoxDecoration(
          color: p.accentSoft,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: p.accent.withValues(alpha: 0.35)),
        ),
        child: Row(
          children: [
            Expanded(child: _buildSwitchArea(subtitle)),
            InkWell(
              borderRadius: const BorderRadius.horizontal(right: Radius.circular(10)),
              onTap: onClear,
              child: Tooltip(
                message: l.t('显示全部项目', 'Show all projects'),
                child: SizedBox(width: 34, height: 36, child: Icon(Icons.close_rounded, size: 16, color: p.accent)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSwitchArea(String short) {
    return InkWell(
      borderRadius: const BorderRadius.horizontal(left: Radius.circular(10)),
      onTap: onSwitch,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: Row(
          children: [
            Icon(group.isUnassigned ? Icons.folder_off_outlined : Icons.folder_rounded, size: 15, color: p.accent),
            const SizedBox(width: 7),
            Flexible(
              flex: 2,
              child: Text(
                group.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: p.accent),
              ),
            ),
            if (short.isNotEmpty && short != group.name) ...[
              const SizedBox(width: 6),
              Flexible(
                flex: 3,
                child: Text(short, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: p.text3)),
              ),
            ],
            const SizedBox(width: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
              decoration: BoxDecoration(
                color: p.accent.withValues(alpha: p.isDark ? 0.24 : 0.14),
                borderRadius: BorderRadius.circular(99),
              ),
              child: Text('$visibleCount', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: p.accent)),
            ),
            const SizedBox(width: 2),
            Icon(Icons.unfold_more_rounded, size: 15, color: p.accent),
          ],
        ),
      ),
    );
  }
}

class _ProjectDrawer extends StatefulWidget {
  final PocketController ctrl;
  final _PocketPalette p;

  const _ProjectDrawer({required this.ctrl, required this.p});

  @override
  State<_ProjectDrawer> createState() => _ProjectDrawerState();
}

class _ProjectDrawerState extends State<_ProjectDrawer> {
  final TextEditingController _searchCtrl = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  void _select(BuildContext context, String key) {
    _dismissKeyboard();
    widget.ctrl.setProjectFilter(key);
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.ctrl;
    final p = widget.p;
    final l = c.l10n;
    final allGroups = c.projectFilterGroups;
    final showMachine = c.isAllMachinesMultiView;
    final q = _query.trim().toLowerCase();
    final visibleGroups = q.isEmpty
        ? allGroups
        : allGroups
            .where((g) =>
                g.name.toLowerCase().contains(q) ||
                g.path.toLowerCase().contains(q) ||
                (showMachine && g.machineName.toLowerCase().contains(q)))
            .toList();

    return Drawer(
      width: 304,
      backgroundColor: p.sidebarBg,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.horizontal(right: Radius.circular(18))),
      child: SafeArea(
        child: Column(
          children: [
            _buildHeader(context, c, p, l),
            if (allGroups.length >= 4 || _query.isNotEmpty) _buildSearchField(p, l),
            Divider(height: 1, color: p.border),
            Expanded(child: _buildList(context, c, p, l, allGroups, visibleGroups)),
            Divider(height: 1, color: p.border),
            _buildFooter(p, l),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader(BuildContext context, PocketController c, _PocketPalette p, AppL10n l) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 10, 10),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(7),
            child: Image.asset(
              'assets/brand/project_icon.png',
              width: 26,
              height: 26,
              fit: BoxFit.cover,
              filterQuality: FilterQuality.medium,
              errorBuilder: (_, __, ___) => _BrandLogoMark(size: 26, p: p),
            ),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(l.t('项目', 'Projects'), style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, letterSpacing: -0.2, color: p.text)),
                Text(c.machineFilterLabel, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, color: p.text3)),
              ],
            ),
          ),
          IconButton(
            onPressed: () => Navigator.of(context).pop(),
            icon: Icon(Icons.close_rounded, size: 19, color: p.text2),
            visualDensity: VisualDensity.compact,
          ),
        ],
      ),
    );
  }

  Widget _buildSearchField(_PocketPalette p, AppL10n l) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
      child: TextField(
        controller: _searchCtrl,
        onChanged: (v) => setState(() => _query = v),
        style: TextStyle(fontSize: 13, color: p.text),
        decoration: InputDecoration(
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          hintText: l.t('搜索项目名或路径…', 'Search projects…'),
          hintStyle: TextStyle(fontSize: 12.5, color: p.text3),
          prefixIcon: Icon(Icons.search_rounded, size: 17, color: p.text3),
          prefixIconConstraints: const BoxConstraints(minWidth: 34, minHeight: 34),
          suffixIcon: _query.isNotEmpty
              ? IconButton(
                  onPressed: () {
                    _searchCtrl.clear();
                    setState(() => _query = '');
                  },
                  icon: Icon(Icons.close_rounded, size: 15, color: p.text3),
                  visualDensity: VisualDensity.compact,
                )
              : null,
          filled: true,
          fillColor: p.surface,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: p.border)),
          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: p.border)),
          focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: p.accent)),
        ),
      ),
    );
  }

  Widget _buildList(
    BuildContext context,
    PocketController c,
    _PocketPalette p,
    AppL10n l,
    List<ProjectFilterGroup> allGroups,
    List<ProjectFilterGroup> visibleGroups,
  ) {
    final machineSessions = c.sessionsForSelectedMachine;
    final activeKey = c.activeProjectFilterKey;
    final totalNeed = machineSessions.where((s) => s.hasUnansweredQuestion).length;
    final totalRunning = machineSessions.where((s) => !s.hasUnansweredQuestion && s.running).length;

    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.fromLTRB(10, 10, 10, 16),
      children: [
        _ProjectDrawerTile(
          icon: Icons.layers_outlined,
          selectedIcon: Icons.layers_rounded,
          title: l.t('全部项目', 'All Projects'),
          subtitle: allGroups.isEmpty ? l.t('暂无项目会话', 'No project sessions yet') : l.t('${allGroups.length} 个项目', '${allGroups.length} projects'),
          sessionCount: machineSessions.length,
          needCount: totalNeed,
          runningCount: totalRunning,
          selected: activeKey == ProjectFilterGroup.allKey,
          p: p,
          onTap: () => _select(context, ProjectFilterGroup.allKey),
        ),
        if (allGroups.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 14, 10, 6),
            child: Row(
              children: [
                Text(l.t('按项目筛选', 'BY PROJECT'), style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, letterSpacing: 0.3, color: p.text3)),
                const Spacer(),
                Text('${visibleGroups.length}', style: TextStyle(fontSize: 11, color: p.text3)),
              ],
            ),
          ),
          if (visibleGroups.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 16),
              child: Center(child: Text(l.t('没有匹配的项目', 'No matching projects'), style: TextStyle(fontSize: 13, color: p.text3))),
            )
          else
            for (final g in visibleGroups) ...[
              _ProjectDrawerTile(
                icon: g.isUnassigned ? Icons.folder_off_outlined : Icons.folder_outlined,
                selectedIcon: g.isUnassigned ? Icons.folder_off_rounded : Icons.folder_rounded,
                title: g.name,
                subtitle: g.displaySubtitle(showMachine: c.isAllMachinesMultiView),
                sessionCount: g.sessionCount,
                needCount: g.needCount,
                runningCount: g.runningCount,
                selected: activeKey == g.key,
                p: p,
                onTap: () => _select(context, g.key),
              ),
              const SizedBox(height: 4),
            ],
        ],
      ],
    );
  }

  Widget _buildFooter(_PocketPalette p, AppL10n l) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
      child: Row(
        children: [
          Icon(Icons.swipe_right_outlined, size: 14, color: p.text3),
          const SizedBox(width: 6),
          Expanded(child: Text(l.t('左边缘右滑可随时切换项目', 'Swipe from left edge anytime'), style: TextStyle(fontSize: 11.5, color: p.text3))),
        ],
      ),
    );
  }
}

class _ProjectDrawerTile extends StatelessWidget {
  final IconData icon;
  final IconData selectedIcon;
  final String title;
  final String subtitle;
  final int sessionCount;
  final int needCount;
  final int runningCount;
  final bool selected;
  final _PocketPalette p;
  final VoidCallback onTap;

  const _ProjectDrawerTile({
    required this.icon,
    required this.selectedIcon,
    required this.title,
    required this.subtitle,
    required this.sessionCount,
    required this.needCount,
    required this.runningCount,
    required this.selected,
    required this.p,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? p.accentSoft : Colors.transparent,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: selected ? p.accent.withValues(alpha: 0.42) : Colors.transparent),
          ),
          child: Row(
            children: [
              _buildLeadingIcon(),
              const SizedBox(width: 10),
              Expanded(child: _buildTitleColumn()),
              const SizedBox(width: 6),
              _buildTrailingStatus(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLeadingIcon() {
    return Container(
      width: 32,
      height: 32,
      decoration: BoxDecoration(
        color: selected ? p.accent.withValues(alpha: 0.16) : p.surface,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: selected ? p.accent.withValues(alpha: 0.35) : p.border),
      ),
      child: Icon(selected ? selectedIcon : icon, size: 16, color: selected ? p.accent : p.text2),
    );
  }

  Widget _buildTitleColumn() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 13.5, fontWeight: selected ? FontWeight.w600 : FontWeight.w500, color: selected ? p.accent : p.text),
        ),
        if (subtitle.isNotEmpty) ...[
          const SizedBox(height: 1.5),
          Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: p.text3)),
        ],
      ],
    );
  }

  Widget _buildTrailingStatus() {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (needCount > 0) ...[
          Container(width: 7, height: 7, decoration: BoxDecoration(color: p.warning, shape: BoxShape.circle)),
          const SizedBox(width: 5),
        ] else if (runningCount > 0) ...[
          SizedBox(width: 10, height: 10, child: CircularProgressIndicator(strokeWidth: 1.6, color: p.accent)),
          const SizedBox(width: 5),
        ],
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 6.5, vertical: 2),
          decoration: BoxDecoration(
            color: selected ? p.accent.withValues(alpha: p.isDark ? 0.24 : 0.16) : p.surface2,
            borderRadius: BorderRadius.circular(99),
          ),
          child: Text('$sessionCount', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: selected ? p.accent : p.text2)),
        ),
      ],
    );
  }
}
