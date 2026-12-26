part of '../../main.dart';

({String cleanPath, int? startLine, int? endLine}) _parseFileLinkHref(String rawHref) {
  var href = rawHref.trim();
  int? startLine;
  int? endLine;
  final hashIdx = href.indexOf('#');
  if (hashIdx >= 0) {
    final frag = href.substring(hashIdx + 1);
    href = href.substring(0, hashIdx);
    final m = RegExp(r'^L(\d+)(?:-L?(\d+))?$').firstMatch(frag);
    if (m != null) {
      startLine = int.tryParse(m.group(1) ?? '');
      endLine = int.tryParse(m.group(2) ?? '') ?? startLine;
    }
  }
  if (href.startsWith('file://')) {
    href = href.substring(7);
  }
  try {
    href = Uri.decodeFull(href);
  } catch (_) {}
  return (cleanPath: href, startLine: startLine, endLine: endLine);
}

void _handleSessionLinkTap(
  BuildContext context,
  PocketController ctrl,
  _PocketPalette p,
  String href,
  String label,
) {
  final trimmed = href.trim();
  if (trimmed.isEmpty) return;
  if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
    Clipboard.setData(ClipboardData(text: trimmed));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(ctrl.l10n.t('已复制链接：$trimmed', 'Copied link: $trimmed')),
        duration: const Duration(seconds: 2),
      ),
    );
    return;
  }
  final parsed = _parseFileLinkHref(trimmed);
  final sess = ctrl.activeSession;
  Navigator.push(
    context,
    MaterialPageRoute(
      builder: (_) => _RemoteFileViewerPage(
        ctrl: ctrl,
        path: parsed.cleanPath,
        fallbackTitle: label,
        cwd: sess?.cwd ?? '',
        machineUid: sess?.machineUid,
        startLine: parsed.startLine,
        endLine: parsed.endLine,
      ),
    ),
  );
}

class _RemoteFileViewerPage extends StatefulWidget {
  final PocketController ctrl;
  final String path;
  final String fallbackTitle;
  final String cwd;
  final String? machineUid;
  final int? startLine;
  final int? endLine;

  const _RemoteFileViewerPage({
    required this.ctrl,
    required this.path,
    required this.fallbackTitle,
    required this.cwd,
    this.machineUid,
    this.startLine,
    this.endLine,
  });

  @override
  State<_RemoteFileViewerPage> createState() => _RemoteFileViewerPageState();
}

class _RemoteFileViewerPageState extends State<_RemoteFileViewerPage> {
  RemoteFileContent? _file;
  Uint8List? _decodedImageBytes;
  bool _loading = true;
  bool _renderMarkdown = true;

