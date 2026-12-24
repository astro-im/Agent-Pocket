part of '../../main.dart';

class _AppUpdateSettingsRow extends StatefulWidget {
  final _PocketPalette p;
  final AppL10n l;
  const _AppUpdateSettingsRow({required this.p, required this.l});

  @override
  State<_AppUpdateSettingsRow> createState() => _AppUpdateSettingsRowState();
}

class _AppUpdateSettingsRowState extends State<_AppUpdateSettingsRow> {
  AppVersionInfo? _ver;
  bool _checking = false;

  @override
  void initState() {
    super.initState();
    AppUpdater.getCurrentVersion().then((v) {
      if (mounted) setState(() => _ver = v);
    });
  }

  Future<void> _onCheck() async {
    if (_checking) return;
    setState(() => _checking = true);
    final res = await AppUpdater.checkForUpdate();
    if (!mounted) return;
    setState(() {
      _checking = false;
      _ver = res.current;
    });
    if (res.error != null) {
      _showOverlayToast(
        context,
        widget.p,
        widget.l.t('检查更新失败：${res.error}', 'Update check failed: ${res.error}'),
      );
      return;
    }
    if (res.hasUpdate && res.latest != null) {
      await _showAppUpdateDialog(context, widget.p, widget.l, res.current, res.latest!);
      return;
    }
    _showOverlayToast(
      context,
      widget.p,
      widget.l.t(
        '已是最新版本（${res.current.display}）',
        'Up to date (${res.current.display})',
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.p;
    final l = widget.l;
    return InkWell(
      onTap: _checking ? null : _onCheck,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: p.surface2,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(Icons.system_update_outlined, color: p.accent, size: 20),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l.t('检查 APP 更新', 'Check for App Updates'),
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: p.text),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    _ver != null
                        ? l.t('当前版本 ${_ver!.display}', 'Current ${_ver!.display}')
                        : l.t('检查线上最新版本', 'Check for latest release'),
                    style: TextStyle(fontSize: 12, color: p.text3),
                  ),
                ],
              ),
            ),
            if (_checking)
              SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2, color: p.accent),
              )
            else
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: p.accentSoft,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  l.t('检查更新', 'Check'),
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.accent),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

Future<void> _showAppUpdateDialog(
  BuildContext context,
  _PocketPalette p,
  AppL10n l,
  AppVersionInfo current,
  OtaReleaseInfo latest,
) async {
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => _AppUpdateDialog(p: p, l: l, current: current, latest: latest),
  );
}

class _AppUpdateDialog extends StatefulWidget {
  final _PocketPalette p;
  final AppL10n l;
  final AppVersionInfo current;
  final OtaReleaseInfo latest;

  const _AppUpdateDialog({
    required this.p,
    required this.l,
    required this.current,
    required this.latest,
  });

  @override
  State<_AppUpdateDialog> createState() => _AppUpdateDialogState();
}

class _AppUpdateDialogState extends State<_AppUpdateDialog> {
  bool _downloading = false;
  bool _verifying = false;
  bool _cancelled = false;
  bool _needInstallPerm = false;
  int _received = 0;
  int _total = 0;
  String? _downloadedPath;
  String? _error;

