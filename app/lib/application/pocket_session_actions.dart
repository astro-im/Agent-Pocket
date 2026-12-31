part of '../src/pocket_controller.dart';

extension PocketSessionActionsExtension on PocketController {
  String _targetNodeUidFor(PocketSession? sess) {
    final uid = sess?.machineUid.trim() ?? '';
    return uid.isNotEmpty ? uid : (pairedNodeUid ?? '');
  }

  Future<void> _requestSessionHistory(
    PocketSession sess, {
    required bool showLoading,
    bool coalesce = false,
  }) async {
    final targetNodeUid = _targetNodeUidFor(sess);
    if (!relayReady || targetNodeUid.isEmpty || sess.runtimeSessionId.isEmpty) return;

    if (coalesce && !showLoading) {
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final lastMs = _lastHistorySendMs[sess.localId] ?? 0;
      const minGapMs = 1200;
      if (lastMs > 0 && nowMs - lastMs < minGapMs) {
        if (!_historyDebounceTimers.containsKey(sess.localId)) {
          final waitMs = minGapMs - (nowMs - lastMs);
          _historyDebounceTimers[sess.localId] = Timer(
            Duration(milliseconds: waitMs < 250 ? 250 : waitMs),
            () {
              _historyDebounceTimers.remove(sess.localId);
              unawaited(_sendSessionHistoryRequest(
                sess,
                showLoading: false,
                recordCoalesceTimestamp: true,
              ));
            },
          );
        }
        return;
      }
      _historyDebounceTimers.remove(sess.localId)?.cancel();
      await _sendSessionHistoryRequest(
        sess,
        showLoading: false,
        recordCoalesceTimestamp: true,
      );
      return;
    }

    _historyDebounceTimers.remove(sess.localId)?.cancel();
    await _sendSessionHistoryRequest(
      sess,
      showLoading: showLoading,
      recordCoalesceTimestamp: false,
    );
  }

  Future<void> _sendSessionHistoryRequest(
    PocketSession sess, {
    required bool showLoading,
    required bool recordCoalesceTimestamp,
  }) async {
    final targetNodeUid = _targetNodeUidFor(sess);
    if (!relayReady || targetNodeUid.isEmpty || sess.runtimeSessionId.isEmpty) return;
    _historyTimers.remove(sess.localId)?.cancel();
    if (showLoading) {
      sess.loadingHistory = true;
      _emitChange();
      _historyTimers[sess.localId] = Timer(const Duration(seconds: 12), () {
        _historyTimers.remove(sess.localId);
        if (!sess.loadingHistory) return;
        sess.loadingHistory = false;
        if (relayReady && isPaired) {
          statusBanner = '电脑暂未响应历史消息，请确认电脑端连接器已在线';
        }
        _emitChange();
      });
    }
    try {
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      if (recordCoalesceTimestamp) {
        _lastHistorySendMs[sess.localId] = nowMs;
      }
      _historyReqSentAtMs[sess.localId] = nowMs;
      _traceLog(
        'sync',
        'send session.read to=$targetNodeUid tool=${sess.toolId} '
        'sid=${sess.runtimeSessionId}',
      );
      await _sdk.sendCustom(
        toUid: targetNodeUid,
        envelope: {
          'v': 1,
          'kind': 'session.read',
          'id': 'read_$nowMs',
          'session_id': sess.localId,
          'tool': sess.toolId,
          'runtime_session_id': sess.runtimeSessionId,
        },
        needPersist: false,
      );
    } catch (_) {
      _historyTimers.remove(sess.localId)?.cancel();
      if (sess.loadingHistory) {
        sess.loadingHistory = false;
        _emitChange();
      }
    }
  }

