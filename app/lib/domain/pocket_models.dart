part of '../src/pocket_controller.dart';

enum AppThemeMode {
  system,
  light,
  dark;

  String get storageKey => name;

  static AppThemeMode fromStorage(String? raw) {
    switch (raw) {
      case 'light':
        return AppThemeMode.light;
      case 'dark':
        return AppThemeMode.dark;
      case 'system':
        return AppThemeMode.system;
      default:
        return AppThemeMode.system;
    }
  }
}

class PairedMachine {
  final String nodeUid;
  String hostName;
  String conversationId;
  bool online;
  String os;
  String connectorVersion;
  String connectorCommit;
  String latestCommit;
  bool updateAvailable;
  bool updating;
  String updateStatus;

  PairedMachine({
    required this.nodeUid,
    required this.hostName,
    this.conversationId = '',
    this.online = true,
    this.os = '',
    this.connectorVersion = '',
    this.connectorCommit = '',
    this.latestCommit = '',
    this.updateAvailable = false,
    this.updating = false,
    this.updateStatus = '',
  });

  Map<String, dynamic> toJson() => {
        'node_uid': nodeUid,
        'host_name': hostName,
        if (conversationId.isNotEmpty) 'conversation_id': conversationId,
      };

  factory PairedMachine.fromJson(Map<String, dynamic> j) => PairedMachine(
        nodeUid: (j['node_uid'] ?? '').toString(),
        hostName: (j['host_name'] ?? j['node_uid'] ?? 'Mac').toString(),
        conversationId: (j['conversation_id'] ?? '').toString(),
      );
}

class ToolBadge {
  final String id;
  final String name;
  final String state; // ready | not_running | needs_setup | not_installed
  final bool appRunning;
  final String mode;
  final int sessionCount;
  final String detail;
  final String fixHint;

  ToolBadge({
    required this.id,
    required this.name,
    required this.state,
    this.appRunning = false,
    required this.mode,
    required this.sessionCount,
    required this.detail,
    required this.fixHint,
  });

  bool get isReady => state == 'ready';
  bool get isNotRunning => state == 'not_running';
  bool get isNotInstalled => state == 'not_installed';

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'state': state,
        'app_running': appRunning,
        'mode': mode,
        'session_count': sessionCount,
        'detail': detail,
        'fix_hint': fixHint,
      };

  factory ToolBadge.fromJson(Map<String, dynamic> j) {
    final state = (j['state'] ?? '').toString();
    final rawRunning = j['app_running'];
    return ToolBadge(
      id: (j['id'] ?? '').toString(),
      name: (j['name'] ?? '').toString(),
      state: state,
      appRunning: rawRunning is bool ? rawRunning : (state == 'ready'),
      mode: (j['mode'] ?? '').toString(),
      sessionCount: (j['session_count'] as num?)?.toInt() ?? 0,
      detail: (j['detail'] ?? '').toString(),
      fixHint: (j['fix_hint'] ?? '').toString(),
    );
  }
}

class RemoteDirEntry {
  final String name;
  final String path;
  RemoteDirEntry({required this.name, required this.path});
}

class RemoteDirListing {
  final String os;
  final String sep;
  final String home;
  final String path;
  final String parent;
  final List<RemoteDirEntry> dirs;

  RemoteDirListing({
    required this.os,
    required this.sep,
    required this.home,
    required this.path,
    required this.parent,
    required this.dirs,
  });
}

class ProjectItem {
  final String toolId;
  final String id;
  final String name;
  final String path;

  ProjectItem({
    required this.toolId,
    required this.id,
    required this.name,
    required this.path,
  });

  Map<String, dynamic> toJson() => {
        'tool_id': toolId,
        'id': id,
        'name': name,
        'path': path,
      };

  factory ProjectItem.fromJson(Map<String, dynamic> j) => ProjectItem(
        toolId: (j['tool_id'] ?? '').toString(),
        id: (j['id'] ?? '').toString(),
        name: (j['name'] ?? '').toString(),
        path: (j['path'] ?? '').toString(),
      );
}

enum PairState { idle, connecting, timeout, failed }

enum MessageKind { user, assistant, status, cli, error, question, approval, diff }

class ChatEntry {
  final MessageKind kind;
  String text;
  bool streaming;
  final List<String> options;
  final bool canReplyRemotely;
  final bool isMultiSelect;
  final bool allowCustom;
  String? selectedOption;
  List<String> selectedOptions;
  final String approvalId;
  final String approvalActionType;
  final String approvalActionTitle;
  final String approvalCommand;
  final String approvalCwd;
  final String approvalRisk;
  final String approvalReason;
  final String approvalImpact;
  final String approvalDetail;
  final int approvalExpiresAtMs;
  String? approvalDecision;
  final String gitBranch;
  final int changedFiles;
  final DateTime at;
  /// IM server message ID (for recall / delete / edit / resend).
  String messageId;
  /// Client-generated envelope/message ID (for cancelSend / correlation).
  String clientNonce;
  /// Matches IM SDK status: 0 queued, 1 sending, 2 sent, 3 failed, 4 cancelled, 5 delivered, 6 read.
  int status;
  bool recalled;
  bool edited;

