part of '../../main.dart';

/// 可选的撤回后重新编辑回调能力（与 MessageActionCallbacks 解耦，不破坏既有实现）。
abstract interface class RecallReEditCallback {
  void onReEditRecalled(ChatEntry entry);
}

/// 已撤回消息拦截器（高优先级：无论原始 kind 为何，只要 recalled == true 均居中胶囊展示）。
class RecalledMessageRenderer implements IMessageRenderer {
  const RecalledMessageRenderer();

  @override
  bool supports(ChatEntry entry) => entry.recalled;

  @override
  MessageSlot get slot => MessageSlot.centerPill;

  @override
  bool get supportsLongPressActions => false;

  @override
  bool get expandToFullWidth => false;

  @override
  double get bottomSpacing => 10;

  @override
  MessageAvatarVisual resolveAvatarVisual(ChatEntry entry, PocketPalette palette) =>
      MessageAvatarVisual.none;

  @override
  Widget buildContent(BuildContext context, MessageRenderContext ctx) {
    final p = ctx.palette;
    final m = ctx.entry;
    final actions = ctx.actions;
    final RecallReEditCallback? reEdit =
        actions is RecallReEditCallback ? actions as RecallReEditCallback : null;
    final showReEdit = m.canReEditRecalled && reEdit != null;
    final label =
        m.text.isEmpty ? ctx.l10n.t('已撤回一条消息', 'Message recalled') : m.text;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: p.surface2,
        borderRadius: BorderRadius.circular(99),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 11.5,
                color: p.text3,
                fontStyle: FontStyle.italic,
              ),
            ),
          ),
          if (showReEdit) ...[
            const SizedBox(width: 8),
            GestureDetector(
              key: const ValueKey('recalled_reedit_btn'),
              behavior: HitTestBehavior.opaque,
              onTap: () => reEdit.onReEditRecalled(m),
              child: Text(
                ctx.l10n.t('重新编辑', 'Re-edit'),
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: p.accent,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 系统状态提示胶囊（如连接状态、任务提示）。
class StatusMessageRenderer implements IMessageRenderer {
  const StatusMessageRenderer();

  @override
  bool supports(ChatEntry entry) => entry.kind == MessageKind.status;

  @override
  MessageSlot get slot => MessageSlot.centerPill;

  @override
  bool get supportsLongPressActions => false;

  @override
  bool get expandToFullWidth => false;

  @override
  double get bottomSpacing => 10;

  @override
  MessageAvatarVisual resolveAvatarVisual(ChatEntry entry, PocketPalette palette) =>
      MessageAvatarVisual.none;

  @override
  Widget buildContent(BuildContext context, MessageRenderContext ctx) {
    final p = ctx.palette;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: p.surface2,
        borderRadius: BorderRadius.circular(99),
      ),
      child: Text(ctx.entry.text, style: TextStyle(fontSize: 11.5, color: p.text3)),
    );
  }
}

/// 用户发出的文本气泡（右侧品牌渐变）。
class UserTextMessageRenderer implements IMessageRenderer {
  const UserTextMessageRenderer();

  @override
  bool supports(ChatEntry entry) => entry.kind == MessageKind.user;

  @override
  MessageSlot get slot => MessageSlot.outgoingRight;

  @override
  bool get supportsLongPressActions => true;

  @override
  bool get expandToFullWidth => false;

  @override
  double get bottomSpacing => 10;

  @override
  MessageAvatarVisual resolveAvatarVisual(ChatEntry entry, PocketPalette palette) =>
      MessageAvatarVisual.none;

  @override
  Widget buildContent(BuildContext context, MessageRenderContext ctx) {
    final p = ctx.palette;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      constraints: BoxConstraints(maxWidth: ctx.maxContentWidth),
      decoration: BoxDecoration(
        gradient: p.brandGradient,
        borderRadius: const BorderRadius.only(
          topLeft: Radius.circular(16),
          topRight: Radius.circular(16),
          bottomLeft: Radius.circular(16),
          bottomRight: Radius.circular(5),
        ),
        border: Border.all(color: Colors.white.withValues(alpha: 0.22)),
        boxShadow: [
          BoxShadow(
            color: p.accent.withValues(alpha: p.isDark ? 0.22 : 0.18),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: SelectableText(
        ctx.entry.text,
        style: const TextStyle(fontSize: 14, height: 1.45, color: Colors.white),
      ),
    );
  }
}

/// AI 助手 Markdown 回复气泡（支持流式光标 `▋` 与头像 working 呼吸环）。
class AssistantMarkdownRenderer implements IMessageRenderer {
  const AssistantMarkdownRenderer();

  @override
  bool supports(ChatEntry entry) => entry.kind == MessageKind.assistant;

  @override
  MessageSlot get slot => MessageSlot.incomingLeft;

  @override
  bool get supportsLongPressActions => true;

  @override
  bool get expandToFullWidth => false;

  @override
  double get bottomSpacing => 10;

  @override
  MessageAvatarVisual resolveAvatarVisual(ChatEntry entry, PocketPalette palette) {
    if (!entry.streaming) return MessageAvatarVisual.none;
    return MessageAvatarVisual(
      status: _ToolStatusKind.working,
      ringColor: palette.accent,
    );
  }

  @override
  Widget buildContent(BuildContext context, MessageRenderContext ctx) {
    final p = ctx.palette;
    final m = ctx.entry;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      constraints: BoxConstraints(maxWidth: ctx.maxContentWidth),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: const BorderRadius.only(
          topLeft: Radius.circular(5),
          topRight: Radius.circular(16),
          bottomLeft: Radius.circular(16),
          bottomRight: Radius.circular(16),
        ),
        border: Border.all(color: p.border),
      ),
      child: MarkdownBody(
        data: m.streaming ? '${m.text} ▋' : m.text,
        selectable: true,
        onTapLink: (text, href, _) {
          if (href != null && href.isNotEmpty) {
            ctx.actions.onOpenLink(context, href, text);
          }
        },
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
      ),
    );
  }
}

/// 单次命令行输出气泡（等宽字体 + codeBg）。
class CliOutputMessageRenderer implements IMessageRenderer {
  const CliOutputMessageRenderer();

  @override
  bool supports(ChatEntry entry) => entry.kind == MessageKind.cli;

  @override
  MessageSlot get slot => MessageSlot.incomingLeft;

  @override
  bool get supportsLongPressActions => true;

  @override
  bool get expandToFullWidth => false;

  @override
  double get bottomSpacing => 10;

  @override
  MessageAvatarVisual resolveAvatarVisual(ChatEntry entry, PocketPalette palette) =>
      MessageAvatarVisual.none;

  @override
  Widget buildContent(BuildContext context, MessageRenderContext ctx) {
    final p = ctx.palette;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      constraints: BoxConstraints(maxWidth: ctx.maxContentWidth),
      decoration: BoxDecoration(
        color: p.codeBg,
        borderRadius: const BorderRadius.only(
          topLeft: Radius.circular(5),
          topRight: Radius.circular(16),
          bottomLeft: Radius.circular(16),
          bottomRight: Radius.circular(16),
        ),
        border: Border.all(color: p.border),
      ),
      child: SelectableText(
        ctx.entry.text,
        style: TextStyle(
          fontFamily: 'Menlo',
          fontSize: 12,
          height: 1.45,
          color: p.text,
        ),
      ),
    );
  }
}

