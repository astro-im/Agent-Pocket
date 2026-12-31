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

