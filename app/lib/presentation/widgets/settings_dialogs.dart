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
          l.t('移除「${machine.displayName}」？', 'Remove "${machine.displayName}"?'),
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

Future<bool> _showRenameMachineDialog(
  BuildContext context,
  PocketController ctrl,
  _PocketPalette p,
  PairedMachine machine,
) async {
  final l = ctrl.l10n;
  final renamed = await showDialog<bool>(
    context: context,
    builder: (ctx) => _RenameMachineDialog(ctrl: ctrl, p: p, machine: machine),
  );
  if (renamed == true && context.mounted) {
    _showOverlayToast(
      context,
      p,
      l.t('电脑名称已更新', 'Computer name updated'),
    );
    return true;
  }
  return false;
}

class _RenameMachineDialog extends StatefulWidget {
  final PocketController ctrl;
  final _PocketPalette p;
  final PairedMachine machine;

  const _RenameMachineDialog({
    required this.ctrl,
    required this.p,
    required this.machine,
  });

  @override
  State<_RenameMachineDialog> createState() => _RenameMachineDialogState();
}

class _RenameMachineDialogState extends State<_RenameMachineDialog> {
  late final TextEditingController _textCtrl;
  String? _errorText;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _textCtrl = TextEditingController(text: widget.machine.displayName);
    _textCtrl.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _textCtrl.text.length,
    );
  }

  @override
  void dispose() {
    _textCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit(String targetValue) async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _errorText = null;
    });
    final err = await widget.ctrl.renameMachine(widget.machine.nodeUid, targetValue);
    if (!mounted) return;
    if (err != null) {
      setState(() {
        _saving = false;
        _errorText = err;
      });
      return;
    }
    Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final l = widget.ctrl.l10n;
    final p = widget.p;
    final machine = widget.machine;
    final hasCustomRemark = machine.remark.trim().isNotEmpty;

    return AlertDialog(
      backgroundColor: p.sheetBg,
      title: Text(
        l.t('重命名电脑', 'Rename Computer'),
        style: TextStyle(color: p.text),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _textCtrl,
            autofocus: true,
            maxLength: 50,
            textInputAction: TextInputAction.done,
            style: TextStyle(color: p.text, fontSize: 14.5),
            decoration: InputDecoration(
              hintText: machine.hostName,
              hintStyle: TextStyle(color: p.text3),
              labelText: l.t('电脑备注名', 'Display Name'),
              labelStyle: TextStyle(color: p.text2),
              errorText: _errorText,
              filled: true,
              fillColor: p.surface2,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: BorderSide(color: p.border),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: BorderSide(color: p.border),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: BorderSide(color: p.accent, width: 1.4),
              ),
            ),
            onSubmitted: _submit,
          ),
          const SizedBox(height: 4),
          Text(
            l.t(
              '原始主机名：${machine.hostName} · 端点 ${machine.nodeUid}',
              'Host: ${machine.hostName} · Node ${machine.nodeUid}',
            ),
            style: TextStyle(fontSize: 11.5, color: p.text3),
          ),
        ],
      ),
      actions: [
        if (hasCustomRemark)
          TextButton(
            onPressed: _saving ? null : () => _submit(''),
            child: Text(
              l.t('恢复默认', 'Reset'),
              style: TextStyle(color: p.text2),
            ),
          ),
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context, false),
          child: Text(l.t('取消', 'Cancel')),
        ),
        FilledButton(
          onPressed: _saving ? null : () => _submit(_textCtrl.text),
          style: FilledButton.styleFrom(backgroundColor: p.accent),
          child: _saving
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                )
              : Text(l.t('保存', 'Save')),
        ),
      ],
    );
  }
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


