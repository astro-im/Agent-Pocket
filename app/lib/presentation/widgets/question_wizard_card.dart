part of '../../main.dart';

/// 多题分步作答向导卡片：一次只展示 1 题，支持单选/多选/自定义回复、
/// 上下题回退修改，全部选完后统一上报。
class _QuestionWizardCard extends StatefulWidget {
  final List<ChatEntry> entries;
  final String toolId;
  final _PocketPalette palette;
  final Future<void> Function(List<QuestionAnswerSubmission> answers) onSubmitAll;

  const _QuestionWizardCard({
    super.key,
    required this.entries,
    required this.toolId,
    required this.palette,
    required this.onSubmitAll,
  });

  @override
  State<_QuestionWizardCard> createState() => _QuestionWizardCardState();
}

class _QuestionWizardCardState extends State<_QuestionWizardCard> {
  int _stepIndex = 0;
  bool _submitting = false;
  final Map<int, Set<String>> _pickedByStep = <int, Set<String>>{};
  final Map<int, bool> _customOpenByStep = <int, bool>{};
  final Map<int, TextEditingController> _customCtrls = <int, TextEditingController>{};

  @override
  void didUpdateWidget(covariant _QuestionWizardCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_stepIndex >= widget.entries.length) {
      _stepIndex = math.max(0, widget.entries.length - 1);
    }
  }

  @override
  void dispose() {
    for (final c in _customCtrls.values) {
      c.dispose();
    }
    super.dispose();
  }

  TextEditingController _ctrlFor(int index) =>
      _customCtrls.putIfAbsent(index, TextEditingController.new);

  Set<String> _pickedFor(int index) =>
      _pickedByStep.putIfAbsent(index, () => <String>{});

  QuestionAnswerSubmission? _draftAnswerFor(int index) {
    final entry = widget.entries[index];
    if (entry.selectedOption != null) {
      final opts = entry.selectedOptions.isNotEmpty
          ? entry.selectedOptions
          : <String>[entry.selectedOption!];
      return QuestionAnswerSubmission(answer: entry.selectedOption!, selectedOptions: opts);
    }
    final picked = _pickedByStep[index] ?? const <String>{};
    final custom = _customCtrls[index]?.text.trim() ?? '';
    final parts = <String>[
      for (final opt in entry.options)
        if (picked.contains(opt)) opt,
      for (final p in picked)
        if (!entry.options.contains(p)) p,
      if (custom.isNotEmpty) custom,
    ];
    if (parts.isEmpty) return null;
    return QuestionAnswerSubmission(answer: parts.join('；'), selectedOptions: parts);
  }

  bool _isStepAnswered(int index) => _draftAnswerFor(index) != null;

  int get _answeredCount {
    int count = 0;
    for (int i = 0; i < widget.entries.length; i++) {
      if (_isStepAnswered(i)) count++;
    }
    return count;
  }

  bool get _allSubmitted => widget.entries.every((e) => e.selectedOption != null);
  bool get _allReadyToSubmit => _answeredCount == widget.entries.length;

  int _firstUnansweredStep() {
    for (int i = 0; i < widget.entries.length; i++) {
      if (!_isStepAnswered(i)) return i;
    }
    return widget.entries.length - 1;
  }

  void _goToStep(int index) {
    if (index < 0 || index >= widget.entries.length) return;
    _dismissKeyboard();
    setState(() => _stepIndex = index);
  }

  void _onTapOption(int index, String option) {
    final entry = widget.entries[index];
    if (entry.selectedOption != null || !entry.canReplyRemotely || _submitting) return;
    _dismissKeyboard();
    if (entry.isMultiSelect) {
      setState(() {
        final set = _pickedFor(index);
        if (!set.remove(option)) set.add(option);
      });
      return;
    }
    setState(() {
      _pickedFor(index)
        ..clear()
        ..add(option);
      _customCtrls[index]?.clear();
      _customOpenByStep[index] = false;
      if (index < widget.entries.length - 1) {
        _stepIndex = index + 1;
      }
    });
  }

  Future<void> _submitAll() async {
    if (_submitting) return;
    if (!_allReadyToSubmit) {
      _goToStep(_firstUnansweredStep());
      return;
    }
    _dismissKeyboard();
    final answers = <QuestionAnswerSubmission>[];
    for (int i = 0; i < widget.entries.length; i++) {
      final ans = _draftAnswerFor(i);
      if (ans == null) {
        _goToStep(i);
        return;
      }
      answers.add(ans);
    }
    setState(() => _submitting = true);
    try {
      await widget.onSubmitAll(answers);
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final allDone = _allSubmitted;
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
          color: allDone ? p.border : p.warning.withValues(alpha: 0.55),
        ),
      ),
      child: allDone ? _buildSummaryBody(p) : _buildWizardBody(p),
    );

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
              status: allDone ? _ToolStatusKind.none : _ToolStatusKind.needsYou,
              showStatusDot: !allDone,
              ringColor: allDone ? null : p.warning,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(child: card),
        ],
      ),
    );
  }

  Widget _buildSummaryBody(_PocketPalette p) {
    final total = widget.entries.length;
    final desktopHandled = widget.entries.every(
      (e) => e.selectedOption == '已在电脑端处理' || !e.canReplyRemotely,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Icon(Icons.check_circle_rounded, size: 16, color: p.success),
            const SizedBox(width: 6),
            Text(
              desktopHandled ? '已在电脑端处理' : '已提交选择',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.success),
            ),
            const Spacer(),
            Text('共 $total 题', style: TextStyle(fontSize: 11.5, color: p.text3)),
          ],
        ),
        const SizedBox(height: 10),
        for (int i = 0; i < total; i++) ...[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: p.surface2,
              borderRadius: BorderRadius.circular(9),
              border: Border.all(color: p.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${i + 1}. ${widget.entries[i].text}',
                  style: TextStyle(fontSize: 12.5, height: 1.35, color: p.text2),
                ),
                const SizedBox(height: 4),
                Text(
                  widget.entries[i].selectedOption ?? '',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: p.accent),
                ),
              ],
            ),
          ),
          if (i < total - 1) const SizedBox(height: 6),
        ],
      ],
    );
  }

  Widget _buildWizardBody(_PocketPalette p) {
    final total = widget.entries.length;
    final entry = widget.entries[_stepIndex];
    final readOnly = !entry.canReplyRemotely;
    final isMulti = entry.isMultiSelect;
    final isLast = _stepIndex == total - 1;
    final picked = _pickedFor(_stepIndex);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildHeaderAndProgress(p, total, readOnly, isMulti),
        const SizedBox(height: 10),
        Text(entry.text, style: TextStyle(fontSize: 14, height: 1.45, color: p.text)),
        const SizedBox(height: 10),
        ...entry.options.map(
          (opt) => _buildOptionTile(p, entry, opt, picked.contains(opt), readOnly),
        ),
        if (!readOnly && entry.allowCustom)
          _buildCustomInputSection(
            p,
            isMulti,
            isLast,
            _customOpenByStep[_stepIndex] == true,
            _ctrlFor(_stepIndex),
          ),
        const SizedBox(height: 8),
        _buildFooterBar(p, total, readOnly, isLast),
        if (readOnly)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              '此提问由电脑端发起并正停在桌面弹窗中，请在电脑上点选后继续在本会话聊天',
              style: TextStyle(fontSize: 11.5, color: p.text3),
            ),
          ),
      ],
    );
  }

  Widget _buildHeaderAndProgress(_PocketPalette p, int total, bool readOnly, bool isMulti) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Icon(Icons.help_outline_rounded, size: 16, color: p.warning),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                readOnly
                    ? '等待电脑端窗口选择'
                    : (isMulti ? '等待你的选择（可多选）' : '等待你的选择'),
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.warning),
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: p.warning.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(99),
              ),
              child: Text(
                '${_stepIndex + 1} / $total',
                style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: p.warning),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: List.generate(total, (idx) {
            final isCurrent = idx == _stepIndex;
            final color = isCurrent
                ? p.warning
                : (_isStepAnswered(idx) ? p.accent : p.border);
            return Expanded(
              child: Padding(
                padding: EdgeInsets.only(right: idx == total - 1 ? 0 : 5),
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _goToStep(idx),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 160),
                      height: isCurrent ? 5 : 4,
                      decoration: BoxDecoration(
                        color: color,
                        borderRadius: BorderRadius.circular(99),
                      ),
                    ),
                  ),
                ),
              ),
            );
          }),
        ),
      ],
    );
  }

  Widget _buildOptionTile(
    _PocketPalette p,
    ChatEntry entry,
    String opt,
    bool chosen,
    bool readOnly,
  ) {
    final isMulti = entry.isMultiSelect;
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
        onPressed: readOnly ? null : () => _onTapOption(_stepIndex, opt),
        child: Row(
          children: [
            if (isMulti) ...[
              Icon(
                chosen ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded,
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
                  color: chosen ? p.accent : p.text,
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
  }

  Widget _buildCustomInputSection(
    _PocketPalette p,
    bool isMulti,
    bool isLast,
    bool customOpen,
    TextEditingController ctrl,
  ) {
    if (!customOpen) {
      return Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          style: TextButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            minimumSize: Size.zero,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          icon: Icon(Icons.edit_outlined, size: 14, color: p.text2),
          label: Text('自定义回复', style: TextStyle(fontSize: 12.5, color: p.text2)),
          onPressed: () => setState(() => _customOpenByStep[_stepIndex] = true),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: TextField(
        controller: ctrl,
        style: TextStyle(fontSize: 13.5, color: p.text),
        decoration: InputDecoration(
          hintText: isMulti ? '补充自定义说明（可选）…' : '输入你的自定义选择或说明…',
          hintStyle: TextStyle(fontSize: 13, color: p.text3),
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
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
        onChanged: (v) {
          if (!isMulti && v.trim().isNotEmpty) {
            _pickedFor(_stepIndex).clear();
          }
          setState(() {});
        },
        onSubmitted: (_) {
          if (!isLast && _isStepAnswered(_stepIndex)) _goToStep(_stepIndex + 1);
        },
      ),
    );
  }

  Widget _buildFooterBar(_PocketPalette p, int total, bool readOnly, bool isLast) {
    final stepAnswered = _isStepAnswered(_stepIndex);
    final answeredCount = _answeredCount;

    return Row(
      children: [
        if (_stepIndex > 0)
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              foregroundColor: p.text2,
              side: BorderSide(color: p.border),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
            ),
            onPressed: _submitting ? null : () => _goToStep(_stepIndex - 1),
            icon: const Icon(Icons.arrow_back_rounded, size: 15),
            label: const Text('上一题', style: TextStyle(fontSize: 12.5)),
          ),
        const Spacer(),
        if (readOnly)
          if (!isLast)
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: p.text,
                side: BorderSide(color: p.border),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
              ),
              onPressed: () => _goToStep(_stepIndex + 1),
              icon: const Icon(Icons.arrow_forward_rounded, size: 15),
              label: const Text('下一题', style: TextStyle(fontSize: 12.5)),
            )
          else
            const SizedBox.shrink()
        else if (!isLast)
          FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: p.accent,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
            ),
            onPressed: (!stepAnswered || _submitting) ? null : () => _goToStep(_stepIndex + 1),
            icon: const Icon(Icons.arrow_forward_rounded, size: 15),
            label: const Text('下一题', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
          )
        else
          FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: p.accent,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
            ),
            onPressed: (_submitting || !_allReadyToSubmit) ? null : _submitAll,
            icon: const Icon(Icons.check_rounded, size: 16),
            label: Text(
              _allReadyToSubmit
                  ? '提交全部 ($answeredCount/$total)'
                  : '待完成 ($answeredCount/$total)',
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            ),
          ),
      ],
    );
  }
}