  Future<void> openSession(
    PocketSession sess, {
    bool forceRefresh = false,
    bool fromApprovalNotice = false,
  }) async {
    activeSession = sess;
    sess.unreadCount = 0;
    if (fromApprovalNotice) {
      if (!sess.hasPendingApproval) {
        _approvalSync.queueHint(sess.localId, '该授权已自动处理');
      } else {
        _approvalSync.openedFromApprovalNoticeSessions.add(sess.localId);
      }
    }
    _emitChange();
    _scheduleSaveWorkspaceCache();
    final hasLocalStreaming = sess.messages.any((m) => m.streaming);
    if (relayReady &&
        sess.runtimeSessionId.isNotEmpty &&
        isPaired &&
        (forceRefresh || !hasLocalStreaming)) {
      await _requestSessionHistory(sess, showLoading: forceRefresh || sess.messages.isEmpty);
    }
  }

  PocketSession? _findSessionExact(
    Map<String, dynamic> payload, {
    String? senderUid,
  }) {
    final sid = (payload['session_id'] ?? '').toString();
    final rsid = (payload['runtime_session_id'] ?? '').toString();
    final sender = senderUid?.trim() ?? '';
    bool matchesSender(PocketSession s) =>
        sender.isEmpty || s.machineUid.isEmpty || s.machineUid == sender;

    if (sid.isNotEmpty) {
      for (final s in sessions) {
        if (s.localId == sid && matchesSender(s)) return s;
      }
    }
    if (rsid.isNotEmpty) {
      for (final s in sessions) {
        if (s.runtimeSessionId == rsid && matchesSender(s)) return s;
      }
    }
    return null;
  }

  PocketSession? _findSession(
    Map<String, dynamic> payload, {
    String? senderUid,
  }) {
    final exact = _findSessionExact(payload, senderUid: senderUid);
    if (exact != null) return exact;
    final active = activeSession;
    if (active == null) return null;
    final sender = senderUid?.trim() ?? '';
    if (sender.isNotEmpty && active.machineUid.isNotEmpty && active.machineUid != sender) {
      return null;
    }
    return active;
  }

  Future<PocketSession?> createSession({
    required String toolId,
    required String cwd,
    required String prompt,
    String projectId = '',
    String? machineUid,
    String model = '',
    String permissionMode = '',
    List<OutgoingAttachment> attachments = const [],
  }) async {
    final targetNodeUid = (machineUid != null && machineUid.isNotEmpty) ? machineUid : pairedNodeUid;
    if (targetNodeUid == null || targetNodeUid.isEmpty) return null;
    if (targetNodeUid != pairedNodeUid) {
      await selectMachine(targetNodeUid);
    }
    final cleanPrompt = prompt.trim();
    final projName = cwd.isNotEmpty
        ? cwd.split(RegExp(r'[/\\]')).where((e) => e.isNotEmpty).last
        : toolId;
    final hostLabel = machines
        .where((m) => m.nodeUid == targetNodeUid)
        .map((m) => m.displayName)
        .firstOrNull ?? (pairedHostName ?? targetNodeUid);
    final fallbackTitle = attachments.isNotEmpty
        ? (attachments.length == 1 ? '[图片]' : '[${attachments.length} 张图片]')
        : projName;
    final sessionTitle = cleanPrompt.isNotEmpty
        ? (cleanPrompt.length > 24 ? '${cleanPrompt.substring(0, 24)}...' : cleanPrompt)
        : fallbackTitle;

    if (attachments.isNotEmpty) {
      final sess = PocketSession(
        localId: 's_${DateTime.now().millisecondsSinceEpoch}',
        machineUid: targetNodeUid,
        machineName: hostLabel,
        toolId: toolId,
        projectName: projName,
        cwd: cwd,
        title: sessionTitle,
        updatedAt: '刚刚',
        updatedAtMs: DateTime.now().millisecondsSinceEpoch,
        messages: [],
        running: true,
        model: model,
        permissionMode: permissionMode,
      );
      sessions.insert(0, sess);
      activeSession = sess;
      _scheduleSaveWorkspaceCache(immediate: true);
      _emitChange();
      final res = await sendInActiveSessionWithMedia(
        text: cleanPrompt,
        attachments: attachments,
        projectId: projectId,
      );
      if (!res.ok && !res.entryAdded) {
        sess.running = false;
        sess.messages.add(ChatEntry(
          kind: MessageKind.error,
          text: res.errorMessage.isNotEmpty ? res.errorMessage : '图片上传失败，请重新发送',
        ));
        _scheduleSaveWorkspaceCache(immediate: true);
        _emitChange();
      }
      return sess;
    }

    final envId = 'create_${DateTime.now().millisecondsSinceEpoch}';
    final entry = ChatEntry(
      kind: MessageKind.user,
      text: cleanPrompt,
      clientNonce: envId,
      status: 1,
    );
    final sess = PocketSession(
      localId: 's_${DateTime.now().millisecondsSinceEpoch}',
      machineUid: targetNodeUid,
      machineName: hostLabel,
      toolId: toolId,
      projectName: projName,
      cwd: cwd,
      title: sessionTitle,
      updatedAt: '刚刚',
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
      messages: [entry],
      running: true,
      model: model,
      permissionMode: permissionMode,
    );
    sessions.insert(0, sess);
    activeSession = sess;
    _scheduleSaveWorkspaceCache(immediate: true);
    _emitChange();

    try {
      await _sdk.sendCustom(
        toUid: targetNodeUid,
        envelope: {
          'v': 1,
          'kind': 'session.create',
          'id': envId,
          'session_id': sess.localId,
          'tool': toolId,
          'project_id': projectId,
          'cwd': cwd,
          'prompt': cleanPrompt,
          if (model.isNotEmpty) 'model': model,
          if (permissionMode.isNotEmpty) 'permission_mode': permissionMode,
        },
      );
      if (entry.status == 1) {
        entry.status = 2;
        _armDeliveryAckTimer(sess, entry);
      }
    } catch (_) {
      _cancelDeliveryAckTimer(entry.clientNonce);
      entry.status = 3;
      sess.running = false;
    }
    _scheduleSaveWorkspaceCache(immediate: true);
    _emitChange();
    return sess;
  }

