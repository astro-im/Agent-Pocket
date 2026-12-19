import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';

import 'src/pocket_controller.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const AgentPocketApp());
}

class AgentPocketApp extends StatefulWidget {
  const AgentPocketApp({super.key});

  @override
  State<AgentPocketApp> createState() => _AgentPocketAppState();
}

class _AgentPocketAppState extends State<AgentPocketApp> {
  final PocketController _ctrl = PocketController();

  @override
  void initState() {
    super.initState();
    _ctrl.bootstrap();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const bg = Color(0xFF0F1117);
    const surface = Color(0xFF171A23);
    const accent = Color(0xFF6366F1);

    return MaterialApp(
      title: 'Agent-Pocket',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: bg,
        colorScheme: const ColorScheme.dark(
          primary: accent,
          surface: surface,
        ),
        appBarTheme: const AppBarTheme(
          backgroundColor: bg,
          elevation: 0,
          scrolledUnderElevation: 0,
        ),
        useMaterial3: true,
      ),
      home: AnimatedBuilder(
        animation: _ctrl,
        builder: (context, _) {
          if (!_ctrl.isPaired) {
            return _ConnectPage(ctrl: _ctrl);
          }
          return _HomeShell(ctrl: _ctrl);
        },
      ),
    );
  }
}

class _ConnectPage extends StatefulWidget {
  final PocketController ctrl;
  const _ConnectPage({required this.ctrl});

  @override
  State<_ConnectPage> createState() => _ConnectPageState();
}

class _ConnectPageState extends State<_ConnectPage> {
  final _codeCtrl = TextEditingController();

