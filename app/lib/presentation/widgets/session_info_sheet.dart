part of '../../main.dart';

String _sessionToolDisplayName(String toolId) {
  switch (toolId) {
    case 'antigravity':
      return 'Antigravity';
    case 'codex':
      return 'Codex';
    case 'dsh':
      return 'DSH';
    case 'cursor':
      return 'Grok Build';
    case 'workbuddy':
      return 'WorkBuddy';
    case 'qwen':
      return 'QwenWork';
    case 'opencode':
      return 'OpenCode';
    case 'pocket':
      return 'Pocket';
    default:
      return toolId.isEmpty ? 'Unknown' : toolId;
  }
}

void _showSessionInfoSheet(
  BuildContext context,
  PocketController ctrl,
  PocketSession session,
  _PocketPalette p,
) {
  _showAdaptiveSheet(
    context: context,
    p: p,
    maxDialogWidth: 480,
    builder: (ctx) => AnimatedBuilder(
      animation: ctrl,
      builder: (ctx, _) {
        final l = ctrl.l10n;
        final padDialog = _isPadLayout(ctx);
        final statusText = session.hasPendingApproval
            ? l.t('待审批', 'Needs approval')
            : (session.hasUnansweredQuestion
                ? l.t('等待选择', 'Needs input')
                : (session.running ? l.t('进行中', 'Running') : l.t('已完成', 'Done')));
        final statusColor = session.hasPendingApproval || session.hasUnansweredQuestion
            ? p.warning
            : (session.running ? p.accent : p.success);

        PairedMachine? machine;
        final targetUid = session.machineUid.trim().isNotEmpty
            ? session.machineUid.trim()
            : (ctrl.pairedNodeUid ?? '');
        for (final m in ctrl.machines) {
          if (m.nodeUid == targetUid) {
            machine = m;
            break;
          }
        }
        final machineDisplay = ctrl.machineDisplayName(
          targetUid,
          fallback: session.machineName.isNotEmpty
              ? session.machineName
              : (ctrl.pairedHostName ?? ''),
        );
        final machineOnline = targetUid.isNotEmpty && ctrl.isMachineOnline(targetUid);
        final hasRemark = machine != null &&
            machine.remark.trim().isNotEmpty &&
            machine.remark.trim() != machine.hostName.trim();
        final projectName = session.effectiveProjectName;
        final cwd = session.cwd.trim();
        final toolLabel = _sessionToolDisplayName(session.toolId);
        final toolBadge = _findToolBadge(ctrl, session.toolId, machineUid: targetUid);
        final explicitModel = session.model.trim();
        final defaultModel = toolBadge?.defaultModel.trim() ?? '';
        final resolvedModel = explicitModel.isNotEmpty ? explicitModel : defaultModel;
        final isUsingToolDefaultModel = explicitModel.isEmpty && defaultModel.isNotEmpty;
        final availableModels = toolBadge?.models ?? const <String>[];
        final canSwitchModel = availableModels.isNotEmpty;
        final availablePerms = _effectivePermissionModesForTool(toolBadge, session.toolId);
        final effectivePerm = session.permissionMode.trim().isNotEmpty
            ? session.permissionMode.trim()
            : (toolBadge?.defaultPermissionMode.trim().isNotEmpty == true
                ? toolBadge!.defaultPermissionMode.trim()
                : (availablePerms.isNotEmpty ? availablePerms.first : ''));
        final permLabel = effectivePerm.isNotEmpty
            ? _permissionModeLabel(effectivePerm, l, toolId: session.toolId)
            : '';
        final isDefaultPerm =
            session.permissionMode.trim().isEmpty && effectivePerm.isNotEmpty;

        void copyText(String label, String value) {
          if (value.trim().isEmpty) return;
          Clipboard.setData(ClipboardData(text: value));
          HapticFeedback.lightImpact();
          _showOverlayToast(
            ctx,
            p,
            l.t('已复制$label', 'Copied $label'),
          );
        }

        return SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 14, 18, 20),
            child: SingleChildScrollView(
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
                  // Header
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _ToolAvatar(toolId: session.toolId, size: 36, p: p),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              session.title.isNotEmpty
                                  ? session.title
                                  : l.t('未命名会话', 'Untitled Session'),
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                                color: p.text,
                                height: 1.3,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Wrap(
                              spacing: 8,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: statusColor.withValues(alpha: p.isDark ? 0.18 : 0.12),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Container(
                                        width: 6,
                                        height: 6,
                                        decoration: BoxDecoration(
                                          color: statusColor,
                                          shape: BoxShape.circle,
                                        ),
                                      ),
                                      const SizedBox(width: 5),
                                      Text(
                                        statusText,
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w600,
                                          color: statusColor,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                Text(
                                  l.t('${session.messages.length} 条消息', '${session.messages.length} messages'),
                                  style: TextStyle(fontSize: 12, color: p.text3),
                                ),
                                if (session.updatedAt.trim().isNotEmpty)
                                  Text(
                                    '· ${session.updatedAt.trim()}',
                                    style: TextStyle(fontSize: 12, color: p.text3),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),

                  // Details card
                  Material(
                    color: p.surface2,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                      side: BorderSide(color: p.border),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      children: [
                        _SessionInfoRow(
                          p: p,
                          icon: Icons.laptop_mac_rounded,
                          label: l.t('电脑', 'Computer'),
                          value: machineDisplay.isNotEmpty
                              ? machineDisplay
                              : l.t('未知电脑', 'Unknown'),
                          subValue: [
                            if (hasRemark) l.t('主机名：${machine.hostName}', 'Host: ${machine.hostName}'),
                            if (machine != null && machine.os.isNotEmpty) machine.os,
                            if (machine != null && machine.connectorVersion.isNotEmpty)
                              'v${machine.connectorVersion}',
                            if (targetUid.isNotEmpty) '${l.t("端点", "Node")} $targetUid',
                          ].join(' · '),
                          trailing: targetUid.isNotEmpty
                              ? Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Container(
                                      width: 7,
                                      height: 7,
                                      decoration: BoxDecoration(
                                        color: machineOnline ? p.success : p.text3,
                                        shape: BoxShape.circle,
                                      ),
                                    ),
                                    const SizedBox(width: 5),
                                    Text(
                                      machineOnline
                                          ? l.t('在线', 'Online')
                                          : l.t('离线', 'Offline'),
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        color: machineOnline ? p.success : p.text3,
                                      ),
                                    ),
                                  ],
                                )
                              : null,
                        ),
                        Divider(height: 1, color: p.border),
                        _SessionInfoRow(
                          p: p,
                          icon: Icons.work_outline_rounded,
                          label: l.t('项目', 'Project'),
                          value: projectName.isNotEmpty
                              ? projectName
                              : l.t('未归属项目', 'Unassigned'),
                        ),
                        Divider(height: 1, color: p.border),
                        _SessionInfoRow(
                          p: p,
                          icon: Icons.folder_outlined,
                          label: l.t('文件夹', 'Folder'),
                          value: cwd.isNotEmpty ? cwd : l.t('默认工作目录', 'Default workspace'),
                          mono: cwd.isNotEmpty,
                          onCopy: cwd.isNotEmpty
                              ? () => copyText(l.t('文件夹路径', 'folder path'), cwd)
                              : null,
                        ),
                        Divider(height: 1, color: p.border),
                        _SessionInfoRow(
                          p: p,
                          icon: Icons.smart_toy_outlined,
                          label: l.t('工具', 'Tool'),
                          value: toolLabel,
                        ),
                        Divider(height: 1, color: p.border),
                        _SessionInfoRow(
                          p: p,
                          icon: _permissionModeIcon(effectivePerm),
                          label: l.t('智能体权限', 'Agent Permission'),
                          value: permLabel.isNotEmpty
                              ? '$permLabel${isDefaultPerm ? l.t("（默认）", " (default)") : ""}'
                              : l.t('默认权限', 'Default'),
                          subValue: _permissionModeDesc(
                            effectivePerm,
                            l,
                            toolId: session.toolId,
                          ),
                          trailing: availablePerms.length > 1
                              ? GestureDetector(
                                  key: const ValueKey('session_info_switch_perm'),
                                  onTap: () async {
                                    final picked = await _showPermissionModePickerSheet(
                                      ctx,
                                      perms: availablePerms,
                                      current: effectivePerm,
                                      toolId: session.toolId,
                                      p: p,
                                      l: l,
                                    );
                                    if (picked != null && picked.isNotEmpty) {
                                      await ctrl.updateSessionConfig(
                                        session,
                                        permissionMode: picked,
                                      );
                                      if (ctx.mounted) {
                                        _showOverlayToast(
                                          ctx,
                                          p,
                                          l.t(
                                            '权限已切换为「${_permissionModeLabel(picked, l, toolId: session.toolId)}」',
                                            'Permission set to ${_permissionModeLabel(picked, l, toolId: session.toolId)}',
                                          ),
                                        );
                                      }
                                    }
                                  },
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                    decoration: BoxDecoration(
                                      color: p.accentSoft,
                                      borderRadius: BorderRadius.circular(7),
                                    ),
                                    child: Text(
                                      l.t('切换', 'Switch'),
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w600,
                                        color: p.accent,
                                      ),
                                    ),
                                  ),
                                )
                              : null,
                        ),
                        Divider(height: 1, color: p.border),
                        _SessionInfoRow(
                          p: p,
                          icon: Icons.auto_awesome_outlined,
                          label: l.t('使用模型', 'Model'),
                          value: resolvedModel.isNotEmpty
                              ? resolvedModel
                              : l.t('未上报（跟随桌面端默认）', 'Not reported (desktop default)'),
                          mono: resolvedModel.isNotEmpty,
                          mutedValue: resolvedModel.isEmpty,
                          subValue: isUsingToolDefaultModel
                              ? l.t(
                                  '当前会话未单独指定，展示工具默认模型',
                                  'Not overridden for this session; showing tool default',
                                )
                              : (resolvedModel.isEmpty
                                  ? l.t(
                                      '电脑端暂未上报该会话的模型字段',
                                      'Desktop connector has not reported a model for this session',
                                    )
                                  : (session.running
                                      ? l.t(
                                          '运行中调整模型将在下一条消息生效',
                                          'Model changes apply on your next message',
                                        )
                                      : '')),
                          trailing: (isUsingToolDefaultModel || canSwitchModel)
                              ? Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (isUsingToolDefaultModel)
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 6.5, vertical: 2),
                                        decoration: BoxDecoration(
                                          color: p.surface,
                                          borderRadius: BorderRadius.circular(6),
                                          border: Border.all(color: p.border),
                                        ),
                                        child: Text(
                                          l.t('默认', 'Default'),
                                          style: TextStyle(fontSize: 10.5, color: p.text2),
                                        ),
                                      ),
                                    if (isUsingToolDefaultModel && canSwitchModel)
                                      const SizedBox(width: 6),
                                    if (canSwitchModel)
                                      GestureDetector(
                                        key: const ValueKey('session_info_switch_model'),
                                        onTap: () async {
                                          final picked = await _showTwoLevelModelPicker(
                                            ctx,
                                            models: availableModels,
                                            current: resolvedModel,
                                            p: p,
                                            l: l,
                                          );
                                          if (picked != null && picked.isNotEmpty) {
                                            await ctrl.updateSessionConfig(
                                              session,
                                              model: picked,
                                            );
                                            if (ctx.mounted) {
                                              _showOverlayToast(
                                                ctx,
                                                p,
                                                l.t(
                                                  '已切换模型：$picked',
                                                  'Model switched to $picked',
                                                ),
                                              );
                                            }
                                          }
                                        },
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                          decoration: BoxDecoration(
                                            color: p.accentSoft,
                                            borderRadius: BorderRadius.circular(7),
                                          ),
                                          child: Text(
                                            l.t('切换', 'Switch'),
                                            style: TextStyle(
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.w600,
                                              color: p.accent,
                                            ),
                                          ),
                                        ),
                                      ),
                                  ],
                                )
                              : null,
                          onCopy: resolvedModel.isNotEmpty
                              ? () => copyText(l.t('模型名称', 'model name'), resolvedModel)
                              : null,
                        ),
                        if (session.runtimeSessionId.trim().isNotEmpty) ...[
                          Divider(height: 1, color: p.border),
                          _SessionInfoRow(
                            p: p,
                            icon: Icons.tag_rounded,
                            label: l.t('会话 ID', 'Session ID'),
                            value: session.runtimeSessionId.trim(),
                            mono: true,
                            onCopy: () => copyText(
                              l.t('会话 ID', 'session ID'),
                              session.runtimeSessionId.trim(),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    ),
  );
}

