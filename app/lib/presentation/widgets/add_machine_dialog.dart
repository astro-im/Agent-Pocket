part of '../../main.dart';

void _showAddMachineDialog(
  BuildContext context,
  PocketController ctrl,
  _PocketPalette p, {
  bool isRepair = false,
  String? initialUid,
}) {
  if (ctrl.pairState != PairState.connecting) {
    ctrl.clearPairFeedback();
  }
  _showAdaptiveSheet(
    context: context,
    p: p,
    maxDialogWidth: 560,
    builder: (ctx) => _AddMachineSheet(
      rootContext: context,
      ctrl: ctrl,
      p: p,
      isRepair: isRepair,
      initialUid: initialUid,
    ),
  );
}

class _AddMachineSheet extends StatefulWidget {
  final BuildContext rootContext;
  final PocketController ctrl;
  final _PocketPalette p;
  final bool isRepair;
  final String? initialUid;

  const _AddMachineSheet({
    required this.rootContext,
    required this.ctrl,
    required this.p,
    this.isRepair = false,
    this.initialUid,
  });

  @override
  State<_AddMachineSheet> createState() => _AddMachineSheetState();
}

class _AddMachineSheetState extends State<_AddMachineSheet> {
  final TextEditingController _codeCtrl = TextEditingController();
  late final int _initialSuccessSeq;
  bool _promptCopied = false;
  bool _closingOnSuccess = false;

  @override
  void initState() {
    super.initState();
    _initialSuccessSeq = widget.ctrl.pairSuccessSeq;
    widget.ctrl.addListener(_onControllerChanged);
  }

  @override
  void dispose() {
    widget.ctrl.removeListener(_onControllerChanged);
    if (!_closingOnSuccess && widget.ctrl.pairState == PairState.connecting) {
      final ctrl = widget.ctrl;
      scheduleMicrotask(() {
        if (ctrl.pairState == PairState.connecting) {
          ctrl.cancelPairing();
        }
      });
    }
    _codeCtrl.dispose();
    super.dispose();
  }

  void _onControllerChanged() {
    if (!mounted) return;
    if (!_closingOnSuccess && widget.ctrl.pairSuccessSeq != _initialSuccessSeq) {
      _closingOnSuccess = true;
      final host = widget.ctrl.lastPairedHostName.isNotEmpty
          ? widget.ctrl.lastPairedHostName
          : (widget.ctrl.pairedHostName ?? '');
      final l = widget.ctrl.l10n;
      Navigator.of(context).pop();
      if (widget.rootContext.mounted) {
        _showOverlayToast(
          widget.rootContext,
          widget.p,
          host.isNotEmpty
              ? l.t('已成功连接 $host', 'Connected to $host')
              : l.t('已成功连接新电脑', 'Connected to new computer'),
        );
      }
      return;
    }
    setState(() {});
  }

  void _copyText(String text, String label, {bool isPrompt = false}) {
    final l = widget.ctrl.l10n;
    Clipboard.setData(ClipboardData(text: text));
    HapticFeedback.lightImpact();
    _showOverlayToast(context, widget.p, l.t('复制成功 · $label', 'Copied · $label'));
    if (isPrompt) {
      setState(() => _promptCopied = true);
      Future.delayed(const Duration(milliseconds: 1800), () {
        if (mounted) setState(() => _promptCopied = false);
      });
    }
  }

  void _submit() {
    if (widget.ctrl.pairState == PairState.connecting) return;
    FocusScope.of(context).unfocus();
    var raw = _codeCtrl.text.trim();
    final uid = (widget.initialUid ?? '').trim();
    if (uid.isNotEmpty && RegExp(r'^[A-Za-z0-9]{6}$').hasMatch(raw)) {
      raw = '$uid-${raw.toUpperCase()}';
    }
    widget.ctrl.pairWithCode(raw);
  }

  void _onQrScanned(String code) {
    setState(() {
      _codeCtrl.text = code;
      _codeCtrl.selection = TextSelection.collapsed(offset: code.length);
    });
    if (widget.ctrl.pairState != PairState.connecting) {
      widget.ctrl.pairWithCode(code);
    }
  }

