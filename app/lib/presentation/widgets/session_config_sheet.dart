part of '../../main.dart';

class _SessionPermissionBadge extends StatelessWidget {
  final PocketController ctrl;
  final PocketSession session;
  final _PocketPalette p;

  const _SessionPermissionBadge({
    required this.ctrl,
    required this.session,
    required this.p,
  });

  @override
  Widget build(BuildContext context) {
    final tool = _findToolBadge(ctrl, session.toolId, machineUid: session.machineUid);
    final perms = _effectivePermissionModesForTool(tool, session.toolId);
    final canEdit = perms.length > 1 || (tool != null && tool.models.isNotEmpty);
    final effPerm = session.permissionMode.isNotEmpty
        ? session.permissionMode
        : (tool?.defaultPermissionMode.isNotEmpty == true
            ? tool!.defaultPermissionMode
            : (perms.isNotEmpty ? perms.first : ''));
    if (effPerm.isEmpty && !canEdit) return const SizedBox.shrink();

    final l = ctrl.l10n;
    final color = _permissionModeColor(effPerm, p);
    final effectiveTool = tool ??
        ToolBadge(
          id: session.toolId,
          name: _sessionToolDisplayName(session.toolId),
          state: 'ready',
          mode: session.toolId == 'antigravity' ? 'desktop_live' : 'cli_native',
          sessionCount: 0,
          detail: '',
          fixHint: '',
          permissionModes: perms,
          defaultPermissionMode: effPerm,
          supportsSessionConfig: true,
        );
    return Padding(
      padding: const EdgeInsets.only(right: 2),
      child: Tooltip(
        message: canEdit
            ? l.t('调整本会话权限与模型', 'Adjust session permission & model')
            : _permissionModeLabel(effPerm, l, toolId: session.toolId),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: canEdit ? () => _showSessionConfigSheet(context, ctrl, session, effectiveTool, p) : null,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: color.withValues(alpha: p.isDark ? 0.18 : 0.11),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: color.withValues(alpha: 0.4)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(_permissionModeIcon(effPerm), size: 13.5, color: color),
                const SizedBox(width: 4),
                Text(
                  _permissionModeShortLabel(effPerm, l, toolId: session.toolId),
                  style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: color),
                ),
                if (canEdit) ...[
                  const SizedBox(width: 1),
                  Icon(Icons.keyboard_arrow_down_rounded, size: 14, color: color),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

void _showSessionConfigSheet(
  BuildContext context,
  PocketController ctrl,
  PocketSession session,
  ToolBadge tool,
  _PocketPalette p,
) {
  _dismissKeyboard();
  showModalBottomSheet(
    context: context,
    backgroundColor: p.sheetBg,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
    ),
    builder: (ctx) => _SessionConfigSheetBody(
      ctrl: ctrl,
      session: session,
      tool: tool,
      p: p,
    ),
  );
}

class _SessionConfigSheetBody extends StatefulWidget {
  final PocketController ctrl;
  final PocketSession session;
  final ToolBadge tool;
  final _PocketPalette p;

  const _SessionConfigSheetBody({
    required this.ctrl,
    required this.session,
    required this.tool,
    required this.p,
  });

  @override
  State<_SessionConfigSheetBody> createState() => _SessionConfigSheetBodyState();
}

class _SessionConfigSheetBodyState extends State<_SessionConfigSheetBody> {
  late String _selectedPerm;
  late String _selectedModel;

  List<String> get _effectivePerms =>
      _effectivePermissionModesForTool(widget.tool, widget.session.toolId);

  bool get _canChangeModel => widget.tool.models.isNotEmpty;

  @override
  void initState() {
    super.initState();
    final t = widget.tool;
    final perms = _effectivePerms;
    _selectedPerm = widget.session.permissionMode.isNotEmpty
        ? widget.session.permissionMode
        : (t.defaultPermissionMode.isNotEmpty
            ? t.defaultPermissionMode
            : (perms.isNotEmpty ? perms.first : ''));
    _selectedModel = widget.session.model.isNotEmpty
        ? widget.session.model
        : (t.defaultModel.isNotEmpty
            ? t.defaultModel
            : (t.models.isNotEmpty ? t.models.first : ''));
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.p;
    final l = widget.ctrl.l10n;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 14, 18, 18),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildHeader(context, p, l),
              const SizedBox(height: 12),
              Text(
                l.t('智能体权限', 'Agent Permission'),
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.text2),
              ),
              const SizedBox(height: 8),
              for (final pm in _effectivePerms) ...[
                _buildPermissionTile(pm, p, l),
                const SizedBox(height: 8),
              ],
              if (_canChangeModel) _buildModelSection(p, l),
              const SizedBox(height: 16),
              _BrandPrimaryButton(
                p: p,
                onPressed: () {
                  Navigator.pop(context);
                  widget.ctrl.updateSessionConfig(
                    widget.session,
                    permissionMode: _selectedPerm,
                    model: _canChangeModel ? _selectedModel : null,
                  );
                },
                child: Text(l.t('保存并应用', 'Save & Apply')),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(BuildContext context, _PocketPalette p, AppL10n l) {
    final isLiveDesktop = widget.tool.mode == 'desktop_live';
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                l.t('会话权限与模型', 'Session Permissions & Model'),
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: p.text),
              ),
              const SizedBox(height: 2),
              Text(
                isLiveDesktop
                    ? l.t('权限修改对本会话实时生效', 'Permission changes apply immediately via live hook')
                    : l.t('调整后将在下一条消息生效', 'Changes apply starting from your next message'),
                style: TextStyle(fontSize: 12, color: p.text3),
              ),
            ],
          ),
        ),
        IconButton(
          onPressed: () => Navigator.pop(context),
          icon: Icon(Icons.close_rounded, size: 19, color: p.text2),
          visualDensity: VisualDensity.compact,
        ),
      ],
    );
  }

  Widget _buildPermissionTile(String pm, _PocketPalette p, AppL10n l) {
    final selected = _selectedPerm == pm;
    return Material(
      color: selected ? p.accentSoft : p.surface,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => setState(() => _selectedPerm = pm),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: selected ? p.accent : p.border),
          ),
          child: Row(
            children: [
              Icon(_permissionModeIcon(pm), size: 18, color: _permissionModeColor(pm, p)),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _permissionModeLabel(pm, l, toolId: widget.session.toolId),
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: selected ? p.accent : p.text,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _permissionModeDesc(pm, l, toolId: widget.session.toolId),
                      style: TextStyle(fontSize: 11.5, color: p.text3),
                    ),
                  ],
                ),
              ),
              if (selected) Icon(Icons.check_circle_rounded, size: 18, color: p.accent),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildModelSection(_PocketPalette p, AppL10n l) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 6),
        Text(l.t('模型', 'Model'), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.text2)),
        const SizedBox(height: 8),
        InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () async {
            final picked = await _showTwoLevelModelPicker(
              context,
              models: widget.tool.models,
              current: _selectedModel,
              p: p,
              l: l,
            );
            if (picked != null && picked.isNotEmpty && mounted) {
              setState(() => _selectedModel = picked);
            }
          },
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: p.surface,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: p.border),
            ),
            child: Row(
              children: [
                Icon(Icons.auto_awesome_outlined, size: 16, color: p.accent),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _selectedModel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: p.text),
                  ),
                ),
                Icon(Icons.unfold_more_rounded, size: 17, color: p.text3),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
