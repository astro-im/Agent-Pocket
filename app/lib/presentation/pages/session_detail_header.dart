part of '../../main.dart';

extension _SessionDetailHeader on _SessionDetailBodyState {
  PreferredSizeWidget _buildSessionDetailAppBar(
    BuildContext context,
    PocketSession s,
    _PocketPalette p,
    AppL10n l,
  ) {
    return AppBar(
      automaticallyImplyLeading: !widget.embedded,
      backgroundColor: p.bg,
      toolbarHeight: 64,
      titleSpacing: widget.embedded ? 16 : 0,
      title: _buildSessionDetailTitle(s, p, l),
      actions: _buildSessionDetailActions(context, s, p, l),
      bottom: (s.loadingHistory || s.running)
          ? PreferredSize(
              preferredSize: const Size.fromHeight(2),
              child: LinearProgressIndicator(
                minHeight: 2,
                color: p.accent,
                backgroundColor: Colors.transparent,
              ),
            )
          : PreferredSize(
              preferredSize: const Size.fromHeight(1),
              child: Divider(height: 1, color: p.border),
            ),
    );
  }

  Widget _buildSessionDetailTitle(
    PocketSession s,
    _PocketPalette p,
    AppL10n l,
  ) {
    final statusText = s.hasPendingApproval
        ? l.t('待审批', 'Needs approval')
        : (s.hasUnansweredQuestion
            ? l.t('等待选择', 'Needs input')
            : (s.running ? l.t('进行中', 'Running') : l.t('已完成', 'Done')));
    final statusColor = s.hasPendingApproval || s.hasUnansweredQuestion
        ? p.warning
        : (s.running ? p.accent : p.success);
    final detailProj = s.projectName.isNotEmpty && s.projectName != s.toolId
        ? s.projectName
        : (s.cwd.isNotEmpty
            ? s.cwd.split(RegExp(r'[/\\]')).where((e) => e.isNotEmpty).last
            : '');
    final hostName = widget.ctrl.machineDisplayName(
      s.machineUid,
      fallback: s.machineName.isNotEmpty
          ? s.machineName
          : (widget.ctrl.pairedHostName ?? ''),
    );

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTap: _dismissKeyboard,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            s.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 15.5,
              fontWeight: FontWeight.w600,
              color: p.text,
            ),
          ),
          const SizedBox(height: 3),
          Row(
            children: [
              _ToolAvatar(toolId: s.toolId, size: 15, p: p),
              const SizedBox(width: 5),
              Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(color: statusColor, shape: BoxShape.circle),
              ),
              const SizedBox(width: 5),
              Text(statusText, style: TextStyle(fontSize: 11.5, color: statusColor)),
              if (detailProj.isNotEmpty) ...[
                const SizedBox(width: 6),
                Flexible(
                  child: Tooltip(
                    message: s.cwd.isNotEmpty ? s.cwd : detailProj,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                      decoration: BoxDecoration(
                        color: p.surface2,
                        borderRadius: BorderRadius.circular(5),
                        border: Border.all(color: p.border),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.folder_outlined, size: 11, color: p.text2),
                          const SizedBox(width: 3.5),
                          Flexible(
                            child: Text(
                              detailProj,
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
              ],
              if (hostName.isNotEmpty) ...[
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    hostName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11.5, color: p.text3),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  List<Widget> _buildSessionDetailActions(
    BuildContext context,
    PocketSession s,
    _PocketPalette p,
    AppL10n l,
  ) {
    return [
      Center(
        child: _SessionPermissionBadge(ctrl: widget.ctrl, session: s, p: p),
      ),
      if (s.runtimeSessionId.isNotEmpty)
        IconButton(
          tooltip: '重新拉取记录',
          icon: Icon(Icons.refresh_rounded, size: 20, color: p.text2),
          onPressed: () {
            _dismissKeyboard();
            s.messages.clear();
            widget.ctrl.openSession(s, forceRefresh: true);
          },
        ),
      PopupMenuButton<String>(
        icon: Icon(Icons.more_vert_rounded, size: 20, color: p.text2),
        color: p.sheetBg,
        onOpened: _dismissKeyboard,
        onSelected: (v) async {
          _dismissKeyboard();
          if (v == 'detail') {
            _showSessionInfoSheet(context, widget.ctrl, s, p);
          } else if (v == 'share') {
            _showSessionShareSheet(context, widget.ctrl, s, p);
          } else if (v == 'rename') {
            _showRenameSessionDialog(context, widget.ctrl, s, p);
          } else if (v == 'delete') {
            final deleted =
                await _showDeleteSessionDialog(context, widget.ctrl, s, p);
            if (deleted && !widget.embedded && context.mounted) {
              Navigator.pop(context);
            }
          }
        },
        itemBuilder: (_) => [
          PopupMenuItem(
            value: 'detail',
            child: Text(
              l.t('会话详情', 'Session Details'),
              style: TextStyle(color: p.text, fontSize: 14),
            ),
          ),
          PopupMenuItem(
            value: 'share',
            child: Text(
              l.t('分享会话', 'Share Session'),
              style: TextStyle(color: p.text, fontSize: 14),
            ),
          ),
          PopupMenuItem(
            value: 'rename',
            child: Text(
              l.t('重命名', 'Rename'),
              style: TextStyle(color: p.text, fontSize: 14),
            ),
          ),
          PopupMenuItem(
            value: 'delete',
            child: Text(
              l.t('删除会话', 'Delete Session'),
              style: TextStyle(color: p.danger, fontSize: 14),
            ),
          ),
        ],
      ),
    ];
  }
}
