import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

class AppVersionInfo {
  final String version;
  final int build;

  const AppVersionInfo({required this.version, required this.build});

  String get display => 'v$version (build $build)';
}

class OtaReleaseInfo {
  final String version;
  final int build;
  final String url;
  final String sha256;
  final int size;
  final String notes;
  final String publishedAt;

  const OtaReleaseInfo({
    required this.version,
    required this.build,
    required this.url,
    required this.sha256,
    required this.size,
    required this.notes,
    required this.publishedAt,
  });

  factory OtaReleaseInfo.fromJson(Map<String, dynamic> j) => OtaReleaseInfo(
        version: (j['version'] ?? '').toString().trim(),
        build: (j['build'] as num?)?.toInt() ?? 0,
        url: (j['url'] ?? '').toString().trim(),
        sha256: (j['sha256'] ?? '').toString().trim().toLowerCase(),
        size: (j['size'] as num?)?.toInt() ?? 0,
        notes: (j['notes'] ?? '').toString().trim(),
        publishedAt: (j['published_at'] ?? '').toString().trim(),
      );

  String get sizeLabel {
    if (size <= 0) return '';
    final mb = size / (1024 * 1024);
    return '${mb.toStringAsFixed(1)} MB';
  }
}

class OtaCheckResult {
  final AppVersionInfo current;
  final OtaReleaseInfo? latest;
  final bool hasUpdate;
  final String? error;

  const OtaCheckResult({
    required this.current,
    this.latest,
    required this.hasUpdate,
    this.error,
  });
}

class AppUpdater {
  static const String manifestUrl =
      'https://agent-pocket-9h6wm4-public-bj.oss-cn-beijing.aliyuncs.com/releases/yudou-android-latest.json';
  static const MethodChannel _ch = MethodChannel('com.agentpocket/updater');

  static const String _compiledVersion =
      String.fromEnvironment('FLUTTER_BUILD_NAME', defaultValue: '0.3.3');
  static const int _compiledBuild =
      int.fromEnvironment('FLUTTER_BUILD_NUMBER', defaultValue: 8);

  /// True when in-app version display and remote release check are supported.
  static bool get canCheckUpdate => Platform.isAndroid || Platform.isIOS;

  /// True when direct in-app APK download & self-installation OTA is supported.
  static bool get isSupported => Platform.isAndroid;

  static Future<AppVersionInfo> getCurrentVersion() async {
    if (!canCheckUpdate) {
      return const AppVersionInfo(
        version: _compiledVersion,
        build: _compiledBuild,
      );
    }
    try {
      final raw = await _ch.invokeMethod<Map<dynamic, dynamic>>('getAppVersion');
      if (raw != null) {
        return AppVersionInfo(
          version: (raw['version'] ?? _compiledVersion).toString(),
          build: (raw['build'] as num?)?.toInt() ?? _compiledBuild,
        );
      }
    } catch (_) {}
    return const AppVersionInfo(
      version: _compiledVersion,
      build: _compiledBuild,
    );
  }

  static int _compareSemver(String a, String b) {
    final pa = a.split('.').map((e) => int.tryParse(e) ?? 0).toList();
    final pb = b.split('.').map((e) => int.tryParse(e) ?? 0).toList();
    final len = pa.length > pb.length ? pa.length : pb.length;
    for (var i = 0; i < len; i++) {
      final va = i < pa.length ? pa[i] : 0;
      final vb = i < pb.length ? pb[i] : 0;
      if (va != vb) return va.compareTo(vb);
    }
    return 0;
  }

  static bool isNewer(AppVersionInfo current, OtaReleaseInfo remote) {
    if (remote.url.isEmpty) return false;
    if (remote.build > current.build) return true;
    if (remote.build == current.build &&
        remote.version.isNotEmpty &&
        _compareSemver(remote.version, current.version) > 0) {
      return true;
    }
    return false;
  }

