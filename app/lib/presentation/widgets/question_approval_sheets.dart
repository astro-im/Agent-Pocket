part of '../../main.dart';

class _QuestionBubbleCard extends StatefulWidget {
  final ChatEntry entry;
  final String toolId;
  final _PocketPalette palette;
  final bool includeAvatarRow;
  final Future<void> Function(String answer, List<String>? selectedOptions) onSubmit;

  const _QuestionBubbleCard({
    super.key,
    required this.entry,
    required this.toolId,
    required this.palette,
    this.includeAvatarRow = true,
    required this.onSubmit,
  });

  @override
  State<_QuestionBubbleCard> createState() => _QuestionBubbleCardState();
}

class _QuestionBubbleCardState extends State<_QuestionBubbleCard> {
  final Set<String> _picked = <String>{};
  bool _showCustomInput = false;
  final TextEditingController _customCtrl = TextEditingController();

  @override
  void dispose() {
    _customCtrl.dispose();
    super.dispose();
  }

  void _submitMultiOrCustom() {
    _dismissKeyboard();
    final custom = _customCtrl.text.trim();
    final parts = <String>[..._picked];
    if (custom.isNotEmpty) {
      parts.add(custom);
    }
    if (parts.isEmpty) return;
    widget.onSubmit(parts.join('；'), parts);
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.entry;
    final p = widget.palette;
    final unanswered = m.selectedOption == null;
    final readOnlyDesktopPrompt = !m.canReplyRemotely;
    final isMulti = m.isMultiSelect;

    final card = Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: const BorderRadius.only(
          topLeft: Radius.circular(5),
          topRight: Radius.circular(14),
          bottomLeft: Radius.circular(14),
          bottomRight: Radius.circular(14),
        ),
        border: Border.all(
          color: unanswered ? p.warning.withValues(alpha: 0.55) : p.border,
        ),
      ),
      child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(
                        unanswered ? Icons.help_outline_rounded : Icons.check_circle_rounded,
                        size: 16,
                        color: unanswered ? p.warning : p.success,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        unanswered
                            ? (readOnlyDesktopPrompt
                                ? '等待电脑端窗口选择'
                                : (isMulti ? '等待你的选择（可多选）' : '等待你的选择'))
                            : ((m.selectedOption == '已在电脑端处理' || readOnlyDesktopPrompt)
                                ? '已在电脑端处理'
                                : '已提交选择'),
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: unanswered ? p.warning : p.success,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(m.text, style: TextStyle(fontSize: 14, height: 1.45, color: p.text)),
                  const SizedBox(height: 10),
                  ...m.options.map((opt) {
                    final answered = !unanswered;
                    final chosen = answered
                        ? (m.selectedOption == opt || m.selectedOptions.contains(opt))
                        : _picked.contains(opt);
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          alignment: Alignment.centerLeft,
                          backgroundColor: chosen ? p.accentSoft : p.surface2,
                          side: BorderSide(color: chosen ? p.accent : p.border),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        ),
                        onPressed: (answered || readOnlyDesktopPrompt)
                            ? null
                            : () {
                                if (isMulti) {
                                  setState(() {
                                    if (_picked.contains(opt)) {
                                      _picked.remove(opt);
                                    } else {
                                      _picked.add(opt);
                                    }
                                  });
                                } else {
                                  widget.onSubmit(opt, [opt]);
                                }
                              },
                        child: Row(
                          children: [
                            if (isMulti) ...[
                              Icon(
                                chosen
                                    ? Icons.check_box_rounded
                                    : Icons.check_box_outline_blank_rounded,
                                size: 18,
                                color: chosen ? p.accent : p.text3,
                              ),
                              const SizedBox(width: 8),
                            ],
                            Expanded(
                              child: Text(
                                opt,
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: chosen ? FontWeight.w600 : FontWeight.w400,
                                  color: chosen
                                      ? p.accent
                                      : (answered ? p.text3 : p.text),
                                ),
                              ),
                            ),
                            if (!isMulti && chosen) ...[
                              const SizedBox(width: 8),
                              Icon(Icons.check_circle_rounded, size: 16, color: p.accent),
                            ],
                          ],
                        ),
                      ),
                    );
                  }),
                  if (unanswered && !readOnlyDesktopPrompt && m.allowCustom) ...[
                    if (!_showCustomInput)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          icon: Icon(Icons.edit_outlined, size: 14, color: p.text2),
                          label: Text(
                            '自定义回复',
                            style: TextStyle(fontSize: 12.5, color: p.text2),
                          ),
                          onPressed: () => setState(() => _showCustomInput = true),
                        ),
                      )
                    else ...[
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _customCtrl,
                              style: TextStyle(fontSize: 13.5, color: p.text),
                              decoration: InputDecoration(
                                hintText: '输入你的自定义选择或说明…',
                                hintStyle: TextStyle(fontSize: 13, color: p.text3),
                                isDense: true,
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 9,
                                ),
                                filled: true,
                                fillColor: p.surface2,
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(10),
                                  borderSide: BorderSide(color: p.border),
                                ),
                                enabledBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(10),
                                  borderSide: BorderSide(color: p.border),
                                ),
                              ),
                              onChanged: (_) => setState(() {}),
                              onSubmitted: (_) {
                                if (!isMulti) _submitMultiOrCustom();
                              },
                            ),
                          ),
                          if (!isMulti) ...[
                            const SizedBox(width: 6),
                            FilledButton(
                              style: FilledButton.styleFrom(
                                backgroundColor: p.accent,
                                foregroundColor: Colors.white,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 10,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10),
                                ),
                              ),
                              onPressed: _submitMultiOrCustom,
                              child: const Text('发送', style: TextStyle(fontSize: 13)),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ],
                  if (unanswered && !readOnlyDesktopPrompt && isMulti) ...[
                    const SizedBox(height: 8),
                    FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: p.accent,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                        padding: const EdgeInsets.symmetric(vertical: 10),
                      ),
                      onPressed: (_picked.isEmpty && _customCtrl.text.trim().isEmpty)
                          ? null
                          : _submitMultiOrCustom,
                      child: Text(
                        _picked.isEmpty
                            ? '提交选择'
                            : '提交已选 (${_picked.length} 项)',
                        style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                  if (!unanswered &&
                      m.selectedOption != null &&
                      m.selectedOption != '已在电脑端处理') ...[
                    Builder(builder: (_) {
                      final extraParts = m.selectedOptions.isNotEmpty
                          ? m.selectedOptions
                              .where((x) => !m.options.contains(x))
                              .toList()
                          : (m.options.contains(m.selectedOption)
                              ? const <String>[]
                              : <String>[m.selectedOption!]);
                      if (extraParts.isEmpty) return const SizedBox.shrink();
                      return Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          '已选回复：${extraParts.join('；')}',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w500,
                            color: p.accent,
                          ),
                        ),
                      );
                    }),
                  ],
                  if (unanswered && readOnlyDesktopPrompt)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        '此提问由电脑端发起并正停在桌面弹窗中，请在电脑上点选后继续在本会话聊天',
                        style: TextStyle(fontSize: 11.5, color: p.text3),
                      ),
                    ),
                ],
              ),
    );
    if (!widget.includeAvatarRow) return card;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: _ToolAvatar(
              toolId: widget.toolId,
              size: 28,
              p: p,
              status: unanswered ? _ToolStatusKind.needsYou : _ToolStatusKind.none,
              showStatusDot: unanswered,
              ringColor: unanswered ? p.warning : null,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(child: card),
        ],
      ),
    );
  }
}