  Future<void> updateSessionConfig(
    PocketSession sess, {
    String? model,
    String? permissionMode,
  }) async {
    final nextModel = model?.trim();
    final nextPerm = permissionMode?.trim();
    if (nextModel != null && nextModel.isNotEmpty) {
      sess.model = nextModel;
    }
    if (nextPerm != null && nextPerm.isNotEmpty) {
      sess.permissionMode = nextPerm;
    }
    _scheduleSaveWorkspaceCache(immediate: true);
    _emitChange();

    final targetNodeUid = sess.machineUid.isNotEmpty ? sess.machineUid : pairedNodeUid;
    if (targetNodeUid == null || targetNodeUid.isEmpty || sess.runtimeSessionId.isEmpty) {
      return;
    }
    try {
      await _sdk.sendCustom(
        toUid: targetNodeUid,
        envelope: {
          'v': 1,
          'kind': 'session.config',
          'id': 'cfg_${DateTime.now().millisecondsSinceEpoch}',
          'session_id': sess.localId,
          'tool': sess.toolId,
          'runtime_session_id': sess.runtimeSessionId,
          if (sess.model.isNotEmpty) 'model': sess.model,
          if (sess.permissionMode.isNotEmpty) 'permission_mode': sess.permissionMode,
        },
      );
    } catch (_) {
      // Persisted locally; will also be sent on next task.submit.
    }
  }

  Future<void> replyToQuestion(
    ChatEntry entry,
    String answer, {
    List<String>? selectedOptions,
  }) async {
    final sess = activeSession;
    final cleanAnswer = answer.trim();
    if (!isPaired ||
        sess == null ||
        !entry.canReplyRemotely ||
        entry.selectedOption != null ||
        cleanAnswer.isEmpty) {
      return;
    }
    entry.selectedOption = cleanAnswer;
    if (selectedOptions != null && selectedOptions.isNotEmpty) {
      entry.selectedOptions = List<String>.from(selectedOptions);
    } else {
      entry.selectedOptions = [cleanAnswer];
    }
    final stillPending = sess.messages.any(
      (m) =>
          (m.kind == MessageKind.question && m.selectedOption == null) ||
          (m.kind == MessageKind.approval && m.approvalDecision == null),
    );
    sess.needsAttention = stillPending;
    _scheduleSaveWorkspaceCache(immediate: true);
    _emitChange();
    await sendInActiveSession(cleanAnswer);
  }

