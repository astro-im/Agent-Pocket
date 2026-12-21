import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;

import 'src/app_l10n.dart';
import 'src/pocket_controller.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const AgentPocketApp());
}

const String _kInstallCliUnix =
    'curl -fsSL https://github.com/astro-im/Agent-Pocket/releases/latest/download/install.sh | bash -s -- --up';
const String _kInstallCliWindows =
    'irm https://github.com/astro-im/Agent-Pocket/releases/latest/download/install.ps1 | iex';
const String _kInstallAgentPrompt =
    '请阅读 https://github.com/astro-im/Agent-Pocket 的 README，按其中的 AI 安装指引帮我安装并启动 connector，并把配对码发给我';

class _PocketPalette {
  final Color bg;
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

  const _PocketPalette({
    required this.bg,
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

  static const dark = _PocketPalette(
    bg: Color(0xFF10131A),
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

  static const light = _PocketPalette(
    bg: Color(0xFFF4F6FA),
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

  static _PocketPalette of(bool isDark) => isDark ? dark : light;
}

Color _toolAccentColor(String toolId, _PocketPalette p) {
  switch (toolId) {
    case 'antigravity':
      return p.accent;
    case 'dsh':
      return p.violet;
    case 'codex':
      return p.success;
    case 'cursor':
      return p.isDark ? const Color(0xFF5EB8FF) : const Color(0xFF2580D8);
    default:
      return p.accent;
  }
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
      return 'Cursor';
    case 'pocket':
      return l?.t('托管线程', 'Managed Thread') ?? '托管线程';
    default:
      return toolId;
  }
}

class AgentPocketApp extends StatefulWidget {
  const AgentPocketApp({super.key});

  @override
  State<AgentPocketApp> createState() => _AgentPocketAppState();
}

class _AgentPocketAppState extends State<AgentPocketApp> {
  final PocketController _ctrl = PocketController();

  @override
  void initState() {
    super.initState();
    _ctrl.bootstrap();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  ThemeData _buildTheme(_PocketPalette p) {
    return ThemeData(
      brightness: p.isDark ? Brightness.dark : Brightness.light,
      scaffoldBackgroundColor: p.bg,
      colorScheme: (p.isDark ? const ColorScheme.dark() : const ColorScheme.light()).copyWith(
        primary: p.accent,
        surface: p.surface,
        onSurface: p.text,
        error: p.danger,
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: p.bg,
        foregroundColor: p.text,
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
      ),
      dividerColor: p.border,
      useMaterial3: true,
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (context, _) {
        final p = _PocketPalette.of(_ctrl.isDarkMode);
        final l = _ctrl.l10n;
        Widget home;
        if (_ctrl.initializing) {
          home = Scaffold(
            backgroundColor: p.bg,
            body: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _BrandLogoMark(size: 72, p: p, glow: true),
                  const SizedBox(height: 10),
                  Text(
                    l.appName,
                    style: TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.3,
                      color: p.text,
                    ),
                  ),
                  const SizedBox(height: 16),
                  SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2, color: p.accent),
                  ),
                ],
              ),
            ),
          );
        } else if (!_ctrl.isSignedIn) {
          home = _AuthPage(ctrl: _ctrl, p: p);
        } else if (!_ctrl.isPaired) {
          home = _ConnectPage(ctrl: _ctrl, p: p);
        } else {
          home = _HomeShell(ctrl: _ctrl, p: p);
        }
        return MaterialApp(
          title: l.appName,
          debugShowCheckedModeBanner: false,
          theme: _buildTheme(p),
          home: home,
        );
      },
    );
  }
}

/* ------------------------------------------------------------------ *
 * AUTH: Sign In / Register (Shared Astro IM Account for Multi-Device)
 * ------------------------------------------------------------------ */

class _AuthPage extends StatefulWidget {
  final PocketController ctrl;
  final _PocketPalette p;
  const _AuthPage({required this.ctrl, required this.p});

  @override
  State<_AuthPage> createState() => _AuthPageState();
}

class _AuthPageState extends State<_AuthPage> {
  final _accCtrl = TextEditingController();
  final _pwdCtrl = TextEditingController();
  bool _isRegister = false;

