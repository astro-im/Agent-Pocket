part of '../../main.dart';

class _SessionCard extends StatefulWidget {
  final PocketSession session;
  final String machineLabel;
  final bool selected;
  final _PocketPalette p;
  final VoidCallback onTap;
  final VoidCallback onRename;
  final VoidCallback onDelete;

  const _SessionCard({
    required this.session,
    this.machineLabel = '',
    this.selected = false,
    required this.p,
    required this.onTap,
    required this.onRename,
    required this.onDelete,
  });

  @override
  State<_SessionCard> createState() => _SessionCardState();
}

class _SessionCardState extends State<_SessionCard> {
  static const double _kActionsWidth = 136;
  double _dragOffset = 0;

  void _closeSwipe() {
    if (_dragOffset != 0) setState(() => _dragOffset = 0);
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.session;
    final p = widget.p;
    final proj = s.effectiveProjectName;
    final hasProj = proj.isNotEmpty;
    final machineLabel = widget.machineLabel.trim();
    final hasTag = hasProj || machineLabel.isNotEmpty;
    final tagText = hasProj
        ? (machineLabel.isNotEmpty ? '$machineLabel · $proj' : proj)
        : machineLabel;
    final hasMetaRow = s.running || hasTag || s.updatedAt.isNotEmpty;

    final selectedBg = Color.alphaBlend(p.accentSoft, p.surface);
    final cardContent = Material(
      color: widget.selected ? selectedBg : p.surface,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () {
          if (_dragOffset < 0) {
            _closeSwipe();
          } else {
            widget.onTap();
          }
        },
        onLongPress: () => _showSessionActionSheet(context, s, p, widget.onRename, widget.onDelete),
        child: Container(
          padding: const EdgeInsets.fromLTRB(12, 11, 14, 11),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: widget.selected
                  ? p.accent
                  : (s.running
                      ? p.accent.withValues(alpha: 0.48)
                      : (s.unreadCount > 0 ? p.accent.withValues(alpha: 0.42) : p.border)),
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              // Brand IDE avatar with live working / unread state overlay
              SizedBox(
                width: 42,
                height: 42,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    _ToolAvatar(
                      toolId: s.toolId,
                      size: 42,
                      p: p,
                      status: s.running ? _ToolStatusKind.working : _ToolStatusKind.none,
                      showStatusDot: false,
                      ringColor: s.running ? p.accent : null,
                    ),
                    if (s.running)
                      Positioned(
                        right: -2,
                        bottom: -2,
                        child: Container(
                          width: 15,
                          height: 15,
                          padding: const EdgeInsets.all(2.4),
                          decoration: BoxDecoration(
                            color: p.surface,
                            shape: BoxShape.circle,
                            border: Border.all(color: p.accent, width: 1),
                          ),
                          child: CircularProgressIndicator(
                            strokeWidth: 1.7,
                            color: p.accent,
                          ),
                        ),
                      )
                    else if (s.unreadCount > 0)
                      Positioned(
                        right: -2,
                        top: -2,
                        child: Container(
                          width: 10,
                          height: 10,
                          decoration: BoxDecoration(
                            color: p.accent,
                            shape: BoxShape.circle,
                            border: Border.all(color: p.surface, width: 1.6),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      s.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: s.unreadCount > 0 ? FontWeight.w600 : FontWeight.w500,
                        color: p.text,
                      ),
                    ),
                    if (s.draftText.trim().isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text.rich(
                        TextSpan(
                          children: [
                            TextSpan(
                              text: '[草稿] ',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: p.danger,
                              ),
                            ),
                            TextSpan(
                              text: s.draftText.replaceAll(RegExp(r'\s+'), ' ').trim(),
                              style: TextStyle(fontSize: 12, color: p.text2),
                            ),
                          ],
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ] else if (s.lastPreview.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Builder(builder: (_) {
                        final plainPreview = stripMarkdownForPreview(s.lastPreview);
                        if (plainPreview.isEmpty) return const SizedBox.shrink();
                        return Text(
                          plainPreview,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12, color: p.text2),
                        );
                      }),
                    ],
                    if (hasMetaRow) ...[
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          if (s.running)
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: p.accentSoft,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                '工作中',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w600,
                                  color: p.accent,
                                ),
                              ),
                            ),
                          if (hasTag) ...[
                            if (s.running) const SizedBox(width: 6),
                            Expanded(
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 6.5, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: p.surface2,
                                    borderRadius: BorderRadius.circular(6),
                                    border: Border.all(color: p.border),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        hasProj ? Icons.folder_outlined : Icons.laptop_mac_rounded,
                                        size: 11.5,
                                        color: p.text2,
                                      ),
                                      const SizedBox(width: 4),
                                      Flexible(
                                        child: Text(
                                          tagText,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w500,
                                            color: p.text2,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ] else
                            const Spacer(),
                          if (s.updatedAt.isNotEmpty) ...[
                            const SizedBox(width: 8),
                            Text(s.updatedAt, style: TextStyle(fontSize: 11, color: p.text3)),
                          ],
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );

    return Stack(
      clipBehavior: Clip.none,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: Stack(
            children: [
              // Left-swipe revealed actions (重命名 / 删除) — only render while swiped
              if (_dragOffset < 0)
                Positioned.fill(
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    GestureDetector(
                      onTap: () {
                        _closeSwipe();
                        widget.onRename();
                      },
                      child: Container(
                        width: _kActionsWidth / 2,
                        color: p.surface2,
                        alignment: Alignment.center,
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.edit_outlined, size: 17, color: p.text),
                            const SizedBox(height: 3),
                            Text('重命名', style: TextStyle(fontSize: 11, color: p.text)),
                          ],
                        ),
                      ),
                    ),
                    GestureDetector(
                      onTap: () {
                        _closeSwipe();
                        widget.onDelete();
                      },
                      child: Container(
                        width: _kActionsWidth / 2,
                        color: p.danger,
                        alignment: Alignment.center,
                        child: const Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.delete_outline_rounded, size: 17, color: Colors.white),
                            SizedBox(height: 3),
                            Text('删除', style: TextStyle(fontSize: 11, color: Colors.white, fontWeight: FontWeight.w600)),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              GestureDetector(
                onHorizontalDragUpdate: (d) {
                  setState(() {
                    _dragOffset = (_dragOffset + d.delta.dx).clamp(-_kActionsWidth, 0.0);
                  });
                },
                onHorizontalDragEnd: (d) {
                  final v = d.primaryVelocity ?? 0;
                  setState(() {
                    if (v < -220 || _dragOffset < -_kActionsWidth * 0.45) {
                      _dragOffset = -_kActionsWidth;
                    } else {
                      _dragOffset = 0;
                    }
                  });
                },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  curve: Curves.easeOut,
                  transform: Matrix4.translationValues(_dragOffset, 0, 0),
                  child: cardContent,
                ),
              ),
            ],
          ),
        ),
        // Unread badge pinned to top-right corner of the session card
        if (s.unreadCount > 0 && _dragOffset == 0)
          Positioned(
            top: -6,
            right: -4,
            child: Container(
              constraints: const BoxConstraints(minWidth: 20, minHeight: 20),
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: p.danger,
                borderRadius: BorderRadius.circular(99),
                border: Border.all(color: p.bg, width: 2),
              ),
              alignment: Alignment.center,
              child: Text(
                s.unreadCount > 99 ? '99+' : '${s.unreadCount}',
                style: const TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                  height: 1.1,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

void _showSessionActionSheet(
  BuildContext context,
  PocketSession s,
  _PocketPalette p,
  VoidCallback onRename,
  VoidCallback onDelete,
) {
  showModalBottomSheet(
    context: context,
    backgroundColor: p.sheetBg,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
    ),
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: Icon(Icons.edit_outlined, color: p.text),
            title: Text('重命名会话', style: TextStyle(color: p.text)),
            onTap: () {
              Navigator.pop(ctx);
              onRename();
            },
          ),
          ListTile(
            leading: Icon(Icons.delete_outline_rounded, color: p.danger),
            title: Text('删除会话', style: TextStyle(color: p.danger)),
            onTap: () {
              Navigator.pop(ctx);
              onDelete();
            },
          ),
        ],
      ),
    ),
  );
}