  Future<void> replyToQuestionGroup(
    List<ChatEntry> entries,
    List<QuestionAnswerSubmission> answers,
  ) async {
    final sess = activeSession;
    if (!isPaired || sess == null || entries.isEmpty || entries.length != answers.length) {
      return;
    }
    if (entries.length == 1) {
      await replyToQuestion(
        entries.first,
        answers.first.answer,
        selectedOptions: answers.first.selectedOptions,
      );
      return;
    }

    final normalized = <QuestionAnswerSubmission>[];
    for (int i = 0; i < entries.length; i++) {
      final entry = entries[i];
      final cleanAnswer = answers[i].answer.trim();
      if (!entry.canReplyRemotely || entry.selectedOption != null || cleanAnswer.isEmpty) {
        return;
      }
      final opts = answers[i].selectedOptions.isNotEmpty
          ? List<String>.from(answers[i].selectedOptions)
          : <String>[cleanAnswer];
      normalized.add(QuestionAnswerSubmission(answer: cleanAnswer, selectedOptions: opts));
    }

    final existingGroupId = entries
        .map((e) => e.questionGroupId.trim())
        .firstWhere((id) => id.isNotEmpty, orElse: () => '');
    final groupId = existingGroupId.isNotEmpty
        ? existingGroupId
        : 'qg_${DateTime.now().microsecondsSinceEpoch}_${entries.length}';

    for (int i = 0; i < entries.length; i++) {
      entries[i].questionGroupId = groupId;
      entries[i].selectedOption = normalized[i].answer;
      entries[i].selectedOptions = normalized[i].selectedOptions;
    }

    final stillPending = sess.messages.any(
      (m) =>
          (m.kind == MessageKind.question && m.selectedOption == null) ||
          (m.kind == MessageKind.approval && m.approvalDecision == null),
    );
    sess.needsAttention = stillPending;
    _scheduleSaveWorkspaceCache(immediate: true);
    _emitChange();

    final combinedReply = formatQuestionGroupReply(entries, normalized);
    if (combinedReply.isNotEmpty) {
      await sendInActiveSession(combinedReply);
    }
  }

  Future<void> submitApprovalDecision(
    ChatEntry entry,
    String decision, {
    String reason = '',
  }) async {
    final sess = activeSession;
    if (!isPaired ||
        sess == null ||
        !entry.canReplyRemotely ||
        entry.approvalDecision != null) {
      return;
    }
    if (entry.approvalId.isEmpty) return;
    entry.approvalDecision = decision;
    final stillPending = sess.messages.any(
      (m) =>
          (m.kind == MessageKind.question && m.selectedOption == null) ||
          (m.kind == MessageKind.approval && m.approvalDecision == null),
    );
    sess.needsAttention = stillPending;
    if (decision == 'allow_once' ||
        decision == 'allow_command' ||
        decision == 'allow_session' ||
        decision == 'skip' ||
        (decision == 'deny' && reason.trim().isNotEmpty)) {
      sess.running = true;
    } else if (decision == 'abort') {
      sess.running = false;
    }
    _scheduleSaveWorkspaceCache(immediate: true);
    _emitChange();

    final targetNodeUid = _targetNodeUidFor(sess);
    if (targetNodeUid.isEmpty) return;

    final envId = 'apr_dec_${DateTime.now().millisecondsSinceEpoch}';
    try {
      await _sdk.sendCustom(
        toUid: targetNodeUid,
        envelope: {
          'v': 1,
          'kind': 'approval.decision',
          'id': envId,
          'session_id': sess.localId,
          'tool': sess.toolId,
          'runtime_session_id': sess.runtimeSessionId,
          'approval_id': entry.approvalId,
          'decision': decision,
          if (reason.trim().isNotEmpty) 'reason': reason.trim(),
        },
      );
    } catch (e) {
      entry.approvalDecision = null;
      sess.needsAttention = true;
      sess.running = false;
      _scheduleSaveWorkspaceCache(immediate: true);
      sess.messages.add(ChatEntry(
        kind: MessageKind.error,
        text: '发送审批决定失败（可重新操作）: $e',
      ));
      _emitChange();
    }
  }

