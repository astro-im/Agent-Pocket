part of '../src/pocket_controller.dart';

extension PocketInteractionSyncExtension on PocketController {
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
        if (approvalId.isNotEmpty) {
          target.running = false;
          target.loadingHistory = false;
          target.needsAttention = true;
          final dup = target.messages.any(
            (m) => m.kind == MessageKind.approval && m.approvalId == approvalId,
          );
          if (!dup) {
            final actionTitle =
                (dataObj['action_title'] ?? '敏感操作授权').toString().trim();
            final command = (dataObj['command'] ?? '').toString().trim();
            final risk = (dataObj['risk'] ?? 'medium').toString().toLowerCase();
            target.messages.add(ChatEntry(
              kind: MessageKind.approval,
              text: actionTitle,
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
              approvalExpiresAtMs: (dataObj['expires_at_ms'] as num?)?.toInt() ?? 0,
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
      }
      return true;
    }

    if (kind == 'approval.ack') {
      final target = _findSessionExact(payload, senderUid: ev.senderUserId) ??
          _findSession(payload, senderUid: ev.senderUserId);
      final approvalId = (payload['approval_id'] ?? '').toString();
      final decision = (payload['decision'] ?? '').toString();
      if (target != null && approvalId.isNotEmpty) {
        _markPendingApprovalsResolved(
          target,
          approvalId: approvalId,
          decision: decision.isNotEmpty ? decision : 'allow_once',
        );
        if (!target.hasPendingApproval && !target.hasUnansweredQuestion) {
          if (decision == 'allow_once' || decision == 'allow_session') {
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
      final target = _findSessionExact(payload, senderUid: ev.senderUserId) ??
          _findSession(payload, senderUid: ev.senderUserId);
      if (target != null) {
        final approvalId = (payload['approval_id'] ?? '').toString().trim();
        final decision = (payload['decision'] ?? 'handled_on_desktop').toString();
        _markPendingApprovalsResolved(
          target,
          approvalId: approvalId,
          decision: decision,
        );
        if (payload.containsKey('running') &&
            !target.hasPendingApproval &&
            !target.hasUnansweredQuestion) {
          target.running = payload['running'] == true;
        }
        _scheduleSaveWorkspaceCache(immediate: true);
        _emitChange();
        if (activeSession == target && !target.messages.any((m) => m.streaming)) {
          unawaited(_requestSessionHistory(target, showLoading: false));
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
            for (final item in parsedItems) {
              final dup = target.messages.any(
                (m) =>
                    m.kind == MessageKind.question &&
                    m.selectedOption == null &&
                    m.text == item.text,
              );
              if (!dup) {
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
              }
            }
            if (addedAny) {
              final firstQ = parsedItems.first.text;
              final noticeText =
                  isBatch ? '共 ${parsedItems.length} 题 · $firstQ' : firstQ;
              _notifyNewReply(target, noticeText, isQuestion: true);
            }
            _scheduleSaveWorkspaceCache(immediate: true);
            _emitChange();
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
          unawaited(_requestSessionHistory(target, showLoading: false));
        }
      }
      return true;
    }

    if (kind == 'session.status') {
      final target = _findSessionExact(payload, senderUid: ev.senderUserId);
      if (target != null) {
        final shortUpd = _shortTime((payload['updated_at'] ?? '').toString());
        if (shortUpd.isNotEmpty) target.updatedAt = shortUpd;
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
