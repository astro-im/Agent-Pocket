part of '../../main.dart';

/// Antigravity Artifact 预览卡片解析结果（Plan / Daily Report Preview / Walkthrough 等）。
class ArtifactCardPayload {
  final String title;
  final String fileName;
  final String path;
  final String summary;
  final bool requestFeedback;

  const ArtifactCardPayload({
    required this.title,
    required this.fileName,
    required this.path,
    required this.summary,
    required this.requestFeedback,
  });

  String get fileHref {
    if (path.startsWith('file://')) return path;
    return 'file://${Uri.encodeFull(path)}';
  }
}

const String _kArtifactMarkerPrefix = '[//]: # (ap:artifact:';

/// 从助手消息文本中解析 Antigravity Artifact 元数据；非 Artifact 消息返回 null。
ArtifactCardPayload? parseArtifactCardPayload(String raw) {
  final trimmed = raw.trimLeft();
  if (!trimmed.startsWith(_kArtifactMarkerPrefix)) return null;
  final firstNewline = trimmed.indexOf('\n');
  final headerLine =
      firstNewline >= 0 ? trimmed.substring(0, firstNewline).trimRight() : trimmed.trimRight();
  if (!headerLine.endsWith(')')) return null;

  final jsonText = headerLine.substring(
    _kArtifactMarkerPrefix.length,
    headerLine.length - 1,
  );
  try {
    final decoded = jsonDecode(jsonText);
    if (decoded is! Map) return null;
    final path = (decoded['path'] ?? '').toString().trim();
    if (path.isEmpty) return null;
    final fileName = (decoded['file'] ?? '').toString().trim();
    final title = (decoded['title'] ?? '').toString().trim();
    final summary = (decoded['summary'] ?? '').toString().trim();
    final requestFeedback = decoded['request_feedback'] == true;
    final resolvedFile =
        fileName.isNotEmpty ? fileName : path.split(RegExp(r'[/\\]')).last;
    return ArtifactCardPayload(
      title: title.isNotEmpty ? title : resolvedFile,
      fileName: resolvedFile,
      path: path,
      summary: summary,
      requestFeedback: requestFeedback,
    );
  } catch (_) {
    return null;
  }
}

/// Antigravity Artifact 文档预览卡片渲染器（可一键全屏预览 Markdown，支持计划待确认快捷继续）。
class ArtifactCardMessageRenderer implements IMessageRenderer {
  const ArtifactCardMessageRenderer();

  @override
  bool supports(ChatEntry entry) =>
      entry.kind == MessageKind.assistant &&
      !entry.recalled &&
      parseArtifactCardPayload(entry.text) != null;

  @override
  MessageSlot get slot => MessageSlot.incomingLeft;

  @override
  bool get supportsLongPressActions => true;

  @override
  bool get expandToFullWidth => true;

  @override
  double get bottomSpacing => 12;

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
    final payload = parseArtifactCardPayload(ctx.entry.text);
    if (payload == null) {
      return const AssistantMarkdownRenderer().buildContent(context, ctx);
    }
    final p = ctx.palette;
    final l10n = ctx.l10n;
    final accentColor = payload.requestFeedback ? p.warning : p.accent;
    final badgeText = payload.requestFeedback
        ? l10n.t('方案预览 · 待确认', 'Plan Preview · Review')
        : l10n.t('文档预览', 'Artifact Preview');

    void openPreview() {
      ctx.actions.onOpenLink(context, payload.fileHref, payload.title);
    }

    return Container(
      key: ValueKey('artifact_card_${payload.fileName}'),
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: const BorderRadius.only(
          topLeft: Radius.circular(5),
          topRight: Radius.circular(14),
          bottomLeft: Radius.circular(14),
          bottomRight: Radius.circular(14),
        ),
        border: Border.all(color: accentColor.withValues(alpha: 0.42)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                payload.requestFeedback
                    ? Icons.assignment_outlined
                    : Icons.description_outlined,
                size: 16,
                color: accentColor,
              ),
              const SizedBox(width: 6),
              Text(
                badgeText,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: accentColor,
                ),
              ),
              const Spacer(),
              Flexible(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(
                    color: p.surface2,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    payload.fileName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      fontFamily: 'Menlo',
                      color: p.text2,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          InkWell(
            onTap: openPreview,
            borderRadius: BorderRadius.circular(6),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Text(
                payload.title,
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w700,
                  height: 1.35,
                  color: p.text,
                ),
              ),
            ),
          ),
          if (payload.summary.isNotEmpty) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: p.surface2,
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: p.border),
              ),
              child: Text(
                payload.summary,
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.48,
                  color: p.text2,
                ),
              ),
            ),
          ],
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: payload.requestFeedback
                    ? OutlinedButton.icon(
                        key: const ValueKey('artifact_open_preview_btn'),
                        onPressed: openPreview,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: p.text,
                          side: BorderSide(color: p.border),
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(9),
                          ),
                        ),
                        icon: const Icon(Icons.visibility_outlined, size: 15),
                        label: Text(
                          l10n.t('打开预览', 'Open Preview'),
                          style: const TextStyle(fontSize: 12.5),
                        ),
                      )
                    : FilledButton.icon(
                        key: const ValueKey('artifact_open_preview_btn'),
                        onPressed: openPreview,
                        style: FilledButton.styleFrom(
                          backgroundColor: p.accent,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(9),
                          ),
                        ),
                        icon: const Icon(Icons.visibility_outlined, size: 15),
                        label: Text(
                          l10n.t('打开预览', 'Open Preview'),
                          style: const TextStyle(fontSize: 12.5),
                        ),
                      ),
              ),
              if (payload.requestFeedback) ...[
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton.icon(
                    key: const ValueKey('artifact_proceed_btn'),
                    onPressed: () => ctx.actions.onRunCommand(
                      l10n.t(
                        '确认方案，请按此计划继续执行。',
                        'Approved. Please proceed with this plan.',
                      ),
                    ),
                    style: FilledButton.styleFrom(
                      backgroundColor: p.accent,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(9),
                      ),
                    ),
                    icon: const Icon(Icons.check_rounded, size: 15),
                    label: Text(
                      l10n.t('确认继续', 'Proceed'),
                      style: const TextStyle(fontSize: 12.5),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}
