part of '../../main.dart';

void _showSessionShareSheet(
  BuildContext context,
  PocketController ctrl,
  PocketSession session,
  _PocketPalette p,
) {
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: p.sheetBg,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (_) => _SessionShareSheet(ctrl: ctrl, session: session, p: p),
  );
}

class _SessionShareSheet extends StatefulWidget {
  final PocketController ctrl;
  final PocketSession session;
  final _PocketPalette p;

  const _SessionShareSheet({
    required this.ctrl,
    required this.session,
    required this.p,
  });

  @override
  State<_SessionShareSheet> createState() => _SessionShareSheetState();
}

class _SessionShareSheetState extends State<_SessionShareSheet> {
  late final List<ChatEntry> _shareable;
  late Set<int> _customIndices;

  SessionShareScope _scope = SessionShareScope.latestTurn;
  SessionShareFormat _format = SessionShareFormat.longImage;
  bool _maskPaths = true;
  late bool _darkCard;
  bool _exporting = false;
  String? _feedback;

  @override
  void initState() {
    super.initState();
    _shareable = SessionShareFormatter.shareableEntries(widget.session.messages);
    final latest = SessionShareFormatter.latestTurnEntries(_shareable);
    final latestStart = _shareable.length - latest.length;
    _customIndices = {
      for (var i = latestStart; i < _shareable.length; i++) i,
    };
    _darkCard = widget.ctrl.isDarkMode;
  }

  List<ChatEntry> get _selectedEntries => SessionShareFormatter.selectEntries(
        _shareable,
        scope: _scope,
        customIndices: _customIndices,
      );

  String get _toolLabel => _toolDisplayName(widget.session.toolId, widget.ctrl.l10n);

  String? get _modelLabel {
    final m = widget.session.model.trim();
    return m.isNotEmpty ? m : null;
  }

  String _buildMarkdown(List<ChatEntry> entries) => SessionShareFormatter.buildMarkdown(
        session: widget.session,
        entries: entries,
        toolDisplayName: _toolLabel,
        maskPaths: _maskPaths,
        modelLabel: _modelLabel,
      );

  String _buildPlainText(List<ChatEntry> entries) => SessionShareFormatter.buildPlainText(
        session: widget.session,
        entries: entries,
        toolDisplayName: _toolLabel,
        maskPaths: _maskPaths,
        modelLabel: _modelLabel,
      );

  Future<void> _copySelected() async {
    final entries = _selectedEntries;
    if (entries.isEmpty) return;
    final text = _format == SessionShareFormat.plainText
        ? _buildPlainText(entries)
        : _buildMarkdown(entries);
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    final l = widget.ctrl.l10n;
    setState(() {
      _feedback = l.t('已复制到剪贴板，可直接粘贴到微信', 'Copied to clipboard');
    });
  }

