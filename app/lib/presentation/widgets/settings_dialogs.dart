part of '../../main.dart';

Future<void> _confirmSignOutDialog(
  BuildContext context,
  PocketController ctrl,
  _PocketPalette p,
) async {
  final l = ctrl.l10n;
  final accountLabel = ctrl.accountName.isEmpty ? ctrl.phoneUid : ctrl.accountName;
  final confirm = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: p.sheetBg,
      title: Text(
        l.t('退出登录？', 'Sign Out?'),
        style: TextStyle(color: p.text),
      ),
      content: Text(
        l.t(
          '退出后将断开当前设备的消息同步，不会移除或停止已绑定的电脑。你可以随时使用账号「$accountLabel」重新登录。',
          'Signing out disconnects this device without removing or stopping your paired computers. You can sign back in anytime with "$accountLabel".',
        ),
        style: TextStyle(color: p.text2, fontSize: 13.5, height: 1.45),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: Text(l.t('取消', 'Cancel')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          style: FilledButton.styleFrom(backgroundColor: p.danger),
          child: Text(l.t('退出登录', 'Sign Out')),
        ),
      ],
    ),
  );
  if (confirm == true) {
    await ctrl.signOut();
  }
}

Future<bool> _confirmRemoveMachineDialog(
  BuildContext context,
  PocketController ctrl,
  _PocketPalette p,
  PairedMachine machine,
) async {
  final l = ctrl.l10n;
  bool alsoUninstall = true;
  final confirm = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setDialogState) => AlertDialog(
        backgroundColor: p.sheetBg,
        title: Text(
          l.t('移除「${machine.hostName}」？', 'Remove "${machine.hostName}"?'),
          style: TextStyle(color: p.text),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              alsoUninstall
                  ? l.t(
                      '将向该电脑（端点 ${machine.nodeUid}）下发停机并卸载指令：停止连接器服务、取消开机自启，并自动卸载电脑上的连接器程序与配置；若当前离线，将在下次上线时立即执行。',
                      'Sends a stop & uninstall command to node ${machine.nodeUid}: stops the Connector, removes auto-start, and uninstalls the Connector binary & local state. If offline, it runs as soon as it reconnects.',
                    )
                  : l.t(
                      '将向该电脑（端点 ${machine.nodeUid}）下发停机指令（pair.revoke），停止连接器服务并解除绑定（保留电脑上的连接器程序）；若当前离线，将在下次上线时立即生效。',
                      'Sends a revoke command (pair.revoke) to node ${machine.nodeUid} to stop the desktop Connector and unpair it (keeps the Connector installed). If offline, it takes effect on reconnect.',
                    ),
              style: TextStyle(color: p.text2, fontSize: 13.5, height: 1.45),
            ),
            const SizedBox(height: 12),
            InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: () => setDialogState(() => alsoUninstall = !alsoUninstall),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: alsoUninstall ? p.danger.withValues(alpha: 0.08) : p.surface2,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: alsoUninstall ? p.danger.withValues(alpha: 0.35) : p.border,
                  ),
                ),
                child: Row(
                  children: [
                    SizedBox(
                      width: 22,
                      height: 22,
                      child: Checkbox(
                        value: alsoUninstall,
                        activeColor: p.danger,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        onChanged: (v) => setDialogState(() => alsoUninstall = v ?? true),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        l.t('同时自动卸载该电脑上的连接器', 'Also uninstall desktop Connector'),
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                          color: p.text,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(l.t('取消', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(backgroundColor: p.danger),
            child: Text(
              alsoUninstall
                  ? l.t('确认移除并卸载', 'Remove & Uninstall')
                  : l.t('确认移除', 'Remove'),
            ),
          ),
        ],
      ),
    ),
  );
  if (confirm == true) {
    await ctrl.revokePairedComputer(machine.nodeUid, alsoUninstall);
    return true;
  }
  return false;
}

void _showOverlayToast(
  BuildContext context,
  _PocketPalette p,
  String message,
) {
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return;
  late final OverlayEntry entry;
  entry = OverlayEntry(
    builder: (ctx) => Positioned.fill(
      child: IgnorePointer(
        child: Material(
          color: Colors.transparent,
          child: Align(
            alignment: const Alignment(0, -0.15),
            child: Container(
              margin: const EdgeInsets.symmetric(horizontal: 32),
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
              decoration: BoxDecoration(
                color: const Color(0xE6181A20),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: p.success.withValues(alpha: 0.55)),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.38),
                    blurRadius: 20,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.check_circle_rounded, size: 18, color: p.success),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      message,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
  overlay.insert(entry);
  Future.delayed(const Duration(milliseconds: 1800), () {
    if (entry.mounted) entry.remove();
  });
}


