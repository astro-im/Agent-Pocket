'use strict';

/* ------------------------------------------------------------------ *
 * Agent-Pocket · throwaway prototype
 * Scope: 05 three screens (HOME-01 / CONNECT-01 / HOME-02)
 *        + minimal SESSION-01 / APPROVAL-01 landing points.
 * No backend, no persistence, no camera. State lives in memory.
 * ------------------------------------------------------------------ */

const $ = (sel, root = document) => root.querySelector(sel);
const $$ = (sel, root = document) => Array.from(root.querySelectorAll(sel));

const ICONS = {
  plus: '<path d="M12 5v14M5 12h14"/>',
  warning: '<path d="M12 4 3.5 19h17L12 4Z"/><path d="M12 9.2v3.6"/><circle cx="12" cy="16.2" r=".9" fill="currentColor" stroke="none"/>',
  check: '<path d="m5 12.5 4.2 4.2L19 7"/>',
  x: '<path d="M6 6l12 12M18 6 6 18"/>',
  back: '<path d="m14.5 5-7 7 7 7"/>',
  more: '<circle cx="5" cy="12" r="1.4" fill="currentColor" stroke="none"/><circle cx="12" cy="12" r="1.4" fill="currentColor" stroke="none"/><circle cx="19" cy="12" r="1.4" fill="currentColor" stroke="none"/>',
  laptop: '<rect x="4.5" y="5" width="15" height="10.5" rx="2"/><path d="M2.5 19h19"/>',
  copy: '<rect x="8" y="8" width="11" height="12" rx="2"/><path d="M16 8V6a2 2 0 0 0-2-2H6a2 2 0 0 0-2 2v10a2 2 0 0 0 2 2h2"/>',
  scan: '<path d="M4 9V6a2 2 0 0 1 2-2h3M20 9V6a2 2 0 0 0-2-2h-3M4 15v3a2 2 0 0 0 2 2h3M20 15v3a2 2 0 0 1-2 2h-3"/><path d="M4 12h16"/>',
  info: '<circle cx="12" cy="12" r="8.5"/><path d="M12 11v5"/><circle cx="12" cy="8" r=".9" fill="currentColor" stroke="none"/>',
  send: '<path d="M4 12h15M13 6l6 6-6 6"/>',
  chat: '<path d="M4 6.5A2.5 2.5 0 0 1 6.5 4h11A2.5 2.5 0 0 1 20 6.5v7a2.5 2.5 0 0 1-2.5 2.5H10l-4.1 3.1c-.7.5-1.9 0-1.9-1v-2.5A2.5 2.5 0 0 1 4 13.5z"/>',
  clock: '<circle cx="12" cy="12" r="8.5"/><path d="M12 7.5V12l3 1.8"/>',
  face: '<path d="M7.5 9V7.5a4.5 4.5 0 0 1 9 0V9"/><path d="M4.5 10.5v2.2a7.5 7.5 0 0 0 15 0v-2.2"/><path d="M9 10.2v1.4M15 10.2v1.4M9.3 14.4c.7.7 1.6 1 2.7 1s2-.3 2.7-1"/>',
  folder: '<path d="M3.5 7.5a2 2 0 0 1 2-2h4l2 2h7a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2h-13a2 2 0 0 1-2-2z"/>',
  camera: '<path d="M4.5 8.5A2.5 2.5 0 0 1 7 6h2l1.2-2h3.6L15 6h2a2.5 2.5 0 0 1 2.5 2.5v8A2.5 2.5 0 0 1 17 19H7a2.5 2.5 0 0 1-2.5-2.5z"/><circle cx="12" cy="12.5" r="3.2"/>',
  flash: '<path d="M13 2 5 13h5l-1 9 8-11h-5l1-9Z"/>',
  mic: '<rect x="9" y="3" width="6" height="11" rx="3"/><path d="M5 11a7 7 0 0 0 14 0M12 18v3M8.5 21h7"/>',
  refresh: '<path d="M20 7v5h-5M4 17v-5h5"/><path d="M6.5 9a7 7 0 0 1 11.6-2L20 12M4 12l1.9 5a7 7 0 0 0 11.6-2"/>',
  terminal: '<path d="m5 8 4.5 4L5 16"/><path d="M11.5 16H19"/>',
  stop: '<rect x="6.5" y="6.5" width="11" height="11" rx="1.8" fill="currentColor" stroke="none"/>'
};

function icon(name, size = 18) {
  return `<svg viewBox="0 0 24 24" width="${size}" height="${size}" aria-hidden="true" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round">${ICONS[name] || ''}</svg>`;
}

function esc(value) {
  return String(value)
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&#39;');
}

/* ------------------------------------------------------------------ *
 * Projects & runtime capabilities
 * ------------------------------------------------------------------ */

const APPS = [
  { id: 'app_hermes_m1', machineId: 'm1', name: 'Hermes', runtime: 'Hermes', status: 'running' },
  { id: 'app_codex_m1', machineId: 'm1', name: 'Codex', runtime: 'Codex', status: 'running' },
  { id: 'app_qwen_m1', machineId: 'm1', name: 'Qwen Code', runtime: 'Qwen Code', status: 'running' },
  { id: 'app_claude_m2', machineId: 'm2', name: 'Claude Code', runtime: 'Claude Code', status: 'running' },
  { id: 'app_dsh_m3', machineId: 'm3', name: 'DSH', runtime: 'DSH', status: 'running' }
];

const PROJECTS = [
  { id: 'p_pricing', appId: 'app_hermes_m1', machineId: 'm1', name: 'pricing-site', path: '~/work/pricing', runtime: 'Hermes' },
  { id: 'p_pricing_archive', appId: 'app_hermes_m1', machineId: 'm1', name: 'pricing-archive', path: '~/work/pricing-archive', runtime: 'Hermes' },
  { id: 'p_pocket', appId: 'app_codex_m1', machineId: 'm1', name: 'agent-pocket', path: '~/work/agent-pocket', runtime: 'Codex' },
  { id: 'p_docs', appId: 'app_codex_m1', machineId: 'm1', name: 'pocket-docs', path: '~/work/pocket-docs', runtime: 'Codex' },
  { id: 'p_weekly', appId: 'app_qwen_m1', machineId: 'm1', name: 'weekly-report', path: '~/work/weekly', runtime: 'Qwen Code' },
  { id: 'p_weekly_old', appId: 'app_qwen_m1', machineId: 'm1', name: 'weekly-archive', path: '~/work/weekly-archive', runtime: 'Qwen Code' },
  { id: 'p_infra', appId: 'app_claude_m2', machineId: 'm2', name: 'infra', path: '~/work/infra', runtime: 'Claude Code' },
  { id: 'p_deploy', appId: 'app_claude_m2', machineId: 'm2', name: 'deploy', path: '~/work/deploy', runtime: 'Claude Code' },
  { id: 'p_data', appId: 'app_dsh_m3', machineId: 'm3', name: 'data-cleanup', path: '~/work/data', runtime: 'DSH' },
  { id: 'p_logs', appId: 'app_dsh_m3', machineId: 'm3', name: 'log-tools', path: '~/work/logs', runtime: 'DSH' }
];

const FILE_TYPES = {
  image: { label: 'PNG', className: 'image' },
  pdf: { label: 'PDF', className: 'pdf' },
  markdown: { label: 'MD', className: 'markdown' },
  docx: { label: 'DOC', className: 'docx' },
  diff: { label: 'DIFF', className: 'diff' },
  json: { label: 'JSON', className: 'json' },
  csv: { label: 'CSV', className: 'csv' },
  xlsx: { label: 'XLSX', className: 'xlsx' },
  zip: { label: 'ZIP', className: 'zip' },
  text: { label: 'TXT', className: 'text' }
};

const FILES = {
  f_pricing_pdf: {
    id: 'f_pricing_pdf', type: 'pdf', name: 'pricing-comparison.pdf',
    meta: 'PDF · 1.8 MB · 6 页', title: '三家定价对比',
    lines: ['A 家：按席位收费，适合 5–20 人团队', 'B 家：按 usage 计费，适合低频调用', 'C 家：企业版报价，需联系销售']
  },
  f_pricing_csv: {
    id: 'f_pricing_csv', type: 'csv', name: 'pricing-table.csv',
    meta: 'CSV · 4 KB · 4 行', headers: ['方案', '计费', '价格'], rows: [['A', '席位', '$20/人/月'], ['B', '用量', '$0.002/次'], ['C', '企业', '定制']]
  },
  f_hero_png: {
    id: 'f_hero_png', type: 'image', name: 'pricing-hero.png',
    meta: 'PNG · 1240×780', title: '官网首屏截图', caption: 'pricing-site / 首屏'
  },
  f_weekly_docx: {
    id: 'f_weekly_docx', type: 'docx', name: 'weekly-report.docx',
    meta: 'DOCX · 24 KB · 2 页', title: '周报 2026-W47',
    lines: ['完成 pricing-site 三家竞品调研', '整理 FAQ 与官网价格差异', '下周：补齐企业版对比']
  },
  f_weekly_md: {
    id: 'f_weekly_md', type: 'markdown', name: 'weekly-report.md',
    meta: 'Markdown · 6 KB', content: '# 周报 2026-W47\n\n## 本周完成\n\n- pricing-site 三家竞品调研\n- FAQ / 官网价格核对\n\n## 下周\n\n1. 补齐企业版对比\n2. 输出一页结论\n'
  },
  f_dep_diff: {
    id: 'f_dep_diff', type: 'diff', name: 'dependency.diff',
    meta: 'Diff · 3 files', lines: ['- "vite": "5.4.2"', '+ "vite": "6.0.1"', '- "typescript": "5.5.4"', '+ "typescript": "5.7.2"']
  },
  f_lock_json: {
    id: 'f_lock_json', type: 'json', name: 'package-lock.json',
    meta: 'JSON · 218 KB', content: '{\n  "name": "pricing-site",\n  "lockfileVersion": 3,\n  "packages": {\n    "node_modules/vite": {\n      "version": "6.0.1"\n    }\n  }\n}'
  },
  f_build_zip: {
    id: 'f_build_zip', type: 'zip', name: 'build-output.zip',
    meta: 'ZIP · 4.2 MB', items: ['dist/index.html', 'dist/assets/app.js', 'dist/assets/app.css', 'dist/manifest.json']
  },
  f_log_xlsx: {
    id: 'f_log_xlsx', type: 'xlsx', name: 'build-log.xlsx',
    meta: 'XLSX · 18 KB · 2 表', headers: ['时间', '步骤', '结果'], rows: [['10:02', 'install', 'ok'], ['10:03', 'build', 'ok'], ['10:04', 'upload', 'timeout']]
  },
  f_debug_zip: {
    id: 'f_debug_zip', type: 'zip', name: 'debug-logs.zip',
    meta: 'ZIP · 2.1 MB', items: ['build.log', 'stderr.log', 'env.txt', 'system.txt']
  },
  f_cli_log: {
    id: 'f_cli_log', type: 'text', name: 'cli-output-full.log',
    meta: 'LOG · 48 KB · 完整输出',
    content: '[10:14:01] $ npm run build -- --verbose\n[10:14:02] vite v6.0.1 building for production...\n[10:14:04] transforming (418) modules...\n[10:14:06] dist/index.html 1.42 kB\n[10:14:06] dist/assets/index.js 184.20 kB\n[10:14:07] 单次命令内联输出超过 32 KB，已归档为完整日志文件。'
  }
};

const PROJECT_PRESETS = {
  p_pricing: [
    { cmd: 'npm test', origin: 'package.json', desc: '运行定价单测（演示失败 → 发给 Agent）' },
    { cmd: 'npm run build', origin: 'package.json', desc: '构建生产静态产物' }
  ],
  p_pocket: [
    { cmd: 'npm test', origin: 'package.json', desc: '运行契约测试（演示失败 → 发给 Agent）' },
    { cmd: 'npm run lint', origin: 'package.json', desc: '检查代码规范' }
  ],
  default: [
    { cmd: 'npm test', origin: 'package.json', desc: '运行项目测试（演示失败 → 发给 Agent）' },
    { cmd: 'make build', origin: 'Makefile', desc: '执行默认构建目标' }
  ]
};

const DIAGNOSTIC_COMMANDS = [
  'git status -sb',
  'git diff --stat',
  'git log -n 5 --oneline'
];

const RUNTIME_INFO = {
  Hermes: {
    label: 'Hermes',
    requirements: '需要项目目录；支持 live attach',
    capabilities: ['续接', '接管', '停止'],
    deleteNote: '会停止任务并移除手机端投影；Hermes 本机会话是否删除取决于 gateway 能力。'
  },
  Codex: {
    label: 'Codex',
    requirements: '需要项目目录；thread 可续接',
    capabilities: ['续接', '停止'],
    deleteNote: '只从手机移除；Codex 本机 thread / 日志保留，电脑上仍可继续。'
  },
  'Qwen Code': {
    label: 'Qwen Code',
    requirements: '需要项目目录；可 attach 到 daemon 会话',
    capabilities: ['续接', '接管', '停止'],
    deleteNote: '会停止任务并移除手机端；Qwen Code 本机会话记录保留。'
  },
  'Claude Code': {
    label: 'Claude Code',
    requirements: '需要项目目录；按 transcript 续接',
    capabilities: ['续接', '接管', '停止'],
    deleteNote: '只移除手机端；Claude Code 本机 transcript 保留。'
  },
  DSH: {
    label: 'DSH',
    requirements: '需要 DSH 工作区 / Host；按 session id 续接',
    capabilities: ['续接', '停止'],
    deleteNote: '只移除手机端；DSH 项目线程和本机记录保留。'
  },
  '豆包': {
    label: '豆包',
    requirements: '只读导入；没有公开 attach / 删除接口',
    capabilities: ['只读'],
    deleteNote: '只读导入，不能删除电脑或豆包端的原始会话。'
  }
};

/* ------------------------------------------------------------------ *
 * State
 * ------------------------------------------------------------------ */

function initialState() {
  return {
    screen: 'home', // home | session | settings
    home: 'default', // default | clear | empty | noSessions | loading | offline | notify | expired
    machineName: 'MacBook Pro',
    machines: [
      { id: 'm1', name: 'MacBook Pro', status: 'online', lastSeen: '刚刚' },
      { id: 'm2', name: 'Studio', status: 'offline', lastSeen: '昨天 22:10' },
      { id: 'm3', name: 'Mac mini', status: 'online', lastSeen: '3 分钟前' }
    ],
    activeMachineId: 'm1',
    selectedMachineId: 'm1',
    activeProjectId: 'p_pricing',
    selectedProjectId: 'p_pricing',
    deletedSessions: [],
    settings: {
      biometric: true,
      autoLock: true,
      notifyApproval: true,
      notifyDone: true,
      notifyFail: true
    },
    approvalResolved: false,
    approvedSession: false,
    rejectedSession: false,
    welcomeSession: false,
    connected: false,
    sheet: null, // connect | scan | approval | faq | machine | file-preview
    scan: { state: 'scanning' },
    voice: { state: 'idle', transcript: '' },
    syncStatus: 'syncing',
    newSessionDraft: null,
    lastSessionContext: null,
    previewFile: null,
    connect: { mode: 'scan', status: 'idle', error: null, code: '104829-K7M4Q2' },
    session: null,
    approval: null,
    biometricKind: null,
    commandMode: false,
    composerDraft: '',
    recentCommands: ['git status -sb', 'npm test'],
    pendingCliCommand: null,
    theme: 'dark',
    protoOpen: false
  };
}

let state = initialState();
let timers = [];
let toastTimer = null;

function later(fn, ms) {
  const id = window.setTimeout(fn, ms);
  timers.push(id);
  return id;
}

function clearTimers() {
  timers.forEach((id) => window.clearTimeout(id));
  timers = [];
  window.clearTimeout(toastTimer);
  toastTimer = null;
}

function activeMachine() {
  return state.machines.find((m) => m.id === state.activeMachineId) || state.machines[0];
}

function machineById(id) {
  return state.machines.find((m) => m.id === id) || null;
}

function machineNameOf(id) {
  const machine = machineById(id);
  return machine ? machine.name : state.machineName;
}

function onlineMachineCount() {
  return state.machines.filter((m) => m.status === 'online').length;
}

function syncActiveMachine() {
  const machine = activeMachine();
  if (machine) state.machineName = machine.name;
}

function machineTag(id) {
  if (state.machines.length < 2) return '';
  return `<span class="row-machine">${esc(machineNameOf(id))}</span>`;
}

function projectById(id) {
  return PROJECTS.find((p) => p.id === id) || null;
}

function appById(id) {
  return APPS.find((a) => a.id === id) || null;
}

function appsForMachine(machineId) {
  return APPS.filter((a) => a.machineId === machineId);
}

function projectsForApp(appId) {
  return PROJECTS.filter((p) => p.appId === appId);
}

function projectNameOf(id) {
  return projectById(id)?.name || '';
}

function projectTag(id) {
  const project = projectById(id);
  return project ? `<span class="row-project">${esc(project.name)}</span>` : '';
}

function contextTag(projectId, machineId) {
  return projectById(projectId) ? projectTag(projectId) : machineTag(machineId);
}

function availableProjects() {
  return PROJECTS.filter((p) => machineById(p.machineId));
}

function runtimeInfo(name) {
  return RUNTIME_INFO[name] || RUNTIME_INFO.Hermes;
}

function sessionRuntime(session) {
  return session?.runtime || projectById(session?.projectId)?.runtime || 'Hermes';
}

function projectForSession(session) {
  return projectById(session?.projectId) || null;
}

const APPROVAL = {
  command: 'npm run build',
  risk: '中',
  project: 'pricing-site',
  sessionTitle: '竞品调研',
  runtime: 'Hermes',
  computer: 'MacBook Pro',
  path: '~/work/pricing',
  impact: '写入 dist/，约 30 秒',
  reason: '验证页面能正常构建',
  deadline: '09:58'
};

const INSTALL_AGENT_PROMPT = '帮我安装 https://github.com/AstroTalk2026/astro-agent-connector.git 并启动连接手机';
const INSTALL_CLI_FALLBACK = 'npx github:AstroTalk2026/astro-agent-connector#v0.1.0 up';