  Future<void> _handleShare(BuildContext btnCtx) async {
    final entries = _selectedEntries;
    if (entries.isEmpty || _exporting) return;
    final l = widget.ctrl.l10n;
    final origin = SessionShareExporter.resolveShareOrigin(btnCtx);
    final stem = SessionShareFormatter.buildSafeFileStem(widget.session.title);
    final subject = SessionShareFormatter.sanitizeText(
      widget.session.title,
      maskPaths: _maskPaths,
    );

    setState(() {
      _exporting = true;
      _feedback = null;
    });
    try {
      switch (_format) {
        case SessionShareFormat.longImage:
          final count = await SessionShareExporter.shareWidgetAsLongImage(
            context: context,
            cardBuilder: (captureKey) => _SessionShareLongImageCard(
              captureKey: captureKey,
              session: widget.session,
              entries: entries,
              toolLabel: _toolLabel,
              modelLabel: _modelLabel,
              maskPaths: _maskPaths,
              darkCard: _darkCard,
              l10n: l,
            ),
            fileStem: stem,
            subject: subject,
            shareOrigin: origin,
          );
          if (mounted && count > 1) {
            setState(() {
              _feedback = l.t(
                '内容超长，已自动切分为 $count 张高清长图分享',
                'Split into $count HD long images for sharing',
              );
            });
          }
          break;
        case SessionShareFormat.markdownFile:
          await SessionShareExporter.shareMarkdownFile(
            fileStem: stem,
            markdownContent: _buildMarkdown(entries),
            subject: subject,
            shareOrigin: origin,
          );
          break;
        case SessionShareFormat.plainText:
          await SessionShareExporter.sharePlainText(
            plainText: _buildPlainText(entries),
            subject: subject,
            shareOrigin: origin,
          );
          break;
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _feedback = l.t('分享失败：$e', 'Share failed: $e');
        });
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Widget _buildChoiceChip({
    required String label,
    required bool selected,
    required VoidCallback onTap,
    IconData? icon,
  }) {
    final p = widget.p;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(18),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? p.accentSoft : p.surface2,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: selected ? p.accent : p.border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 14, color: selected ? p.accent : p.text2),
              const SizedBox(width: 4),
            ],
            Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                color: selected ? p.accent : p.text2,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCustomPicker(AppL10n l) {
    final p = widget.p;
    return Container(
      margin: const EdgeInsets.only(top: 10),
      constraints: const BoxConstraints(maxHeight: 165),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: p.border),
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Row(
              children: [
                Text(
                  l.t(
                    '已勾选 ${_customIndices.length}/${_shareable.length} 条消息',
                    'Selected ${_customIndices.length}/${_shareable.length}',
                  ),
                  style: TextStyle(fontSize: 12, color: p.text2),
                ),
                const Spacer(),
                TextButton(
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  onPressed: () {
                    setState(() {
                      if (_customIndices.length == _shareable.length) {
                        _customIndices.clear();
                      } else {
                        _customIndices = {
                          for (var i = 0; i < _shareable.length; i++) i,
                        };
                      }
                    });
                  },
                  child: Text(
                    _customIndices.length == _shareable.length
                        ? l.t('清空', 'Clear')
                        : l.t('全选', 'All'),
                    style: TextStyle(fontSize: 12, color: p.accent),
                  ),
                ),
              ],
            ),
          ),
          Divider(height: 1, color: p.border),
          Expanded(
            child: ListView.builder(
              itemCount: _shareable.length,
              itemBuilder: (_, idx) {
                final m = _shareable[idx];
                final checked = _customIndices.contains(idx);
                final role = m.kind == MessageKind.user
                    ? l.t('我', 'Me')
                    : _toolLabel;
                final preview = stripMarkdownForPreview(
                  SessionShareFormatter.entryBody(m, maskPaths: _maskPaths),
                );
                return CheckboxListTile(
                  dense: true,
                  visualDensity: VisualDensity.compact,
                  value: checked,
                  activeColor: p.accent,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: Text(
                    '$role · ${preview.isEmpty ? '...' : preview}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12.5, color: p.text),
                  ),
                  onChanged: (v) {
                    setState(() {
                      if (v == true) {
                        _customIndices.add(idx);
                      } else {
                        _customIndices.remove(idx);
                      }
                    });
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLongImageCard(List<ChatEntry> entries, AppL10n l) {
    return _SessionShareLongImageCard(
      session: widget.session,
      entries: entries,
      toolLabel: _toolLabel,
      modelLabel: _modelLabel,
      maskPaths: _maskPaths,
      darkCard: _darkCard,
      l10n: l,
    );
  }

  Widget _buildTextPreview(List<ChatEntry> entries) {
    final p = widget.p;
    final content = _format == SessionShareFormat.plainText
        ? _buildPlainText(entries)
        : _buildMarkdown(entries);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: p.border),
      ),
      child: SelectableText(
        content,
        style: TextStyle(
          fontSize: 12.5,
          height: 1.5,
          fontFamily: _format == SessionShareFormat.markdownFile ? 'monospace' : null,
          color: p.text,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.p;
    final l = widget.ctrl.l10n;
    final entries = _selectedEntries;
    final maxH = MediaQuery.of(context).size.height * 0.86;

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxH),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: p.border,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Text(
                  l.t('分享会话', 'Share Session'),
                  style: TextStyle(
                    fontSize: 16.5,
                    fontWeight: FontWeight.w700,
                    color: p.text,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  l.t('${entries.length} 条', '${entries.length} msgs'),
                  style: TextStyle(fontSize: 12.5, color: p.text3),
                ),
                const Spacer(),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  onPressed: () => Navigator.pop(context),
                  icon: Icon(Icons.close_rounded, size: 20, color: p.text2),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _buildChoiceChip(
                  label: l.t('最近一轮', 'Latest Turn'),
                  selected: _scope == SessionShareScope.latestTurn,
                  onTap: () => setState(() => _scope = SessionShareScope.latestTurn),
                ),
                _buildChoiceChip(
                  label: l.t('全部消息', 'All'),
                  selected: _scope == SessionShareScope.allMessages,
                  onTap: () => setState(() => _scope = SessionShareScope.allMessages),
                ),
                _buildChoiceChip(
                  label: l.t('自选消息', 'Custom'),
                  selected: _scope == SessionShareScope.custom,
                  onTap: () => setState(() => _scope = SessionShareScope.custom),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                _buildChoiceChip(
                  icon: Icons.image_outlined,
                  label: l.t('精美长图', 'Long Image'),
                  selected: _format == SessionShareFormat.longImage,
                  onTap: () => setState(() => _format = SessionShareFormat.longImage),
                ),
                _buildChoiceChip(
                  icon: Icons.description_outlined,
                  label: l.t('Markdown 文件', 'Markdown File'),
                  selected: _format == SessionShareFormat.markdownFile,
                  onTap: () => setState(() => _format = SessionShareFormat.markdownFile),
                ),
                _buildChoiceChip(
                  icon: Icons.notes_rounded,
                  label: l.t('纯文本', 'Plain Text'),
                  selected: _format == SessionShareFormat.plainText,
                  onTap: () => setState(() => _format = SessionShareFormat.plainText),
                ),
                _buildChoiceChip(
                  icon: _maskPaths ? Icons.shield_outlined : Icons.shield_moon_outlined,
                  label: l.t('路径脱敏', 'Mask Paths'),
                  selected: _maskPaths,
                  onTap: () => setState(() => _maskPaths = !_maskPaths),
                ),
                if (_format == SessionShareFormat.longImage)
                  _buildChoiceChip(
                    icon: _darkCard ? Icons.dark_mode_outlined : Icons.light_mode_outlined,
                    label: _darkCard ? l.t('深色图', 'Dark') : l.t('浅色图', 'Light'),
                    selected: false,
                    onTap: () => setState(() => _darkCard = !_darkCard),
                  ),
              ],
            ),
            if (_scope == SessionShareScope.custom && _shareable.isNotEmpty)
              _buildCustomPicker(l),
            const SizedBox(height: 12),
            Expanded(
              child: entries.isEmpty
                  ? Center(
                      child: Text(
                        l.t('暂无可分享的消息', 'No shareable messages'),
                        style: TextStyle(fontSize: 13.5, color: p.text3),
                      ),
                    )
                  : SingleChildScrollView(
                      child: _format == SessionShareFormat.longImage
                          ? _buildLongImageCard(entries, l)
                          : _buildTextPreview(entries),
                    ),
            ),
            if (_feedback != null) ...[
              const SizedBox(height: 8),
              Text(
                _feedback!,
                style: TextStyle(fontSize: 12, color: p.accent),
              ),
            ],
            const SizedBox(height: 12),
            Row(
              children: [
                OutlinedButton.icon(
                  onPressed: entries.isEmpty ? null : _copySelected,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: p.text,
                    side: BorderSide(color: p.border),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  icon: const Icon(Icons.copy_rounded, size: 16),
                  label: Text(l.t('复制文本', 'Copy')),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Builder(
                    builder: (btnCtx) => ElevatedButton.icon(
                      onPressed: (entries.isEmpty || _exporting)
                          ? null
                          : () => _handleShare(btnCtx),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: p.accent,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      icon: _exporting
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.ios_share_rounded, size: 17),
                      label: Text(
                        _exporting
                            ? l.t('正在生成…', 'Preparing…')
                            : l.t('分享到微信 / 更多', 'Share to WeChat / More'),
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