  @override
  void dispose() {
    _accCtrl.dispose();
    _pwdCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.ctrl;
    final p = widget.p;
    final l = c.l10n;
    return Scaffold(
      body: SafeArea(
        child: Stack(
          children: [
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(24, 52, 24, 24),
                  children: [
                    Center(
                      child: _BrandLogoMark(size: 76, p: p, glow: true),
                    ),
                    const SizedBox(height: 8),
                    Center(
                      child: Text(
                        l.appName,
                        style: TextStyle(
                          fontSize: 25,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.4,
                          color: p.text,
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Center(
                      child: Text(
                        l.t(
                          '把电脑上的 AI 助手装进兜里 · iPhone / iPad 多端同步',
                          'Your desktop AI agents in your pocket · iPhone & iPad sync',
                        ),
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 13, color: p.text2),
                      ),
                    ),
                    const SizedBox(height: 24),
                    Container(
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        color: p.surface,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: p.border),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: GestureDetector(
                              onTap: () => setState(() => _isRegister = false),
                              child: Container(
                                padding: const EdgeInsets.symmetric(vertical: 9),
                                decoration: BoxDecoration(
                                  color: !_isRegister ? p.surface2 : Colors.transparent,
                                  borderRadius: BorderRadius.circular(9),
                                ),
                                child: Center(
                                  child: Text(
                                    l.t('登录', 'Sign In'),
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: !_isRegister ? FontWeight.w600 : FontWeight.w400,
                                      color: !_isRegister ? p.text : p.text3,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          Expanded(
                            child: GestureDetector(
                              onTap: () => setState(() => _isRegister = true),
                              child: Container(
                                padding: const EdgeInsets.symmetric(vertical: 9),
                                decoration: BoxDecoration(
                                  color: _isRegister ? p.surface2 : Colors.transparent,
                                  borderRadius: BorderRadius.circular(9),
                                ),
                                child: Center(
                                  child: Text(
                                    l.t('注册新账号', 'Create Account'),
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: _isRegister ? FontWeight.w600 : FontWeight.w400,
                                      color: _isRegister ? p.text : p.text3,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    TextField(
                      controller: _accCtrl,
                      autocorrect: false,
                      style: TextStyle(color: p.text, fontSize: 14.5),
                      decoration: InputDecoration(
                        labelText: l.t('账号（用户名或邮箱）', 'Account (username or email)'),
                        labelStyle: TextStyle(color: p.text2, fontSize: 13),
                        filled: true,
                        fillColor: p.surface,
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
                    const SizedBox(height: 12),
                    TextField(
                      controller: _pwdCtrl,
                      obscureText: true,
                      style: TextStyle(color: p.text, fontSize: 14.5),
                      decoration: InputDecoration(
                        labelText: l.t('密码', 'Password'),
                        labelStyle: TextStyle(color: p.text2, fontSize: 13),
                        filled: true,
                        fillColor: p.surface,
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
                    if (c.authError.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Text(c.authError, style: TextStyle(fontSize: 12.5, color: p.danger)),
                    ],
                    const SizedBox(height: 16),
                    _BrandPrimaryButton(
                      p: p,
                      onPressed: (!c.sdkInitialized || c.busy)
                          ? null
                          : () {
                              if (_isRegister) {
                                c.registerWithAccount(_accCtrl.text, _pwdCtrl.text);
                              } else {
                                c.signInWithAccount(_accCtrl.text, _pwdCtrl.text);
                              }
                            },
                      child: Text(
                        c.busy
                            ? l.t('连接中...', 'Connecting...')
                            : (_isRegister
                                ? l.t('注册并登录', 'Sign Up & Sign In')
                                : l.t('登录', 'Sign In')),
                      ),
                    ),
                    const SizedBox(height: 18),
                    Center(
                      child: Text(
                        (!c.sdkInitialized && c.statusBanner.isNotEmpty)
                            ? c.statusBanner
                            : (c.sdkVersion.isNotEmpty
                                ? l.t(
                                    'Astro IM 中转通道 · im_net_sdk ${c.sdkVersion}',
                                    'Astro IM Relay · im_net_sdk ${c.sdkVersion}',
                                  )
                                : c.statusBanner),
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: !c.sdkInitialized ? p.warning : p.text3,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Positioned(
              top: 10,
              right: 16,
              child: _LanguageSwitchPill(ctrl: c, p: p),
            ),
          ],
        ),
      ),
    );
  }
}

/* ------------------------------------------------------------------ *
 * HOME-01: Empty Computer Onboarding (1:1 Demo emptyComputer)
 * ------------------------------------------------------------------ */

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

  @override
  void dispose() {
    _codeCtrl.dispose();
    super.dispose();
  }

  void _copy(String text, String label) {
    Clipboard.setData(ClipboardData(text: text));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        content: Text('已复制$label'),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.ctrl;
    final p = widget.p;
    final l = c.l10n;
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 16,
        title: Text(
          l.t('会话', 'Sessions'),
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600, color: p.text),
        ),
        actions: [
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
                            onTap: () => _copy(_kInstallAgentPrompt, l.t('一句话安装指令', 'install prompt')),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                              decoration: BoxDecoration(
                                color: p.surface2,
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(color: p.border),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.copy_rounded, size: 13, color: p.text2),
                                  const SizedBox(width: 4),
                                  Text(l.t('复制', 'Copy'), style: TextStyle(fontSize: 11.5, color: p.text)),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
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
                      InkWell(
                        onTap: () => setState(() => _showCliFallback = !_showCliFallback),
                        borderRadius: BorderRadius.circular(6),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Row(
                            children: [
                              Text(
                                l.t('或者在电脑终端运行单行命令', 'Or run a one-line command in terminal'),
                                style: TextStyle(fontSize: 12, color: p.text3),
                              ),
                              const Spacer(),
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
                      _StepRow(num: '2', text: l.t('等待它返回设备配对码', 'Wait for the device pairing code'), p: p),
                      const SizedBox(height: 6),
                      _StepRow(num: '3', text: l.t('粘贴到下方完成连接', 'Paste below to finish pairing'), p: p),
                    ],
                  ),
                ),
                const SizedBox(height: 12),

                // Pairing code input
                TextField(
                  controller: _codeCtrl,
                  textCapitalization: TextCapitalization.characters,
                  style: TextStyle(color: p.text, fontFamily: 'Menlo', fontSize: 14.5),
                  decoration: InputDecoration(
                    hintText: l.t('输入配对码，例如 WU2XSR4A-R4BG5N', 'Pairing code, e.g. WU2XSR4A-R4BG5N'),
                    hintStyle: TextStyle(color: p.text3, fontSize: 13),
                    filled: true,
                    fillColor: p.surface,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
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
                  Container(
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
                  ),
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

class _HomeShell extends StatefulWidget {
  final PocketController ctrl;
  final _PocketPalette p;
  const _HomeShell({required this.ctrl, required this.p});

  @override
  State<_HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<_HomeShell> {
  int _tab = 0;
  StreamSubscription<PocketNotice>? _noticeSub;
  OverlayEntry? _noticeOverlay;
  Timer? _noticeTimer;

  @override
  void initState() {
    super.initState();
    _noticeSub = widget.ctrl.notices.listen(_onNotice);
  }

  @override
  void dispose() {
    _dismissNotice();
    _noticeSub?.cancel();
    super.dispose();
  }

  void _dismissNotice() {
    _noticeTimer?.cancel();
    _noticeTimer = null;
    _noticeOverlay?.remove();
    _noticeOverlay = null;
  }

  void _onNotice(PocketNotice n) {
    if (!mounted || !widget.ctrl.notifyBannerEnabled) return;
    _dismissNotice();
    final overlay = Overlay.maybeOf(context);
    if (overlay == null) return;
    final p = _PocketPalette.of(widget.ctrl.isDarkMode);

    _noticeOverlay = OverlayEntry(
      builder: (ctx) => _TopNoticeBanner(
        notice: n,
        p: p,
        onDismiss: _dismissNotice,
        onOpen: () {
          _dismissNotice();
          widget.ctrl.openSession(n.session);
          if (!mounted) return;
          final isWide = MediaQuery.of(context).size.width >= 768;
          if (!isWide) {
            Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => _SessionDetailPage(ctrl: widget.ctrl)),
            );
          }
        },
      ),
    );
    overlay.insert(_noticeOverlay!);
    _noticeTimer = Timer(const Duration(seconds: 4), _dismissNotice);
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.ctrl;
    final p = widget.p;
    final l = c.l10n;
    final isWide = MediaQuery.of(context).size.width >= 768;

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 16,
        title: Row(
          children: [
            _BrandLogoMark(size: 26, p: p),
            const SizedBox(width: 9),
            Text(
              _tab == 0 ? l.t('会话', 'Sessions') : l.t('设置', 'Settings'),
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, letterSpacing: -0.3, color: p.text),
            ),
            if (_tab == 0) ...[
              const SizedBox(width: 10),
              Flexible(
                child: GestureDetector(
                  onTap: () => _openMachineFilterSheet(context, c, p),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: p.surface,
                      borderRadius: BorderRadius.circular(99),
                      border: Border.all(
                        color: c.selectedMachineFilter != 'all' && c.machines.length > 1
                            ? p.accent.withValues(alpha: 0.55)
                            : p.border,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(
                            color: c.syncing ? p.warning : p.success,
                            shape: BoxShape.circle,
                            boxShadow: [
                              BoxShadow(
                                color: (c.syncing ? p.warning : p.success).withValues(alpha: 0.45),
                                blurRadius: 5,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            c.machineFilterLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12, color: p.text2),
                          ),
                        ),
                        const SizedBox(width: 2),
                        Icon(Icons.keyboard_arrow_down_rounded, size: 15, color: p.text3),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              InkWell(
                borderRadius: BorderRadius.circular(99),
                onTap: c.syncing ? null : () => c.syncVisibleMachines(),
                child: Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                    color: p.surface,
                    shape: BoxShape.circle,
                    border: Border.all(color: p.border),
                  ),
                  child: Center(
                    child: c.syncing
                        ? SizedBox(
                            width: 12,
                            height: 12,
                            child: CircularProgressIndicator(strokeWidth: 1.8, color: p.accent),
                          )
                        : Icon(Icons.refresh_rounded, size: 15, color: p.text2),
                  ),
                ),
              ),
            ],
          ],
        ),
        actions: [
          if (_tab == 0)
            Padding(
              padding: const EdgeInsets.only(right: 14),
              child: InkWell(
                borderRadius: BorderRadius.circular(11),
                onTap: () => _openNewSessionSheet(context, c, p, isWide: isWide),
                child: Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    gradient: p.brandGradient,
                    borderRadius: BorderRadius.circular(11),
                    border: Border.all(color: Colors.white.withValues(alpha: 0.22), width: 1),
                    boxShadow: [
                      BoxShadow(
                        color: p.accent.withValues(alpha: p.isDark ? 0.34 : 0.24),
                        blurRadius: 10,
                        offset: const Offset(0, 3),
                      ),
                    ],
                  ),
                  child: const Icon(Icons.add_rounded, size: 20, color: Colors.white),
                ),
              ),
            ),
        ],
      ),
      body: _tab == 1
          ? _SettingsTab(ctrl: c, p: p)
          : (isWide
              ? Row(
                  children: [
                    SizedBox(
                      width: 340,
                      child: Container(
                        decoration: BoxDecoration(
                          border: Border(right: BorderSide(color: p.border)),
                        ),
                        child: _SessionsTab(ctrl: c, p: p, isWide: true),
                      ),
                    ),
                    Expanded(
                      child: c.activeSession == null
                          ? Center(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  _BrandLogoMark(size: 60, p: p, glow: true),
                                  const SizedBox(height: 8),
                                  Text(
                                    l.appName,
                                    style: TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w600,
                                      color: p.text,
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    l.t('在左侧选择一个会话，或点右上角 + 新建', 'Select a session on the left, or tap + to start one'),
                                    style: TextStyle(fontSize: 13.5, color: p.text3),
                                  ),
                                ],
                              ),
                            )
                          : _SessionDetailBody(ctrl: c, embedded: true),
                    ),
                  ],
                )
              : _SessionsTab(ctrl: c, p: p, isWide: false)),
      bottomNavigationBar: Container(
        decoration: BoxDecoration(
          color: p.surface,
          border: Border(top: BorderSide(color: p.border)),
        ),
        child: SafeArea(
          top: false,
          child: SizedBox(
            height: 58,
            child: Row(
              children: [
                _BottomTabButton(
                  icon: _tab == 0 ? Icons.chat_bubble_rounded : Icons.chat_bubble_outline_rounded,
                  label: l.t('会话', 'Sessions'),
                  selected: _tab == 0,
                  badgeCount: c.totalUnread,
                  p: p,
                  onTap: () => setState(() => _tab = 0),
                ),
                _BottomTabButton(
                  icon: _tab == 1 ? Icons.tune_rounded : Icons.tune_outlined,
                  label: l.t('设置', 'Settings'),
                  selected: _tab == 1,
                  badgeCount: c.anyMachineUpdateAvailable ? 1 : 0,
                  p: p,
                  onTap: () => setState(() => _tab = 1),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _openMachineFilterSheet(BuildContext context, PocketController c, _PocketPalette p) {
    showModalBottomSheet(
      context: context,
      backgroundColor: p.sheetBg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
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
              const SizedBox(height: 12),
              Row(
                children: [
                  Text(c.l10n.t('按电脑筛选', 'Filter by Computer'), style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: p.text)),
                  const Spacer(),
                  TextButton.icon(
                    onPressed: () {
                      Navigator.pop(ctx);
                      _showAddMachineDialog(context, c, p);
                    },
                    icon: Icon(Icons.add_rounded, size: 16, color: p.accent),
                    label: Text(c.l10n.t('添加电脑', 'Add Computer'), style: TextStyle(fontSize: 13, color: p.accent)),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 10),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                tileColor: c.selectedMachineFilter == 'all' ? p.accentSoft : Colors.transparent,
                leading: Icon(
                  Icons.devices_rounded,
                  size: 20,
                  color: c.selectedMachineFilter == 'all' ? p.accent : p.text2,
                ),
                title: Text(
                  c.l10n.t('全部电脑（${c.machines.length}）', 'All Computers (${c.machines.length})'),
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: c.selectedMachineFilter == 'all' ? FontWeight.w600 : FontWeight.w400,
                    color: c.selectedMachineFilter == 'all' ? p.accent : p.text,
                  ),
                ),
                trailing: c.selectedMachineFilter == 'all'
                    ? Icon(Icons.check_rounded, size: 18, color: p.accent)
                    : null,
                onTap: () {
                  Navigator.pop(ctx);
                  c.setMachineFilter('all');
                },
              ),
              for (final m in c.machines) ...[
                const SizedBox(height: 4),
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 10),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  tileColor: c.selectedMachineFilter == m.nodeUid ? p.accentSoft : Colors.transparent,
                  leading: Icon(
                    Icons.laptop_mac_rounded,
                    size: 20,
                    color: c.selectedMachineFilter == m.nodeUid ? p.accent : p.text2,
                  ),
                  title: Text(
                    m.hostName,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: c.selectedMachineFilter == m.nodeUid ? FontWeight.w600 : FontWeight.w400,
                      color: c.selectedMachineFilter == m.nodeUid ? p.accent : p.text,
                    ),
                  ),
                  subtitle: Text(
                    '端点 ${m.nodeUid}',
                    style: TextStyle(fontSize: 11.5, color: p.text3),
                  ),
                  trailing: c.selectedMachineFilter == m.nodeUid
                      ? Icon(Icons.check_rounded, size: 18, color: p.accent)
                      : Container(
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(
                            color: m.online ? p.success : p.text3,
                            shape: BoxShape.circle,
                          ),
                        ),
                  onTap: () {
                    Navigator.pop(ctx);
                    c.setMachineFilter(m.nodeUid);
                  },
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  void _openNewSessionSheet(
    BuildContext context,
    PocketController c,
    _PocketPalette p, {
    required bool isWide,
  }) {
    String selectedMachineUid = c.pairedNodeUid ?? (c.machines.isNotEmpty ? c.machines.first.nodeUid : '');
    String selectedTool = c.tools.any((t) => t.id == 'antigravity' && t.state == 'ready')
        ? 'antigravity'
        : (c.tools.any((t) => t.id == 'dsh' && t.state == 'ready') ? 'dsh' : 'codex');

    final initialProjects = c.projectsForTool(selectedTool);
    String selectedProjectId = initialProjects.isNotEmpty ? initialProjects.first.id : '';
    final cwdCtrl = TextEditingController(
      text: initialProjects.isNotEmpty
          ? initialProjects.first.path
          : '/Users/dylan/workspace/promotion',
    );
    bool useNewDir = initialProjects.isEmpty;
    final promptCtrl = TextEditingController();

    Future<void> pickWorkspace(
      BuildContext sheetCtx,
      List<ProjectItem> projects,
      void Function(void Function()) setSheet,
    ) async {
      final picked = await _showWorkspacePickerSheet(
        sheetCtx,
        projects: projects,
        currentProjectId: selectedProjectId,
        toolName: _toolDisplayName(selectedTool),
        p: p,
      );
      if (picked != null) {
        setSheet(() {
          useNewDir = false;
          selectedProjectId = picked.id;
          cwdCtrl.text = picked.path;
        });
      }
    }

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: p.sheetBg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) {
          final toolProjects = c.projectsForTool(selectedTool);
          return Padding(
            padding: EdgeInsets.fromLTRB(
              20,
              14,
              20,
              MediaQuery.of(ctx).viewInsets.bottom + 24,
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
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
                  Text(c.l10n.t('新建会话', 'New Session'), style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: p.text)),
                  const SizedBox(height: 14),

                  // 1. 选择电脑 (Machine selector matching Demo)
                  Text(
                    c.l10n.t('1. 选择电脑（${c.machines.length}）', '1. Select Computer (${c.machines.length})'),
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: p.text2),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      ...c.machines.map((m) {
                        final selected = selectedMachineUid == m.nodeUid;
                        return GestureDetector(
                          onTap: () {
                            setSheet(() => selectedMachineUid = m.nodeUid);
                            if (m.nodeUid != c.pairedNodeUid) {
                              c.selectMachine(m.nodeUid);
                            }
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
                            decoration: BoxDecoration(
                              color: selected ? p.accentSoft : p.surface2,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: selected ? p.accent : p.border),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.laptop_mac_rounded,
                                  size: 14,
                                  color: selected ? p.accent : p.text2,
                                ),
                                const SizedBox(width: 6),
                                Container(
                                  width: 6,
                                  height: 6,
                                  decoration: BoxDecoration(
                                    color: m.online ? p.success : p.text3,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  m.hostName,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                                    color: selected ? p.accent : p.text,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      }),
                      GestureDetector(
                        onTap: () {
                          Navigator.pop(ctx);
                          _showAddMachineDialog(context, c, p);
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                          decoration: BoxDecoration(
                            color: p.surface,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: p.border),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.add_rounded, size: 14, color: p.text2),
                              const SizedBox(width: 4),
                              Text('添加电脑', style: TextStyle(fontSize: 12.5, color: p.text2)),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),

                  // 2. 选择工具
                  Text(c.l10n.t('2. 选择工具', '2. Select Tool'), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: p.text2)),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: ['antigravity', 'dsh', 'codex', 'cursor'].map((id) {
                      final match = c.tools.where((t) => t.id == id);
                      final ready = match.isNotEmpty && match.first.state == 'ready';
                      final selected = selectedTool == id;
                      return GestureDetector(
                        onTap: () {
                          setSheet(() {
                            selectedTool = id;
                            final nextProjects = c.projectsForTool(id);
                            if (nextProjects.isNotEmpty) {
                              useNewDir = false;
                              selectedProjectId = nextProjects.first.id;
                              cwdCtrl.text = nextProjects.first.path;
                            } else {
                              useNewDir = true;
                              selectedProjectId = '';
                            }
                          });
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                          decoration: BoxDecoration(
                            color: selected ? p.accentSoft : p.surface2,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: selected ? p.accent : p.border),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 6,
                                height: 6,
                                decoration: BoxDecoration(
                                  color: ready ? p.success : p.warning,
                                  shape: BoxShape.circle,
                                ),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                _toolDisplayName(id),
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                                  color: selected ? p.accent : p.text,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                  if (c.tools.any((t) => t.id == selectedTool && t.state != 'ready')) ...[
                    const SizedBox(height: 10),
                    _ToolSetupCard(
                      tool: c.tools.firstWhere((t) => t.id == selectedTool),
                      p: p,
                      compact: true,
                    ),
                  ],
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Text(
                        c.l10n.t('3. 工区与工作目录', '3. Workspace & Directory'),
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: p.text2),
                      ),
                      const Spacer(),
                      Container(
                        padding: const EdgeInsets.all(2),
                        decoration: BoxDecoration(
                          color: p.surface2,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: p.border),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            GestureDetector(
                              onTap: toolProjects.isEmpty
                                  ? null
                                  : () => setSheet(() {
                                        useNewDir = false;
                                        if (selectedProjectId.isEmpty && toolProjects.isNotEmpty) {
                                          selectedProjectId = toolProjects.first.id;
                                          cwdCtrl.text = toolProjects.first.path;
                                        }
                                      }),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                                decoration: BoxDecoration(
                                  color: !useNewDir ? p.surface : Colors.transparent,
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  '复用工区 (${toolProjects.length})',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: !useNewDir ? FontWeight.w600 : FontWeight.w400,
                                    color: !useNewDir
                                        ? p.text
                                        : (toolProjects.isEmpty ? p.text3 : p.text2),
                                  ),
                                ),
                              ),
                            ),
                            GestureDetector(
                              onTap: () => setSheet(() {
                                useNewDir = true;
                                selectedProjectId = '';
                              }),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                                decoration: BoxDecoration(
                                  color: useNewDir ? p.surface : Colors.transparent,
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  '新建目录',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: useNewDir ? FontWeight.w600 : FontWeight.w400,
                                    color: useNewDir ? p.text : p.text2,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  if (!useNewDir && toolProjects.isNotEmpty) ...[
                    Builder(builder: (_) {
                      final cur = toolProjects.firstWhere(
                        (e) => e.id == selectedProjectId,
                        orElse: () => toolProjects.first,
                      );
                      return InkWell(
                        borderRadius: BorderRadius.circular(11),
                        onTap: () => pickWorkspace(ctx, toolProjects, setSheet),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                          decoration: BoxDecoration(
                            color: p.surface2,
                            borderRadius: BorderRadius.circular(11),
                            border: Border.all(color: p.border),
                          ),
                          child: Row(
                            children: [
                              Icon(Icons.folder_outlined, size: 18, color: p.accent),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      cur.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w600,
                                        color: p.text,
                                      ),
                                    ),
                                    if (cur.path.isNotEmpty) ...[
                                      const SizedBox(height: 2),
                                      Text(
                                        cur.path,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          fontFamily: 'Menlo',
                                          color: p.text3,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text('切换', style: TextStyle(fontSize: 12, color: p.accent)),
                              Icon(Icons.chevron_right_rounded, size: 18, color: p.accent),
                            ],
                          ),
                        ),
                      );
                    }),
                  ] else ...[
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: cwdCtrl,
                            style: TextStyle(fontSize: 12.5, fontFamily: 'Menlo', color: p.text),
                            decoration: InputDecoration(
                              labelText: '工作目录路径（支持 Mac / Windows）',
                              hintText: '/Users/... 或 C:\\Users\\...',
                              labelStyle: TextStyle(color: p.text2, fontSize: 12),
                              hintStyle: TextStyle(color: p.text3, fontSize: 12),
                              filled: true,
                              fillColor: p.surface2,
                              isDense: true,
                              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(10),
                                borderSide: BorderSide(color: p.border),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(10),
                                borderSide: BorderSide(color: p.accent),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        SizedBox(
                          height: 44,
                          child: OutlinedButton.icon(
                            onPressed: () async {
                              final pickedPath = await _showRemoteDirectoryPicker(
                                ctx,
                                ctrl: c,
                                machineUid: selectedMachineUid,
                                initialPath: cwdCtrl.text.trim(),
                                p: p,
                              );
                              if (pickedPath != null && pickedPath.isNotEmpty) {
                                setSheet(() {
                                  cwdCtrl.text = pickedPath;
                                });
                              }
                            },
                            style: OutlinedButton.styleFrom(
                              foregroundColor: p.accent,
                              side: BorderSide(color: p.accent.withValues(alpha: 0.5)),
                              padding: const EdgeInsets.symmetric(horizontal: 11),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                            ),
                            icon: const Icon(Icons.folder_open_rounded, size: 16),
                            label: const Text('浏览', style: TextStyle(fontSize: 12.5)),
                          ),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 12),
                  TextField(
                    controller: promptCtrl,
                    maxLines: 3,
                    minLines: 2,
                    style: TextStyle(fontSize: 14, color: p.text),
                    decoration: InputDecoration(
                      labelText: c.l10n.t('首条任务', 'First Prompt'),
                      hintText: c.l10n.t('例如：帮我看一下当前分支改动并总结', 'e.g. Review my current branch changes and summarize'),
                      labelStyle: TextStyle(color: p.text2, fontSize: 13),
                      hintStyle: TextStyle(color: p.text3, fontSize: 13),
                      filled: true,
                      fillColor: p.surface2,
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: BorderSide(color: p.border),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: BorderSide(color: p.accent),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  _BrandPrimaryButton(
                    p: p,
                    onPressed: () async {
                      if (promptCtrl.text.trim().isEmpty) return;
                      Navigator.pop(ctx);
                      final sess = await c.createSession(
                        toolId: selectedTool,
                        projectId: selectedProjectId,
                        cwd: cwdCtrl.text.trim(),
                        prompt: promptCtrl.text.trim(),
                        machineUid: selectedMachineUid,
                      );
                      if (sess != null && context.mounted && !isWide) {
                        Navigator.push(
                          context,
                          MaterialPageRoute(builder: (_) => _SessionDetailPage(ctrl: c)),
                        );
                      }
                    },
                    child: Text(c.l10n.t('开始会话', 'Start Session')),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

Future<ProjectItem?> _showWorkspacePickerSheet(
  BuildContext context, {
  required List<ProjectItem> projects,
  required String currentProjectId,
  required String toolName,
  required _PocketPalette p,
}) {
  final searchCtrl = TextEditingController();
  return showModalBottomSheet<ProjectItem>(
    context: context,
    isScrollControlled: true,
    backgroundColor: p.sheetBg,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setPicker) {
        final q = searchCtrl.text.trim().toLowerCase();
        final list = q.isEmpty
            ? projects
            : projects
                .where((item) =>
                    item.name.toLowerCase().contains(q) ||
                    item.path.toLowerCase().contains(q))
                .toList();
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.62,
          minChildSize: 0.4,
          maxChildSize: 0.88,
          builder: (_, scrollCtrl) => Padding(
            padding: EdgeInsets.fromLTRB(
              16,
              12,
              16,
              MediaQuery.of(ctx).viewInsets.bottom + 16,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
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
                const SizedBox(height: 12),
                Text(
                  '选择 $toolName 已有工区（${projects.length}）',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: p.text),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: searchCtrl,
                  onChanged: (_) => setPicker(() {}),
                  style: TextStyle(fontSize: 13.5, color: p.text),
                  decoration: InputDecoration(
                    prefixIcon: Icon(Icons.search_rounded, size: 18, color: p.text3),
                    hintText: '搜索工区名或路径…',
                    hintStyle: TextStyle(fontSize: 13, color: p.text3),
                    isDense: true,
                    filled: true,
                    fillColor: p.surface2,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: BorderSide(color: p.border),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: BorderSide(color: p.accent),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Expanded(
                  child: list.isEmpty
                      ? Center(
                          child: Text(
                            '没有匹配的工区',
                            style: TextStyle(fontSize: 13, color: p.text3),
                          ),
                        )
                      : ListView.separated(
                          controller: scrollCtrl,
                          itemCount: list.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 6),
                          itemBuilder: (_, i) {
                            final item = list[i];
                            final sel = item.id == currentProjectId;
                            return ListTile(
                              dense: true,
                              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
                              tileColor: sel ? p.accentSoft : p.surface,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                                side: BorderSide(color: sel ? p.accent : p.border),
                              ),
                              leading: Icon(
                                Icons.folder_outlined,
                                size: 18,
                                color: sel ? p.accent : p.text2,
                              ),
                              title: Text(
                                item.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: sel ? FontWeight.w600 : FontWeight.w500,
                                  color: sel ? p.accent : p.text,
                                ),
                              ),
                              subtitle: item.path.isNotEmpty
                                  ? Text(
                                      item.path,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontFamily: 'Menlo',
                                        color: p.text3,
                                      ),
                                    )
                                  : null,
                              trailing: sel
                                  ? Icon(Icons.check_rounded, size: 18, color: p.accent)
                                  : null,
                              onTap: () => Navigator.pop(ctx, item),
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
}

Future<String?> _showRemoteDirectoryPicker(
  BuildContext context, {
  required PocketController ctrl,
  required String machineUid,
  required String initialPath,
  required _PocketPalette p,
}) {
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    backgroundColor: p.sheetBg,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (ctx) => _RemoteDirBrowserSheet(
      ctrl: ctrl,
      machineUid: machineUid,
      initialPath: initialPath,
      p: p,
    ),
  );
}

class _RemoteDirBrowserSheet extends StatefulWidget {
  final PocketController ctrl;
  final String machineUid;
  final String initialPath;
  final _PocketPalette p;

  const _RemoteDirBrowserSheet({
    required this.ctrl,
    required this.machineUid,
    required this.initialPath,
    required this.p,
  });

  @override
  State<_RemoteDirBrowserSheet> createState() => _RemoteDirBrowserSheetState();
}

class _RemoteDirBrowserSheetState extends State<_RemoteDirBrowserSheet> {
  RemoteDirListing? _listing;
  bool _loading = true;
  String _error = '';

  @override
  void initState() {
    super.initState();
    _load(widget.initialPath);
  }

  Future<void> _load(String path, {bool createDir = false}) async {
    setState(() {
      _loading = true;
      _error = '';
    });
    try {
      final res = await widget.ctrl.listRemoteDir(
        path: path,
        machineUid: widget.machineUid,
        createDir: createDir,
      );
      if (!mounted) return;
      setState(() {
        _listing = res;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '读取电脑目录失败（请确认电脑已重启最新版 agent-pocket up）：$e';
        _loading = false;
      });
    }
  }

  Future<void> _promptNewFolder() async {
    final cur = _listing;
    if (cur == null || cur.path.isEmpty || cur.path == '__roots__') return;
    final p = widget.p;
    final nameCtrl = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: p.sheetBg,
        title: Text('在此新建文件夹', style: TextStyle(color: p.text, fontSize: 16)),
        content: TextField(
          controller: nameCtrl,
          autofocus: true,
          style: TextStyle(color: p.text),
          decoration: InputDecoration(
            hintText: '输入文件夹名称，如 my-app',
            hintStyle: TextStyle(color: p.text3),
            filled: true,
            fillColor: p.surface2,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, nameCtrl.text.trim()),
            style: FilledButton.styleFrom(backgroundColor: p.accent),
            child: const Text('创建'),
          ),
        ],
      ),
    );
    if (name != null && name.isNotEmpty) {
      final sep = cur.sep.isEmpty ? '/' : cur.sep;
      final joined = cur.path.endsWith(sep) ? '${cur.path}$name' : '${cur.path}$sep$name';
      await _load(joined, createDir: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.p;
    final cur = _listing;
    final osLabel = cur == null
        ? '电脑目录'
        : (cur.os == 'windows' ? 'Windows 目录' : (cur.os == 'macos' ? 'Mac 目录' : 'Linux 目录'));
    final canSelect = cur != null && cur.path.isNotEmpty && cur.path != '__roots__';

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.72,
      minChildSize: 0.45,
      maxChildSize: 0.92,
      builder: (_, scrollCtrl) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(color: p.border, borderRadius: BorderRadius.circular(99)),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Text('浏览$osLabel', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: p.text)),
                const Spacer(),
                if (cur != null && cur.home.isNotEmpty)
                  TextButton(
                    onPressed: _loading ? null : () => _load(cur.home),
                    child: Text('主目录', style: TextStyle(fontSize: 12.5, color: p.text2)),
                  ),
                if (canSelect)
                  TextButton.icon(
                    onPressed: _loading ? null : _promptNewFolder,
                    icon: Icon(Icons.create_new_folder_outlined, size: 15, color: p.accent),
                    label: Text('新建文件夹', style: TextStyle(fontSize: 12.5, color: p.accent)),
                  ),
              ],
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: p.codeBg,
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: p.border),
              ),
              child: Row(
                children: [
                  if (cur != null && cur.parent.isNotEmpty) ...[
                    GestureDetector(
                      onTap: _loading ? null : () => _load(cur.parent),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                        decoration: BoxDecoration(
                          color: p.surface2,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.arrow_upward_rounded, size: 13, color: p.text),
                            const SizedBox(width: 2),
                            Text('上级', style: TextStyle(fontSize: 11, color: p.text)),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  Expanded(
                    child: Text(
                      cur == null
                          ? '正在读取…'
                          : (cur.path == '__roots__' ? '选择磁盘' : cur.path),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, fontFamily: 'Menlo', color: p.text2),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Expanded(
              child: _loading
                  ? Center(child: CircularProgressIndicator(color: p.accent))
                  : _error.isNotEmpty
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                _error,
                                textAlign: TextAlign.center,
                                style: TextStyle(fontSize: 12.5, color: p.danger),
                              ),
                              const SizedBox(height: 10),
                              OutlinedButton(
                                onPressed: () => _load(widget.initialPath),
                                child: const Text('重试'),
                              ),
                            ],
                          ),
                        )
                      : (cur == null || cur.dirs.isEmpty)
                          ? Center(
                              child: Text(
                                '此目录下暂无子文件夹，可直接选中当前目录或新建文件夹',
                                style: TextStyle(fontSize: 12.5, color: p.text3),
                              ),
                            )
                          : ListView.separated(
                              controller: scrollCtrl,
                              itemCount: cur.dirs.length,
                              separatorBuilder: (_, __) => const SizedBox(height: 5),
                              itemBuilder: (_, i) {
                                final d = cur.dirs[i];
                                return ListTile(
                                  dense: true,
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 0),
                                  tileColor: p.surface,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(10),
                                    side: BorderSide(color: p.border),
                                  ),
                                  leading: Icon(
                                    cur.path == '__roots__'
                                        ? Icons.storage_rounded
                                        : Icons.folder_rounded,
                                    size: 19,
                                    color: p.accent,
                                  ),
                                  title: Text(
                                    d.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontSize: 13.5, color: p.text),
                                  ),
                                  trailing: Icon(Icons.chevron_right_rounded, size: 18, color: p.text3),
                                  onTap: () => _load(d.path),
                                );
                              },
                            ),
            ),
            const SizedBox(height: 10),
            FilledButton(
              onPressed: canSelect ? () => Navigator.pop(context, cur.path) : null,
              style: FilledButton.styleFrom(
                backgroundColor: p.accent,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 13),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              child: const Text('选择当前目录', style: TextStyle(fontWeight: FontWeight.w600)),
            ),
          ],
        ),
      ),
    );
  }
}

class _BottomTabButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool selected;
  final int badgeCount;
  final _PocketPalette p;
  final VoidCallback onTap;

  const _BottomTabButton({
    required this.icon,
    required this.label,
    required this.selected,
    this.badgeCount = 0,
    required this.p,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final color = selected ? p.accent : p.text3;
    return Expanded(
      child: InkWell(
        onTap: onTap,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                  decoration: BoxDecoration(
                    color: selected ? p.accentSoft : Colors.transparent,
                    borderRadius: BorderRadius.circular(99),
                  ),
                  child: Icon(icon, size: 21, color: color),
                ),
                if (badgeCount > 0)
                  Positioned(
                    right: 6,
                    top: -2,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                      decoration: BoxDecoration(
                        color: p.danger,
                        borderRadius: BorderRadius.circular(99),
                      ),
                      child: Text(
                        badgeCount > 99 ? '99+' : '$badgeCount',
                        style: const TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 2),
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/* ------------------------------------------------------------------ *
 * HOME-02 Sessions Tab: SyncBar + Filter Pills + 3 Demo Sections
 * ------------------------------------------------------------------ */

class _SessionsTab extends StatefulWidget {
  final PocketController ctrl;
  final _PocketPalette p;
  final bool isWide;
  const _SessionsTab({required this.ctrl, required this.p, required this.isWide});

  @override
  State<_SessionsTab> createState() => _SessionsTabState();
}

class _SessionsTabState extends State<_SessionsTab> {
  String _selectedTool = 'all';

  void _open(BuildContext context, PocketSession s) {
    widget.ctrl.openSession(s);
    if (!widget.isWide) {
      Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => _SessionDetailPage(ctrl: widget.ctrl)),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = widget.ctrl;
    final p = widget.p;
    final l = ctrl.l10n;
    final machineSessions = ctrl.sessionsForSelectedMachine;
    final filtered = _selectedTool == 'all'
        ? machineSessions
        : machineSessions.where((s) => s.toolId == _selectedTool).toList();

    final needList = filtered.where((s) => s.hasUnansweredQuestion).toList();
    final runningList = filtered.where((s) => !s.hasUnansweredQuestion && s.running).toList();
    final recentList = filtered.where((s) => !s.hasUnansweredQuestion && !s.running).toList();

    return Column(
      children: [
        // Tool filter pills
        SizedBox(
          height: 44,
          child: ListView(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            scrollDirection: Axis.horizontal,
            children: [
              _FilterPill(
                label: l.t('全部', 'All'),
                count: machineSessions.length,
                selected: _selectedTool == 'all',
                p: p,
                onTap: () => setState(() => _selectedTool = 'all'),
              ),
              ...ctrl.tools.map((t) {
                final ok = t.state == 'ready';
                final count = machineSessions.where((s) => s.toolId == t.id).length;
                return Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: _FilterPill(
                    label: _toolDisplayName(t.id),
                    count: count > 0 ? count : t.sessionCount,
                    dotColor: ok ? p.success : p.warning,
                    selected: _selectedTool == t.id,
                    p: p,
                    onTap: () => setState(() => _selectedTool = t.id),
                  ),
                );
              }),
            ],
          ),
        ),

        // Inline setup guidance banner when the selected tool is amber (needs_setup)
        if (_selectedTool != 'all' &&
            ctrl.tools.any((t) => t.id == _selectedTool && t.state != 'ready'))
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
            child: _ToolSetupCard(
              tool: ctrl.tools.firstWhere((t) => t.id == _selectedTool),
              p: p,
              onRecheck: () => ctrl.syncNode(),
            ),
          ),

        Expanded(
          child: RefreshIndicator(
            color: p.accent,
            onRefresh: () => ctrl.syncNode(),
            child: filtered.isEmpty
                ? ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    children: [
                      const SizedBox(height: 76),
                      Center(child: _BrandLogoMark(size: 56, p: p, glow: true)),
                      const SizedBox(height: 8),
                      Center(
                        child: Text(
                          ctrl.syncing
                              ? l.t('正在同步电脑上的会话列表…', 'Syncing sessions from computer…')
                              : l.t('还没有会话', 'No Sessions Yet'),
                          style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: p.text),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Center(
                        child: Text(
                          l.t('点右上角 + 开一个新会话，或下拉刷新同步电脑记录', 'Tap + to start a session, or pull down to sync'),
                          style: TextStyle(fontSize: 13, color: p.text3),
                        ),
                      ),
                    ],
                  )
                : ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                    children: [
                      // Section 1: 需要你
                      if (needList.isNotEmpty) ...[
                        _SectionHead(title: l.t('需要你', 'Needs You'), count: needList.length, p: p),
                        const SizedBox(height: 8),
                        for (final s in needList) ...[
                          _NeedCard(
                            session: s,
                            p: p,
                            onTap: () => _open(context, s),
                          ),
                          const SizedBox(height: 8),
                        ],
                        const SizedBox(height: 10),
                      ],

                      // Section 2: 进行中
                      if (runningList.isNotEmpty) ...[
                        _SectionHead(title: l.t('进行中', 'Running'), count: runningList.length, p: p),
                        const SizedBox(height: 8),
                        for (final s in runningList) ...[
                          _SessionCard(
                            session: s,
                            selected: widget.isWide && ctrl.activeSession?.localId == s.localId,
                            p: p,
                            onTap: () => _open(context, s),
                            onRename: () => _showRenameSessionDialog(context, ctrl, s, p),
                            onDelete: () => _showDeleteSessionDialog(context, ctrl, s, p),
                          ),
                          const SizedBox(height: 8),
                        ],
                        const SizedBox(height: 10),
                      ],

                      // Section 3: 最近
                      if (recentList.isNotEmpty) ...[
                        _SectionHead(title: l.t('最近', 'Recent'), count: recentList.length, p: p),
                        const SizedBox(height: 8),
                        for (final s in recentList) ...[
                          _SessionCard(
                            session: s,
                            selected: widget.isWide && ctrl.activeSession?.localId == s.localId,
                            p: p,
                            onTap: () => _open(context, s),
                            onRename: () => _showRenameSessionDialog(context, ctrl, s, p),
                            onDelete: () => _showDeleteSessionDialog(context, ctrl, s, p),
                          ),
                          const SizedBox(height: 8),
                        ],
                      ],
                    ],
                  ),
          ),
        ),
      ],
    );
  }
}

class _SectionHead extends StatelessWidget {
  final String title;
  final int count;
  final _PocketPalette p;
  const _SectionHead({required this.title, required this.count, required this.p});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Text(
          title,
          style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: p.text2),
        ),
        const SizedBox(width: 6),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
          decoration: BoxDecoration(
            color: p.surface2,
            borderRadius: BorderRadius.circular(99),
          ),
          child: Text('$count', style: TextStyle(fontSize: 11, color: p.text3)),
        ),
      ],
    );
  }
}

class _NeedCard extends StatelessWidget {
  final PocketSession session;
  final _PocketPalette p;
  final VoidCallback onTap;
  const _NeedCard({required this.session, required this.p, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final s = session;
    return Material(
      color: p.surface,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: p.warning.withValues(alpha: 0.55)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.warning_amber_rounded, size: 18, color: p.warning),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      s.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: p.text),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(
                      color: p.warningSoft,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      '待处理',
                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: p.warning),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  if (s.projectName.isNotEmpty) ...[
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                      decoration: BoxDecoration(
                        color: p.surface2,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(s.projectName, style: TextStyle(fontSize: 11, color: p.text2)),
                    ),
                    const SizedBox(width: 6),
                  ],
                  Expanded(
                    child: Text(
                      s.lastPreview.isNotEmpty ? s.lastPreview : '等待你的选择确认',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12.5, color: p.text2),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: onTap,
                    style: FilledButton.styleFrom(
                      backgroundColor: p.warning,
                      foregroundColor: Colors.black87,
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 0),
                      minimumSize: const Size(0, 30),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                    child: const Text('处理', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FilterPill extends StatelessWidget {
  final String label;
  final int count;
  final Color? dotColor;
  final bool selected;
  final _PocketPalette p;
  final VoidCallback onTap;

  const _FilterPill({
    required this.label,
    required this.count,
    this.dotColor,
    required this.selected,
    required this.p,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
        decoration: BoxDecoration(
          color: selected ? p.accentSoft : p.surface,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: selected ? p.accent : p.border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (dotColor != null) ...[
              Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(color: dotColor, shape: BoxShape.circle),
              ),
              const SizedBox(width: 6),
            ],
            Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                color: selected ? p.accent : p.text,
              ),
            ),
            if (count > 0) ...[
              const SizedBox(width: 5),
              Text(
                '$count',
                style: TextStyle(fontSize: 11.5, color: selected ? p.accent : p.text3),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _SessionCard extends StatefulWidget {
  final PocketSession session;
  final bool selected;
  final _PocketPalette p;
  final VoidCallback onTap;
  final VoidCallback onRename;
  final VoidCallback onDelete;

  const _SessionCard({
    required this.session,
    this.selected = false,
    required this.p,
    required this.onTap,
    required this.onRename,
    required this.onDelete,
  });

  @override
  State<_SessionCard> createState() => _SessionCardState();
}

class _SessionCardState extends State<_SessionCard> {
  static const double _kActionsWidth = 136;
  double _dragOffset = 0;

  void _closeSwipe() {
    if (_dragOffset != 0) setState(() => _dragOffset = 0);
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.session;
    final p = widget.p;
    final proj = s.projectName.isNotEmpty
        ? s.projectName
        : (s.cwd.isNotEmpty ? s.cwd.split(RegExp(r'[/\\]')).where((e) => e.isNotEmpty).last : '');

    final toolColor = _toolAccentColor(s.toolId, p);
    final cardContent = Material(
      color: widget.selected ? p.accentSoft : p.surface,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () {
          if (_dragOffset < 0) {
            _closeSwipe();
          } else {
            widget.onTap();
          }
        },
        onLongPress: () => _showSessionActionSheet(context, s, p, widget.onRename, widget.onDelete),
        child: Container(
          padding: const EdgeInsets.fromLTRB(12, 11, 14, 11),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: widget.selected
                  ? p.accent
                  : (s.running
                      ? p.accent.withValues(alpha: 0.48)
                      : (s.unreadCount > 0 ? p.accent.withValues(alpha: 0.42) : p.border)),
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Mini-squircle session icon echoing the logo's layered bubbles
              Container(
                width: 32,
                height: 32,
                margin: const EdgeInsets.only(top: 1),
                decoration: BoxDecoration(
                  color: s.running
                      ? p.accentSoft
                      : toolColor.withValues(alpha: p.isDark ? 0.14 : 0.10),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: (s.running ? p.accent : toolColor)
                        .withValues(alpha: p.isDark ? 0.28 : 0.22),
                  ),
                ),
                child: Center(
                  child: s.running
                      ? SizedBox(
                          width: 13,
                          height: 13,
                          child: CircularProgressIndicator(strokeWidth: 2, color: p.accent),
                        )
                      : Icon(
                          s.unreadCount > 0
                              ? Icons.auto_awesome_rounded
                              : Icons.chevron_right_rounded,
                          size: s.unreadCount > 0 ? 15 : 18,
                          color: s.unreadCount > 0 ? p.accent : toolColor,
                        ),
                ),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      s.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: s.unreadCount > 0 ? FontWeight.w600 : FontWeight.w500,
                        color: p.text,
                      ),
                    ),
                    if (s.lastPreview.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        s.lastPreview,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, color: p.text2),
                      ),
                    ],
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                          decoration: BoxDecoration(
                            color: toolColor.withValues(alpha: p.isDark ? 0.15 : 0.10),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 5,
                                height: 5,
                                decoration: BoxDecoration(
                                  color: toolColor,
                                  shape: BoxShape.circle,
                                ),
                              ),
                              const SizedBox(width: 4),
                              Text(
                                _toolDisplayName(s.toolId),
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: toolColor,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (proj.isNotEmpty && proj != s.toolId) ...[
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              proj,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 11.5, color: p.text3),
                            ),
                          ),
                        ] else
                          const Spacer(),
                        if (s.updatedAt.isNotEmpty) ...[
                          const SizedBox(width: 8),
                          Text(s.updatedAt, style: TextStyle(fontSize: 11, color: p.text3)),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );

    return Stack(
      clipBehavior: Clip.none,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: Stack(
            children: [
              // Left-swipe revealed actions (重命名 / 删除)
              Positioned.fill(
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    GestureDetector(
                      onTap: () {
                        _closeSwipe();
                        widget.onRename();
                      },
                      child: Container(
                        width: _kActionsWidth / 2,
                        color: p.surface2,
                        alignment: Alignment.center,
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.edit_outlined, size: 17, color: p.text),
                            const SizedBox(height: 3),
                            Text('重命名', style: TextStyle(fontSize: 11, color: p.text)),
                          ],
                        ),
                      ),
                    ),
                    GestureDetector(
                      onTap: () {
                        _closeSwipe();
                        widget.onDelete();
                      },
                      child: Container(
                        width: _kActionsWidth / 2,
                        color: p.danger,
                        alignment: Alignment.center,
                        child: const Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.delete_outline_rounded, size: 17, color: Colors.white),
                            SizedBox(height: 3),
                            Text('删除', style: TextStyle(fontSize: 11, color: Colors.white, fontWeight: FontWeight.w600)),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              GestureDetector(
                onHorizontalDragUpdate: (d) {
                  setState(() {
                    _dragOffset = (_dragOffset + d.delta.dx).clamp(-_kActionsWidth, 0.0);
                  });
                },
                onHorizontalDragEnd: (d) {
                  final v = d.primaryVelocity ?? 0;
                  setState(() {
                    if (v < -220 || _dragOffset < -_kActionsWidth * 0.45) {
                      _dragOffset = -_kActionsWidth;
                    } else {
                      _dragOffset = 0;
                    }
                  });
                },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  curve: Curves.easeOut,
                  transform: Matrix4.translationValues(_dragOffset, 0, 0),
                  child: cardContent,
                ),
              ),
            ],
          ),
        ),
        // Unread badge pinned to top-right corner of the session card
        if (s.unreadCount > 0 && _dragOffset == 0)
          Positioned(
            top: -6,
            right: -4,
            child: Container(
              constraints: const BoxConstraints(minWidth: 20, minHeight: 20),
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: p.danger,
                borderRadius: BorderRadius.circular(99),
                border: Border.all(color: p.bg, width: 2),
              ),
              alignment: Alignment.center,
              child: Text(
                s.unreadCount > 99 ? '99+' : '${s.unreadCount}',
                style: const TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                  height: 1.1,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

void _showSessionActionSheet(
  BuildContext context,
  PocketSession s,
  _PocketPalette p,
  VoidCallback onRename,
  VoidCallback onDelete,
) {
  showModalBottomSheet(
    context: context,
    backgroundColor: p.sheetBg,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
    ),
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: Icon(Icons.edit_outlined, color: p.text),
            title: Text('重命名会话', style: TextStyle(color: p.text)),
            onTap: () {
              Navigator.pop(ctx);
              onRename();
            },
          ),
          ListTile(
            leading: Icon(Icons.delete_outline_rounded, color: p.danger),
            title: Text('删除会话', style: TextStyle(color: p.danger)),
            onTap: () {
              Navigator.pop(ctx);
              onDelete();
            },
          ),
        ],
      ),
    ),
  );
}

void _showRenameSessionDialog(
  BuildContext context,
  PocketController ctrl,
  PocketSession s,
  _PocketPalette p,
) {
  final tc = TextEditingController(text: s.title);
  showDialog(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: p.sheetBg,
      title: Text('重命名会话', style: TextStyle(color: p.text, fontSize: 16)),
      content: TextField(
        controller: tc,
        autofocus: true,
        style: TextStyle(color: p.text),
        decoration: InputDecoration(
          hintText: '输入新标题',
          hintStyle: TextStyle(color: p.text3),
          filled: true,
          fillColor: p.surface2,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
        FilledButton(
          onPressed: () {
            final t = tc.text.trim();
            if (t.isNotEmpty) ctrl.renameSession(s, t);
            Navigator.pop(ctx);
          },
          style: FilledButton.styleFrom(backgroundColor: p.accent),
          child: const Text('保存'),
        ),
      ],
    ),
  );
}

Future<bool> _showDeleteSessionDialog(
  BuildContext context,
  PocketController ctrl,
  PocketSession s,
  _PocketPalette p,
) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: p.sheetBg,
      title: Text('删除会话？', style: TextStyle(color: p.text, fontSize: 16)),
      content: Text(
        '将通过自定义消息同步删除「${s.title}」（Antigravity 直接删除，其余工具移入回收站）。',
        style: TextStyle(color: p.text2, fontSize: 13.5),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          style: FilledButton.styleFrom(backgroundColor: p.danger),
          child: const Text('确认删除'),
        ),
      ],
    ),
  );
  if (ok == true) {
    await ctrl.deleteSession(s);
    return true;
  }
  return false;
}

/* ------------------------------------------------------------------ *
 * SESSION-01: Immersive Detail Page + Reusable Body (for iPad Right Pane)
 * ------------------------------------------------------------------ */

class _SessionDetailPage extends StatelessWidget {
  final PocketController ctrl;
  const _SessionDetailPage({required this.ctrl});

  @override
  Widget build(BuildContext context) {
    return _SessionDetailBody(ctrl: ctrl, embedded: false);
  }
}

enum _VoiceHoldZone { send, cancel, edit }

class _SessionDetailBody extends StatefulWidget {
  final PocketController ctrl;
  final bool embedded;
  const _SessionDetailBody({required this.ctrl, required this.embedded});

  @override
  State<_SessionDetailBody> createState() => _SessionDetailBodyState();
}

class _SessionDetailBodyState extends State<_SessionDetailBody> {
  final _inputCtrl = TextEditingController();
  final _scrollCtrl = ScrollController();
  final stt.SpeechToText _speech = stt.SpeechToText();
  bool _commandMode = false;
  bool _voiceBarMode = false;
  bool _voiceListening = false;
  _VoiceHoldZone _voiceZone = _VoiceHoldZone.send;
  bool _speechReady = false;
  bool _speechUnavailable = false;
  String _voiceTranscript = '';
  double _voiceLevel = 0;
  String _lastSessionId = '';
  int _lastMsgCount = 0;
  int _lastTailLen = 0;

  @override
  void initState() {
    super.initState();
    widget.ctrl.isViewingDetail = true;
    _inputCtrl.addListener(_onInputChanged);
  }

  void _onInputChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _openExpandedEditor(BuildContext context, _PocketPalette p) async {
    final res = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: p.sheetBg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => Padding(
          padding: EdgeInsets.fromLTRB(
            18,
            12,
            18,
            MediaQuery.of(ctx).viewInsets.bottom + 18,
          ),
          child: SizedBox(
            height: MediaQuery.of(ctx).size.height * 0.52,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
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
                const SizedBox(height: 12),
                Row(
                  children: [
                    Text(
                      _commandMode ? '编辑命令' : '编辑消息',
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: p.text),
                    ),
                    const Spacer(),
                    Text(
                      '${_inputCtrl.text.length} 字',
                      style: TextStyle(fontSize: 12, color: p.text3),
                    ),
                    const SizedBox(width: 8),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      icon: Icon(Icons.close_fullscreen_rounded, size: 18, color: p.text2),
                      onPressed: () => Navigator.pop(ctx),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Expanded(
                  child: TextField(
                    controller: _inputCtrl,
                    autofocus: true,
                    maxLines: null,
                    expands: true,
                    textAlignVertical: TextAlignVertical.top,
                    onChanged: (_) => setSheet(() {}),
                    style: TextStyle(
                      fontSize: _commandMode ? 13.5 : 15,
                      height: 1.55,
                      fontFamily: _commandMode ? 'Menlo' : null,
                      color: p.text,
                    ),
                    decoration: InputDecoration(
                      hintText: _commandMode ? '输入要执行的单次命令…' : '在这里舒服地编写或修改较长任务…',
                      hintStyle: TextStyle(color: p.text3, fontSize: 14),
                      filled: true,
                      fillColor: _commandMode ? p.codeBg : p.surface2,
                      contentPadding: const EdgeInsets.all(14),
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
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    if (_inputCtrl.text.isNotEmpty)
                      TextButton(
                        onPressed: () {
                          _inputCtrl.clear();
                          setSheet(() {});
                        },
                        child: Text('清空', style: TextStyle(color: p.text3)),
                      ),
                    const Spacer(),
                    FilledButton.icon(
                      onPressed: _inputCtrl.text.trim().isEmpty
                          ? null
                          : () => Navigator.pop(ctx, 'send'),
                      style: FilledButton.styleFrom(
                        backgroundColor: p.accent,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                      icon: Icon(
                        _commandMode ? Icons.play_arrow_rounded : Icons.arrow_upward_rounded,
                        size: 17,
                      ),
                      label: Text(
                        _commandMode ? '运行命令' : '发送',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (res == 'send') {
      _submitInput();
    }
  }

  Future<void> _startVoiceHold() async {
    HapticFeedback.mediumImpact();
    setState(() {
      _voiceListening = true;
      _voiceZone = _VoiceHoldZone.send;
      _voiceTranscript = '';
      _voiceLevel = 0;
      _speechUnavailable = false;
    });
    if (!_speechReady) {
      try {
        _speechReady = await _speech.initialize(
          onError: (_) {},
        );
      } catch (_) {
        _speechReady = false;
      }
    }
    if (!mounted || !_voiceListening) return;
    if (!_speechReady) {
      // Keep overlay open on simulator so user can preview the full WeChat gesture & zones
      setState(() => _speechUnavailable = true);
      return;
    }
    try {
      await _speech.listen(
        listenOptions: stt.SpeechListenOptions(
          localeId: 'zh_CN',
          partialResults: true,
          cancelOnError: true,
          listenMode: stt.ListenMode.dictation,
        ),
        onSoundLevelChange: (level) {
          if (!mounted || !_voiceListening) return;
          setState(() => _voiceLevel = level.clamp(0.0, 10.0));
        },
        onResult: (res) {
          if (!mounted || !_voiceListening) return;
          setState(() => _voiceTranscript = res.recognizedWords);
        },
      );
    } catch (_) {
      if (!mounted) return;
      setState(() => _speechUnavailable = true);
    }
  }

  Offset? _voiceDownPos;

  void _updateVoicePointer(Offset globalPosition) {
    if (!_voiceListening) return;
    final box = context.findRenderObject() as RenderBox?;
    final width = box?.size.width ?? MediaQuery.of(context).size.width;
    final startY = _voiceDownPos?.dy ?? globalPosition.dy;
    final dy = globalPosition.dy - startY;

    _VoiceHoldZone nextZone = _VoiceHoldZone.send;
    if (dy < -44) {
      if (globalPosition.dx < width * 0.48) {
        nextZone = _VoiceHoldZone.cancel;
      } else {
        nextZone = _VoiceHoldZone.edit;
      }
    }
    if (nextZone != _voiceZone) {
      HapticFeedback.selectionClick();
      setState(() => _voiceZone = nextZone);
    }
  }

  void _updateVoiceDrag(LongPressMoveUpdateDetails details) {
    _voiceDownPos ??= details.globalPosition - details.offsetFromOrigin;
    _updateVoicePointer(details.globalPosition);
  }

  Future<void> _finishVoiceHold({bool forceCancel = false}) async {
    if (!_voiceListening) return;
    final zone = forceCancel ? _VoiceHoldZone.cancel : _voiceZone;
    if (_speechReady) {
      try {
        if (zone == _VoiceHoldZone.cancel) {
          await _speech.cancel();
        } else {
          await _speech.stop();
        }
      } catch (_) {}
      if (zone != _VoiceHoldZone.cancel) {
        await Future<void>.delayed(const Duration(milliseconds: 120));
      }
    }
    if (!mounted) return;
    final text = _voiceTranscript.trim();
    final p = _PocketPalette.of(widget.ctrl.isDarkMode);
    setState(() {
      _voiceListening = false;
      _voiceZone = _VoiceHoldZone.send;
      _voiceLevel = 0;
      _voiceTranscript = '';
    });

    if (zone == _VoiceHoldZone.cancel || text.isEmpty) {
      return;
    }
    if (zone == _VoiceHoldZone.send) {
      widget.ctrl.sendInActiveSession(text);
    } else if (zone == _VoiceHoldZone.edit) {
      final existing = _inputCtrl.text;
      _inputCtrl.text = existing.isEmpty ? text : '$existing $text';
      _inputCtrl.selection = TextSelection.collapsed(offset: _inputCtrl.text.length);
      setState(() => _voiceBarMode = false);
      await _openExpandedEditor(context, p);
    }
  }

  void _scrollToBottom({required bool immediate}) {
    void doScroll() {
      if (!mounted || !_scrollCtrl.hasClients) return;
      final max = _scrollCtrl.position.maxScrollExtent;
      if (max <= 0) return;
      if (immediate) {
        _scrollCtrl.jumpTo(max);
      } else {
        _scrollCtrl.animateTo(
          max,
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
        );
      }
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      doScroll();
      // Second pass after Markdown/code blocks finish layout
      Future<void>.delayed(const Duration(milliseconds: 90), doScroll);
    });
  }

  @override
  void dispose() {
    if (_voiceListening) {
      _speech.cancel();
    }
    _inputCtrl.removeListener(_onInputChanged);
    widget.ctrl.isViewingDetail = false;
    _inputCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  void _openCliDrawer(BuildContext context, _PocketPalette p, PocketSession s) {
    final presets = const [
      ('git status -sb', '查看工作区状态'),
      ('git diff --stat', '查看改动统计'),
      ('git log -n 5 --oneline', '最近 5 条提交'),
      ('pwd && ls -la', '查看当前目录'),
    ];

    showModalBottomSheet(
      context: context,
      backgroundColor: p.sheetBg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(color: p.border, borderRadius: BorderRadius.circular(99)),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Text('单次 CLI 命令', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: p.text)),
                  const Spacer(),
                  TextButton.icon(
                    onPressed: () {
                      Navigator.pop(ctx);
                      setState(() => _commandMode = !_commandMode);
                    },
                    icon: Icon(Icons.terminal_rounded, size: 15, color: p.accent),
                    label: Text(
                      _commandMode ? '切回对话模式' : '切到命令输入模式',
                      style: TextStyle(fontSize: 12.5, color: p.accent),
                    ),
                  ),
                ],
              ),
              Text(
                '工作目录：${s.cwd.isEmpty ? "默认目录" : s.cwd}',
                style: TextStyle(fontSize: 12, fontFamily: 'Menlo', color: p.text3),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 12),
              for (final item in presets) ...[
                Material(
                  color: p.surface2,
                  borderRadius: BorderRadius.circular(10),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: () {
                      Navigator.pop(ctx);
                      widget.ctrl.sendInActiveSession('/run ${item.$1}');
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      child: Row(
                        children: [
                          Icon(Icons.terminal_rounded, size: 15, color: p.accent),
                          const SizedBox(width: 9),
                          Expanded(
                            child: Text(
                              item.$1,
                              style: TextStyle(fontFamily: 'Menlo', fontSize: 13, color: p.text),
                            ),
                          ),
                          Text(item.$2, style: TextStyle(fontSize: 11.5, color: p.text3)),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 7),
              ],
            ],
          ),
        ),
      ),
    );
  }

  void _submitInput() {
    final t = _inputCtrl.text.trim();
    if (t.isEmpty) return;
    _inputCtrl.clear();
    if (_commandMode && !t.startsWith('/run ')) {
      widget.ctrl.sendInActiveSession('/run $t');
    } else {
      widget.ctrl.sendInActiveSession(t);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.ctrl,
      builder: (context, _) {
        final s = widget.ctrl.activeSession;
        final p = _PocketPalette.of(widget.ctrl.isDarkMode);
        final l = widget.ctrl.l10n;
        if (s == null) return Scaffold(backgroundColor: p.bg);

        final tailLen = s.messages.isEmpty ? 0 : s.messages.last.text.length;
        final sessionChanged = _lastSessionId != s.localId;
        final initialLoad = _lastMsgCount == 0 && s.messages.isNotEmpty;
        final grew = s.messages.length != _lastMsgCount || tailLen != _lastTailLen;
        if (sessionChanged || grew) {
          _lastSessionId = s.localId;
          _lastMsgCount = s.messages.length;
          _lastTailLen = tailLen;
          if (s.messages.isNotEmpty) {
            _scrollToBottom(immediate: sessionChanged || initialLoad);
          }
        }

        final statusText = s.hasUnansweredQuestion
            ? l.t('等待选择', 'Needs input')
            : (s.running ? l.t('进行中', 'Running') : l.t('已完成', 'Done'));
        final statusColor = s.hasUnansweredQuestion
            ? p.warning
            : (s.running ? p.accent : p.success);
        final contextLine = [
          if (s.projectName.isNotEmpty && s.projectName != s.toolId) s.projectName,
          _toolDisplayName(s.toolId),
          if (widget.ctrl.pairedHostName != null) widget.ctrl.pairedHostName!,
        ].join(' · ');

        final header = AppBar(
          automaticallyImplyLeading: !widget.embedded,
          backgroundColor: p.bg,
          toolbarHeight: 64,
          titleSpacing: widget.embedded ? 16 : 0,
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                s.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: p.text),
              ),
              const SizedBox(height: 2),
              Row(
                children: [
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(color: statusColor, shape: BoxShape.circle),
                  ),
                  const SizedBox(width: 5),
                  Text(statusText, style: TextStyle(fontSize: 11.5, color: statusColor)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      contextLine,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11.5, color: p.text3),
                    ),
                  ),
                ],
              ),
            ],
          ),
          actions: [
            if (s.runtimeSessionId.isNotEmpty)
              IconButton(
                tooltip: '重新拉取记录',
                icon: Icon(Icons.refresh_rounded, size: 20, color: p.text2),
                onPressed: () {
                  s.messages.clear();
                  widget.ctrl.openSession(s);
                },
              ),
            PopupMenuButton<String>(
              icon: Icon(Icons.more_vert_rounded, size: 20, color: p.text2),
              color: p.sheetBg,
              onSelected: (v) async {
                if (v == 'rename') {
                  _showRenameSessionDialog(context, widget.ctrl, s, p);
                } else if (v == 'delete') {
                  final deleted = await _showDeleteSessionDialog(context, widget.ctrl, s, p);
                  if (deleted && !widget.embedded && context.mounted) Navigator.pop(context);
                }
              },
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: 'rename',
                  child: Text(l.t('重命名', 'Rename'), style: TextStyle(color: p.text, fontSize: 14)),
                ),
                PopupMenuItem(
                  value: 'delete',
                  child: Text(l.t('删除会话', 'Delete Session'), style: TextStyle(color: p.danger, fontSize: 14)),
                ),
              ],
            ),
          ],
          bottom: (s.loadingHistory || s.running)
              ? PreferredSize(
                  preferredSize: const Size.fromHeight(2),
                  child: LinearProgressIndicator(
                    minHeight: 2,
                    color: p.accent,
                    backgroundColor: Colors.transparent,
                  ),
                )
              : PreferredSize(
                  preferredSize: const Size.fromHeight(1),
                  child: Divider(height: 1, color: p.border),
                ),
        );

        return Stack(
          children: [
            Scaffold(
              backgroundColor: p.bg,
              appBar: header,
              body: Column(
                children: [
                  Expanded(
                    child: s.messages.isEmpty
                        ? Center(
                            child: Text(
                              s.loadingHistory
                                  ? l.t('正在从电脑读取历史对话…', 'Loading history from computer…')
                                  : l.t('暂无消息，在下方输入即可继续任务', 'No messages yet. Type below to continue.'),
                              style: TextStyle(fontSize: 13.5, color: p.text3),
                            ),
                          )
                        : ListView.builder(
                            controller: _scrollCtrl,
                            padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                            itemCount: s.messages.length,
                            itemBuilder: (_, i) => _buildMessageItem(context, s.messages[i], p),
                          ),
                  ),

                  // WeChat-style borderless composer
                  Container(
                    decoration: BoxDecoration(
                      color: p.surface,
                      border: Border(
                        top: BorderSide(color: _commandMode ? p.accent.withValues(alpha: 0.6) : p.border),
                      ),
                    ),
                    child: SafeArea(
                      top: false,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (_commandMode)
                            Container(
                              padding: const EdgeInsets.fromLTRB(14, 7, 10, 4),
                              child: Row(
                                children: [
                                  Icon(Icons.terminal_rounded, size: 14, color: p.accent),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      '命令 · ${s.cwd.isEmpty ? "默认目录" : s.cwd}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        fontFamily: 'Menlo',
                                        color: p.accent,
                                      ),
                                    ),
                                  ),
                                  GestureDetector(
                                    onTap: () => setState(() => _commandMode = false),
                                    child: Text(
                                      '切回对话 ×',
                                      style: TextStyle(fontSize: 11.5, color: p.text2),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                // Left: WeChat-style clean Voice / Keyboard icon
                                if (!_commandMode)
                                  GestureDetector(
                                    behavior: HitTestBehavior.opaque,
                                    onTap: () => setState(() => _voiceBarMode = !_voiceBarMode),
                                    onLongPressStart: (_) => _startVoiceHold(),
                                    onLongPressMoveUpdate: _updateVoiceDrag,
                                    onLongPressEnd: (_) => _finishVoiceHold(),
                                    onLongPressCancel: () => _finishVoiceHold(forceCancel: true),
                                    child: SizedBox(
                                      width: 34,
                                      height: 36,
                                      child: Icon(
                                        _voiceBarMode
                                            ? Icons.keyboard_alt_outlined
                                            : Icons.mic_none_rounded,
                                        size: 24,
                                        color: (_voiceListening || _voiceBarMode)
                                            ? p.accent
                                            : p.text2,
                                      ),
                                    ),
                                  )
                                else
                                  GestureDetector(
                                    behavior: HitTestBehavior.opaque,
                                    onTap: () => setState(() => _commandMode = false),
                                    child: SizedBox(
                                      width: 34,
                                      height: 36,
                                      child: Icon(Icons.terminal_rounded, size: 22, color: p.accent),
                                    ),
                                  ),
                                const SizedBox(width: 6),

                                // Center: WeChat-style soft-filled input (or 0ms instant Hold-to-Talk bar)
                                Expanded(
                                  child: (!_commandMode && _voiceBarMode)
                                      ? Listener(
                                          behavior: HitTestBehavior.opaque,
                                          onPointerDown: (ev) {
                                            _voiceDownPos = ev.position;
                                            _startVoiceHold();
                                          },
                                          onPointerMove: (ev) => _updateVoicePointer(ev.position),
                                          onPointerUp: (_) {
                                            _voiceDownPos = null;
                                            _finishVoiceHold();
                                          },
                                          onPointerCancel: (_) {
                                            _voiceDownPos = null;
                                            _finishVoiceHold(forceCancel: true);
                                          },
                                          child: Container(
                                            height: 36,
                                            alignment: Alignment.center,
                                            decoration: BoxDecoration(
                                              color: _voiceListening ? p.surface : p.surface2,
                                              borderRadius: BorderRadius.circular(8),
                                            ),
                                            child: Text(
                                              _voiceListening
                                                  ? l.t('松开 结束', 'Release to finish')
                                                  : l.t('按住 说话', 'Hold to talk'),
                                              style: TextStyle(
                                                fontSize: 14,
                                                fontWeight: FontWeight.w500,
                                                color: p.text,
                                              ),
                                            ),
                                          ),
                                        )
                                      : Container(
                                          constraints: const BoxConstraints(minHeight: 36),
                                          decoration: BoxDecoration(
                                            color: _commandMode ? p.codeBg : p.surface2,
                                            borderRadius: BorderRadius.circular(8),
                                          ),
                                          child: Row(
                                            crossAxisAlignment: CrossAxisAlignment.center,
                                            children: [
                                              Expanded(
                                                child: TextField(
                                                  controller: _inputCtrl,
                                                  minLines: 1,
                                                  maxLines: 3,
                                                  autocorrect: !_commandMode,
                                                  onSubmitted: (_) => _submitInput(),
                                                  style: TextStyle(
                                                    fontSize: _commandMode ? 13 : 14.5,
                                                    fontFamily: _commandMode ? 'Menlo' : null,
                                                    color: p.text,
                                                  ),
                                                  decoration: InputDecoration(
                                                    hintText: _commandMode
                                                        ? l.t('输入单次命令…', 'Enter a one-off command…')
                                                        : l.t('发消息…', 'Message…'),
                                                    hintStyle: TextStyle(fontSize: 14, color: p.text3),
                                                    isDense: true,
                                                    border: InputBorder.none,
                                                    contentPadding: const EdgeInsets.fromLTRB(11, 8, 4, 8),
                                                  ),
                                                ),
                                              ),
                                              GestureDetector(
                                                behavior: HitTestBehavior.opaque,
                                                onTap: () => _openExpandedEditor(context, p),
                                                child: Padding(
                                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                                                  child: Icon(
                                                    Icons.open_in_full_rounded,
                                                    size: 14,
                                                    color: p.text3,
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                ),
                                const SizedBox(width: 6),

                                // Right: WeChat-style ⊕ when empty, crisp Send/Run pill when has text
                                if (!_commandMode && _inputCtrl.text.trim().isEmpty)
                                  GestureDetector(
                                    behavior: HitTestBehavior.opaque,
                                    onTap: () => _openCliDrawer(context, p, s),
                                    child: SizedBox(
                                      width: 34,
                                      height: 36,
                                      child: Icon(
                                        Icons.add_circle_outline_rounded,
                                        size: 25,
                                        color: p.text2,
                                      ),
                                    ),
                                  )
                                else
                                  SizedBox(
                                    height: 34,
                                    child: FilledButton(
                                      onPressed: _submitInput,
                                      style: FilledButton.styleFrom(
                                        backgroundColor: p.accent,
                                        foregroundColor: Colors.white,
                                        padding: const EdgeInsets.symmetric(horizontal: 13),
                                        minimumSize: const Size(0, 34),
                                        shape: RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(8),
                                        ),
                                      ),
                                      child: Text(
                                        _commandMode ? l.t('运行', 'Run') : l.t('发送', 'Send'),
                                        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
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
                ],
              ),
            ),

            // WeChat-style full-screen push-to-talk live transcription overlay
            if (_voiceListening)
              _WeChatVoiceOverlay(
                transcript: _voiceTranscript,
                zone: _voiceZone,
                soundLevel: _voiceLevel,
                speechUnavailable: _speechUnavailable,
                l10n: l,
              ),
          ],
        );
      },
    );
  }

  void _openQuickCommitDialog(BuildContext context, _PocketPalette p) {
    final msgCtrl = TextEditingController(text: 'chore: update via Agent-Pocket');
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: p.sheetBg,
        title: Text('一键提交改动', style: TextStyle(color: p.text, fontSize: 16)),
        content: TextField(
          controller: msgCtrl,
          autofocus: true,
          style: TextStyle(color: p.text, fontSize: 13.5),
          decoration: InputDecoration(
            labelText: 'Commit 信息',
            labelStyle: TextStyle(color: p.text2),
            filled: true,
            fillColor: p.surface2,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(
            onPressed: () {
              final raw = msgCtrl.text.trim().replaceAll("'", "'\\''");
              if (raw.isEmpty) return;
              Navigator.pop(ctx);
              widget.ctrl.sendInActiveSession("/run git add -A && git commit -m '$raw'");
            },
            style: FilledButton.styleFrom(backgroundColor: p.accent),
            child: const Text('提交'),
          ),
        ],
      ),
    );
  }

  Widget _buildMessageItem(BuildContext context, ChatEntry m, _PocketPalette p) {
    if (m.kind == MessageKind.diff) {
      return Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(13),
        decoration: BoxDecoration(
          color: p.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: p.success.withValues(alpha: 0.45)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.difference_outlined, size: 16, color: p.success),
                const SizedBox(width: 6),
                Text(
                  '工作区改动 · ${m.changedFiles} 个文件',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: p.success),
                ),
                const Spacer(),
                if (m.gitBranch.isNotEmpty)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(
                      color: p.surface2,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      m.gitBranch,
                      style: TextStyle(fontSize: 11, fontFamily: 'Menlo', color: p.text2),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(9),
              decoration: BoxDecoration(
                color: p.codeBg,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: p.border),
              ),
              child: SelectableText(
                m.text,
                style: TextStyle(fontFamily: 'Menlo', fontSize: 11.5, height: 1.4, color: p.text2),
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () {
                      widget.ctrl.sendInActiveSession('/run git diff --stat && git diff | head -n 120');
                    },
                    style: OutlinedButton.styleFrom(
                      foregroundColor: p.text,
                      side: BorderSide(color: p.border),
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                    ),
                    icon: const Icon(Icons.code_rounded, size: 15),
                    label: const Text('查看 Diff', style: TextStyle(fontSize: 12.5)),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: () => _openQuickCommitDialog(context, p),
                    style: FilledButton.styleFrom(
                      backgroundColor: p.accent,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                    ),
                    icon: const Icon(Icons.check_rounded, size: 15),
                    label: const Text('一键提交', style: TextStyle(fontSize: 12.5)),
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    }

    if (m.kind == MessageKind.question) {
      return Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: p.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: p.warning.withValues(alpha: 0.55)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.help_outline_rounded, size: 16, color: p.warning),
                const SizedBox(width: 6),
                Text(
                  '等待你的选择',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.warning),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(m.text, style: TextStyle(fontSize: 14, height: 1.45, color: p.text)),
            const SizedBox(height: 10),
            ...m.options.map((opt) {
              final chosen = m.selectedOption == opt;
              final answered = m.selectedOption != null;
              return Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    alignment: Alignment.centerLeft,
                    backgroundColor: chosen ? p.accentSoft : p.surface2,
                    side: BorderSide(color: chosen ? p.accent : p.border),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  ),
                  onPressed: answered ? null : () => widget.ctrl.replyToQuestion(m, opt),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          opt,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: chosen ? FontWeight.w600 : FontWeight.w400,
                            color: chosen ? p.accent : (answered ? p.text3 : p.text),
                          ),
                        ),
                      ),
                      if (chosen) ...[
                        const SizedBox(width: 8),
                        Icon(Icons.check_circle_rounded, size: 16, color: p.accent),
                      ],
                    ],
                  ),
                ),
              );
            }),
            if (!m.canReplyRemotely)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  m.selectedOption == null
                      ? '点选后将在同工区自动带上下文接力执行'
                      : '已按你的选择触发同工区上下文接力执行',
                  style: TextStyle(fontSize: 11.5, color: p.text3),
                ),
              ),
          ],
        ),
      );
    }

    if (m.kind == MessageKind.status) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: p.surface2,
              borderRadius: BorderRadius.circular(99),
            ),
            child: Text(m.text, style: TextStyle(fontSize: 11.5, color: p.text3)),
          ),
        ),
      );
    }

    final isUser = m.kind == MessageKind.user;
    final isCli = m.kind == MessageKind.cli;
    final isErr = m.kind == MessageKind.error;

    return Align(
      alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        constraints: BoxConstraints(
          maxWidth: MediaQuery.of(context).size.width * (isUser ? 0.78 : 0.88),
        ),
        decoration: BoxDecoration(
          gradient: isUser ? p.brandGradient : null,
          color: isUser
              ? null
              : (isErr
                  ? p.danger.withValues(alpha: p.isDark ? 0.16 : 0.1)
                  : (isCli ? p.codeBg : p.surface)),
          borderRadius: BorderRadius.only(
            topLeft: const Radius.circular(16),
            topRight: const Radius.circular(16),
            bottomLeft: Radius.circular(isUser ? 16 : 5),
            bottomRight: Radius.circular(isUser ? 5 : 16),
          ),
          border: Border.all(
            color: isUser
                ? Colors.white.withValues(alpha: 0.22)
                : (isErr ? p.danger.withValues(alpha: 0.45) : p.border),
          ),
          boxShadow: isUser
              ? [
                  BoxShadow(
                    color: p.accent.withValues(alpha: p.isDark ? 0.22 : 0.18),
                    blurRadius: 12,
                    offset: const Offset(0, 4),
                  ),
                ]
              : null,
        ),
        child: m.kind == MessageKind.assistant
            ? MarkdownBody(
                data: m.streaming ? '${m.text} ▋' : m.text,
                selectable: true,
                styleSheet: MarkdownStyleSheet(
                  p: TextStyle(fontSize: 14, height: 1.55, color: p.text),
                  h1: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: p.text),
                  h2: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: p.text),
                  h3: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: p.text),
                  strong: TextStyle(fontWeight: FontWeight.w700, color: p.text),
                  listBullet: TextStyle(fontSize: 14, color: p.violet),
                  code: TextStyle(
                    fontFamily: 'Menlo',
                    fontSize: 12.5,
                    color: p.violet,
                    backgroundColor: p.codeBg,
                  ),
                  codeblockDecoration: BoxDecoration(
                    color: p.codeBg,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: p.border),
                  ),
                  codeblockPadding: const EdgeInsets.all(10),
                  blockquoteDecoration: BoxDecoration(
                    border: Border(left: BorderSide(color: p.violet, width: 3)),
                  ),
                  blockquotePadding: const EdgeInsets.only(left: 10),
                  a: TextStyle(color: p.accent, decoration: TextDecoration.underline),
                ),
              )
            : SelectableText(
                m.text,
                style: TextStyle(
                  fontFamily: isCli ? 'Menlo' : null,
                  fontSize: isCli ? 12 : 14,
                  height: 1.45,
                  color: isUser ? Colors.white : (isErr ? p.danger : p.text),
                ),
              ),
      ),
    );
  }
}

/* ------------------------------------------------------------------ *
 * SETTINGS TAB
 * ------------------------------------------------------------------ */

class _SettingsTab extends StatelessWidget {
  final PocketController ctrl;
  final _PocketPalette p;
  const _SettingsTab({required this.ctrl, required this.p});

  @override
  Widget build(BuildContext context) {
    final l = ctrl.l10n;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        // Brand summary banner
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: p.surface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: p.border),
          ),
          child: Row(
            children: [
              _BrandLogoMark(size: 44, p: p),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l.appNameBilingual,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.2,
                        color: p.text,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      ctrl.sdkVersion.isNotEmpty
                          ? l.t(
                              'Astro IM 中转 · im_net_sdk ${ctrl.sdkVersion}',
                              'Astro IM Relay · im_net_sdk ${ctrl.sdkVersion}',
                            )
                          : l.t('随时随地控制电脑上的 AI 助手', 'Control your desktop AI agents anywhere'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: p.text3),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: p.successSoft,
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(color: p.success, shape: BoxShape.circle),
                    ),
                    const SizedBox(width: 5),
                    Text(
                      l.t('已连接', 'Online'),
                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: p.success),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),

        // Account card (multi-device)
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 8),
          child: Text(
            l.t('当前账号（多端同步）', 'Account (Multi-device Sync)'),
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.text2),
          ),
        ),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: p.surface,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: p.border),
          ),
          child: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: p.surface2,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(Icons.person_outline_rounded, color: p.text2, size: 20),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      ctrl.accountName.isEmpty ? l.t('本机账号', 'Local Account') : ctrl.accountName,
                      style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: p.text),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'IM UID: ${ctrl.phoneUid}',
                      style: TextStyle(fontSize: 12, fontFamily: 'Menlo', color: p.text3),
                    ),
                  ],
                ),
              ),
              TextButton(
                onPressed: () => ctrl.signOut(),
                child: Text(l.t('退出登录', 'Sign Out'), style: TextStyle(fontSize: 13, color: p.accent)),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),

        // Paired Machines Card
        Row(
          children: [
            Padding(
              padding: const EdgeInsets.only(left: 4, bottom: 8),
              child: Text(
                l.t('我的电脑（${ctrl.machines.length}）', 'My Computers (${ctrl.machines.length})'),
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.text2),
              ),
            ),
            const Spacer(),
            GestureDetector(
              onTap: () => _showAddMachineDialog(context, ctrl, p),
              child: Padding(
                padding: const EdgeInsets.only(right: 4, bottom: 8),
                child: Text(
                  l.t('+ 添加电脑', '+ Add Computer'),
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.accent),
                ),
              ),
            ),
          ],
        ),
        Material(
          color: p.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: p.border),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (int i = 0; i < ctrl.machines.length; i++) ...[
                if (i > 0) Divider(height: 1, color: p.border),
                Builder(builder: (_) {
                  final m = ctrl.machines[i];
                  final isCurrent = m.nodeUid == ctrl.pairedNodeUid;
                  final verText = m.connectorVersion.isEmpty
                      ? l.t('旧版 Connector', 'Legacy Connector')
                      : 'v${m.connectorVersion}${m.connectorCommit.isNotEmpty ? " · ${m.connectorCommit}" : ""}';
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      ListTile(
                        onTap: () => ctrl.selectMachine(m.nodeUid),
                        leading: Container(
                          width: 38,
                          height: 38,
                          decoration: BoxDecoration(
                            color: isCurrent ? p.accentSoft : p.surface2,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Icon(
                            Icons.laptop_mac_rounded,
                            color: isCurrent ? p.accent : p.text2,
                            size: 20,
                          ),
                        ),
                        title: Row(
                          children: [
                            Expanded(
                              child: Text(
                                m.hostName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w600,
                                  color: p.text,
                                ),
                              ),
                            ),
                            if (m.updateAvailable) ...[
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: p.warningSoft,
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  l.t('有更新', 'Update'),
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w600,
                                    color: p.warning,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        subtitle: Text(
                          '${m.os.isNotEmpty ? "${m.os} · " : ""}$verText · ${l.t("端点", "Node")} ${m.nodeUid}',
                          style: TextStyle(fontSize: 11.5, color: p.text3),
                        ),
                        trailing: isCurrent
                            ? Icon(Icons.check_circle_rounded, size: 18, color: p.accent)
                            : Text(l.t('切换', 'Switch'), style: TextStyle(fontSize: 12, color: p.text2)),
                      ),
                      if (m.updateAvailable || m.updateStatus.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
                          child: Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: m.updateAvailable ? p.warningSoft : p.surface2,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: m.updateAvailable
                                    ? p.warning.withValues(alpha: 0.45)
                                    : p.border,
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  m.updateStatus.isNotEmpty
                                      ? m.updateStatus
                                      : (m.latestCommit.isNotEmpty
                                          ? '桌面端 Agent 有新版本（最新提交 ${m.latestCommit}），更新后可体验最新功能。'
                                          : '当前桌面端 Connector 版本较旧，建议更新到最新版。'),
                                  style: TextStyle(
                                    fontSize: 12,
                                    height: 1.4,
                                    color: m.updateAvailable ? p.warning : p.text2,
                                  ),
                                ),
                                if (m.updateAvailable) ...[
                                  const SizedBox(height: 8),
                                  Row(
                                    children: [
                                      FilledButton(
                                        onPressed: m.updating
                                            ? null
                                            : () => ctrl.triggerConnectorUpdate(m.nodeUid),
                                        style: FilledButton.styleFrom(
                                          backgroundColor: p.accent,
                                          foregroundColor: Colors.white,
                                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 0),
                                          minimumSize: const Size(0, 30),
                                          shape: RoundedRectangleBorder(
                                            borderRadius: BorderRadius.circular(8),
                                          ),
                                        ),
                                        child: Text(
                                          m.updating ? '更新中…' : '一键远程更新',
                                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      OutlinedButton(
                                        onPressed: () {
                                          final cmd = m.os == 'windows'
                                              ? _kInstallCliWindows
                                              : _kInstallCliUnix;
                                          Clipboard.setData(
                                            ClipboardData(text: cmd),
                                          );
                                          ScaffoldMessenger.of(context).showSnackBar(
                                            const SnackBar(
                                              behavior: SnackBarBehavior.floating,
                                              content: Text('已复制桌面端更新命令'),
                                              duration: Duration(seconds: 2),
                                            ),
                                          );
                                        },
                                        style: OutlinedButton.styleFrom(
                                          foregroundColor: p.text,
                                          side: BorderSide(color: p.border),
                                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 0),
                                          minimumSize: const Size(0, 30),
                                          shape: RoundedRectangleBorder(
                                            borderRadius: BorderRadius.circular(8),
                                          ),
                                        ),
                                        child: const Text('复制更新命令', style: TextStyle(fontSize: 12)),
                                      ),
                                    ],
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                    ],
                  );
                }),
              ],
            ],
          ),
        ),
        const SizedBox(height: 16),

        // Tools status
        if (ctrl.tools.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 8),
            child: Text(
              l.t('本机工具体检', 'Desktop Tools'),
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.text2),
            ),
          ),
          Container(
            decoration: BoxDecoration(
              color: p.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: p.border),
            ),
            child: Column(
              children: [
                for (int i = 0; i < ctrl.tools.length; i++) ...[
                  if (i > 0) Divider(height: 1, color: p.border),
                  _ToolRow(tool: ctrl.tools[i], p: p),
                ],
              ],
            ),
          ),
          const SizedBox(height: 16),
        ],

        // Appearance, Language & Notifications
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 8),
          child: Text(
            l.t('通知、语言与外观', 'Notifications, Language & Appearance'),
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.text2),
          ),
        ),
        Material(
          color: p.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: p.border),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.language_rounded, size: 17, color: p.accent),
                        const SizedBox(width: 7),
                        Text(
                          l.t('界面语言', 'Language'),
                          style: TextStyle(fontSize: 14, color: p.text),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(3),
                      decoration: BoxDecoration(
                        color: p.surface2,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: p.border),
                      ),
                      child: Row(
                        children: AppLocaleMode.values.map((m) {
                          final sel = ctrl.localeMode == m;
                          return Expanded(
                            child: GestureDetector(
                              onTap: () => ctrl.setLocaleMode(m),
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 140),
                                padding: const EdgeInsets.symmetric(vertical: 7),
                                decoration: BoxDecoration(
                                  color: sel ? p.surface : Colors.transparent,
                                  borderRadius: BorderRadius.circular(7),
                                  border: sel ? Border.all(color: p.accent.withValues(alpha: 0.45)) : null,
                                ),
                                child: Center(
                                  child: Text(
                                    l.modeDisplayName(m),
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: sel ? FontWeight.w600 : FontWeight.w400,
                                      color: sel ? p.accent : p.text2,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          );
                        }).toList(),
                      ),
                    ),
                  ],
                ),
              ),
              Divider(height: 1, color: p.border),
              SwitchListTile(
                value: ctrl.notifyBannerEnabled,
                onChanged: (_) => ctrl.toggleNotifyBanner(),
                activeThumbColor: p.accent,
                title: Text(l.t('新消息顶部通知横幅', 'Top Notification Banner'), style: TextStyle(fontSize: 14, color: p.text)),
                subtitle: Text(
                  l.t('收到新回复或待选择时在顶部弹出，支持上滑关闭', 'Show banner on new replies or prompts; swipe up to dismiss'),
                  style: TextStyle(fontSize: 12, color: p.text3),
                ),
              ),
              Divider(height: 1, color: p.border),
              SwitchListTile(
                value: ctrl.isDarkMode,
                onChanged: (_) => ctrl.toggleTheme(),
                activeThumbColor: p.accent,
                title: Text(l.t('深色控制台模式', 'Dark Console Mode'), style: TextStyle(fontSize: 14, color: p.text)),
                subtitle: Text(
                  l.t('低眩光哑光板岩暗色 / 浅色切换', 'Switch between low-glare matte slate dark & light themes'),
                  style: TextStyle(fontSize: 12, color: p.text3),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),

        // Remove computer
        OutlinedButton.icon(
          onPressed: () async {
            final confirm = await showDialog<bool>(
              context: context,
              builder: (ctx) => AlertDialog(
                backgroundColor: p.sheetBg,
                title: Text(l.t('移除电脑？', 'Remove Computer?'), style: TextStyle(color: p.text)),
                content: Text(
                  l.t(
                    '将向电脑下发停机指令（pair.revoke），电脑端 Connector 会立即停止服务并解除绑定。',
                    'Sends a revoke command (pair.revoke) to stop the desktop Connector and unpair this computer.',
                  ),
                  style: TextStyle(color: p.text2),
                ),
                actions: [
                  TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(l.t('取消', 'Cancel'))),
                  FilledButton(
                    onPressed: () => Navigator.pop(ctx, true),
                    style: FilledButton.styleFrom(backgroundColor: p.danger),
                    child: Text(l.t('确认移除', 'Remove')),
                  ),
                ],
              ),
            );
            if (confirm == true) {
              await ctrl.revokePairedComputer();
            }
          },
          style: OutlinedButton.styleFrom(
            foregroundColor: p.danger,
            side: BorderSide(color: p.danger.withValues(alpha: 0.55)),
            padding: const EdgeInsets.symmetric(vertical: 14),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
          icon: const Icon(Icons.power_settings_new_rounded, size: 18),
          label: Text(l.t('移除电脑', 'Remove Computer'), style: const TextStyle(fontWeight: FontWeight.w600)),
        ),
      ],
    );
  }
}

