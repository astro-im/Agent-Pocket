part of '../../main.dart';

class _ConnectPage extends StatefulWidget {
  final PocketController ctrl;
  final _PocketPalette p;
  const _ConnectPage({required this.ctrl, required this.p});

  @override
  State<_ConnectPage> createState() => _ConnectPageState();
}

class _ConnectPageState extends State<_ConnectPage> {
  final _codeCtrl = TextEditingController();
  bool _showCliFallback = false;
  bool _promptCopied = false;
  bool _cliWindows = false;

  @override
  void dispose() {
    _codeCtrl.dispose();
    super.dispose();
  }

  void _copy(String text, String label, {bool isPrompt = false}) {
    Clipboard.setData(ClipboardData(text: text));
    HapticFeedback.lightImpact();
    _showOverlayToast(context, widget.p, '复制成功 · $label');
    if (isPrompt) {
      setState(() => _promptCopied = true);
      Future.delayed(const Duration(milliseconds: 1800), () {
        if (mounted) setState(() => _promptCopied = false);
      });
    }
  }

  Future<void> _pasteCode() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final raw = data?.text?.trim() ?? '';
    if (raw.isEmpty) {
      if (mounted) {
        _showOverlayToast(context, widget.p, widget.ctrl.l10n.t('剪贴板为空', 'Clipboard is empty'));
      }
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

  void _onQrScanned(String code) {
    setState(() {
      _codeCtrl.text = code;
      _codeCtrl.selection = TextSelection.collapsed(offset: code.length);
    });
    if (widget.ctrl.pairState != PairState.connecting) {
      widget.ctrl.pairWithCode(code);
    }
  }

  Widget _buildPairStatusBanner(PocketController c, _PocketPalette p) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: c.pairState == PairState.connecting
            ? p.accentSoft
            : (c.pairState == PairState.timeout
                ? p.warningSoft
                : p.danger.withValues(alpha: p.isDark ? 0.16 : 0.1)),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: c.pairState == PairState.connecting
              ? p.accent.withValues(alpha: 0.45)
              : (c.pairState == PairState.timeout
                  ? p.warning.withValues(alpha: 0.55)
                  : p.danger.withValues(alpha: 0.5)),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: c.pairState == PairState.connecting
                ? SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2, color: p.accent),
                  )
                : Icon(
                    c.pairState == PairState.timeout
                        ? Icons.schedule_rounded
                        : Icons.error_outline_rounded,
                    size: 16,
                    color: c.pairState == PairState.timeout ? p.warning : p.danger,
                  ),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              c.pairMessage,
              style: TextStyle(
                fontSize: 12.5,
                height: 1.45,
                color: c.pairState == PairState.connecting
                    ? p.text
                    : (c.pairState == PairState.timeout ? p.warning : p.danger),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPadStepBadge(String label, Color color, _PocketPalette p) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: p.isDark ? 0.18 : 0.12),
        borderRadius: BorderRadius.circular(99),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Text(
        label,
        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 0.5, color: color),
      ),
    );
  }

  Widget _buildPadConnect(PocketController c, _PocketPalette p, AppL10n l) {
    final accountLabel = c.accountName.isEmpty ? c.phoneUid : c.accountName;
    final cliCmd = _cliWindows ? _kInstallCliWindows : _kInstallCliUnix;
    final cliLabel = _cliWindows
        ? l.t('Windows PowerShell 命令', 'Windows PowerShell command')
        : l.t('macOS / Linux 命令', 'macOS / Linux command');

    return Column(
      children: [
        // Top lightweight iPad header bar
        Container(
          height: 64,
          padding: const EdgeInsets.symmetric(horizontal: 24),
          decoration: BoxDecoration(
            color: p.sidebarBg,
            border: Border(bottom: BorderSide(color: p.border)),
          ),
          child: Row(
            children: [
              _BrandLogoMark(size: 32, p: p),
              const SizedBox(width: 11),
              Text(
                l.appName,
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, letterSpacing: -0.3, color: p.text),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Text('/', style: TextStyle(fontSize: 15, color: p.text3)),
              ),
              Text(
                l.t('连接电脑', 'Connect Computer'),
                style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w500, color: p.text2),
              ),
              const Spacer(),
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
                        color: c.relayReady ? p.success : p.warning,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 7),
                    Text(
                      accountLabel,
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: p.text2),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              _ThemeTogglePill(ctrl: c, p: p),
              const SizedBox(width: 8),
              _LanguageSwitchPill(ctrl: c, p: p),
              const SizedBox(width: 8),
              OutlinedButton(
                onPressed: () => c.signOut(),
                style: OutlinedButton.styleFrom(
                  foregroundColor: p.text2,
                  side: BorderSide(color: p.border),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 0),
                  minimumSize: const Size(0, 32),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(99)),
                ),
                child: Text(l.t('切换账号', 'Switch'), style: const TextStyle(fontSize: 12)),
              ),
            ],
          ),
        ),
        // Main centered two-column onboarding workspace
        Expanded(
          child: Center(
            child: SingleChildScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: const EdgeInsets.fromLTRB(32, 28, 32, 32),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 980),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l.t('连接你的第一台电脑', 'Connect Your First Computer'),
                      style: TextStyle(
                        fontSize: 26,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.4,
                        color: p.text,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      l.t(
                        '只需两步：在电脑上启动轻量 Connector 获取一次性配对码，在右侧粘贴即可建立加密直连。',
                        'Two quick steps: start the lightweight Connector on your desktop to get a one-time code, then paste it on the right.',
                      ),
                      style: TextStyle(fontSize: 14, height: 1.45, color: p.text2),
                    ),
                    const SizedBox(height: 22),
                    IntrinsicHeight(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // Left Column: Step 1 Install & Start
                          Expanded(
                            flex: 11,
                            child: Container(
                              padding: const EdgeInsets.all(24),
                              decoration: BoxDecoration(
                                color: p.surface,
                                borderRadius: BorderRadius.circular(20),
                                border: Border.all(color: p.border),
                                boxShadow: [
                                  BoxShadow(
                                    color: Colors.black.withValues(alpha: p.isDark ? 0.24 : 0.05),
                                    blurRadius: 24,
                                    offset: const Offset(0, 10),
                                  ),
                                ],
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Row(
                                    children: [
                                      _buildPadStepBadge('STEP 1', p.accent, p),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Text(
                                          l.t('在电脑上启动 Connector', 'Start Connector on Computer'),
                                          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: p.text),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 16),
                                  Row(
                                    children: [
                                      Icon(Icons.auto_awesome_rounded, size: 15, color: p.violet),
                                      const SizedBox(width: 6),
                                      Expanded(
                                        child: Text(
                                          l.t('方式 A · 一句话发给电脑上的 Agent（推荐）', 'Option A · Send one line to your desktop Agent'),
                                          style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: p.text2),
                                        ),
                                      ),
                                      InkWell(
                                        borderRadius: BorderRadius.circular(8),
                                        onTap: () => _copy(_kInstallAgentPrompt, l.t('一句话安装指令', 'install prompt'), isPrompt: true),
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                                          decoration: BoxDecoration(
                                            color: _promptCopied ? p.successSoft : p.accentSoft,
                                            borderRadius: BorderRadius.circular(8),
                                            border: Border.all(
                                              color: _promptCopied
                                                  ? p.success.withValues(alpha: 0.45)
                                                  : p.accent.withValues(alpha: 0.45),
                                            ),
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Icon(
                                                _promptCopied ? Icons.check_rounded : Icons.copy_rounded,
                                                size: 14,
                                                color: _promptCopied ? p.success : p.accent,
                                              ),
                                              const SizedBox(width: 5),
                                              Text(
                                                _promptCopied ? l.t('已复制', 'Copied') : l.t('复制指令', 'Copy'),
                                                style: TextStyle(
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.w600,
                                                  color: _promptCopied ? p.success : p.accent,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 10),
                                  Container(
                                    padding: const EdgeInsets.all(14),
                                    decoration: BoxDecoration(
                                      color: p.codeBg,
                                      borderRadius: BorderRadius.circular(12),
                                      border: Border.all(color: p.border),
                                    ),
                                    child: SelectableText(
                                      _kInstallAgentPrompt,
                                      style: TextStyle(fontSize: 13.5, height: 1.55, color: p.text),
                                    ),
                                  ),
                                  const SizedBox(height: 18),
                                  Divider(height: 1, color: p.border),
                                  const SizedBox(height: 16),
                                  Row(
                                    children: [
                                      Icon(Icons.terminal_rounded, size: 15, color: p.text2),
                                      const SizedBox(width: 6),
                                      Expanded(
                                        child: Text(
                                          l.t('方式 B · 直接在电脑终端运行单行命令', 'Option B · Run one-line command in terminal'),
                                          style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: p.text2),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 10),
                                  Row(
                                    children: [
                                      ChoiceChip(
                                        label: const Text('macOS / Linux'),
                                        selected: !_cliWindows,
                                        onSelected: (_) => setState(() => _cliWindows = false),
                                        selectedColor: p.accentSoft,
                                        backgroundColor: p.surface2,
                                        side: BorderSide(color: !_cliWindows ? p.accent.withValues(alpha: 0.5) : p.border),
                                        labelStyle: TextStyle(
                                          fontSize: 12,
                                          fontWeight: !_cliWindows ? FontWeight.w600 : FontWeight.w400,
                                          color: !_cliWindows ? p.accent : p.text2,
                                        ),
                                        showCheckmark: false,
                                        visualDensity: VisualDensity.compact,
                                      ),
                                      const SizedBox(width: 8),
                                      ChoiceChip(
                                        label: const Text('Windows (PowerShell)'),
                                        selected: _cliWindows,
                                        onSelected: (_) => setState(() => _cliWindows = true),
                                        selectedColor: p.accentSoft,
                                        backgroundColor: p.surface2,
                                        side: BorderSide(color: _cliWindows ? p.accent.withValues(alpha: 0.5) : p.border),
                                        labelStyle: TextStyle(
                                          fontSize: 12,
                                          fontWeight: _cliWindows ? FontWeight.w600 : FontWeight.w400,
                                          color: _cliWindows ? p.accent : p.text2,
                                        ),
                                        showCheckmark: false,
                                        visualDensity: VisualDensity.compact,
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 10),
                                  _CliCommandBox(
                                    label: _cliWindows ? 'Windows (PowerShell)' : 'macOS / Linux',
                                    command: cliCmd,
                                    p: p,
                                    onCopy: () => _copy(cliCmd, cliLabel),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(width: 22),
                          // Right Column: Step 2 Enter Pairing Code
                          Expanded(
                            flex: 9,
                            child: Container(
                              padding: const EdgeInsets.all(24),
                              decoration: BoxDecoration(
                                color: p.surface,
                                borderRadius: BorderRadius.circular(20),
                                border: Border.all(color: p.border),
                                boxShadow: [
                                  BoxShadow(
                                    color: Colors.black.withValues(alpha: p.isDark ? 0.24 : 0.05),
                                    blurRadius: 24,
                                    offset: const Offset(0, 10),
                                  ),
                                ],
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Row(
                                    children: [
                                      _buildPadStepBadge('STEP 2', p.success, p),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Text(
                                          l.t('扫码或输入配对码连接', 'Scan QR or Enter Pairing Code'),
                                          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: p.text),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 16),
                                  Container(
                                    padding: const EdgeInsets.all(14),
                                    decoration: BoxDecoration(
                                      color: p.sidebarBg,
                                      borderRadius: BorderRadius.circular(12),
                                      border: Border.all(color: p.border),
                                    ),
                                    child: Column(
                                      children: [
                                        _StepRow(num: '1', text: l.t('复制左侧指令发给电脑上的 Agent', 'Copy the prompt on the left to your Agent'), p: p),
                                        const SizedBox(height: 8),
                                        _StepRow(num: '2', text: l.t('等待电脑返回一次性配对码或二维码', 'Wait for the one-time pairing code or QR code'), p: p),
                                        const SizedBox(height: 8),
                                        _StepRow(num: '3', text: l.t('扫码或粘贴配对码立即建立连接', 'Scan QR or paste code below to connect'), p: p),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(height: 14),
                                  _ScanQrPairButton(
                                    ctrl: c,
                                    p: p,
                                    enabled: !c.busy,
                                    onCodeScanned: _onQrScanned,
                                  ),
                                  const SizedBox(height: 14),
                                  Text(
                                    l.t('设备配对码', 'Device Pairing Code'),
                                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: p.text2),
                                  ),
                                  const SizedBox(height: 8),
                                  TextField(
                                    controller: _codeCtrl,
                                    enabled: !c.busy,
                                    textCapitalization: TextCapitalization.characters,
                                    onSubmitted: (_) {
                                      if (c.relayReady && !c.busy) {
                                        c.pairWithCode(_codeCtrl.text);
                                      }
                                    },
                                    style: TextStyle(
                                      color: p.text,
                                      fontFamily: 'Menlo',
                                      fontSize: 16,
                                      fontWeight: FontWeight.w600,
                                      letterSpacing: 0.6,
                                    ),
                                    decoration: InputDecoration(
                                      hintText: 'WU2XSR4A-R4BG5N',
                                      hintStyle: TextStyle(
                                        color: p.text3,
                                        fontSize: 14,
                                        fontWeight: FontWeight.w400,
                                        letterSpacing: 0.2,
                                      ),
                                      filled: true,
                                      fillColor: p.bg,
                                      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                                      suffixIcon: Padding(
                                        padding: const EdgeInsets.only(right: 6),
                                        child: TextButton(
                                          onPressed: c.busy ? null : _pasteCode,
                                          style: TextButton.styleFrom(
                                            foregroundColor: p.accent,
                                            padding: const EdgeInsets.symmetric(horizontal: 10),
                                            minimumSize: const Size(0, 32),
                                          ),
                                          child: Text(l.t('粘贴', 'Paste'), style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                                        ),
                                      ),
                                      enabledBorder: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(12),
                                        borderSide: BorderSide(color: p.border),
                                      ),
                                      focusedBorder: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(12),
                                        borderSide: BorderSide(color: p.accent, width: 1.5),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 12),
                                  if (c.pairState != PairState.idle && c.pairMessage.isNotEmpty) ...[
                                    _buildPairStatusBanner(c, p),
                                    const SizedBox(height: 12),
                                  ],
                                  const Spacer(),
                                  const SizedBox(height: 8),
                                  Row(
                                    children: [
                                      if (c.pairState == PairState.connecting) ...[
                                        OutlinedButton(
                                          onPressed: () => c.cancelPairing(),
                                          style: OutlinedButton.styleFrom(
                                            foregroundColor: p.text2,
                                            side: BorderSide(color: p.border),
                                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                          ),
                                          child: Text(l.t('取消', 'Cancel')),
                                        ),
                                        const SizedBox(width: 10),
                                      ],
                                      Expanded(
                                        child: _BrandPrimaryButton(
                                          p: p,
                                          onPressed: (!c.relayReady || c.busy)
                                              ? null
                                              : () => c.pairWithCode(_codeCtrl.text),
                                          child: Text(
                                            c.busy
                                                ? l.t('连接中…', 'Connecting…')
                                                : ((c.pairState == PairState.timeout ||
                                                        c.pairState == PairState.failed)
                                                    ? l.t('重新连接', 'Retry')
                                                    : l.t('确认连接电脑', 'Connect Computer')),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 12),
                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Icon(Icons.shield_outlined, size: 13, color: p.text3),
                                      const SizedBox(width: 5),
                                      Flexible(
                                        child: Text(
                                          c.statusBanner,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(fontSize: 11.5, color: p.text3),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.ctrl;
    final p = widget.p;
    final l = c.l10n;
    final isPad = _isPadLayout(context);

    if (isPad) {
      return GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: _dismissKeyboard,
        child: Scaffold(
          backgroundColor: p.bg,
          body: SafeArea(child: _buildPadConnect(c, p, l)),
        ),
      );
    }

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTap: _dismissKeyboard,
      child: Scaffold(
      appBar: AppBar(
        titleSpacing: 16,
        title: Text(
          l.t('会话', 'Sessions'),
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600, color: p.text),
        ),
        actions: [
          Center(child: _ThemeTogglePill(ctrl: c, p: p)),
          const SizedBox(width: 6),
          Center(child: _LanguageSwitchPill(ctrl: c, p: p)),
          const SizedBox(width: 4),
          TextButton(
            onPressed: () => c.signOut(),
            child: Text(l.t('切换账号', 'Switch'), style: TextStyle(fontSize: 13, color: p.text2)),
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: ListView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: const EdgeInsets.fromLTRB(18, 6, 18, 20),
              children: [
                // Compact header
                Row(
                  children: [
                    _BrandLogoMark(size: 38, p: p),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            l.t('连接电脑', 'Connect Computer'),
                            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: p.text),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            l.t(
                              '发给电脑上的 Agent 自动安装，粘贴配对码即可',
                              'Send to your desktop Agent to install, then paste the pairing code',
                            ),
                            style: TextStyle(fontSize: 12.5, height: 1.35, color: p.text2),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),

                // One-sentence agent install card
                Container(
                  padding: const EdgeInsets.fromLTRB(13, 11, 13, 10),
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
                          Expanded(
                            child: Text(
                              l.t('发给电脑上的 Agent · 一句话安装', 'Send to Desktop Agent · One-line setup'),
                              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: p.text2),
                            ),
                          ),
                          GestureDetector(
                            onTap: () => _copy(_kInstallAgentPrompt, l.t('一句话安装指令', 'install prompt'), isPrompt: true),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                              decoration: BoxDecoration(
                                color: _promptCopied ? p.successSoft : p.surface2,
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                  color: _promptCopied ? p.success.withValues(alpha: 0.45) : p.border,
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
                                    style: TextStyle(fontSize: 11.5, color: _promptCopied ? p.success : p.text),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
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
                      InkWell(
                        onTap: () => setState(() => _showCliFallback = !_showCliFallback),
                        borderRadius: BorderRadius.circular(6),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  l.t('或者在电脑终端运行单行命令', 'Or run a one-line command in terminal'),
                                  style: TextStyle(fontSize: 12, color: p.text3),
                                ),
                              ),
                              Icon(
                                _showCliFallback ? Icons.expand_less_rounded : Icons.expand_more_rounded,
                                size: 18,
                                color: p.text3,
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (_showCliFallback) ...[
                        const SizedBox(height: 6),
                        _CliCommandBox(
                          label: 'macOS / Linux',
                          command: _kInstallCliUnix,
                          p: p,
                          onCopy: () => _copy(_kInstallCliUnix, l.t('macOS / Linux 命令', 'macOS / Linux command')),
                        ),
                        const SizedBox(height: 6),
                        _CliCommandBox(
                          label: 'Windows (PowerShell)',
                          command: _kInstallCliWindows,
                          p: p,
                          onCopy: () => _copy(_kInstallCliWindows, l.t('Windows PowerShell 命令', 'Windows PowerShell command')),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 10),

                // Compact 1-2-3 steps
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: p.surface,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: p.border),
                  ),
                  child: Column(
                    children: [
                      _StepRow(num: '1', text: l.t('复制上方指令发给电脑上的 Agent', 'Copy the prompt above to your desktop Agent'), p: p),
                      const SizedBox(height: 6),
                      _StepRow(num: '2', text: l.t('等待它返回设备配对码或二维码', 'Wait for the device pairing code or QR code'), p: p),
                      const SizedBox(height: 6),
                      _StepRow(num: '3', text: l.t('扫码或粘贴到下方完成连接', 'Scan QR or paste below to finish pairing'), p: p),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                _ScanQrPairButton(
                  ctrl: c,
                  p: p,
                  enabled: !c.busy,
                  onCodeScanned: _onQrScanned,
                ),
                const SizedBox(height: 10),

                // Pairing code input
                TextField(
                  controller: _codeCtrl,
                  enabled: !c.busy,
                  textCapitalization: TextCapitalization.characters,
                  onSubmitted: (_) {
                    if (c.relayReady && !c.busy) {
                      c.pairWithCode(_codeCtrl.text);
                    }
                  },
                  style: TextStyle(color: p.text, fontFamily: 'Menlo', fontSize: 14.5),
                  decoration: InputDecoration(
                    hintText: l.t('或手动输入配对码，如 WU2XSR4A-R4BG5N', 'Or enter code, e.g. WU2XSR4A-R4BG5N'),
                    hintStyle: TextStyle(color: p.text3, fontSize: 13),
                    filled: true,
                    fillColor: p.surface,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                    suffixIcon: Padding(
                      padding: const EdgeInsets.only(right: 4),
                      child: TextButton(
                        onPressed: c.busy ? null : _pasteCode,
                        style: TextButton.styleFrom(
                          foregroundColor: p.accent,
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          minimumSize: const Size(0, 32),
                        ),
                        child: Text(l.t('粘贴', 'Paste'), style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                      ),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(color: p.border),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(color: p.accent, width: 1.4),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                if (c.pairState != PairState.idle && c.pairMessage.isNotEmpty) ...[
                  _buildPairStatusBanner(c, p),
                  const SizedBox(height: 12),
                ],
                Row(
                  children: [
                    if (c.pairState == PairState.connecting) ...[
                      OutlinedButton(
                        onPressed: () => c.cancelPairing(),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: p.text2,
                          side: BorderSide(color: p.border),
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                        child: Text(l.t('取消', 'Cancel')),
                      ),
                      const SizedBox(width: 10),
                    ],
                    Expanded(
                      child: _BrandPrimaryButton(
                        p: p,
                        onPressed: (!c.relayReady || c.busy)
                            ? null
                            : () => c.pairWithCode(_codeCtrl.text),
                        child: Text(
                          c.busy
                              ? l.t('连接中…', 'Connecting…')
                              : ((c.pairState == PairState.timeout ||
                                      c.pairState == PairState.failed)
                                  ? l.t('重新连接', 'Retry')
                                  : l.t('确认连接电脑', 'Connect Computer')),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Center(
                  child: Text(
                    '${c.statusBanner} · ${l.t("账号", "Account")} ${c.accountName.isEmpty ? c.phoneUid : c.accountName}',
                    style: TextStyle(fontSize: 11.5, color: p.text3),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      ),
    );
  }
}

class _StepRow extends StatelessWidget {
  final String num;
  final String text;
  final _PocketPalette p;
  const _StepRow({required this.num, required this.text, required this.p});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 18,
          height: 18,
          decoration: BoxDecoration(
            color: p.surface2,
            shape: BoxShape.circle,
            border: Border.all(color: p.border),
          ),
          child: Center(
            child: Text(num, style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: p.text2)),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(child: Text(text, style: TextStyle(fontSize: 12.5, color: p.text2))),
      ],
    );
  }
}

/* ------------------------------------------------------------------ *
 * HOME-02: Main Shell (iPhone + iPad Dual-Pane >= 768px)
 * ------------------------------------------------------------------ */

