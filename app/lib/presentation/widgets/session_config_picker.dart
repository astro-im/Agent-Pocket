part of '../../main.dart';

String _permissionModeLabel(String mode, AppL10n l) {
  switch (mode) {
    case 'plan':
      return l.t('只读规划', 'Plan (Read-only)');
    case 'ask':
      return l.t('需审批', 'Ask Approval');
    case 'auto':
      return l.t('自动执行', 'Auto Execute');
    default:
      return l.t('默认权限', 'Default');
  }
}

String _permissionModeShortLabel(String mode, AppL10n l) {
  switch (mode) {
    case 'plan':
      return l.t('只读', 'Plan');
    case 'ask':
      return l.t('审批', 'Ask');
    case 'auto':
      return l.t('自动', 'Auto');
    default:
      return l.t('权限', 'Mode');
  }
}

String _permissionModeDesc(String mode, AppL10n l) {
  switch (mode) {
    case 'plan':
      return l.t('仅分析与规划，禁止修改文件或执行写命令', 'Analyze & plan only; blocks file edits and write commands');
    case 'ask':
      return l.t('修改文件或执行命令前向手机发送审批确认', 'Sends approval cards to mobile before edits or commands');
    case 'auto':
      return l.t('自动读写文件与执行命令，不中断等待确认', 'Runs edits and commands autonomously without pausing');
    default:
      return '';
  }
}

IconData _permissionModeIcon(String mode) {
  switch (mode) {
    case 'plan':
      return Icons.visibility_outlined;
    case 'ask':
      return Icons.verified_user_outlined;
    case 'auto':
      return Icons.bolt_rounded;
    default:
      return Icons.shield_outlined;
  }
}

Color _permissionModeColor(String mode, _PocketPalette p) {
  switch (mode) {
    case 'plan':
      return p.success;
    case 'ask':
      return p.warning;
    case 'auto':
      return p.accent;
    default:
      return p.text2;
  }
}

ToolBadge? _findToolBadge(
  PocketController ctrl,
  String toolId, {
  String machineUid = '',
}) {
  return ctrl.toolBadgeFor(toolId, machineUid: machineUid);
}

class _SessionConfigPickerRow extends StatelessWidget {
  final ToolBadge? tool;
  final String selectedModel;
  final String selectedPermission;
  final _PocketPalette p;
  final AppL10n l;
  final ValueChanged<String> onModelChanged;
  final ValueChanged<String> onPermissionChanged;

  const _SessionConfigPickerRow({
    required this.tool,
    required this.selectedModel,
    required this.selectedPermission,
    required this.p,
    required this.l,
    required this.onModelChanged,
    required this.onPermissionChanged,
  });

  @override
  Widget build(BuildContext context) {
    final models = tool?.models ?? const <String>[];
    final perms = tool?.permissionModes ?? const <String>[];
    if (models.isEmpty && perms.isEmpty) return const SizedBox.shrink();

    final effModel = selectedModel.isNotEmpty
        ? selectedModel
        : (tool?.defaultModel.isNotEmpty == true ? tool!.defaultModel : (models.isNotEmpty ? models.first : ''));
    final effPerm = selectedPermission.isNotEmpty
        ? selectedPermission
        : (tool?.defaultPermissionMode.isNotEmpty == true
            ? tool!.defaultPermissionMode
            : (perms.isNotEmpty ? perms.first : ''));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          l.t('4. 模型与权限', '4. Model & Permissions'),
          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: p.text2),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            if (models.isNotEmpty)
              Expanded(
                child: _buildSelectorBox(
                  icon: Icons.auto_awesome_outlined,
                  iconColor: p.accent,
                  label: l.t('模型', 'Model'),
                  value: effModel,
                  showChevron: true,
                  onTap: () => _pickModel(context, models, effModel),
                ),
              ),
            if (models.isNotEmpty && perms.isNotEmpty) const SizedBox(width: 8),
            if (perms.isNotEmpty)
              Expanded(
                child: _buildSelectorBox(
                  icon: _permissionModeIcon(effPerm),
                  iconColor: _permissionModeColor(effPerm, p),
                  label: l.t('权限模式', 'Permission'),
                  value: _permissionModeLabel(effPerm, l),
                  showChevron: perms.length > 1,
                  onTap: perms.length > 1 ? () => _pickPermission(context, perms, effPerm) : null,
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildSelectorBox({
    required IconData icon,
    required Color iconColor,
    required String label,
    required String value,
    required bool showChevron,
    required VoidCallback? onTap,
  }) {
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
        decoration: BoxDecoration(
          color: p.surface2,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: p.border),
        ),
        child: Row(
          children: [
            Icon(icon, size: 15, color: iconColor),
            const SizedBox(width: 7),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: TextStyle(fontSize: 10.5, color: p.text3)),
                  Text(
                    value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: p.text),
                  ),
                ],
              ),
            ),
            if (showChevron) Icon(Icons.unfold_more_rounded, size: 16, color: p.text3),
          ],
        ),
      ),
    );
  }

  Future<void> _pickModel(BuildContext context, List<String> models, String current) async {
    final picked = await _showTwoLevelModelPicker(
      context,
      models: models,
      current: current,
      p: p,
      l: l,
    );
    if (picked != null && picked.isNotEmpty) onModelChanged(picked);
  }

  Future<void> _pickPermission(BuildContext context, List<String> perms, String current) async {
    final picked = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: p.sheetBg,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _buildSheetTitleBar(ctx, l.t('选择权限模式', 'Select Permission Mode'), p),
            Divider(height: 1, color: p.border),
            for (final pm in perms)
              ListTile(
                leading: Icon(_permissionModeIcon(pm), color: _permissionModeColor(pm, p), size: 20),
                title: Text(
                  _permissionModeLabel(pm, l),
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: pm == current ? FontWeight.w600 : FontWeight.w500,
                    color: pm == current ? p.accent : p.text,
                  ),
                ),
                subtitle: Text(_permissionModeDesc(pm, l), style: TextStyle(fontSize: 12, color: p.text3)),
                trailing: pm == current ? Icon(Icons.check_rounded, size: 18, color: p.accent) : null,
                onTap: () => Navigator.pop(ctx, pm),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (picked != null && picked.isNotEmpty) onPermissionChanged(picked);
  }
}

Widget _buildSheetTitleBar(BuildContext ctx, String title, _PocketPalette p) {
  return Padding(
    padding: const EdgeInsets.fromLTRB(18, 14, 12, 8),
    child: Row(
      children: [
        Text(title, style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: p.text)),
        const Spacer(),
        IconButton(
          onPressed: () => Navigator.pop(ctx),
          icon: Icon(Icons.close_rounded, size: 19, color: p.text2),
          visualDensity: VisualDensity.compact,
        ),
      ],
    ),
  );
}
