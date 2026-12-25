part of '../../main.dart';

/// 统一消息行外壳（Template Shell）：
/// 负责布局槽位（centerPill / outgoingRight / incomingLeft）、响应式最大宽度、
/// 左侧工具头像与状态环、右侧发送状态控件（取消/重发）、长按操作菜单与「已编辑」脚标。
class MessageRowShell extends StatelessWidget {
  final ChatEntry entry;
  final String toolId;
  final AppL10n l10n;
  final MessageActionCallbacks actions;
  final MessageRendererRegistry registry;

  const MessageRowShell({
    super.key,
    required this.entry,
    required this.toolId,
    required this.l10n,
    required this.actions,
    this.registry = defaultMessageRendererRegistry,
  });

  @override
  Widget build(BuildContext context) {
    final p = PocketPalette.of(Theme.of(context).brightness == Brightness.dark);
    final renderer = registry.resolve(entry);

    if (renderer.slot == MessageSlot.centerPill) {
      final ctx = MessageRenderContext(
        entry: entry,
        toolId: toolId,
        palette: p,
        l10n: l10n,
        maxContentWidth: double.infinity,
        actions: actions,
      );
      return Padding(
        padding: EdgeInsets.only(bottom: renderer.bottomSpacing),
        child: Center(child: renderer.buildContent(context, ctx)),
      );
    }

    return LayoutBuilder(
      builder: (ctx, box) {
        final availW = box.maxWidth.isFinite ? box.maxWidth : MediaQuery.sizeOf(ctx).width;
        final isOutgoing = renderer.slot == MessageSlot.outgoingRight;
        final capW = isOutgoing ? 580.0 : 720.0;
        final maxContentW = isOutgoing
            ? (availW * 0.76).clamp(160.0, capW)
            : ((availW - 38) * 0.94).clamp(160.0, capW);

        final renderCtx = MessageRenderContext(
          entry: entry,
          toolId: toolId,
          palette: p,
          l10n: l10n,
          maxContentWidth: maxContentW,
          actions: actions,
        );

        final content = renderer.buildContent(ctx, renderCtx);
        final wrapped = _wrapInteractive(ctx, renderer, content, p, isOutgoing);

        if (isOutgoing) {
          return _buildOutgoingRow(p, renderer.bottomSpacing, wrapped);
        }
        return _buildIncomingRow(p, renderer, wrapped);
      },
    );
  }

  String? _outgoingReceiptLabel(bool isOutgoing) {
    if (!isOutgoing || entry.clientNonce.isEmpty) return null;
    if (entry.status == 2) return l10n.t('未读', 'Unread');
    if (entry.status == 5 || entry.status == 6) return l10n.t('已读', 'Read');
    return null;
  }

  Widget _wrapInteractive(
    BuildContext context,
    IMessageRenderer renderer,
    Widget content,
    _PocketPalette p,
    bool isOutgoing,
  ) {
    final receiptLabel = _outgoingReceiptLabel(isOutgoing);
    final showFooter = entry.edited || receiptLabel != null;
    if (!renderer.supportsLongPressActions && !showFooter) {
      return content;
    }
    final footerParts = <String>[
      if (entry.edited) l10n.t('已编辑', 'Edited'),
      if (receiptLabel != null) receiptLabel,
    ];
    final isUnread = isOutgoing && entry.clientNonce.isNotEmpty && entry.status == 2;
    final column = showFooter
        ? Column(
            crossAxisAlignment:
                isOutgoing ? CrossAxisAlignment.end : CrossAxisAlignment.start,
            children: [
              content,
              Padding(
                padding: const EdgeInsets.only(top: 3, left: 4, right: 4),
                child: Tooltip(
                  message: isUnread
                      ? l10n.t(
                          '已暂存云端，电脑上线后自动接收',
                          'Queued on relay; desktop will receive once online',
                        )
                      : '',
                  child: Text(
                    footerParts.join(' · '),
                    style: TextStyle(
                      fontSize: 10.5,
                      color: isUnread ? p.text2 : p.text3,
                    ),
                  ),
                ),
              ),
            ],
          )
        : content;

    if (!renderer.supportsLongPressActions) {
      return column;
    }
    return GestureDetector(
      onLongPress: () => actions.onLongPressMessage(context, entry),
      child: column,
    );
  }

  Widget _buildOutgoingRow(_PocketPalette p, double bottomSpacing, Widget body) {
    return Padding(
      padding: EdgeInsets.only(bottom: bottomSpacing),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          if (entry.status == 0 || entry.status == 1)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Tooltip(
                message: l10n.t('发送中，点击取消', 'Sending, tap to cancel'),
                child: InkWell(
                  borderRadius: BorderRadius.circular(99),
                  onTap: () => actions.onCancelSend(entry),
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 1.8, color: p.text3),
                    ),
                  ),
                ),
              ),
            )
          else if (entry.status == 3 || entry.status == 4)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: Tooltip(
                message: entry.status == 4
                    ? l10n.t('已取消，点击重发', 'Cancelled, tap to resend')
                    : l10n.t('发送失败，点击重发', 'Failed, tap to resend'),
                child: InkWell(
                  borderRadius: BorderRadius.circular(99),
                  onTap: () => actions.onResend(entry),
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: Icon(
                      entry.status == 4
                          ? Icons.refresh_rounded
                          : Icons.error_outline_rounded,
                      size: 18,
                      color: entry.status == 4 ? p.warning : p.danger,
                    ),
                  ),
                ),
              ),
            ),
          Flexible(child: body),
        ],
      ),
    );
  }

  Widget _buildIncomingRow(
    _PocketPalette p,
    IMessageRenderer renderer,
    Widget body,
  ) {
    final avatarVisual = renderer.resolveAvatarVisual(entry, p);
    return Padding(
      padding: EdgeInsets.only(bottom: renderer.bottomSpacing),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: _ToolAvatar(
              toolId: toolId,
              size: 28,
              p: p,
              status: avatarVisual.status,
              showStatusDot: avatarVisual.showStatusDot,
              ringColor: avatarVisual.ringColor,
            ),
          ),
          const SizedBox(width: 8),
          if (renderer.expandToFullWidth) Expanded(child: body) else Flexible(child: body),
        ],
      ),
    );
  }
}