  Future<void> sendInActiveSession(String text) async {
    final sess = activeSession;
    final targetNodeUid = _targetNodeUidFor(sess);
    if (targetNodeUid.isEmpty || sess == null || text.trim().isEmpty) return;
    final clean = text.trim();

    final envId = '${clean.startsWith('/run ') ? 'cli' : (sess.runtimeSessionId.isEmpty ? 'create' : 'submit')}_${DateTime.now().millisecondsSinceEpoch}';
    if (clean.startsWith('/run ')) {
      final cmd = clean.substring(5).trim();
      final entry = ChatEntry(
        kind: MessageKind.cli,
        text: '\$ $cmd',
        clientNonce: envId,
        status: 1,
      );
      sess.messages.add(entry);
      sess.running = true;
      _scheduleSaveWorkspaceCache(immediate: true);
      _emitChange();
      try {
        await _sdk.sendCustom(
          toUid: targetNodeUid,
          envelope: {
            'v': 1,
            'kind': 'cli.exec',
            'id': envId,
            'session_id': sess.localId,
            'cwd': sess.cwd,
            'cmd': cmd,
          },
        );
        if (entry.status == 1) {
          entry.status = 2;
          _armDeliveryAckTimer(sess, entry);
        }
      } catch (_) {
        _cancelDeliveryAckTimer(entry.clientNonce);
        entry.status = 3;
        sess.running = false;
      }
      _scheduleSaveWorkspaceCache(immediate: true);
      _emitChange();
      return;
    }

    final entry = ChatEntry(
      kind: MessageKind.user,
      text: clean,
      clientNonce: envId,
      status: 1,
    );
    sess.messages.add(entry);
    sess.running = true;
    _scheduleSaveWorkspaceCache(immediate: true);
    _emitChange();

    try {
      if (sess.runtimeSessionId.isEmpty) {
        await _sdk.sendCustom(
          toUid: targetNodeUid,
          envelope: {
            'v': 1,
            'kind': 'session.create',
            'id': envId,
            'session_id': sess.localId,
            'tool': sess.toolId,
            'cwd': sess.cwd,
            'prompt': clean,
            if (sess.model.isNotEmpty) 'model': sess.model,
            if (sess.permissionMode.isNotEmpty) 'permission_mode': sess.permissionMode,
          },
        );
      } else {
        await _sdk.sendCustom(
          toUid: targetNodeUid,
          envelope: {
            'v': 1,
            'kind': 'task.submit',
            'id': envId,
            'session_id': sess.localId,
            'tool': sess.toolId,
            'runtime_session_id': sess.runtimeSessionId,
            'cwd': sess.cwd,
            'prompt': clean,
            if (sess.model.isNotEmpty) 'model': sess.model,
            if (sess.permissionMode.isNotEmpty) 'permission_mode': sess.permissionMode,
          },
        );
      }
      if (entry.status == 1) {
        entry.status = 2;
        _armDeliveryAckTimer(sess, entry);
      }
    } catch (_) {
      _cancelDeliveryAckTimer(entry.clientNonce);
      entry.status = 3;
      sess.running = false;
    }
    _scheduleSaveWorkspaceCache(immediate: true);
    _emitChange();
  }

  /// Cancels an in-flight outgoing message via `im_sdk_message_cancel_send`.
  void cancelSendingMessage(PocketSession sess, ChatEntry entry) {
    if (entry.status != 0 && entry.status != 1) return;
    _cancelDeliveryAckTimer(entry.clientNonce);
    if (entry.clientNonce.isNotEmpty) {
      _sdk.cancelSend(entry.clientNonce);
    }
    entry.status = 4; // cancelled
    sess.running = false;
    _scheduleSaveWorkspaceCache(immediate: true);
    _emitChange();
  }