bool _hasApprovalSheetContent(ChatEntry entry) {
  return entry.approvalActionTitle.trim().isNotEmpty ||
      entry.approvalCommand.trim().isNotEmpty ||
      entry.approvalReason.trim().isNotEmpty ||
      entry.approvalDetail.trim().isNotEmpty ||
      entry.text.trim().isNotEmpty;
}

String _resolvedApprovalToastText(ChatEntry entry, PocketSession? session) {
  if (entry.approvalDecision == 'auto_handled' ||
      session?.permissionMode == 'auto') {
    return '该授权已自动处理';
  }
  if (entry.approvalDecision == 'handled_on_desktop') {
    return '该授权已在电脑端处理';
  }
  return '该授权已自动处理';
}

Future<void> _showApprovalDecisionSheet(
  BuildContext context, {
  required PocketController ctrl,
  required _PocketPalette palette,
  required ChatEntry entry,
  required PocketSession? session,
}) async {
  if (entry.approvalDecision != null || !_hasApprovalSheetContent(entry)) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(_resolvedApprovalToastText(entry, session)),
          duration: const Duration(seconds: 2),
        ),
      );
    return;
  }
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: palette.sheetBg,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (ctx) => _ApprovalDecisionSheet(
      ctrl: ctrl,
      palette: palette,
      entry: entry,
      session: session,
    ),
  );
}

