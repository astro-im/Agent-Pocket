part of '../../main.dart';

String _formatMediaBytes(int bytes) {
  if (bytes <= 0) return '';
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}

String _formatMediaDuration(int durationMs) {
  if (durationMs <= 0) return '';
  final totalSec = (durationMs / 1000).round();
  final mins = totalSec ~/ 60;
  final secs = totalSec % 60;
  final mm = mins < 10 ? '0$mins' : '$mins';
  final ss = secs < 10 ? '0$secs' : '$secs';
  return '$mm:$ss';
}

/// 用户发出的多媒体消息渲染器（支持图片缩略图点按放大、视频附件卡片，以及可选附带文字）。
class UserMediaMessageRenderer implements IMessageRenderer {
  const UserMediaMessageRenderer();

  @override
  bool supports(ChatEntry entry) =>
      entry.kind == MessageKind.user && entry.attachments.isNotEmpty;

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
    final m = ctx.entry;
    final images = m.attachments.where((a) => a.isImage).toList();
    final others = m.attachments.where((a) => !a.isImage).toList();
    final hasText = m.text.trim().isNotEmpty;

    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: ctx.maxContentWidth),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (images.isNotEmpty)
            _buildImageGroup(context, images, p, ctx.maxContentWidth),
          if (others.isNotEmpty) ...[
            if (images.isNotEmpty) const SizedBox(height: 6),
            for (int i = 0; i < others.length; i++) ...[
              if (i > 0) const SizedBox(height: 6),
              _VideoOrFileAttachmentCard(
                attachment: others[i],
                palette: p,
                l10n: ctx.l10n,
                maxWidth: ctx.maxContentWidth,
              ),
            ],
          ],
          if (hasText) ...[
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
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
                m.text,
                style: const TextStyle(fontSize: 14, height: 1.45, color: Colors.white),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildImageGroup(
    BuildContext context,
    List<ChatAttachment> images,
    _PocketPalette p,
    double maxWidth,
  ) {
    if (images.length == 1) {
      final tileW = maxWidth.clamp(140.0, 224.0);
      return _ImageAttachmentTile(
        attachment: images.first,
        palette: p,
        width: tileW,
        height: 180,
      );
    }
    return Wrap(
      alignment: WrapAlignment.end,
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final img in images)
          _ImageAttachmentTile(
            attachment: img,
            palette: p,
            width: 106,
            height: 106,
          ),
      ],
    );
  }
}

class _ImageAttachmentTile extends StatelessWidget {
  final ChatAttachment attachment;
  final _PocketPalette palette;
  final double width;
  final double height;

  const _ImageAttachmentTile({
    required this.attachment,
    required this.palette,
    required this.width,
    required this.height,
  });

  bool _hasLocalFile() =>
      attachment.localPath.isNotEmpty && File(attachment.localPath).existsSync();

  @override
  Widget build(BuildContext context) {
    final p = palette;
    final hasFile = _hasLocalFile();
    return GestureDetector(
      onTap: () => _showFullScreenImageViewer(context, attachment, p),
      child: Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          color: p.surface2,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: p.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: hasFile
            ? Image.file(
                File(attachment.localPath),
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => _buildPlaceholder(p),
              )
            : _buildPlaceholder(p),
      ),
    );
  }

  Widget _buildPlaceholder(_PocketPalette p) {
    final sizeText = _formatMediaBytes(attachment.size);
    return Padding(
      padding: const EdgeInsets.all(10),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.image_outlined, size: 28, color: p.accent),
          const SizedBox(height: 6),
          Text(
            attachment.name.isNotEmpty ? attachment.name : '图片',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w500, color: p.text),
          ),
          if (sizeText.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(sizeText, style: TextStyle(fontSize: 10.5, color: p.text3)),
          ],
        ],
      ),
    );
  }
}

class _VideoOrFileAttachmentCard extends StatelessWidget {
  final ChatAttachment attachment;
  final _PocketPalette palette;
  final AppL10n l10n;
  final double maxWidth;

  const _VideoOrFileAttachmentCard({
    required this.attachment,
    required this.palette,
    required this.l10n,
    required this.maxWidth,
  });

  @override
  Widget build(BuildContext context) {
    final p = palette;
    final isVideo = attachment.isVideo;
    final dur = _formatMediaDuration(attachment.durationMs);
    final sizeText = _formatMediaBytes(attachment.size);
    final metaParts = <String>[
      if (isVideo) l10n.t('视频', 'Video') else l10n.t('文件', 'File'),
      if (dur.isNotEmpty) dur,
      if (sizeText.isNotEmpty) sizeText,
    ];

    return Container(
      constraints: BoxConstraints(
        minWidth: 170,
        maxWidth: maxWidth.clamp(180.0, 268.0),
      ),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: p.accent.withValues(alpha: 0.32)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: p.accentSoft,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(
              isVideo ? Icons.play_circle_filled_rounded : Icons.insert_drive_file_outlined,
              size: 24,
              color: p.accent,
            ),
          ),
          const SizedBox(width: 10),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  attachment.name.isNotEmpty
                      ? attachment.name
                      : (isVideo ? l10n.t('视频附件', 'Video') : l10n.t('文件附件', 'File')),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: p.text,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  metaParts.join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.5, color: p.text3),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

void _showFullScreenImageViewer(
  BuildContext context,
  ChatAttachment attachment,
  _PocketPalette p,
) {
  final hasFile =
      attachment.localPath.isNotEmpty && File(attachment.localPath).existsSync();
  showDialog<void>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.92),
    builder: (ctx) => Dialog.fullscreen(
      backgroundColor: Colors.black,
      child: SafeArea(
        child: Stack(
          children: [
            Center(
              child: hasFile
                  ? InteractiveViewer(
                      minScale: 0.8,
                      maxScale: 4.0,
                      child: Image.file(
                        File(attachment.localPath),
                        fit: BoxFit.contain,
                      ),
                    )
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.image_not_supported_outlined,
                            size: 48, color: Colors.white54),
                        const SizedBox(height: 10),
                        Text(
                          attachment.name.isNotEmpty ? attachment.name : '原图不可用',
                          style: const TextStyle(color: Colors.white70, fontSize: 14),
                        ),
                      ],
                    ),
            ),
            Positioned(
              top: 8,
              left: 12,
              right: 12,
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      attachment.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: '关闭',
                    icon: const Icon(Icons.close_rounded, color: Colors.white),
                    onPressed: () => Navigator.pop(ctx),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