void _showAddMachineDialog(
  BuildContext context,
  PocketController ctrl,
  _PocketPalette p,
) {
  final codeCtrl = TextEditingController();

  void copyText(BuildContext ctx, String text, String label) {
    Clipboard.setData(ClipboardData(text: text));
    ScaffoldMessenger.of(ctx).showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        content: Text('已复制$label'),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: p.sheetBg,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (ctx) => Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        14,
        20,
        MediaQuery.of(ctx).viewInsets.bottom + 24,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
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
            Text('添加新电脑', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: p.text)),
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
                        onTap: () => copyText(context, _kInstallAgentPrompt, '一句话安装指令'),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                          decoration: BoxDecoration(
                            color: p.surface2,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: p.border),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.copy_rounded, size: 13, color: p.text2),
                              const SizedBox(width: 4),
                              Text('复制', style: TextStyle(fontSize: 11.5, color: p.text)),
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
                          onCopy: () => copyText(context, _kInstallCliUnix, 'macOS / Linux 命令'),
                        ),
                        const SizedBox(height: 6),
                        _CliCommandBox(
                          label: 'Windows (PowerShell)',
                          command: _kInstallCliWindows,
                          p: p,
                          onCopy: () => copyText(context, _kInstallCliWindows, 'Windows PowerShell 命令'),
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
    ),
  );
}

