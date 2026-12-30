import '../src/pocket_controller.dart';

/// Share scope for exporting a session.
enum SessionShareScope { latestTurn, allMessages, custom }

/// Share output format.
enum SessionShareFormat { longImage, markdownFile, plainText }

/// Pure domain formatter for preparing session conversations for sharing
/// (WeChat long image, Markdown file, or plain text copy).
class SessionShareFormatter {
  static const String kOfficialWebsiteUrl = 'https://codepixel.top/agent-pocket/';
  static const String kOfficialWebsiteHost = 'codepixel.top/agent-pocket';

  static final RegExp _macUserPathRe = RegExp(r'/Users/[^/\s`"\x27)]+');
  static final RegExp _linuxUserPathRe = RegExp(r'/home/[^/\s`"\x27)]+');
  static final RegExp _winUserPathRe = RegExp(
    r'[A-Za-z]:\\Users\\[^\\\s`"\x27)]+',
  );
  static final RegExp _hiddenRefCommentRe = RegExp(
    r'^[ \t]*\[//\]:[ \t]*#[ \t]*\([^\n]*\)[ \t]*$',
    multiLine: true,
  );
  static final RegExp _unsafeFileNameRe = RegExp(r'[\\/:*?"<>|\r\n\t]+');

  /// Returns whether a [ChatEntry] is eligible for sharing (excludes recalled
  /// messages, transient status notices, and completely empty placeholders).
  static bool isShareable(ChatEntry m) {
    if (m.recalled) return false;
    if (m.kind == MessageKind.status) return false;
    final hasText = m.text.trim().isNotEmpty;
    final hasAttachments = m.attachments.isNotEmpty;
    return hasText || hasAttachments;
  }

  /// Extracts all shareable entries in original chronological order.
  static List<ChatEntry> shareableEntries(List<ChatEntry> all) =>
      all.where(isShareable).toList(growable: false);

  /// Extracts the latest Q&A turn from [shareable] entries:
  /// starts from the last user message through the end of the conversation.
  /// If there is no user message, returns up to the last 2 entries.
  static List<ChatEntry> latestTurnEntries(List<ChatEntry> shareable) {
    if (shareable.isEmpty) return const [];
    for (var i = shareable.length - 1; i >= 0; i--) {
      if (shareable[i].kind == MessageKind.user) {
        return shareable.sublist(i);
      }
    }
    final start = shareable.length > 2 ? shareable.length - 2 : 0;
    return shareable.sublist(start);
  }

  /// Selects entries according to [scope] and optional [customIndices]
  /// (indices into [shareable]).
  static List<ChatEntry> selectEntries(
    List<ChatEntry> shareable, {
    required SessionShareScope scope,
    Set<int> customIndices = const {},
  }) {
    switch (scope) {
      case SessionShareScope.latestTurn:
        return latestTurnEntries(shareable);
      case SessionShareScope.allMessages:
        return List<ChatEntry>.unmodifiable(shareable);
      case SessionShareScope.custom:
        if (customIndices.isEmpty) return const [];
        final sorted = customIndices
            .where((i) => i >= 0 && i < shareable.length)
            .toList()
          ..sort();
        return sorted.map((i) => shareable[i]).toList(growable: false);
    }
  }

  /// Sanitizes local home paths and removes hidden internal markdown comments.
  static String sanitizeText(String raw, {required bool maskPaths}) {
    var out = raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    out = out.replaceAll(_hiddenRefCommentRe, '').trim();
    if (!maskPaths || out.isEmpty) return out;
    out = out.replaceAll(_macUserPathRe, '~');
    out = out.replaceAll(_linuxUserPathRe, '~');
    out = out.replaceAll(_winUserPathRe, r'%USERPROFILE%');
    return out;
  }

  /// Returns display text for a single entry (with attachment summary if text
  /// is empty or alongside attachments).
  static String entryBody(ChatEntry m, {required bool maskPaths}) {
    final body = sanitizeText(m.text, maskPaths: maskPaths);
    if (m.attachments.isEmpty) return body;
    final attNote = m.attachments.map((a) {
      final name = a.name.trim().isNotEmpty ? a.name.trim() : (a.isImage ? '图片' : '文件');
      return a.isImage ? '[图片: $name]' : '[附件: $name]';
    }).join(' ');
    if (body.isEmpty) return attNote;
    return '$body\n$attNote';
  }

