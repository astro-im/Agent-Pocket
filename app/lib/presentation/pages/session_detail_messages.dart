part of '../../main.dart';

/// 会话时间线渲染项：普通单条消息，或聚合后的多题提问组。
class _SessionTimelineItem {
  final ChatEntry? single;
  final List<ChatEntry>? questionGroup;

  const _SessionTimelineItem.single(ChatEntry entry)
      : single = entry,
        questionGroup = null;

  const _SessionTimelineItem.questionGroup(List<ChatEntry> group)
      : single = null,
        questionGroup = group;

  bool get isQuestionGroup => questionGroup != null && questionGroup!.length > 1;
}

/// 将连续的同组多题提问（同 questionGroupId，或连续未回答且可远程状态一致的多题）
/// 折叠为单张分步向导卡片；单题保持普通单条消息不变。
List<_SessionTimelineItem> _buildSessionTimelineItems(List<ChatEntry> messages) {
  final items = <_SessionTimelineItem>[];
  int i = 0;
  while (i < messages.length) {
    final cur = messages[i];
    if (cur.kind != MessageKind.question) {
      items.add(_SessionTimelineItem.single(cur));
      i++;
      continue;
    }

    final group = <ChatEntry>[cur];
    int j = i + 1;
    while (j < messages.length) {
      final next = messages[j];
      if (next.kind != MessageKind.question) break;
      final sameExplicitGroup =
          cur.questionGroupId.isNotEmpty && next.questionGroupId == cur.questionGroupId;
      final bothDynamicPending = cur.questionGroupId.isEmpty &&
          next.questionGroupId.isEmpty &&
          cur.selectedOption == null &&
          next.selectedOption == null &&
          cur.canReplyRemotely == next.canReplyRemotely;
      if (sameExplicitGroup || bothDynamicPending) {
        group.add(next);
        j++;
      } else {
        break;
      }
    }

    items.add(
      group.length > 1
          ? _SessionTimelineItem.questionGroup(group)
          : _SessionTimelineItem.single(cur),
    );
    i = j;
  }
  return items;
}

/// 将 PocketController 适配为窄回调接口 MessageActionCallbacks，
/// 让所有 IMessageRenderer 完全脱离 PocketController 独立运行与测试。
class _SessionMessageActions
    implements MessageActionCallbacks, RecallReEditCallback {
  final PocketController ctrl;
  final _PocketPalette palette;
  final void Function(BuildContext context, ChatEntry entry) onOpenActions;
  final void Function(BuildContext context) onOpenCommit;
  final void Function(ChatEntry entry) onReEdit;

  const _SessionMessageActions({
    required this.ctrl,
    required this.palette,
    required this.onOpenActions,
    required this.onOpenCommit,
    required this.onReEdit,
  });

  @override
  void onReEditRecalled(ChatEntry entry) => onReEdit(entry);

  @override
  void onLongPressMessage(BuildContext context, ChatEntry entry) =>
      onOpenActions(context, entry);

  @override
  void onCancelSend(ChatEntry entry) {
    final sess = ctrl.activeSession;
    if (sess != null) ctrl.cancelSendingMessage(sess, entry);
  }

  @override
  void onResend(ChatEntry entry) {
    final sess = ctrl.activeSession;
    if (sess != null) ctrl.resendFailedMessage(sess, entry);
  }

  @override
  void onRunCommand(String command) => ctrl.sendInActiveSession(command);

  @override
  void onOpenQuickCommit(BuildContext context) => onOpenCommit(context);

  @override
  Future<void> onReplyQuestion(
    ChatEntry entry,
    String answer, {
    List<String>? selectedOptions,
  }) =>
      ctrl.replyToQuestion(entry, answer, selectedOptions: selectedOptions);

  @override
  void onSubmitApproval(ChatEntry entry, String decision) =>
      ctrl.submitApprovalDecision(entry, decision);

  @override
  void onOpenApprovalSheet(BuildContext context, ChatEntry entry) {
    _showApprovalDecisionSheet(
      context,
      ctrl: ctrl,
      palette: palette,
      entry: entry,
      session: ctrl.activeSession,
    );
  }

  @override
  void onOpenLink(BuildContext context, String href, String title) {
    _handleSessionLinkTap(context, ctrl, palette, href, title);
  }
}