  bool get _isMarkdown {
    final name = (_file?.name.isNotEmpty == true ? _file!.name : widget.path).toLowerCase();
    return name.endsWith('.md') || name.endsWith('.markdown') || name.endsWith('.mdx');
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final res = await widget.ctrl.readRemoteFile(
      path: widget.path,
      cwd: widget.cwd,
      machineUid: widget.machineUid,
    );
    if (!mounted) return;
    Uint8List? imgBytes;
    if (res.ok && res.isImage) {
      try {
        imgBytes = base64Decode(res.contentBase64);
      } catch (_) {}
    }
    setState(() {
      _file = res;
      _decodedImageBytes = imgBytes;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = _PocketPalette.of(widget.ctrl.isDarkMode);
    final l = widget.ctrl.l10n;
    final displayTitle = _file?.name.isNotEmpty == true
        ? _file!.name
        : (widget.fallbackTitle.isNotEmpty
            ? widget.fallbackTitle
            : widget.path.split(RegExp(r'[/\\]')).where((e) => e.isNotEmpty).lastOrNull ?? widget.path);
    final displayPath = ProjectFilterGroup.shortPath(
      _file?.path.isNotEmpty == true ? _file!.path : widget.path,
    );

    return Scaffold(
      backgroundColor: p.bg,
      appBar: AppBar(
        backgroundColor: p.bg,
        titleSpacing: 0,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(displayTitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: p.text)),
            if (displayPath.isNotEmpty)
              Text(displayPath, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: p.text3)),
          ],
        ),
        actions: _buildActions(p, l),
        bottom: PreferredSize(preferredSize: const Size.fromHeight(1), child: Divider(height: 1, color: p.border)),
      ),
      body: _buildBody(p, l),
    );
  }

  List<Widget> _buildActions(_PocketPalette p, AppL10n l) {
    final hasText = _file != null && _file!.ok && !_file!.isBinary && _file!.content.isNotEmpty;
    return [
      if (hasText && _isMarkdown)
        IconButton(
          tooltip: _renderMarkdown ? l.t('查看原文', 'View Source') : l.t('渲染预览', 'Render Markdown'),
          icon: Icon(_renderMarkdown ? Icons.code_rounded : Icons.article_outlined, size: 20, color: p.text2),
          onPressed: () => setState(() => _renderMarkdown = !_renderMarkdown),
        ),
      if (hasText)
        IconButton(
          tooltip: l.t('复制内容', 'Copy'),
          icon: Icon(Icons.copy_rounded, size: 19, color: p.text2),
          onPressed: () {
            Clipboard.setData(ClipboardData(text: _file!.content));
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(l.t('已复制文件内容', 'Copied file content')), duration: const Duration(seconds: 2)),
            );
          },
        ),
      IconButton(
        tooltip: l.t('重新读取', 'Reload'),
        icon: Icon(Icons.refresh_rounded, size: 20, color: p.text2),
        onPressed: _loading ? null : _load,
      ),
    ];
  }

  Widget _buildBody(_PocketPalette p, AppL10n l) {
    if (_loading) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(strokeWidth: 2.2, color: p.accent),
            const SizedBox(height: 12),
            Text(l.t('正在从电脑读取文件…', 'Loading file from computer…'), style: TextStyle(fontSize: 13, color: p.text2)),
          ],
        ),
      );
    }
    final f = _file;
    if (f == null || !f.ok) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.description_outlined, size: 42, color: p.text3),
              const SizedBox(height: 10),
              Text(f?.error.isNotEmpty == true ? f!.error : l.t('无法读取文件', 'Failed to read file'), textAlign: TextAlign.center, style: TextStyle(fontSize: 14, color: p.text2)),
              const SizedBox(height: 14),
              OutlinedButton.icon(
                onPressed: _load,
                icon: const Icon(Icons.refresh_rounded, size: 16),
                label: Text(l.t('重试', 'Retry')),
              ),
            ],
          ),
        ),
      );
    }
    if (f.isImage) {
      return _buildImageView(f, p, l);
    }
    if (f.isBinary) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            l.t('该文件为二进制格式（${(f.sizeBytes / 1024).toStringAsFixed(1)} KB），暂不支持文本预览', 'Binary file (${(f.sizeBytes / 1024).toStringAsFixed(1)} KB) cannot be previewed as text'),
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 13.5, color: p.text2),
          ),
        ),
      );
    }
    return Column(
      children: [
        if (f.truncated)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
            color: p.warningSoft,
            child: Text(
              l.t('文件较大（${(f.sizeBytes / 1024).toStringAsFixed(1)} KB），当前仅预览前 40 KB 内容', 'Large file (${(f.sizeBytes / 1024).toStringAsFixed(1)} KB); showing first 40 KB'),
              style: TextStyle(fontSize: 11.5, color: p.warning, fontWeight: FontWeight.w500),
            ),
          ),
        Expanded(
          child: (_isMarkdown && _renderMarkdown) ? _buildMarkdownView(f, p) : _buildCodeView(f, p),
        ),
      ],
    );
  }

  Widget _buildImageView(RemoteFileContent f, _PocketPalette p, AppL10n l) {
    final bytes = _decodedImageBytes;
    if (bytes == null || bytes.isEmpty) {
      return Center(
        child: Text(
          l.t('图片解码失败', 'Failed to decode image'),
          style: TextStyle(fontSize: 13.5, color: p.text2),
        ),
      );
    }
    final sizeLabel = f.sizeBytes >= 1024 * 1024
        ? '${(f.sizeBytes / (1024 * 1024)).toStringAsFixed(2)} MB'
        : '${(f.sizeBytes / 1024).toStringAsFixed(1)} KB';
    return Column(
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
          color: p.surface2,
          child: Text(
            f.previewCompressed
                ? l.t(
                    '原图 $sizeLabel · 已压缩预览（双指可缩放）',
                    'Original $sizeLabel · Compressed preview (pinch to zoom)',
                  )
                : l.t(
                    '图片预览 · $sizeLabel（双指可缩放）',
                    'Image preview · $sizeLabel (pinch to zoom)',
                  ),
            style: TextStyle(fontSize: 11.5, color: p.text2),
          ),
        ),
        Expanded(
          child: Container(
            color: p.isDark ? const Color(0xFF0E1016) : const Color(0xFFF2F4F8),
            child: InteractiveViewer(
              minScale: 0.5,
              maxScale: 5.0,
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Image.memory(
                    bytes,
                    fit: BoxFit.contain,
                    gaplessPlayback: true,
                    errorBuilder: (_, __, ___) => Text(
                      l.t('无法渲染该图片', 'Unable to render image'),
                      style: TextStyle(fontSize: 13.5, color: p.text2),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildMarkdownView(RemoteFileContent f, _PocketPalette p) {
    final parentDir = f.path.contains('/') ? f.path.substring(0, f.path.lastIndexOf('/')) : widget.cwd;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 32),
      child: MarkdownBody(
        data: f.content,
        selectable: true,
        onTapLink: (text, href, _) {
          if (href == null || href.isEmpty) return;
          final parsed = _parseFileLinkHref(href);
          if (href.startsWith('http://') || href.startsWith('https://')) {
            _handleSessionLinkTap(context, widget.ctrl, p, href, text);
            return;
          }
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => _RemoteFileViewerPage(
                ctrl: widget.ctrl,
                path: parsed.cleanPath,
                fallbackTitle: text,
                cwd: parentDir,
                machineUid: widget.machineUid,
                startLine: parsed.startLine,
                endLine: parsed.endLine,
              ),
            ),
          );
        },
        styleSheet: MarkdownStyleSheet(
          p: TextStyle(fontSize: 14.5, height: 1.6, color: p.text),
          h1: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: p.text),
          h2: TextStyle(fontSize: 17.5, fontWeight: FontWeight.w700, color: p.text),
          h3: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: p.text),
          strong: TextStyle(fontWeight: FontWeight.w700, color: p.text),
          listBullet: TextStyle(fontSize: 14.5, color: p.accent),
          code: TextStyle(fontFamily: 'Menlo', fontSize: 12.5, color: p.violet, backgroundColor: p.codeBg),
          codeblockDecoration: BoxDecoration(color: p.codeBg, borderRadius: BorderRadius.circular(10), border: Border.all(color: p.border)),
          codeblockPadding: const EdgeInsets.all(12),
          blockquoteDecoration: BoxDecoration(border: Border(left: BorderSide(color: p.accent, width: 3))),
          blockquotePadding: const EdgeInsets.only(left: 12),
          a: TextStyle(color: p.accent, decoration: TextDecoration.underline),
        ),
      ),
    );
  }

  Widget _buildCodeView(RemoteFileContent f, _PocketPalette p) {
    final lines = f.content.split('\n');
    return ListView.builder(
      padding: const EdgeInsets.symmetric(vertical: 10),
      itemCount: lines.length,
      itemBuilder: (ctx, idx) {
        final lineNo = idx + 1;
        final highlighted = widget.startLine != null &&
            lineNo >= widget.startLine! &&
            lineNo <= (widget.endLine ?? widget.startLine!);
        return Container(
          color: highlighted ? p.accentSoft : null,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 1.5),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 38,
                child: Text(
                  '$lineNo',
                  textAlign: TextAlign.right,
                  style: TextStyle(fontFamily: 'Menlo', fontSize: 11.5, color: highlighted ? p.accent : p.text3),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: SelectableText(
                  lines[idx],
                  style: TextStyle(fontFamily: 'Menlo', fontSize: 12, height: 1.45, color: p.text),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
