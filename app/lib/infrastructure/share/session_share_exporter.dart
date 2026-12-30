import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

/// Infrastructure helper that renders a full-height offscreen long image into
/// PNG file(s) (never clipped by scroll viewports), writes temporary Markdown
/// files, and invokes the OS share sheet (WeChat, etc.).
class SessionShareExporter {
  static const double _kLongImageLogicalWidth = 390.0;
  static const int _kMaxSingleImageHeightPx = 14000;
  static const int _kMaxTotalRasterPx = 28000;

  static Future<Directory> _ensureShareTempDir() async {
    final tmp = await getTemporaryDirectory();
    final dir = Directory('${tmp.path}/agent_pocket_share');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  /// Computes a safe share popover origin rect for iPad (required by iOS
  /// `UIActivityViewController` on iPadOS).
  static Rect? resolveShareOrigin(BuildContext context) {
    final renderObj = context.findRenderObject();
    if (renderObj is RenderBox && renderObj.hasSize) {
      final offset = renderObj.localToGlobal(Offset.zero);
      if (renderObj.size.width > 0 && renderObj.size.height > 0) {
        return offset & renderObj.size;
      }
    }
    final size = MediaQuery.maybeOf(context)?.size;
    if (size != null && size.width > 0 && size.height > 0) {
      return Rect.fromLTWH(size.width / 2 - 1, size.height - 80, 2, 2);
    }
    return null;
  }

  /// Mounts [cardBuilder] offscreen at fixed width with unbounded height so the
  /// entire conversation renders into a single crisp long PNG (never clipped by
  /// screen height or `SingleChildScrollView`), then opens the OS share sheet.
  static Future<int> shareWidgetAsLongImage({
    required BuildContext context,
    required Widget Function(GlobalKey captureKey) cardBuilder,
    required String fileStem,
    required String subject,
    Rect? shareOrigin,
  }) async {
    final overlay = Overlay.of(context, rootOverlay: true);
    final captureKey = GlobalKey();
    final entry = OverlayEntry(
      builder: (overlayCtx) => Positioned(
        left: -10000,
        top: 0,
        child: Material(
          type: MaterialType.transparency,
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minWidth: _kLongImageLogicalWidth,
              maxWidth: _kLongImageLogicalWidth,
            ),
            child: cardBuilder(captureKey),
          ),
        ),
      ),
    );

    overlay.insert(entry);
    try {
      // Wait two frames so layout, markdown text, and asset images finish painting.
      await WidgetsBinding.instance.endOfFrame;
      await Future<void>.delayed(const Duration(milliseconds: 60));
      await WidgetsBinding.instance.endOfFrame;

      final boundary =
          captureKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
      if (boundary == null || !boundary.hasSize) {
        throw StateError('长图尚未完成布局，请稍后重试');
      }

      final logicalHeight = boundary.size.height;
      var pixelRatio = 2.5;
      if (logicalHeight > 0 && logicalHeight * pixelRatio > _kMaxSingleImageHeightPx) {
        pixelRatio = (_kMaxSingleImageHeightPx / logicalHeight).clamp(1.5, 2.5);
      }
      if (logicalHeight > 0 && logicalHeight * pixelRatio > _kMaxTotalRasterPx) {
        pixelRatio = (_kMaxTotalRasterPx / logicalHeight).clamp(1.0, 2.0);
      }

      final fullImage = await boundary.toImage(pixelRatio: pixelRatio);
      try {
        final files = await _writePngFiles(fullImage, fileStem);
        await SharePlus.instance.share(
          ShareParams(
            files: files.map((f) => XFile(f.path, mimeType: 'image/png')).toList(),
            subject: subject,
            sharePositionOrigin: shareOrigin,
          ),
        );
        return files.length;
      } finally {
        fullImage.dispose();
      }
    } finally {
      entry.remove();
    }
  }

  static Future<List<File>> _writePngFiles(
    ui.Image fullImage,
    String fileStem,
  ) async {
    final dir = await _ensureShareTempDir();
    final ts = DateTime.now().millisecondsSinceEpoch;
    final w = fullImage.width;
    final h = fullImage.height;

    if (h <= _kMaxSingleImageHeightPx) {
      final data = await fullImage.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) throw StateError('PNG 编码失败');
      final file = File('${dir.path}/${fileStem}_$ts.png');
      await file.writeAsBytes(data.buffer.asUint8List(), flush: true);
      return [file];
    }

    final out = <File>[];
    var y = 0;
    var idx = 1;
    while (y < h) {
      final sliceH =
          (h - y) > _kMaxSingleImageHeightPx ? _kMaxSingleImageHeightPx : (h - y);
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.drawImageRect(
        fullImage,
        Rect.fromLTWH(0, y.toDouble(), w.toDouble(), sliceH.toDouble()),
        Rect.fromLTWH(0, 0, w.toDouble(), sliceH.toDouble()),
        Paint(),
      );
      final picture = recorder.endRecording();
      final sliceImg = await picture.toImage(w, sliceH);
      Uint8List? bytes;
      try {
        final bd = await sliceImg.toByteData(format: ui.ImageByteFormat.png);
        bytes = bd?.buffer.asUint8List();
      } finally {
        sliceImg.dispose();
        picture.dispose();
      }
      if (bytes == null) throw StateError('分页 PNG 编码失败');
      final file = File('${dir.path}/${fileStem}_${ts}_p$idx.png');
      await file.writeAsBytes(bytes, flush: true);
      out.add(file);
      y += sliceH;
      idx += 1;
    }
    return out;
  }

  /// Writes [markdownContent] to a `.md` file and opens the OS share sheet.
  static Future<void> shareMarkdownFile({
    required String fileStem,
    required String markdownContent,
    required String subject,
    Rect? shareOrigin,
  }) async {
    final dir = await _ensureShareTempDir();
    final file = File('${dir.path}/$fileStem.md');
    await file.writeAsString(markdownContent, flush: true);
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(file.path, mimeType: 'text/markdown')],
        subject: subject,
        sharePositionOrigin: shareOrigin,
      ),
    );
  }

  /// Shares [plainText] directly via the OS share sheet.
  static Future<void> sharePlainText({
    required String plainText,
    required String subject,
    Rect? shareOrigin,
  }) async {
    await SharePlus.instance.share(
      ShareParams(
        text: plainText,
        subject: subject,
        sharePositionOrigin: shareOrigin,
      ),
    );
  }
}
