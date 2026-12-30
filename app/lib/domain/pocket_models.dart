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

enum RelayConnStatus { online, connecting, reconnecting, offline }

class RelayConnectionState {
  final RelayConnStatus status;
  final int reconnectAttempt;
  final String detail;

  const RelayConnectionState({
    required this.status,
    this.reconnectAttempt = 0,
    this.detail = '',
  });

  bool get isOnline => status == RelayConnStatus.online;
  bool get isConnecting =>
      status == RelayConnStatus.connecting || status == RelayConnStatus.reconnecting;
  bool get isOffline => status == RelayConnStatus.offline;
}

/// Strips Markdown syntax (headings, emphasis, links, code fences, tables, lists,
/// blockquotes) so session list previews and notifications render as clean plain text.
String stripMarkdownForPreview(String raw) {
  if (raw.isEmpty) return '';
  var text = raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  // Remove hidden CommonMark reference comments such as `[//]: # (ap:artifact:...)`.
  text = text.replaceAll(RegExp(r'^[ \t]*\[//\]:[ \t]*#[ \t]*\([^\n]*\)[ \t]*$', multiLine: true), '');
  // Remove fenced code block markers (```lang / ~~~lang) while keeping inner text.
  text = text.replaceAll(RegExp(r'^[ \t]*(`{3,}|~{3,})[^\n]*$', multiLine: true), '');
  // Images ![alt](url) -> alt
  text = text.replaceAllMapped(RegExp(r'!\[([^\]]*)\]\([^)]*\)'), (m) => m.group(1) ?? '');
  // Links [label](url) -> label
  text = text.replaceAllMapped(RegExp(r'\[([^\]]+)\]\([^)]*\)'), (m) => m.group(1) ?? '');
  // Inline code `code` -> code
  text = text.replaceAllMapped(RegExp(r'`+([^`\n]+)`+'), (m) => m.group(1) ?? '');
  // Headings, blockquotes, horizontal rules, table divider rows
  text = text.replaceAll(RegExp(r'^[ \t]*#{1,6}[ \t]+', multiLine: true), '');
  text = text.replaceAll(RegExp(r'^[ \t]*>+[ \t]?', multiLine: true), '');
  text = text.replaceAll(RegExp(r'^[ \t]*([-*_])(\s*\1){2,}[ \t]*$', multiLine: true), '');
  text = text.replaceAll(RegExp(r'^[ \t]*\|?(\s*:?-{2,}:?\s*\|)+\s*:?-{2,}:?\s*\|?[ \t]*$', multiLine: true), '');
  // List markers (-, *, +, 1.) and task checkboxes ([ ] / [x])
  text = text.replaceAll(RegExp(r'^[ \t]*([-*+]|\d+\.)[ \t]+(\[[ xX]\][ \t]+)?', multiLine: true), '');
  // Bold / italic / strikethrough
  text = text.replaceAllMapped(RegExp(r'(\*\*|__)(.+?)\1'), (m) => m.group(2) ?? '');
  text = text.replaceAllMapped(RegExp(r'~~(.+?)~~'), (m) => m.group(1) ?? '');
  text = text.replaceAllMapped(RegExp(r'(?<!\*)\*([^*\n]+)\*(?!\*)'), (m) => m.group(1) ?? '');
  text = text.replaceAllMapped(RegExp(r'(?<!\w)_([^_\n]+)_(?!\w)'), (m) => m.group(1) ?? '');
  // Remaining table pipes and stray markdown markers
  text = text.replaceAll('|', ' ');
  text = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  return text;
}

class PairedMachine {
  final String nodeUid;
  String hostName;
  String remark;
  String conversationId;
  bool online;
  String os;
  String connectorVersion;
  String connectorCommit;
  String latestCommit;
  bool updateAvailable;
  bool updating;
  String updateStatus;
  bool unauthorized;
  String metaSig;
  String toolsSig;
  String projectsSig;
  String sessionsSig;
  int lastCustomSeq;

  PairedMachine({
    required this.nodeUid,
    required this.hostName,
    this.remark = '',
    this.conversationId = '',
    this.online = false,
    this.os = '',
    this.connectorVersion = '',
    this.connectorCommit = '',
    this.latestCommit = '',
    this.updateAvailable = false,
    this.updating = false,
    this.updateStatus = '',
    this.unauthorized = false,
    this.metaSig = '',
    this.toolsSig = '',
    this.projectsSig = '',
    this.sessionsSig = '',
    this.lastCustomSeq = 0,
  });

  String get displayName =>
      remark.trim().isNotEmpty ? remark.trim() : hostName;

