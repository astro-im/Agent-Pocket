part of '../src/pocket_controller.dart';

extension PocketIncomingHandlerExtension on PocketController {
  bool _isPairedMachineUid(String uid) =>
      uid.isNotEmpty &&
      (uid == pairedNodeUid || machines.any((m) => m.nodeUid == uid));

  void _advanceMachineCustomSeq(String machineUid, int serverSeq) {
    if (machineUid.isEmpty || serverSeq <= 0) return;
    for (final m in machines) {
      if (m.nodeUid == machineUid && serverSeq > m.lastCustomSeq) {
        m.lastCustomSeq = serverSeq;
        unawaited(_saveMachinesToPrefs());
        break;
      }
    }
  }

  void _onIncomingCustom(CustomMessageEvent ev) async {
    if (ev.senderUserId == phoneUid) {
      if (ev.isPersistent && ev.serverSeq > 0 && ev.targetId.isNotEmpty) {
        _advanceMachineCustomSeq(ev.targetId, ev.serverSeq);
      }
      if (ev.conversationId.isNotEmpty && ev.targetId.isNotEmpty) {
        for (final m in machines) {
          if (m.nodeUid == ev.targetId && m.conversationId != ev.conversationId) {
            m.conversationId = ev.conversationId;
            unawaited(_saveMachinesToPrefs());
            break;
          }
        }
      }
      // Correlate persisted outgoing echo with local ChatEntry to attach IM server messageId.
      if (ev.messageId.isNotEmpty) {
        try {
          final raw = jsonDecode(ev.customData);
          if (raw is Map<String, dynamic>) {
            final envId = (raw['id'] ?? '').toString();
            if (envId.isNotEmpty) {
              for (final s in sessions) {
                for (int i = s.messages.length - 1; i >= 0; --i) {
                  final m = s.messages[i];
                  if (m.clientNonce == envId) {
                    if (m.messageId != ev.messageId) {
                      m.messageId = ev.messageId;
                      if (m.status == 0 || m.status == 1) m.status = 2;
                      _scheduleSaveWorkspaceCache();
                      _emitChange();
                    }
                    return;
                  }
                }
              }
            }
          }
        } catch (_) {}
      }
      return;
    }
    if (ev.conversationId.isNotEmpty) {
      for (final m in machines) {
        if (m.nodeUid == ev.senderUserId && m.conversationId != ev.conversationId) {
          m.conversationId = ev.conversationId;
          unawaited(_saveMachinesToPrefs());
          break;
        }
      }
    }
    if (ev.isPersistent && ev.serverSeq > 0) {
      _advanceMachineCustomSeq(ev.senderUserId, ev.serverSeq);
    }
    final dedupKey = ev.messageId.isNotEmpty
        ? ev.messageId
        : (ev.serverSeq > 0 ? '${ev.senderUserId}:${ev.serverSeq}' : '');
    if (dedupKey.isNotEmpty) {
      if (_seenMessageKeys.contains(dedupKey)) return;
      if (_seenMessageKeys.length > 2048) _seenMessageKeys.clear();
      _seenMessageKeys.add(dedupKey);
    }
    Map<String, dynamic> data;
    try {
      data = jsonDecode(ev.customData) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    final kind = (data['kind'] ?? '').toString();
    final payload = (data['payload'] is Map<String, dynamic>)
        ? data['payload'] as Map<String, dynamic>
        : <String, dynamic>{};

    if (kind == 'pair.ack' &&
        (ev.senderUserId == _pendingPairUid || _isPairedMachineUid(ev.senderUserId))) {
      _pairTimer?.cancel();
      _pairTimer = null;
      _pairRejectPollTimer?.cancel();
      _pairRejectPollTimer = null;
      _pendingPairUid = null;
      pairState = PairState.idle;
      pairMessage = '';
      final host = (payload['host'] ?? ev.senderUserId).toString();
      final existing = machines.where((m) => m.nodeUid == ev.senderUserId);
      if (existing.isNotEmpty) {
        existing.first.hostName = host;
        existing.first.online = true;
        existing.first.unauthorized = false;
        if (ev.conversationId.isNotEmpty) {
          existing.first.conversationId = ev.conversationId;
        }
      } else {
        machines.add(PairedMachine(
          nodeUid: ev.senderUserId,
          hostName: host,
          conversationId: ev.conversationId,
          online: true,
        ));
      }
      _applyMachineMeta(ev.senderUserId, payload);
      final effectiveName = _machineNameForUid(ev.senderUserId);
      pairedNodeUid = ev.senderUserId;
      pairedHostName = effectiveName.isNotEmpty ? effectiveName : host;
      lastPairedHostName = pairedHostName!;
      pairSuccessSeq++;
      final hasEmbeddedTools = payload['tools'] is List;
      if (hasEmbeddedTools) {
        _parseTools(payload['tools'], machineUid: ev.senderUserId);
      }
      if (payload['projects'] is List) {
        _parseProjects(payload['projects'], machineUid: ev.senderUserId);
      }
      if (payload['sessions'] is List) {
        _mergeRemoteSessions(payload['sessions'], ev.senderUserId, pairedHostName!, true);
      }
      await _saveMachinesToPrefs();
      busy = false;
      syncing = false;
      _syncTimeoutTimer?.cancel();
      lastSyncLabel = '刚同步';
      statusBanner = '已连接 $pairedHostName';
      _scheduleSaveWorkspaceCache(immediate: true);
      _emitChange();
      if (!hasEmbeddedTools) {
        unawaited(syncNode(silent: true));
      }
      return;
    }

    if (kind == 'pair.revoked' && _isPairedMachineUid(ev.senderUserId)) {
      final uninstalled = payload['uninstalled'] == true || data['uninstalled'] == true;
      if (uninstalled) {
        await handleRemoteMachineUninstalled(ev.senderUserId);
      }
      return;
    }

    if (kind == 'node.meta' &&
        (_isPairedMachineUid(ev.senderUserId) || ev.senderUserId == _pendingPairUid)) {
      final completedPendingPair = ev.senderUserId == _pendingPairUid;
      final sig = (payload['sig'] ?? '').toString();
      final unchanged = payload['unchanged'] == true;
      _traceLog('sync', 'recv node.meta from=${ev.senderUserId} unchanged=$unchanged');
      final host = (payload['host'] ?? pairedHostName ?? ev.senderUserId).toString();
      if (completedPendingPair) {
        _pairTimer?.cancel();
        _pairTimer = null;
        _pairRejectPollTimer?.cancel();
        _pairRejectPollTimer = null;
        _pendingPairUid = null;
        pairState = PairState.idle;
        pairMessage = '';
        busy = false;
        if (!_isPairedMachineUid(ev.senderUserId)) {
          machines.add(PairedMachine(
            nodeUid: ev.senderUserId,
            hostName: host,
            conversationId: ev.conversationId,
            online: true,
          ));
        }
      }
      for (final m in machines) {
        if (m.nodeUid == ev.senderUserId) {
          m.unauthorized = false;
          m.online = true;
          if (ev.conversationId.isNotEmpty && m.conversationId.isEmpty) {
            m.conversationId = ev.conversationId;
          }
          if (sig.isNotEmpty) m.metaSig = sig;
        }
      }
      _applyMachineMeta(ev.senderUserId, payload);
      final effectiveName = _machineNameForUid(ev.senderUserId);
      final displayHost = effectiveName.isNotEmpty ? effectiveName : host;
      if (completedPendingPair) {
        pairedNodeUid = ev.senderUserId;
        pairedHostName = displayHost;
        lastPairedHostName = displayHost;
        pairSuccessSeq++;
        statusBanner = '已连接 $displayHost';
      } else if (ev.senderUserId == pairedNodeUid) {
        pairedHostName = displayHost;
      }
      unawaited(_saveMachinesToPrefs());
      if (selectedMachineFilter == 'all' || ev.senderUserId == pairedNodeUid) {
        syncing = false;
        _syncTimeoutTimer?.cancel();
        lastSyncLabel = '刚同步';
        statusBanner = '已在线 · $displayHost';
      }
      _emitChange();
      return;
    }

    if (kind == 'node.tools' && _isPairedMachineUid(ev.senderUserId)) {
      final sig = (payload['sig'] ?? '').toString();
      _traceLog('sync', 'recv node.tools from=${ev.senderUserId}');
      for (final m in machines) {
        if (m.nodeUid == ev.senderUserId) {
          m.unauthorized = false;
          m.online = true;
          if (sig.isNotEmpty) m.toolsSig = sig;
        }
      }
      _parseTools(payload['tools'], machineUid: ev.senderUserId);
      unawaited(_saveMachinesToPrefs());
      _scheduleSaveWorkspaceCache();
      _emitChange();
      return;
    }

    if (kind == 'node.projects' && _isPairedMachineUid(ev.senderUserId)) {
      final sig = (payload['sig'] ?? '').toString();
      _traceLog('sync', 'recv node.projects from=${ev.senderUserId}');
      for (final m in machines) {
        if (m.nodeUid == ev.senderUserId) {
          m.unauthorized = false;
          m.online = true;
          if (sig.isNotEmpty) m.projectsSig = sig;
        }
      }
      _parseProjects(payload['projects'], machineUid: ev.senderUserId);
      unawaited(_saveMachinesToPrefs());
      _scheduleSaveWorkspaceCache();
      _emitChange();
      return;
    }

    if (kind == 'node.sessions' && _isPairedMachineUid(ev.senderUserId)) {
      final sig = (payload['sig'] ?? '').toString();
      _traceLog('sync', 'recv node.sessions from=${ev.senderUserId}');
      for (final m in machines) {
        if (m.nodeUid == ev.senderUserId) {
          m.unauthorized = false;
          m.online = true;
          if (sig.isNotEmpty) m.sessionsSig = sig;
        }
      }
      final effectiveName = _machineNameForUid(ev.senderUserId);
      final displayHost = effectiveName.isNotEmpty
          ? effectiveName
          : (pairedHostName ?? ev.senderUserId);
      _mergeRemoteSessions(payload['sessions'], ev.senderUserId, displayHost, true);
      unawaited(_saveMachinesToPrefs());
      _scheduleSaveWorkspaceCache();
      if (selectedMachineFilter == 'all' || ev.senderUserId == pairedNodeUid) {
        syncing = false;
        _syncTimeoutTimer?.cancel();
        lastSyncLabel = '刚同步';
        statusBanner = '已在线 · $displayHost';
      }
      _emitChange();
      unawaited(_fetchSessionsForActiveProject(onlyMachineUid: ev.senderUserId));
      return;
    }

    if (kind == 'sessions.list.ack' && _isPairedMachineUid(ev.senderUserId)) {
      final host = (payload['host'] ?? pairedHostName ?? ev.senderUserId).toString();
      final effectiveName = _machineNameForUid(ev.senderUserId);
      final displayHost = effectiveName.isNotEmpty ? effectiveName : host;
      final projPath = (payload['project_path'] ?? '').toString();
      _mergeRemoteSessionsInternal(
        payload['sessions'],
        machineUid: ev.senderUserId,
        machineName: displayHost,
        pruneMissing: false,
        pruneProjectPath: projPath,
      );
      _scheduleSaveWorkspaceCache();
      _emitChange();
      return;
    }

    if (kind == 'session.config.ack' && _isPairedMachineUid(ev.senderUserId)) {
      final target = _findSession(payload, senderUid: ev.senderUserId);
      if (target != null) {
        final m = (payload['model'] ?? '').toString();
        final pm = (payload['permission_mode'] ?? '').toString();
        if (m.isNotEmpty) target.model = m;
        if (pm.isNotEmpty) target.permissionMode = pm;
        _scheduleSaveWorkspaceCache();
        _emitChange();
      }
      return;
    }

    if (kind == 'session.history' && _isPairedMachineUid(ev.senderUserId)) {
      final target = _findSession(payload, senderUid: ev.senderUserId);
      final rawMsgs = payload['messages'];
      if (target != null) {
        final sentAt = _historyReqSentAtMs.remove(target.localId);
        final elapsedStr = sentAt != null
            ? '${DateTime.now().millisecondsSinceEpoch - sentAt}ms'
            : 'n/a';
        _traceLog(
          'sync',
          'recv session.history from=${ev.senderUserId} tool=${target.toolId} '
          'msgs=${rawMsgs is List ? rawMsgs.length : 0} elapsed=$elapsedStr',
        );
        _historyTimers.remove(target.localId)?.cancel();
        target.loadingHistory = false;
        final metaChanged = _applySessionMetaFromPayload(target, payload);
        final remoteRunning = payload['running'] == true;
        final hasLocalStreaming = target.messages.any((m) => m.streaming);
        final allowHistoryReplace =
            !hasLocalStreaming ||
            target.messages.isEmpty ||
            (payload.containsKey('running') && !remoteRunning);
        if (rawMsgs is List && allowHistoryReplace) {
          final keepPendingQuestion = payload['has_pending_question'] == true;
          final keepPendingApproval = payload['has_pending_approval'] == true;
          final hadPendingApproval = target.hasPendingApproval;
          if (payload.containsKey('has_pending_approval') &&
              !keepPendingApproval &&
              hadPendingApproval) {
            final resolvedDecision = target.permissionMode == 'auto'
                ? 'auto_handled'
                : 'handled_on_desktop';
            _markPendingApprovalsResolved(target, decision: resolvedDecision);
            _recordAutoResolvedHintIfNeeded(target, decision: resolvedDecision);
          }

          final preservedPending = target.messages.where((m) {
            if (m.kind == MessageKind.question && m.selectedOption == null) {
              return keepPendingQuestion;
            }
            if (m.kind == MessageKind.approval && m.approvalDecision == null) {
              return keepPendingApproval;
            }
            return false;
          }).toList();

          final parsed = <ChatEntry>[];
          for (final item in rawMsgs) {
            if (item is Map<String, dynamic>) {
              final role = (item['role'] ?? '').toString();
              final text = (item['text'] ?? '').toString();
              final rawAtts = item['attachments'];
              final atts = rawAtts is List
                  ? rawAtts
                      .whereType<Map>()
                      .map((e) => ChatAttachment.fromJson(Map<String, dynamic>.from(e)))
                      .toList()
                  : const <ChatAttachment>[];
              if (text.trim().isEmpty && atts.isEmpty) continue;
              parsed.add(ChatEntry(
                kind: role == 'user' ? MessageKind.user : MessageKind.assistant,
                text: text,
                attachments: atts,
                status: role == 'user' ? 6 : 2,
              ));
            }
          }
          if (parsed.isNotEmpty) {
            _reattachLocalMediaToHistory(target.messages, parsed);
            final preservedLocalOutgoing =
                _collectUnsyncedLocalOutgoing(target, parsed);
            final hasInFlightOutgoing = preservedLocalOutgoing.any(
              (m) =>
                  m.status == 0 ||
                  m.status == 1 ||
                  (m.status == 2 && _deliveryAckTimers.containsKey(m.clientNonce)),
            );
            target.messages
              ..clear()
              ..addAll(parsed)
              ..addAll(preservedPending)
              ..addAll(preservedLocalOutgoing);
            if (preservedLocalOutgoing.isEmpty) {
              _markSessionOutgoingDelivered(target);
            }
            target.needsAttention = preservedPending.isNotEmpty;
            if (payload.containsKey('running') &&
                preservedPending.isEmpty &&
                !hasInFlightOutgoing) {
              target.running = payload['running'] == true;
            }
            _scheduleSaveWorkspaceCache();
          } else {
            bool changed = false;
            if (payload.containsKey('has_pending_approval') && !keepPendingApproval) {
              final resolvedDecision = target.permissionMode == 'auto'
                  ? 'auto_handled'
                  : 'handled_on_desktop';
              final cleared = _markPendingApprovalsResolved(
                target,
                decision: resolvedDecision,
              );
              if (cleared) {
                _recordAutoResolvedHintIfNeeded(
                  target,
                  decision: resolvedDecision,
                );
              }
              changed = cleared || changed;
            }
            if (payload.containsKey('has_pending_question') && !keepPendingQuestion) {
              changed = _markPendingQuestionsResolved(target) || changed;
            }
            if (payload.containsKey('running') &&
                !target.hasPendingApproval &&
                !target.hasUnansweredQuestion) {
              final nextRunning = payload['running'] == true;
              if (target.running != nextRunning) {
                target.running = nextRunning;
                changed = true;
              }
            }
            if (changed || metaChanged) _scheduleSaveWorkspaceCache();
          }
        } else if (metaChanged) {
          _scheduleSaveWorkspaceCache();
        }
        _emitChange();
      }
      return;
    }

    if (kind == 'task.ack' && _isPairedMachineUid(ev.senderUserId)) {
      final target = _findSession(payload, senderUid: ev.senderUserId);
      final sid = (payload['runtime_session_id'] ?? '').toString();
      final mode = (payload['mode'] ?? '').toString();
      if (target != null) {
        final prevRsid = target.runtimeSessionId;
        final boundNewRsid = prevRsid.isEmpty && sid.isNotEmpty;
        final hadUnreadOutgoing = target.messages.any(
          (m) =>
              (m.kind == MessageKind.user || m.kind == MessageKind.cli) &&
              (m.status == 0 || m.status == 1 || m.status == 2),
        );
        if (sid.isNotEmpty) target.runtimeSessionId = sid;
        _applySessionMetaFromPayload(target, payload);
        _markSessionOutgoingDelivered(target);
        final lastIsTerminal = target.messages.isNotEmpty &&
            (target.messages.last.kind == MessageKind.assistant ||
                target.messages.last.kind == MessageKind.error);
        if (!lastIsTerminal && (hadUnreadOutgoing || !target.running)) {
          target.running = true;
          final ackText = '已受理（$mode · 等待电脑 Agent 回复中...）';
          final alreadyHasSameStatus = target.messages.isNotEmpty &&
              target.messages.last.kind == MessageKind.status &&
              target.messages.last.text == ackText;
          if (!alreadyHasSameStatus) {
            target.messages.add(ChatEntry(
              kind: MessageKind.status,
              text: ackText,
            ));
          }
        }
        _scheduleSaveWorkspaceCache();
        _emitChange();
        if (boundNewRsid && target == activeSession) {
          unawaited(_requestSessionHistory(target, showLoading: false, coalesce: true));
        }
      }
      return;
    }

    if (kind == 'stream.delta' && _isPairedMachineUid(ev.senderUserId)) {
      final target = _findSession(payload, senderUid: ev.senderUserId);
      final md = (payload['markdown'] ?? '').toString();
      final sid = (payload['runtime_session_id'] ?? '').toString();
      final seq = _parseMessageSeq(payload);
      if (target != null && md.isNotEmpty) {
        if (sid.isNotEmpty) target.runtimeSessionId = sid;
        _markSessionOutgoingDelivered(target);
        _markPendingApprovalsResolved(target);
        _applyAssistantStreamEntry(target, text: md, seq: seq, streaming: true);
        _scheduleSaveWorkspaceCache();
        _emitChange();
      }
      return;
    }

    if (kind == 'stream.message' && _isPairedMachineUid(ev.senderUserId)) {
      final target = _findSession(payload, senderUid: ev.senderUserId);
      final md = (payload['markdown'] ?? '').toString();
      final sid = (payload['runtime_session_id'] ?? '').toString();
      final seq = _parseMessageSeq(payload);
      if (target != null && md.isNotEmpty) {
        if (sid.isNotEmpty) target.runtimeSessionId = sid;
        _applySessionMetaFromPayload(target, payload);
        _markSessionOutgoingDelivered(target);
        _markPendingApprovalsResolved(target);
        target.running = true;
        final eventMs = _resolveIncomingEventTimeMs(payload, ev);
        final cleanPreview = stripMarkdownForPreview(md);
        if (eventMs >= target.updatedAtMs || target.lastPreview.isEmpty) {
          target.lastPreview = cleanPreview.length > 60
              ? '${cleanPreview.substring(0, 60)}...'
              : cleanPreview;
        }
        if (eventMs >= target.updatedAtMs) {
          target.updatedAtMs = eventMs;
          target.updatedAt = _formatEventTimeLabel(eventMs);
        }
        _sortSessionsByRecent();
        _applyAssistantStreamEntry(
          target,
          text: md,
          seq: seq,
          streaming: false,
          messageId: ev.messageId,
        );
        _scheduleSaveWorkspaceCache();
        _emitChange();
      }
      return;
    }

    if (kind == 'stream.final' && _isPairedMachineUid(ev.senderUserId)) {
      final target = _findSession(payload, senderUid: ev.senderUserId);
      final md = (payload['markdown'] ?? '').toString();
      final sid = (payload['runtime_session_id'] ?? '').toString();
      final seq = _parseMessageSeq(payload);
      if (target != null) {
        if (sid.isNotEmpty) target.runtimeSessionId = sid;
        _applySessionMetaFromPayload(target, payload);
        _markSessionOutgoingDelivered(target);
        target.running = false;
        _markPendingApprovalsResolved(target);
        if (md.isNotEmpty) {
          _applyAssistantStreamEntry(
            target,
            text: md,
            seq: seq,
            streaming: false,
            messageId: ev.messageId,
          );
        }
        for (final m in target.messages) {
          if (m.streaming) m.streaming = false;
        }
        _notifyNewReply(
          target,
          md,
          eventTimeMs: _resolveIncomingEventTimeMs(payload, ev),
          suppressStaleAlert: true,
        );
        _scheduleSaveWorkspaceCache(immediate: true);
        _emitChange();
      }
      return;
    }

    if (kind == 'session.notify' && _isPairedMachineUid(ev.senderUserId)) {
      final tool = (payload['tool_id'] ?? payload['tool'] ?? '').toString();
      final rsid = (payload['runtime_session_id'] ?? '').toString();
      final md = (payload['markdown'] ?? '').toString();
      final seq = _parseMessageSeq(payload);
      final silent = payload['silent'] == true;
      if (tool.isNotEmpty && rsid.isNotEmpty) {
        final eventMs = _resolveIncomingEventTimeMs(payload, ev);
        var target = _findSessionExact(payload, senderUid: ev.senderUserId);
        if (target == null) {
          final title = (payload['title'] ?? rsid).toString();
          final pName = (payload['project_name'] ?? tool).toString();
          final pPath = (payload['project_path'] ?? '').toString();
          target = PocketSession(
            localId: 'r_${tool}_$rsid',
            runtimeSessionId: rsid,
            machineUid: ev.senderUserId,
            machineName: _machineNameForUid(ev.senderUserId),
            toolId: tool,
            projectName: pName.isNotEmpty ? pName : tool,
            cwd: pPath,
            title: title,
            updatedAt: _formatEventTimeLabel(eventMs),
            updatedAtMs: eventMs,
          );
          sessions.add(target);
        } else if (eventMs >= target.updatedAtMs) {
          target.updatedAtMs = eventMs;
          target.updatedAt = _formatEventTimeLabel(eventMs);
        }
        _markPendingApprovalsResolved(target);
        _markPendingQuestionsResolved(target);
        _applySessionMetaFromPayload(target, payload);
        target.running = payload['running'] == true;
        if (md.isNotEmpty && target.messages.isNotEmpty) {
          _applyAssistantStreamEntry(
            target,
            text: md,
            seq: seq,
            streaming: false,
            messageId: ev.messageId,
            isDesktopNotify: true,
          );
        }
        if (!silent) {
          _notifyNewReply(
            target,
            md.isEmpty ? '电脑端会话有新进展' : md,
            eventTimeMs: eventMs,
            suppressStaleAlert: true,
          );
        } else {
          _sortSessionsByRecent();
        }
        _scheduleSaveWorkspaceCache();
        _emitChange();
        if (!silent &&
            activeSession == target &&
            !target.messages.any((m) => m.streaming)) {
          unawaited(_requestSessionHistory(target, showLoading: false, coalesce: true));
        }
      }
      return;
    }

    if (_handleInteractionIncoming(kind, payload, ev)) {
      return;
    }

    if (kind == 'cli.event' && _isPairedMachineUid(ev.senderUserId)) {
      final target = _findSession(payload, senderUid: ev.senderUserId);
      final code = payload['exit_code'];
      final out = (payload['output'] ?? '').toString();
      if (target != null) {
        _markSessionOutgoingDelivered(target);
        target.running = false;
        target.messages.add(ChatEntry(
          kind: MessageKind.cli,
          text: 'exit=$code\n$out',
        ));
        _notifyNewReply(target, '命令执行完成 (exit=$code)');
        _scheduleSaveWorkspaceCache(immediate: true);
        _emitChange();
      }
      return;
    }

    if (kind == 'session.updated' && _isPairedMachineUid(ev.senderUserId)) {
      final target = _findSession(payload, senderUid: ev.senderUserId);
      final newTitle = (payload['title'] ?? '').toString();
      if (target != null && newTitle.isNotEmpty) {
        target.title = newTitle;
        _scheduleSaveWorkspaceCache();
        _emitChange();
      }
      return;
    }

    if (kind == 'connector.updated') {
      _updateTimers.remove(ev.senderUserId)?.cancel();
      final ok = payload['ok'] == true;
      final msg = (payload['message'] ?? (ok ? '更新完成' : '更新失败')).toString();
      for (final m in machines) {
        if (m.nodeUid == ev.senderUserId) {
          m.updating = false;
          m.updateStatus = msg;
          if (ok) m.updateAvailable = false;
        }
      }
      statusBanner = msg;
      _emitChange();
      if (ok && ev.senderUserId.isNotEmpty) {
        final targetUid = ev.senderUserId;
        for (final delaySec in const [4, 10]) {
          Timer(Duration(seconds: delaySec), () {
            if (!isSignedIn) return;
            _sdk.sendCustom(
              toUid: targetUid,
              envelope: {
                'v': 1,
                'kind': 'node.sync',
                'id': 'sync_post_update_${DateTime.now().millisecondsSinceEpoch}',
              },
            );
          });
        }
      }
      return;
    }

    if (kind == 'tool.launched') {
      final tool = (payload['tool'] ?? '').toString();
      final ok = payload['ok'] == true;
      final msg = (payload['message'] ?? (ok ? '已在电脑端启动软件' : '启动失败')).toString();
      if (tool.isNotEmpty) {
        _launchTimers.remove(tool)?.cancel();
        _launchingTools.remove(tool);
      }
      statusBanner = msg;
      _emitChange();
      if (ok) {
        Timer(const Duration(seconds: 3), () {
          if (isPaired && relayReady) syncNode(silent: true);
        });
      }
      return;
    }

    if (kind == 'tool.login_started') {
      final tool = (payload['tool'] ?? '').toString();
      final ok = payload['ok'] == true;
      final msg = (payload['message'] ?? (ok ? '已在电脑端发起登录授权，请在浏览器点授权' : '发起授权失败')).toString();
      if (tool.isNotEmpty) {
        _loginTimers.remove(tool)?.cancel();
        _loggingInTools.remove(tool);
      }
      statusBanner = msg;
      _emitChange();
      if (ok) {
        Timer(const Duration(seconds: 5), () {
          if (isPaired && relayReady) syncNode(silent: true);
        });
      }
      return;
    }

    if (kind == 'fs.file') {
      final reqId = (payload['req_id'] ?? '').toString();
      final file = RemoteFileContent(
        ok: payload['ok'] == true,
        path: (payload['path'] ?? '').toString(),
        name: (payload['name'] ?? '').toString(),
        sizeBytes: (payload['size_bytes'] as num?)?.toInt() ?? 0,
        truncated: payload['truncated'] == true,
        isBinary: payload['is_binary'] == true,
        mime: (payload['mime'] ?? '').toString(),
        contentBase64: (payload['content_base64'] ?? '').toString(),
        previewCompressed: payload['preview_compressed'] == true,
        content: (payload['content'] ?? '').toString(),
        error: (payload['error'] ?? '').toString(),
      );
      final waiter = _fileReadPending.remove(reqId);
      if (waiter != null && !waiter.isCompleted) {
        waiter.complete(file);
      }
      return;
    }

    if (kind == 'fs.entries') {
      final reqId = (payload['req_id'] ?? '').toString();
      final dirsRaw = payload['dirs'];
      final dirs = <RemoteDirEntry>[];
      if (dirsRaw is List) {
        for (final item in dirsRaw) {
          if (item is Map<String, dynamic>) {
            final name = (item['name'] ?? '').toString();
            final path = (item['path'] ?? '').toString();
            if (name.isNotEmpty && path.isNotEmpty) {
              dirs.add(RemoteDirEntry(name: name, path: path));
            }
          }
        }
      }
      final listing = RemoteDirListing(
        os: (payload['os'] ?? 'macos').toString(),
        sep: (payload['sep'] ?? '/').toString(),
        home: (payload['home'] ?? '').toString(),
        path: (payload['path'] ?? '').toString(),
        parent: (payload['parent'] ?? '').toString(),
        dirs: dirs,
        ok: payload['ok'] != false,
        error: (payload['error'] ?? '').toString(),
      );
      final waiter = _fsPending.remove(reqId);
      if (waiter != null && !waiter.isCompleted) {
        waiter.complete(listing);
      } else if (_fsPending.isNotEmpty) {
        final firstKey = _fsPending.keys.first;
        final w = _fsPending.remove(firstKey);
        if (w != null && !w.isCompleted) w.complete(listing);
      }
      return;
    }

    if (kind == 'session.deleted' && _isPairedMachineUid(ev.senderUserId)) {
      final sid = (payload['session_id'] ?? '').toString();
      final rsid = (payload['runtime_session_id'] ?? '').toString();
      sessions.removeWhere(
        (s) =>
            (s.machineUid.isEmpty || s.machineUid == ev.senderUserId) &&
            ((sid.isNotEmpty && s.localId == sid) ||
                (rsid.isNotEmpty && s.runtimeSessionId == rsid)),
      );
      if (activeSession != null && !sessions.contains(activeSession)) {
        activeSession = null;
      }
      _scheduleSaveWorkspaceCache();
      _emitChange();
      return;
    }

    if (kind == 'error') {
      final target = _findSession(payload, senderUid: ev.senderUserId);
      final code = (payload['code'] ?? '').toString();
      final msg = (payload['message'] ?? payload['code'] ?? '未知错误').toString();
      final hint = (payload['fix_hint'] ?? '').toString();
      if (pairState == PairState.connecting &&
          ev.senderUserId == _pendingPairUid &&
          (code == 'PAIR_CODE_INVALID' ||
              code == 'PAIR_CODE_ROTATED' ||
              code == 'ALREADY_PAIRED')) {
        _pairTimer?.cancel();
        _pairTimer = null;
        _pairRejectPollTimer?.cancel();
        _pairRejectPollTimer = null;
        _pendingPairUid = null;
        busy = false;
        pairState = PairState.failed;
        if (code == 'PAIR_CODE_ROTATED') {
          pairMessage = '配对码错误或已过期，电脑端已自动换新码，请重新查看后输入。';
        } else if (code == 'ALREADY_PAIRED') {
          pairMessage = '该电脑已绑定其他账号。请在电脑终端执行 agent-pocket unpair && agent-pocket restart 后重新连接。';
        } else {
          pairMessage = '配对码错误或已过期，请核对电脑端显示的 6 位配对码后重试。';
        }
        statusBanner = pairMessage;
        _emitChange();
        return;
      }
      busy = false;
      syncing = false;
      _syncTimeoutTimer?.cancel();
      if (code == 'AUTH_REQUIRED' || code == 'TOOL_NOT_READY') {
        statusBanner = hint.isEmpty ? '需要先完成工具授权：$msg' : '$msg\n👉 $hint';
      } else {
        statusBanner = hint.isEmpty ? '错误: $msg' : '错误: $msg（$hint）';
      }
      if (code == 'UNAUTHORIZED_OWNER') {
        for (final m in machines) {
          if (m.nodeUid == ev.senderUserId) {
            m.unauthorized = true;
            m.online = true;
          }
        }
        unawaited(_saveMachinesToPrefs());
        if (selectedMachineFilter == 'all' ||
            selectedMachineFilter == ev.senderUserId ||
            pairedNodeUid == ev.senderUserId) {
          lastSyncLabel = '无权访问（需重新配对）';
        }
      }
      if (target != null) {
        _markSessionOutgoingDelivered(target);
        target.running = false;
        target.loadingHistory = false;
        target.messages.add(ChatEntry(kind: MessageKind.error, text: statusBanner));
        _scheduleSaveWorkspaceCache();
      }
      _emitChange();
    }
  }

  bool _applySessionMetaFromPayload(
    PocketSession target,
    Map<String, dynamic> payload,
  ) {
    var changed = false;
    final model = (payload['model'] ?? '').toString().trim();
    if (model.isNotEmpty && target.model != model) {
      target.model = model;
      changed = true;
    }
    final permMode = (payload['permission_mode'] ?? '').toString().trim();
    if (permMode.isNotEmpty && target.permissionMode != permMode) {
      target.permissionMode = permMode;
      changed = true;
    }
    return changed;
  }
}
