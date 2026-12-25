part of '../../main.dart';

enum ComposerMediaSource { galleryImages, cameraPhoto, galleryVideo }

/// Optional test hook allowing widget tests to simulate picking photos/videos
/// without invoking native platform channels.
@visibleForTesting
Future<List<OutgoingAttachment>> Function(ComposerMediaSource source)?
    composerMediaPickerOverride;

int _draftMediaSeq = 0;

String _inferMediaMime(String path, PrivateMediaKind kind) {
  final lower = path.toLowerCase();
  if (lower.endsWith('.png')) return 'image/png';
  if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) return 'image/jpeg';
  if (lower.endsWith('.webp')) return 'image/webp';
  if (lower.endsWith('.gif')) return 'image/gif';
  if (lower.endsWith('.heic') || lower.endsWith('.heif')) return 'image/heic';
  if (lower.endsWith('.mp4')) return 'video/mp4';
  if (lower.endsWith('.mov')) return 'video/quicktime';
  if (lower.endsWith('.m4v')) return 'video/x-m4v';
  if (lower.endsWith('.mkv')) return 'video/x-matroska';
  if (lower.endsWith('.webm')) return 'video/webm';
  return kind == PrivateMediaKind.video ? 'video/mp4' : 'image/jpeg';
}

String _extractMediaFileName(String path, PrivateMediaKind kind) {
  final parts = path.split(RegExp(r'[/\\]')).where((e) => e.isNotEmpty).toList();
  if (parts.isNotEmpty) return parts.last;
  final ts = DateTime.now().millisecondsSinceEpoch;
  return kind == PrivateMediaKind.video ? 'video_$ts.mp4' : 'photo_$ts.jpg';
}

Future<(int, int)> _probeImageDimensions(String filePath) async {
  try {
    final bytes = await File(filePath).readAsBytes();
    final codec = await ui.instantiateImageCodec(bytes);
    final frame = await codec.getNextFrame();
    final w = frame.image.width;
    final h = frame.image.height;
    frame.image.dispose();
    codec.dispose();
    return (w, h);
  } catch (_) {
    return (0, 0);
  }
}

Future<String> _copyToPersistentMediaDir(String srcPath, String fileName) async {
  try {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory('${docs.path}/agent_pocket_media');
    await dir.create(recursive: true);
    final safeName = fileName.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    final dstPath =
        '${dir.path}/${DateTime.now().millisecondsSinceEpoch}_$safeName';
    await File(srcPath).copy(dstPath);
    return dstPath;
  } catch (_) {
    return srcPath;
  }
}

Future<OutgoingAttachment> _buildOutgoingFromXFile(
  XFile xfile,
  PrivateMediaKind kind,
) async {
  final name = xfile.name.trim().isNotEmpty
      ? xfile.name.trim()
      : _extractMediaFileName(xfile.path, kind);
  final storedPath = await _copyToPersistentMediaDir(xfile.path, name);
  final mime = (xfile.mimeType != null && xfile.mimeType!.trim().isNotEmpty)
      ? xfile.mimeType!.trim()
      : _inferMediaMime(storedPath, kind);
  int size = 0;
  try {
    size = await File(storedPath).length();
  } catch (_) {}
  int width = 0;
  int height = 0;
  if (kind == PrivateMediaKind.image) {
    final dims = await _probeImageDimensions(storedPath);
    width = dims.$1;
    height = dims.$2;
  }
  _draftMediaSeq++;
  return OutgoingAttachment(
    localId: 'att_${DateTime.now().microsecondsSinceEpoch}_$_draftMediaSeq',
    kind: kind,
    localPath: storedPath,
    name: name,
    mime: mime,
    size: size,
    width: width,
    height: height,
  );
}

Future<List<OutgoingAttachment>> _pickComposerMedia(
  ComposerMediaSource source,
) async {
  final override = composerMediaPickerOverride;
  if (override != null) return override(source);

  final picker = ImagePicker();
  switch (source) {
    case ComposerMediaSource.galleryImages:
      final files = await picker.pickMultiImage(imageQuality: 90);
      final out = <OutgoingAttachment>[];
      for (final f in files) {
        out.add(await _buildOutgoingFromXFile(f, PrivateMediaKind.image));
      }
      return out;
    case ComposerMediaSource.cameraPhoto:
      final photo = await picker.pickImage(
        source: ImageSource.camera,
        imageQuality: 90,
      );
      if (photo == null) return const [];
      return [await _buildOutgoingFromXFile(photo, PrivateMediaKind.image)];
    case ComposerMediaSource.galleryVideo:
      final video = await picker.pickVideo(source: ImageSource.gallery);
      if (video == null) return const [];
      return [await _buildOutgoingFromXFile(video, PrivateMediaKind.video)];
  }
}