  /// Resends a failed/cancelled outgoing message using IM SDK `resend` (or fallback re-send).
  Future<void> resendFailedMessage(PocketSession sess, ChatEntry entry) async {
    if (!isPaired || (entry.status != 3 && entry.status != 4)) return;
    _cancelDeliveryAckTimer(entry.clientNonce);
    entry.status = 1;
    sess.running = true;
    _emitChange();
    final targetId = entry.messageId.isNotEmpty ? entry.messageId : entry.clientNonce;
    try {
      if (targetId.isNotEmpty) {
        await _sdk.resendMessage(targetId);
        entry.status = 2;
        _armDeliveryAckTimer(sess, entry);
        _scheduleSaveWorkspaceCache(immediate: true);
        _emitChange();
        return;
      }
    } catch (_) {
      // Fallback: re-submit envelope via sendCustom if local outbox row wasn't indexed by id.
    }
    try {
      final envId = entry.clientNonce.isNotEmpty
          ? entry.clientNonce
          : 'resend_${DateTime.now().millisecondsSinceEpoch}';
      entry.clientNonce = envId;
      final targetNodeUid = _targetNodeUidFor(sess);
      if (targetNodeUid.isEmpty) {
        entry.status = 3;
        sess.running = false;
        _scheduleSaveWorkspaceCache(immediate: true);
        _emitChange();
        return;
      }
      await _sdk.sendCustom(
        toUid: targetNodeUid,
        envelope: {
          'v': 1,
          'kind': sess.runtimeSessionId.isEmpty ? 'session.create' : 'task.submit',
          'id': envId,
          'session_id': sess.localId,
          'tool': sess.toolId,
          if (sess.runtimeSessionId.isNotEmpty) 'runtime_session_id': sess.runtimeSessionId,
          'cwd': sess.cwd,
          'prompt': entry.text,
          if (sess.model.isNotEmpty) 'model': sess.model,
          if (sess.permissionMode.isNotEmpty) 'permission_mode': sess.permissionMode,
          if (entry.attachments.isNotEmpty)
            'attachments': entry.attachments.map((a) => a.toWireJson()).toList(),
        },
      );
      entry.status = 2;
      _armDeliveryAckTimer(sess, entry);
    } catch (_) {
      _cancelDeliveryAckTimer(entry.clientNonce);
      entry.status = 3;
      sess.running = false;
    }
    _scheduleSaveWorkspaceCache(immediate: true);
    _emitChange();
  }

  bool _isLatestActiveUserMessage(PocketSession sess, ChatEntry entry) {
    if (entry.kind != MessageKind.user) return false;
    for (int i = sess.messages.length - 1; i >= 0; --i) {
      final m = sess.messages[i];
      if (m.kind != MessageKind.user || m.recalled) continue;
      return identical(m, entry);
    }
    return false;
  }