  Map<String, dynamic> toJson() => {
        'node_uid': nodeUid,
        'host_name': hostName,
        if (remark.trim().isNotEmpty) 'remark': remark.trim(),
        if (conversationId.isNotEmpty) 'conversation_id': conversationId,
        if (unauthorized) 'unauthorized': true,
        if (metaSig.isNotEmpty) 'meta_sig': metaSig,
        if (toolsSig.isNotEmpty) 'tools_sig': toolsSig,
        if (projectsSig.isNotEmpty) 'projects_sig': projectsSig,
        if (sessionsSig.isNotEmpty) 'sessions_sig': sessionsSig,
        if (lastCustomSeq > 0) 'last_custom_seq': lastCustomSeq,
      };

  factory PairedMachine.fromJson(Map<String, dynamic> j) => PairedMachine(
        nodeUid: (j['node_uid'] ?? '').toString(),
        hostName: (j['host_name'] ?? j['node_uid'] ?? 'Mac').toString(),
        remark: (j['remark'] ?? '').toString().trim(),
        conversationId: (j['conversation_id'] ?? '').toString(),
        unauthorized: j['unauthorized'] == true,
        metaSig: (j['meta_sig'] ?? '').toString(),
        toolsSig: (j['tools_sig'] ?? '').toString(),
        projectsSig: (j['projects_sig'] ?? '').toString(),
        sessionsSig: (j['sessions_sig'] ?? '').toString(),
        lastCustomSeq: (j['last_custom_seq'] is num)
            ? (j['last_custom_seq'] as num).toInt()
            : int.tryParse((j['last_custom_seq'] ?? '').toString()) ?? 0,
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
  final List<String> models;
  final String defaultModel;
  final List<String> permissionModes;
  final String defaultPermissionMode;
  final bool supportsSessionConfig;
  final bool supportsModelSwitchInSession;

  ToolBadge({
    required this.id,
    required this.name,
    required this.state,
    this.appRunning = false,
    required this.mode,
    required this.sessionCount,
    required this.detail,
    required this.fixHint,
    this.models = const [],
    this.defaultModel = '',
    this.permissionModes = const [],
    this.defaultPermissionMode = '',
    this.supportsSessionConfig = false,
    this.supportsModelSwitchInSession = false,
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
        if (models.isNotEmpty) 'models': models,
        if (defaultModel.isNotEmpty) 'default_model': defaultModel,
        if (permissionModes.isNotEmpty) 'permission_modes': permissionModes,
        if (defaultPermissionMode.isNotEmpty) 'default_permission_mode': defaultPermissionMode,
        if (supportsSessionConfig) 'supports_session_config': true,
        if (supportsModelSwitchInSession) 'supports_model_switch_in_session': true,
      };

  factory ToolBadge.fromJson(Map<String, dynamic> j) {
    final state = (j['state'] ?? '').toString();
    final rawRunning = j['app_running'];
    final rawModels = j['models'];
    final rawPerms = j['permission_modes'];
    return ToolBadge(
      id: (j['id'] ?? '').toString(),
      name: (j['name'] ?? '').toString(),
      state: state,
      appRunning: rawRunning is bool ? rawRunning : (state == 'ready'),
      mode: (j['mode'] ?? '').toString(),
      sessionCount: (j['session_count'] as num?)?.toInt() ?? 0,
      detail: (j['detail'] ?? '').toString(),
      fixHint: (j['fix_hint'] ?? '').toString(),
      models: rawModels is List ? rawModels.map((e) => e.toString()).where((e) => e.isNotEmpty).toList() : const [],
      defaultModel: (j['default_model'] ?? '').toString(),
      permissionModes: rawPerms is List ? rawPerms.map((e) => e.toString()).where((e) => e.isNotEmpty).toList() : const [],
      defaultPermissionMode: (j['default_permission_mode'] ?? '').toString(),
      supportsSessionConfig: j['supports_session_config'] == true,
      supportsModelSwitchInSession: j['supports_model_switch_in_session'] == true,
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
  final bool ok;
  final String error;

  RemoteDirListing({
    required this.os,
    required this.sep,
    required this.home,
    required this.path,
    required this.parent,
    required this.dirs,
    this.ok = true,
    this.error = '',
  });
}

class RemoteFileContent {
  final bool ok;
  final String path;
  final String name;
  final int sizeBytes;
  final bool truncated;
  final bool isBinary;
  final String mime;
  final String contentBase64;
  final bool previewCompressed;
  final String content;
  final String error;

  const RemoteFileContent({
    required this.ok,
    required this.path,
    required this.name,
    this.sizeBytes = 0,
    this.truncated = false,
    this.isBinary = false,
    this.mime = '',
    this.contentBase64 = '',
    this.previewCompressed = false,
    this.content = '',
    this.error = '',
  });

  bool get isImage => mime.startsWith('image/') && contentBase64.isNotEmpty;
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

class ProjectFilterGroup {
  static const String allKey = 'all';
  static const String unassignedKey = '__unassigned__';

  final String key;
  final String name;
  final String path;
  final String machineUid;
  final String machineName;
  final int sessionCount;
  final int needCount;
  final int runningCount;
  final bool isUnassigned;

  const ProjectFilterGroup({
    required this.key,
    required this.name,
    required this.path,
    this.machineUid = '',
    this.machineName = '',
    required this.sessionCount,
    required this.needCount,
    required this.runningCount,
    this.isUnassigned = false,
  });

  String displaySubtitle({bool showMachine = false}) {
    final short = shortPath(path);
    if (showMachine && machineName.isNotEmpty) {
      return short.isNotEmpty ? '$machineName · $short' : machineName;
    }
    return short;
  }

  static String normalizePath(String raw) {
    var s = raw.trim();
    if (s.isEmpty || s == 'outside-of-project') return '';
    while (s.length > 1 && (s.endsWith('/') || s.endsWith(r'\'))) {
      s = s.substring(0, s.length - 1);
    }
    return s;
  }

  static String shortPath(String raw) {
    final normalized = normalizePath(raw);
    if (normalized.isEmpty) return '';
    final macMatch = RegExp(r'^/Users/[^/]+').firstMatch(normalized);
    if (macMatch != null) {
      return '~${normalized.substring(macMatch.end)}';
    }
    final linuxMatch = RegExp(r'^/home/[^/]+').firstMatch(normalized);
    if (linuxMatch != null) {
      return '~${normalized.substring(linuxMatch.end)}';
    }
    return normalized;
  }
}

enum PairState { idle, connecting, timeout, failed }

enum MessageKind { user, assistant, status, cli, error, question, approval, diff }

class QuestionAnswerSubmission {
  final String answer;
  final List<String> selectedOptions;

  const QuestionAnswerSubmission({
    required this.answer,
    required this.selectedOptions,
  });
}

String formatQuestionGroupReply(
  List<ChatEntry> entries,
  List<QuestionAnswerSubmission> answers,
) {
  if (entries.isEmpty || answers.isEmpty) return '';
  if (entries.length == 1) {
    return answers.first.answer.trim();
  }
  final lines = <String>[];
  final count = entries.length < answers.length ? entries.length : answers.length;
  for (int i = 0; i < count; i++) {
    final q = entries[i].text.replaceAll(RegExp(r'\s+'), ' ').trim();
    final a = answers[i].answer.trim();
    if (q.isNotEmpty) {
      lines.add('${i + 1}. $q：$a');
    } else {
      lines.add('${i + 1}. $a');
    }
  }
  return lines.join('\n');
}

class RecallMessageResult {
  final bool recalled;
  final bool cancelRequested;
  final bool cancelSendFailed;

  const RecallMessageResult({
    this.recalled = false,
    this.cancelRequested = false,
    this.cancelSendFailed = false,
  });
}

class ChatEntry {
  final MessageKind kind;
  String text;
  bool streaming;
  int? streamSeq;
  final List<String> options;
  final bool canReplyRemotely;
  final bool isMultiSelect;
  final bool allowCustom;
  String questionGroupId;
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
  List<ChatAttachment> attachments;
  String recalledOriginalText;
  List<ChatAttachment> recalledOriginalAttachments;

  ChatEntry({
    required this.kind,
    required this.text,
    this.streaming = false,
    this.streamSeq,
    this.options = const [],
    this.canReplyRemotely = true,
    this.isMultiSelect = false,
    this.allowCustom = true,
    this.questionGroupId = '',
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
    List<ChatAttachment>? attachments,
    this.recalledOriginalText = '',
    List<ChatAttachment>? recalledOriginalAttachments,
    DateTime? at,
  })  : selectedOptions = selectedOptions ?? const [],
        attachments = attachments ?? const [],
        recalledOriginalAttachments = recalledOriginalAttachments ?? const [],
        at = at ?? DateTime.now();

  /// 仅对用户自己撤回且保留了原文或原附件的消息允许「重新编辑」。
  bool get canReEditRecalled =>
      recalled &&
      kind == MessageKind.user &&
      (recalledOriginalText.trim().isNotEmpty ||
          recalledOriginalAttachments.isNotEmpty);

  static List<ChatAttachment> _parseAttachmentList(dynamic raw) {
    if (raw is! List) return const <ChatAttachment>[];
    final out = <ChatAttachment>[];
    for (final item in raw) {
      if (item is Map<String, dynamic>) {
        out.add(ChatAttachment.fromJson(item));
      } else if (item is Map) {
        out.add(ChatAttachment.fromJson(Map<String, dynamic>.from(item)));
      }
    }
    return out;
  }

  Map<String, dynamic> toJson() => {
        'kind': kind.name,
        'text': text,
        if (options.isNotEmpty) 'options': options,
        if (!canReplyRemotely) 'can_reply_remotely': false,
        if (isMultiSelect) 'is_multi_select': true,
        if (!allowCustom) 'allow_custom': false,
        if (questionGroupId.isNotEmpty) 'question_group_id': questionGroupId,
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
        if (attachments.isNotEmpty)
          'attachments': attachments.map((a) => a.toJson()).toList(),
        if (recalledOriginalText.isNotEmpty)
          'recalled_original_text': recalledOriginalText,
        if (recalledOriginalAttachments.isNotEmpty)
          'recalled_original_attachments':
              recalledOriginalAttachments.map((a) => a.toJson()).toList(),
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
    final parsedAttachments = _parseAttachmentList(j['attachments']);
    final parsedRecalledAttachments =
        _parseAttachmentList(j['recalled_original_attachments']);
    final atMs = (j['at_ms'] as num?)?.toInt();
    return ChatEntry(
      kind: kind,
      text: (j['text'] ?? '').toString(),
      streaming: false,
      options: opts,
      canReplyRemotely: j['can_reply_remotely'] != false,
      isMultiSelect: j['is_multi_select'] == true,
      allowCustom: j['allow_custom'] != false,
      questionGroupId: (j['question_group_id'] ?? '').toString(),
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
      attachments: parsedAttachments,
      recalledOriginalText: (j['recalled_original_text'] ?? '').toString(),
      recalledOriginalAttachments: parsedRecalledAttachments,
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
  int updatedAtMs;
  final List<ChatEntry> messages;
  bool running;
  bool loadingHistory;
  int unreadCount;
  String lastPreview;
  bool needsAttention;
  String model;
  String permissionMode;
  String draftText;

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
    this.updatedAtMs = 0,
    List<ChatEntry>? messages,
    this.running = false,
    this.loadingHistory = false,
    this.unreadCount = 0,
    this.lastPreview = '',
    this.needsAttention = false,
    this.model = '',
    this.permissionMode = '',
    this.draftText = '',
  }) : messages = messages ?? [];

  bool get hasPendingApproval =>
      messages.any((m) => m.kind == MessageKind.approval && m.approvalDecision == null);

  bool get hasUnansweredQuestion =>
      needsAttention ||
      hasPendingApproval ||
      messages.any((m) => m.kind == MessageKind.question && m.selectedOption == null);

  String get normalizedProjectPath => ProjectFilterGroup.normalizePath(cwd);

  String get effectiveProjectName {
    final rawName = projectName.trim();
    if (rawName.isNotEmpty &&
        rawName != toolId &&
        rawName != '未归属项目' &&
        rawName != 'outside-of-project') {
      return rawName;
    }
    final normPath = normalizedProjectPath;
    if (normPath.isNotEmpty) {
      final segments = normPath.split(RegExp(r'[/\\]')).where((e) => e.isNotEmpty);
      if (segments.isNotEmpty) {
        final last = segments.last;
        if (last != toolId) return last;
      }
    }
    return '';
  }

  String get projectGroupKey {
    final normPath = normalizedProjectPath;
    final String baseKey;
    if (normPath.isNotEmpty) {
      baseKey = normPath;
    } else {
      final name = effectiveProjectName;
      if (name.isEmpty) return ProjectFilterGroup.unassignedKey;
      baseKey = 'name:$name';
    }
    final uid = machineUid.trim();
    return uid.isEmpty ? baseKey : '$uid::$baseKey';
  }

  bool get hasProject => projectGroupKey != ProjectFilterGroup.unassignedKey;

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
      if (updatedAtMs > 0) 'updated_at_ms': updatedAtMs,
      if (unreadCount > 0) 'unread_count': unreadCount,
      if (lastPreview.isNotEmpty) 'last_preview': lastPreview,
      if (needsAttention) 'needs_attention': true,
      if (model.isNotEmpty) 'model': model,
      if (permissionMode.isNotEmpty) 'permission_mode': permissionMode,
      if (draftText.isNotEmpty) 'draft_text': draftText,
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
      updatedAtMs: (j['updated_at_ms'] as num?)?.toInt() ?? 0,
      messages: parsedMsgs,
      running: false,
      loadingHistory: false,
      unreadCount: (j['unread_count'] as num?)?.toInt() ?? 0,
      lastPreview: (j['last_preview'] ?? '').toString(),
      needsAttention: j['needs_attention'] == true,
      model: (j['model'] ?? '').toString(),
      permissionMode: (j['permission_mode'] ?? '').toString(),
      draftText: (j['draft_text'] ?? '').toString(),
    );
  }
}

