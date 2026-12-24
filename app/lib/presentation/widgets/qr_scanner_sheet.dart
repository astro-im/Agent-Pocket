part of '../../main.dart';

/// Optional test hook allowing Widget tests to simulate QR scan results or
/// inject a fake camera preview without requiring physical camera hardware.
@visibleForTesting
Future<String?> Function(BuildContext context)? debugQrScannerInvokerOverride;

@visibleForTesting
Widget Function(void Function(String rawValue) onSimulateRawScan)?
    debugQrCameraStageOverride;

Future<String?> _showPairingQrScanner(
  BuildContext context,
  PocketController ctrl,
  _PocketPalette p,
) {
  final override = debugQrScannerInvokerOverride;
  if (override != null) {
    return override(context);
  }
  if (_isPadLayout(context)) {
    return showDialog<String>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.72),
      builder: (ctx) => Dialog(
        backgroundColor: const Color(0xFF0D0F14),
        surfaceTintColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 32, vertical: 28),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: BorderSide(color: Colors.white.withValues(alpha: 0.14)),
        ),
        clipBehavior: Clip.antiAlias,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480, maxHeight: 580),
          child: _PairingQrScannerView(ctrl: ctrl, p: p),
        ),
      ),
    );
  }
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    backgroundColor: const Color(0xFF0D0F14),
    barrierColor: Colors.black.withValues(alpha: 0.72),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
    ),
    clipBehavior: Clip.antiAlias,
    builder: (ctx) => SizedBox(
      height: MediaQuery.sizeOf(ctx).height * 0.86,
      child: _PairingQrScannerView(ctrl: ctrl, p: p),
    ),
  );
}

class _ScanQrPairButton extends StatelessWidget {
  final PocketController ctrl;
  final _PocketPalette p;
  final bool enabled;
  final ValueChanged<String> onCodeScanned;

  const _ScanQrPairButton({
    required this.ctrl,
    required this.p,
    required this.enabled,
    required this.onCodeScanned,
  });

  Future<void> _handleTap(BuildContext context) async {
    FocusScope.of(context).unfocus();
    final code = await _showPairingQrScanner(context, ctrl, p);
    if (code != null && code.isNotEmpty) {
      onCodeScanned(code);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = ctrl.l10n;
    return Material(
      color: p.accentSoft,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        key: const ValueKey('scan_qr_pair_button'),
        borderRadius: BorderRadius.circular(12),
        onTap: enabled ? () => _handleTap(context) : null,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: enabled ? p.accent.withValues(alpha: 0.45) : p.border,
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: p.accent.withValues(alpha: p.isDark ? 0.22 : 0.14),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Icon(
                  Icons.qr_code_scanner_rounded,
                  size: 19,
                  color: enabled ? p.accent : p.text3,
                ),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l.t('扫码连接电脑', 'Scan QR Code to Pair'),
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: enabled ? p.text : p.text3,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      l.t(
                        '对准电脑终端或 pair-qr.html 二维码，识别后自动连接',
                        'Scan terminal QR or pair-qr.html to connect automatically',
                      ),
                      style: TextStyle(fontSize: 11.5, color: p.text2),
                    ),
                  ],
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                size: 19,
                color: enabled ? p.accent : p.text3,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PairingQrScannerView extends StatefulWidget {
  final PocketController ctrl;
  final _PocketPalette p;

  const _PairingQrScannerView({required this.ctrl, required this.p});

  @override
  State<_PairingQrScannerView> createState() => _PairingQrScannerViewState();
}

class _PairingQrScannerViewState extends State<_PairingQrScannerView>
    with SingleTickerProviderStateMixin {
  MobileScannerController? _scannerCtrl;
  late final AnimationController _laserCtrl;
  Timer? _invalidHintTimer;
  String? _matchedCode;
  String _invalidHint = '';
  String _lastRejectedRaw = '';
  bool _popping = false;
  bool _routeClosed = false;

  @override
  void initState() {
    super.initState();
    _laserCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2100),
    )..repeat(reverse: true);
    if (debugQrCameraStageOverride == null) {
      _scannerCtrl = MobileScannerController(
        formats: const [BarcodeFormat.qrCode],
        detectionSpeed: DetectionSpeed.normal,
        detectionTimeoutMs: 250,
      );
    }
  }

