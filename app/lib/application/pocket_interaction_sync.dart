part of '../src/pocket_controller.dart';

class _ApprovalSyncState {
  final Set<String> resolvedApprovalIds = <String>{};
  final Set<String> openedFromApprovalNoticeSessions = <String>{};
  final Map<String, String> resolvedHintsBySession = <String, String>{};

  void rememberResolved(String approvalId) {
    final clean = approvalId.trim();
    if (clean.isEmpty) return;
    if (resolvedApprovalIds.length >= 256) resolvedApprovalIds.clear();
    resolvedApprovalIds.add(clean);
  }

  bool isResolved(String approvalId) {
    final clean = approvalId.trim();
    return clean.isNotEmpty && resolvedApprovalIds.contains(clean);
  }

  void queueHint(String sessionLocalId, String message) {
    if (sessionLocalId.isEmpty || message.isEmpty) return;
    resolvedHintsBySession[sessionLocalId] = message;
  }

  String? consumeHint(String sessionLocalId) {
    if (sessionLocalId.isEmpty) return null;
    return resolvedHintsBySession.remove(sessionLocalId);
  }
}

extension PocketInteractionSyncExtension on PocketController {
  String? consumeApprovalResolvedHint(String sessionLocalId) =>
      _approvalSync.consumeHint(sessionLocalId);

  bool _hasDisplayableApprovalPayload(Map<String, dynamic> dataObj) {
    for (final key in const [
      'action_title',
      'command',
      'reason',
      'detail',
      'tool_name',
    ]) {
      final v = (dataObj[key] ?? '').toString().trim();
      if (v.isNotEmpty) return true;
    }
    return false;
  }

  bool _isAutoSuppressedApproval(
    PocketSession target,
    Map<String, dynamic> dataObj,
    bool canReply,
  ) {
    final approvalId = (dataObj['approval_id'] ?? '').toString().trim();
    final risk = (dataObj['risk'] ?? 'medium').toString().trim().toLowerCase();
    final source = (dataObj['source'] ?? '').toString().trim().toLowerCase();
    final autoModeReview = dataObj['auto_mode_review'] == true;
    final isNativeFallback = !canReply ||
        approvalId.startsWith('agy_native_') ||
        source == 'antigravity_native';
    return target.permissionMode == 'auto' &&
        risk != 'high' &&
        !autoModeReview &&
        isNativeFallback;
  }

  List<String> _parseApprovalOptionSpecs(dynamic rawOptions) {
    if (rawOptions is! List) return const <String>[];
    final specs = <String>[];
    for (final item in rawOptions) {
      if (item is Map) {
        final id = (item['id'] ?? item['value'] ?? '').toString().trim();
        final label = (item['label'] ?? item['title'] ?? '').toString().trim();
        if (id.isNotEmpty && label.isNotEmpty) {
          specs.add('$id::$label');
        }
      }
    }
    return specs;
  }

  void _recordAutoResolvedHintIfNeeded(
    PocketSession target, {
    required String decision,
  }) {
    final fromNotice =
        _approvalSync.openedFromApprovalNoticeSessions.remove(target.localId);
    final isCurrent = activeSession?.localId == target.localId;
    if (!fromNotice && !isCurrent) return;
    final isAuto =
        decision == 'auto_handled' || target.permissionMode == 'auto';
    _approvalSync.queueHint(
      target.localId,
      isAuto ? '该授权已自动处理' : '该授权已在电脑端处理',
    );
  }

  void _recomputeSessionAttention(PocketSession target) {
    target.needsAttention = target.messages.any(
      (m) =>
          (m.kind == MessageKind.approval && m.approvalDecision == null) ||
          (m.kind == MessageKind.question && m.selectedOption == null),
    );
  }