  ChatEntry({
    required this.kind,
    required this.text,
    this.streaming = false,
    this.options = const [],
    this.canReplyRemotely = true,
    this.isMultiSelect = false,
    this.allowCustom = true,
    this.selectedOption,
    List<String>? selectedOptions,
    this.approvalId = '',
    this.approvalActionType = '',
    this.approvalActionTitle = '',
    this.approvalCommand = '',
    this.approvalCwd = '',
    this.approvalRisk = 'medium',
    this.approvalReason = '',
    this.approvalImpact = '',
    this.approvalDetail = '',
    this.approvalExpiresAtMs = 0,
    this.approvalDecision,
    this.gitBranch = '',
    this.changedFiles = 0,
    this.messageId = '',
    this.clientNonce = '',
    this.status = 2,
    this.recalled = false,
    this.edited = false,
    DateTime? at,
  })  : selectedOptions = selectedOptions ?? const [],
        at = at ?? DateTime.now();

  Map<String, dynamic> toJson() => {
        'kind': kind.name,
        'text': text,
        if (options.isNotEmpty) 'options': options,
        if (!canReplyRemotely) 'can_reply_remotely': false,
        if (isMultiSelect) 'is_multi_select': true,
        if (!allowCustom) 'allow_custom': false,
        if (selectedOption != null) 'selected_option': selectedOption,
        if (selectedOptions.isNotEmpty) 'selected_options': selectedOptions,
        if (approvalId.isNotEmpty) 'approval_id': approvalId,
        if (approvalActionType.isNotEmpty) 'approval_action_type': approvalActionType,
        if (approvalActionTitle.isNotEmpty) 'approval_action_title': approvalActionTitle,
        if (approvalCommand.isNotEmpty) 'approval_command': approvalCommand,
        if (approvalCwd.isNotEmpty) 'approval_cwd': approvalCwd,
        if (kind == MessageKind.approval) 'approval_risk': approvalRisk,
        if (approvalReason.isNotEmpty) 'approval_reason': approvalReason,
        if (approvalImpact.isNotEmpty) 'approval_impact': approvalImpact,
        if (approvalDetail.isNotEmpty) 'approval_detail': approvalDetail,
        if (approvalExpiresAtMs != 0) 'approval_expires_at_ms': approvalExpiresAtMs,
        if (approvalDecision != null) 'approval_decision': approvalDecision,
        if (gitBranch.isNotEmpty) 'git_branch': gitBranch,
        if (changedFiles != 0) 'changed_files': changedFiles,
        if (messageId.isNotEmpty) 'message_id': messageId,
        if (clientNonce.isNotEmpty) 'client_nonce': clientNonce,
        if (status != 2) 'status': status,
        if (recalled) 'recalled': true,
        if (edited) 'edited': true,
        'at_ms': at.millisecondsSinceEpoch,
      };

  factory ChatEntry.fromJson(Map<String, dynamic> j) {
    final kindRaw = (j['kind'] ?? 'assistant').toString();
    final kind = MessageKind.values.firstWhere(
      (k) => k.name == kindRaw,
      orElse: () => MessageKind.assistant,
    );
    final opts = (j['options'] is List)
        ? (j['options'] as List).map((e) => e.toString()).toList()
        : const <String>[];
    final selOpts = (j['selected_options'] is List)
        ? (j['selected_options'] as List).map((e) => e.toString()).toList()
        : const <String>[];
    final atMs = (j['at_ms'] as num?)?.toInt();
    return ChatEntry(
      kind: kind,
      text: (j['text'] ?? '').toString(),
      streaming: false,
      options: opts,
      canReplyRemotely: j['can_reply_remotely'] != false,
      isMultiSelect: j['is_multi_select'] == true,
      allowCustom: j['allow_custom'] != false,
      selectedOption: j['selected_option']?.toString(),
      selectedOptions: selOpts,
      approvalId: (j['approval_id'] ?? '').toString(),
      approvalActionType: (j['approval_action_type'] ?? '').toString(),
      approvalActionTitle: (j['approval_action_title'] ?? '').toString(),
      approvalCommand: (j['approval_command'] ?? '').toString(),
      approvalCwd: (j['approval_cwd'] ?? '').toString(),
      approvalRisk: (j['approval_risk'] ?? 'medium').toString(),
      approvalReason: (j['approval_reason'] ?? '').toString(),
      approvalImpact: (j['approval_impact'] ?? '').toString(),
      approvalDetail: (j['approval_detail'] ?? '').toString(),
      approvalExpiresAtMs: (j['approval_expires_at_ms'] as num?)?.toInt() ?? 0,
      approvalDecision: j['approval_decision']?.toString(),
      gitBranch: (j['git_branch'] ?? '').toString(),
      changedFiles: (j['changed_files'] as num?)?.toInt() ?? 0,
      messageId: (j['message_id'] ?? '').toString(),
      clientNonce: (j['client_nonce'] ?? '').toString(),
      status: (j['status'] as num?)?.toInt() ?? 2,
      recalled: j['recalled'] == true,
      edited: j['edited'] == true,
      at: atMs != null ? DateTime.fromMillisecondsSinceEpoch(atMs) : null,
    );
  }
}