extension _SessionDetailMessages on _SessionDetailBodyState {
  Widget _buildTimelineItem(
    BuildContext context,
    _SessionTimelineItem item,
    String toolId,
    _PocketPalette p,
  ) {
    if (item.isQuestionGroup) {
      final group = item.questionGroup!;
      final first = group.first;
      return _QuestionWizardCard(
        key: ValueKey('qgrp_${first.at.millisecondsSinceEpoch}_${first.text.hashCode}_${group.length}'),
        entries: group,
        toolId: toolId,
        palette: p,
        onSubmitAll: (answers) => widget.ctrl.replyToQuestionGroup(group, answers),
      );
    }
    return _buildMessageItem(context, item.single!, toolId, p);
  }

  Widget _buildMessageItem(
    BuildContext context,
    ChatEntry m,
    String toolId,
    _PocketPalette p,
  ) {
    return MessageRowShell(
      entry: m,
      toolId: toolId,
      l10n: widget.ctrl.l10n,
      actions: _SessionMessageActions(
        ctrl: widget.ctrl,
        palette: p,
        onOpenActions: (ctx, entry) => _showMessageActionSheet(ctx, entry, p),
        onOpenCommit: (ctx) => _openQuickCommitDialog(ctx, p),
        onReEdit: (entry) => _reEditRecalledMessage(context, entry),
      ),
    );
  }

