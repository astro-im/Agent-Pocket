part of '../../main.dart';

Future<ProjectItem?> _showWorkspacePickerSheet(
  BuildContext context, {
  required List<ProjectItem> projects,
  required String currentProjectId,
  required String toolName,
  required _PocketPalette p,
}) {
  final searchCtrl = TextEditingController();
  return _showAdaptiveSheet<ProjectItem>(
    context: context,
    p: p,
    maxDialogWidth: 520,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setPicker) {
        final q = searchCtrl.text.trim().toLowerCase();
        final list = q.isEmpty
            ? projects
            : projects
                .where((item) =>
                    item.name.toLowerCase().contains(q) ||
                    item.path.toLowerCase().contains(q))
                .toList();
        final padDialog = _isPadLayout(ctx);

        Widget buildBody(ScrollController? scrollCtrl) => GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: _dismissKeyboard,
              child: Padding(
              padding: EdgeInsets.fromLTRB(
                padDialog ? 20 : 16,
                padDialog ? 16 : 12,
                padDialog ? 20 : 16,
                padDialog ? 16 : MediaQuery.of(ctx).viewInsets.bottom + 16,
              ),
              child: Column(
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
                    const SizedBox(height: 12),
                  ],
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '选择 $toolName 已有工区（${projects.length}）',
                          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: p.text),
                        ),
                      ),
                      if (padDialog)
                        IconButton(
                          onPressed: () => Navigator.pop(ctx),
                          icon: Icon(Icons.close_rounded, size: 19, color: p.text2),
                          visualDensity: VisualDensity.compact,
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: searchCtrl,
                    onChanged: (_) => setPicker(() {}),
                    style: TextStyle(fontSize: 13.5, color: p.text),
                    decoration: InputDecoration(
                      prefixIcon: Icon(Icons.search_rounded, size: 18, color: p.text3),
                      hintText: '搜索工区名或路径…',
                      hintStyle: TextStyle(fontSize: 13, color: p.text3),
                      isDense: true,
                      filled: true,
                      fillColor: p.surface2,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: BorderSide(color: p.border),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: BorderSide(color: p.accent),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Expanded(
                    child: list.isEmpty
                        ? Center(
                            child: Text(
                              '没有匹配的工区',
                              style: TextStyle(fontSize: 13, color: p.text3),
                            ),
                          )
                        : ListView.separated(
                            controller: scrollCtrl,
                            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                            itemCount: list.length,
                            separatorBuilder: (_, __) => const SizedBox(height: 6),
                            itemBuilder: (_, i) {
                              final item = list[i];
                              final sel = item.id == currentProjectId;
                              return ListTile(
                                dense: true,
                                contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
                                tileColor: sel ? p.accentSoft : p.surface,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10),
                                  side: BorderSide(color: sel ? p.accent : p.border),
                                ),
                                leading: Icon(
                                  Icons.folder_outlined,
                                  size: 18,
                                  color: sel ? p.accent : p.text2,
                                ),
                                title: Text(
                                  item.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: sel ? FontWeight.w600 : FontWeight.w500,
                                    color: sel ? p.accent : p.text,
                                  ),
                                ),
                                subtitle: item.path.isNotEmpty
                                    ? Text(
                                        item.path,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontFamily: 'Menlo',
                                          color: p.text3,
                                        ),
                                      )
                                    : null,
                                trailing: sel
                                    ? Icon(Icons.check_rounded, size: 18, color: p.accent)
                                    : null,
                                onTap: () => Navigator.pop(ctx, item),
                              );
                            },
                          ),
                  ),
                ],
              ),
              ),
            );

        if (padDialog) {
          return SizedBox(height: 500, child: buildBody(null));
        }
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.62,
          minChildSize: 0.4,
          maxChildSize: 0.88,
          builder: (_, scrollCtrl) => buildBody(scrollCtrl),
        );
      },
    ),
  );
}

Future<String?> _showRemoteDirectoryPicker(
  BuildContext context, {
  required PocketController ctrl,
  required String machineUid,
  required String initialPath,
  required _PocketPalette p,
}) {
  return _showAdaptiveSheet<String>(
    context: context,
    p: p,
    maxDialogWidth: 560,
    builder: (ctx) => _RemoteDirBrowserSheet(
      ctrl: ctrl,
      machineUid: machineUid,
      initialPath: initialPath,
      p: p,
    ),
  );
}

