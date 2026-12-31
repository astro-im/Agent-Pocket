part of '../../main.dart';

/// Git 工作区改动验收卡片（查看 Diff / 一键提交）。
class DiffCardMessageRenderer implements IMessageRenderer {
  const DiffCardMessageRenderer();

  @override
  bool supports(ChatEntry entry) => entry.kind == MessageKind.diff;

  @override
  MessageSlot get slot => MessageSlot.incomingLeft;

  @override
  bool get supportsLongPressActions => false;

  @override
  bool get expandToFullWidth => true;

  @override
  double get bottomSpacing => 12;

  @override
  MessageAvatarVisual resolveAvatarVisual(ChatEntry entry, PocketPalette palette) =>
      MessageAvatarVisual.none;

  @override
  Widget buildContent(BuildContext context, MessageRenderContext ctx) {
    final p = ctx.palette;
    final m = ctx.entry;
    return Container(
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: const BorderRadius.only(
          topLeft: Radius.circular(5),
          topRight: Radius.circular(14),
          bottomLeft: Radius.circular(14),
          bottomRight: Radius.circular(14),
        ),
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
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: p.success,
                ),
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
              style: TextStyle(
                fontFamily: 'Menlo',
                fontSize: 11.5,
                height: 1.4,
                color: p.text2,
              ),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => ctx.actions.onRunCommand(
                    '/run git diff --stat && git diff | head -n 120',
                  ),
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
                  onPressed: () => ctx.actions.onOpenQuickCommit(context),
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
}

/// 风险操作审批卡片（低/中/高风险徽标、拒绝与详情处理）。
class ApprovalCardMessageRenderer implements IMessageRenderer {
  const ApprovalCardMessageRenderer();

  @override
  bool supports(ChatEntry entry) => entry.kind == MessageKind.approval;

  @override
  MessageSlot get slot => MessageSlot.incomingLeft;

  @override
  bool get supportsLongPressActions => false;

  @override
  bool get expandToFullWidth => true;

  @override
  double get bottomSpacing => 12;

  Color _riskColor(ChatEntry m, _PocketPalette p) {
    if (m.approvalRisk == 'high') return p.danger;
    if (m.approvalRisk == 'low') return p.success;
    return p.warning;
  }

  @override
  MessageAvatarVisual resolveAvatarVisual(ChatEntry entry, PocketPalette palette) {
    if (entry.approvalDecision != null) return MessageAvatarVisual.none;
    return MessageAvatarVisual(
      status: _ToolStatusKind.needsYou,
      ringColor: _riskColor(entry, palette),
    );
  }

