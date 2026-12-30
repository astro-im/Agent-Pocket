part of '../../main.dart';

typedef _ToolStatusKind = ToolStatusKind;

enum ToolStatusKind {
  none,
  ready,
  working,
  needsYou,
  notRunning,
  needsSetup,
}

/// Brand-styled compact vector avatar for each IDE / agent runtime.
class _ToolAvatar extends StatelessWidget {
  final String toolId;
  final double size;
  final _PocketPalette p;
  final _ToolStatusKind status;
  final bool showStatusDot;
  final bool dimmed;
  final Color? ringColor;

  const _ToolAvatar({
    required this.toolId,
    required this.size,
    required this.p,
    this.status = _ToolStatusKind.none,
    this.showStatusDot = false,
    this.dimmed = false,
    this.ringColor,
  });

  String? _assetPath() {
    switch (toolId) {
      case 'antigravity':
        return 'assets/tools/antigravity.png';
      case 'dsh':
        return 'assets/tools/dsh.png';
      case 'codex':
        return 'assets/tools/codex.png';
      case 'workbuddy':
        return 'assets/tools/workbuddy.png';
      case 'qwen':
        return 'assets/tools/qwen.png';
      case 'opencode':
        return 'assets/tools/opencode.png';
      default:
        return null;
    }
  }

  List<Color> _bgGradient() {
    switch (toolId) {
      case 'antigravity':
      case 'dsh':
      case 'codex':
      case 'workbuddy':
      case 'qwen':
        return const [Color(0xFFFFFFFF), Color(0xFFF3F5F9)];
      case 'cursor': // Grok Build
      case 'opencode':
        return p.isDark
            ? const [Color(0xFF1E222B), Color(0xFF0B0D12)]
            : const [Color(0xFF232733), Color(0xFF10131A)];
      case 'all':
        return p.isDark
            ? const [Color(0xFF2A3244), Color(0xFF1B202C)]
            : const [Color(0xFF334155), Color(0xFF1E293B)];
      case 'pocket':
        return const [Color(0xFF0284C7), Color(0xFF2563EB)];
      default:
        return [p.accent, p.violet];
    }
  }

  Color? _statusColor() {
    switch (status) {
      case _ToolStatusKind.needsYou:
        return p.warning;
      case _ToolStatusKind.working:
        return p.accent;
      case _ToolStatusKind.ready:
        return p.success;
      case _ToolStatusKind.notRunning:
        return p.text3;
      case _ToolStatusKind.needsSetup:
        return p.warning;
      case _ToolStatusKind.none:
        return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final radius = size * 0.26;
    final grad = _bgGradient();
    final asset = _assetPath();
    final statusCol = _statusColor();
    final dotSize = math.max(7.5, size * 0.28);

    Widget inner;
    if (asset != null) {
      // Scale slightly for macOS .icns padding on DSH / WorkBuddy / Qwen so the squircle fills cleanly
      final scale = (toolId == 'dsh' || toolId == 'workbuddy' || toolId == 'qwen')
          ? 1.22
          : (toolId == 'antigravity' ? 1.12 : 1.04);
      inner = Transform.scale(
        scale: scale,
        child: Image.asset(
          asset,
          width: size,
          height: size,
          fit: BoxFit.contain,
          filterQuality: FilterQuality.medium,
        ),
      );
    } else {
      inner = CustomPaint(
        painter: _ToolGlyphPainter(toolId: toolId),
      );
    }

    Widget tile = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: grad,
        ),
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(
          color: ringColor ??
              (asset != null
                  ? (p.isDark ? Colors.white.withValues(alpha: 0.14) : Colors.black.withValues(alpha: 0.10))
                  : (toolId == 'cursor'
                      ? Colors.white.withValues(alpha: p.isDark ? 0.20 : 0.14)
                      : Colors.white.withValues(alpha: 0.14))),
          width: ringColor != null ? 1.5 : 0.8,
        ),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(math.max(0, radius - 0.8)),
        child: inner,
      ),
    );

    if (dimmed) {
      tile = Opacity(opacity: 0.56, child: tile);
    }

    if (!showStatusDot || statusCol == null) {
      return tile;
    }

    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          tile,
          Positioned(
            right: -1.5,
            bottom: -1.5,
            child: Container(
              width: dotSize,
              height: dotSize,
              decoration: BoxDecoration(
                color: statusCol,
                shape: BoxShape.circle,
                border: Border.all(color: p.surface, width: 1.6),
                boxShadow: status == _ToolStatusKind.working || status == _ToolStatusKind.needsYou
                    ? [
                        BoxShadow(
                          color: statusCol.withValues(alpha: 0.45),
                          blurRadius: 4,
                        ),
                      ]
                    : null,
              ),
              child: status == _ToolStatusKind.working && dotSize >= 9
                  ? Center(
                      child: Container(
                        width: dotSize * 0.34,
                        height: dotSize * 0.34,
                        decoration: const BoxDecoration(
                          color: Colors.white,
                          shape: BoxShape.circle,
                        ),
                      ),
                    )
                  : null,
            ),
          ),
        ],
      ),
    );
  }
}

