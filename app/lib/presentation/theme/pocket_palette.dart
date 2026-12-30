part of '../../main.dart';

typedef _PocketPalette = PocketPalette;

class PocketPalette {
  final Color bg;
  final Color sidebarBg;
  final Color surface;
  final Color surface2;
  final Color codeBg;
  final Color sheetBg;
  final Color border;
  final Color text;
  final Color text2;
  final Color text3;
  final Color accent;
  final Color accentSoft;
  final Color violet;
  final Color violetSoft;
  final Color brandGradStart;
  final Color brandGradEnd;
  final Color success;
  final Color successSoft;
  final Color warning;
  final Color warningSoft;
  final Color danger;
  final bool isDark;

  const PocketPalette({
    required this.bg,
    required this.sidebarBg,
    required this.surface,
    required this.surface2,
    required this.codeBg,
    required this.sheetBg,
    required this.border,
    required this.text,
    required this.text2,
    required this.text3,
    required this.accent,
    required this.accentSoft,
    required this.violet,
    required this.violetSoft,
    required this.brandGradStart,
    required this.brandGradEnd,
    required this.success,
    required this.successSoft,
    required this.warning,
    required this.warningSoft,
    required this.danger,
    required this.isDark,
  });

  static const dark = PocketPalette(
    bg: Color(0xFF10131A),
    sidebarBg: Color(0xFF141821),
    surface: Color(0xFF171B24),
    surface2: Color(0xFF212633),
    codeBg: Color(0xFF131720),
    sheetBg: Color(0xFF161A23),
    border: Color(0x17FFFFFF),
    text: Color(0xFFECF0F8),
    text2: Color(0xFF9AA3B5),
    text3: Color(0xFF6B7489),
    accent: Color(0xFF5D80F5),
    accentSoft: Color(0x265D80F5),
    violet: Color(0xFF947EFF),
    violetSoft: Color(0x24947EFF),
    brandGradStart: Color(0xFF6E92FA),
    brandGradEnd: Color(0xFF4765DD),
    success: Color(0xFF3EC486),
    successSoft: Color(0x223EC486),
    warning: Color(0xFFE5A446),
    warningSoft: Color(0x24E5A446),
    danger: Color(0xFFE56671),
    isDark: true,
  );

  static const light = PocketPalette(
    bg: Color(0xFFF4F6FA),
    sidebarBg: Color(0xFFECEFF6),
    surface: Color(0xFFFFFFFF),
    surface2: Color(0xFFECEFF6),
    codeBg: Color(0xFFF0F2F8),
    sheetBg: Color(0xFFFFFFFF),
    border: Color(0x141A2030),
    text: Color(0xFF161B26),
    text2: Color(0xFF566074),
    text3: Color(0xFF8892A6),
    accent: Color(0xFF4969E6),
    accentSoft: Color(0x1C4969E6),
    violet: Color(0xFF7358E8),
    violetSoft: Color(0x1A7358E8),
    brandGradStart: Color(0xFF6386F7),
    brandGradEnd: Color(0xFF4360DB),
    success: Color(0xFF239B62),
    successSoft: Color(0x1A239B62),
    warning: Color(0xFFC27B16),
    warningSoft: Color(0x1FC27B16),
    danger: Color(0xFFD1414E),
    isDark: false,
  );

  LinearGradient get brandGradient => LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [brandGradStart, brandGradEnd],
      );

  static PocketPalette of(bool isDark) => isDark ? dark : light;
}

bool _isPadLayout(BuildContext context) => MediaQuery.sizeOf(context).width >= 768;

void _dismissKeyboard() {
  FocusManager.instance.primaryFocus?.unfocus();
  unawaited(
    SystemChannels.textInput
        .invokeMethod<void>('TextInput.hide')
        .catchError((_) {}),
  );
}

Future<T?> _showAdaptiveSheet<T>({
  required BuildContext context,
  required _PocketPalette p,
  required WidgetBuilder builder,
  double maxDialogWidth = 540,
  double maxDialogHeightFactor = 0.84,
  bool isScrollControlled = true,
}) {
  _dismissKeyboard();
  if (_isPadLayout(context)) {
    return showDialog<T>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: p.isDark ? 0.62 : 0.36),
      builder: (ctx) {
        final size = MediaQuery.sizeOf(ctx);
        return Dialog(
          backgroundColor: p.sheetBg,
          surfaceTintColor: Colors.transparent,
          elevation: 24,
          insetPadding: const EdgeInsets.symmetric(horizontal: 32, vertical: 28),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: BorderSide(color: p.border),
          ),
          clipBehavior: Clip.antiAlias,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: maxDialogWidth,
              maxHeight: size.height * maxDialogHeightFactor,
            ),
            child: builder(ctx),
          ),
        );
      },
    );
  }
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: isScrollControlled,
    backgroundColor: p.sheetBg,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: builder,
  );
}

class _ThemeTogglePill extends StatelessWidget {
  final PocketController ctrl;
  final _PocketPalette p;
  const _ThemeTogglePill({required this.ctrl, required this.p});

  @override
  Widget build(BuildContext context) {
    final l = ctrl.l10n;
    return Tooltip(
      message: ctrl.isDarkMode ? l.t('切换浅色模式', 'Switch to light') : l.t('切换深色模式', 'Switch to dark'),
      child: InkWell(
        borderRadius: BorderRadius.circular(99),
        onTap: () => ctrl.toggleTheme(),
        child: Container(
          width: 32,
          height: 32,
          decoration: BoxDecoration(
            color: p.surface,
            shape: BoxShape.circle,
            border: Border.all(color: p.border),
          ),
          child: Icon(
            ctrl.isDarkMode ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
            size: 16,
            color: p.text2,
          ),
        ),
      ),
    );
  }
}