  /// Builds a clean Markdown document for `.md` file export or clipboard copy.
  static String buildMarkdown({
    required PocketSession session,
    required List<ChatEntry> entries,
    required String toolDisplayName,
    required bool maskPaths,
    String? modelLabel,
  }) {
    final title = sanitizeText(
      session.title.trim().isNotEmpty ? session.title : 'Agent-Pocket 会话',
      maskPaths: maskPaths,
    );
    final proj = sanitizeText(
      session.effectiveProjectName,
      maskPaths: maskPaths,
    );
    final buf = StringBuffer()..writeln('# $title\n');
    final metaParts = <String>[
      if (toolDisplayName.trim().isNotEmpty) '工具：$toolDisplayName',
      if (proj.isNotEmpty) '项目：$proj',
      if (modelLabel != null && modelLabel.trim().isNotEmpty) '模型：${modelLabel.trim()}',
    ];
    if (metaParts.isNotEmpty) {
      buf.writeln('> ${metaParts.join(' · ')}\n');
    }

    for (final m in entries) {
      final body = entryBody(m, maskPaths: maskPaths);
      if (body.isEmpty) continue;
      final roleHeading = switch (m.kind) {
        MessageKind.user => '### 我',
        MessageKind.assistant => '### ${toolDisplayName.isNotEmpty ? toolDisplayName : 'AI'}',
        MessageKind.cli => '### 终端输出',
        MessageKind.error => '### 错误提示',
        MessageKind.question => '### 待确认问题',
        MessageKind.approval => '### 权限审批',
        MessageKind.diff => '### 代码变更',
        MessageKind.status => '### 状态',
      };
      buf.writeln(roleHeading);
      buf.writeln();
      if (m.kind == MessageKind.cli && !body.startsWith('```')) {
        buf.writeln('```text');
        buf.writeln(body);
        buf.writeln('```');
      } else {
        buf.writeln(body);
      }
      buf.writeln();
    }

    buf.writeln('---');
    buf.writeln('*由 [语兜 · Agent-Pocket]($kOfficialWebsiteUrl) 导出 · $kOfficialWebsiteUrl*');
    return buf.toString().trimRight();
  }

  /// Builds readable plain text suitable for direct paste into WeChat chat.
  static String buildPlainText({
    required PocketSession session,
    required List<ChatEntry> entries,
    required String toolDisplayName,
    required bool maskPaths,
    String? modelLabel,
  }) {
    final title = sanitizeText(
      session.title.trim().isNotEmpty ? session.title : 'Agent-Pocket 会话',
      maskPaths: maskPaths,
    );
    final buf = StringBuffer()..writeln('【$title】');
    final meta = <String>[
      if (toolDisplayName.trim().isNotEmpty) toolDisplayName,
      if (modelLabel != null && modelLabel.trim().isNotEmpty) modelLabel.trim(),
    ];
    if (meta.isNotEmpty) {
      buf.writeln(meta.join(' · '));
    }
    buf.writeln();
    for (final m in entries) {
      final raw = entryBody(m, maskPaths: maskPaths);
      if (raw.isEmpty) continue;
      final label = switch (m.kind) {
        MessageKind.user => '我',
        MessageKind.assistant => toolDisplayName.isNotEmpty ? toolDisplayName : 'AI',
        MessageKind.cli => '终端',
        MessageKind.error => '错误',
        MessageKind.question => '问题',
        MessageKind.approval => '审批',
        MessageKind.diff => '变更',
        MessageKind.status => '状态',
      };
      buf.writeln('$label：');
      buf.writeln(raw);
      buf.writeln();
    }
    buf.write('—— 来自 语兜 (Agent-Pocket) $kOfficialWebsiteUrl');
    return buf.toString().trimRight();
  }

  /// Produces a safe cross-platform filename stem (without extension).
  static String buildSafeFileStem(String rawTitle) {
    var s = rawTitle.trim().replaceAll(_unsafeFileNameRe, '_');
    s = s.replaceAll(RegExp(r'\s+'), '_');
    s = s.replaceAll(RegExp(r'_+'), '_').replaceAll(RegExp(r'^_+|_+$'), '');
    if (s.isEmpty) s = 'agent_pocket_session';
    if (s.length > 48) s = s.substring(0, 48);
    return s;
  }
}
