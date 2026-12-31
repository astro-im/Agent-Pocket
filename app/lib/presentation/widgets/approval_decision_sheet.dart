part of '../../main.dart';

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

List<({String id, String label})> _resolveApprovalChoiceOptions(ChatEntry entry) {
  const radioIds = {'allow_once', 'allow_command', 'allow_session', 'deny'};
  final parsed = <({String id, String label})>[];
  for (final spec in entry.options) {
    final sep = spec.indexOf('::');
    if (sep <= 0) continue;
    final id = spec.substring(0, sep).trim();
    final label = spec.substring(sep + 2).trim();
    if (radioIds.contains(id) && label.isNotEmpty) {
      parsed.add((id: id, label: label));
    }
  }
  if (parsed.isNotEmpty) return parsed;

  final compactCmd = entry.approvalCommand.replaceAll(RegExp(r'\s+'), ' ').trim();
  final preview = compactCmd.length > 68
      ? '${compactCmd.substring(0, 65)}...'
      : compactCmd;
  final allowCmdLabel = preview.isNotEmpty
      ? '是，并在此对话中始终允许“$preview”'
      : '是，并在此对话中始终允许此操作';
  return <({String id, String label})>[
    (id: 'allow_once', label: '是，仅允许这一次'),
    (id: 'allow_command', label: allowCmdLabel),
    (id: 'allow_session', label: '是，并在此对话中自动允许常规操作'),
    (id: 'deny', label: '否（告诉智能体接下来该做什么）'),
  ];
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
  String _selectedDecision = 'allow_once';
  final TextEditingController _denyReasonCtrl = TextEditingController();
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
    final choices = _resolveApprovalChoiceOptions(widget.entry);
    if (choices.isNotEmpty) {
      _selectedDecision = choices.first.id;
    }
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
    _denyReasonCtrl.dispose();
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

  Future<void> _decide(String decision, {String reason = ''}) async {
    _submittingLocal = true;
    await widget.ctrl.submitApprovalDecision(
      widget.entry,
      decision,
      reason: reason,
    );
    if (mounted) Navigator.of(context).pop();
  }

  Widget _buildMetaRow(_PocketPalette p, String k, String v) {
    if (v.trim().isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 52,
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

  Widget _buildChoiceTile({
    required _PocketPalette p,
    required int index,
    required String id,
    required String label,
  }) {
    final selected = _selectedDecision == id;
    final activeColor = id == 'deny' ? p.danger : p.accent;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: InkWell(
        key: ValueKey('apr_opt_$id'),
        borderRadius: BorderRadius.circular(11),
        onTap: () => setState(() => _selectedDecision = id),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: selected ? activeColor.withValues(alpha: 0.1) : p.surface2,
            borderRadius: BorderRadius.circular(11),
            border: Border.all(
              color: selected ? activeColor : p.border,
              width: selected ? 1.4 : 1,
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 20,
                height: 20,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: selected ? activeColor : p.surface,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: selected ? activeColor : p.border),
                ),
                child: Text(
                  '${index + 1}',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: selected ? Colors.white : p.text2,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  label,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.38,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    color: p.text,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDesktopOnlySection(_PocketPalette p) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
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
                  '该弹窗在手机接管前已在电脑端原生界面弹出，上游未公开外部点击接口。请先在电脑窗口完成本次确认，本会话后续操作已自动接管至手机端远程审批。',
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
      ],
    );
  }

  Widget _buildRemoteDecisionSection({
    required _PocketPalette p,
    required ChatEntry m,
    required bool isHigh,
    required bool isExpired,
  }) {
    final choices = _resolveApprovalChoiceOptions(m);
    final isAllowChoice = _selectedDecision != 'deny';
    final submitDisabled =
        isExpired || (isHigh && isAllowChoice && !_highRiskConfirmed);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 10),
        for (int i = 0; i < choices.length; i++)
          _buildChoiceTile(
            p: p,
            index: i,
            id: choices[i].id,
            label: choices[i].label,
          ),
        if (_selectedDecision == 'deny') ...[
          const SizedBox(height: 4),
          TextField(
            key: const ValueKey('apr_deny_reason_input'),
            controller: _denyReasonCtrl,
            minLines: 1,
            maxLines: 3,
            style: TextStyle(fontSize: 13, color: p.text),
            decoration: InputDecoration(
              hintText: '告诉智能体接下来该做什么（可选，如改用其他方式）',
              hintStyle: TextStyle(fontSize: 12.5, color: p.text3),
              filled: true,
              fillColor: p.surface2,
              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: BorderSide(color: p.border),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: BorderSide(color: p.danger),
              ),
            ),
          ),
          const SizedBox(height: 6),
        ],
        if (isHigh && isAllowChoice)
          CheckboxListTile(
            value: _highRiskConfirmed,
            onChanged: (v) => setState(() => _highRiskConfirmed = v == true),
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            activeColor: p.danger,
            title: Text(
              '我已确认此高风险操作的影响并同意执行',
              style: TextStyle(fontSize: 12.5, color: p.danger),
            ),
          ),
        const SizedBox(height: 8),
        Row(
          children: [
            TextButton(
              style: TextButton.styleFrom(
                foregroundColor: p.text2,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
              ),
              onPressed: () => _decide('abort'),
              child: const Text('中断任务', style: TextStyle(fontSize: 12.5)),
            ),
            const SizedBox(width: 6),
            OutlinedButton(
              key: const ValueKey('apr_skip_button'),
              style: OutlinedButton.styleFrom(
                foregroundColor: p.text,
                side: BorderSide(color: p.border),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              ),
              onPressed: isExpired ? null : () => _decide('skip'),
              child: const Text('跳过', style: TextStyle(fontWeight: FontWeight.w600)),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: FilledButton(
                key: const ValueKey('apr_submit_button'),
                style: FilledButton.styleFrom(
                  backgroundColor:
                      (_selectedDecision == 'deny' || isHigh) ? p.danger : p.accent,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                ),
                onPressed: submitDisabled
                    ? null
                    : () => _decide(
                          _selectedDecision,
                          reason: _selectedDecision == 'deny'
                              ? _denyReasonCtrl.text.trim()
                              : '',
                        ),
                child: const Text('提交', style: TextStyle(fontWeight: FontWeight.w600)),
              ),
            ),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final m = widget.entry;
    final s = widget.session;
    final isHigh = m.approvalRisk == 'high';
    final riskColor =
        isHigh ? p.danger : (m.approvalRisk == 'low' ? p.success : p.warning);
    final riskLabel =
        isHigh ? '风险 高' : (m.approvalRisk == 'low' ? '风险 低' : '风险 中');
    final remaining = _remainingText();
    final isExpired = m.approvalExpiresAtMs > 0 &&
        m.approvalExpiresAtMs <= DateTime.now().millisecondsSinceEpoch;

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
                    m.canReplyRemotely ? '需要你的审查允许' : '请在电脑端确认授权',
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
              const SizedBox(height: 10),
              Text(
                m.approvalActionTitle.isNotEmpty ? m.approvalActionTitle : m.text,
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w600,
                  color: p.text,
                ),
              ),
              if (m.approvalImpact.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  m.approvalImpact,
                  style: TextStyle(fontSize: 12.5, color: p.text2, height: 1.42),
                ),
              ],
              if (m.approvalCommand.isNotEmpty) ...[
                const SizedBox(height: 8),
                Container(
                  constraints: const BoxConstraints(maxHeight: 165),
                  padding: const EdgeInsets.all(11),
                  decoration: BoxDecoration(
                    color: p.codeBg,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: p.border),
                  ),
                  child: SingleChildScrollView(
                    child: SelectableText(
                      m.approvalCommand,
                      style: TextStyle(
                        fontFamily: 'Menlo',
                        fontSize: 12,
                        height: 1.4,
                        color: p.text,
                      ),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 12),
              _buildMetaRow(p, '项目', s?.projectName ?? ''),
              _buildMetaRow(p, '位置', m.approvalCwd),
              _buildMetaRow(p, '原因', m.approvalReason),
              _buildMetaRow(p, '超时', remaining),
              if (m.approvalDetail.isNotEmpty) ...[
                const SizedBox(height: 4),
                InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () => setState(() => _showDetail = !_showDetail),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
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
                    constraints: const BoxConstraints(maxHeight: 180),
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
              if (!m.canReplyRemotely)
                _buildDesktopOnlySection(p)
              else
                _buildRemoteDecisionSection(
                  p: p,
                  m: m,
                  isHigh: isHigh,
                  isExpired: isExpired,
                ),
            ],
          ),
        ),
      ),
    );
  }
}