  void _openQuickCommitDialog(BuildContext context, _PocketPalette p) {
    final msgCtrl = TextEditingController(text: 'chore: update via Agent-Pocket');
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: p.sheetBg,
        title: Text('一键提交改动', style: TextStyle(color: p.text, fontSize: 16)),
        content: TextField(
          controller: msgCtrl,
          autofocus: true,
          style: TextStyle(color: p.text, fontSize: 13.5),
          decoration: InputDecoration(
            labelText: 'Commit 信息',
            labelStyle: TextStyle(color: p.text2),
            filled: true,
            fillColor: p.surface2,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(
            onPressed: () {
              final raw = msgCtrl.text.trim().replaceAll("'", "'\\''");
              if (raw.isEmpty) return;
              Navigator.pop(ctx);
              widget.ctrl.sendInActiveSession("/run git add -A && git commit -m '$raw'");
            },
            style: FilledButton.styleFrom(backgroundColor: p.accent),
            child: const Text('提交'),
          ),
        ],
      ),
    );
  }

  void _showMessageActionSheet(BuildContext context, ChatEntry m, _PocketPalette p) {
    final sess = widget.ctrl.activeSession;
    if (sess == null || m.recalled) return;
    _dismissKeyboard();
    final l = widget.ctrl.l10n;
    final isUser = m.kind == MessageKind.user;
    final isSentUser =
        isUser && (m.status == 2 || m.status == 5 || m.status == 6);
    HapticFeedback.lightImpact();

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: p.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 8),
            Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: p.border,
                borderRadius: BorderRadius.circular(99),
              ),
            ),
            const SizedBox(height: 6),
            ListTile(
              leading: Icon(Icons.copy_rounded, size: 20, color: p.text2),
              title: Text(l.t('复制内容', 'Copy text'), style: TextStyle(color: p.text)),
              onTap: () {
                Navigator.pop(ctx);
                Clipboard.setData(ClipboardData(text: m.text));
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(l.t('已复制', 'Copied')),
                    duration: const Duration(seconds: 1),
                  ),
                );
              },
            ),
            if (isUser && (m.status == 0 || m.status == 1))
              ListTile(
                leading: Icon(Icons.cancel_schedule_send_rounded, size: 20, color: p.warning),
                title: Text(l.t('取消发送', 'Cancel sending'), style: TextStyle(color: p.warning)),
                onTap: () {
                  Navigator.pop(ctx);
                  widget.ctrl.cancelSendingMessage(sess, m);
                },
              ),
            if (isUser && (m.status == 3 || m.status == 4))
              ListTile(
                leading: Icon(Icons.refresh_rounded, size: 20, color: p.accent),
                title: Text(l.t('重新发送', 'Resend'), style: TextStyle(color: p.accent)),
                onTap: () {
                  Navigator.pop(ctx);
                  widget.ctrl.resendFailedMessage(sess, m);
                },
              ),
            if (isSentUser)
              ListTile(
                leading: Icon(Icons.edit_outlined, size: 20, color: p.text2),
                title: Text(l.t('编辑消息', 'Edit message'), style: TextStyle(color: p.text)),
                onTap: () {
                  Navigator.pop(ctx);
                  _promptEditMessage(context, sess, m, p);
                },
              ),
            if (isSentUser)
              ListTile(
                leading: Icon(Icons.undo_rounded, size: 20, color: p.warning),
                title: Text(l.t('撤回消息', 'Recall message'), style: TextStyle(color: p.warning)),
                onTap: () {
                  Navigator.pop(ctx);
                  unawaited(_handleRecallMessage(context, sess, m));
                },
              ),
            ListTile(
              leading: Icon(Icons.delete_outline_rounded, size: 20, color: p.danger),
              title: Text(l.t('删除消息', 'Delete message'), style: TextStyle(color: p.danger)),
              onTap: () {
                Navigator.pop(ctx);
                widget.ctrl.deleteChatMessage(sess, m);
              },
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  void _promptEditMessage(
    BuildContext context,
    PocketSession sess,
    ChatEntry m,
    _PocketPalette p,
  ) {
    final l = widget.ctrl.l10n;
    final editCtrl = TextEditingController(text: m.text);
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: p.surface,
        title: Text(l.t('编辑消息', 'Edit message'), style: TextStyle(color: p.text, fontSize: 16)),
        content: TextField(
          controller: editCtrl,
          maxLines: 5,
          minLines: 2,
          autofocus: true,
          style: TextStyle(color: p.text, fontSize: 14),
          decoration: InputDecoration(
            filled: true,
            fillColor: p.surface2,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(l.t('取消', 'Cancel'))),
          FilledButton(
            onPressed: () {
              final next = editCtrl.text.trim();
              if (next.isEmpty) return;
              Navigator.pop(ctx);
              widget.ctrl.editChatMessage(sess, m, next);
            },
            style: FilledButton.styleFrom(backgroundColor: p.accent),
            child: Text(l.t('保存', 'Save')),
          ),
        ],
      ),
    );
  }

  Future<void> _handleRecallMessage(
    BuildContext context,
    PocketSession sess,
    ChatEntry m,
  ) async {
    final l = widget.ctrl.l10n;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final res = await widget.ctrl.recallChatMessage(sess, m);
    if (!mounted || messenger == null) return;
    if (res.cancelRequested) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(l.t(
            '已撤回消息，并已向电脑发送取消请求（是否中止取决于工具支持）',
            'Message recalled and cancel request sent to computer (stopping depends on tool support)',
          )),
          duration: const Duration(seconds: 3),
        ),
      );
    } else if (res.cancelSendFailed) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(l.t(
            '已撤回消息，但向电脑发送取消请求失败',
            'Message recalled, but failed to send cancel request to computer',
          )),
          duration: const Duration(seconds: 3),
        ),
      );
    }
  }

  void _reEditRecalledMessage(BuildContext context, ChatEntry entry) {
    if (!entry.canReEditRecalled) return;
    final sid = _currentSessionId;
    final l = widget.ctrl.l10n;
    final originalText = entry.recalledOriginalText;

    final restored = <OutgoingAttachment>[];
    var missingCount = 0;
    final nowMs = DateTime.now().microsecondsSinceEpoch;
    for (int i = 0; i < entry.recalledOriginalAttachments.length; i++) {
      final att = entry.recalledOriginalAttachments[i];
      final path = att.localPath.trim();
      if (path.isEmpty || !File(path).existsSync()) {
        missingCount++;
        continue;
      }
      restored.add(OutgoingAttachment(
        localId: 'reedit_${nowMs}_$i',
        kind: PrivateMediaKind.fromWireName(att.kind),
        localPath: path,
        name: att.name,
        mime: att.mime,
        size: att.size,
        width: att.width,
        height: att.height,
        durationMs: att.durationMs,
      ));
    }

    if (originalText.trim().isEmpty && restored.isEmpty) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(l.t(
            '原附件本地文件已丢失，无法恢复',
            'Original local attachment file is missing',
          )),
          duration: const Duration(seconds: 2),
        ),
      );
      return;
    }

    _fillComposerForReEdit(sid, originalText, restored);

    if (missingCount > 0) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(l.t(
            '已回填原文，但有 $missingCount 个原附件本地文件已丢失',
            'Text restored, but $missingCount local attachment(s) could not be found',
          )),
          duration: const Duration(seconds: 3),
        ),
      );
    }
  }
}