/// 错误消息气泡（淡红底 + 危险边框）。
class ErrorMessageRenderer implements IMessageRenderer {
  const ErrorMessageRenderer();

  @override
  bool supports(ChatEntry entry) => entry.kind == MessageKind.error;

  @override
  MessageSlot get slot => MessageSlot.incomingLeft;

  @override
  bool get supportsLongPressActions => true;

  @override
  bool get expandToFullWidth => false;

  @override
  double get bottomSpacing => 10;

  @override
  MessageAvatarVisual resolveAvatarVisual(ChatEntry entry, PocketPalette palette) =>
      MessageAvatarVisual.none;

  @override
  Widget buildContent(BuildContext context, MessageRenderContext ctx) {
    final p = ctx.palette;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      constraints: BoxConstraints(maxWidth: ctx.maxContentWidth),
      decoration: BoxDecoration(
        color: p.danger.withValues(alpha: p.isDark ? 0.16 : 0.1),
        borderRadius: const BorderRadius.only(
          topLeft: Radius.circular(5),
          topRight: Radius.circular(16),
          bottomLeft: Radius.circular(16),
          bottomRight: Radius.circular(16),
        ),
        border: Border.all(color: p.danger.withValues(alpha: 0.45)),
      ),
      child: SelectableText(
        ctx.entry.text,
        style: TextStyle(fontSize: 14, height: 1.45, color: p.danger),
      ),
    );
  }
}