  bool _markPendingApprovalsResolved(
    PocketSession target, {
    String approvalId = '',
    String decision = 'handled_on_desktop',
  }) {
    final effDecision =
        decision.trim().isNotEmpty ? decision.trim() : 'handled_on_desktop';
    bool changed = false;
    for (final m in target.messages) {
      if (m.kind != MessageKind.approval || m.approvalDecision != null) continue;
      if (approvalId.isEmpty || m.approvalId == approvalId) {
        m.approvalDecision = effDecision;
        changed = true;
      }
    }
    _recomputeSessionAttention(target);
    return changed;
  }

  bool _markPendingQuestionsResolved(
    PocketSession target, {
    String answer = '',
  }) {
    final effAnswer = answer.trim().isNotEmpty ? answer.trim() : '已在电脑端处理';
    bool changed = false;
    for (final m in target.messages) {
      if (m.kind == MessageKind.question && m.selectedOption == null) {
        m.selectedOption = effAnswer;
        if (answer.trim().isNotEmpty) {
          m.selectedOptions = [answer.trim()];
        }
        changed = true;
      }
    }
    _recomputeSessionAttention(target);
    return changed;
  }

  PocketSession? _findOrCreateInteractionTarget(
    Map<String, dynamic> payload,
    String senderUid,
  ) {
    var target = _findSessionExact(payload, senderUid: senderUid);
    if (target != null) return target;
    final rsid = (payload['runtime_session_id'] ?? '').toString();
    if (rsid.isNotEmpty) {
      final active = activeSession;
      if (active != null &&
          active.runtimeSessionId.isEmpty &&
          (active.machineUid.isEmpty || active.machineUid == senderUid)) {
        active.runtimeSessionId = rsid;
        return active;
      }
      final tool = (payload['tool'] ?? payload['tool_id'] ?? 'antigravity').toString();
      target = PocketSession(
        localId: 'r_${tool}_$rsid',
        runtimeSessionId: rsid,
        machineUid: senderUid,
        machineName: _machineNameForUid(senderUid),
        toolId: tool,
        projectName: (payload['project_name'] ?? tool).toString(),
        cwd: (payload['project_path'] ?? '').toString(),
        title: (payload['title'] ?? rsid).toString(),
        updatedAt: '刚刚',
        updatedAtMs: DateTime.now().millisecondsSinceEpoch,
      );
      sessions.insert(0, target);
      return target;
    }
    return _findSession(payload, senderUid: senderUid);
  }