class _ToolGlyphPainter extends CustomPainter {
  final String toolId;
  const _ToolGlyphPainter({required this.toolId});

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final cx = w / 2;
    final cy = h / 2;

    switch (toolId) {
      case 'antigravity':
        // Antigravity: sleek ascending dual-wing A + orbital arc
        final stroke = Paint()
          ..color = Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.max(1.6, w * 0.105)
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round;

        final path = Path()
          ..moveTo(w * 0.24, h * 0.75)
          ..lineTo(cx, h * 0.22)
          ..lineTo(w * 0.76, h * 0.75);
        canvas.drawPath(path, stroke);

        final arcPaint = Paint()
          ..color = const Color(0xFF93C5FD)
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.max(1.3, w * 0.085)
          ..strokeCap = StrokeCap.round;
        final arcPath = Path()
          ..moveTo(w * 0.31, h * 0.59)
          ..quadraticBezierTo(cx, h * 0.47, w * 0.69, h * 0.59);
        canvas.drawPath(arcPath, arcPaint);
        break;

      case 'dsh':
        // DSH: crisp terminal prompt `>_`
        final prompt = Paint()
          ..color = Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.max(1.6, w * 0.105)
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round;
        final chevron = Path()
          ..moveTo(w * 0.24, h * 0.34)
          ..lineTo(w * 0.46, cy)
          ..lineTo(w * 0.24, h * 0.66);
        canvas.drawPath(chevron, prompt);

        final bar = Paint()
          ..color = const Color(0xFFE9D5FF)
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.max(1.6, w * 0.105)
          ..strokeCap = StrokeCap.round;
        canvas.drawLine(Offset(w * 0.52, h * 0.65), Offset(w * 0.76, h * 0.65), bar);
        break;

      case 'codex':
        // GPT Codex / OpenAI: geometric 6-petal interwoven knot
        final knot = Paint()
          ..color = Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.max(1.25, w * 0.075)
          ..strokeCap = StrokeCap.round;
        final r = w * 0.165;
        final orbit = w * 0.145;
        for (int i = 0; i < 6; i++) {
          final a = i * math.pi / 3;
          final px = cx + orbit * math.cos(a);
          final py = cy + orbit * math.sin(a);
          canvas.drawCircle(Offset(px, py), r, knot);
        }
        break;

      case 'cursor':
        // Grok Build: iconic diagonal slash piercing an open orbital ring
        final ring = Paint()
          ..color = Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.max(1.6, w * 0.10)
          ..strokeCap = StrokeCap.round;
        final ringRect = Rect.fromCircle(center: Offset(cx, cy), radius: w * 0.25);
        canvas.drawArc(ringRect, -math.pi * 0.12, math.pi * 1.62, false, ring);

        final slash = Paint()
          ..color = Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.max(1.75, w * 0.11)
          ..strokeCap = StrokeCap.round;
        canvas.drawLine(Offset(w * 0.23, h * 0.77), Offset(w * 0.79, h * 0.21), slash);
        break;

      case 'all':
        // 2x2 rounded grid representing all IDEs
        final dot = Paint()
          ..color = Colors.white.withValues(alpha: 0.92)
          ..style = PaintingStyle.fill;
        final cell = w * 0.21;
        final gap = w * 0.08;
        final start = cx - cell - gap / 2;
        final r = Radius.circular(cell * 0.34);
        for (int row = 0; row < 2; row++) {
          for (int col = 0; col < 2; col++) {
            final rect = Rect.fromLTWH(
              start + col * (cell + gap),
              start + row * (cell + gap),
              cell,
              cell,
            );
            canvas.drawRRect(RRect.fromRectAndRadius(rect, r), dot);
          }
        }
        break;

      default:
        // Managed thread / fallback node
        final p = Paint()
          ..color = Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.max(1.5, w * 0.095)
          ..strokeCap = StrokeCap.round;
        canvas.drawCircle(Offset(cx, cy), w * 0.24, p);
        break;
    }
  }

  @override
  bool shouldRepaint(covariant _ToolGlyphPainter oldDelegate) => oldDelegate.toolId != toolId;
}

class _BrandLogoMark extends StatelessWidget {
  final double size;
  final _PocketPalette p;
  final bool glow;

  const _BrandLogoMark({
    required this.size,
    required this.p,
    this.glow = false,
  });