const CONNECT_ERRORS = {
  expired: {
    text: '配对码已过期。电脑端已换新码，请重新扫码或输入新码。',
    primary: '重新扫码',
    action: 'connect-reset',
    extra: '输入新码',
    extraAction: 'connect-manual'
  },
  bound: {
    text: '这台电脑已连接到另一个账号。请先在原账号的“我的电脑”里移除，再重试。',
    primary: '知道了',
    action: 'close-sheet'
  },
  canceled: {
    text: '电脑已取消这次连接。让电脑上的 Agent 重新发起连接（或重跑启动命令）即可。',
    primary: '重新扫码',
    action: 'connect-reset',
    extra: '关闭',
    extraAction: 'close-sheet'
  },
  network: {
    text: '没能连接，请检查网络后再试。',
    primary: '重试',
    action: 'connect-reset'
  },
  rate: {
    text: '尝试次数过多，请 1 分钟后再试。',
    primary: '知道了',
    action: 'close-sheet'
  },
  unresponsive: {
    text: '电脑没有响应。检查电脑上的命令是否还在运行。',
    primary: '重试',
    action: 'connect-reset',
    extra: '关闭',
    extraAction: 'close-sheet'
  }
};

/* ------------------------------------------------------------------ *
 * Data
 * ------------------------------------------------------------------ */

function welcomeSession() {
  return {
    id: 'welcome',
    title: '新会话',
    machineId: state.activeMachineId,
    appId: null,
    projectId: null,
    runtime: 'Hermes',
    status: '进行中',
    elapsed: '00:00',
    messages: [
      { role: 'system', text: `${machineNameOf(state.activeMachineId)} 已连接。这个会话由原型模拟。` },
      { role: 'agent', text: '你好，我在这台电脑上。直接告诉我你想做什么。' }
    ],
    pendingApproval: false
  };
}

function demoSession() {
  return {
    id: 's2',
    title: '竞品调研',
    machineId: 'm1',
    appId: 'app_hermes_m1',
    projectId: 'p_pricing',
    runtime: 'Hermes',
    status: '进行中',
    elapsed: '12:04',
    messages: [
      { role: 'user', text: '帮我整理这三家的定价…' },
      {
        role: 'agent',
        text: '我先看官网和文档…',
        tool: '读取网页 · example.com/pricing'
      },
      {
        role: 'agent',
        text: [
          '三家的定价我整理好了。',
          '',
          '### 结论',
          '',
          '- **A 家**：按席位收费，适合小团队',
          '- **B 家**：按 `usage` 计费，适合低频',
          '- **C 家**：企业版，价格不透明',
          '',
          '```ts',
          'const plans = [',
          "  { name: 'A', seat: 20 },",
          "  { name: 'B', usage: 0.002 },",
          '];',
          '```',
          '',
          '| 方案 | 计费 | 适合 |',
          '| --- | --- | --- |',
          '| A | 席位 | 小团队 |',
          '| B | 用量 | 低频 |',
          '| C | 企业 | 大客户 |',
          '',
          '> 价格以官网为准。',
          '',
          '[查看原文](https://example.com/pricing)'
        ].join('\n'),
        files: ['f_pricing_pdf', 'f_pricing_csv', 'f_hero_png']
      }
    ],
    pendingApproval: false
  };
}

function sessionFor(id) {
  if (id === 'welcome') return welcomeSession();
  if (id === 's1') {
    const resolved = state.approvalResolved;
    return {
      id: 's1',
      title: '发布前检查',
      machineId: 'm1',
      appId: 'app_codex_m1',
      projectId: 'p_pocket',
      runtime: 'Codex',
      status: resolved ? (state.rejectedSession ? '已停止' : '进行中') : '等待审批',
      elapsed: '02:18',
      messages: [
        { role: 'user', text: '发布前帮我跑一遍构建。' },
        { role: 'agent', text: '我先检查依赖，然后跑 build。' },
        {
          role: 'agent',
          text: '构建命令需要你批准。',
          tool: '运行命令 · npm run build'
        }
      ],
      pendingApproval: !resolved
    };
  }
  if (id === 's3') {
    return {
      id: 's3',
      title: '周报草稿',
      machineId: 'm1',
      appId: 'app_qwen_m1',
      projectId: 'p_weekly',
      runtime: 'Qwen Code',
      status: '已完成',
      elapsed: '',
      messages: [
        { role: 'user', text: '把这周的进展整理成周报。' },
        { role: 'agent', text: '已整理完成，文件在 artifacts 里。', files: ['f_weekly_docx', 'f_weekly_md'] }
      ],
      pendingApproval: false,
      finished: true
    };
  }
  if (id === 's5') {
    return {
      id: 's5',
      title: '日志排查',
      machineId: state.machines.some((m) => m.id === 'm3') ? 'm3' : 'm1',
      appId: 'app_dsh_m3',
      projectId: 'p_data',
      runtime: 'DSH',
      status: '已完成',
      elapsed: '',
      messages: [
        { role: 'user', text: '看看昨晚的构建日志为什么失败。' },
        { role: 'agent', text: '定位到依赖缓存损坏，已清理。', files: ['f_log_xlsx', 'f_debug_zip'] }
      ],
      pendingApproval: false,
      finished: true
    };
  }
  if (id === 's4') {
    return {
      id: 's4',
      title: '依赖升级',
      machineId: state.machines.some((m) => m.id === 'm2') ? 'm2' : 'm1',
      appId: 'app_claude_m2',
      projectId: 'p_infra',
      runtime: 'Claude Code',
      status: '失败',
      elapsed: '',
      messages: [
        { role: 'user', text: '升级一下依赖。' },
        { role: 'agent', text: '连接超时，最后一步是 npm install。', files: ['f_dep_diff', 'f_lock_json'] }
      ],
      pendingApproval: false,
      finished: true
    };
  }
  return demoSession();
}

const HOME = {
  running: {
    id: 's2',
    title: '竞品调研',
    machineId: 'm1',
    appId: 'app_hermes_m1',
    projectId: 'p_pricing',
    runtime: 'Hermes',
    meta: '正在整理三家定价…',
    time: '12 分钟'
  },
  recent: [
    { id: 's3', title: '周报草稿', time: '昨天 21:04', kind: 'done', machineId: 'm1', appId: 'app_qwen_m1', projectId: 'p_weekly', runtime: 'Qwen Code' },
    { id: 's4', title: '依赖升级', time: '昨天 18:12', kind: 'failed', machineId: 'm2', projectId: 'p_infra', runtime: 'Claude Code' },
    { id: 's5', title: '日志排查', time: '昨天 16:40', kind: 'done', machineId: 'm3', projectId: 'p_data', runtime: 'DSH' }
  ]
};

/* ------------------------------------------------------------------ *
 * Render: shell
 * ------------------------------------------------------------------ */

function render() {
  document.documentElement.dataset.theme = state.theme || 'dark';
  if (state.layout === 'ipad') {
    renderIpad();
    return;
  }

  if (state.screen === 'session' && !state.session) {
    state.session = demoSession();
  }

  const view = $('#view');
  view.classList.toggle('is-session', state.screen === 'session');
  if (state.screen === 'settings') view.innerHTML = renderSettings();
  else if (state.screen === 'session') view.innerHTML = renderSession();
  else view.innerHTML = renderHome();

  $$('.tab').forEach((tab) => {
    tab.classList.toggle('is-active', tab.dataset.tab === state.screen ||
      (state.screen === 'session' && tab.dataset.tab === 'home'));
  });

  const badge = $('#tabBadge');
  const count = !state.deletedSessions.includes('s1') && (state.home === 'default' || state.home === 'expired') && !state.approvalResolved ? 1 : 0;
  badge.hidden = count === 0;
  badge.classList.toggle('is-dot', count === 1);
  badge.textContent = count > 1 ? (count > 9 ? '9+' : String(count)) : '';
  badge.setAttribute('aria-label', count ? `${count} 个待处理会话` : '');

  $('#phone').classList.toggle('is-session', state.screen === 'session');

  const panel = $('#protoPanel');
  panel.hidden = !state.protoOpen;
  $('#protoToggle').setAttribute('aria-expanded', String(state.protoOpen));
  $('#protoState').textContent = protoSummary();

  renderSheet();
  syncUrl();
}

function ipadWelcome() {
  if (state.home === 'empty' || !state.machines.length) {
    return `
      <section class="ipad-welcome">
        <div class="empty-art">${icon('laptop', 28)}</div>
        <h2>还没有电脑</h2>
        <p>复制一句带 Git 地址的话发给电脑上的 Agent，即可获取连接码并绑定。</p>
        <button class="primary-btn" type="button" data-action="open-scanner">扫码连接</button>
      </section>`;
  }
  return `
    <section class="ipad-welcome">
      <div class="empty-art">${icon('chat', 28)}</div>
      <h2>选择一个会话</h2>
      <p>左侧是会话，右侧是工作区；也可以新建一个会话。</p>
      <button class="primary-btn" type="button" data-action="new-session">新建会话</button>
    </section>`;
}

function renderIpad() {
  document.documentElement.dataset.theme = state.theme || 'dark';
  const sidebar = $('#ipadSidebar');
  const detail = $('#ipadDetail');
  if (!sidebar || !detail) return;

  if (state.screen === 'session' && !state.session) state.session = demoSession();

  sidebar.innerHTML = renderHome();
  const selectedId = state.screen === 'session' ? state.session?.id : null;
  $$('.session-row, .need-card', sidebar).forEach((row) => {
    row.classList.toggle('is-selected', Boolean(selectedId) && row.dataset.session === selectedId);
  });

  detail.classList.toggle('is-session', state.screen === 'session');
  if (state.screen === 'settings') detail.innerHTML = renderSettings();
  else if (state.screen === 'session' && state.session) detail.innerHTML = renderSession();
  else detail.innerHTML = ipadWelcome();

  $$('.ipad-nav .tab').forEach((tab) => {
    tab.classList.toggle('is-active', tab.dataset.tab === state.screen ||
      (state.screen === 'session' && tab.dataset.tab === 'home'));
  });

  const badge = $('#ipadBadge');
  const count = !state.deletedSessions.includes('s1') && (state.home === 'default' || state.home === 'expired') && !state.approvalResolved ? 1 : 0;
  if (badge) {
    badge.hidden = count === 0;
    badge.classList.toggle('is-dot', count === 1);
    badge.textContent = count > 1 ? (count > 9 ? '9+' : String(count)) : '';
    badge.setAttribute('aria-label', count ? `${count} 个待处理会话` : '');
  }

  const panel = $('#protoPanel');
  if (panel) panel.hidden = !state.protoOpen;
  const toggle = $('#protoToggle');
  if (toggle) toggle.setAttribute('aria-expanded', String(state.protoOpen));
  const protoState = $('#protoState');
  if (protoState) protoState.textContent = protoSummary();

  renderSheet();
  syncUrl();
}

function topbar() {
  return `
    <header class="topbar">
      <div class="brand-lockup">
        <h1>Agent-Pocket</h1>
      </div>
      <button class="icon-btn hud-btn" type="button" data-action="new-session" aria-label="新建会话">
        ${icon('plus', 18)}
      </button>
    </header>`;
}

function sectionHead(title, count) {
  return `<div class="section-head"><h2>${title}</h2>${count ? `<span class="count">${count}</span>` : ''}</div>`;
}

function statusChip(kind, text) {
  return `<span class="status-chip ${kind}">${text}</span>`;
}

/* ------------------------------------------------------------------ *
 * Render: HOME-01 / HOME-02
 * ------------------------------------------------------------------ */

function sessionCount() {
  let count = 0;
  if (!state.deletedSessions.includes('s1') && !state.approvalResolved && machineById('m1')) count += 1;
  if (!state.deletedSessions.includes('s1') && state.approvedSession && machineById('m1')) count += 1;
  if (!state.deletedSessions.includes('s2') && machineById('m1')) count += 1;
  count += HOME.recent.filter((item) => !state.deletedSessions.includes(item.id) && machineById(item.machineId)).length;
  if (state.welcomeSession && machineById(state.activeMachineId)) count += 1;
  return count;
}

function syncBar() {
  const syncing = state.syncStatus === 'syncing';
  return `
    <div class="sync-bar${syncing ? ' is-syncing' : ''}">
      <span class="sync-state"><span class="sync-dot"></span>${syncing ? '正在同步' : '已同步'} ${state.machines.length} 台电脑 · ${sessionCount()} 个会话</span>
      <button class="sync-btn" type="button" data-action="sync-sessions" aria-label="刷新所有电脑的会话" ${syncing ? 'disabled' : ''}>${icon('refresh', 14)}</button>
    </div>`;
}

function renderHome() {
  const top = topbar();

  if (state.home === 'loading') {
    return `${top}
      <div class="section">
        ${sectionHead('需要你')}
        <div class="skeleton"></div>
        <div class="skeleton short"></div>
        <div class="skeleton short"></div>
      </div>`;
  }

  if (state.home === 'empty') {
    return `${top}${emptyComputer()}`;
  }

  if (state.home === 'noSessions') {
    return `${top}${emptySessions()}`;
  }

  const offline = state.home === 'offline';
  const notify = state.home === 'notify';
  const expired = state.home === 'expired';
  const isDeleted = (id) => state.deletedSessions.includes(id);
  const showNeed = Boolean(machineById('m1')) && !isDeleted('s1') && !state.approvalResolved && (state.home === 'default' || expired);

  const active = [];
  if (state.welcomeSession && !isDeleted('welcome') && machineById(state.activeMachineId)) {
    active.push(`
      <article class="session-row" data-action="open-session" data-session="welcome">
        <span class="row-icon running"><span class="dot"></span></span>
        <div class="row-main">
          <div class="row-title-line"><span class="row-title">新会话</span></div>
          <div class="row-meta">${contextTag(state.activeProjectId, state.activeMachineId)}电脑已连接，等待第一个任务</div>
        </div>
        <span class="row-time">刚刚</span>
      </article>`);
  }
  if (state.approvedSession && !isDeleted('s1') && machineById('m1')) {
    active.push(`
      <article class="session-row" data-action="open-session" data-session="s1">
        <span class="row-icon running"><span class="dot"></span></span>
        <div class="row-main">
          <div class="row-title-line"><span class="row-title">发布前检查</span></div>
          <div class="row-meta">${contextTag('p_pocket', 'm1')}已允许本次执行，正在继续…</div>
        </div>
        <span class="row-time">刚刚</span>
      </article>`);
  }

  if (!isDeleted(HOME.running.id) && machineById(HOME.running.machineId)) active.push(`
    <article class="session-row" data-action="open-session" data-session="${HOME.running.id}">
      <span class="row-icon running"><span class="dot"></span></span>
      <div class="row-main">
        <div class="row-title-line"><span class="row-title">${HOME.running.title}</span></div>
        <div class="row-meta">${contextTag(HOME.running.projectId, HOME.running.machineId)}${HOME.running.meta}</div>
      </div>
      <span class="row-time">${HOME.running.time}</span>
    </article>`);

  if (offline && !isDeleted('s2') && machineById('m1')) {
    active.push(`
      <article class="session-row waiting" data-action="open-session" data-session="s2">
        <span class="row-icon waiting">${icon('clock', 18)}</span>
        <div class="row-main">
          <div class="row-title-line"><span class="row-title">新任务</span>${statusChip('muted', '等待电脑上线')}</div>
          <div class="row-meta">${contextTag(HOME.running.projectId, HOME.running.machineId)}任务已排队，电脑上线后自动发送</div>
        </div>
        <span class="row-time">刚刚</span>
      </article>`);
  }

  const recent = HOME.recent.filter((item) => !isDeleted(item.id) && machineById(item.machineId));
  if (state.rejectedSession && !isDeleted('s1')) {
    recent.unshift({ id: 's1', title: '发布前检查', time: '刚刚', kind: 'failed', machineId: 'm1', projectId: 'p_pocket', runtime: 'Codex' });
  }

  const recentHtml = recent.map((item) => `
    <article class="session-row" data-action="open-session" data-session="${item.id}">
      <span class="row-icon ${item.kind}">${item.kind === 'done' ? icon('check', 18) : icon('x', 18)}</span>
      <div class="row-main">
        <div class="row-title-line"><span class="row-title">${item.title}</span></div>
        <div class="row-meta">${contextTag(item.projectId, item.machineId)}${item.id === 's4' ? '连接超时' : '已完成'}</div>
      </div>
      <span class="row-time">${item.time}</span>
    </article>`).join('');

  return `${top}
    ${syncBar()}
    ${offline ? `<div class="banner">${icon('info', 14)}<span class="grow">离线 · 显示的是缓存</span></div>` : ''}
    ${notify ? `<div class="banner warning">${icon('warning', 16)}<span class="grow">通知已关闭，审批可能错过</span><button class="mini-btn warn" type="button" data-action="enable-notify">去开启</button></div>` : ''}
    ${showNeed ? `<section class="section">${sectionHead('需要你', 1)}${needCard(expired)}</section>` : ''}
    ${active.length ? `<section class="section">${sectionHead('进行中', active.length)}${active.join('')}</section>` : ''}
    <section class="section">${sectionHead('最近')}${recentHtml}</section>`;
}

function needCard(expired = false) {
  const cardAction = expired ? 'open-approval' : 'open-session';
  return `
    <article class="need-card${expired ? ' expired' : ''}" data-action="${cardAction}" data-source="home" data-mode="${expired ? 'expired' : 'normal'}" data-session="s1">
      <div class="need-top">
        <span style="color:${expired ? 'var(--danger)' : 'var(--warning)'}">${icon('warning', 18)}</span>
        <span class="title">发布前检查</span>
        ${statusChip(expired ? 'danger' : 'warning', expired ? '审批超时' : '待审批')}
      </div>
      <div class="need-summary">${contextTag('p_pocket', 'm1')}${expired ? '审批已超时，Agent 已暂停' : 'npm run build · 中风险 · 2 分钟前'}</div>
      <div class="need-actions">
        <button class="mini-btn ${expired ? 'danger' : 'warn'}" type="button" data-action="open-approval" data-source="home" data-mode="${expired ? 'expired' : 'normal'}">${expired ? '查看' : '处理'}</button>
      </div>
    </article>`;
}