  bool _handleInteractionIncoming(
    String kind,
    Map<String, dynamic> payload,
    CustomMessageEvent ev,
  ) {
    if (!_isPairedMachineUid(ev.senderUserId)) return false;

    if (kind == 'approval.request') {
      final target = _findOrCreateInteractionTarget(payload, ev.senderUserId);
      final canReply = payload['can_reply_remotely'] != false;
      final dataObj = payload['data'];
      if (target != null && dataObj is Map<String, dynamic>) {
        final approvalId = (dataObj['approval_id'] ?? '').toString().trim();
        final expiresAtMs = (dataObj['expires_at_ms'] as num?)?.toInt() ?? 0;
        final isExpired = expiresAtMs > 0 &&
            expiresAtMs <= DateTime.now().millisecondsSinceEpoch;
        final isInvalidOrSuppressed = approvalId.isEmpty ||
            _approvalSync.isResolved(approvalId) ||
            isExpired ||
            !_hasDisplayableApprovalPayload(dataObj) ||
            _isAutoSuppressedApproval(target, dataObj, canReply);
        if (isInvalidOrSuppressed) {
          _recomputeSessionAttention(target);
          _emitChange();
          return true;
        }
        target.running = false;
        target.loadingHistory = false;
        target.needsAttention = true;
        final dup = target.messages.any(
          (m) => m.kind == MessageKind.approval && m.approvalId == approvalId,
        );
        if (!dup) {
          final rawTitle = (dataObj['action_title'] ?? '').toString().trim();
          final actionTitle = rawTitle.isNotEmpty ? rawTitle : '敏感操作授权';
          final command = (dataObj['command'] ?? '').toString().trim();
          final risk = (dataObj['risk'] ?? 'medium').toString().toLowerCase();
          final optionSpecs = _parseApprovalOptionSpecs(dataObj['options']);
          target.messages.add(ChatEntry(
            kind: MessageKind.approval,
            text: actionTitle,
            options: optionSpecs,
            canReplyRemotely: canReply,
            approvalId: approvalId,
            approvalActionType: (dataObj['action_type'] ?? 'tool_call').toString(),
            approvalActionTitle: actionTitle,
            approvalCommand: command,
            approvalCwd: (dataObj['cwd'] ?? target.cwd).toString(),
            approvalRisk: risk,
            approvalReason: (dataObj['reason'] ?? '').toString(),
            approvalImpact: (dataObj['impact'] ?? '').toString(),
            approvalDetail: (dataObj['detail'] ?? '').toString(),
            approvalExpiresAtMs: expiresAtMs,
          ));
          _notifyNewReply(
            target,
            command.isNotEmpty ? '$actionTitle：$command' : actionTitle,
            isApproval: true,
          );
        }
        _scheduleSaveWorkspaceCache(immediate: true);
        _emitChange();
      }
      return true;
    }

    if (kind == 'approval.ack') {
      final target = _findSessionExact(payload, senderUid: ev.senderUserId) ??
          _findSession(payload, senderUid: ev.senderUserId);
      final approvalId = (payload['approval_id'] ?? '').toString().trim();
      final decision = (payload['decision'] ?? '').toString();
      final ok = payload['ok'] != false;
      final code = (payload['code'] ?? '').toString().trim();
      final message = (payload['message'] ?? '').toString().trim();
      if (approvalId.isNotEmpty && ok) {
        _approvalSync.rememberResolved(approvalId);
      }
      if (target != null && approvalId.isNotEmpty) {
        if (!ok) {
          if (code == 'APPROVAL_EXPIRED') {
            _approvalSync.rememberResolved(approvalId);
            _approvalSync.openedFromApprovalNoticeSessions.remove(target.localId);
            for (final m in target.messages) {
              if (m.kind == MessageKind.approval && m.approvalId == approvalId) {
                m.approvalDecision = 'handled_on_desktop';
              }
            }
            _recomputeSessionAttention(target);
            target.running = false;
          } else {
            for (final m in target.messages) {
              if (m.kind == MessageKind.approval && m.approvalId == approvalId) {
                m.approvalDecision = null;
              }
            }
            _recomputeSessionAttention(target);
            target.running = false;
          }
          if (message.isNotEmpty) {
            target.messages.add(ChatEntry(
              kind: MessageKind.error,
              text: message,
            ));
          }
          _scheduleSaveWorkspaceCache(immediate: true);
          _emitChange();
          return true;
        }
        _approvalSync.openedFromApprovalNoticeSessions.remove(target.localId);
        _markPendingApprovalsResolved(
          target,
          approvalId: approvalId,
          decision: decision.isNotEmpty ? decision : 'allow_once',
        );
        if (!target.hasPendingApproval && !target.hasUnansweredQuestion) {
          if (decision == 'allow_once' ||
              decision == 'allow_command' ||
              decision == 'allow_session' ||
              decision == 'skip') {
            target.running = true;
          } else if (decision == 'abort') {
            target.running = false;
          }
        }
        _scheduleSaveWorkspaceCache(immediate: true);
        _emitChange();
      }
      return true;
    }

    if (kind == 'approval.resolved') {
      final approvalId = (payload['approval_id'] ?? '').toString().trim();
      final decision = (payload['decision'] ?? 'handled_on_desktop').toString();
      if (approvalId.isNotEmpty) {
        _approvalSync.rememberResolved(approvalId);
      }
      final target = _findSessionExact(payload, senderUid: ev.senderUserId) ??
          _findSession(payload, senderUid: ev.senderUserId);
      if (target != null) {
        final hadPending = target.hasPendingApproval;
        _markPendingApprovalsResolved(
          target,
          approvalId: approvalId,
          decision: decision,
        );
        if (hadPending ||
            _approvalSync.openedFromApprovalNoticeSessions
                .contains(target.localId)) {
          _recordAutoResolvedHintIfNeeded(target, decision: decision);
        }
        if (payload.containsKey('running') &&
            !target.hasPendingApproval &&
            !target.hasUnansweredQuestion) {
          target.running = payload['running'] == true;
        }
        _scheduleSaveWorkspaceCache(immediate: true);
        _emitChange();
        if (activeSession == target && !target.messages.any((m) => m.streaming)) {
          unawaited(_requestSessionHistory(target, showLoading: false, coalesce: true));
        }
      }
      return true;
    }

    if (kind == 'question.request') {
      final target = _findOrCreateInteractionTarget(payload, ev.senderUserId);
      final canReply = payload['can_reply_remotely'] != false;
      final dataObj = payload['data'];
      if (target != null && dataObj is Map<String, dynamic>) {
        target.running = false;
        target.loadingHistory = false;
        target.needsAttention = true;
        final qs = dataObj['questions'];
        if (qs is List && qs.isNotEmpty) {
          final parsedItems = <({
            String text,
            List<String> options,
            bool isMulti,
            bool allowCustom,
          })>[];
          for (final item in qs) {
            if (item is Map<String, dynamic>) {
              final qText = (item['question'] ??
                      item['title'] ??
                      item['header'] ??
                      '请选择一项')
                  .toString();
              final opts = <String>[];
              if (item['options'] is List) {
                for (final o in (item['options'] as List)) {
                  if (o is Map) {
                    final label =
                        (o['label'] ?? o['title'] ?? o['value'] ?? '').toString().trim();
                    final desc = (o['description'] ?? '').toString().trim();
                    if (label.isNotEmpty) {
                      opts.add(desc.isNotEmpty ? '$label — $desc' : label);
                    }
                  } else {
                    final s = o.toString().trim();
                    if (s.isNotEmpty) opts.add(s);
                  }
                }
              }
              final isMulti =
                  item['is_multi_select'] == true || item['multi_select'] == true;
              final allowCustom = item['allow_custom'] != false;
              parsedItems.add((
                text: qText,
                options: opts,
                isMulti: isMulti,
                allowCustom: allowCustom,
              ));
            }
          }
          if (parsedItems.isNotEmpty) {
            final isBatch = parsedItems.length > 1;
            String batchGroupId = '';
            if (isBatch) {
              for (final existing in target.messages) {
                if (existing.kind == MessageKind.question &&
                    existing.selectedOption == null &&
                    existing.questionGroupId.isNotEmpty &&
                    parsedItems.any((p) => p.text == existing.text)) {
                  batchGroupId = existing.questionGroupId;
                  break;
                }
              }
              if (batchGroupId.isEmpty) {
                batchGroupId =
                    'qg_${DateTime.now().microsecondsSinceEpoch}_${parsedItems.length}';
              }
            }
            bool addedAny = false;
            bool updatedAny = false;
            for (final item in parsedItems) {
              final existingIdx = target.messages.indexWhere(
                (m) =>
                    m.kind == MessageKind.question &&
                    m.selectedOption == null &&
                    m.text == item.text,
              );
              if (existingIdx < 0) {
                addedAny = true;
                target.messages.add(ChatEntry(
                  kind: MessageKind.question,
                  text: item.text,
                  options: item.options,
                  canReplyRemotely: canReply,
                  isMultiSelect: item.isMulti,
                  allowCustom: item.allowCustom,
                  questionGroupId: batchGroupId,
                ));
              } else {
                final existing = target.messages[existingIdx];
                final nextOptions =
                    item.options.isNotEmpty ? item.options : existing.options;
                final nextGroupId = existing.questionGroupId.isNotEmpty
                    ? existing.questionGroupId
                    : batchGroupId;
                final changed = existing.canReplyRemotely != canReply ||
                    existing.isMultiSelect != item.isMulti ||
                    existing.allowCustom != item.allowCustom ||
                    existing.questionGroupId != nextGroupId ||
                    existing.options.join('\u0000') != nextOptions.join('\u0000');
                if (changed) {
                  updatedAny = true;
                  target.messages[existingIdx] = ChatEntry(
                    kind: MessageKind.question,
                    text: existing.text,
                    options: nextOptions,
                    canReplyRemotely: canReply,
                    isMultiSelect: item.isMulti,
                    allowCustom: item.allowCustom,
                    questionGroupId: nextGroupId,
                    at: existing.at,
                    messageId: existing.messageId,
                    clientNonce: existing.clientNonce,
                    status: existing.status,
                  );
                }
              }
            }
            if (addedAny) {
              final firstQ = parsedItems.first.text;
              final noticeText =
                  isBatch ? '共 ${parsedItems.length} 题 · $firstQ' : firstQ;
              _notifyNewReply(target, noticeText, isQuestion: true);
            }
            if (addedAny || updatedAny || target.needsAttention) {
              _scheduleSaveWorkspaceCache(immediate: true);
              _emitChange();
            }
          }
        }
      }
      return true;
    }

    if (kind == 'question.resolved') {
      final target = _findSessionExact(payload, senderUid: ev.senderUserId) ??
          _findSession(payload, senderUid: ev.senderUserId);
      if (target != null) {
        final answer = (payload['answer'] ?? '').toString();
        _markPendingQuestionsResolved(target, answer: answer);
        if (payload.containsKey('running') &&
            !target.hasPendingApproval &&
            !target.hasUnansweredQuestion) {
          target.running = payload['running'] == true;
        }
        _scheduleSaveWorkspaceCache(immediate: true);
        _emitChange();
        if (activeSession == target && !target.messages.any((m) => m.streaming)) {
          unawaited(_requestSessionHistory(target, showLoading: false, coalesce: true));
        }
      }
      return true;
    }

    if (kind == 'session.status') {
      final target = _findSessionExact(payload, senderUid: ev.senderUserId);
      if (target != null) {
        _applyRemoteUpdatedAt(target, (payload['updated_at'] ?? '').toString());
        _sortSessionsByRecent();
        if (payload.containsKey('running') &&
            !target.hasPendingApproval &&
            !target.hasUnansweredQuestion) {
          target.running = payload['running'] == true;
        }
        _scheduleSaveWorkspaceCache();
        _emitChange();
      }
      return true;
    }

    return false;
  }

