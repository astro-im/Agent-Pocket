import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

/// Lightweight size-rotating file logger for on-device relay diagnostics.
///
/// Writes sanitized, timestamped lines to `<docs>/logs/relay.log` (512 KB cap,
/// rotates to `relay.log.1`). When [nativeWriter] is attached, lines are routed
/// through the native C mutex so Flutter and `im_net_sdk` share `relay.log`
/// without rotation races.
class AppDiagLogger {
  AppDiagLogger({this.maxBytes = 512 * 1024});

  final int maxBytes;
  File? _file;
  void Function(String line)? _nativeWriter;
  Future<void> _writeChain = Future<void>.value();
  final List<String> _pending = <String>[];
  bool _disposed = false;

  String? get logFilePath => _file?.path;

  static final RegExp _jwtPattern =
      RegExp(r'eyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}');
  static final RegExp _secretFieldPattern = RegExp(
    r'(access_token|refresh_token|client_secret|password)\s*[=:]\s*[^\s,;]+',
    caseSensitive: false,
  );

  static String sanitize(String input) {
    var out = input.replaceAll(_jwtPattern, '[REDACTED_JWT]');
    out = out.replaceAllMapped(
      _secretFieldPattern,
      (m) => '${m.group(1)}=[REDACTED]',
    );
    return out;
  }

  void attachNativeWriter(void Function(String line) writer) {
    if (_disposed) return;
    _nativeWriter = writer;
    if (_pending.isNotEmpty) {
      for (final line in _pending) {
        try {
          writer(line.trimRight());
        } catch (_) {}
      }
      _pending.clear();
    }
  }

  Future<void> attachDirectory(Directory docsDir) async {
    if (_disposed) return;
    try {
      final logDir = Directory('${docsDir.path}/logs');
      await logDir.create(recursive: true);
      _file = File('${logDir.path}/relay.log');
      if (_nativeWriter == null && _pending.isNotEmpty) {
        final buffered = _pending.join();
        _pending.clear();
        _enqueueWrite(buffered);
      }
    } catch (_) {
      // Diagnostic logging must never break app startup.
    }
  }

  void log(String tag, String msg) {
    final safeMsg = sanitize(msg);
    final now = DateTime.now();
    final date =
        '${now.year.toString().padLeft(4, '0')}-'
        '${now.month.toString().padLeft(2, '0')}-'
        '${now.day.toString().padLeft(2, '0')}';
    final ts =
        '${now.hour.toString().padLeft(2, '0')}:'
        '${now.minute.toString().padLeft(2, '0')}:'
        '${now.second.toString().padLeft(2, '0')}.'
        '${now.millisecond.toString().padLeft(3, '0')}';
    debugPrint('[$ts][$tag] $safeMsg');
    if (_disposed) return;
    final formatted = '$date $ts [$tag] $safeMsg';
    final writer = _nativeWriter;
    if (writer != null) {
      try {
        writer(formatted);
      } catch (_) {}
      return;
    }
    final line = '$formatted\n';
    if (_file == null) {
      if (_pending.length < 120) {
        _pending.add(line);
      }
      return;
    }
    _enqueueWrite(line);
  }

  void _enqueueWrite(String chunk) {
    final target = _file;
    if (target == null) return;
    _writeChain = _writeChain.then((_) async {
      try {
        if (await target.exists()) {
          final len = await target.length();
          if (len + chunk.length > maxBytes) {
            final backup = File('${target.path}.1');
            if (await backup.exists()) {
              await backup.delete();
            }
            await target.rename(backup.path);
          }
        }
        await target.writeAsString(chunk, mode: FileMode.append, flush: false);
      } catch (_) {}
    });
  }

  Future<void> flush() async {
    try {
      await _writeChain;
    } catch (_) {}
  }

  void dispose() {
    _disposed = true;
    _nativeWriter = null;
    _pending.clear();
  }
}