class _SessionInfoRow extends StatelessWidget {
  final _PocketPalette p;
  final IconData icon;
  final String label;
  final String value;
  final String subValue;
  final bool mono;
  final bool mutedValue;
  final Widget? trailing;
  final VoidCallback? onCopy;

  const _SessionInfoRow({
    required this.p,
    required this.icon,
    required this.label,
    required this.value,
    this.subValue = '',
    this.mono = false,
    this.mutedValue = false,
    this.trailing,
    this.onCopy,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(icon, size: 17, color: p.text2),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(fontSize: 11.5, color: p.text3),
                ),
                const SizedBox(height: 2),
                Text(
                  value,
                  style: TextStyle(
                    fontSize: mono ? 12.5 : 13.5,
                    fontFamily: mono ? 'Menlo' : null,
                    fontWeight: mutedValue ? FontWeight.w400 : FontWeight.w500,
                    color: mutedValue ? p.text3 : p.text,
                    height: 1.35,
                  ),
                ),
                if (subValue.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    subValue,
                    style: TextStyle(fontSize: 11.5, color: p.text3, height: 1.3),
                  ),
                ],
              ],
            ),
          ),
          if (trailing != null) ...[
            const SizedBox(width: 8),
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: trailing!,
            ),
          ],
          if (onCopy != null) ...[
            const SizedBox(width: 4),
            IconButton(
              icon: Icon(Icons.copy_rounded, size: 16, color: p.text3),
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
              onPressed: onCopy,
            ),
          ],
        ],
      ),
    );
  }
}