  @override
  void dispose() {
    _invalidHintTimer?.cancel();
    _laserCtrl.dispose();
    final sc = _scannerCtrl;
    if (sc != null) {
      unawaited(sc.dispose());
    }
    super.dispose();
  }

  void _closeManually() {
    if (_popping || _routeClosed) return;
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) return;
    _routeClosed = true;
    Navigator.of(context).pop();
  }

  void _handleRawValue(String raw, {bool allowEmbeddedInText = false}) {
    if (_popping || _routeClosed || raw.trim().isEmpty) return;
    final parsed = PairingQrParser.tryParse(
      raw,
      allowEmbeddedInText: allowEmbeddedInText,
    );
    if (parsed != null) {
      _popping = true;
      _invalidHintTimer?.cancel();
      final sc = _scannerCtrl;
      if (sc != null && sc.value.isRunning) {
        unawaited(sc.pause());
      }
      HapticFeedback.mediumImpact();
      setState(() {
        _matchedCode = parsed.formatted;
        _invalidHint = '';
      });
      final route = ModalRoute.of(context);
      Future.delayed(const Duration(milliseconds: 240), () {
        if (!mounted || _routeClosed) return;
        if (route != null && !route.isCurrent) return;
        _routeClosed = true;
        Navigator.of(context).pop(parsed.formatted);
      });
      return;
    }

    if (raw == _lastRejectedRaw && _invalidHint.isNotEmpty) return;
    _lastRejectedRaw = raw;
    HapticFeedback.selectionClick();
    setState(() {
      _invalidHint = widget.ctrl.l10n.t(
        '未识别到有效的语兜配对码，请对准电脑输出的配对二维码',
        'Not a valid Agent-Pocket pairing QR code',
      );
    });
    _invalidHintTimer?.cancel();
    _invalidHintTimer = Timer(const Duration(milliseconds: 2600), () {
      if (mounted) setState(() => _invalidHint = '');
    });
  }

  void _onDetect(BarcodeCapture capture) {
    for (final barcode in capture.barcodes) {
      final raw = barcode.rawValue ?? barcode.displayValue ?? '';
      if (raw.isNotEmpty) {
        _handleRawValue(raw);
        if (_popping) return;
      }
    }
  }

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final raw = data?.text?.trim() ?? '';
    if (!mounted) return;
    if (raw.isEmpty) {
      setState(() {
        _invalidHint = widget.ctrl.l10n.t('剪贴板为空', 'Clipboard is empty');
      });
      return;
    }
    _handleRawValue(raw, allowEmbeddedInText: true);
  }

  Widget _buildTopBar(AppL10n l) {
    final sc = _scannerCtrl;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
      child: Row(
        children: [
          IconButton(
            onPressed: _popping ? null : _closeManually,
            icon: const Icon(Icons.close_rounded, color: Colors.white, size: 22),
            tooltip: l.t('关闭', 'Close'),
          ),
          Expanded(
            child: Text(
              l.t('扫码连接电脑', 'Scan QR to Connect'),
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: Colors.white,
              ),
            ),
          ),
          if (sc != null)
            ValueListenableBuilder<MobileScannerState>(
              valueListenable: sc,
              builder: (ctx, state, _) {
                final available =
                    state.isRunning && state.torchState != TorchState.unavailable;
                final torchOn = state.torchState == TorchState.on;
                return IconButton(
                  onPressed: available ? () => sc.toggleTorch() : null,
                  icon: Icon(
                    torchOn
                        ? Icons.flashlight_on_rounded
                        : Icons.flashlight_off_rounded,
                    size: 20,
                    color: torchOn
                        ? widget.p.warning
                        : (available
                            ? Colors.white70
                            : Colors.white.withValues(alpha: 0.22)),
                  ),
                  tooltip: l.t('手电筒', 'Flashlight'),
                );
              },
            )
          else
            const SizedBox(width: 48),
        ],
      ),
    );
  }

  Widget _buildCameraError(MobileScannerException error, AppL10n l) {
    final denied = error.errorCode == MobileScannerErrorCode.permissionDenied;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.08),
                shape: BoxShape.circle,
              ),
              child: Icon(
                denied
                    ? Icons.no_photography_outlined
                    : Icons.videocam_off_outlined,
                color: Colors.white70,
                size: 26,
              ),
            ),
            const SizedBox(height: 14),
            Text(
              denied
                  ? l.t('相机权限未开启', 'Camera Permission Required')
                  : l.t('当前设备无法调用相机', 'Camera Unavailable'),
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              denied
                  ? l.t(
                      '请在系统设置中允许语兜使用相机，或直接粘贴/手动输入电脑上的配对码。',
                      'Allow camera access in system Settings, or enter the pairing code manually.',
                    )
                  : l.t(
                      '你可以直接粘贴剪贴板中的配对码，或返回手动输入电脑配对码。',
                      'Paste the pairing code from clipboard or enter it manually.',
                    ),
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 13,
                height: 1.45,
                color: Colors.white70,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMatchedOverlayContent(AppL10n l) {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(Icons.check_circle_rounded, size: 44, color: widget.p.success),
        const SizedBox(height: 8),
        Text(
          l.t('已识别配对码', 'Pairing Code Detected'),
          style: const TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: Colors.white,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          _matchedCode!,
          style: const TextStyle(
            fontFamily: 'Menlo',
            fontSize: 12.5,
            color: Colors.white70,
          ),
        ),
      ],
    );
  }

  Widget _buildInvalidHintPill() {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 24),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xE622171A),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: widget.p.warning.withValues(alpha: 0.6)),
      ),
      child: Text(
        _invalidHint,
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 12, color: widget.p.warning),
      ),
    );
  }

  Widget _buildViewfinderOverlay(AppL10n l) {
    final matched = _matchedCode != null;
    final frameColor = matched ? widget.p.success : widget.p.accent;
    return IgnorePointer(
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              width: 236,
              height: 236,
              decoration: BoxDecoration(
                color: matched
                    ? widget.p.success.withValues(alpha: 0.16)
                    : Colors.black.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(22),
                border: Border.all(color: frameColor, width: 2.2),
                boxShadow: [
                  BoxShadow(
                    color: frameColor.withValues(alpha: 0.25),
                    blurRadius: 24,
                  ),
                ],
              ),
              child: matched
                  ? _buildMatchedOverlayContent(l)
                  : AnimatedBuilder(
                      animation: _laserCtrl,
                      builder: (ctx, _) => Align(
                        alignment: Alignment(0, -0.78 + 1.56 * _laserCtrl.value),
                        child: Container(
                          margin: const EdgeInsets.symmetric(horizontal: 18),
                          height: 2,
                          decoration: BoxDecoration(
                            color: widget.p.accent,
                            borderRadius: BorderRadius.circular(99),
                            boxShadow: [
                              BoxShadow(
                                color: widget.p.accent.withValues(alpha: 0.75),
                                blurRadius: 8,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
            ),
            if (_invalidHint.isNotEmpty) ...[
              const SizedBox(height: 14),
              _buildInvalidHintPill(),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildBottomFooter(AppL10n l) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            l.t(
              '对准电脑终端输出的二维码（或 agent-pocket qr --open 打开的高清卡片）',
              'Point at the QR code in your desktop terminal or agent-pocket qr --open card',
            ),
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 12.5, height: 1.4, color: Colors.white70),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _popping ? null : _pasteFromClipboard,
                  icon: const Icon(Icons.content_paste_rounded, size: 16),
                  label: Text(l.t('粘贴剪贴板', 'Paste Code')),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    side: BorderSide(color: Colors.white.withValues(alpha: 0.22)),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton.icon(
                  onPressed: _popping ? null : _closeManually,
                  icon: const Icon(Icons.keyboard_rounded, size: 16),
                  label: Text(l.t('手动输入配对码', 'Enter Manually')),
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.white.withValues(alpha: 0.14),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = widget.ctrl.l10n;
    final stageOverride = debugQrCameraStageOverride;
    return SafeArea(
      child: Column(
        children: [
          _buildTopBar(l),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(18),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (stageOverride != null)
                      stageOverride(_handleRawValue)
                    else
                      MobileScanner(
                        controller: _scannerCtrl,
                        tapToFocus: true,
                        onDetect: _onDetect,
                        placeholderBuilder: (_) => const ColoredBox(
                          color: Color(0xFF12151E),
                          child: Center(
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white54,
                            ),
                          ),
                        ),
                        errorBuilder: (ctx, err) => _buildCameraError(err, l),
                      ),
                    _buildViewfinderOverlay(l),
                  ],
                ),
              ),
            ),
          ),
          _buildBottomFooter(l),
        ],
      ),
    );
  }
}