  @override
  void dispose() {
    _codeCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.ctrl;
    return Scaffold(
      appBar: AppBar(title: const Text('连接电脑')),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: const Color(0xFF171A23),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: Colors.white10),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          c.relayReady ? Icons.cloud_done : Icons.cloud_sync,
                          size: 18,
                          color: c.relayReady ? const Color(0xFF34D399) : Colors.amber,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            c.statusBanner,
                            style: const TextStyle(fontSize: 13, color: Colors.white70),
                          ),
                        ),
                      ],
                    ),
                    if (c.sdkVersion.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        'im_net_sdk ${c.sdkVersion} · 手机端点 ${c.phoneUid.isEmpty ? "初始化中" : c.phoneUid}',
                        style: const TextStyle(fontSize: 12, color: Colors.white38),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 24),
              const Text(
                '在电脑运行 agent-pocket up，把配对码粘贴到这里',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _codeCtrl,
                textCapitalization: TextCapitalization.characters,
                decoration: InputDecoration(
                  hintText: '例如：WU2XSR4A-R4BG5N',
                  filled: true,
                  fillColor: const Color(0xFF171A23),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: const BorderSide(color: Colors.white12),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: (!c.relayReady || c.busy)
                    ? null
                    : () => c.pairWithCode(_codeCtrl.text),
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                child: Text(c.busy ? '连接中...' : '确认连接电脑'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _HomeShell extends StatefulWidget {
  final PocketController ctrl;
  const _HomeShell({required this.ctrl});

  @override
  State<_HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<_HomeShell> {
  int _tab = 0;

  @override
  Widget build(BuildContext context) {
    final c = widget.ctrl;
    return Scaffold(
      appBar: AppBar(
        title: Text(_tab == 0 ? '会话' : '设置'),
        actions: [
          if (_tab == 0)
            IconButton(
              icon: const Icon(Icons.refresh),
              onPressed: () => c.syncNode(),
            ),
        ],
      ),
      body: _tab == 0 ? _SessionsTab(ctrl: c) : _SettingsTab(ctrl: c),
      floatingActionButton: _tab == 0
          ? FloatingActionButton.extended(
              onPressed: () => _openNewSessionSheet(context, c),
              icon: const Icon(Icons.add),
              label: const Text('新会话'),
            )
          : null,
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        backgroundColor: const Color(0xFF141720),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.chat_bubble_outline), label: '会话'),
          NavigationDestination(icon: Icon(Icons.settings_outlined), label: '设置'),
        ],
      ),
    );
  }

  void _openNewSessionSheet(BuildContext context, PocketController c) {
    String selectedTool = c.tools.any((t) => t.id == 'antigravity' && t.state == 'ready')
        ? 'antigravity'
        : (c.tools.any((t) => t.id == 'dsh' && t.state == 'ready') ? 'dsh' : 'codex');

    List<ProjectItem> initialProjects = c.projectsForTool(selectedTool);
    String selectedProjectId = initialProjects.isNotEmpty ? initialProjects.first.id : '';
    final cwdCtrl = TextEditingController(
      text: initialProjects.isNotEmpty
          ? initialProjects.first.path
          : '/Users/dylan/workspace/promotion',
    );
    final promptCtrl = TextEditingController();

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF171A23),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) {
          final toolProjects = c.projectsForTool(selectedTool);
          return Padding(
            padding: EdgeInsets.fromLTRB(
              20,
              20,
              20,
              MediaQuery.of(ctx).viewInsets.bottom + 24,
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text('新建会话', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 12),
                  const Text('1. 选择工具', style: TextStyle(fontSize: 12, color: Colors.white54)),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: ['antigravity', 'dsh', 'codex', 'cursor'].map((id) {
                      final match = c.tools.where((t) => t.id == id);
                      final ready = match.isNotEmpty && match.first.state == 'ready';
                      return ChoiceChip(
                        label: Text('${ready ? "● " : "○ "}$id'),
                        selected: selectedTool == id,
                        onSelected: (_) {
                          setSheet(() {
                            selectedTool = id;
                            final nextProjects = c.projectsForTool(id);
                            if (nextProjects.isNotEmpty) {
                              selectedProjectId = nextProjects.first.id;
                              cwdCtrl.text = nextProjects.first.path;
                            } else {
                              selectedProjectId = '';
                            }
                          });
                        },
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    '2. 选择工区（共 ${toolProjects.length} 个）',
                    style: const TextStyle(fontSize: 12, color: Colors.white54),
                  ),
                  const SizedBox(height: 6),
                  if (toolProjects.isNotEmpty)
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: toolProjects.map((p) {
                        final isSel = selectedProjectId == p.id;
                        return ChoiceChip(
                          label: Text(p.name),
                          selected: isSel,
                          onSelected: (_) {
                            setSheet(() {
                              selectedProjectId = p.id;
                              cwdCtrl.text = p.path;
                            });
                          },
                        );
                      }).toList(),
                    )
                  else
                    const Text(
                      '未拉取到该工具工区，请点首页右上角刷新或手动填写路径',
                      style: TextStyle(fontSize: 12, color: Colors.amber),
                    ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: cwdCtrl,
                    decoration: const InputDecoration(
                      labelText: '项目目录（自动回填，可修改）',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: promptCtrl,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      labelText: '首条任务',
                      hintText: '例如：武汉天气怎么样',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: () async {
                      if (promptCtrl.text.trim().isEmpty) return;
                      Navigator.pop(ctx);
                      final sess = await c.createSession(
                        toolId: selectedTool,
                        projectId: selectedProjectId,
                        cwd: cwdCtrl.text.trim(),
                        prompt: promptCtrl.text.trim(),
                      );
                      if (sess != null && context.mounted) {
                        Navigator.push(
                          context,
                          MaterialPageRoute(builder: (_) => _SessionDetailPage(ctrl: c)),
                        );
                      }
                    },
                    child: const Text('开始会话'),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _SessionsTab extends StatelessWidget {
  final PocketController ctrl;
  const _SessionsTab({required this.ctrl});

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        if (ctrl.tools.isNotEmpty)
          SizedBox(
            height: 44,
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              scrollDirection: Axis.horizontal,
              itemBuilder: (_, i) {
                final t = ctrl.tools[i];
                final ok = t.state == 'ready';
                return Chip(
                  visualDensity: VisualDensity.compact,
                  avatar: Icon(
                    Icons.circle,
                    size: 10,
                    color: ok ? const Color(0xFF34D399) : Colors.amber,
                  ),
                  label: Text('${t.name} (${t.sessionCount})', style: const TextStyle(fontSize: 12)),
                );
              },
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemCount: ctrl.tools.length,
            ),
          ),
        Expanded(
          child: ctrl.sessions.isEmpty
              ? const Center(
                  child: Text(
                    '已连接电脑，点右下角「新会话」开始派活',
                    style: TextStyle(color: Colors.white54),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(16),
                  itemCount: ctrl.sessions.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 10),
                  itemBuilder: (context, i) {
                    final s = ctrl.sessions[i];
                    return ListTile(
                      tileColor: const Color(0xFF171A23),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                      title: Text(s.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: Text(
                        '${s.toolId} · ${s.cwd.split('/').last}',
                        style: const TextStyle(fontSize: 12, color: Colors.white54),
                      ),
                      trailing: s.running
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.chevron_right),
                      onTap: () {
                        ctrl.activeSession = s;
                        Navigator.push(
                          context,
                          MaterialPageRoute(builder: (_) => _SessionDetailPage(ctrl: ctrl)),
                        );
                      },
                    );
                  },
                ),
        ),
      ],
    );
  }
}

class _SessionDetailPage extends StatefulWidget {
  final PocketController ctrl;
  const _SessionDetailPage({required this.ctrl});

  @override
  State<_SessionDetailPage> createState() => _SessionDetailPageState();
}

class _SessionDetailPageState extends State<_SessionDetailPage> {
  final _inputCtrl = TextEditingController();

  @override
  void dispose() {
    _inputCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.ctrl,
      builder: (context, _) {
        final s = widget.ctrl.activeSession;
        if (s == null) return const Scaffold();
        return Scaffold(
          appBar: AppBar(
            title: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(s.title, style: const TextStyle(fontSize: 15)),
                Text(
                  '${s.toolId} · ${s.cwd.split('/').last}',
                  style: const TextStyle(fontSize: 11, color: Colors.white54),
                ),
              ],
            ),
          ),
          body: Column(
            children: [
              Expanded(
                child: ListView.builder(
                  padding: const EdgeInsets.all(16),
                  itemCount: s.messages.length,
                  itemBuilder: (_, i) {
                    final m = s.messages[i];
                    if (m.kind == MessageKind.question) {
                      return Container(
                        margin: const EdgeInsets.only(bottom: 12),
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: const Color(0xFF1B2030),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: const Color(0xFF6366F1).withValues(alpha: 0.55)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            const Row(
                              children: [
                                Icon(Icons.help_outline, size: 16, color: Color(0xFF818CF8)),
                                SizedBox(width: 6),
                                Text(
                                  '等待你的选择',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: Color(0xFF818CF8),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Text(m.text, style: const TextStyle(fontSize: 14, color: Colors.white)),
                            const SizedBox(height: 10),
                            ...m.options.map((opt) => Padding(
                                  padding: const EdgeInsets.only(bottom: 6),
                                  child: OutlinedButton(
                                    style: OutlinedButton.styleFrom(
                                      alignment: Alignment.centerLeft,
                                      side: const BorderSide(color: Colors.white24),
                                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                    ),
                                    onPressed: () {
                                      if (m.canReplyRemotely) {
                                        widget.ctrl.sendInActiveSession(opt);
                                      } else {
                                        ScaffoldMessenger.of(context).showSnackBar(
                                          const SnackBar(
                                            content: Text('Antigravity 官方 API 暂不支持远程点击旧对话选项，请回桌面端点选，或直接发新消息接力'),
                                          ),
                                        );
                                      }
                                    },
                                    child: Text(opt, style: const TextStyle(color: Colors.white)),
                                  ),
                                )),
                            if (!m.canReplyRemotely)
                              const Padding(
                                padding: EdgeInsets.only(top: 4),
                                child: Text(
                                  '提示：Antigravity 公开 API 暂不支持远程提交旧会话选项，已同步题干与选项供你在电脑确认',
                                  style: TextStyle(fontSize: 11, color: Colors.white54),
                                ),
                              ),
                          ],
                        ),
                      );
                    }
                    if (m.kind == MessageKind.status) {
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: Center(
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.06),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Text(
                              m.text,
                              style: const TextStyle(fontSize: 11, color: Colors.white54),
                            ),
                          ),
                        ),
                      );
                    }
                    final isUser = m.kind == MessageKind.user;
                    final isCli = m.kind == MessageKind.cli;
                    final isErr = m.kind == MessageKind.error;
                    return Align(
                      alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
                      child: Container(
                        margin: const EdgeInsets.only(bottom: 10),
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                        constraints: const BoxConstraints(maxWidth: 320),
                        decoration: BoxDecoration(
                          color: isUser
                              ? const Color(0xFF4F46E5)
                              : (isErr
                                  ? const Color(0xFF3A161D)
                                  : (isCli ? const Color(0xFF10131C) : const Color(0xFF1A1E2B))),
                          borderRadius: BorderRadius.circular(14),
                          border: (isCli || isErr)
                              ? Border.all(color: isErr ? Colors.redAccent : Colors.white12)
                              : null,
                        ),
                        child: m.kind == MessageKind.assistant
                            ? MarkdownBody(
                                data: m.streaming ? '${m.text} ▋' : m.text,
                                selectable: true,
                                styleSheet: MarkdownStyleSheet(
                                  p: const TextStyle(fontSize: 14, height: 1.5, color: Colors.white),
                                  h1: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: Colors.white),
                                  h2: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: Colors.white),
                                  h3: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: Colors.white),
                                  strong: const TextStyle(fontWeight: FontWeight.w700, color: Colors.white),
                                  listBullet: const TextStyle(fontSize: 14, color: Colors.white70),
                                  code: const TextStyle(
                                    fontFamily: 'Menlo',
                                    fontSize: 12.5,
                                    color: Color(0xFFA5B4FC),
                                    backgroundColor: Color(0xFF10131C),
                                  ),
                                  codeblockDecoration: BoxDecoration(
                                    color: const Color(0xFF10131C),
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(color: Colors.white12),
                                  ),
                                  codeblockPadding: const EdgeInsets.all(10),
                                  blockquoteDecoration: const BoxDecoration(
                                    border: Border(left: BorderSide(color: Color(0xFF6366F1), width: 3)),
                                  ),
                                  blockquotePadding: const EdgeInsets.only(left: 10),
                                  a: const TextStyle(
                                    color: Color(0xFF818CF8),
                                    decoration: TextDecoration.underline,
                                  ),
                                ),
                              )
                            : SelectableText(
                                m.text,
                                style: TextStyle(
                                  fontFamily: isCli ? 'Menlo' : null,
                                  fontSize: isCli ? 12 : 14,
                                  color: isErr ? const Color(0xFFFFB4B4) : Colors.white,
                                ),
                              ),
                      ),
                    );
                  },
                ),
              ),
              SafeArea(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _inputCtrl,
                          decoration: InputDecoration(
                            hintText: '继续派活，或输入 /run 命令...',
                            filled: true,
                            fillColor: const Color(0xFF171A23),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(20),
                              borderSide: BorderSide.none,
                            ),
                            contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      IconButton.filled(
                        onPressed: () {
                          final t = _inputCtrl.text;
                          _inputCtrl.clear();
                          widget.ctrl.sendInActiveSession(t);
                        },
                        icon: const Icon(Icons.arrow_upward),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _SettingsTab extends StatelessWidget {
  final PocketController ctrl;
  const _SettingsTab({required this.ctrl});

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        ListTile(
          tileColor: const Color(0xFF171A23),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          leading: const Icon(Icons.laptop_mac),
          title: Text(ctrl.pairedHostName ?? '我的电脑'),
          subtitle: Text('端点 ID: ${ctrl.pairedNodeUid ?? "-"} · im_net_sdk ${ctrl.sdkVersion}'),
        ),
        const SizedBox(height: 16),
        OutlinedButton.icon(
          onPressed: () => ctrl.revokePairedComputer(),
          style: OutlinedButton.styleFrom(
            foregroundColor: Colors.redAccent,
            side: const BorderSide(color: Colors.redAccent),
            padding: const EdgeInsets.symmetric(vertical: 14),
          ),
          icon: const Icon(Icons.power_settings_new),
          label: const Text('移除电脑（下发 pair.revoke 停机）'),
        ),
      ],
    );
  }
}
