part of '../../main.dart';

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

  void _submit() {
    _dismissKeyboard();
    final c = widget.ctrl;
    if (!c.sdkInitialized || c.busy) return;
    if (_isRegister) {
      c.registerWithAccount(_accCtrl.text, _pwdCtrl.text);
    } else {
      c.signInWithAccount(_accCtrl.text, _pwdCtrl.text);
    }
  }

  Widget _buildModeSwitch(_PocketPalette p, AppL10n l) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: p.isDark ? p.bg : p.surface2,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: p.border),
      ),
      child: Row(
        children: [
          Expanded(
            child: GestureDetector(
              onTap: () => setState(() => _isRegister = false),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 140),
                padding: const EdgeInsets.symmetric(vertical: 9),
                decoration: BoxDecoration(
                  color: !_isRegister ? p.surface : Colors.transparent,
                  borderRadius: BorderRadius.circular(9),
                  border: !_isRegister ? Border.all(color: p.border) : null,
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
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 140),
                padding: const EdgeInsets.symmetric(vertical: 9),
                decoration: BoxDecoration(
                  color: _isRegister ? p.surface : Colors.transparent,
                  borderRadius: BorderRadius.circular(9),
                  border: _isRegister ? Border.all(color: p.border) : null,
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
    );
  }

  Widget _buildFormFields(PocketController c, _PocketPalette p, AppL10n l, {bool padStyle = false}) {
    final fieldFill = padStyle ? (p.isDark ? p.bg : p.bg) : p.surface;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        _buildModeSwitch(p, l),
        const SizedBox(height: 18),
        TextField(
          controller: _accCtrl,
          autocorrect: false,
          textInputAction: TextInputAction.next,
          style: TextStyle(color: p.text, fontSize: 14.5),
          decoration: InputDecoration(
            labelText: l.t('账号（用户名或邮箱）', 'Account (username or email)'),
            labelStyle: TextStyle(color: p.text2, fontSize: 13),
            prefixIcon: padStyle ? Icon(Icons.person_outline_rounded, size: 19, color: p.text3) : null,
            filled: true,
            fillColor: fieldFill,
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
        const SizedBox(height: 12),
        TextField(
          controller: _pwdCtrl,
          obscureText: true,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _submit(),
          style: TextStyle(color: p.text, fontSize: 14.5),
          decoration: InputDecoration(
            labelText: l.t('密码', 'Password'),
            labelStyle: TextStyle(color: p.text2, fontSize: 13),
            prefixIcon: padStyle ? Icon(Icons.lock_outline_rounded, size: 19, color: p.text3) : null,
            filled: true,
            fillColor: fieldFill,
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
        if (c.authError.isNotEmpty) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            decoration: BoxDecoration(
              color: p.danger.withValues(alpha: p.isDark ? 0.14 : 0.08),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: p.danger.withValues(alpha: 0.35)),
            ),
            child: Row(
              children: [
                Icon(Icons.error_outline_rounded, size: 15, color: p.danger),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(c.authError, style: TextStyle(fontSize: 12.5, color: p.danger)),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 18),
        _BrandPrimaryButton(
          p: p,
          onPressed: (!c.sdkInitialized || c.busy) ? null : _submit,
          child: Text(
            c.busy
                ? l.t('连接中...', 'Connecting...')
                : (_isRegister
                    ? l.t('注册并登录', 'Sign Up & Sign In')
                    : l.t('登录', 'Sign In')),
          ),
        ),
      ],
    );
  }

  Widget _buildPadFeatureItem(IconData icon, Color iconColor, String title, String subtitle, _PocketPalette p) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: iconColor.withValues(alpha: p.isDark ? 0.16 : 0.11),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: iconColor.withValues(alpha: 0.25)),
          ),
          child: Icon(icon, size: 17, color: iconColor),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: p.text),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                style: TextStyle(fontSize: 12, height: 1.4, color: p.text2),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildPadLayout(PocketController c, _PocketPalette p, AppL10n l) {
    final sdkText = (!c.sdkInitialized && c.statusBanner.isNotEmpty)
        ? c.statusBanner
        : (c.sdkVersion.isNotEmpty
            ? l.t('Astro IM 中转通道 · im_net_sdk ${c.sdkVersion}', 'Astro IM Relay · im_net_sdk ${c.sdkVersion}')
            : c.statusBanner);
    return Stack(
      children: [
        // Subtle ambient corner accents for large canvas
        Positioned(
          top: -120,
          left: -80,
          child: IgnorePointer(
            child: Container(
              width: 420,
              height: 420,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  colors: [
                    p.accent.withValues(alpha: p.isDark ? 0.10 : 0.08),
                    Colors.transparent,
                  ],
                ),
              ),
            ),
          ),
        ),
        Positioned(
          bottom: -140,
          right: -80,
          child: IgnorePointer(
            child: Container(
              width: 440,
              height: 440,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  colors: [
                    p.violet.withValues(alpha: p.isDark ? 0.10 : 0.07),
                    Colors.transparent,
                  ],
                ),
              ),
            ),
          ),
        ),
        Center(
          child: SingleChildScrollView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.fromLTRB(32, 64, 32, 32),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 880),
              child: Container(
                decoration: BoxDecoration(
                  color: p.surface,
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(color: p.border),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: p.isDark ? 0.38 : 0.08),
                      blurRadius: 36,
                      offset: const Offset(0, 16),
                    ),
                  ],
                ),
                clipBehavior: Clip.antiAlias,
                child: IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Left: Brand showcase panel
                      Expanded(
                        flex: 5,
                        child: Container(
                          padding: const EdgeInsets.fromLTRB(32, 34, 30, 28),
                          decoration: BoxDecoration(
                            color: p.sidebarBg,
                            border: Border(right: BorderSide(color: p.border)),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _BrandLogoMark(size: 62, p: p, glow: false),
                              const SizedBox(height: 18),
                              Text(
                                l.appName,
                                style: TextStyle(
                                  fontSize: 26,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: -0.5,
                                  color: p.text,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                l.t(
                                  '把电脑上的 AI 助手装进兜里，随时随地在 iPad 上派活、看进度与审批。',
                                  'Your desktop AI agents in your pocket — assign tasks, monitor progress, and approve on iPad.',
                                ),
                                style: TextStyle(fontSize: 13.5, height: 1.5, color: p.text2),
                              ),
                              const SizedBox(height: 28),
                              _buildPadFeatureItem(
                                Icons.bolt_rounded,
                                p.accent,
                                l.t('会话优先控制台', 'Session-First Console'),
                                l.t('待审批置顶，实时流式查看输出与单次命令结果', 'Approvals pinned on top with live streaming & CLI output'),
                                p,
                              ),
                              const SizedBox(height: 16),
                              _buildPadFeatureItem(
                                Icons.devices_rounded,
                                p.violet,
                                l.t('多台电脑统一聚合', 'Multi-Computer Sync'),
                                l.t('Antigravity、Codex、DSH、Grok Build 一屏切换协作', 'Control Antigravity, Codex, DSH & Grok Build in one place'),
                                p,
                              ),
                              const SizedBox(height: 16),
                              _buildPadFeatureItem(
                                Icons.verified_user_outlined,
                                p.success,
                                l.t('本机密钥锁主', 'Local Key Ownership'),
                                l.t('端到端中转，随时一键远程解绑并停机', 'Reliable relay transport with instant remote revoke'),
                                p,
                              ),
                              const Spacer(),
                              const SizedBox(height: 24),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                decoration: BoxDecoration(
                                  color: p.surface,
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(color: p.border),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Container(
                                      width: 7,
                                      height: 7,
                                      decoration: BoxDecoration(
                                        color: c.sdkInitialized ? p.success : p.warning,
                                        shape: BoxShape.circle,
                                      ),
                                    ),
                                    const SizedBox(width: 7),
                                    Flexible(
                                      child: Text(
                                        sdkText.isEmpty ? l.t('正在初始化中转通道…', 'Initializing relay…') : sdkText,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          color: c.sdkInitialized ? p.text2 : p.warning,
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
                      // Right: Form panel
                      Expanded(
                        flex: 6,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(36, 38, 36, 36),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(
                                _isRegister
                                    ? l.t('创建你的账号', 'Create your account')
                                    : l.t('欢迎回来', 'Welcome back'),
                                style: TextStyle(
                                  fontSize: 22,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: -0.3,
                                  color: p.text,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                _isRegister
                                    ? l.t('注册后同一账号可在 iPhone 与 iPad 同步已绑定电脑', 'Sync paired computers across iPhone and iPad with one account')
                                    : l.t('登录你的账号以同步已连接的电脑与会话', 'Sign in to sync your paired computers and sessions'),
                                style: TextStyle(fontSize: 13, height: 1.45, color: p.text2),
                              ),
                              const SizedBox(height: 24),
                              _buildFormFields(c, p, l, padStyle: true),
                            ],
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
        Positioned(
          top: 14,
          right: 20,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _ThemeTogglePill(ctrl: c, p: p),
              const SizedBox(width: 8),
              _LanguageSwitchPill(ctrl: c, p: p),
            ],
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
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTap: _dismissKeyboard,
      child: Scaffold(
      body: SafeArea(
        child: isPad
            ? _buildPadLayout(c, p, l)
            : Stack(
                children: [
                  Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 420),
                      child: ListView(
                        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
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
                          _buildFormFields(c, p, l),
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
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _ThemeTogglePill(ctrl: c, p: p),
                        const SizedBox(width: 8),
                        _LanguageSwitchPill(ctrl: c, p: p),
                      ],
                    ),
                  ),
                ],
              ),
      ),
      ),
    );
  }
}

/* ------------------------------------------------------------------ *
 * HOME-01: Empty Computer Onboarding (1:1 Demo emptyComputer)
 * ------------------------------------------------------------------ */