String _extractCopyableCommand(ToolBadge tool) {
  final hint = tool.fixHint.trim();
  if (hint.isEmpty) return '';
  if (tool.id == 'cursor') {
    if (hint.contains('cursor.com/install?win32=true')) {
      return "irm 'https://cursor.com/install?win32=true' | iex && agent.cmd login";
    }
    if (hint.contains('agent.cmd login')) {
      return 'agent.cmd login';
    }
    if (hint.contains('curl -fsS')) {
      return 'curl -fsS https://cursor.com/install | bash && agent login';
    }
    if (hint.contains('agent login')) {
      return 'agent login';
    }
  }
  final colonIdx = hint.indexOf(':');
  if (colonIdx >= 0 && colonIdx + 1 < hint.length) {
    var cmd = hint.substring(colonIdx + 1).trim();
    final paren = cmd.indexOf('（');
    if (paren > 0) cmd = cmd.substring(0, paren).trim();
    if (cmd.isNotEmpty) return cmd;
  }
  return hint;
}

class _ToolSetupCard extends StatelessWidget {
  final ToolBadge tool;
  final _PocketPalette p;
  final bool compact;
  final VoidCallback? onRecheck;

  const _ToolSetupCard({
    required this.tool,
    required this.p,
    this.compact = false,
    this.onRecheck,
  });

