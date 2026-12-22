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

void _showAddMachineDialog(
  BuildContext context,
  PocketController ctrl,
  _PocketPalette p,
) {
  final codeCtrl = TextEditingController();
  bool promptCopied = false;

  _showAdaptiveSheet(
    context: context,
    p: p,
    maxDialogWidth: 560,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setSheetState) {
        final padDialog = _isPadLayout(ctx);
        void copyText(String text, String label, {bool isPrompt = false}) {
          Clipboard.setData(ClipboardData(text: text));
          HapticFeedback.lightImpact();
          _showOverlayToast(ctx, p, '复制成功 · $label');
          if (isPrompt) {
            setSheetState(() => promptCopied = true);
            Future.delayed(const Duration(milliseconds: 1800), () {
              if (ctx.mounted) {
                setSheetState(() => promptCopied = false);
              }
            });
          }
        }

        return Padding(
          padding: EdgeInsets.fromLTRB(
            padDialog ? 24 : 20,
            padDialog ? 20 : 14,
            padDialog ? 24 : 20,
            padDialog ? 24 : MediaQuery.of(ctx).viewInsets.bottom + 24,
          ),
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
                Row(
                  children: [
                    Expanded(
                      child: Text('添加新电脑', style: TextStyle(fontSize: padDialog ? 18 : 17, fontWeight: FontWeight.w600, color: p.text)),
                    ),
                    if (padDialog)
                      IconButton(
                        onPressed: () => Navigator.pop(ctx),
                        icon: Icon(Icons.close_rounded, size: 20, color: p.text2),
                        visualDensity: VisualDensity.compact,
                      ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  '把下面的一句话发给新电脑上的 Agent，或在终端执行一键命令获取配对码。',
                  style: TextStyle(fontSize: 12.5, height: 1.45, color: p.text2),
                ),
                const SizedBox(height: 14),

                // One-sentence agent install card
                Container(
                  padding: const EdgeInsets.all(13),
                  decoration: BoxDecoration(
                    color: p.surface,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: p.border),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Text(
                            '发给电脑上的 Agent · 一句话安装',
                            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: p.text2),
                          ),
                          const Spacer(),
                          GestureDetector(
                            onTap: () => copyText(_kInstallAgentPrompt, '一句话安装指令', isPrompt: true),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                              decoration: BoxDecoration(
                                color: promptCopied ? p.success.withValues(alpha: 0.14) : p.surface2,
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                  color: promptCopied ? p.success.withValues(alpha: 0.5) : p.border,
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    promptCopied ? Icons.check_rounded : Icons.copy_rounded,
                                    size: 13,
                                    color: promptCopied ? p.success : p.text2,
                                  ),
                                  const SizedBox(width: 4),
                                  Text(
                                    promptCopied ? '已复制' : '复制',
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: promptCopied ? FontWeight.w600 : FontWeight.w400,
                                      color: promptCopied ? p.success : p.text,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 9),
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: p.codeBg,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: p.border),
                        ),
                        child: SelectableText(
                          _kInstallAgentPrompt,
                          style: TextStyle(fontSize: 12.5, height: 1.45, color: p.text),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Theme(
                        data: Theme.of(ctx).copyWith(dividerColor: Colors.transparent),
                        child: ExpansionTile(
                          tilePadding: EdgeInsets.zero,
                          childrenPadding: const EdgeInsets.only(top: 6),
                          title: Text(
                            '或者在电脑终端运行单行命令',
                            style: TextStyle(fontSize: 12, color: p.text3),
                          ),
                          children: [
                            _CliCommandBox(
                              label: 'macOS / Linux',
                              command: _kInstallCliUnix,
                              p: p,
                              onCopy: () => copyText(_kInstallCliUnix, 'macOS / Linux 命令'),
                            ),
                            const SizedBox(height: 6),
                            _CliCommandBox(
                              label: 'Windows (PowerShell)',
                              command: _kInstallCliWindows,
                              p: p,
                              onCopy: () => copyText(_kInstallCliWindows, 'Windows PowerShell 命令'),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),

                // Pairing code input
                TextField(
                  controller: codeCtrl,
                  textCapitalization: TextCapitalization.characters,
                  style: TextStyle(color: p.text, fontFamily: 'Menlo', fontSize: 14.5),
                  decoration: InputDecoration(
                    labelText: '输入新电脑配对码',
                    hintText: '例如：WU2XSR4A-R4BG5N',
                    labelStyle: TextStyle(color: p.text2, fontSize: 13),
                    hintStyle: TextStyle(color: p.text3),
                    filled: true,
                    fillColor: p.surface2,
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(color: p.border),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(color: p.accent),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                FilledButton(
                  onPressed: () {
                    final code = codeCtrl.text.trim();
                    if (code.isEmpty) return;
                    Navigator.pop(ctx);
                    ctrl.pairWithCode(code);
                  },
                  style: FilledButton.styleFrom(
                    backgroundColor: p.accent,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  child: const Text('确认连接电脑', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
}

