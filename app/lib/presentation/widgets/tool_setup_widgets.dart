part of '../../main.dart';

bool _supportsRemoteLogin(ToolBadge tool) {
  if (tool.state != 'needs_setup') return false;
  final hint = tool.fixHint;
  if (tool.id == 'cursor') {
    if (hint.contains('cursor.com/install')) return false;
    return hint.contains('agent.cmd login') ||
        hint.contains('agent login') ||
        tool.detail.contains('尚未授权登录');
  }
  if (tool.id == 'qwen') {
    return hint.contains(' login') || tool.detail.contains('尚未授权登录');
  }
  if (tool.id == 'workbuddy') {
    return hint.contains('/login') || tool.detail.contains('/login');
  }
  if (tool.id == 'opencode') {
    return hint.contains('auth login') || tool.detail.contains('尚未登录');
  }
  return false;
}

bool _isLegacyCursorSwitchHint(ToolBadge tool) {
  if (tool.id != 'cursor') return false;
  final hint = tool.fixHint.trim();
  return hint.contains('Grok Build') || tool.detail.contains('旧版 Cursor');
}

String _buildAiSetupPrompt(ToolBadge tool) {
  final hint = tool.fixHint.trim();
  if (tool.id == 'cursor') {
    if (_isLegacyCursorSwitchHint(tool)) {
      return hint.isNotEmpty
          ? hint
          : '请改用 Grok Build 桌面端（不要使用旧版 Cursor），安装并登录 Grok Build 后即可与手机实时联动';
    }
    final isWin = hint.contains('win32=true') ||
        hint.contains('agent.cmd') ||
        hint.contains('PowerShell');
    if (hint.contains('cursor.com/install')) {
      if (isWin) {
        return "帮我在当前 Windows 电脑安装并授权登录 Grok Build (Cursor) 命令行："
            "先在 PowerShell 执行 irm 'https://cursor.com/install?win32=true' | iex 安装 agent.cmd，"
            "再执行 agent.cmd login 弹出浏览器授权页（如未自动弹出请把授权链接发给我），"
            "等我点完授权后帮我运行 agent.cmd status 确认已就绪。";
      }
      return '帮我在当前电脑安装并授权登录 Grok Build (Cursor) 命令行：'
          '先在终端执行 curl -fsS https://cursor.com/install | bash 安装 agent，'
          '再执行 agent login 弹出浏览器授权页（如未自动弹出请把授权链接发给我），'
          '等我点完授权后帮我运行 agent status 确认已就绪。';
    }
    if (hint.contains('agent.cmd login') ||
        hint.contains('agent login') ||
        tool.detail.contains('尚未授权登录')) {
      if (isWin) {
        return '帮我在当前 Windows 电脑完成 Grok Build (Cursor) 命令行授权登录：'
            '定位并执行 agent.cmd login 弹出浏览器授权页（如未自动弹出请把授权链接发给我），'
            '等我点完授权后运行 agent.cmd status 确认已登录。';
      }
      return '帮我在当前电脑完成 Grok Build (Cursor) 命令行授权登录：'
          '执行 agent login 弹出浏览器授权页（如未自动弹出请把授权链接发给我），'
          '等我点完授权后运行 agent status 确认已登录。';
    }
  }
  if (tool.id == 'qwen') {
    return '帮我在当前电脑完成千问（QwenWorkCN）内置命令行引擎的登录授权：'
        '执行 ${hint.isNotEmpty ? hint : "qoderclicn login"} 弹出浏览器授权页（如未自动弹出请把授权链接发给我），'
        '等我点完授权后运行 status 确认已登录。';
  }
  if (tool.id == 'workbuddy') {
    return '帮我在当前电脑完成腾讯 WorkBuddy 命令行引擎的登录授权：'
        '${hint.isNotEmpty ? hint : "启动 WorkBuddy CLI 并输入 /login 完成浏览器授权"}，'
        '授权完成后告诉我结果。';
  }
  if (tool.id == 'opencode') {
    return '帮我在当前电脑完成 OpenCode 的安装与模型凭证授权：'
        '${hint.isNotEmpty ? hint : "在终端执行 opencode auth login 完成登录或配置 API Key"}，'
        '完成后运行 opencode auth list 确认已就绪。';
  }
  final name = _toolDisplayName(tool.id);
  final detailPart = tool.detail.trim().isNotEmpty ? '当前状态是「${tool.detail.trim()}」，' : '';
  final hintPart = hint.isNotEmpty ? '请按以下提示处理：$hint。' : '请帮我检查并修复它的本地配置。';
  return '帮我在当前电脑完成 $name 的就绪配置：$detailPart$hintPart完成后告诉我结果。';
}