class _RemoteDirBrowserSheet extends StatefulWidget {
  final PocketController ctrl;
  final String machineUid;
  final String initialPath;
  final _PocketPalette p;

  const _RemoteDirBrowserSheet({
    required this.ctrl,
    required this.machineUid,
    required this.initialPath,
    required this.p,
  });

  @override
  State<_RemoteDirBrowserSheet> createState() => _RemoteDirBrowserSheetState();
}

class _RemoteDirBrowserSheetState extends State<_RemoteDirBrowserSheet> {
  RemoteDirListing? _listing;
  bool _loading = true;
  String _error = '';
  String _mkdirError = '';

  @override
  void initState() {
    super.initState();
    _load(widget.initialPath);
  }

  Future<void> _load(String path, {bool createDir = false}) async {
    setState(() {
      _loading = true;
      _error = '';
      _mkdirError = '';
    });
    try {
      final res = await widget.ctrl.listRemoteDir(
        path: path,
        machineUid: widget.machineUid,
        createDir: createDir,
      );
      if (!mounted) return;
      setState(() {
        _listing = res;
        _loading = false;
        if (createDir && !res.ok) {
          _mkdirError = res.error.isNotEmpty
              ? res.error
              : '新建文件夹失败，请检查目录权限或文件夹名称';
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '读取电脑目录失败（请确认电脑已重启最新版 agent-pocket up）：$e';
        _loading = false;
      });
    }
  }

  String _validateNewFolderName(String raw, String os) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '请输入文件夹名称';
    if (trimmed == '.' || trimmed == '..') return '文件夹名称不能为 . 或 ..';
    if (trimmed.contains('/') || trimmed.contains(r'\')) {
      return '请输入单级文件夹名称（不含 / 或 \\）';
    }
    if (os == 'windows' && RegExp(r'[<>:"|?*]').hasMatch(trimmed)) {
      return '名称不能包含 Windows 非法字符 (< > : " | ? *)';
    }
    return '';
  }

  Future<void> _promptNewFolder() async {
    final cur = _listing;
    if (cur == null || cur.path.isEmpty || cur.path == '__roots__') return;
    final p = widget.p;
    final nameCtrl = TextEditingController();
    String inputErr = '';
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          backgroundColor: p.sheetBg,
          title: Text('在此新建文件夹', style: TextStyle(color: p.text, fontSize: 16)),
          content: TextField(
            controller: nameCtrl,
            autofocus: true,
            onChanged: (_) {
              if (inputErr.isNotEmpty) setDlg(() => inputErr = '');
            },
            style: TextStyle(color: p.text),
            decoration: InputDecoration(
              hintText: '输入文件夹名称，如 my-app',
              hintStyle: TextStyle(color: p.text3),
              errorText: inputErr.isEmpty ? null : inputErr,
              filled: true,
              fillColor: p.surface2,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
            FilledButton(
              onPressed: () {
                final err = _validateNewFolderName(nameCtrl.text, cur.os);
                if (err.isNotEmpty) {
                  setDlg(() => inputErr = err);
                  return;
                }
                Navigator.pop(ctx, nameCtrl.text.trim());
              },
              style: FilledButton.styleFrom(backgroundColor: p.accent),
              child: const Text('创建'),
            ),
          ],
        ),
      ),
    );
    if (name != null && name.isNotEmpty) {
      final sep = cur.sep.isEmpty ? '/' : cur.sep;
      final joined = cur.path.endsWith(sep) ? '${cur.path}$name' : '${cur.path}$sep$name';
      await _load(joined, createDir: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.p;
    final cur = _listing;
    final osLabel = cur == null
        ? '电脑目录'
        : (cur.os == 'windows' ? 'Windows 目录' : (cur.os == 'macos' ? 'Mac 目录' : 'Linux 目录'));
    final canSelect = cur != null && cur.path.isNotEmpty && cur.path != '__roots__';

    final padDialog = _isPadLayout(context);

    Widget buildBody(ScrollController? scrollCtrl) => Padding(
          padding: EdgeInsets.fromLTRB(
            padDialog ? 20 : 16,
            padDialog ? 16 : 12,
            padDialog ? 20 : 16,
            16,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!padDialog) ...[
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(color: p.border, borderRadius: BorderRadius.circular(99)),
                  ),
                ),
                const SizedBox(height: 12),
              ],
              Row(
                children: [
                  Text('浏览$osLabel', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: p.text)),
                  const Spacer(),
                  if (cur != null && cur.home.isNotEmpty)
                    TextButton(
                      onPressed: _loading ? null : () => _load(cur.home),
                      child: Text('主目录', style: TextStyle(fontSize: 12.5, color: p.text2)),
                    ),
                  if (canSelect)
                    TextButton.icon(
                      onPressed: _loading ? null : _promptNewFolder,
                      icon: Icon(Icons.create_new_folder_outlined, size: 15, color: p.accent),
                      label: Text('新建文件夹', style: TextStyle(fontSize: 12.5, color: p.accent)),
                    ),
                  if (padDialog)
                    IconButton(
                      onPressed: () => Navigator.pop(context),
                      icon: Icon(Icons.close_rounded, size: 19, color: p.text2),
                      visualDensity: VisualDensity.compact,
                    ),
                ],
              ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: p.codeBg,
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: p.border),
              ),
              child: Row(
                children: [
                  if (cur != null && cur.parent.isNotEmpty) ...[
                    GestureDetector(
                      onTap: _loading ? null : () => _load(cur.parent),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                        decoration: BoxDecoration(
                          color: p.surface2,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.arrow_upward_rounded, size: 13, color: p.text),
                            const SizedBox(width: 2),
                            Text('上级', style: TextStyle(fontSize: 11, color: p.text)),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  Expanded(
                    child: Text(
                      cur == null
                          ? '正在读取…'
                          : (cur.path == '__roots__' ? '选择磁盘' : cur.path),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, fontFamily: 'Menlo', color: p.text2),
                    ),
                  ),
                ],
              ),
            ),
            if (_mkdirError.isNotEmpty) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: p.danger.withValues(alpha: p.isDark ? 0.16 : 0.09),
                  borderRadius: BorderRadius.circular(9),
                  border: Border.all(color: p.danger.withValues(alpha: 0.45)),
                ),
                child: Row(
                  children: [
                    Icon(Icons.error_outline_rounded, size: 15, color: p.danger),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(
                        _mkdirError,
                        style: TextStyle(fontSize: 12, color: p.danger),
                      ),
                    ),
                    GestureDetector(
                      onTap: () => setState(() => _mkdirError = ''),
                      child: Icon(Icons.close_rounded, size: 15, color: p.danger),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 10),
            Expanded(
              child: _loading
                  ? Center(child: CircularProgressIndicator(color: p.accent))
                  : _error.isNotEmpty
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                _error,
                                textAlign: TextAlign.center,
                                style: TextStyle(fontSize: 12.5, color: p.danger),
                              ),
                              const SizedBox(height: 10),
                              OutlinedButton(
                                onPressed: () => _load(widget.initialPath),
                                child: const Text('重试'),
                              ),
                            ],
                          ),
                        )
                      : (cur == null || cur.dirs.isEmpty)
                          ? Center(
                              child: Text(
                                '此目录下暂无子文件夹，可直接选中当前目录或新建文件夹',
                                style: TextStyle(fontSize: 12.5, color: p.text3),
                              ),
                            )
                          : ListView.separated(
                              controller: scrollCtrl,
                              itemCount: cur.dirs.length,
                              separatorBuilder: (_, __) => const SizedBox(height: 5),
                              itemBuilder: (_, i) {
                                final d = cur.dirs[i];
                                return ListTile(
                                  dense: true,
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 0),
                                  tileColor: p.surface,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(10),
                                    side: BorderSide(color: p.border),
                                  ),
                                  leading: Icon(
                                    cur.path == '__roots__'
                                        ? Icons.storage_rounded
                                        : Icons.folder_rounded,
                                    size: 19,
                                    color: p.accent,
                                  ),
                                  title: Text(
                                    d.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontSize: 13.5, color: p.text),
                                  ),
                                  trailing: Icon(Icons.chevron_right_rounded, size: 18, color: p.text3),
                                  onTap: () => _load(d.path),
                                );
                              },
                            ),
            ),
            const SizedBox(height: 10),
            FilledButton(
              onPressed: canSelect ? () => Navigator.pop(context, cur.path) : null,
              style: FilledButton.styleFrom(
                backgroundColor: p.accent,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 13),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              child: const Text('选择当前目录', style: TextStyle(fontWeight: FontWeight.w600)),
            ),
          ],
        ),
      );

    if (padDialog) {
      return SizedBox(height: 540, child: buildBody(null));
    }
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.72,
      minChildSize: 0.45,
      maxChildSize: 0.92,
      builder: (_, scrollCtrl) => buildBody(scrollCtrl),
    );
  }
}