  static Future<OtaCheckResult> checkForUpdate() async {
    final current = await getCurrentVersion();
    if (!canCheckUpdate) {
      return OtaCheckResult(current: current, hasUpdate: false);
    }
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final uri = Uri.parse('$manifestUrl?t=${DateTime.now().millisecondsSinceEpoch}');
      final req = await client.getUrl(uri).timeout(const Duration(seconds: 10));
      req.headers.set(HttpHeaders.cacheControlHeader, 'no-cache');
      final resp = await req.close().timeout(const Duration(seconds: 10));
      if (resp.statusCode != 200) {
        return OtaCheckResult(
          current: current,
          hasUpdate: false,
          error: 'HTTP ${resp.statusCode}',
        );
      }
      final body = await resp.transform(utf8.decoder).join().timeout(const Duration(seconds: 10));
      final decoded = jsonDecode(body);
      if (decoded is! Map) {
        return OtaCheckResult(
          current: current,
          hasUpdate: false,
          error: '无效的更新清单格式',
        );
      }
      final info = OtaReleaseInfo.fromJson(Map<String, dynamic>.from(decoded));
      return OtaCheckResult(
        current: current,
        latest: info,
        hasUpdate: isNewer(current, info),
      );
    } catch (e) {
      return OtaCheckResult(
        current: current,
        hasUpdate: false,
        error: e.toString(),
      );
    } finally {
      client.close(force: true);
    }
  }

  static Future<String> downloadAndVerify(
    OtaReleaseInfo release, {
    void Function(int received, int total)? onProgress,
    bool Function()? isCancelled,
  }) async {
    final tmpDir = await getTemporaryDirectory();
    final otaDir = Directory('${tmpDir.path}/ota');
    if (!await otaDir.exists()) {
      await otaDir.create(recursive: true);
    }
    final apkFile = File('${otaDir.path}/yudou-update.apk');
    final partFile = File('${otaDir.path}/yudou-update.apk.part');
    if (await partFile.exists()) {
      await partFile.delete();
    }

    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    IOSink? sink;
    try {
      final req = await client.getUrl(Uri.parse(release.url)).timeout(const Duration(seconds: 15));
      final resp = await req.close().timeout(const Duration(seconds: 15));
      if (resp.statusCode != 200) {
        throw StateError('下载失败（HTTP ${resp.statusCode}）');
      }
      final total = resp.contentLength > 0 ? resp.contentLength : release.size;
      sink = partFile.openWrite();
      var received = 0;
      await for (final chunk in resp) {
        if (isCancelled != null && isCancelled()) {
          throw StateError('已取消下载');
        }
        sink.add(chunk);
        received += chunk.length;
        onProgress?.call(received, total);
      }
      await sink.flush();
      await sink.close();
      sink = null;

      if (release.sha256.isNotEmpty) {
        final actual = await _ch.invokeMethod<String>('sha256File', {
          'path': partFile.path,
        });
        if (actual == null || actual.toLowerCase() != release.sha256) {
          await partFile.delete();
          throw StateError('安装包校验失败（SHA-256 不匹配），请重试');
        }
      }

      if (await apkFile.exists()) {
        await apkFile.delete();
      }
      await partFile.rename(apkFile.path);
      return apkFile.path;
    } catch (_) {
      try {
        await sink?.close();
      } catch (_) {}
      try {
        if (await partFile.exists()) await partFile.delete();
      } catch (_) {}
      rethrow;
    } finally {
      client.close(force: true);
    }
  }

  static Future<bool> canRequestPackageInstalls() async {
    if (!isSupported) return false;
    try {
      return await _ch.invokeMethod<bool>('canRequestPackageInstalls') ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> openInstallPermissionSettings() async {
    if (!isSupported) return;
    try {
      await _ch.invokeMethod<void>('openInstallPermissionSettings');
    } catch (_) {}
  }

  static Future<void> installApk(String path) async {
    if (!isSupported) return;
    await _ch.invokeMethod<bool>('installApk', {'path': path});
  }
}