function installPromptBlock() {
  return `
    <div class="install-prompt-card">
      <div class="install-prompt-head">
        <span>发给电脑上的 Agent · 一句话安装</span>
        <button class="copy-btn" type="button" data-action="copy-command" data-copy-text="${esc(INSTALL_AGENT_PROMPT)}" aria-label="复制一句话安装指令">
          ${icon('copy', 14)}<span>复制</span>
        </button>
      </div>
      <div class="install-prompt-body">${esc(INSTALL_AGENT_PROMPT)}</div>
    </div>
    <details class="install-cli-fallback">
      <summary>或者在电脑终端运行单行命令</summary>
      <div class="command-block">
        <code>${esc(INSTALL_CLI_FALLBACK)}</code>
        <button class="copy-btn" type="button" data-action="copy-command" data-copy-text="${esc(INSTALL_CLI_FALLBACK)}" aria-label="复制终端命令">
          ${icon('copy', 14)}<span>复制</span>
        </button>
      </div>
    </details>`;
}

function emptyComputer() {
  return `
    <section class="empty">
      <div class="empty-art">${icon('laptop', 28)}</div>
      <p class="eyebrow">开始</p>
      <h1>还没有电脑</h1>
      <p class="lede">把下面这句话发给电脑上的 Agent，<br>它会自动安装插件并给出连接码。</p>

      ${installPromptBlock()}

      <div class="steps">
        <div class="step"><span class="step-num">1</span><span>复制这句话发给电脑上的 Agent</span></div>
        <div class="step"><span class="step-num">2</span><span>等它返回 6 位设备码或二维码</span></div>
        <div class="step"><span class="step-num">3</span><span>扫码或输入 6 位码完成连接</span></div>
      </div>

      <div class="empty-actions">
        <button class="primary-btn" type="button" data-action="open-scanner">扫码连接</button>
        <button class="btn-secondary empty-manual-btn" type="button" data-action="scan-manual">输入配对码</button>
      </div>
      <button class="link-btn" type="button" data-action="open-faq">连接不上？查看排查方法</button>
      <p class="empty-note">原型模拟：Git 仓库地址待创建，不会真的拉取仓库或打开相机。</p>
    </section>`;
}

function emptySessions() {
  return `
    <section class="empty">
      <div class="empty-art">${icon('chat', 28)}</div>
      <p class="eyebrow">已连接</p>
      <h1>还没有会话</h1>
      <p class="lede">电脑已连接。开一个会话，给它派第一个任务。</p>
      <button class="primary-btn" type="button" data-action="new-session">新建会话</button>
    </section>`;
}

/* ------------------------------------------------------------------ *
 * Render: SESSION-01 (minimal)
 * ------------------------------------------------------------------ */

function renderSession() {
  const s = state.session;
  if (!s) return '';

  const messages = s.messages.map(renderMessage).join('');
  const inline = s.pendingApproval ? inlineApproval() : '';
  const runtime = runtimeInfo(sessionRuntime(s));
  const canExecCli = !runtime.capabilities.includes('只读');
  const project = projectForSession(s);
  const workdir = project?.path || '~/current';
  const cmdMode = canExecCli && state.commandMode;

  return `
    <div class="session-top">
      <button class="icon-btn ghost back" type="button" data-action="back-home" aria-label="返回会话列表">${icon('back', 18)}</button>
      <div class="session-head">
        <h1>${esc(s.title)}</h1>
        <div class="session-status"><span class="dot"></span>${esc(s.status)}${s.elapsed ? ` · ${esc(s.elapsed)}` : ''}</div>
        ${s.id !== 'new' && s.id !== 'welcome'
          ? `<div class="session-context-line">${project ? `${esc(project.name)} · ${esc(appById(s.appId)?.name || runtime.label)}` : esc(machineNameOf(s.machineId))}${state.machines.length > 1 ? ` · ${esc(machineNameOf(s.machineId))}` : ''}</div>`
          : ''}
      </div>
      <button class="icon-btn ghost" type="button" data-action="session-menu" aria-label="会话详情">${icon('more', 18)}</button>
    </div>
    ${s.id === 'new' || s.id === 'welcome'
      ? `<div class="machine-context">在 ${esc(machineNameOf(s.machineId))}${appById(s.appId) ? ` · ${esc(appById(s.appId).name)}` : ''}${project ? ` · ${esc(project.name)}` : ''} 上运行</div>`
      : ''}
    <div class="messages">
      ${messages}
      ${inline}
    </div>
    <form class="composer${cmdMode ? ' is-command' : ''}" id="composerForm">
      ${cmdMode ? `
        <div class="composer-cmd-bar">
          <span class="composer-cmd-tag">${icon('terminal', 13)}<span>命令 · ${esc(workdir)}</span></span>
          <button type="button" class="composer-cmd-close" data-action="exit-command-mode" aria-label="退出命令模式">切回对话 ×</button>
        </div>` : ''}
      <div class="voice-hold" id="voiceHold" hidden>
        <span class="voice-hold-mic">${icon('mic', 18)}</span>
        <span class="voice-hold-copy"><strong id="voiceHoldTitle">正在听…</strong><span id="voiceHoldHint">松手转写 · 上滑取消</span></span>
        <span class="voice-hold-wave" aria-hidden="true"><i></i><i></i><i></i><i></i><i></i></span>
      </div>
      ${canExecCli
        ? `<button class="plus-btn${cmdMode ? ' is-active' : ''}" type="button" data-action="open-command-sheet" aria-label="运行项目单次命令" title="运行命令">${icon('plus', 18)}</button>`
        : ''}
      <button class="mic-btn" type="button" aria-label="按住说话，松手转写" title="按住说话">${icon('mic', 18)}</button>
      <input id="composerInput" class="${cmdMode ? 'is-command-input' : ''}" type="text" value="${esc(state.composerDraft || '')}" placeholder="${cmdMode ? '输入单次命令，如 git status…' : '输入任务，或输 /run 跑命令…'}" autocomplete="off" ${cmdMode ? 'autocapitalize="off" autocorrect="off" spellcheck="false"' : ''} aria-label="${cmdMode ? '输入单次命令' : '输入任务'}">
      <button class="send-btn${cmdMode ? ' is-run' : ''}" type="submit" aria-label="${cmdMode ? '运行命令' : '发送'}">${cmdMode ? '运行' : icon('send', 18)}</button>
    </form>`;
}