  Future<void> _fetchSessionsForActiveProject({String? onlyMachineUid}) async {
    if (!isPaired || !relayReady) return;
    final group = activeProjectFilterGroup;
    if (group == null || group.isUnassigned || group.path.isEmpty) return;

    final targets = <String>[];
    if (onlyMachineUid != null && onlyMachineUid.isNotEmpty) {
      if (group.machineUid.isEmpty || group.machineUid == onlyMachineUid) {
        targets.add(onlyMachineUid);
      }
    } else if (group.machineUid.isNotEmpty) {
      targets.add(group.machineUid);
    } else if (selectedMachineFilter == 'all' && machines.length > 1) {
      for (final m in machines) {
        if (m.nodeUid.isNotEmpty) targets.add(m.nodeUid);
      }
    } else if (pairedNodeUid != null && pairedNodeUid!.isNotEmpty) {
      targets.add(pairedNodeUid!);
    }

    final nowMs = DateTime.now().millisecondsSinceEpoch;
    for (final uid in targets) {
      try {
        await _sdk.sendCustom(
          toUid: uid,
          envelope: {
            'v': 1,
            'kind': 'sessions.list',
            'id': 'slist_${uid}_$nowMs',
            'req_id': 'slist_${uid}_$nowMs',
            'project_path': group.path,
            'tool': 'all',
          },
          needPersist: false,
        );
      } catch (_) {}
    }
  }
}