void _openComposerPlusMenu({
  required BuildContext context,
  required _PocketPalette p,
  required AppL10n l,
  required PocketSession session,
  required bool commandMode,
  required ValueChanged<ComposerMediaSource> onPickMedia,
  required VoidCallback onToggleCommandMode,
  required ValueChanged<String> onRunPreset,
}) {
  const presets = [
    ('git status -sb', '查看工作区状态'),
    ('git diff --stat', '查看改动统计'),
    ('git log -n 5 --oneline', '最近 5 条提交'),
    ('pwd && ls -la', '查看当前目录'),
  ];

  _showAdaptiveSheet(
    context: context,
    p: p,
    maxDialogWidth: 500,
    builder: (ctx) {
      final padDialog = _isPadLayout(ctx);
      return SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!padDialog) ...[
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
              ],
              Text(
                l.t('发送媒体', 'Send Media'),
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: p.text,
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: _PlusMediaActionTile(
                      key: const ValueKey('plus_menu_gallery'),
                      icon: Icons.photo_library_outlined,
                      label: l.t('相册图片', 'Photos'),
                      palette: p,
                      onTap: () {
                        Navigator.pop(ctx);
                        onPickMedia(ComposerMediaSource.galleryImages);
                      },
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _PlusMediaActionTile(
                      key: const ValueKey('plus_menu_camera'),
                      icon: Icons.photo_camera_outlined,
                      label: l.t('拍照', 'Camera'),
                      palette: p,
                      onTap: () {
                        Navigator.pop(ctx);
                        onPickMedia(ComposerMediaSource.cameraPhoto);
                      },
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _PlusMediaActionTile(
                      key: const ValueKey('plus_menu_video'),
                      icon: Icons.videocam_outlined,
                      label: l.t('视频', 'Video'),
                      palette: p,
                      onTap: () {
                        Navigator.pop(ctx);
                        onPickMedia(ComposerMediaSource.galleryVideo);
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Divider(height: 1, color: p.border),
              const SizedBox(height: 12),
              Row(
                children: [
                  Text(
                    l.t('单次 CLI 命令', 'One-off CLI Command'),
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: p.text,
                    ),
                  ),
                  const Spacer(),
                  TextButton.icon(
                    onPressed: () {
                      Navigator.pop(ctx);
                      onToggleCommandMode();
                    },
                    icon: Icon(Icons.terminal_rounded, size: 15, color: p.accent),
                    label: Text(
                      commandMode
                          ? l.t('切回对话模式', 'Chat mode')
                          : l.t('切到命令输入模式', 'CLI mode'),
                      style: TextStyle(fontSize: 12.5, color: p.accent),
                    ),
                  ),
                ],
              ),
              Text(
                '工作目录：${session.cwd.isEmpty ? "默认目录" : session.cwd}',
                style: TextStyle(fontSize: 12, fontFamily: 'Menlo', color: p.text3),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 10),
              for (final item in presets) ...[
                Material(
                  color: p.surface2,
                  borderRadius: BorderRadius.circular(10),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: () {
                      Navigator.pop(ctx);
                      onRunPreset('/run ${item.$1}');
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      child: Row(
                        children: [
                          Icon(Icons.terminal_rounded, size: 15, color: p.accent),
                          const SizedBox(width: 9),
                          Expanded(
                            child: Text(
                              item.$1,
                              style: TextStyle(
                                fontFamily: 'Menlo',
                                fontSize: 13,
                                color: p.text,
                              ),
                            ),
                          ),
                          Text(item.$2, style: TextStyle(fontSize: 11.5, color: p.text3)),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 7),
              ],
            ],
          ),
        ),
      );
    },
  );
}

class _PlusMediaActionTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final _PocketPalette palette;
  final VoidCallback onTap;

  const _PlusMediaActionTile({
    super.key,
    required this.icon,
    required this.label,
    required this.palette,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final p = palette;
    return Material(
      color: p.surface2,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: p.border),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 24, color: p.accent),
              const SizedBox(height: 6),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w500,
                  color: p.text,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ComposerAttachmentStrip extends StatelessWidget {
  final List<OutgoingAttachment> attachments;
  final MediaUploadStatus? uploadStatus;
  final _PocketPalette palette;
  final AppL10n l10n;
  final ValueChanged<String> onRemove;
  final VoidCallback onAddMore;

  const _ComposerAttachmentStrip({
    required this.attachments,
    required this.uploadStatus,
    required this.palette,
    required this.l10n,
    required this.onRemove,
    required this.onAddMore,
  });

  @override
  Widget build(BuildContext context) {
    final p = palette;
    final uploading = uploadStatus != null;

    return Container(
      key: const ValueKey('composer_attachment_strip'),
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (uploadStatus != null) ...[
            _buildProgressBar(uploadStatus!, p),
            const SizedBox(height: 6),
          ],
          if (attachments.isNotEmpty)
            SizedBox(
              height: 68,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: attachments.length + (uploading ? 0 : 1),
                separatorBuilder: (_, __) => const SizedBox(width: 8),
                itemBuilder: (_, idx) {
                  if (idx == attachments.length) {
                    return _buildAddTile(p);
                  }
                  final att = attachments[idx];
                  return _DraftAttachmentThumb(
                    attachment: att,
                    palette: p,
                    uploading: uploading,
                    onRemove: () => onRemove(att.localId),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildProgressBar(MediaUploadStatus st, _PocketPalette p) {
    final pct = (st.progress * 100).round().clamp(0, 100);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            SizedBox(
              width: 12,
              height: 12,
              child: CircularProgressIndicator(strokeWidth: 1.8, color: p.accent),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                '${st.phaseLabel} (${st.currentIndex}/${st.totalCount}) · ${st.currentName}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11.5, color: p.text2),
              ),
            ),
            Text(
              '$pct%',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: p.accent,
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        ClipRRect(
          borderRadius: BorderRadius.circular(99),
          child: LinearProgressIndicator(
            value: st.progress > 0 ? st.progress : null,
            minHeight: 3,
            backgroundColor: p.surface2,
            color: p.accent,
          ),
        ),
      ],
    );
  }

  Widget _buildAddTile(_PocketPalette p) {
    return GestureDetector(
      onTap: onAddMore,
      child: Container(
        width: 64,
        height: 64,
        decoration: BoxDecoration(
          color: p.surface2,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: p.border),
        ),
        child: Icon(Icons.add_rounded, size: 22, color: p.text2),
      ),
    );
  }
}

class _DraftAttachmentThumb extends StatelessWidget {
  final OutgoingAttachment attachment;
  final _PocketPalette palette;
  final bool uploading;
  final VoidCallback onRemove;

  const _DraftAttachmentThumb({
    required this.attachment,
    required this.palette,
    required this.uploading,
    required this.onRemove,
  });

  void _openImagePreview(BuildContext context) {
    _showFullScreenImageViewer(
      context,
      ChatAttachment(
        kind: 'image',
        clientMsgId: attachment.localId,
        senderId: '',
        conversationId: '',
        peer: '',
        name: attachment.name,
        mime: attachment.mime,
        size: attachment.size,
        width: attachment.width,
        height: attachment.height,
        localPath: attachment.localPath,
      ),
      palette,
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = palette;
    final hasFile =
        attachment.localPath.isNotEmpty && File(attachment.localPath).existsSync();
    return SizedBox(
      width: 68,
      height: 68,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: Padding(
              padding: const EdgeInsets.only(top: 4, right: 4),
              child: GestureDetector(
                key: ValueKey('preview_attachment_${attachment.localId}'),
                behavior: HitTestBehavior.opaque,
                onTap: attachment.kind == PrivateMediaKind.image
                    ? () => _openImagePreview(context)
                    : null,
                child: Container(
                  decoration: BoxDecoration(
                    color: p.surface2,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: p.border),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: attachment.isImage && hasFile
                      ? Image.file(
                          File(attachment.localPath),
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => _buildFallbackIcon(p),
                        )
                      : _buildFallbackIcon(p),
                ),
              ),
            ),
          ),
          if (!uploading)
            Positioned(
              top: 0,
              right: 0,
              child: GestureDetector(
                key: ValueKey('remove_attachment_${attachment.localId}'),
                behavior: HitTestBehavior.opaque,
                onTap: onRemove,
                child: Container(
                  width: 20,
                  height: 20,
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.72),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.close_rounded, size: 13, color: Colors.white),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildFallbackIcon(_PocketPalette p) {
    return Padding(
      padding: const EdgeInsets.all(6),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            attachment.isVideo
                ? Icons.play_circle_filled_rounded
                : Icons.image_outlined,
            size: 22,
            color: p.accent,
          ),
          const SizedBox(height: 3),
          Text(
            attachment.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 9.5, color: p.text2),
          ),
        ],
      ),
    );
  }
}