void _showRenameSessionDialog(
  BuildContext context,
  PocketController ctrl,
  PocketSession s,
  _PocketPalette p,
) {
  final tc = TextEditingController(text: s.title);
  showDialog(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: p.sheetBg,
      title: Text('重命名会话', style: TextStyle(color: p.text, fontSize: 16)),
      content: TextField(
        controller: tc,
        autofocus: true,
        style: TextStyle(color: p.text),
        decoration: InputDecoration(
          hintText: '输入新标题',
          hintStyle: TextStyle(color: p.text3),
          filled: true,
          fillColor: p.surface2,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
        FilledButton(
          onPressed: () {
            final t = tc.text.trim();
            if (t.isNotEmpty) ctrl.renameSession(s, t);
            Navigator.pop(ctx);
          },
          style: FilledButton.styleFrom(backgroundColor: p.accent),
          child: const Text('保存'),
        ),
      ],
    ),
  );
}

Future<bool> _showDeleteSessionDialog(
  BuildContext context,
  PocketController ctrl,
  PocketSession s,
  _PocketPalette p,
) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: p.sheetBg,
      title: Text('删除会话？', style: TextStyle(color: p.text, fontSize: 16)),
      content: Text(
        '将通过自定义消息同步删除「${s.title}」（Antigravity 直接删除，其余工具移入回收站）。',
        style: TextStyle(color: p.text2, fontSize: 13.5),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          style: FilledButton.styleFrom(backgroundColor: p.danger),
          child: const Text('确认删除'),
        ),
      ],
    ),
  );
  if (ok == true) {
    await ctrl.deleteSession(s);
    return true;
  }
  return false;
}

/* ------------------------------------------------------------------ *
 * SESSION-01: Immersive Detail Page + Reusable Body (for iPad Right Pane)
 * ------------------------------------------------------------------ */