class PocketNotice {
  final PocketSession session;
  final String title;
  final String body;
  final bool isQuestion;
  final bool isApproval;

  PocketNotice({
    required this.session,
    required this.title,
    required this.body,
    this.isQuestion = false,
    this.isApproval = false,
  });
}

class PocketSession {
  final String localId;
  String runtimeSessionId;
  String machineUid;
  String machineName;
  final String toolId;
  String projectName;
  String cwd;
  String title;
  String updatedAt;
  final List<ChatEntry> messages;
  bool running;
  bool loadingHistory;
  int unreadCount;
  String lastPreview;
  bool needsAttention;

  PocketSession({
    required this.localId,
    this.runtimeSessionId = '',
    this.machineUid = '',
    this.machineName = '',
    required this.toolId,
    this.projectName = '',
    required this.cwd,
    required this.title,
    this.updatedAt = '',
    List<ChatEntry>? messages,
    this.running = false,
    this.loadingHistory = false,
    this.unreadCount = 0,
    this.lastPreview = '',
    this.needsAttention = false,
  }) : messages = messages ?? [];

  bool get hasPendingApproval =>
      messages.any((m) => m.kind == MessageKind.approval && m.approvalDecision == null);

  bool get hasUnansweredQuestion =>
      needsAttention ||
      hasPendingApproval ||
      messages.any((m) => m.kind == MessageKind.question && m.selectedOption == null);

  Map<String, dynamic> toJson({int maxMessages = 120}) {
    final slice = messages.length > maxMessages
        ? messages.sublist(messages.length - maxMessages)
        : messages;
    return {
      'local_id': localId,
      if (runtimeSessionId.isNotEmpty) 'runtime_session_id': runtimeSessionId,
      if (machineUid.isNotEmpty) 'machine_uid': machineUid,
      if (machineName.isNotEmpty) 'machine_name': machineName,
      'tool_id': toolId,
      if (projectName.isNotEmpty) 'project_name': projectName,
      'cwd': cwd,
      'title': title,
      if (updatedAt.isNotEmpty) 'updated_at': updatedAt,
      if (unreadCount > 0) 'unread_count': unreadCount,
      if (lastPreview.isNotEmpty) 'last_preview': lastPreview,
      if (needsAttention) 'needs_attention': true,
      if (slice.isNotEmpty) 'messages': slice.map((m) => m.toJson()).toList(),
    };
  }

  factory PocketSession.fromJson(Map<String, dynamic> j) {
    final rawMsgs = j['messages'];
    final parsedMsgs = <ChatEntry>[];
    if (rawMsgs is List) {
      for (final item in rawMsgs) {
        if (item is Map<String, dynamic>) {
          parsedMsgs.add(ChatEntry.fromJson(item));
        } else if (item is Map) {
          parsedMsgs.add(ChatEntry.fromJson(Map<String, dynamic>.from(item)));
        }
      }
    }
    return PocketSession(
      localId: (j['local_id'] ?? '').toString(),
      runtimeSessionId: (j['runtime_session_id'] ?? '').toString(),
      machineUid: (j['machine_uid'] ?? '').toString(),
      machineName: (j['machine_name'] ?? '').toString(),
      toolId: (j['tool_id'] ?? 'antigravity').toString(),
      projectName: (j['project_name'] ?? '').toString(),
      cwd: (j['cwd'] ?? '').toString(),
      title: (j['title'] ?? '').toString(),
      updatedAt: (j['updated_at'] ?? '').toString(),
      messages: parsedMsgs,
      running: false,
      loadingHistory: false,
      unreadCount: (j['unread_count'] as num?)?.toInt() ?? 0,
      lastPreview: (j['last_preview'] ?? '').toString(),
      needsAttention: j['needs_attention'] == true,
    );
  }
}