class _ApprovalDecisionSheet extends StatefulWidget {
  final PocketController ctrl;
  final _PocketPalette palette;
  final ChatEntry entry;
  final PocketSession? session;

  const _ApprovalDecisionSheet({
    required this.ctrl,
    required this.palette,
    required this.entry,
    required this.session,
  });

  @override
  State<_ApprovalDecisionSheet> createState() => _ApprovalDecisionSheetState();
}

class _ApprovalDecisionSheetState extends State<_ApprovalDecisionSheet> {
  bool _showDetail = false;
  bool _highRiskConfirmed = false;
  bool _submittingLocal = false;
  Timer? _countdownTimer;

  void _onControllerChanged() {
    if (!mounted || _submittingLocal) return;
    if (widget.entry.approvalDecision != null) {
      final toastText = _resolvedApprovalToastText(widget.entry, widget.session);
      final messenger = ScaffoldMessenger.maybeOf(context);
      Navigator.of(context).maybePop();
      messenger
        ?..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(toastText),
            duration: const Duration(seconds: 2),
          ),
        );
    } else {
      setState(() {});
    }
  }

  @override
  void initState() {
    super.initState();
    widget.ctrl.addListener(_onControllerChanged);
    if (widget.entry.approvalExpiresAtMs > 0) {
      _countdownTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() {});
      });
    }
  }

  @override
  void dispose() {
    widget.ctrl.removeListener(_onControllerChanged);
    _countdownTimer?.cancel();
    super.dispose();
  }

  String _remainingText() {
    final exp = widget.entry.approvalExpiresAtMs;
    if (exp <= 0) return '';
    final diffMs = exp - DateTime.now().millisecondsSinceEpoch;
    if (diffMs <= 0) return '已超时（默认拒绝）';
    final sec = diffMs ~/ 1000;
    final mm = (sec ~/ 60).toString().padLeft(2, '0');
    final ss = (sec % 60).toString().padLeft(2, '0');
    return '剩余 $mm:$ss';
  }

  Future<void> _decide(String decision) async {
    _submittingLocal = true;
    await widget.ctrl.submitApprovalDecision(widget.entry, decision);
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final m = widget.entry;
    final s = widget.session;
    final isHigh = m.approvalRisk == 'high';
    final riskColor =
        isHigh ? p.danger : (m.approvalRisk == 'low' ? p.success : p.warning);
    final riskLabel = isHigh
        ? '风险 高'
        : (m.approvalRisk == 'low' ? '风险 低' : '风险 中');
    final remaining = _remainingText();
    final isExpired = m.approvalExpiresAtMs > 0 &&
        m.approvalExpiresAtMs <= DateTime.now().millisecondsSinceEpoch;

    Widget metaRow(String k, String v) {
      if (v.trim().isEmpty) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 56,
              child: Text(k, style: TextStyle(fontSize: 12.5, color: p.text3)),
            ),
            Expanded(
              child: Text(
                v,
                style: TextStyle(fontSize: 12.5, color: p.text, height: 1.35),
              ),
            ),
          ],
        ),
      );
    }

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          18,
          12,
          18,
          16 + MediaQuery.of(context).viewInsets.bottom,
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
              Row(
                children: [
                  Text(
                    m.canReplyRemotely ? '需要你的批准' : '请在电脑端确认授权',
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      color: p.text,
                    ),
                  ),
                  const Spacer(),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                    decoration: BoxDecoration(
                      color: riskColor.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(99),
                    ),
                    child: Text(
                      riskLabel,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: riskColor,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                m.approvalActionTitle.isNotEmpty ? m.approvalActionTitle : m.text,
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w600,
                  color: p.text,
                ),
              ),
              if (m.approvalCommand.isNotEmpty) ...[
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: p.codeBg,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: p.border),
                  ),
                  child: SelectableText(
                    m.approvalCommand,
                    style: TextStyle(
                      fontFamily: 'Menlo',
                      fontSize: 12.5,
                      height: 1.4,
                      color: p.text,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 14),
              metaRow('项目', s?.projectName ?? ''),
              metaRow('会话', s?.title ?? ''),
              metaRow(
                '电脑',
                s?.machineName.isNotEmpty == true
                    ? s!.machineName
                    : (widget.ctrl.pairedHostName ?? ''),
              ),
              metaRow('工具', s != null ? _toolDisplayName(s.toolId) : ''),
              metaRow('位置', m.approvalCwd),
              metaRow('影响', m.approvalImpact),
              metaRow('原因', m.approvalReason),
              metaRow('超时', remaining),
              if (m.approvalDetail.isNotEmpty) ...[
                const SizedBox(height: 6),
                InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () => setState(() => _showDetail = !_showDetail),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      color: p.surface2,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: p.border),
                    ),
                    child: Row(
                      children: [
                        Text(
                          '查看完整参数 / 详情',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w500,
                            color: p.text2,
                          ),
                        ),
                        const Spacer(),
                        Icon(
                          _showDetail
                              ? Icons.keyboard_arrow_up_rounded
                              : Icons.keyboard_arrow_down_rounded,
                          size: 18,
                          color: p.text3,
                        ),
                      ],
                    ),
                  ),
                ),
                if (_showDetail) ...[
                  const SizedBox(height: 6),
                  Container(
                    constraints: const BoxConstraints(maxHeight: 200),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: p.codeBg,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: p.border),
                    ),
                    child: SingleChildScrollView(
                      child: SelectableText(
                        m.approvalDetail,
                        style: TextStyle(
                          fontFamily: 'Menlo',
                          fontSize: 11.5,
                          height: 1.35,
                          color: p.text2,
                        ),
                      ),
                    ),
                  ),
                ],
              ],
              if (!m.canReplyRemotely) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: p.warning.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: p.warning.withValues(alpha: 0.35)),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.desktop_windows_rounded, size: 18, color: p.warning),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '该操作由电脑端原生安全弹窗触发，上游未提供远程提交接口。请在电脑窗口完成确认或拒绝，处理后手机端会自动同步状态。',
                          style: TextStyle(fontSize: 12.5, color: p.text, height: 1.45),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: p.text,
                    side: BorderSide(color: p.border),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('知道了', style: TextStyle(fontWeight: FontWeight.w600)),
                ),
              ] else ...[
                if (isHigh) ...[
                  const SizedBox(height: 10),
                  CheckboxListTile(
                    value: _highRiskConfirmed,
                    onChanged: (v) => setState(() => _highRiskConfirmed = v == true),
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    activeColor: p.danger,
                    title: Text(
                      '我已确认此高风险操作的影响，允许仅本次执行',
                      style: TextStyle(fontSize: 12.5, color: p.danger),
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: p.danger,
                          side: BorderSide(color: p.danger.withValues(alpha: 0.5)),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          padding: const EdgeInsets.symmetric(vertical: 12),
                        ),
                        onPressed: () => _decide('deny'),
                        child: const Text('拒绝', style: TextStyle(fontWeight: FontWeight.w600)),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: isHigh ? p.danger : p.accent,
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          padding: const EdgeInsets.symmetric(vertical: 12),
                        ),
                        onPressed: (isExpired || (isHigh && !_highRiskConfirmed))
                            ? null
                            : () => _decide('allow_once'),
                        child: const Text(
                          '仅本次允许',
                          style: TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                if (!isHigh)
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: p.accent,
                      side: BorderSide(color: p.accent.withValues(alpha: 0.45)),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      padding: const EdgeInsets.symmetric(vertical: 11),
                    ),
                    onPressed: isExpired ? null : () => _decide('allow_session'),
                    child: const Text('本任务允许（中低风险不再询问）'),
                  )
                else
                  TextButton(
                    style: TextButton.styleFrom(foregroundColor: p.text2),
                    onPressed: () => _decide('abort'),
                    child: const Text('中断当前任务'),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

