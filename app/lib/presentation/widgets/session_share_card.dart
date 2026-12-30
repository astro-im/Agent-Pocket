part of '../../main.dart';

class _SessionShareLongImageCard extends StatelessWidget {
  final GlobalKey? captureKey;
  final PocketSession session;
  final List<ChatEntry> entries;
  final String toolLabel;
  final String? modelLabel;
  final bool maskPaths;
  final bool darkCard;
  final AppL10n l10n;

  const _SessionShareLongImageCard({
    this.captureKey,
    required this.session,
    required this.entries,
    required this.toolLabel,
    required this.modelLabel,
    required this.maskPaths,
    required this.darkCard,
    required this.l10n,
  });

  @override
  Widget build(BuildContext context) {
    final cp = _PocketPalette.of(darkCard);
    final title = SessionShareFormatter.sanitizeText(
      session.title.trim().isNotEmpty ? session.title : 'Agent-Pocket',
      maskPaths: maskPaths,
    );
    final proj = SessionShareFormatter.sanitizeText(
      session.effectiveProjectName,
      maskPaths: maskPaths,
    );

    final card = Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 18),
      decoration: BoxDecoration(
        color: cp.bg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: cp.border),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _ToolAvatar(toolId: session.toolId, size: 22, p: cp),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w700,
                    color: cp.text,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              _metaTag(toolLabel, cp),
              if (proj.isNotEmpty) _metaTag(proj, cp),
              if (modelLabel != null) _metaTag(modelLabel!, cp),
            ],
          ),
          const SizedBox(height: 14),
          Divider(height: 1, color: cp.border),
          const SizedBox(height: 14),
          for (final m in entries) ...[
            _buildEntry(m, cp),
            const SizedBox(height: 12),
          ],
          const SizedBox(height: 4),
          Divider(height: 1, color: cp.border),
          const SizedBox(height: 14),
          _buildPromoFooter(cp),
        ],
      ),
    );

    if (captureKey != null) {
      return RepaintBoundary(key: captureKey, child: card);
    }
    return card;
  }

  Widget _buildPromoFooter(_PocketPalette cp) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: cp.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: cp.border),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: Image.asset(
                        'assets/brand/logo.png',
                        width: 22,
                        height: 22,
                        errorBuilder: (_, __, ___) =>
                            Icon(Icons.bolt_rounded, size: 20, color: cp.accent),
                      ),
                    ),
                    const SizedBox(width: 7),
                    Text(
                      l10n.t('语兜 · Agent-Pocket', 'Agent-Pocket'),
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: cp.text,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  l10n.t(
                    '手机随时操控电脑上的 AI 编程助手',
                    'Control desktop AI coding agents from your phone',
                  ),
                  style: TextStyle(fontSize: 11.5, height: 1.35, color: cp.text2),
                ),
                const SizedBox(height: 5),
                Text(
                  l10n.t(
                    '长按识别二维码访问 ${SessionShareFormatter.kOfficialWebsiteHost}',
                    'Scan QR to visit ${SessionShareFormatter.kOfficialWebsiteHost}',
                  ),
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    color: cp.accent,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: cp.border),
            ),
            child: const _ShareQrCode(
              data: SessionShareFormatter.kOfficialWebsiteUrl,
              size: 72,
            ),
          ),
        ],
      ),
    );
  }

  Widget _metaTag(String text, _PocketPalette cp) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: cp.surface2,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: cp.border),
      ),
      child: Text(text, style: TextStyle(fontSize: 11, color: cp.text2)),
    );
  }

  Widget _buildEntry(ChatEntry m, _PocketPalette cp) {
    final body = SessionShareFormatter.entryBody(m, maskPaths: maskPaths);
    if (m.kind == MessageKind.user) {
      return Align(
        alignment: Alignment.centerRight,
        child: Container(
          constraints: const BoxConstraints(maxWidth: 320),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          decoration: BoxDecoration(
            color: cp.accent,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Text(
            body,
            style: const TextStyle(
              fontSize: 13.5,
              height: 1.45,
              color: Colors.white,
            ),
          ),
        ),
      );
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: cp.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: cp.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            m.kind == MessageKind.assistant
                ? toolLabel
                : (m.kind == MessageKind.cli
                    ? l10n.t('终端输出', 'CLI Output')
                    : l10n.t('系统消息', 'Notice')),
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: cp.text3,
            ),
          ),
          const SizedBox(height: 6),
          MarkdownBody(
            data: body,
            softLineBreak: true,
            styleSheet: MarkdownStyleSheet(
              p: TextStyle(fontSize: 13.5, height: 1.5, color: cp.text),
              code: TextStyle(
                fontSize: 12,
                fontFamily: 'monospace',
                color: cp.accent,
                backgroundColor: cp.surface2,
              ),
              codeblockDecoration: BoxDecoration(
                color: cp.surface2,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: cp.border),
              ),
              blockquoteDecoration: BoxDecoration(
                color: cp.surface2,
                border: Border(left: BorderSide(color: cp.accent, width: 3)),
              ),
              listBullet: TextStyle(fontSize: 13.5, color: cp.text2),
              h1: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: cp.text),
              h2: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: cp.text),
              h3: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: cp.text),
            ),
          ),
        ],
      ),
    );
  }
}

class _ShareQrCode extends StatelessWidget {
  final String data;
  final double size;

  const _ShareQrCode({required this.data, required this.size});

  @override
  Widget build(BuildContext context) {
    final qrCode = QrCode(
      payload: QrPayload.fromString(data),
      errorCorrectLevel: QrErrorCorrectLevel.medium,
    );
    final qrImage = QrImage(qrCode);
    return CustomPaint(
      size: Size.square(size),
      painter: _ShareQrPainter(qrImage),
    );
  }
}

class _ShareQrPainter extends CustomPainter {
  final QrImage qrImage;
  const _ShareQrPainter(this.qrImage);

  @override
  void paint(Canvas canvas, Size size) {
    final bgPaint = Paint()..color = Colors.white;
    canvas.drawRect(Offset.zero & size, bgPaint);

    final count = qrImage.moduleCount;
    if (count <= 0) return;
    final moduleSize = size.width / count;
    final fgPaint = Paint()
      ..color = const Color(0xFF111827)
      ..isAntiAlias = false;

    for (var y = 0; y < count; y++) {
      for (var x = 0; x < count; x++) {
        if (qrImage.isDark(y, x)) {
          canvas.drawRect(
            Rect.fromLTWH(
              x * moduleSize,
              y * moduleSize,
              moduleSize + 0.25,
              moduleSize + 0.25,
            ),
            fgPaint,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _ShareQrPainter oldDelegate) =>
      oldDelegate.qrImage != qrImage;
}
