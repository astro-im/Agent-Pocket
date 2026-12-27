part of '../../main.dart';

class _AboutPage extends StatefulWidget {
  final PocketController ctrl;

  const _AboutPage({required this.ctrl});

  @override
  State<_AboutPage> createState() => _AboutPageState();
}

class _AboutPageState extends State<_AboutPage> {
  static const String _repoUrl = 'https://github.com/astro-im/Agent-Pocket';
  AppVersionInfo? _version;

  @override
  void initState() {
    super.initState();
    AppUpdater.getCurrentVersion().then((v) {
      if (mounted) setState(() => _version = v);
    });
  }

  void _copy(BuildContext context, _PocketPalette p, String text, String toast) {
    Clipboard.setData(ClipboardData(text: text));
    HapticFeedback.lightImpact();
    _showOverlayToast(context, p, toast);
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.ctrl;
    final p = _PocketPalette.of(c.isDarkMode);
    final l = c.l10n;
    final verText = _version?.display ?? 'v0.3.18';

    return Scaffold(
      backgroundColor: p.bg,
      appBar: AppBar(
        backgroundColor: p.bg,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        title: Text(
          l.t('关于我们', 'About Us'),
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: p.text),
        ),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Divider(height: 1, color: p.border),
        ),
      ),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 24, 16, 36),
            children: [
              // Brand Hero
              Column(
                children: [
                  _BrandLogoMark(size: 68, p: p, glow: true),
                  const SizedBox(height: 14),
                  Text(
                    l.appNameBilingual,
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.3,
                      color: p.text,
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    l.t(
                      '随时随地掌控你电脑上的 AI 助手',
                      'Control your desktop AI agents anywhere',
                    ),
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 13.5, color: p.text2),
                  ),
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: p.surface2,
                      borderRadius: BorderRadius.circular(99),
                      border: Border.all(color: p.border),
                    ),
                    child: Text(
                      verText,
                      style: TextStyle(
                        fontSize: 12,
                        fontFamily: 'Menlo',
                        color: p.text2,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 24),

              // Product & Architecture Details
              Material(
                color: p.surface,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: BorderSide(color: p.border),
                ),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    _AboutInfoRow(
                      p: p,
                      icon: Icons.hub_outlined,
                      title: l.t('通信内核', 'Relay Engine'),
                      value: c.sdkVersion.isNotEmpty
                          ? 'Astro IM · im_net_sdk ${c.sdkVersion}'
                          : 'Astro IM Relay',
                    ),
                    Divider(height: 1, color: p.border),
                    _AboutInfoRow(
                      p: p,
                      icon: Icons.auto_awesome_outlined,
                      title: l.t('支持工具', 'Supported Agents'),
                      value: 'Antigravity · Codex · DSH · Grok Build · WorkBuddy · Qwen',
                    ),
                    Divider(height: 1, color: p.border),
                    _AboutInfoRow(
                      p: p,
                      icon: Icons.verified_user_outlined,
                      title: l.t('隐私与安全', 'Privacy & Security'),
                      value: l.t(
                        '零自有业务后端 · 端到端加密中转 · 本地电脑为唯一事实源',
                        'Zero custom backend · E2EE relay · Local desktop as source of truth',
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),

              // Useful Links & Actions
              Material(
                color: p.surface,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: BorderSide(color: p.border),
                ),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    ListTile(
                      leading: Icon(Icons.code_rounded, size: 19, color: p.accent),
                      title: Text(
                        l.t('项目主页与开源仓库', 'Project Repository'),
                        style: TextStyle(fontSize: 14, color: p.text),
                      ),
                      subtitle: Text(
                        _repoUrl,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, fontFamily: 'Menlo', color: p.text3),
                      ),
                      trailing: Icon(Icons.copy_rounded, size: 16, color: p.text3),
                      onTap: () => _copy(
                        context,
                        p,
                        _repoUrl,
                        l.t('已复制项目仓库链接', 'Copied repository URL'),
                      ),
                    ),
                    Divider(height: 1, color: p.border),
                    ListTile(
                      leading: Icon(Icons.terminal_rounded, size: 19, color: p.accent),
                      title: Text(
                        l.t('复制电脑端安装命令', 'Copy Desktop Install Command'),
                        style: TextStyle(fontSize: 14, color: p.text),
                      ),
                      subtitle: Text(
                        l.t(
                          '在新电脑终端执行即可安装或更新 Connector',
                          'Run in a desktop terminal to install or update Connector',
                        ),
                        style: TextStyle(fontSize: 12, color: p.text3),
                      ),
                      trailing: Icon(Icons.copy_rounded, size: 16, color: p.text3),
                      onTap: () => _copy(
                        context,
                        p,
                        _kInstallAgentPrompt,
                        l.t('已复制电脑端安装命令', 'Copied desktop install command'),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 28),
              Center(
                child: Text(
                  '© 2026 Agent-Pocket · ${l.appName}',
                  style: TextStyle(fontSize: 11.5, color: p.text3),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AboutInfoRow extends StatelessWidget {
  final _PocketPalette p;
  final IconData icon;
  final String title;
  final String value;

  const _AboutInfoRow({
    required this.p,
    required this.icon,
    required this.title,
    required this.value,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(icon, size: 18, color: p.text2),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500, color: p.text),
                ),
                const SizedBox(height: 2.5),
                Text(
                  value,
                  style: TextStyle(fontSize: 12, height: 1.4, color: p.text3),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