  Future<void> _startDownload() async {
    setState(() {
      _downloading = true;
      _verifying = false;
      _cancelled = false;
      _needInstallPerm = false;
      _received = 0;
      _total = widget.latest.size;
      _error = null;
    });
    try {
      final path = await AppUpdater.downloadAndVerify(
        widget.latest,
        isCancelled: () => _cancelled,
        onProgress: (received, total) {
          if (!mounted) return;
          setState(() {
            _received = received;
            _total = total;
            if (total > 0 && received >= total) {
              _verifying = true;
            }
          });
        },
      );
      if (!mounted) return;
      setState(() {
        _downloading = false;
        _verifying = false;
        _downloadedPath = path;
      });
      await _triggerInstall(path);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _downloading = false;
        _verifying = false;
        _error = e.toString().replaceFirst('Bad state: ', '');
      });
    }
  }

  Future<void> _triggerInstall(String path) async {
    final canInstall = await AppUpdater.canRequestPackageInstalls();
    if (!mounted) return;
    if (!canInstall) {
      setState(() => _needInstallPerm = true);
      return;
    }
    try {
      setState(() => _needInstallPerm = false);
      await AppUpdater.installApk(path);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = '拉起安装器失败：$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.p;
    final l = widget.l;
    final latest = widget.latest;
    final canDirectOta = AppUpdater.isSupported;
    final progress = (_total > 0) ? (_received / _total).clamp(0.0, 1.0) : null;
    final recvMb = (_received / (1024 * 1024)).toStringAsFixed(1);
    final totalMb = (_total > 0 ? (_total / (1024 * 1024)).toStringAsFixed(1) : '?');

    return AlertDialog(
      backgroundColor: p.sheetBg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: p.border),
      ),
      title: Row(
        children: [
          Icon(Icons.system_update_rounded, color: p.accent, size: 22),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              l.t('发现新版本 v${latest.version}', 'Update Available v${latest.version}'),
              style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w700, color: p.text),
            ),
          ),
        ],
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${widget.current.display} → v${latest.version} (build ${latest.build})'
            '${canDirectOta && latest.sizeLabel.isNotEmpty ? ' · ${latest.sizeLabel}' : ''}',
            style: TextStyle(fontSize: 12.5, color: p.text3),
          ),
          if (latest.notes.isNotEmpty) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(11),
              decoration: BoxDecoration(
                color: p.surface2,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                latest.notes,
                style: TextStyle(fontSize: 13, height: 1.45, color: p.text),
              ),
            ),
          ],
          if (!canDirectOta) ...[
            const SizedBox(height: 10),
            Text(
              l.t(
                'iOS 受系统沙盒限制不支持应用内直接安装更新包，请通过 TestFlight 或连接电脑使用 Flutter / Xcode 更新。',
                'iOS does not allow in-app package installation; please update via TestFlight or Xcode / Flutter.',
              ),
              style: TextStyle(fontSize: 12, height: 1.4, color: p.text2),
            ),
          ],
          if (_downloading) ...[
            const SizedBox(height: 14),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                value: _verifying ? null : progress,
                minHeight: 7,
                backgroundColor: p.surface2,
                color: p.accent,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              _verifying
                  ? l.t('正在校验安装包完整性（SHA-256）…', 'Verifying package SHA-256…')
                  : l.t(
                      '正在下载 $recvMb MB / $totalMb MB (${progress != null ? '${(progress * 100).round()}%' : '...'})',
                      'Downloading $recvMb MB / $totalMb MB',
                    ),
              style: TextStyle(fontSize: 12, color: p.text2),
            ),
          ],
          if (_needInstallPerm) ...[
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: p.warningSoft,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                l.t(
                  '安装包已下载并校验通过。请先在系统设置中开启“允许安装未知应用”，返回后点「继续安装」即可。',
                  'APK verified. Please allow installing unknown apps in Android settings, then tap Continue Install.',
                ),
                style: TextStyle(fontSize: 12.5, height: 1.4, color: p.warning),
              ),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(
              _error!,
              style: TextStyle(fontSize: 12.5, color: p.danger),
            ),
          ],
        ],
      ),
      actions: [
        if (!canDirectOta)
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: p.accent),
            onPressed: () => Navigator.of(context).pop(),
            child: Text(l.t('知道了', 'Got it')),
          )
        else ...[
          TextButton(
            onPressed: () {
              _cancelled = true;
              Navigator.of(context).pop();
            },
            child: Text(
              _downloading ? l.t('取消下载', 'Cancel') : l.t('稍后再说', 'Later'),
              style: TextStyle(color: p.text2),
            ),
          ),
          if (_needInstallPerm && _downloadedPath != null) ...[
            TextButton(
              onPressed: () => AppUpdater.openInstallPermissionSettings(),
              child: Text(l.t('去授权', 'Settings'), style: TextStyle(color: p.accent)),
            ),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: p.accent),
              onPressed: () => _triggerInstall(_downloadedPath!),
              child: Text(l.t('继续安装', 'Continue Install')),
            ),
          ] else if (!_downloading)
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: p.accent),
              onPressed: _downloadedPath != null
                  ? () => _triggerInstall(_downloadedPath!)
                  : _startDownload,
              child: Text(
                _downloadedPath != null
                    ? l.t('立即安装', 'Install Now')
                    : (_error != null ? l.t('重试下载', 'Retry') : l.t('立即更新', 'Update Now')),
              ),
            ),
        ],
      ],
    );
  }
}