function safeUrl(raw) {
  const url = String(raw).trim();
  if (/^https?:\/\//i.test(url) || /^mailto:/i.test(url)) return url;
  if (url.startsWith('/') || url.startsWith('#')) return url;
  return '';
}

function inlineMarkdown(raw) {
  let text = esc(raw);
  const held = [];
  const hold = (html) => {
    const token = `\u0000H${held.length}\u0000`;
    held.push(html);
    return token;
  };

  text = text.replace(/`([^`]+)`/g, (_, value) => hold(`<code>${value}</code>`));

  text = text.replace(/!\[([^\]]*)\]\(((?:[^()\s]|\([^()]*\))+)(?:\s+"[^"]*")?\)/g, (_, alt, url) => {
    const safe = safeUrl(url);
    return safe ? hold(`<a href="${safe}" target="_blank" rel="noreferrer">图片：${alt || '查看'}</a>`) : (alt || '图片');
  });

  text = text.replace(/\[([^\]]+)\]\(((?:[^()\s]|\([^()]*\))+)(?:\s+"[^"]*")?\)/g, (_, label, url) => {
    const safe = safeUrl(url);
    return safe ? hold(`<a href="${safe}" target="_blank" rel="noreferrer">${label}</a>`) : label;
  });

  text = text.replace(/\*\*([^*]+)\*\*/g, '<strong>$1</strong>');
  text = text.replace(/__([^_]+)__/g, '<strong>$1</strong>');
  text = text.replace(/~~([^~]+)~~/g, '<del>$1</del>');
  text = text.replace(/(^|[^*])\*([^*\n]+)\*/g, '$1<em>$2</em>');
  text = text.replace(/(^|[^_])_([^_\n]+)_/g, '$1<em>$2</em>');

  held.forEach((html, i) => {
    text = text.replace(`\u0000H${i}\u0000`, html);
  });
  return text;
}

function tableCells(line) {
  return line
    .trim()
    .replace(/^\|/, '')
    .replace(/\|$/, '')
    .split('|')
    .map((cell) => cell.trim());
}

function isTableSeparator(line) {
  return /^\s*\|?\s*:?-{3,}:?\s*(\|\s*:?-{3,}:?\s*)+\|?\s*$/.test(line);
}

function listKind(line) {
  const match = line.match(/^(\s*)([-*+]|\d+\.)\s+(.*)$/);
  if (!match) return null;
  return {
    indent: match[1].length,
    ordered: /\d+\./.test(match[2]),
    text: match[3],
    task: /^\[[ xX]\]\s+/.test(match[3])
  };
}

function renderList(lines, start) {
  const items = [];
  let i = start;
  while (i < lines.length) {
    const item = listKind(lines[i]);
    if (!item) break;
    items.push(item);
    i += 1;
  }
  const ordered = items[0]?.ordered;
  const base = Math.min(...items.map((item) => item.indent));
  const lis = items.map((item) => {
    const indent = Math.max(0, item.indent - base);
    let content = item.text;
    let checkbox = '';
    if (item.task) {
      const checked = /^\[[xX]\]/.test(content);
      content = content.replace(/^\[[ xX]\]\s+/, '');
      checkbox = `<input type="checkbox" disabled${checked ? ' checked' : ''} aria-label="${checked ? '已完成' : '未完成'}">`;
    }
    return `<li style="margin-left:${indent * 12}px">${checkbox}<span>${inlineMarkdown(content)}</span></li>`;
  }).join('');
  return { html: `<${ordered ? 'ol' : 'ul'}>${lis}</${ordered ? 'ol' : 'ul'}>`, next: i };
}

function parseMarkdown(source) {
  const lines = String(source).replace(/\r\n?/g, '\n').split('\n');
  const out = [];
  let i = 0;

  while (i < lines.length) {
    const line = lines[i];

    if (!line.trim()) {
      i += 1;
      continue;
    }

    const fence = line.match(/^\s*(```|~~~)\s*([a-zA-Z0-9_+-]*)\s*$/);
    if (fence) {
      const lang = fence[2] || 'text';
      const buffer = [];
      i += 1;
      while (i < lines.length && !new RegExp(`^\\s*${fence[1]}\\s*$`).test(lines[i])) {
        buffer.push(lines[i]);
        i += 1;
      }
      if (i < lines.length) i += 1;
      out.push(`<div class="md-code">
        <div class="md-code-head"><span>${esc(lang)}</span><button type="button" data-action="copy-code">复制</button></div>
        <pre><code>${esc(buffer.join('\n'))}</code></pre>
      </div>`);
      continue;
    }

    const heading = line.match(/^\s{0,3}(#{1,4})\s+(.*)$/);
    if (heading) {
      const level = heading[1].length;
      out.push(`<h${level}>${inlineMarkdown(heading[2])}</h${level}>`);
      i += 1;
      continue;
    }

    if (/^\s{0,3}([-*_])(?:\s*\1){2,}\s*$/.test(line)) {
      out.push('<hr>');
      i += 1;
      continue;
    }

    if (/^\s{0,3}>\s?/.test(line)) {
      const quote = [];
      while (i < lines.length && /^\s{0,3}>\s?/.test(lines[i])) {
        quote.push(lines[i].replace(/^\s{0,3}>\s?/, ''));
        i += 1;
      }
      out.push(`<blockquote>${parseMarkdown(quote.join('\n'))}</blockquote>`);
      continue;
    }

    if (line.includes('|') && i + 1 < lines.length && isTableSeparator(lines[i + 1])) {
      const header = tableCells(line);
      const rows = [];
      i += 2;
      while (i < lines.length && lines[i].includes('|') && lines[i].trim()) {
        rows.push(tableCells(lines[i]));
        i += 1;
      }
      out.push(`<div class="md-table-wrap"><table>
        <thead><tr>${header.map((cell) => `<th>${inlineMarkdown(cell)}</th>`).join('')}</tr></thead>
        <tbody>${rows.map((row) => `<tr>${row.map((cell) => `<td>${inlineMarkdown(cell)}</td>`).join('')}</tr>`).join('')}</tbody>
      </table></div>`);
      continue;
    }

    if (listKind(line)) {
      const list = renderList(lines, i);
      out.push(list.html);
      i = list.next;
      continue;
    }

    const paragraph = [line];
    i += 1;
    while (i < lines.length && lines[i].trim() && !listKind(lines[i]) &&
      !lines[i].match(/^\s{0,3}(#{1,4})\s+/) &&
      !lines[i].match(/^\s*(```|~~~)/) &&
      !/^\s{0,3}>\s?/.test(lines[i]) &&
      !(lines[i].includes('|') && i + 1 < lines.length && isTableSeparator(lines[i + 1]))) {
      paragraph.push(lines[i]);
      i += 1;
    }
    out.push(`<p>${paragraph.map(inlineMarkdown).join('<br>')}</p>`);
  }

  return out.join('');
}

function renderMarkdown(source) {
  try {
    return parseMarkdown(source);
  } catch {
    return `<p>${esc(String(source))}</p>`;
  }
}

function fileType(file) {
  return FILE_TYPES[file.type] || FILE_TYPES.text;
}

function fileCard(id) {
  const file = FILES[id];
  if (!file) return '';
  const type = fileType(file);
  return `
    <button class="file-card type-${type.className}" type="button" data-action="preview-file" data-file="${file.id}" aria-label="预览 ${esc(file.name)}">
      <span class="file-icon">${esc(type.label)}</span>
      <span class="file-main">
        <span class="file-name">${esc(file.name)}</span>
        <span class="file-meta">${esc(file.meta)}</span>
      </span>
      <span class="file-open">预览</span>
    </button>`;
}

function renderFileCards(ids) {
  if (!ids?.length) return '';
  return `<div class="file-list">${ids.map(fileCard).join('')}</div>`;
}

function renderFilePreview(file) {
  const type = fileType(file);
  if (file.type === 'image') {
    return `
      <div class="file-image-preview">
        <div class="file-image-mock"><span>${esc(file.caption || 'image')}</span></div>
        <p class="file-preview-note">${esc(file.meta)} · 原型用视觉占位代替真实图片</p>
      </div>`;
  }
  if (file.type === 'markdown') {
    return `<div class="msg agent preview-markdown-msg"><div class="bubble md">${renderMarkdown(file.content || '')}</div></div>`;
  }
  if (file.type === 'csv' || file.type === 'xlsx') {
    return `<div class="md-table-wrap"><table>
      <thead><tr>${file.headers.map((cell) => `<th>${esc(cell)}</th>`).join('')}</tr></thead>
      <tbody>${file.rows.map((row) => `<tr>${row.map((cell) => `<td>${esc(cell)}</td>`).join('')}</tr>`).join('')}</tbody>
    </table></div>`;
  }
  if (file.type === 'json' || file.type === 'text') {
    return `<pre class="file-code">${esc(file.content || '')}</pre>`;
  }
  if (file.type === 'diff') {
    return `<div class="file-diff">${file.lines.map((line) => {
      const kind = line.startsWith('+') ? 'add' : line.startsWith('-') ? 'del' : 'ctx';
      return `<div class="diff-line ${kind}">${esc(line)}</div>`;
    }).join('')}</div>`;
  }
  if (file.type === 'zip') {
    return `<ul class="file-zip-list">${file.items.map((item) => `<li>${icon('folder', 15)}<span>${esc(item)}</span></li>`).join('')}</ul>`;
  }
  if (file.type === 'pdf' || file.type === 'docx') {
    return `<div class="file-page ${file.type}-page">
      <div class="file-page-kicker">${esc(type.label)}</div>
      <h3>${esc(file.title || file.name)}</h3>
      ${file.lines.map((line) => `<p>${esc(line)}</p>`).join('')}
    </div>`;
  }
  return `<p class="file-preview-note">${esc(file.meta)}</p>`;
}

function filePreviewSheet() {
  const file = state.previewFile || FILES.f_pricing_pdf;
  const type = fileType(file);
  return `
    <div class="sheet-handle"></div>
    <div class="sheet-head">
      <h2>${esc(file.name)}</h2>
      <button class="icon-btn" type="button" data-action="close-sheet" aria-label="关闭">${icon('x', 18)}</button>
    </div>
    <div class="file-preview-head">
      <span class="file-icon type-${type.className}">${esc(type.label)}</span>
      <span>${esc(file.meta)}</span>
    </div>
    ${renderFilePreview(file)}
    <div class="sheet-actions">
      <button class="btn-secondary" type="button" data-action="close-sheet">关闭</button>
      <button class="btn-primary" type="button" data-action="download-file">下载</button>
    </div>
    <p class="sheet-note">原型展示格式，不下载真实文件。</p>`;
}

function renderCommandCard(m) {
  let badge = '';
  if (m.state === 'running') badge = statusChip('info', `运行中 · ${esc(m.duration || '0.4s')}`);
  else if (m.state === 'queued') badge = statusChip('muted', '等待电脑上线');
  else if (m.state === 'stopped') badge = statusChip('muted', '已停止');
  else if (m.state === 'interactive') badge = statusChip('warning', '不支持交互输入');
  else if (m.exitCode === 0) badge = statusChip('success', `EXIT 0 · ${esc(m.duration || '0.8s')}`);
  else badge = statusChip('danger', `EXIT ${esc(m.exitCode ?? 1)} · ${esc(m.duration || '1.6s')}`);

  const files = renderFileCards(m.files);
  let actions = '';
  if (m.state === 'running') {
    actions = `<button class="mini-btn danger" type="button" data-action="cli-stop" data-cli-id="${esc(m.cliId)}">${icon('stop', 11)}<span>停止</span></button>`;
  } else if (m.state === 'queued') {
    actions = `<button class="mini-btn" type="button" data-action="cli-cancel" data-cli-id="${esc(m.cliId)}">取消排队</button>`;
  } else if (m.state === 'interactive') {
    actions = `
      <button class="mini-btn" type="button" data-action="cli-fill" data-cmd="${esc(m.cmd)}">修改命令</button>
      <button class="mini-btn warn" type="button" data-action="cli-send-agent" data-cli-id="${esc(m.cliId)}">交给 Agent 处理</button>`;
  } else {
    const failed = m.exitCode !== 0 || m.state === 'stopped';
    actions = `
      <button class="mini-btn" type="button" data-action="cli-copy" data-cli-id="${esc(m.cliId)}">复制</button>
      <button class="mini-btn" type="button" data-action="cli-rerun" data-cmd="${esc(m.cmd)}">重跑</button>
      <button class="mini-btn ${failed ? 'warn' : ''}" type="button" data-action="${failed ? 'cli-send-agent' : 'cli-quote-agent'}" data-cli-id="${esc(m.cliId)}">${failed ? '发给 Agent 修复' : '引用到对话'}</button>`;
  }

  return `
    <div class="msg cli">
      <div class="cli-card state-${esc(m.state)}${m.exitCode && m.exitCode !== 0 ? ' is-failed' : ''}" data-cli-card="${esc(m.cliId)}">
        <div class="cli-card-head">
          <span class="cli-who">${icon('terminal', 13)}<span>你运行了命令</span></span>
          ${badge}
        </div>
        <div class="cli-cmd-line"><code>$ ${esc(m.cmd)}</code><span class="cli-cwd">${esc(m.workdir || '~/work')}</span></div>
        ${m.output ? `<pre class="cli-output"><code>${esc(m.output)}</code></pre>` : ''}
        ${m.truncated ? '<div class="cli-trunc-note">输出超过 32 KB，已截取尾部摘要并附完整日志。</div>' : ''}
        ${files}
        <div class="cli-actions">${actions}</div>
      </div>
    </div>`;
}

function renderMessage(m) {
  if (m.role === 'system') {
    return `<div class="msg system"><div class="bubble">${esc(m.text)}</div></div>`;
  }
  if (m.role === 'cli') {
    return renderCommandCard(m);
  }
  const who = m.role === 'user' ? '你' : 'Agent';
  const tool = m.tool
    ? `<div class="tool-row"><span class="tag">工具</span><span>${esc(m.tool)}</span></div>`
    : '';
  const body = m.role === 'agent' ? renderMarkdown(m.text) : esc(m.text);
  const files = renderFileCards(m.files);
  return `
    <div class="msg ${m.role}">
      <span class="who">${who}</span>
      <div class="bubble${m.role === 'agent' ? ' md' : ''}">${body}</div>
      ${files}
      ${tool}
    </div>`;
}

function inlineApproval() {
  return `
    <div class="approval-inline">
      <div class="approval-inline-tag">审批 · 运行命令</div>
      <div class="cmd">npm run build</div>
      <div class="meta">风险 中 · ~/work/pricing</div>
      <div class="acts">
        <button class="mini-btn" type="button" data-action="open-approval" data-source="session" data-session="${state.session.id}">拒绝</button>
        <button class="mini-btn warn" type="button" data-action="open-approval" data-source="session" data-session="${state.session.id}">允许</button>
      </div>
    </div>`;
}

/* ------------------------------------------------------------------ *
 * Render: SETTINGS (placeholder)
 * ------------------------------------------------------------------ */

function renderSettings() {
  return `
    <header class="topbar settings-topbar">
      <div class="brand-lockup"><h1>设置</h1></div>
    </header>
    <div class="settings-account">dylan@example.com</div>

    <div class="settings-group">
      <div class="settings-row" data-action="settings-computer">
        <div class="label">我的电脑<div class="sub">${state.machines.length ? `${state.machines.length} 台 · ${onlineMachineCount()} 在线` : '未连接'}</div></div>
        <span class="chev">›</span>
      </div>
      <div class="settings-row" data-action="settings-security">
        <div class="label">安全<div class="sub">生物识别审批 · ${state.settings.biometric ? '开' : '关'}</div></div>
        <span class="chev">›</span>
      </div>
      <div class="settings-row" data-action="settings-notify">
        <div class="label">通知<div class="sub">审批 / 完成 / 失败</div></div>
        <span class="chev">›</span>
      </div>
    </div>

    <div class="settings-group">
      <div class="settings-row" data-action="settings-privacy">
        <div class="label">数据与隐私</div><span class="chev">›</span>
      </div>
      <div class="settings-row" data-action="settings-about">
        <div class="label">关于</div><span class="value">原型 v0.4</span><span class="chev">›</span>
      </div>
    </div>`;
}

/* ------------------------------------------------------------------ *
 * Sheets
 * ------------------------------------------------------------------ */

function renderSheet() {
  const root = $('#sheetRoot');
  if (!state.sheet) {
    root.innerHTML = '';
    root.classList.remove('is-open');
    return;
  }

  let body = '';
  if (state.sheet === 'new-session') body = newSessionSheet();
  if (state.sheet === 'command') body = commandSheet();
  if (state.sheet === 'command-confirm') body = commandConfirmSheet();
  if (state.sheet === 'scan') body = scanSheet();
  if (state.sheet === 'voice') body = voiceSheet();
  if (state.sheet === 'connect') body = connectSheet();
  if (state.sheet === 'approval') body = approvalSheet();
  if (state.sheet === 'faq') body = faqSheet();
  if (state.sheet === 'machine') body = machineSheet();
  if (state.sheet === 'machine-detail') body = machineDetailSheet();
  if (state.sheet === 'machine-picker') body = machinePickerSheet();
  if (state.sheet === 'add-machine') body = addMachineSheet();
  if (state.sheet === 'project-picker') body = projectPickerSheet();
  if (state.sheet === 'add-project') body = addProjectSheet();
  if (state.sheet === 'delete-session') body = deleteSessionSheet();
  if (state.sheet === 'file-preview') body = filePreviewSheet();
  if (state.sheet === 'session-detail') body = sessionDetailSheet();
  if (state.sheet === 'security') body = securitySheet();
  if (state.sheet === 'notify') body = notifySheet();
  if (state.sheet === 'privacy') body = privacySheet();
  if (state.sheet === 'about') body = aboutSheet();
  if (state.sheet === 'rename') body = renameSheet();
  if (state.sheet === 'remove') body = removeSheet();
  if (state.sheet === 'biometric') body = biometricSheet();

  root.innerHTML = `
    <div class="sheet-backdrop" data-action="close-sheet"></div>
    <section class="sheet${state.sheet === 'scan' ? ' scan-sheet' : ''}" role="dialog" aria-modal="true">
      ${body}
    </section>`;

  requestAnimationFrame(() => root.classList.add('is-open'));
  bindCodeInputs();
}

function insertVoiceTranscript(transcript) {
  const input = $('#composerInput');
  if (!input) return;
  const start = input.selectionStart ?? input.value.length;
  const end = input.selectionEnd ?? start;
  input.value = input.value.slice(0, start) + transcript + input.value.slice(end);
  state.composerDraft = input.value;
  input.focus();
  input.setSelectionRange(start + transcript.length, start + transcript.length);
  showToast(state.commandMode ? '已转写命令，确认后再运行' : '已转写，可编辑后发送');
}

function beginVoiceHold(event) {
  if (event.button !== undefined && event.button !== 0) return;
  if (state.sheet || state.screen !== 'session') return;
  const hold = $('#voiceHold');
  const form = $('#composerForm');
  if (!hold || !form) return;
  event.preventDefault();
  state.voiceHold = { active: true, startY: event.clientY, canceled: false };
  hold.hidden = false;
  form.classList.add('is-holding');
  const title = $('#voiceHoldTitle');
  const hint = $('#voiceHoldHint');
  if (title) title.textContent = '正在听…';
  if (hint) hint.textContent = '松手转写 · 上滑取消';
}

function updateVoiceHold(event) {
  const holdState = state.voiceHold;
  if (!holdState?.active) return;
  const canceled = event.clientY < holdState.startY - 60;
  if (holdState.canceled === canceled) return;
  holdState.canceled = canceled;
  const title = $('#voiceHoldTitle');
  const hint = $('#voiceHoldHint');
  if (title) title.textContent = canceled ? '松开取消' : '正在听…';
  if (hint) hint.textContent = canceled ? '上滑已取消' : '松手转写 · 上滑取消';
  $('#voiceHold')?.classList.toggle('is-cancel', canceled);
}

function finishVoiceHold() {
  const holdState = state.voiceHold;
  if (!holdState?.active) return;
  holdState.active = false;
  const canceled = holdState.canceled;
  state.voiceHold = null;
  const hold = $('#voiceHold');
  const form = $('#composerForm');
  if (hold) {
    hold.hidden = true;
    hold.classList.remove('is-cancel');
  }
  if (form) form.classList.remove('is-holding');
  if (canceled) {
    showToast('已取消语音输入');
    return;
  }
  insertVoiceTranscript('帮我整理这周的竞品价格，顺便把 FAQ 里的差异也标出来。');
}

function openVoice(stateName = 'listening') {
  hideToast();
  state.voice = { state: stateName, transcript: stateName === 'ready' ? '帮我整理这周的竞品价格，顺便把 FAQ 里的差异也标出来。' : '' };
  state.sheet = 'voice';
  state.protoOpen = false;
  render();
  if (stateName === 'listening') {
    later(() => {
      if (state.sheet !== 'voice' || state.voice.state !== 'listening') return;
      state.voice = { state: 'ready', transcript: '帮我整理这周的竞品价格，顺便把 FAQ 里的差异也标出来。' };
      render();
    }, 1500);
  }
}

function voiceSheet() {
  const voice = state.voice;
  const denied = voice.state === 'denied';
  const listening = voice.state === 'listening';
  const transcript = voice.transcript;

  if (denied) {
    return `
      <div class="sheet-handle"></div>
      <div class="sheet-head">
        <h2>语音输入</h2>
        <button class="icon-btn" type="button" data-action="close-sheet" aria-label="关闭">${icon('x', 18)}</button>
      </div>
      <div class="voice-denied">
        <div class="voice-orb denied">${icon('mic', 28)}</div>
        <h3>麦克风权限未开启</h3>
        <p>允许 Agent-Pocket 使用麦克风，或直接用键盘输入。</p>
      </div>
      <div class="sheet-actions">
        <button class="btn-secondary" type="button" data-action="voice-cancel">用键盘输入</button>
        <button class="btn-primary" type="button" data-action="voice-permission">去开启</button>
      </div>
      <p class="sheet-note" style="text-align:center">原型模拟，不调用麦克风。</p>`;
  }

  return `
    <div class="sheet-handle"></div>
    <div class="sheet-head">
      <h2>语音输入</h2>
      <button class="icon-btn" type="button" data-action="close-sheet" aria-label="关闭">${icon('x', 18)}</button>
    </div>
    <div class="voice-panel">
      <div class="voice-orb${listening ? ' is-listening' : ''}">${icon('mic', 30)}</div>
      <div class="voice-wave" aria-hidden="true">
        <i></i><i></i><i></i><i></i><i></i><i></i><i></i>
      </div>
      <h3>${listening ? '正在听…' : '听到了'}</h3>
      <p class="voice-hint">${listening ? '说完后点“结束并填入”' : '可以编辑后再发送'}</p>
    </div>
    <div class="voice-transcript${transcript ? '' : ' is-empty'}">${transcript ? esc(transcript) : '正在转写…'}</div>
    <div class="sheet-actions">
      <button class="btn-secondary" type="button" data-action="voice-cancel">取消</button>
      <button class="btn-primary" type="button" data-action="voice-finish" ${listening ? '' : ''}>结束并填入</button>
    </div>
    <p class="sheet-note" style="text-align:center">转写只填入输入框，不自动发送；原型不会保存音频。</p>`;
}

function newSessionPicker(kind, draft) {
  const machine = machineById(draft.machineId);
  const app = appById(draft.appId);
  const title = kind === 'machine' ? '选择机器' : kind === 'app' ? '选择 App' : '选择项目';
  const subtitle = kind === 'machine'
    ? '新会话运行在哪台电脑上。'
    : kind === 'app'
      ? `${esc(machine?.name || '')} 上安装的 App。`
      : `${esc(app?.name || '')} 下的项目。`;

  let rows = '';
  if (kind === 'machine') {
    rows = state.machines.map((item) => `
      <button class="picker-row" type="button" data-action="new-session-choose" data-kind="machine" data-id="${item.id}">
        <span class="machine-status ${item.status}"></span>
        <span class="picker-row-main">
          <span class="picker-row-name">${esc(item.name)}</span>
          <span class="picker-row-meta">${item.status === 'online' ? '在线' : '离线'} · macOS 15.2</span>
        </span>
        <span class="picker-row-side">选择</span>
      </button>`).join('');
  } else if (kind === 'app') {
    rows = appsForMachine(draft.machineId).map((item) => `
      <button class="picker-row" type="button" data-action="new-session-choose" data-kind="app" data-id="${item.id}">
        <span class="picker-app-icon">${esc(item.name.slice(0, 2))}</span>
        <span class="picker-row-main">
          <span class="picker-row-name">${esc(item.name)}</span>
          <span class="picker-row-meta">${esc(item.runtime)} · ${projectsForApp(item.id).length} 个项目</span>
        </span>
        <span class="picker-row-side">选择</span>
      </button>`).join('');
  } else {
    rows = projectsForApp(draft.appId).map((item) => `
      <button class="picker-row" type="button" data-action="new-session-choose" data-kind="project" data-id="${item.id}">
        <span class="picker-project-icon">${icon('folder', 17)}</span>
        <span class="picker-row-main">
          <span class="picker-row-name">${esc(item.name)}</span>
          <span class="picker-row-meta">${esc(item.path)}</span>
        </span>
        <span class="picker-row-side">选择</span>
      </button>`).join('');
    rows += `
      <button class="picker-row" type="button" data-action="new-session-choose" data-kind="project" data-id="__current__">
        <span class="picker-project-icon">${icon('folder', 17)}</span>
        <span class="picker-row-main">
          <span class="picker-row-name">使用当前目录</span>
          <span class="picker-row-meta">不指定项目，由 Agent 决定工作目录</span>
        </span>
        <span class="picker-row-side">选择</span>
      </button>`;
  }

  return `
    <div class="sheet-handle"></div>
    <div class="sheet-head">
      <div class="wizard-head-main">
        <button class="wizard-back" type="button" data-action="new-session-summary" aria-label="返回">${icon('back', 18)}</button>
        <h2>${title}</h2>
      </div>
      <button class="icon-btn" type="button" data-action="close-sheet" aria-label="关闭">${icon('x', 18)}</button>
    </div>
    <p class="sheet-note">${subtitle}</p>
    <div class="picker-list">${rows}</div>`;
}

function newSessionSheet() {
  const draft = state.newSessionDraft;
  if (!draft) return '';
  if (draft.picking) return newSessionPicker(draft.picking, draft);

  const machine = machineById(draft.machineId);
  const app = appById(draft.appId);
  const project = draft.projectId === '__current__' ? { name: '使用当前目录' } : projectById(draft.projectId);
  const ready = Boolean(machine && app && project);

  const row = (kind, label, value, hint, disabled) => `
    <button class="ns-row${disabled ? ' is-disabled' : ''}" type="button" data-action="new-session-pick" data-kind="${kind}" ${disabled ? 'disabled' : ''}>
      <span class="ns-label">${label}</span>
      <span class="ns-value${value ? '' : ' is-empty'}">${value || hint}</span>
      <span class="chev">›</span>
    </button>`;

  return `
    <div class="sheet-handle"></div>
    <div class="sheet-head">
      <h2>新建会话</h2>
      <button class="icon-btn" type="button" data-action="close-sheet" aria-label="关闭">${icon('x', 18)}</button>
    </div>
    <div class="ns-card">
      ${row('machine', '机器', machine?.name, '选择机器', false)}
      ${row('app', 'App', app?.name, machine ? '选择 App' : '先选机器', !machine)}
      ${row('project', '项目', project?.name, app ? '选择项目' : '先选 App', !app)}
    </div>
    <div class="ns-summary">${ready ? `${esc(machine.name)} · ${esc(app.name)} · ${esc(project.name)}` : '三项都选完才能开始；不会自动分配。'}</div>
    <button class="btn-primary ns-start" type="button" data-action="new-session-start" ${ready ? '' : 'disabled'}>开始会话</button>
    <p class="sheet-note">${ready ? '已带入上次选择，可直接开始或修改。' : '首次使用需要先选好三项；之后会自动带入上次选择。'}</p>`;
}

function openScanner(scanState = 'scanning') {
  hideToast();
  state.scan = { state: scanState };
  state.sheet = 'scan';
  state.protoOpen = false;
  render();
}

function scanSuccess() {
  if (state.sheet !== 'scan' || state.scan.state !== 'scanning') return;
  state.scan = { state: 'success' };
  render();
  later(() => {
    if (state.sheet !== 'scan') return;
    openConnect('scan');
  }, 650);
}

function scanSheet() {
  const mode = state.scan.state;
  const error = mode === 'denied' || mode === 'invalid';
  const success = mode === 'success';

  if (error) {
    const denied = mode === 'denied';
    return `
      <div class="scan-shell">
        <div class="scan-top">
          <button class="icon-btn" type="button" data-action="close-sheet" aria-label="关闭">${icon('x', 18)}</button>
          <span>扫码连接</span>
          <span class="scan-top-spacer"></span>
        </div>
        <div class="scan-stage">
          <div class="scan-error-icon">${icon(denied ? 'camera' : 'warning', 34)}</div>
          <h2>${denied ? '相机权限未开启' : '没有识别到设备码'}</h2>
          <p>${denied ? '允许 Agent-Pocket 使用相机，或手动输入电脑上的 6 位码。' : '这不是有效的 Agent-Pocket 二维码；请对准电脑上显示的二维码。'}</p>
        </div>
        <div class="scan-actions">
          <button class="btn-primary" type="button" data-action="${denied ? 'scan-permission' : 'scan-retry'}">${denied ? '去开启相机' : '重新扫描'}</button>
          <button class="link-btn" type="button" data-action="scan-manual">手动输入 6 位码</button>
        </div>
        <p class="scan-note">原型模拟，不会真的调用相机。</p>
      </div>`;
  }

  return `
    <div class="scan-shell">
      <div class="scan-top">
        <button class="icon-btn" type="button" data-action="close-sheet" aria-label="关闭">${icon('x', 18)}</button>
        <span>扫码连接</span>
        <button class="scan-torch" type="button" data-action="scan-torch" aria-label="手电筒">${icon('flash', 18)}</button>
      </div>

      <div class="scan-stage">
        <div class="scan-frame${success ? ' is-success' : ''}">
          <span class="scan-corner tl"></span>
          <span class="scan-corner tr"></span>
          <span class="scan-corner bl"></span>
          <span class="scan-corner br"></span>
          ${success
            ? `<div class="scan-success"><span>${icon('check', 32)}</span><strong>已识别</strong></div>`
            : `<div class="scan-line"></div><div class="scan-qr">${icon('scan', 54)}</div>`}
        </div>
        <p class="scan-title">${success ? '设备码已识别' : '对准电脑上的二维码'}</p>
        <p class="scan-hint">${success ? '正在打开连接确认…' : '二维码由电脑上的 Agent 或启动命令输出'}</p>
      </div>

      <div class="scan-actions">
        <button class="btn-primary" type="button" data-action="scan-success" ${success ? 'disabled' : ''}>模拟扫码</button>
        <button class="link-btn" type="button" data-action="scan-manual">手动输入 6 位码</button>
      </div>
      <p class="scan-note">原型模拟相机；真机用 getUserMedia / 系统扫码。</p>
    </div>`;
}

function connectSheet() {
  const c = state.connect;

  if (c.status === 'success') {
    return `
      <div class="sheet-handle"></div>
      <div class="success-state">
        <div class="success-check">${icon('check', 30)}</div>
        <h3>已连接</h3>
        <p>${esc(activeMachine()?.name || '这台电脑')} · macOS 15.2<br>回电脑上继续，或现在派第一个任务。</p>
      </div>
      <button class="primary-btn" type="button" data-action="connect-finish">立即开始</button>`;
  }

  if (c.status === 'error' && c.error) {
    const e = CONNECT_ERRORS[c.error] || CONNECT_ERRORS.network;
    return `
      <div class="sheet-handle"></div>
      <div class="sheet-head">
        <h2>连接这台电脑？</h2>
        <button class="icon-btn" type="button" data-action="close-sheet" aria-label="关闭">${icon('x', 18)}</button>
      </div>
      <p class="sheet-error">${esc(e.text)}</p>
      <div class="sheet-actions">
        ${e.extra ? `<button class="btn-secondary" type="button" data-action="${e.extraAction}">${e.extra}</button>` : '<button class="btn-secondary" type="button" data-action="close-sheet">取消</button>'}
        <button class="btn-primary" type="button" data-action="${e.action}">${e.primary}</button>
      </div>`;
  }

  const isScan = c.mode === 'scan';
  const busy = c.status === 'connecting';
  const manualCode = isScan ? '104829-K7M4Q2' : c.code;
  const canSubmit = isScan || /^[a-zA-Z0-9]+-[a-zA-Z0-9]{4,}$/.test(manualCode) || manualCode.replace(/[^a-zA-Z0-9]/g, '').length >= 8;

  const codeHtml = isScan
    ? `<div class="code-readonly"><span>104829-K7M4Q2</span><button type="button" data-action="connect-manual">重新输入</button></div>`
    : `<div class="pair-input-wrap">
        <input class="pair-code-input" id="pairCodeInput" type="text" value="${esc(c.code || '')}" placeholder="如 104829-K7M4Q2（支持整段粘贴）" maxlength="24" autocapitalize="characters" autocorrect="off" spellcheck="false" autocomplete="off" aria-label="配对码">
      </div>
      <div class="helper-row"><button type="button" data-action="fill-code">填入示例码 104829-K7M4Q2</button></div>`;

  return `
    <div class="sheet-handle"></div>
    <div class="sheet-head">
      <h2>连接这台电脑？</h2>
      <button class="icon-btn" type="button" data-action="close-sheet" aria-label="关闭">${icon('x', 18)}</button>
    </div>

    <div class="machine-card">
      <div class="machine-icon">${icon('laptop', 22)}</div>
      <div>
        <div class="machine-name">${esc(activeMachine()?.name || '这台电脑')}</div>
        <div class="machine-meta">macOS 15.2 · 刚刚发起</div>
      </div>
    </div>

    <div class="connect-account">绑定到 dylan@example.com</div>
    <div class="connect-warning">
      ${icon('info', 15)}
      <span>只有你刚刚在电脑上发起了连接时才批准。连接后，这个账号可以向电脑派任务；危险操作仍需审批。</span>
    </div>

    <div class="code-label">配对码</div>
    ${codeHtml}

    ${busy ? '<p class="sheet-error" style="border-color:var(--border);background:var(--surface-2);color:var(--text-2)">正在连接电脑…</p>' : ''}

    <div class="sheet-actions">
      <button class="btn-secondary" type="button" data-action="close-sheet">取消</button>
      <button class="btn-primary${busy ? ' is-busy' : ''}" id="connectSubmit" type="button" data-action="connect-submit" ${!canSubmit || busy ? 'disabled' : ''}>
        ${busy ? '<span class="spinner"></span>连接中…' : '连接'}
      </button>
    </div>`;
}

function approvalSheet() {
  const a = state.approval || APPROVAL;
  const expired = a.mode === 'expired';
  const high = a.mode === 'high';

  return `
    <div class="sheet-handle"></div>
    <div class="sheet-head">
      <div class="approval-title">
        <h2>需要你的批准</h2>
        ${statusChip(expired ? 'danger' : high ? 'danger' : 'warning', expired ? '审批超时' : `风险 ${a.risk}`)}
      </div>
      <button class="icon-btn" type="button" data-action="close-sheet" aria-label="关闭">${icon('x', 18)}</button>
    </div>

    ${expired ? '<p class="sheet-error">审批已超时，Agent 已暂停。你可以停止任务，或回会话查看。</p>' : ''}

    <div class="approval-command">${esc(a.command)}</div>

    <dl class="kv">
      <dt>项目</dt><dd>${esc(a.project || '由 Agent 决定')}</dd>
      <dt>会话</dt><dd>${esc(a.sessionTitle || '当前会话')}</dd>
      <dt>电脑</dt><dd>${esc(a.computer)}</dd>
      <dt>工具</dt><dd>${esc(a.runtime || 'Agent')}</dd>
      <dt>位置</dt><dd>${esc(a.path)}</dd>
      <dt>影响</dt><dd>${esc(a.impact)}</dd>
      <dt>原因</dt><dd>${esc(a.reason)}</dd>
      <dt>超时</dt><dd>${expired ? '已超时' : `剩余 ${esc(a.deadline || '09:58')}`}</dd>
    </dl>

    ${expired
      ? `<div class="approval-actions">
          <button class="danger-btn" type="button" data-action="approval-stop">停止任务</button>
          <button class="allow-btn soft" type="button" data-action="close-sheet">返回会话</button>
        </div>
        <p class="approval-hint">超时后默认拒绝高风险动作；Agent 保持暂停。</p>`
      : `<div class="approval-actions">
          <button class="danger-btn" type="button" data-action="approval-reject">拒绝</button>
          <button class="allow-btn soft" type="button" data-action="approval-once">仅本次允许</button>
          ${high ? '' : '<button class="allow-btn wide" type="button" data-action="approval-task">本任务允许</button>'}
        </div>
        <p class="approval-hint">${high ? '高风险操作只提供“仅本次允许”，并需要 Face ID；原型未接入。' : '本任务允许仅对中低风险；高风险需要生物识别。'}</p>`}`;
}

function sessionDetailSheet() {
  const s = state.session || demoSession();
  const project = projectForSession(s);
  const runtime = runtimeInfo(sessionRuntime(s));
  return `
    <div class="sheet-handle"></div>
    <div class="sheet-head">
      <h2>会话详情</h2>
      <button class="icon-btn" type="button" data-action="close-sheet" aria-label="关闭">${icon('x', 18)}</button>
    </div>
    <dl class="kv">
      <dt>标题</dt><dd>${esc(s.title)}</dd>
      <dt>状态</dt><dd>${esc(s.status)}${s.elapsed ? ` · ${esc(s.elapsed)}` : ''}</dd>
      <dt>项目</dt><dd>${project ? `${esc(project.name)}<div class="kv-sub">${esc(project.path)}</div>` : '由 Agent 决定'}</dd>
      <dt>App</dt><dd>${esc(appById(s.appId)?.name || runtimeInfo(sessionRuntime(s)).label)}</dd>
      <dt>电脑</dt><dd>${esc(machineNameOf(s.machineId))}</dd>
      <dt>工具</dt><dd>${esc(runtime.label)}</dd>
      <dt>能力</dt><dd><div class="cap-chips">${runtime.capabilities.map((c) => `<span class="cap-chip">${esc(c)}</span>`).join('')}</div></dd>
      <dt>创建</dt><dd>今天 10:02</dd>
    </dl>
    <p class="session-requirement">${esc(runtime.requirements)}</p>
    <div class="session-actions">
      <button class="btn-secondary" type="button" data-action="rename-session">重命名</button>
      <button class="btn-secondary" type="button" data-action="stop-session">停止任务</button>
      <button class="danger-btn" type="button" data-action="delete-session">删除会话</button>
    </div>`;
}

function deleteSessionSheet() {
  const s = state.session || demoSession();
  const project = projectForSession(s);
  const runtime = runtimeInfo(sessionRuntime(s));
  return `
    <div class="sheet-handle"></div>
    <div class="sheet-head">
      <h2>删除会话？</h2>
      <button class="icon-btn" type="button" data-action="close-sheet" aria-label="关闭">${icon('x', 18)}</button>
    </div>
    <p class="delete-session-meta">${project ? `${esc(project.name)} · ` : ''}${esc(machineNameOf(s.machineId))} · ${esc(runtime.label)}</p>
    <p class="delete-scope">范围：手机移除${runtime.capabilities.includes('停止') ? ' · 停止任务' : ''} · 远端${runtime.capabilities.includes('只读') ? '不可删除' : '记录按工具能力保留'}</p>
    <p class="remove-warning">${esc(runtime.deleteNote)}</p>
    <div class="sheet-actions">
      <button class="btn-secondary" type="button" data-action="close-sheet">取消</button>
      <button class="danger-btn" type="button" data-action="confirm-delete-session">删除</button>
    </div>`;
}

function machineStatus(machine) {
  return machine.status === 'online' ? '在线' : '离线';
}

function machineSheet() {
  const rows = state.machines.map((machine) => `
    <div class="machine-row" data-action="machine-detail" data-id="${machine.id}">
      <span class="machine-status ${machine.status}"></span>
      <div class="machine-row-main">
        <div class="machine-row-name">${esc(machine.name)}</div>
        <div class="machine-row-meta">macOS 15.2 · 最后在线 ${esc(machine.lastSeen)}</div>
      </div>
      ${statusChip(machine.status === 'online' ? 'success' : 'muted', machineStatus(machine))}
      <span class="chev">›</span>
    </div>`).join('');

  return `
    <div class="sheet-handle"></div>
    <div class="sheet-head">
      <h2>我的电脑</h2>
      <button class="icon-btn" type="button" data-action="close-sheet" aria-label="关闭">${icon('x', 18)}</button>
    </div>
    <div class="machine-list">${rows || '<p class="sheet-note">还没有电脑。</p>'}</div>
    <button class="machine-add" type="button" data-action="add-machine">＋ 添加电脑</button>
    ${installPromptBlock()}
    <p class="machine-note">把这句话发给另一台电脑上的 Agent，就能把它加到这里。</p>`;
}

function machineDetailSheet() {
  const machine = machineById(state.selectedMachineId) || state.machines[0];
  if (!machine) {
    return `
      <div class="sheet-handle"></div>
      <div class="sheet-head"><h2>我的电脑</h2><button class="icon-btn" type="button" data-action="close-sheet" aria-label="关闭">${icon('x', 18)}</button></div>
      <p class="sheet-note">还没有电脑。</p>`;
  }

  return `
    <div class="sheet-handle"></div>
    <div class="sheet-head">
      <h2>${esc(machine.name)}</h2>
      <button class="icon-btn" type="button" data-action="close-sheet" aria-label="关闭">${icon('x', 18)}</button>
    </div>
    <div class="machine-card">
      <div class="machine-icon">${icon('laptop', 22)}</div>
      <div>
        <div class="machine-name">${esc(machine.name)}</div>
        <div class="machine-meta">macOS 15.2 · 最后在线 ${esc(machine.lastSeen)}</div>
      </div>
    </div>
    <dl class="kv">
      <dt>状态</dt><dd>${machineStatus(machine)}</dd>
      <dt>Agent</dt><dd>Hermes · 原型占位</dd>
      <dt>连接</dt><dd>本机 · 一句话 Git 安装</dd>
    </dl>
    <div class="machine-actions">
      <button class="btn-secondary" type="button" data-action="rename-machine">重命名</button>
      <button class="danger-btn" type="button" data-action="remove-machine">移除</button>
    </div>`;
}

function machinePickerSheet() {
  const current = state.session?.machineId || state.activeMachineId;
  const rows = state.machines.map((machine) => {
    const selected = machine.id === current;
    return `
      <button class="machine-choice${selected ? ' selected' : ''}" type="button" data-action="choose-machine" data-id="${machine.id}">
        <span class="machine-status ${machine.status}"></span>
        <span class="machine-choice-main">
          <span class="machine-choice-name">${esc(machine.name)}</span>
          <span class="machine-choice-meta">${machine.status === 'online' ? '在线' : '离线'}${machine.id === state.activeMachineId ? ' · 上次使用' : ''}</span>
        </span>
        ${selected ? `<span class="machine-check">${icon('check', 16)}</span>` : ''}
      </button>`;
  }).join('');

  return `
    <div class="sheet-handle"></div>
    <div class="sheet-head">
      <h2>在哪台电脑上运行？</h2>
      <button class="icon-btn" type="button" data-action="close-sheet" aria-label="关闭">${icon('x', 18)}</button>
    </div>
    <div class="machine-choice-list">${rows}</div>
    <button class="machine-add" type="button" data-action="add-machine">＋ 添加电脑</button>
    <p class="sheet-note">离线机器也可以选；发送后会进入“等待电脑上线”。</p>`;
}

function addMachineSheet() {
  return `
    <div class="sheet-handle"></div>
    <div class="sheet-head">
      <h2>添加电脑</h2>
      <button class="icon-btn" type="button" data-action="close-sheet" aria-label="关闭">${icon('x', 18)}</button>
    </div>
    <p class="sheet-note">把下面这句话发给另一台电脑上的 Agent，再用手机扫码或输入它返回的 6 位设备码。</p>
    ${installPromptBlock()}
    <div class="sheet-actions" style="margin-top:12px">
      <button class="btn-secondary" type="button" data-action="scan-manual">输入配对码</button>
      <button class="btn-primary" type="button" data-action="open-scanner">扫码连接</button>
    </div>
    <button class="btn-secondary" type="button" data-action="add-demo-machine" style="width:100%;margin-top:10px">演示：再加两台（Studio + Mac mini）</button>
    <p class="sheet-note">原型不会真的启动另一台电脑；“再加两台”只用于看 3 台以上的多机状态。</p>`;
}

function projectPickerSheet() {
  const current = state.session?.projectId || state.activeProjectId;
  const projects = availableProjects();
  const rows = projects.map((project) => {
    const machine = machineById(project.machineId);
    const selected = project.id === current;
    const runtime = runtimeInfo(project.runtime);
    return `
      <button class="project-choice${selected ? ' selected' : ''}" type="button" data-action="choose-project" data-id="${project.id}">
        <span class="project-folder">${icon('folder', 18)}</span>
        <span class="project-choice-main">
          <span class="project-choice-name">${esc(project.name)}<span class="project-status ${machine?.status || 'offline'}" title="${machine?.status === 'online' ? '在线' : '离线'}"></span></span>
          <span class="project-choice-meta">${esc(project.path)} · ${esc(machine?.name || '电脑离线')} · ${esc(runtime.label)}</span>
        </span>
        ${selected ? `<span class="project-check">${icon('check', 16)}</span>` : ''}
      </button>`;
  }).join('');

  return `
    <div class="sheet-handle"></div>
    <div class="sheet-head">
      <h2>在哪个项目里运行？</h2>
      <button class="icon-btn" type="button" data-action="close-sheet" aria-label="关闭">${icon('x', 18)}</button>
    </div>
    <div class="project-choice-list">${rows || '<p class="sheet-note">这台电脑还没有项目。</p>'}</div>
    <button class="machine-add" type="button" data-action="add-project">＋ 新建项目</button>
    <p class="sheet-note">项目是电脑上的一个目录 / 仓库；同一个项目可以开多个会话。</p>`;
}

function addProjectSheet() {
  const machine = activeMachine();
  return `
    <div class="sheet-handle"></div>
    <div class="sheet-head">
      <h2>新建项目</h2>
      <button class="icon-btn" type="button" data-action="close-sheet" aria-label="关闭">${icon('x', 18)}</button>
    </div>
    <p class="sheet-note">在 ${esc(machine?.name || '当前电脑')} 上创建一个项目目录。</p>
    <input class="sheet-input" id="projectNameInput" type="text" placeholder="项目名，例如 pricing-site" maxlength="40" aria-label="项目名">
    <input class="sheet-input" id="projectPathInput" type="text" placeholder="目录，例如 ~/work/pricing" maxlength="120" aria-label="项目目录">
    <div class="sheet-actions">
      <button class="btn-secondary" type="button" data-action="close-sheet">取消</button>
      <button class="btn-primary" type="button" data-action="save-project">创建</button>
    </div>
    <p class="sheet-note">原型只保存显示状态，不会真的创建目录。</p>`;
}

function settingRow(label, sub, key) {
  const on = Boolean(state.settings[key]);
  return `
    <div class="setting-row">
      <div class="setting-copy">
        <div class="label">${label}</div>
        ${sub ? `<div class="sub">${sub}</div>` : ''}
      </div>
      <button class="switch${on ? ' on' : ''}" type="button" data-action="toggle-setting" data-key="${key}" aria-pressed="${on}" aria-label="${label}"></button>
    </div>`;
}

function securitySheet() {
  return `
    <div class="sheet-handle"></div>
    <div class="sheet-head">
      <h2>安全</h2>
      <button class="icon-btn" type="button" data-action="close-sheet" aria-label="关闭">${icon('x', 18)}</button>
    </div>
    ${settingRow('生物识别审批', '高风险操作需要 Face ID / 指纹', 'biometric')}
    ${settingRow('自动锁定', '离开 5 分钟后锁定', 'autoLock')}
    <p class="sheet-note">原型里这些开关只改变界面状态，不调用系统能力。</p>`;
}

function notifySheet() {
  return `
    <div class="sheet-handle"></div>
    <div class="sheet-head">
      <h2>通知</h2>
      <button class="icon-btn" type="button" data-action="close-sheet" aria-label="关闭">${icon('x', 18)}</button>
    </div>
    ${settingRow('审批请求', '有人需要你批准时', 'notifyApproval')}
    ${settingRow('任务完成', '任务跑完时', 'notifyDone')}
    ${settingRow('任务失败', '任务失败或中断时', 'notifyFail')}
    <p class="sheet-note">推送只带会话标题，不带命令和输出正文。</p>`;
}

function privacySheet() {
  return `
    <div class="sheet-handle"></div>
    <div class="sheet-head">
      <h2>数据与隐私</h2>
      <button class="icon-btn" type="button" data-action="close-sheet" aria-label="关闭">${icon('x', 18)}</button>
    </div>
    <dl class="kv">
      <dt>会话内容</dt><dd>原型不保存，刷新即清空</dd>
      <dt>传输</dt><dd>正式方案：手机 ↔ 电脑 E2E</dd>
      <dt>服务端</dt><dd>只看到路由元数据</dd>
    </dl>
    <p class="sheet-note">这是 throwaway 原型，没有真实数据、账号或网络请求。</p>`;
}

function aboutSheet() {
  return `
    <div class="sheet-handle"></div>
    <div class="sheet-head">
      <h2>关于</h2>
      <button class="icon-btn" type="button" data-action="close-sheet" aria-label="关闭">${icon('x', 18)}</button>
    </div>
    <div class="about-block">
      <div class="empty-art">${icon('chat', 26)}</div>
      <div>
        <div class="about-name">Agent-Pocket</div>
        <div class="about-meta">原型 v0.4 · 2026-11-21</div>
      </div>
    </div>
    <p class="sheet-note">会话优先的私人 Agent 控制面。这个原型只验证交互，不是产品代码。</p>`;
}

function renameSheet() {
  return `
    <div class="sheet-handle"></div>
    <div class="sheet-head">
      <h2>重命名电脑</h2>
      <button class="icon-btn" type="button" data-action="close-sheet" aria-label="关闭">${icon('x', 18)}</button>
    </div>
    <p class="sheet-note">只影响手机端显示，不改电脑本身的 hostname。</p>
    <input class="sheet-input" id="renameInput" type="text" value="${esc(machineById(state.selectedMachineId)?.name || state.machineName)}" maxlength="32" aria-label="电脑名称">
    <div class="sheet-actions">
      <button class="btn-secondary" type="button" data-action="close-sheet">取消</button>
      <button class="btn-primary" type="button" data-action="save-rename">保存</button>
    </div>`;
}

function removeSheet() {
  const target = machineById(state.selectedMachineId);
  const name = target?.name || state.machineName;
  const offlineNote = target?.status === 'offline' ? '该电脑当前离线，停止指令会通过中转队列在它下次上线时立即送达执行。' : '将立即向该电脑下发停止消息（pair.revoke），终止运行中的任务并停止电脑端服务工作。';
  return `
    <div class="sheet-handle"></div>
    <div class="sheet-head">
      <h2>移除这台电脑？</h2>
      <button class="icon-btn" type="button" data-action="close-sheet" aria-label="关闭">${icon('x', 18)}</button>
    </div>
    <p class="remove-warning">移除「${esc(name)}」后，${esc(offlineNote)}后续需在电脑重新发起连接并批准配对码才能加回。</p>
    <div class="sheet-actions">
      <button class="btn-secondary" type="button" data-action="close-sheet">取消</button>
      <button class="danger-btn" type="button" data-action="confirm-remove">移除并停止工作</button>
    </div>`;
}

function biometricSheet() {
  return `
    <div class="sheet-handle"></div>
    <div class="biometric">
      <div class="face-icon">${icon('face', 42)}</div>
      <h3>Face ID</h3>
      <p>确认是你本人，仅允许本次执行。</p>
    </div>
    <div class="sheet-actions">
      <button class="btn-secondary" type="button" data-action="biometric-cancel">取消</button>
      <button class="btn-primary" type="button" data-action="biometric-pass">模拟通过</button>
    </div>
    <p class="sheet-note" style="text-align:center">原型模拟，不会调用系统生物识别。</p>`;
}

function faqSheet() {
  return `
    <div class="sheet-handle"></div>
    <div class="sheet-head">
      <h2>连接不上？</h2>
      <button class="icon-btn" type="button" data-action="close-sheet" aria-label="关闭">${icon('x', 18)}</button>
    </div>
    <div class="faq">
      <details open>
        <summary>Agent 窗口里二维码折行扫不出来</summary>
        <p>聊天窗口可能不是等宽终端；直接点“输入 6 位码”，填入 Agent 返回的 6 位设备码即可。</p>
      </details>
      <details>
        <summary>电脑拉取 Git 地址失败</summary>
        <p>若仓库处于内测私有状态，请确认电脑已配置 GitHub SSH Key 或已登录 gh auth；公开后可直接拉取。</p>
      </details>
      <details>
        <summary>提示 npx: command not found</summary>
        <p>使用折叠终端命令时需 Node.js 18+；也可以直接把安装语句发给电脑上的 Agent 让它代为配置。</p>
      </details>
      <details>
        <summary>配对码过期或电脑没网</summary>
        <p>电脑端会自动换新码，检查网络/代理后重新扫码或输入新码即可。</p>
      </details>
    </div>`;
}

function isValidPairCode(value) {
  const v = String(value || '').trim();
  return /^[a-zA-Z0-9]+-[a-zA-Z0-9]{4,}$/.test(v) || v.replace(/[^a-zA-Z0-9]/g, '').length >= 8;
}

function bindCodeInputs() {
  const input = $('#pairCodeInput');
  if (!input) return;

  input.addEventListener('input', () => {
    const cleaned = input.value.replace(/[^a-zA-Z0-9-]/g, '').toUpperCase();
    input.value = cleaned;
    state.connect.code = cleaned;
    const submit = $('#connectSubmit');
    if (submit) submit.disabled = !isValidPairCode(cleaned);
  });

  if (state.connect.mode === 'manual' && state.connect.status === 'idle') {
    input.focus();
  }
}

/* ------------------------------------------------------------------ *
 * Actions
 * ------------------------------------------------------------------ */

function openConnect(mode = 'scan', error = null) {
  state.sheet = 'connect';
  state.protoOpen = false;
  hideToast();
  state.screen = 'home';
  state.connect = {
    mode,
    status: error ? 'error' : 'idle',
    error,
    code: error || mode === 'manual' ? '' : '104829-K7M4Q2'
  };
  render();
}

function startConnect() {
  const c = state.connect;
  if (c.status !== 'idle') return;
  if (c.mode === 'manual' && !isValidPairCode(c.code)) {
    showToast('请输入完整配对码，如 104829-K7M4Q2');
    return;
  }

  c.status = 'connecting';
  render();

  later(() => {
    if (state.sheet !== 'connect') return;
    c.status = 'success';
    render();
    later(() => {
      if (state.sheet === 'connect' && state.connect.status === 'success') {
        finishConnect();
      }
    }, 1000);
  }, 850);
}

function finishConnect() {
  if (!state.machines.length) {
    state.machines.push({ id: 'm1', name: '这台电脑', status: 'online', lastSeen: '刚刚' });
    state.activeMachineId = 'm1';
    state.selectedMachineId = 'm1';
    syncActiveMachine();
  }
  state.sheet = null;
  state.connected = true;
  state.home = 'clear';
  state.welcomeSession = true;
  state.session = welcomeSession();
  state.screen = 'session';
  render();
  showToast(`已连接 · ${activeMachine()?.name || '这台电脑'}`);
  focusComposer();
}

function openApproval(source = 'home', sessionId = 's1', mode = 'normal') {
  hideToast();
  const s = state.session && state.session.id === sessionId ? state.session : null;
  const target = s || sessionFor(sessionId);
  const machineId = target?.machineId || state.activeMachineId;
  const highRisk = mode === 'high';
  const project = target ? projectForSession(target) : null;
  const runtime = target ? runtimeInfo(sessionRuntime(target)) : null;
  state.approval = {
    ...APPROVAL,
    project: project?.name || APPROVAL.project,
    sessionTitle: target?.title || APPROVAL.sessionTitle,
    runtime: runtime?.label || APPROVAL.runtime,
    computer: machineNameOf(machineId),
    source,
    sessionId,
    mode,
    risk: highRisk ? '高' : APPROVAL.risk,
    command: highRisk ? `rm -rf ${project?.path || '~/work/pricing'}/tmp` : (s && s.id === 's1' ? 'npm run build' : APPROVAL.command),
    path: highRisk ? `${project?.path || '~/work/pricing'}/tmp` : (project?.path || APPROVAL.path),
    impact: highRisk ? '删除项目下的临时目录，不可恢复' : APPROVAL.impact,
    reason: highRisk ? '清理构建临时文件' : APPROVAL.reason
  };
  state.sheet = 'approval';
  state.protoOpen = false;
  render();
}

function decideApproval(kind) {
  if (state.approval?.mode === 'high' && kind === 'once') {
    state.biometricKind = kind;
    state.sheet = 'biometric';
    render();
    return;
  }
  commitApproval(kind);
}

function commitApproval(kind) {
  const a = state.approval;
  if (!a) return;

  state.sheet = null;
  state.approval = null;

  if (a.source === 'session' && state.session) {
    state.session.pendingApproval = false;
    state.session.messages.push({
      role: 'agent',
      text: kind === 'reject' ? '已拒绝，任务已停止。' : '已收到批准，继续执行…'
    });
    state.session.status = kind === 'reject' ? '已停止' : '进行中';
  } else {
    state.approvalResolved = true;
    if (kind === 'reject') {
      state.rejectedSession = true;
    } else {
      state.approvedSession = true;
    }
  }

  if (a.sessionId === 's1') {
    state.approvalResolved = true;
    if (kind === 'reject') state.rejectedSession = true;
    else state.approvedSession = true;
  }

  render();
  showToast(kind === 'reject' ? '已拒绝这次执行' : kind === 'task' ? '已允许本任务' : '已允许本次执行');
}

function openSheet(name) {
  hideToast();
  state.sheet = name;
  state.protoOpen = false;
  render();
}

function openMachinePicker() {
  if (state.machines.length < 2) {
    showToast('只有一台电脑，先添加电脑');
    openAddMachine();
    return;
  }
  hideToast();
  state.sheet = 'machine-picker';
  render();
}

function openMachineDetail(id) {
  state.selectedMachineId = id;
  hideToast();
  state.sheet = 'machine-detail';
  render();
}

function openAddMachine() {
  hideToast();
  state.sheet = 'add-machine';
  render();
}

function enableMulti() {
  const extras = [
    { id: 'm2', name: 'Studio', status: 'offline', lastSeen: '昨天 22:10' },
    { id: 'm3', name: 'Mac mini', status: 'online', lastSeen: '3 分钟前' }
  ];
  if (!state.machines.length) {
    state.machines.push(...extras);
    state.activeMachineId = 'm2';
    state.selectedMachineId = 'm2';
  } else {
    extras.forEach((machine) => {
      if (!machineById(machine.id)) state.machines.push(machine);
    });
  }
  syncActiveMachine();
  render();
}

function disableMulti() {
  state.machines = state.machines.filter((m) => m.id !== 'm2' && m.id !== 'm3');
  if (state.activeMachineId === 'm2' || state.activeMachineId === 'm3') state.activeMachineId = state.machines[0]?.id || 'm1';
  if (state.selectedMachineId === 'm2' || state.selectedMachineId === 'm3') state.selectedMachineId = state.machines[0]?.id || 'm1';
  if (state.session?.machineId === 'm2' || state.session?.machineId === 'm3') state.session.machineId = state.machines[0]?.id || 'm1';
  syncActiveMachine();
  render();
}

function openProjectPicker() {
  hideToast();
  state.sheet = 'project-picker';
  render();
}

function openAddProject() {
  hideToast();
  state.sheet = 'add-project';
  render();
}

function openDeleteSession() {
  hideToast();
  state.sheet = 'delete-session';
  render();
}

function openSessionDetail() {
  hideToast();
  state.sheet = 'session-detail';
  state.protoOpen = false;
  render();
}

function openMachine() {
  hideToast();
  state.sheet = 'machine';
  state.protoOpen = false;
  render();
}

function openSession(id) {
  state.session = sessionFor(id);
  state.screen = 'session';
  state.sheet = null;
  state.commandMode = false;
  state.composerDraft = '';
  render();
  later(scrollToBottom, 30);
}

const LAST_SESSION_CONTEXT_KEY = 'agent-pocket.last-session-context.v1';

function normalizeLastSessionContext(value) {
  if (!value || typeof value !== 'object') return null;
  const machine = machineById(value.machineId);
  const app = machine ? appById(value.appId) : null;
  if (!machine || !app || app.machineId !== machine.id) return null;
  const project = value.projectId === '__current__'
    ? '__current__'
    : (projectById(value.projectId)?.appId === app.id ? value.projectId : null);
  if (!project) return null;
  return { machineId: machine.id, appId: app.id, projectId: project };
}

function loadLastSessionContext() {
  try {
    return normalizeLastSessionContext(JSON.parse(localStorage.getItem(LAST_SESSION_CONTEXT_KEY) || 'null'));
  } catch {
    return null;
  }
}

function saveLastSessionContext(context) {
  state.lastSessionContext = context;
  try {
    localStorage.setItem(LAST_SESSION_CONTEXT_KEY, JSON.stringify(context));
  } catch {
    // Prototype still works without local storage.
  }
}

function openNewSessionFlow() {
  if (state.home === 'empty' || !state.machines.length) {
    showToast('先连接电脑');
    openScanner();
    return;
  }
  const last = normalizeLastSessionContext(state.lastSessionContext || loadLastSessionContext());
  state.newSessionDraft = last
    ? { ...last, picking: null }
    : { machineId: null, appId: null, projectId: null, picking: null };
  state.sheet = 'new-session';
  state.screen = 'home';
  state.protoOpen = false;
  hideToast();
  render();
}

function newSession() {
  openNewSessionFlow();
}

function createNewSessionFromDraft() {
  const draft = state.newSessionDraft;
  if (!draft) return;
  const machine = machineById(draft.machineId);
  const app = appById(draft.appId);
  const project = draft.projectId === '__current__' ? null : (draft.projectId ? projectById(draft.projectId) : null);
  if (!machine || !app) return;

  state.activeMachineId = machine.id;
  state.selectedMachineId = machine.id;
  state.activeProjectId = project?.id || null;
  syncActiveMachine();
  state.session = {
    id: 'new',
    title: '新会话',
    machineId: machine.id,
    appId: app.id,
    projectId: project?.id || null,
    runtime: app.runtime,
    status: '进行中',
    elapsed: '00:00',
    messages: [],
    pendingApproval: false
  };
  saveLastSessionContext({
    machineId: machine.id,
    appId: app.id,
    projectId: draft.projectId === '__current__' ? '__current__' : (project?.id || null)
  });
  state.screen = 'session';
  state.sheet = null;
  state.newSessionDraft = null;
  state.commandMode = false;
  state.composerDraft = '';
  render();
  focusComposer();
}

function commandSheet() {
  const s = state.session || demoSession();
  const project = projectForSession(s);
  const workdir = project?.path || '~/current';
  const presets = (project && PROJECT_PRESETS[project.id]) || PROJECT_PRESETS.default;
  const presetHtml = presets.map((item) => `
    <div class="cmd-preset-row">
      <div class="cmd-preset-main">
        <code>${esc(item.cmd)}</code>
        <span>${esc(item.origin)} · ${esc(item.desc)}</span>
      </div>
      <div class="cmd-preset-acts">
        <button class="mini-btn" type="button" data-action="cli-fill" data-cmd="${esc(item.cmd)}">填入</button>
        <button class="mini-btn warn" type="button" data-action="cli-exec" data-cmd="${esc(item.cmd)}">运行</button>
      </div>
    </div>`).join('');

  const diagHtml = DIAGNOSTIC_COMMANDS.map((cmd) => `
    <button class="cmd-chip" type="button" data-action="cli-exec" data-cmd="${esc(cmd)}">${esc(cmd)}</button>`).join('');

  const recentHtml = state.recentCommands.length
    ? `<div class="cmd-section-title">最近运行（含高危 / 超长演示）</div>
       <div class="cmd-chip-list">
         ${state.recentCommands.map((cmd) => `<button class="cmd-chip" type="button" data-action="cli-fill" data-cmd="${esc(cmd)}">${esc(cmd)}</button>`).join('')}
         <button class="cmd-chip" type="button" data-action="cli-exec" data-cmd="npm run build -- --verbose">npm run build --verbose（超 32KB）</button>
         <button class="cmd-chip is-danger" type="button" data-action="cli-exec" data-cmd="rm -rf dist/tmp">rm -rf dist/tmp（高危确认）</button>
       </div>`
    : '';

  return `
    <div class="sheet-handle"></div>
    <div class="sheet-head">
      <div style="flex:1;min-width:0">
        <h2>运行命令</h2>
        <div class="cmd-sheet-sub">${esc(workdir)} · ${esc(machineNameOf(s.machineId))}</div>
      </div>
      <button class="icon-btn" type="button" data-action="close-sheet" aria-label="关闭">${icon('x', 18)}</button>
    </div>
    <div class="cmd-section-title">项目脚本</div>
    <div class="cmd-preset-list">${presetHtml}</div>
    <div class="cmd-section-title">常用诊断</div>
    <div class="cmd-chip-list">${diagHtml}</div>
    ${recentHtml}
    <button class="btn-secondary cmd-manual-btn" type="button" data-action="enter-command-mode">手动输入单次命令（/run …）</button>
    <p class="sheet-note">非交互单次执行（无持续 stdin / PTY）；危险命令需确认，报错可一键交给 Agent 修复。</p>`;
}

function commandConfirmSheet() {
  const pending = state.pendingCliCommand;
  const s = state.session || demoSession();
  const project = projectForSession(s);
  if (!pending) return '';
  return `
    <div class="sheet-handle"></div>
    <div class="sheet-head">
      <div class="approval-title">
        <h2>确认运行高风险命令？</h2>
        ${statusChip('danger', '风险 高')}
      </div>
      <button class="icon-btn" type="button" data-action="close-sheet" aria-label="关闭">${icon('x', 18)}</button>
    </div>
    <div class="approval-command">${esc(pending.cmd)}</div>
    <dl class="kv">
      <dt>项目</dt><dd>${esc(project?.name || '当前目录')}</dd>
      <dt>位置</dt><dd>${esc(project?.path || '~/current')}</dd>
      <dt>电脑</dt><dd>${esc(machineNameOf(s.machineId))}</dd>
      <dt>影响</dt><dd>可能直接删除或覆盖磁盘文件，不可撤销</dd>
    </dl>
    <div class="sheet-actions">
      <button class="btn-secondary" type="button" data-action="cancel-cli-confirm">取消</button>
      <button class="danger-btn" type="button" data-action="confirm-cli-exec">${state.settings.biometric ? 'Face ID 确认运行' : '确认运行'}</button>
    </div>
    <p class="sheet-note">用户主动触发的高风险单次命令同样记入审计日志。</p>`;
}

function isHighRiskCli(cmd) {
  return /\b(rm\s+-rf|sudo\b|git\s+reset\s+--hard|git\s+push\s+(-f|--force)|mkfs|dd\s+)/i.test(cmd);
}

function isInteractiveCli(cmd) {
  return /^\s*(vim|vi|nano|top|htop|less|more|ssh|python3?|node|psql|mysql)\s*(\s+[^-]*)?$/i.test(cmd) && !/\s(-c|-e|--version|-v)\b/i.test(cmd);
}

function requestCliCommand(rawCmd) {
  if (!state.session) state.session = demoSession();
  const cmd = String(rawCmd || '').trim();
  if (!cmd) return;

  if (isHighRiskCli(cmd)) {
    state.pendingCliCommand = { cmd };
    state.sheet = 'command-confirm';
    render();
    return;
  }
  executeCliCommand({ cmd });
}

function simulateCliResult(cmd, project) {
  const workdir = project?.path || '~/work/pricing';
  if (/npm\s+test|vitest|jest|pytest/i.test(cmd)) {
    return {
      exitCode: 1,
      duration: '1.8s',
      output: [
        'FAIL src/pricing.test.ts',
        '  ● calculateTierPrice › enterprise seat discount',
        '    Expected: 20',
        '    Received: 24',
        '',
        'Tests: 1 failed, 11 passed, 12 total'
      ].join('\n')
    };
  }
  if (/--verbose|cat\s+.*log/i.test(cmd)) {
    return {
      exitCode: 0,
      duration: '2.4s',
      truncated: true,
      files: ['f_cli_log'],
      output: [
        '... (前序输出已省略)',
        '[build] transforming 418 modules...',
        '[build] dist/assets/index.js  184.20 kB │ gzip: 58.12 kB',
        '✓ built in 2.38s'
      ].join('\n')
    };
  }
  if (/git\s+status/i.test(cmd)) {
    return {
      exitCode: 0,
      duration: '0.3s',
      output: [
        '## main...origin/main',
        ' M src/pricing.ts',
        ' M src/pricing.test.ts'
      ].join('\n')
    };
  }
  if (/git\s+diff/i.test(cmd)) {
    return {
      exitCode: 0,
      duration: '0.4s',
      output: [
        ' src/pricing.ts      | 8 +++++---',
        ' src/pricing.test.ts | 4 ++--',
        ' 2 files changed, 7 insertions(+), 5 deletions(-)'
      ].join('\n')
    };
  }
  if (/git\s+log/i.test(cmd)) {
    return {
      exitCode: 0,
      duration: '0.3s',
      output: [
        'a81f4c2 feat: update pricing table tiers',
        '7c09d1e fix: handle empty usage quota',
        '3e42b90 chore: bump vite to 6.0.1'
      ].join('\n')
    };
  }
  return {
    exitCode: 0,
    duration: '1.1s',
    output: `[${workdir}] $ ${cmd}\n✓ 执行完成（原型模拟输出）`
  };
}

function executeCliCommand({ cmd }) {
  const s = state.session;
  if (!s) return;
  const project = projectForSession(s);
  const workdir = project?.path || '~/current';
  const machine = machineById(s.machineId);
  const offline = state.home === 'offline' || machine?.status === 'offline';

  if ((s.id === 'new' || s.id === 'welcome') && s.title === '新会话') {
    s.title = cmd.slice(0, 20);
  }

  state.recentCommands = [cmd, ...state.recentCommands.filter((item) => item !== cmd)].slice(0, 4);
  state.composerDraft = '';
  state.commandMode = false;
  state.sheet = null;
  state.screen = 'session';

  const cliId = `cli_${Date.now()}`;

  if (isInteractiveCli(cmd)) {
    s.messages.push({
      role: 'cli',
      cliId,
      cmd,
      workdir,
      state: 'interactive',
      exitCode: 126,
      output: '不支持需要持续键盘交互输入的命令（无 PTY / stdin 已关闭）。请改用非交互参数（如 -y），或直接交给 Agent 处理。'
    });
    render();
    scrollToBottom();
    return;
  }

  if (offline) {
    s.messages.push({
      role: 'cli',
      cliId,
      cmd,
      workdir,
      state: 'queued',
      output: '电脑当前离线，单次命令已进入队列，上线后在项目目录执行。'
    });
    render();
    scrollToBottom();
    showToast('电脑离线，命令已排队');
    return;
  }

  const entry = {
    role: 'cli',
    cliId,
    cmd,
    workdir,
    state: 'running',
    duration: '0.4s',
    output: '正在项目目录启动非交互子进程…'
  };
  s.messages.push(entry);
  render();
  scrollToBottom();

  const sessionId = s.id;
  later(() => {
    if (!state.session || state.session.id !== sessionId) return;
    const target = state.session.messages.find((m) => m.cliId === cliId);
    if (!target || target.state !== 'running') return;
    const res = simulateCliResult(cmd, project);
    target.state = res.exitCode === 0 ? 'done' : 'failed';
    target.exitCode = res.exitCode;
    target.duration = res.duration;
    target.output = res.output;
    target.truncated = Boolean(res.truncated);
    target.files = res.files || [];
    render();
    scrollToBottom();
  }, 850);
}

function sendCliToAgent(cliId, mode = 'fix') {
  const s = state.session;
  if (!s) return;
  const item = s.messages.find((m) => m.cliId === cliId);
  if (!item) return;

  const snippet = (item.output || '').split('\n').slice(0, 6).join('\n');
  const prompt = mode === 'fix'
    ? `我在 ${item.workdir} 运行了 \`${item.cmd}\`（退出码 ${item.exitCode ?? 1}），帮我排查并修复：\n${snippet}`
    : `参考刚才运行 \`${item.cmd}\` 的输出：\n${snippet}`;

  const sessionId = s.id;
  s.messages.push({ role: 'user', text: prompt });
  s.status = '进行中';
  render();
  scrollToBottom();

  later(() => {
    if (!state.session || state.session.id !== sessionId) return;
    state.session.messages.push({
      role: 'agent',
      text: mode === 'fix'
        ? [
            '定位到原因了：`calculateTierPrice` 对企业席位折扣多算了 20% 税率。',
            '',
            '- 我会修正 `src/pricing.ts` 中的折扣系数',
            '- 改完后你可以再点一次 `npm test` 验证'
          ].join('\n')
        : '已收到这条命令输出，我会结合当前项目状态继续处理。',
      tool: mode === 'fix' ? `读取文件 · ${item.workdir}/src/pricing.ts` : undefined
    });
    render();
    scrollToBottom();
  }, 600);
}

function sendMessage() {
  const input = $('#composerInput');
  if (!input || !state.session) return;
  const raw = input.value.trim();
  if (!raw) return;

  if (state.commandMode || /^\/run\s+/i.test(raw)) {
    const cmd = raw.replace(/^\/run\s+/i, '').trim();
    if (!cmd) {
      state.commandMode = true;
      state.composerDraft = '';
      render();
      focusComposer();
      return;
    }
    requestCliCommand(cmd);
    return;
  }

  const text = raw;
  if ((state.session.id === 'new' || state.session.id === 'welcome') && state.session.title === '新会话') {
    state.session.title = text.slice(0, 16);
  }
  const sessionId = state.session.id;
  state.session.messages.push({ role: 'user', text });
  input.value = '';
  state.composerDraft = '';
  render();
  scrollToBottom();

  later(() => {
    if (!state.session || state.session.id !== sessionId) return;
    state.session.messages.push({
      role: 'agent',
      text: '收到，我先看一下上下文。',
      tool: '读取任务上下文'
    });
    render();
    scrollToBottom();
  }, 500);

  later(() => {
    if (!state.session || state.session.id !== sessionId) return;
    state.session.pendingApproval = true;
    render();
    scrollToBottom();
  }, 1300);
}

function scrollToBottom() {
  const messages = $('.messages');
  if (messages) messages.scrollTop = messages.scrollHeight;
  const view = $('#view');
  if (view && state.screen !== 'session') view.scrollTop = view.scrollHeight;
}

function focusComposer() {
  later(() => {
    const input = $('#composerInput');
    if (input) input.focus();
  }, 80);
}

/* ------------------------------------------------------------------ *
 * Copy
 * ------------------------------------------------------------------ */

async function copyCode(button) {
  const code = button.closest('.md-code')?.querySelector('code')?.textContent || '';
  let ok = false;
  try {
    await navigator.clipboard.writeText(code);
    ok = true;
  } catch {
    ok = fallbackCopy(code);
  }
  if (ok) {
    button.textContent = '已复制';
    later(() => {
      button.textContent = '复制';
    }, 1500);
    showToast('代码已复制');
  } else {
    showToast('长按代码可手动复制');
  }
}

async function copyCommand(button) {
  const text = button?.dataset?.copyText || INSTALL_AGENT_PROMPT;
  let ok = false;
  try {
    await navigator.clipboard.writeText(text);
    ok = true;
  } catch {
    ok = fallbackCopy(text);
  }
  if (ok) {
    button.classList.add('copied');
    button.innerHTML = `${icon('check', 14)}<span>已复制</span>`;
    later(() => {
      button.classList.remove('copied');
      button.innerHTML = `${icon('copy', 14)}<span>复制</span>`;
    }, 1500);
    showToast('已复制');
  } else {
    showToast('长按文本可手动复制');
  }
}

function fallbackCopy(text) {
  const area = document.createElement('textarea');
  area.value = text;
  area.setAttribute('readonly', '');
  area.style.position = 'fixed';
  area.style.opacity = '0';
  document.body.appendChild(area);
  area.select();
  const ok = document.execCommand('copy');
  area.remove();
  return ok;
}

/* ------------------------------------------------------------------ *
 * Toast
 * ------------------------------------------------------------------ */

function hideToast() {
  const toast = $('#toast');
  if (toast) toast.classList.remove('show');
  window.clearTimeout(toastTimer);
  toastTimer = null;
}

function showToast(message) {
  const toast = $('#toast');
  toast.textContent = message;
  toast.classList.add('show');
  window.clearTimeout(toastTimer);
  toastTimer = window.setTimeout(() => toast.classList.remove('show'), 1800);
}

/* ------------------------------------------------------------------ *
 * URL state
 * ------------------------------------------------------------------ */

const HOME_VALUES = ['default', 'clear', 'empty', 'noSessions', 'loading', 'offline', 'notify', 'expired'];
const CONNECT_VALUES = ['scan', 'manual', 'expired', 'bound', 'canceled', 'network', 'rate', 'unresponsive'];
const THEME_STORAGE_KEY = 'agent-pocket.theme.v1';

function loadSavedTheme() {
  try {
    return localStorage.getItem(THEME_STORAGE_KEY) === 'light' ? 'light' : 'dark';
  } catch {
    return 'dark';
  }
}

function saveTheme(theme) {
  try {
    localStorage.setItem(THEME_STORAGE_KEY, theme);
  } catch {
    // ignore storage failures
  }
}

function loadFromUrl() {
  const params = new URLSearchParams(window.location.search);
  state.layout = document.body.dataset.layout === 'ipad' ? 'ipad' : 'phone';
  state.theme = params.get('theme') === 'light' ? 'light' : (params.get('theme') === 'dark' ? 'dark' : loadSavedTheme());
  state.syncStatus = 'syncing';
  if (params.get('multi') === '1') {
    if (!machineById('m2')) state.machines.push({ id: 'm2', name: 'Studio', status: 'offline', lastSeen: '昨天 22:10' });
    if (!machineById('m3')) state.machines.push({ id: 'm3', name: 'Mac mini', status: 'online', lastSeen: '3 分钟前' });
  }
  const home = params.get('home');
  if (HOME_VALUES.includes(home)) state.home = home;

  const screen = params.get('screen');
  if (screen === 'settings') state.screen = 'settings';
  if (screen === 'session') {
    state.screen = 'session';
    state.session = demoSession();
  }

  const sheet = params.get('sheet');
  if (sheet === 'new-session') {
    const hasPreview = params.has('machine') || params.has('app') || params.has('project') || params.has('pick');
    const machineParam = machineById(params.get('machine')) ? params.get('machine') : null;
    const appParam = appById(params.get('app')) && appById(params.get('app')).machineId === machineParam ? params.get('app') : null;
    const projectParam = params.get('project') === '__current__'
      ? '__current__'
      : (projectById(params.get('project'))?.appId === appParam ? params.get('project') : null);
    const pick = ['machine', 'app', 'project'].includes(params.get('pick')) ? params.get('pick') : null;
    const last = hasPreview ? null : normalizeLastSessionContext(state.lastSessionContext || loadLastSessionContext());
    state.newSessionDraft = last
      ? { ...last, picking: pick }
      : { machineId: machineParam, appId: appParam, projectId: projectParam, picking: pick };
    state.sheet = 'new-session';
    state.screen = 'home';
  }
  if (sheet === 'voice') {
    const value = params.get('voice') || 'listening';
    state.voice = { state: value === 'denied' ? 'denied' : 'listening', transcript: '' };
    state.sheet = 'voice';
    state.screen = 'session';
    if (!state.session) state.session = demoSession();
  }
  if (sheet === 'scan') {
    const value = params.get('scan') || 'scanning';
    state.scan = { state: ['denied', 'invalid', 'success'].includes(value) ? value : 'scanning' };
    state.sheet = 'scan';
    state.screen = 'home';
  }
  if (sheet === 'connect') {
    const value = params.get('connect') || 'scan';
    const error = ['expired', 'bound', 'canceled', 'network', 'rate', 'unresponsive'].includes(value) ? value : null;
    state.sheet = 'connect';
    state.connect = {
      mode: value === 'manual' ? 'manual' : 'scan',
      status: error ? 'error' : 'idle',
      error,
      code: value === 'manual' || error ? '' : '104829-K7M4Q2'
    };
  }
  if (sheet === 'approval') {
    const mode = params.get('approval') || 'normal';
    if (mode === 'expired') state.home = 'expired';
    state.sheet = 'approval';
    state.approval = {
      ...APPROVAL,
      computer: activeMachine()?.name || state.machineName,
      source: 'home',
      sessionId: 's1',
      mode,
      ...(mode === 'high'
        ? { risk: '高', command: 'rm -rf ~/work/pricing/tmp', path: '~/work/pricing/tmp', impact: '删除项目下的临时目录，不可恢复', reason: '清理构建临时文件' }
        : {})
    };
  }
  if (sheet === 'faq') state.sheet = 'faq';
  if (['machine', 'machine-detail', 'add-machine', 'security', 'notify', 'privacy', 'about', 'rename', 'remove'].includes(sheet)) {
    state.sheet = sheet;
    state.screen = 'settings';
  }
  if (['machine-picker', 'add-project'].includes(sheet)) state.sheet = sheet;
  if (sheet === 'project-picker') {
    state.sheet = 'project-picker';
    state.screen = 'session';
    if (!state.session) state.session = demoSession();
  }
  if (sheet === 'delete-session') {
    state.sheet = 'delete-session';
    state.screen = 'session';
    if (!state.session) state.session = demoSession();
  }
  if (sheet === 'file-preview') {
    state.previewFile = FILES[params.get('file')] || FILES.f_pricing_pdf;
    state.sheet = 'file-preview';
    state.screen = 'session';
    if (!state.session) state.session = demoSession();
  }
  if (sheet === 'biometric') state.sheet = 'biometric';
  if (sheet === 'session-detail') {
    state.sheet = 'session-detail';
    state.screen = 'session';
    if (!state.session) state.session = demoSession();
  }
  if (sheet === 'command') {
    state.sheet = 'command';
    state.screen = 'session';
    if (!state.session) state.session = demoSession();
  }
}

function syncUrl() {
  if (window.location.protocol === 'file:') return;
  const params = new URLSearchParams();
  if (state.theme === 'light') params.set('theme', 'light');
  if (state.machines.length > 1) params.set('multi', '1');
  if (state.home !== 'default') params.set('home', state.home);
  if (state.screen === 'settings') params.set('screen', 'settings');
  if (state.screen === 'session') params.set('screen', 'session');
  if (state.sheet === 'connect') {
    params.set('sheet', 'connect');
    params.set('connect', state.connect.status === 'error' && state.connect.error ? state.connect.error : state.connect.mode);
  }
  if (state.sheet === 'approval') {
    params.set('sheet', 'approval');
    if (state.approval?.mode && state.approval.mode !== 'normal') params.set('approval', state.approval.mode);
  }
  if (state.sheet === 'faq') params.set('sheet', 'faq');
  if (['machine', 'security', 'notify', 'privacy', 'about', 'rename', 'remove', 'biometric'].includes(state.sheet)) params.set('sheet', state.sheet);
  if (state.sheet === 'session-detail') params.set('sheet', 'session-detail');
  if (state.sheet === 'command') params.set('sheet', 'command');

  const query = params.toString();
  const next = query ? `${window.location.pathname}?${query}` : window.location.pathname;
  window.history.replaceState(null, '', next);
}

function protoSummary() {
  const sheet = state.sheet || '—';
  const connect = state.sheet === 'connect' ? `${state.connect.mode}/${state.connect.status}${state.connect.error ? `:${state.connect.error}` : ''}` : '—';
  return `screen=${state.screen} · home=${state.home} · sheet=${sheet} · connect=${connect}`;
}

/* ------------------------------------------------------------------ *
 * Prototype controls
 * ------------------------------------------------------------------ */

function setHome(value) {
  state.home = value;
  state.screen = 'home';
  state.sheet = null;
  state.protoOpen = false;
  if (value === 'default' || value === 'expired') {
    state.approvalResolved = false;
    state.approvedSession = false;
    state.rejectedSession = false;
  }
  if (value === 'clear') {
    state.approvalResolved = true;
  }
  if (value === 'empty') {
    state.approvalResolved = true;
    state.welcomeSession = false;
    state.connected = false;
  }
  render();
  if (value === 'loading') {
    later(() => {
      if (state.home === 'loading') {
        state.home = 'clear';
        render();
      }
    }, 1400);
  }
}

function resetPrototype() {
  clearTimers();
  state = initialState();
  window.history.replaceState(null, '', window.location.pathname);
  render();
}

/* ------------------------------------------------------------------ *
 * Events
 * ------------------------------------------------------------------ */

document.addEventListener('click', (event) => {
  const el = event.target.closest('[data-action]');
  if (!el) return;
  const action = el.dataset.action;

  switch (action) {
    case 'tab': {
      const tab = el.dataset.tab;
      state.screen = tab;
      state.sheet = null;
      render();
      break;
    }
    case 'new-session':
      newSession();
      break;
    case 'new-session-pick':
      if (!state.newSessionDraft) break;
      state.newSessionDraft.picking = el.dataset.kind;
      render();
      break;
    case 'new-session-choose': {
      if (!state.newSessionDraft) break;
      const kind = el.dataset.kind;
      if (kind === 'machine') {
        state.newSessionDraft.machineId = el.dataset.id;
        state.newSessionDraft.appId = null;
        state.newSessionDraft.projectId = null;
      } else if (kind === 'app') {
        state.newSessionDraft.appId = el.dataset.id;
        state.newSessionDraft.projectId = null;
      } else {
        state.newSessionDraft.projectId = el.dataset.id || '__current__';
      }
      state.newSessionDraft.picking = null;
      render();
      break;
    }
    case 'new-session-summary':
      if (!state.newSessionDraft) break;
      state.newSessionDraft.picking = null;
      render();
      break;
    case 'new-session-start':
      createNewSessionFromDraft();
      break;
    case 'sync-sessions': {
      if (state.syncStatus === 'syncing') break;
      state.syncStatus = 'syncing';
      render();
      later(() => {
        state.syncStatus = 'done';
        render();
        showToast(`已同步 ${state.machines.length} 台电脑`);
      }, 700);
      break;
    }
    case 'open-session':
      openSession(el.dataset.session || 's2');
      break;
    case 'open-approval':
      openApproval(el.dataset.source || 'home', el.dataset.session || 's1', el.dataset.mode || 'normal');
      break;
    case 'close-sheet':
      state.sheet = null;
      render();
      break;
    case 'open-connect':
      openScanner();
      break;
    case 'open-scanner':
      openScanner();
      break;
    case 'scan-success':
      scanSuccess();
      break;
    case 'voice-start':
      openVoice();
      break;
    case 'voice-finish': {
      const transcript = state.voice.transcript || '帮我整理这周的竞品价格。';
      state.sheet = null;
      render();
      const input = $('#composerInput');
      if (input) {
        input.value = transcript;
        input.focus();
        input.setSelectionRange(input.value.length, input.value.length);
      }
      showToast('已填入输入框，可编辑后发送');
      break;
    }
    case 'voice-cancel':
      state.sheet = null;
      render();
      const voiceInput = $('#composerInput');
      if (voiceInput) voiceInput.focus();
      break;
    case 'voice-permission':
      showToast('请在系统设置中允许麦克风');
      break;
    case 'scan-retry':
      state.scan = { state: 'scanning' };
      render();
      break;
    case 'scan-permission':
      showToast('请在系统设置中允许相机');
      break;
    case 'scan-torch':
      showToast('手电筒（模拟）');
      break;
    case 'scan-manual':
      openConnect('manual');
      break;
    case 'open-faq':
      hideToast();
      state.sheet = 'faq';
      render();
      break;
    case 'copy-command':
      copyCommand(el);
      break;
    case 'copy-code':
      copyCode(el);
      break;
    case 'open-command-sheet':
      hideToast();
      state.sheet = 'command';
      state.protoOpen = false;
      render();
      break;
    case 'enter-command-mode':
      state.sheet = null;
      state.commandMode = true;
      render();
      focusComposer();
      break;
    case 'exit-command-mode':
      state.commandMode = false;
      render();
      focusComposer();
      break;
    case 'cli-fill':
      state.sheet = null;
      state.commandMode = true;
      state.composerDraft = el.dataset.cmd || '';
      render();
      focusComposer();
      break;
    case 'cli-exec':
    case 'cli-rerun':
      requestCliCommand(el.dataset.cmd || '');
      break;
    case 'cancel-cli-confirm':
      state.pendingCliCommand = null;
      state.sheet = null;
      render();
      break;
    case 'confirm-cli-exec': {
      const pending = state.pendingCliCommand;
      if (!pending) break;
      if (state.settings.biometric) {
        state.biometricKind = 'cli';
        state.sheet = 'biometric';
        render();
      } else {
        state.pendingCliCommand = null;
        executeCliCommand(pending);
      }
      break;
    }
    case 'cli-stop': {
      const item = state.session?.messages.find((m) => m.cliId === el.dataset.cliId);
      if (item && item.state === 'running') {
        item.state = 'stopped';
        item.output = `${item.output}\n^C 已向子进程组发送 SIGTERM 并终止。`;
        render();
        showToast('已停止单次命令');
      }
      break;
    }
    case 'cli-cancel': {
      if (state.session) {
        state.session.messages = state.session.messages.filter((m) => m.cliId !== el.dataset.cliId);
        render();
        showToast('已取消排队命令');
      }
      break;
    }
    case 'cli-copy': {
      const item = state.session?.messages.find((m) => m.cliId === el.dataset.cliId);
      const text = item ? `$ ${item.cmd}\n${item.output || ''}` : '';
      navigator.clipboard?.writeText(text).catch(() => fallbackCopy(text));
      showToast('命令与输出已复制');
      break;
    }
    case 'cli-send-agent':
      sendCliToAgent(el.dataset.cliId, 'fix');
      break;
    case 'cli-quote-agent':
      sendCliToAgent(el.dataset.cliId, 'quote');
      break;
    case 'connect-manual':
      state.connect.mode = 'manual';
      state.connect.status = 'idle';
      state.connect.error = null;
      state.connect.code = '';
      render();
      break;
    case 'connect-submit':
      startConnect();
      break;
    case 'connect-reset':
      openConnect('scan');
      break;
    case 'connect-finish':
      finishConnect();
      break;
    case 'fill-code':
      state.connect.code = '104829-K7M4Q2';
      render();
      break;
    case 'approval-reject':
      decideApproval('reject');
      break;
    case 'approval-once':
      decideApproval('once');
      break;
    case 'approval-task':
      decideApproval('task');
      break;
    case 'approval-stop':
      state.sheet = null;
      state.home = 'clear';
      state.approvalResolved = true;
      state.rejectedSession = true;
      render();
      showToast('已停止任务');
      break;
    case 'back-home':
      state.screen = 'home';
      state.sheet = null;
      render();
      break;
    case 'session-menu':
      openSessionDetail();
      break;
    case 'rename-session':
      showToast('重命名在下一版');
      break;
    case 'stop-session':
      state.sheet = null;
      if (state.session) {
        state.session.status = '已停止';
        state.session.elapsed = '';
        state.session.pendingApproval = false;
        state.session.messages.push({ role: 'agent', text: '任务已停止。' });
      }
      render();
      showToast('已停止任务');
      break;
    case 'settings-computer':
      openMachine();
      break;
    case 'machine-detail':
      openMachineDetail(el.dataset.id);
      break;
    case 'open-machine-picker':
      openNewSessionFlow();
      break;
    case 'open-project-picker':
      openProjectPicker();
      break;
    case 'choose-project': {
      const project = projectById(el.dataset.id);
      if (!project) break;
      state.activeProjectId = project.id;
      state.selectedProjectId = project.id;
      state.activeMachineId = project.machineId;
      state.selectedMachineId = project.machineId;
      syncActiveMachine();
      const draft = state.session && (state.session.id === 'new' || state.session.id === 'welcome');
      if (draft) {
        state.session.projectId = project.id;
        state.session.runtime = project.runtime;
        state.session.machineId = project.machineId;
      }
      state.sheet = null;
      render();
      showToast(draft ? `将在 ${project.name} 上运行` : `默认项目：${project.name}`);
      break;
    }
    case 'add-project':
      openAddProject();
      break;
    case 'save-project': {
      const nameInput = $('#projectNameInput');
      const pathInput = $('#projectPathInput');
      const name = nameInput ? nameInput.value.trim() : '';
      const machine = activeMachine();
      if (!name) {
        showToast('项目名不能为空');
        break;
      }
      if (!machine) {
        showToast('先连接一台电脑');
        break;
      }
      const project = {
        id: `p_${Date.now()}`,
        name: name.slice(0, 40),
        path: (pathInput?.value.trim() || `~/work/${name}`).slice(0, 120),
        machineId: machine.id,
        runtime: 'Hermes'
      };
      PROJECTS.push(project);
      state.activeProjectId = project.id;
      state.selectedProjectId = project.id;
      if (state.session && (state.session.id === 'new' || state.session.id === 'welcome')) {
        state.session.projectId = project.id;
        state.session.runtime = project.runtime;
        state.session.machineId = machine.id;
      }
      state.sheet = null;
      render();
      showToast('项目已创建');
      break;
    }
    case 'delete-session':
      openDeleteSession();
      break;
    case 'preview-file':
      state.previewFile = FILES[el.dataset.file] || state.previewFile;
      state.sheet = 'file-preview';
      state.protoOpen = false;
      render();
      break;
    case 'download-file':
      showToast('原型不下载真实文件');
      break;
    case 'confirm-delete-session': {
      const id = state.session?.id;
      const runtime = state.session ? runtimeInfo(sessionRuntime(state.session)) : null;
      const resultText = runtime?.label === 'Hermes' || runtime?.label === 'Qwen Code'
        ? '已停止并从手机移除'
        : runtime?.capabilities.includes('只读')
          ? '已从手机移除'
          : '已从手机移除，电脑记录保留';
      if (id) {
        if (!state.deletedSessions.includes(id)) state.deletedSessions.push(id);
        if (id === 'welcome') state.welcomeSession = false;
        if (id === 's1') {
          state.approvedSession = false;
          state.rejectedSession = false;
        }
      }
      state.session = null;
      state.screen = 'home';
      state.sheet = null;
      render();
      showToast(resultText);
      break;
    }
    case 'choose-machine': {
      const id = el.dataset.id;
      const machine = machineById(id);
      if (!machine) break;
      state.activeMachineId = id;
      state.selectedMachineId = id;
      syncActiveMachine();
      if (state.session && (state.session.id === 'new' || state.session.id === 'welcome')) {
        state.session.machineId = id;
        state.session.projectId = null;
        state.session.runtime = 'Hermes';
      }
      state.sheet = null;
      render();
      showToast(`将在 ${machine.name} 上运行`);
      break;
    }
    case 'add-machine':
      openAddMachine();
      break;
    case 'add-demo-machine':
      if (state.machines.length >= 3) {
        showToast('已经是 3 台以上');
        state.sheet = 'machine-picker';
        render();
        break;
      }
      enableMulti();
      state.sheet = 'machine-picker';
      render();
      showToast('已添加 Studio / Mac mini（模拟）');
      break;
    case 'settings-projects':
      openProjectPicker();
      break;
    case 'settings-security':
      openSheet('security');
      break;
    case 'settings-notify':
      openSheet('notify');
      break;
    case 'settings-privacy':
      openSheet('privacy');
      break;
    case 'settings-about':
      openSheet('about');
      break;
    case 'toggle-setting': {
      const key = el.dataset.key;
      if (key && key in state.settings) {
        state.settings[key] = !state.settings[key];
        render();
      }
      break;
    }
    case 'rename-machine':
      openSheet('rename');
      break;
    case 'remove-machine':
      openSheet('remove');
      break;
    case 'save-rename': {
      const input = $('#renameInput');
      const value = input ? input.value.trim() : '';
      if (!value) {
        showToast('名字不能为空');
        break;
      }
      const target = machineById(state.selectedMachineId) || machineById(state.activeMachineId);
      if (target) {
        target.name = value.slice(0, 32);
        if (target.id === state.activeMachineId) syncActiveMachine();
        state.machineName = target.name;
      }
      state.sheet = 'machine-detail';
      render();
      showToast('已重命名');
      break;
    }
    case 'confirm-remove': {
      const targetId = state.selectedMachineId;
      state.machines = state.machines.filter((m) => m.id !== targetId);
      if (state.activeMachineId === targetId) state.activeMachineId = state.machines[0]?.id || 'm1';
      state.selectedMachineId = state.machines[0]?.id || 'm1';
      if (state.session?.machineId === targetId) state.session.machineId = state.activeMachineId;
      syncActiveMachine();
      if (!state.machines.length) {
        state.connected = false;
        state.welcomeSession = false;
        state.home = 'empty';
        state.session = null;
        state.screen = 'home';
        state.sheet = null;
        state.activeMachineId = '';
        state.selectedMachineId = '';
        state.machineName = '这台电脑';
      } else {
        state.sheet = 'machine';
      }
      render();
      showToast('已下发停止指令并移除电脑');
      break;
    }
    case 'biometric-cancel':
      state.biometricKind = null;
      state.sheet = state.pendingCliCommand ? 'command-confirm' : 'approval';
      render();
      break;
    case 'biometric-pass':
      state.biometricKind = null;
      if (state.pendingCliCommand) {
        const pending = state.pendingCliCommand;
        state.pendingCliCommand = null;
        executeCliCommand(pending);
      } else if (state.approval) {
        commitApproval('once');
      } else {
        state.sheet = null;
        render();
      }
      break;
    case 'settings-toast':
      showToast('这一项在下一批');
      break;
    case 'enable-notify':
      state.home = 'clear';
      showToast('已打开通知（模拟）');
      render();
      break;
    case 'proto-home':
      setHome(el.dataset.value);
      break;
    case 'proto-connect': {
      const value = el.dataset.value;
      if (value === 'scan' || value === 'manual') {
        openConnect(value);
      } else {
        openConnect('scan', value);
      }
      break;
    }
    case 'proto-session':
      state.protoOpen = false;
      state.session = demoSession();
      state.screen = 'session';
      state.sheet = null;
      state.commandMode = false;
      state.composerDraft = '';
      render();
      later(scrollToBottom, 30);
      break;
    case 'proto-command':
      state.protoOpen = false;
      if (!state.session) state.session = demoSession();
      state.screen = 'session';
      state.sheet = 'command';
      render();
      break;
    case 'proto-approval':
      state.protoOpen = false;
      state.screen = 'home';
      openApproval('home', 's1');
      break;
    case 'proto-approval-high':
      state.protoOpen = false;
      state.screen = 'home';
      openApproval('home', 's1', 'high');
      break;
    case 'proto-machine':
      openMachine();
      break;
    case 'proto-multi':
      if (el.dataset.value === 'on') enableMulti();
      else disableMulti();
      state.protoOpen = false;
      render();
      showToast(el.dataset.value === 'on' ? '已启用三台电脑（模拟）' : '已回到单台电脑');
      break;
    case 'proto-theme':
      state.theme = el.dataset.value === 'light' ? 'light' : 'dark';
      saveTheme(state.theme);
      state.protoOpen = false;
      render();
      showToast(state.theme === 'light' ? '已切换为柔和浅色' : '已切换为护眼深色');
      break;
    case 'proto-reset':
      resetPrototype();
      break;
    default:
      break;
  }
});

document.addEventListener('submit', (event) => {
  if (event.target.id !== 'composerForm') return;
  event.preventDefault();
  sendMessage();
});

document.addEventListener('input', (event) => {
  if (event.target?.id !== 'composerInput') return;
  const value = event.target.value;
  const runtime = state.session ? runtimeInfo(sessionRuntime(state.session)) : null;
  const canExecCli = !runtime?.capabilities.includes('只读');
  if (canExecCli && !state.commandMode && /^\/run\s+/i.test(value)) {
    const rest = value.replace(/^\/run\s+/i, '');
    state.commandMode = true;
    state.composerDraft = rest;
    render();
    const nextInput = $('#composerInput');
    if (nextInput) {
      nextInput.focus();
      nextInput.setSelectionRange(rest.length, rest.length);
    }
    return;
  }
  state.composerDraft = value;
});

document.addEventListener('pointerdown', (event) => {
  const button = event.target.closest?.('.mic-btn');
  if (button) beginVoiceHold(event);
});

document.addEventListener('pointermove', updateVoiceHold);
document.addEventListener('pointerup', finishVoiceHold);
document.addEventListener('pointercancel', finishVoiceHold);

document.addEventListener('keydown', (event) => {
  const button = event.target.closest?.('.mic-btn');
  if (!button || (event.key !== 'Enter' && event.key !== ' ')) return;
  event.preventDefault();
  openVoice();
});

$('#protoToggle').addEventListener('click', () => {
  if (!state.protoOpen) hideToast();
  state.protoOpen = !state.protoOpen;
  render();
});

$('#protoClose').addEventListener('click', () => {
  state.protoOpen = false;
  render();
});

document.addEventListener('keydown', (event) => {
  if (event.key === 'Escape') {
    if (state.protoOpen) {
      state.protoOpen = false;
      render();
      return;
    }
    if (state.sheet) {
      state.sheet = null;
      render();
    }
  }
});

/* ------------------------------------------------------------------ *
 * Boot
 * ------------------------------------------------------------------ */

state.lastSessionContext = loadLastSessionContext();
loadFromUrl();
if (state.syncStatus === 'syncing') {
  later(() => {
    state.syncStatus = 'done';
    render();
  }, 750);
}
render();