  @override
  Widget build(BuildContext context) {
    final radius = size * 0.24;
    final iconBox = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        boxShadow: [
          BoxShadow(
            color: (p.isDark ? Colors.black : p.accent).withValues(alpha: p.isDark ? 0.45 : 0.18),
            blurRadius: size * 0.34,
            offset: Offset(0, size * 0.14),
          ),
        ],
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(radius),
            child: Image.asset(
              'assets/brand/logo.png',
              width: size,
              height: size,
              fit: BoxFit.cover,
              filterQuality: FilterQuality.medium,
            ),
          ),
          IgnorePointer(
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(radius),
                border: Border.all(
                  color: Colors.white.withValues(alpha: p.isDark ? 0.16 : 0.12),
                  width: 1,
                ),
              ),
            ),
          ),
        ],
      ),
    );

    if (!glow) return iconBox;

    return SizedBox(
      width: size * 1.9,
      height: size * 1.55,
      child: Stack(
        alignment: Alignment.center,
        children: [
          // Subtle tri-tone ambient halo echoing the logo's emerald / violet / indigo bubbles
          Positioned(
            left: size * 0.08,
            top: size * 0.06,
            child: Container(
              width: size * 0.95,
              height: size * 0.95,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  colors: [
                    p.success.withValues(alpha: p.isDark ? 0.18 : 0.14),
                    Colors.transparent,
                  ],
                ),
              ),
            ),
          ),
          Positioned(
            right: size * 0.06,
            top: size * 0.12,
            child: Container(
              width: size * 1.0,
              height: size * 1.0,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  colors: [
                    p.violet.withValues(alpha: p.isDark ? 0.22 : 0.15),
                    Colors.transparent,
                  ],
                ),
              ),
            ),
          ),
          Positioned(
            bottom: 0,
            child: Container(
              width: size * 1.15,
              height: size * 0.9,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  colors: [
                    p.accent.withValues(alpha: p.isDark ? 0.22 : 0.14),
                    Colors.transparent,
                  ],
                ),
              ),
            ),
          ),
          iconBox,
        ],
      ),
    );
  }
}

class _BrandPrimaryButton extends StatelessWidget {
  final VoidCallback? onPressed;
  final Widget child;
  final _PocketPalette p;

  const _BrandPrimaryButton({
    required this.onPressed,
    required this.child,
    required this.p,
  });

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    const radius = 12.0;
    return AnimatedOpacity(
      duration: const Duration(milliseconds: 140),
      opacity: enabled ? 1.0 : 0.48,
      child: Container(
        height: 48,
        decoration: BoxDecoration(
          gradient: p.brandGradient,
          borderRadius: BorderRadius.circular(radius),
          border: Border.all(color: Colors.white.withValues(alpha: 0.20), width: 1),
          boxShadow: enabled
              ? [
                  BoxShadow(
                    color: p.accent.withValues(alpha: p.isDark ? 0.30 : 0.24),
                    blurRadius: 14,
                    offset: const Offset(0, 5),
                  ),
                ]
              : null,
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(radius),
            onTap: onPressed,
            child: Center(
              child: DefaultTextStyle(
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
                child: IconTheme(
                  data: const IconThemeData(color: Colors.white, size: 18),
                  child: child,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _LanguageSwitchPill extends StatelessWidget {
  final PocketController ctrl;
  final _PocketPalette p;
  const _LanguageSwitchPill({required this.ctrl, required this.p});

  @override
  Widget build(BuildContext context) {
    final l = ctrl.l10n;
    return PopupMenuButton<AppLocaleMode>(
      tooltip: l.t('切换语言', 'Switch language'),
      color: p.sheetBg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: p.border),
      ),
      onSelected: (mode) => ctrl.setLocaleMode(mode),
      itemBuilder: (_) => AppLocaleMode.values.map((m) {
        final selected = ctrl.localeMode == m;
        return PopupMenuItem<AppLocaleMode>(
          value: m,
          child: Row(
            children: [
              Expanded(
                child: Text(
                  l.modeDisplayName(m),
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                    color: selected ? p.accent : p.text,
                  ),
                ),
              ),
              if (selected) Icon(Icons.check_rounded, size: 16, color: p.accent),
            ],
          ),
        );
      }).toList(),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: p.surface,
          borderRadius: BorderRadius.circular(99),
          border: Border.all(color: p.border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.language_rounded, size: 15, color: p.accent),
            const SizedBox(width: 5),
            Text(
              l.modeShortLabel,
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: p.text2),
            ),
            const SizedBox(width: 2),
            Icon(Icons.keyboard_arrow_down_rounded, size: 14, color: p.text3),
          ],
        ),
      ),
    );
  }
}

String _toolDisplayName(String toolId, [AppL10n? l]) {
  switch (toolId) {
    case 'antigravity':
      return 'Antigravity';
    case 'dsh':
      return 'DSH';
    case 'codex':
      return 'GPT Codex';
    case 'cursor':
      return 'Grok Build';
    case 'workbuddy':
      return 'WorkBuddy';
    case 'qwen':
      return l?.t('千问', 'QwenWork') ?? '千问';
    case 'opencode':
      return 'OpenCode';
    case 'pocket':
      return l?.t('托管线程', 'Managed Thread') ?? '托管线程';
    default:
      return toolId;
  }
}