  @override
  Widget build(BuildContext context) {
    final copyCmd = _extractCopyableCommand(tool);
    return Container(
      padding: EdgeInsets.all(compact ? 11 : 13),
      decoration: BoxDecoration(
        color: p.warningSoft,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: p.warning.withValues(alpha: 0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.warning_amber_rounded, size: 16, color: p.warning),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '${_toolDisplayName(tool.id)} 尚未就绪（当前仅可读历史，暂不能远程派活）',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: p.warning),
                ),
              ),
            ],
          ),
          if (tool.detail.isNotEmpty) ...[
            const SizedBox(height: 5),
            Text(
              '原因：${tool.detail}',
              style: TextStyle(fontSize: 12, height: 1.4, color: p.text2),
            ),
          ],
          if (tool.fixHint.isNotEmpty) ...[
            const SizedBox(height: 7),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                color: p.codeBg,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: p.border),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: SelectableText(
                      tool.fixHint,
                      style: TextStyle(fontFamily: 'Menlo', fontSize: 11.5, color: p.text),
                    ),
                  ),
                  if (copyCmd.isNotEmpty) ...[
                    const SizedBox(width: 8),
                    GestureDetector(
                      onTap: () {
                        Clipboard.setData(ClipboardData(text: copyCmd));
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            behavior: SnackBarBehavior.floating,
                            content: Text('已复制命令：$copyCmd'),
                            duration: const Duration(seconds: 2),
                          ),
                        );
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: p.surface2,
                          borderRadius: BorderRadius.circular(7),
                          border: Border.all(color: p.border),
                        ),
                        child: Text('复制命令', style: TextStyle(fontSize: 11, color: p.accent)),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
          if (onRecheck != null) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Text('在电脑终端完成后点右侧复检即可生效', style: TextStyle(fontSize: 11.5, color: p.text3)),
                const Spacer(),
                GestureDetector(
                  onTap: onRecheck,
                  child: Text(
                    '已处理，复检',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.accent),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _TopNoticeBanner extends StatefulWidget {
  final PocketNotice notice;
  final _PocketPalette p;
  final VoidCallback onOpen;
  final VoidCallback onDismiss;

  const _TopNoticeBanner({
    required this.notice,
    required this.p,
    required this.onOpen,
    required this.onDismiss,
  });

  @override
  State<_TopNoticeBanner> createState() => _TopNoticeBannerState();
}

class _TopNoticeBannerState extends State<_TopNoticeBanner>
    with SingleTickerProviderStateMixin {
  late final AnimationController _anim;
  late final Animation<Offset> _slide;

  @override
  void initState() {
    super.initState();
    _anim = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
    );
    _slide = Tween<Offset>(
      begin: const Offset(0, -1.2),
      end: Offset.zero,
    ).animate(CurvedAnimation(parent: _anim, curve: Curves.easeOutCubic));
    _anim.forward();
  }

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final n = widget.notice;
    final p = widget.p;
    final topPad = MediaQuery.of(context).padding.top;

    return Positioned(
      top: topPad + 8,
      left: 12,
      right: 12,
      child: SlideTransition(
        position: _slide,
        child: Dismissible(
          key: ValueKey('notice_${n.session.localId}_${n.body.hashCode}'),
          direction: DismissDirection.up,
          onDismissed: (_) => widget.onDismiss(),
          child: Material(
            color: Colors.transparent,
            child: GestureDetector(
              onTap: widget.onOpen,
              child: Container(
                padding: const EdgeInsets.fromLTRB(13, 11, 8, 10),
                decoration: BoxDecoration(
                  color: p.surface2,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: n.isQuestion ? p.warning.withValues(alpha: 0.7) : p.border,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: p.isDark ? 0.42 : 0.14),
                      blurRadius: 18,
                      offset: const Offset(0, 6),
                    ),
                  ],
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 30,
                          height: 30,
                          decoration: BoxDecoration(
                            color: n.isQuestion ? p.warningSoft : p.accentSoft,
                            borderRadius: BorderRadius.circular(9),
                          ),
                          child: Icon(
                            n.isQuestion
                                ? Icons.help_outline_rounded
                                : Icons.chat_bubble_outline_rounded,
                            size: 16,
                            color: n.isQuestion ? p.warning : p.accent,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                n.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w600,
                                  color: p.text,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                n.body,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 12, color: p.text2),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
                          icon: Icon(Icons.close_rounded, size: 17, color: p.text3),
                          onPressed: widget.onDismiss,
                        ),
                      ],
                    ),
                    const SizedBox(height: 5),
                    Container(
                      width: 28,
                      height: 3,
                      decoration: BoxDecoration(
                        color: p.border,
                        borderRadius: BorderRadius.circular(99),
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
  }
}

class _WeChatVoiceOverlay extends StatelessWidget {
  final String transcript;
  final _VoiceHoldZone zone;
  final double soundLevel;
  final bool speechUnavailable;
  final AppL10n l10n;

  const _WeChatVoiceOverlay({
    required this.transcript,
    required this.zone,
    required this.soundLevel,
    required this.speechUnavailable,
    required this.l10n,
  });

  @override
  Widget build(BuildContext context) {
    final isCancel = zone == _VoiceHoldZone.cancel;
    final isEdit = zone == _VoiceHoldZone.edit;
    final bubbleColor = isCancel
        ? const Color(0xFFE56671)
        : (isEdit ? const Color(0xFF947EFF) : const Color(0xFF3EC486));
    final bubbleTextColor = Colors.white;
    final hintText = isCancel
        ? l10n.t('松手 取消', 'Release to cancel')
        : (isEdit ? l10n.t('松手 编辑', 'Release to edit') : l10n.t('松手 发送', 'Release to send'));

    return Positioned.fill(
      child: IgnorePointer(
        child: Material(
          color: Colors.black.withValues(alpha: 0.72),
          child: Column(
            children: [
              const Spacer(flex: 3),
              // Center live transcription bubble (WeChat style)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 140),
                  width: double.infinity,
                  constraints: const BoxConstraints(minHeight: 82),
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
                  decoration: BoxDecoration(
                    color: bubbleColor,
                    borderRadius: BorderRadius.circular(22),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        transcript.isNotEmpty
                            ? transcript
                            : (speechUnavailable
                                ? l10n.t('模拟器无硬件麦克风（真机上这里会实时出字）', 'No microphone in simulator (live text appears on device)')
                                : l10n.t('正在聆听，请直接说话…', 'Listening, start speaking…')),
                        style: TextStyle(
                          fontSize: transcript.isNotEmpty ? 19 : 15,
                          fontWeight: FontWeight.w500,
                          height: 1.4,
                          color: bubbleTextColor,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: List.generate(5, (i) {
                          final h = 5.0 + ((soundLevel + i * 2) % 10) * 1.4;
                          return AnimatedContainer(
                            duration: const Duration(milliseconds: 90),
                            width: 3,
                            height: isCancel ? 5 : h,
                            margin: const EdgeInsets.symmetric(horizontal: 1.5),
                            decoration: BoxDecoration(
                              color: bubbleTextColor.withValues(alpha: 0.55),
                              borderRadius: BorderRadius.circular(99),
                            ),
                          );
                        }),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 18),
              Text(
                hintText,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  color: isCancel
                      ? const Color(0xFFFF9AA2)
                      : Colors.white.withValues(alpha: 0.72),
                ),
              ),
              const Spacer(flex: 3),

              // Left (取消) & Right (编辑) angled pill zones
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: [
                    Expanded(
                      child: Transform.rotate(
                        angle: -0.14,
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 140),
                          height: 62,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: isCancel
                                ? const Color(0xFFE2636E)
                                : Colors.white.withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(31),
                          ),
                          child: Text(
                            l10n.t('取消', 'Cancel'),
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: isCancel ? FontWeight.w600 : FontWeight.w400,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 24),
                    Expanded(
                      child: Transform.rotate(
                        angle: 0.14,
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 140),
                          height: 62,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: isEdit
                                ? const Color(0xFF947EFF)
                                : Colors.white.withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(31),
                          ),
                          child: Text(
                            l10n.t('编辑', 'Edit'),
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: isEdit ? FontWeight.w600 : FontWeight.w400,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),

              // Bottom curved speaking arc
              ClipRect(
                child: Align(
                  alignment: Alignment.topCenter,
                  heightFactor: 0.52,
                  child: Container(
                    width: MediaQuery.of(context).size.width * 1.25,
                    height: 190,
                    decoration: BoxDecoration(
                      color: zone == _VoiceHoldZone.send
                          ? Colors.white.withValues(alpha: 0.78)
                          : Colors.white.withValues(alpha: 0.25),
                      borderRadius: const BorderRadius.vertical(
                        top: Radius.elliptical(340, 120),
                      ),
                    ),
                    padding: const EdgeInsets.only(top: 32),
                    alignment: Alignment.topCenter,
                    child: Icon(
                      Icons.graphic_eq_rounded,
                      size: 28,
                      color: zone == _VoiceHoldZone.send
                          ? const Color(0xFF222631)
                          : Colors.white70,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ToolRow extends StatelessWidget {
  final ToolBadge tool;
  final _PocketPalette p;
  const _ToolRow({required this.tool, required this.p});

  @override
  Widget build(BuildContext context) {
    final ok = tool.state == 'ready';
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(color: ok ? p.success : p.warning, shape: BoxShape.circle),
              ),
              const SizedBox(width: 8),
              Text(
                _toolDisplayName(tool.id),
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: p.text),
              ),
              const Spacer(),
              Text(
                '${ok ? "就绪" : "待补齐"} · ${tool.sessionCount} 会话',
                style: TextStyle(fontSize: 12, color: ok ? p.success : p.warning),
              ),
            ],
          ),
          if (!ok) ...[
            const SizedBox(height: 8),
            _ToolSetupCard(tool: tool, p: p, compact: true),
          ],
        ],
      ),
    );
  }
}

class _CliCommandBox extends StatelessWidget {
  final String label;
  final String command;
  final _PocketPalette p;
  final VoidCallback onCopy;

  const _CliCommandBox({
    required this.label,
    required this.command,
    required this.p,
    required this.onCopy,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 7, 6, 7),
      decoration: BoxDecoration(
        color: p.codeBg,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: p.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                label,
                style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: p.text3),
              ),
              const Spacer(),
              IconButton(
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 26, minHeight: 24),
                icon: Icon(Icons.copy_rounded, size: 14, color: p.text2),
                onPressed: onCopy,
              ),
            ],
          ),
          const SizedBox(height: 2),
          SelectableText(
            command,
            style: TextStyle(
              fontFamily: 'Menlo',
              fontSize: 11.5,
              height: 1.35,
              color: p.accent,
            ),
          ),
        ],
      ),
    );
  }
}