  @override
  Widget buildContent(BuildContext context, MessageRenderContext ctx) {
    final p = ctx.palette;
    final m = ctx.entry;
    final pending = m.approvalDecision == null;
    final isHigh = m.approvalRisk == 'high';
    final riskColor = _riskColor(m, p);
    final riskLabel = isHigh
        ? '高风险'
        : (m.approvalRisk == 'low' ? '低风险' : '中风险');
    final decisionLabel = switch (m.approvalDecision) {
      'allow_once' => '已仅本次允许',
      'allow_command' => '已在此对话始终允许此操作',
      'allow_session' => '已本任务允许',
      'skip' => '已跳过此操作',
      'deny' => '已拒绝',
      'abort' => '已中断任务',
      'auto_handled' => '已自动处理',
      'handled_on_desktop' => '已在电脑端处理',
      _ => '已在电脑端处理',
    };
    final allowed = m.approvalDecision == 'allow_once' ||
        m.approvalDecision == 'allow_command' ||
        m.approvalDecision == 'allow_session' ||
        m.approvalDecision == 'auto_handled' ||
        m.approvalDecision == 'handled_on_desktop';
    final skipped = m.approvalDecision == 'skip';

    return Container(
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
          color: pending ? riskColor.withValues(alpha: 0.65) : p.border,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.verified_user_outlined, size: 16, color: riskColor),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '审批 · ${m.approvalActionTitle.isNotEmpty ? m.approvalActionTitle : m.text}',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: p.text,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: riskColor.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Text(
                  riskLabel,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: riskColor,
                  ),
                ),
              ),
            ],
          ),
          if (m.approvalImpact.isNotEmpty) ...[
            const SizedBox(height: 7),
            Text(
              m.approvalImpact,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: p.text2, height: 1.4),
            ),
          ],
          if (m.approvalCommand.isNotEmpty) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: p.codeBg,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: p.border),
              ),
              child: Text(
                m.approvalCommand,
                maxLines: 5,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: 'Menlo',
                  fontSize: 12,
                  height: 1.4,
                  color: p.text,
                ),
              ),
            ),
          ],
          if (m.approvalCwd.isNotEmpty || m.approvalReason.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              [
                if (m.approvalReason.isNotEmpty) m.approvalReason,
                if (m.approvalCwd.isNotEmpty) '位置：${m.approvalCwd}',
              ].join(' · '),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: p.text2, height: 1.4),
            ),
          ],
          const SizedBox(height: 10),
          if (pending && !m.canReplyRemotely) ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: p.warning.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: p.warning.withValues(alpha: 0.35)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.desktop_windows_rounded, size: 15, color: p.warning),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '此授权由电脑端原生安全弹窗触发，请在电脑窗口点击确认或拒绝，处理后手机端将自动同步',
                      style: TextStyle(fontSize: 12, color: p.text2, height: 1.4),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: p.text,
                side: BorderSide(color: p.border),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
                padding: const EdgeInsets.symmetric(vertical: 10),
              ),
              icon: const Icon(Icons.visibility_outlined, size: 16),
              label: const Text('查看详情', style: TextStyle(fontSize: 13)),
              onPressed: () => ctx.actions.onOpenApprovalSheet(context, m),
            ),
          ] else if (pending)
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: p.danger,
                      side: BorderSide(color: p.danger.withValues(alpha: 0.45)),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                      padding: const EdgeInsets.symmetric(vertical: 10),
                    ),
                    onPressed: () => ctx.actions.onSubmitApproval(m, 'deny'),
                    child: const Text('拒绝', style: TextStyle(fontSize: 13)),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 2,
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: isHigh ? p.danger : p.accent,
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                      padding: const EdgeInsets.symmetric(vertical: 10),
                    ),
                    icon: const Icon(Icons.shield_outlined, size: 16),
                    label: const Text(
                      '查看详情并处理',
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                    ),
                    onPressed: () => ctx.actions.onOpenApprovalSheet(context, m),
                  ),
                ),
              ],
            )
          else
            Row(
              children: [
                Icon(
                  allowed
                      ? Icons.check_circle_rounded
                      : (skipped
                          ? Icons.skip_next_rounded
                          : Icons.cancel_rounded),
                  size: 15,
                  color: allowed
                      ? p.success
                      : (skipped ? p.warning : p.danger),
                ),
                const SizedBox(width: 6),
                Text(
                  decisionLabel,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: allowed
                        ? p.success
                        : (skipped ? p.warning : p.danger),
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

/// 结构化提问单选/多选/自定义输入卡片。
class QuestionCardMessageRenderer implements IMessageRenderer {
  const QuestionCardMessageRenderer();

  @override
  bool supports(ChatEntry entry) => entry.kind == MessageKind.question;

  @override
  MessageSlot get slot => MessageSlot.incomingLeft;

  @override
  bool get supportsLongPressActions => false;

  @override
  bool get expandToFullWidth => true;

  @override
  double get bottomSpacing => 12;

  @override
  MessageAvatarVisual resolveAvatarVisual(ChatEntry entry, PocketPalette palette) {
    if (entry.selectedOption != null) return MessageAvatarVisual.none;
    return MessageAvatarVisual(
      status: _ToolStatusKind.needsYou,
      ringColor: palette.warning,
    );
  }

  @override
  Widget buildContent(BuildContext context, MessageRenderContext ctx) {
    final m = ctx.entry;
    return _QuestionBubbleCard(
      key: ValueKey('q_${m.at.millisecondsSinceEpoch}_${m.text.hashCode}'),
      entry: m,
      toolId: ctx.toolId,
      palette: ctx.palette,
      includeAvatarRow: false,
      onSubmit: (answer, selected) =>
          ctx.actions.onReplyQuestion(m, answer, selectedOptions: selected),
    );
  }
}

/// 全局默认消息渲染器注册表（高优先级拦截器排在前面，AssistantMarkdownRenderer 兜底）。
const MessageRendererRegistry defaultMessageRendererRegistry =
    MessageRendererRegistry(
  [
    RecalledMessageRenderer(),
    DiffCardMessageRenderer(),
    ApprovalCardMessageRenderer(),
    QuestionCardMessageRenderer(),
    StatusMessageRenderer(),
    UserMediaMessageRenderer(),
    UserTextMessageRenderer(),
    CliOutputMessageRenderer(),
    ErrorMessageRenderer(),
    ArtifactCardMessageRenderer(),
    AssistantMarkdownRenderer(),
  ],
  fallback: AssistantMarkdownRenderer(),
);