class _ToolRecheckButton extends StatefulWidget {
  final ToolBadge tool;
  final _PocketPalette p;
  final String label;
  final bool syncing;
  final VoidCallback onRecheck;

  const _ToolRecheckButton({
    required this.tool,
    required this.p,
    required this.label,
    required this.syncing,
    required this.onRecheck,
  });

  @override
  State<_ToolRecheckButton> createState() => _ToolRecheckButtonState();
}

class _ToolRecheckButtonState extends State<_ToolRecheckButton> {
  bool _waiting = false;
  bool _sawSyncing = false;
  String _beforeState = '';
  Timer? _startTimer;
  Timer? _timeoutTimer;

  @override
  void dispose() {
    _startTimer?.cancel();
    _timeoutTimer?.cancel();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant _ToolRecheckButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_waiting) return;
    if (widget.syncing) {
      _sawSyncing = true;
      _startTimer?.cancel();
      return;
    }
    if (_sawSyncing || widget.tool.state != _beforeState) {
      _finishWithResult();
    }
  }

  void _trigger() {
    if (_waiting) return;
    HapticFeedback.lightImpact();
    setState(() {
      _waiting = true;
      _sawSyncing = widget.syncing;
      _beforeState = widget.tool.state;
    });
    widget.onRecheck();
    _startTimer?.cancel();
    _startTimer = Timer(const Duration(milliseconds: 1200), () {
      if (!mounted || !_waiting || _sawSyncing) return;
      _finishWithCustomToast('已触发复检，如电脑离线请先恢复连接');
    });
    _timeoutTimer?.cancel();
    _timeoutTimer = Timer(const Duration(seconds: 8), () {
      if (!mounted || !_waiting) return;
      _finishWithResult();
    });
  }

  void _finishWithCustomToast(String msg) {
    _startTimer?.cancel();
    _timeoutTimer?.cancel();
    if (!mounted) return;
    setState(() {
      _waiting = false;
      _sawSyncing = false;
    });
    _showOverlayToast(context, widget.p, msg);
  }

  void _finishWithResult() {
    final t = widget.tool;
    final name = _toolDisplayName(t.id);
    String msg;
    if (t.state == 'ready') {
      msg = '$name 已就绪';
    } else if (t.state != _beforeState) {
      final label = t.isNotRunning ? '未启动' : (t.isNotInstalled ? '未安装' : '待补齐');
      msg = '复检完成：$name 当前为「$label」';
    } else if (t.isNotRunning) {
      msg = '复检完成：$name 桌面端仍未启动';
    } else if (t.isNotInstalled) {
      msg = '复检完成：暂未检测到 $name';
    } else {
      final rawDetail = t.detail.trim();
      final brief = rawDetail.length > 28 ? '${rawDetail.substring(0, 28)}…' : rawDetail;
      msg = brief.isNotEmpty ? '复检完成：仍未就绪（$brief）' : '复检完成：$name 仍未就绪';
    }
    _finishWithCustomToast(msg);
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.p;
    final busy = _waiting || widget.syncing;
    return Material(
      color: busy ? p.accentSoft : p.surface2,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(color: busy ? p.accent.withValues(alpha: 0.45) : p.border),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: busy ? null : _trigger,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5.5),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (busy) ...[
                SizedBox(
                  width: 12,
                  height: 12,
                  child: CircularProgressIndicator(
                    strokeWidth: 1.8,
                    color: p.accent,
                  ),
                ),
                const SizedBox(width: 5),
                Text(
                  '复检中…',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: p.accent,
                  ),
                ),
              ] else ...[
                Icon(Icons.refresh_rounded, size: 14, color: p.accent),
                const SizedBox(width: 4),
                Text(
                  widget.label,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: p.accent,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _ToolSetupCard extends StatelessWidget {
  final ToolBadge tool;
  final _PocketPalette p;
  final bool compact;
  final bool launching;
  final VoidCallback? onLaunch;
  final bool loggingIn;
  final VoidCallback? onLogin;
  final bool rechecking;
  final VoidCallback? onRecheck;

  const _ToolSetupCard({
    required this.tool,
    required this.p,
    this.compact = false,
    this.launching = false,
    this.onLaunch,
    this.loggingIn = false,
    this.onLogin,
    this.rechecking = false,
    this.onRecheck,
  });

  @override
  Widget build(BuildContext context) {
    if (tool.isNotInstalled) {
      return Container(
        padding: EdgeInsets.all(compact ? 11 : 13),
        decoration: BoxDecoration(
          color: p.surface2,
          borderRadius: BorderRadius.circular(11),
          border: Border.all(color: p.border),
        ),
        child: Row(
          children: [
            Icon(Icons.download_for_offline_outlined, size: 16, color: p.text3),
            const SizedBox(width: 7),
            Expanded(
              child: Text(
                '${_toolDisplayName(tool.id)} 当前未在电脑安装（安装后约 8 秒自动识别，原有历史记录仅可读）',
                style: TextStyle(fontSize: 12, height: 1.4, color: p.text2),
              ),
            ),
            if (onRecheck != null) ...[
              const SizedBox(width: 8),
              _ToolRecheckButton(
                tool: tool,
                p: p,
                label: '刷新',
                syncing: rechecking,
                onRecheck: onRecheck!,
              ),
            ],
          ],
        ),
      );
    }

    if (tool.isNotRunning) {
      return Container(
        padding: EdgeInsets.all(compact ? 11 : 13),
        decoration: BoxDecoration(
          color: p.surface2,
          borderRadius: BorderRadius.circular(11),
          border: Border.all(color: p.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.power_settings_new_rounded, size: 16, color: p.text2),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '${_toolDisplayName(tool.id)} 桌面端未启动',
                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: p.text),
                  ),
                ),
              ],
            ),
            if (tool.detail.isNotEmpty) ...[
              const SizedBox(height: 5),
              Text(
                tool.detail,
                style: TextStyle(fontSize: 12, height: 1.4, color: p.text2),
              ),
            ],
            const SizedBox(height: 9),
            Row(
              children: [
                if (onLaunch != null)
                  GestureDetector(
                    onTap: launching ? null : onLaunch,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                      decoration: BoxDecoration(
                        color: launching ? p.accentSoft : p.accent,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (launching) ...[
                            SizedBox(
                              width: 12,
                              height: 12,
                              child: CircularProgressIndicator(
                                strokeWidth: 1.8,
                                color: p.accent,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              '正在启动…',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: p.accent,
                              ),
                            ),
                          ] else ...[
                            const Icon(Icons.play_arrow_rounded, size: 15, color: Colors.white),
                            const SizedBox(width: 4),
                            const Text(
                              '在电脑上打开',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: Colors.white,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                const Spacer(),
                if (onRecheck != null)
                  _ToolRecheckButton(
                    tool: tool,
                    p: p,
                    label: '刷新状态',
                    syncing: rechecking,
                    onRecheck: onRecheck!,
                  ),
              ],
            ),
          ],
        ),
      );
    }

    final canRemoteLogin = _supportsRemoteLogin(tool) && onLogin != null;
    final aiPrompt = _buildAiSetupPrompt(tool);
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
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                color: p.codeBg,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: p.border),
              ),
              child: SelectableText(
                tool.fixHint,
                style: TextStyle(fontFamily: 'Menlo', fontSize: 11.5, color: p.text),
              ),
            ),
          ],
          const SizedBox(height: 9),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (canRemoteLogin)
                GestureDetector(
                  onTap: loggingIn ? null : onLogin,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                    decoration: BoxDecoration(
                      color: loggingIn ? p.accentSoft : p.accent,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (loggingIn) ...[
                          SizedBox(
                            width: 12,
                            height: 12,
                            child: CircularProgressIndicator(
                              strokeWidth: 1.8,
                              color: p.accent,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            '正在发起授权…',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: p.accent,
                            ),
                          ),
                        ] else ...[
                          const Icon(Icons.login_rounded, size: 14, color: Colors.white),
                          const SizedBox(width: 5),
                          const Text(
                            '一键在电脑发起授权',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: Colors.white,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              GestureDetector(
                onTap: () {
                  Clipboard.setData(ClipboardData(text: aiPrompt));
                  HapticFeedback.lightImpact();
                  _showOverlayToast(
                    context,
                    p,
                    _isLegacyCursorSwitchHint(tool)
                        ? '已复制 · 请按提示安装并登录 Grok Build'
                        : '已复制 · 直接粘给电脑里的 AI 执行',
                  );
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: p.surface2,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: p.border),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        _isLegacyCursorSwitchHint(tool)
                            ? Icons.copy_rounded
                            : Icons.auto_awesome_rounded,
                        size: 13,
                        color: p.accent,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        _isLegacyCursorSwitchHint(tool) ? '复制处理指引' : '复制给 AI 执行',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w500,
                          color: p.accent,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          if (onRecheck != null) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Text(
                    canRemoteLogin
                        ? '点上方按钮后在电脑浏览器点「授权」，会自动刷新'
                        : '在电脑处理完成后点右侧复检即可生效',
                    style: TextStyle(fontSize: 11.5, color: p.text3),
                  ),
                ),
                const SizedBox(width: 8),
                _ToolRecheckButton(
                  tool: tool,
                  p: p,
                  label: '已处理，复检',
                  syncing: rechecking,
                  onRecheck: onRecheck!,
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
                            n.isApproval
                                ? Icons.verified_user_outlined
                                : (n.isQuestion
                                    ? Icons.help_outline_rounded
                                    : Icons.chat_bubble_outline_rounded),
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

class _ToolRow extends StatelessWidget {
  final ToolBadge tool;
  final _PocketPalette p;
  final bool launching;
  final VoidCallback? onLaunch;
  final bool loggingIn;
  final VoidCallback? onLogin;
  final bool rechecking;
  final VoidCallback? onRecheck;

  const _ToolRow({
    required this.tool,
    required this.p,
    this.launching = false,
    this.onLaunch,
    this.loggingIn = false,
    this.onLogin,
    this.rechecking = false,
    this.onRecheck,
  });

  @override
  Widget build(BuildContext context) {
    final ok = tool.state == 'ready';
    final notRunning = tool.isNotRunning;
    final notInstalled = tool.isNotInstalled;
    final statusLabel = ok
        ? '就绪'
        : (notRunning ? '未启动' : (notInstalled ? '未安装' : '待补齐'));
    final statusColor = ok
        ? p.success
        : ((notRunning || notInstalled) ? p.text3 : p.warning);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _ToolAvatar(
                toolId: tool.id,
                size: 28,
                p: p,
                status: ok
                    ? _ToolStatusKind.ready
                    : ((notRunning || notInstalled)
                        ? _ToolStatusKind.notRunning
                        : _ToolStatusKind.needsSetup),
                showStatusDot: !notInstalled,
                dimmed: !ok,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  _toolDisplayName(tool.id),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                    color: notInstalled ? p.text3 : p.text,
                  ),
                ),
              ),
              if (!notInstalled || tool.sessionCount > 0) ...[
                Text(
                  '${tool.sessionCount} 会话',
                  style: TextStyle(fontSize: 11.5, color: p.text3),
                ),
                const SizedBox(width: 8),
              ],
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7.5, vertical: 2.5),
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: p.isDark ? 0.16 : 0.10),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  statusLabel,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: statusColor,
                  ),
                ),
              ),
            ],
          ),
          if (!ok && !notInstalled) ...[
            const SizedBox(height: 8),
            _ToolSetupCard(
              tool: tool,
              p: p,
              compact: true,
              launching: launching,
              onLaunch: onLaunch,
              loggingIn: loggingIn,
              onLogin: onLogin,
              rechecking: rechecking,
              onRecheck: onRecheck,
            ),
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