  Future<void> _pasteCode() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final raw = data?.text?.trim() ?? '';
    if (!mounted) return;
    if (raw.isEmpty) {
      _showOverlayToast(
        context,
        widget.p,
        widget.ctrl.l10n.t('剪贴板为空', 'Clipboard is empty'),
      );
      return;
    }
    final parsed = PairingQrParser.tryParse(raw, allowEmbeddedInText: true);
    final text = parsed?.formatted ?? raw.toUpperCase();
    setState(() {
      _codeCtrl.text = text;
      _codeCtrl.selection = TextSelection.collapsed(offset: text.length);
    });
    HapticFeedback.selectionClick();
  }

  Widget _buildInstallCardHeader(_PocketPalette p) {
    final l = widget.ctrl.l10n;
    return Row(
      children: [
        Expanded(
          child: Text(
            l.t('发给电脑上的 Agent · 一句话安装', 'Send to Desktop Agent · One-line setup'),
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: p.text2),
          ),
        ),
        GestureDetector(
          onTap: () => _copyText(
            _kInstallAgentPrompt,
            l.t('一句话安装指令', 'install prompt'),
            isPrompt: true,
          ),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
            decoration: BoxDecoration(
              color: _promptCopied ? p.success.withValues(alpha: 0.14) : p.surface2,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: _promptCopied ? p.success.withValues(alpha: 0.5) : p.border,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  _promptCopied ? Icons.check_rounded : Icons.copy_rounded,
                  size: 13,
                  color: _promptCopied ? p.success : p.text2,
                ),
                const SizedBox(width: 4),
                Text(
                  _promptCopied ? l.t('已复制', 'Copied') : l.t('复制', 'Copy'),
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: _promptCopied ? FontWeight.w600 : FontWeight.w400,
                    color: _promptCopied ? p.success : p.text,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildInstallCard(BuildContext ctx, _PocketPalette p) {
    final l = widget.ctrl.l10n;
    return Material(
      color: p.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: p.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(13),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildInstallCardHeader(p),
            const SizedBox(height: 9),
            Container(
              constraints: const BoxConstraints(maxHeight: 118),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: p.codeBg,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: p.border),
              ),
              child: SingleChildScrollView(
                child: SelectableText(
                  _kInstallAgentPrompt,
                  style: TextStyle(fontSize: 12.5, height: 1.45, color: p.text),
                ),
              ),
            ),
            const SizedBox(height: 6),
            Theme(
              data: Theme.of(ctx).copyWith(dividerColor: Colors.transparent),
              child: ExpansionTile(
                tilePadding: EdgeInsets.zero,
                childrenPadding: const EdgeInsets.only(top: 6),
                title: Text(
                  l.t('或者在电脑终端运行单行命令', 'Or run a one-line command in terminal'),
                  style: TextStyle(fontSize: 12, color: p.text3),
                ),
                children: [
                  _CliCommandBox(
                    label: 'macOS / Linux',
                    command: _kInstallCliUnix,
                    p: p,
                    onCopy: () => _copyText(
                      _kInstallCliUnix,
                      l.t('macOS / Linux 命令', 'macOS / Linux command'),
                    ),
                  ),
                  const SizedBox(height: 6),
                  _CliCommandBox(
                    label: 'Windows (PowerShell)',
                    command: _kInstallCliWindows,
                    p: p,
                    onCopy: () => _copyText(
                      _kInstallCliWindows,
                      l.t('Windows PowerShell 命令', 'Windows PowerShell command'),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPairStatusBanner(PocketController c, _PocketPalette p) {
    final isConnecting = c.pairState == PairState.connecting;
    final isTimeout = c.pairState == PairState.timeout;
    final bgColor = isConnecting
        ? p.accentSoft
        : (isTimeout ? p.warningSoft : p.danger.withValues(alpha: p.isDark ? 0.16 : 0.1));
    final borderColor = isConnecting
        ? p.accent.withValues(alpha: 0.45)
        : (isTimeout ? p.warning.withValues(alpha: 0.55) : p.danger.withValues(alpha: 0.5));
    final fgColor = isConnecting ? p.text : (isTimeout ? p.warning : p.danger);

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: borderColor),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: isConnecting
                ? SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2, color: p.accent),
                  )
                : Icon(
                    isTimeout ? Icons.schedule_rounded : Icons.error_outline_rounded,
                    size: 16,
                    color: isTimeout ? p.warning : p.danger,
                  ),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              c.pairMessage,
              style: TextStyle(fontSize: 12.5, height: 1.45, color: fgColor),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildActionRow(PocketController c, _PocketPalette p) {
    final l = c.l10n;
    final isConnecting = c.pairState == PairState.connecting;
    final isRetry = c.pairState == PairState.timeout || c.pairState == PairState.failed;
    return Row(
      children: [
        if (isConnecting) ...[
          OutlinedButton(
            onPressed: c.cancelPairing,
            style: OutlinedButton.styleFrom(
              foregroundColor: p.text2,
              side: BorderSide(color: p.border),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            child: Text(l.t('取消', 'Cancel'), style: const TextStyle(fontSize: 14.5)),
          ),
          const SizedBox(width: 10),
        ],
        Expanded(
          child: FilledButton(
            onPressed: isConnecting ? null : _submit,
            style: FilledButton.styleFrom(
              backgroundColor: p.accent,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            child: Text(
              isConnecting
                  ? l.t('连接中…', 'Connecting…')
                  : (isRetry
                      ? l.t('重新连接电脑', 'Retry Connection')
                      : l.t('确认连接电脑', 'Connect Computer')),
              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildHeader(BuildContext context, _PocketPalette p, bool padDialog) {
    final l = widget.ctrl.l10n;
    return Column(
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
              child: Text(
                widget.isRepair
                    ? l.t('重新配对电脑', 'Re-pair Computer')
                    : l.t('添加新电脑', 'Add Computer'),
                style: TextStyle(
                  fontSize: padDialog ? 18 : 17,
                  fontWeight: FontWeight.w600,
                  color: p.text,
                ),
              ),
            ),
            if (padDialog)
              IconButton(
                onPressed: () => Navigator.pop(context),
                icon: Icon(Icons.close_rounded, size: 20, color: p.text2),
                visualDensity: VisualDensity.compact,
              ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          widget.isRepair
              ? l.t(
                  '请在电脑终端执行 agent-pocket qr 查看有效配对码或二维码（若已绑定其他账号，请先执行 agent-pocket unpair && agent-pocket restart），然后扫码或输入配对码。',
                  'Run agent-pocket qr on your computer to view the pairing code/QR (if bound to another account, run agent-pocket unpair && agent-pocket restart first), then scan or enter it below.',
                )
              : l.t(
                  '把下面的一句话发给新电脑上的 Agent，或在终端执行一键命令后扫码 / 输入配对码连接。',
                  'Send the one-line prompt to your desktop Agent or run the terminal command, then scan the QR code or enter the pairing code.',
                ),
          style: TextStyle(fontSize: 12.5, height: 1.45, color: p.text2),
        ),
      ],
    );
  }

  Widget _buildCodeField(_PocketPalette p, bool isConnecting) {
    final l = widget.ctrl.l10n;
    return TextField(
      controller: _codeCtrl,
      enabled: !isConnecting,
      textCapitalization: TextCapitalization.characters,
      textInputAction: TextInputAction.done,
      onSubmitted: (_) => _submit(),
      style: TextStyle(color: p.text, fontFamily: 'Menlo', fontSize: 14.5),
      decoration: InputDecoration(
        labelText: widget.isRepair
            ? ((widget.initialUid ?? '').trim().isNotEmpty
                ? l.t('输入配对码（支持完整码或 6 位码）', 'Enter pairing code (full or 6-char)')
                : l.t('输入电脑配对码', 'Enter pairing code'))
            : l.t('或输入新电脑配对码', 'Or enter pairing code'),
        hintText: (widget.initialUid ?? '').trim().isNotEmpty
            ? '${widget.initialUid!.trim()}-R4BG5N'
            : l.t('例如：WU2XSR4A-R4BG5N', 'e.g. WU2XSR4A-R4BG5N'),
        labelStyle: TextStyle(color: p.text2, fontSize: 13),
        hintStyle: TextStyle(color: p.text3),
        filled: true,
        fillColor: p.surface2,
        suffixIcon: Padding(
          padding: const EdgeInsets.only(right: 4),
          child: TextButton(
            onPressed: isConnecting ? null : _pasteCode,
            style: TextButton.styleFrom(
              foregroundColor: p.accent,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              minimumSize: const Size(0, 32),
            ),
            child: Text(
              widget.ctrl.l10n.t('粘贴', 'Paste'),
              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
            ),
          ),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: p.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: p.accent),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.ctrl;
    final p = widget.p;
    final padDialog = _isPadLayout(context);
    final isConnecting = c.pairState == PairState.connecting;

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTap: _dismissKeyboard,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          padDialog ? 24 : 20,
          padDialog ? 20 : 14,
          padDialog ? 24 : 20,
          padDialog ? 24 : MediaQuery.of(context).viewInsets.bottom + 24,
        ),
        child: SingleChildScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildHeader(context, p, padDialog),
              const SizedBox(height: 14),
              _buildInstallCard(context, p),
              const SizedBox(height: 12),
              _ScanQrPairButton(
                ctrl: c,
                p: p,
                enabled: !isConnecting,
                onCodeScanned: _onQrScanned,
              ),
              const SizedBox(height: 12),
              _buildCodeField(p, isConnecting),
              if (c.pairState != PairState.idle && c.pairMessage.isNotEmpty) ...[
                const SizedBox(height: 12),
                _buildPairStatusBanner(c, p),
              ],
              const SizedBox(height: 14),
              _buildActionRow(c, p),
            ],
          ),
        ),
      ),
    );
  }
}