  /// Recalls a message via IM SDK `im_sdk_message_recall`.
  /// Preserves original user text/attachments for one-tap re-edit, and if the
  /// recalled message triggered the currently running turn, best-effort sends
  /// `task.cancel` to the computer without falsely marking the task stopped.
  Future<RecallMessageResult> recallChatMessage(
    PocketSession sess,
    ChatEntry entry,
  ) async {
    if (entry.recalled) return const RecallMessageResult();

    final shouldCancelTask =
        sess.running && _isLatestActiveUserMessage(sess, entry);
    final recalledNonce = entry.clientNonce;

    if (entry.kind == MessageKind.user) {
      entry.recalledOriginalText = entry.text;
      entry.recalledOriginalAttachments =
          List<ChatAttachment>.from(entry.attachments);
      entry.attachments = const [];
    }
    _cancelDeliveryAckTimer(recalledNonce);

    if (entry.messageId.isNotEmpty && relayReady) {
      try {
        await _sdk.recallMessage(entry.messageId);
      } catch (_) {}
    }

    entry.recalled = true;
    entry.text = l10n.t('已撤回一条消息', 'Message recalled');

    var cancelRequested = false;
    var cancelSendFailed = false;
    if (shouldCancelTask) {
      final targetNodeUid = _targetNodeUidFor(sess);
      if (targetNodeUid.isNotEmpty) {
        try {
          await _sdk.sendCustom(
            toUid: targetNodeUid,
            envelope: {
              'v': 1,
              'kind': 'task.cancel',
              'id': 'cancel_${DateTime.now().millisecondsSinceEpoch}',
              'session_id': sess.localId,
              'tool': sess.toolId,
              'runtime_session_id': sess.runtimeSessionId,
              if (recalledNonce.isNotEmpty) 'target_command_id': recalledNonce,
            },
          );
          cancelRequested = true;
          statusBanner = l10n.t(
            '已向电脑发送取消请求（是否立即中止取决于当前工具支持情况）',
            'Cancel request sent to computer (stopping depends on tool support)',
          );
          sess.messages.add(ChatEntry(
            kind: MessageKind.status,
            text: l10n.t(
              '已向电脑发送取消请求（是否中止取决于当前工具支持情况）',
              'Cancel request sent to computer (stopping depends on tool support)',
            ),
          ));
        } catch (_) {
          cancelSendFailed = true;
          statusBanner = l10n.t(
            '消息已撤回，但向电脑发送取消请求失败',
            'Message recalled, but failed to send cancel request to computer',
          );
        }
      } else {
        cancelSendFailed = true;
      }
    }

    _scheduleSaveWorkspaceCache(immediate: true);
    _emitChange();
    return RecallMessageResult(
      recalled: true,
      cancelRequested: cancelRequested,
      cancelSendFailed: cancelSendFailed,
    );
  }

  /// Deletes a message via IM SDK `im_sdk_message_delete_message` and updates local view.
  Future<void> deleteChatMessage(PocketSession sess, ChatEntry entry) async {
    if (entry.messageId.isNotEmpty && relayReady) {
      try {
        await _sdk.deleteMessage(entry.messageId);
      } catch (_) {}
    }
    sess.messages.remove(entry);
    _scheduleSaveWorkspaceCache(immediate: true);
    _emitChange();
  }

  /// Edits a sent message via IM SDK `im_sdk_message_edit_message`.
  Future<void> editChatMessage(
    PocketSession sess,
    ChatEntry entry,
    String newText,
  ) async {
    final clean = newText.trim();
    if (clean.isEmpty || clean == entry.text) return;
    if (entry.messageId.isNotEmpty && relayReady) {
      try {
        await _sdk.editMessage(entry.messageId, clean);
      } catch (_) {}
    }
    entry.text = clean;
    entry.edited = true;
    _scheduleSaveWorkspaceCache(immediate: true);
    _emitChange();
  }

  Future<void> renameSession(PocketSession sess, String newTitle) async {
    final clean = newTitle.trim();
    if (clean.isEmpty) return;
    sess.title = clean;
    _scheduleSaveWorkspaceCache(immediate: true);
    _emitChange();
    final targetNodeUid = _targetNodeUidFor(sess);
    if (targetNodeUid.isEmpty || sess.runtimeSessionId.isEmpty) return;
    await _sdk.sendCustom(
      toUid: targetNodeUid,
      envelope: {
        'v': 1,
        'kind': 'session.update',
        'id': 'upd_${DateTime.now().millisecondsSinceEpoch}',
        'session_id': sess.localId,
        'tool': sess.toolId,
        'runtime_session_id': sess.runtimeSessionId,
        'title': clean,
      },
    );
  }

  Future<void> deleteSession(PocketSession sess) async {
    sessions.remove(sess);
    if (activeSession?.localId == sess.localId) {
      activeSession = null;
    }
    _scheduleSaveWorkspaceCache(immediate: true);
    _emitChange();
    final targetNodeUid = _targetNodeUidFor(sess);
    if (targetNodeUid.isEmpty || sess.runtimeSessionId.isEmpty) return;
    await _sdk.sendCustom(
      toUid: targetNodeUid,
      envelope: {
        'v': 1,
        'kind': 'session.delete',
        'id': 'del_${DateTime.now().millisecondsSinceEpoch}',
        'session_id': sess.localId,
        'tool': sess.toolId,
        'runtime_session_id': sess.runtimeSessionId,
      },
    );
  }

}
