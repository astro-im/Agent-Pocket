part of '../src/pocket_controller.dart';

extension PocketIncomingHandlerExtension on PocketController {
  bool _isPairedMachineUid(String uid) =>
      uid.isNotEmpty &&
      (uid == pairedNodeUid || machines.any((m) => m.nodeUid == uid));

  void _onIncomingCustom(CustomMessageEvent ev) async {
    if (ev.senderUserId == phoneUid) {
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
      _parseTools(payload['tools'], machineUid: ev.senderUserId);
      _parseProjects(payload['projects'], machineUid: ev.senderUserId);
      _mergeRemoteSessions(payload['sessions'], ev.senderUserId, pairedHostName!, true);
      await _saveMachinesToPrefs();
      busy = false;
      syncing = false;
      _syncTimeoutTimer?.cancel();
      lastSyncLabel = '刚同步';
      statusBanner = '已连接 $pairedHostName';
      _scheduleSaveWorkspaceCache(immediate: true);
      _emitChange();
      return;
    }

    if (kind == 'node.meta' && _isPairedMachineUid(ev.senderUserId)) {
      final sig = (payload['sig'] ?? '').toString();
      final unchanged = payload['unchanged'] == true;
      _traceLog('sync', 'recv node.meta from=${ev.senderUserId} unchanged=$unchanged');
      final host = (payload['host'] ?? pairedHostName ?? ev.senderUserId).toString();
      for (final m in machines) {
        if (m.nodeUid == ev.senderUserId) {
          m.unauthorized = false;
          m.online = true;
          if (sig.isNotEmpty) m.metaSig = sig;
        }
      }
      _applyMachineMeta(ev.senderUserId, payload);
      final effectiveName = _machineNameForUid(ev.senderUserId);
      final displayHost = effectiveName.isNotEmpty ? effectiveName : host;
      if (ev.senderUserId == pairedNodeUid) {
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
        if (sid.isNotEmpty) target.runtimeSessionId = sid;
        _applySessionMetaFromPayload(target, payload);
        _markSessionOutgoingDelivered(target);
        target.running = true;
        target.messages.add(ChatEntry(
          kind: MessageKind.status,
          text: '已受理（$mode · 等待电脑 Agent 回复中...）',
        ));
        _scheduleSaveWorkspaceCache();
        _emitChange();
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
        final cleanPreview = stripMarkdownForPreview(md);
        target.lastPreview = cleanPreview.length > 60
            ? '${cleanPreview.substring(0, 60)}...'
            : cleanPreview;
        target.updatedAt = '刚刚';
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
        _notifyNewReply(target, md);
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
            updatedAt: '刚刚',
          );
          sessions.insert(0, target);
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
          _notifyNewReply(target, md.isEmpty ? '电脑端会话有新进展' : md);
        }
        _scheduleSaveWorkspaceCache();
        _emitChange();
        if (!silent &&
            activeSession == target &&
            !target.messages.any((m) => m.streaming)) {
          unawaited(_requestSessionHistory(target, showLoading: false));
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

  String _machineNameForUid(String uid) {
    if (uid.isEmpty) return pairedHostName ?? '';
    for (final m in machines) {
      if (m.nodeUid == uid && m.displayName.isNotEmpty) return m.displayName;
    }
    if (uid == pairedNodeUid && (pairedHostName ?? '').isNotEmpty) {
      return pairedHostName!;
    }
    return uid;
  }

  void _parseTools(dynamic raw, {String? machineUid}) {
    if (raw is List) {
      final parsed = raw
          .whereType<Map<String, dynamic>>()
          .map(ToolBadge.fromJson)
          .toList();
      final uid = (machineUid != null && machineUid.isNotEmpty)
          ? machineUid
          : (pairedNodeUid ?? '');
      if (uid.isNotEmpty) {
        _toolsByMachine[uid] = parsed;
      }
      if (uid.isEmpty || uid == pairedNodeUid) {
        tools = parsed;
      }
    }
  }

  void _parseProjects(dynamic raw, {String? machineUid}) {
    if (raw is List) {
      final parsed = raw
          .whereType<Map<String, dynamic>>()
          .map(ProjectItem.fromJson)
          .toList();
      final uid = (machineUid != null && machineUid.isNotEmpty)
          ? machineUid
          : (pairedNodeUid ?? '');
      if (uid.isNotEmpty) {
        _projectsByMachine[uid] = parsed;
      }
      if (uid.isEmpty || uid == pairedNodeUid) {
        projects = parsed;
      }
    }
  }

  void _mergeRemoteSessions(
    dynamic raw, [
    String machineUid = '',
    String machineName = '',
    bool pruneMissing = false,
  ]) {
    _mergeRemoteSessionsInternal(
      raw,
      machineUid: machineUid,
      machineName: machineName,
      pruneMissing: pruneMissing,
    );
  }

  void _mergeRemoteSessionsInternal(
    dynamic raw, {
    String machineUid = '',
    String machineName = '',
    bool pruneMissing = false,
    String pruneProjectPath = '',
  }) {
    if (raw is! List) return;
    final existingByKey = <String, PocketSession>{};
    for (final s in sessions) {
      if (s.runtimeSessionId.isNotEmpty) {
        existingByKey['${s.machineUid}:${s.toolId}:${s.runtimeSessionId}'] = s;
      }
    }
    final effUid = machineUid.isNotEmpty ? machineUid : (pairedNodeUid ?? '');
    final effName = machineName.isNotEmpty ? machineName : (pairedHostName ?? effUid);
    final seenKeys = <String>{};
    for (final item in raw) {
      if (item is! Map<String, dynamic>) continue;
      final tool = (item['tool_id'] ?? '').toString();
      final rsid = (item['runtime_session_id'] ?? '').toString();
      if (tool.isEmpty || rsid.isEmpty) continue;
      final title = (item['title'] ?? rsid).toString();
      final pName = (item['project_name'] ?? '').toString();
      final pPath = (item['project_path'] ?? '').toString();
      final updated = (item['updated_at'] ?? '').toString();
      final status = (item['status'] ?? '').toString();
      final model = (item['model'] ?? '').toString();
      final permMode = (item['permission_mode'] ?? '').toString();
      final key = '$effUid:$tool:$rsid';
      seenKeys.add(key);
      var existing = existingByKey[key];
      if (existing == null && effUid.isNotEmpty) {
        existing = existingByKey[':$tool:$rsid'];
        if (existing != null) {
          existing.machineUid = effUid;
          existing.machineName = effName;
          existingByKey[key] = existing;
        }
      }
      if (existing != null) {
        if (title.isNotEmpty) existing.title = title;
        if (pName.isNotEmpty) existing.projectName = pName;
        if (pPath.isNotEmpty) existing.cwd = pPath;
        if (model.isNotEmpty) existing.model = model;
        if (permMode.isNotEmpty) existing.permissionMode = permMode;
        final shortUpd = _shortTime(updated);
        if (shortUpd.isNotEmpty) existing.updatedAt = shortUpd;
        final isRunning = status == 'RUN_STATE_RUNNING';
        if (item['has_pending_approval'] == false) {
          final resolvedDecision = existing.permissionMode == 'auto'
              ? 'auto_handled'
              : 'handled_on_desktop';
          if (_markPendingApprovalsResolved(
            existing,
            decision: resolvedDecision,
          )) {
            _recordAutoResolvedHintIfNeeded(
              existing,
              decision: resolvedDecision,
            );
          }
        }
        if (tool == 'antigravity' && status.isNotEmpty && !isRunning) {
          _markPendingApprovalsResolved(existing);
          _markPendingQuestionsResolved(existing);
        }
        existing.running =
            isRunning && !existing.hasPendingApproval && !existing.hasUnansweredQuestion;
        continue;
      }
      final created = PocketSession(
        localId: 'r_${tool}_$rsid',
        runtimeSessionId: rsid,
        machineUid: effUid,
        machineName: effName,
        toolId: tool,
        projectName: pName,
        cwd: pPath,
        title: title,
        updatedAt: _shortTime(updated),
        running: status == 'RUN_STATE_RUNNING',
        model: model,
        permissionMode: permMode,
      );
      existingByKey[key] = created;
      sessions.add(created);
    }

    final normPruneProj = ProjectFilterGroup.normalizePath(pruneProjectPath);
    if (normPruneProj.isNotEmpty) {
      _projectLoadedSessionKeys.addAll(seenKeys);
    }

    // Prune sessions that were deleted/archived on this computer since last sync.
    if (pruneMissing && effUid.isNotEmpty) {
      final activeProjKey = activeProjectFilterKey;
      sessions.removeWhere((s) {
        if (s.machineUid != effUid) return false;
        if (s.runtimeSessionId.isEmpty) return false;
        if (s.running) return false;
        final key = '${s.machineUid}:${s.toolId}:${s.runtimeSessionId}';
        if (seenKeys.contains(key)) return false;
        // Preserve on-demand project sessions for the active project filter until
        // the follow-up sessions.list.ack prunes that project authoritatively.
        if (activeProjKey != ProjectFilterGroup.allKey &&
            s.projectGroupKey == activeProjKey &&
            _projectLoadedSessionKeys.contains(key)) {
          return false;
        }
        return true;
      });
      if (activeSession != null && !sessions.contains(activeSession)) {
        activeSession = null;
      }
    } else if (normPruneProj.isNotEmpty && effUid.isNotEmpty) {
      sessions.removeWhere((s) {
        if (s.machineUid != effUid) return false;
        if (s.runtimeSessionId.isEmpty) return false;
        if (s.running) return false;
        if (s.normalizedProjectPath != normPruneProj) return false;
        final key = '${s.machineUid}:${s.toolId}:${s.runtimeSessionId}';
        return !seenKeys.contains(key);
      });
      if (activeSession != null && !sessions.contains(activeSession)) {
        activeSession = null;
      }
    }

    // Keep most recently updated sessions on top.
    sessions.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
  }

  int? _parseMessageSeq(Map<String, dynamic> payload) {
    final raw = payload['message_seq'];
    if (raw is int) return raw;
    if (raw is num) return raw.toInt();
    if (raw is String) return int.tryParse(raw);
    return null;
  }

  void _applyAssistantStreamEntry(
    PocketSession target, {
    required String text,
    required int? seq,
    required bool streaming,
    String messageId = '',
    bool isDesktopNotify = false,
  }) {
    ChatEntry? streamingEntry;
    for (int i = target.messages.length - 1; i >= 0; --i) {
      if (target.messages[i].streaming) {
        streamingEntry = target.messages[i];
        break;
      }
    }
    if (streamingEntry != null) {
      if (seq == null ||
          streamingEntry.streamSeq == null ||
          streamingEntry.streamSeq == seq) {
        streamingEntry.text = text;
        streamingEntry.streaming = streaming;
        if (seq != null) streamingEntry.streamSeq = seq;
        if (!streaming && messageId.isNotEmpty) {
          streamingEntry.messageId = messageId;
        }
        return;
      }
      if (seq > streamingEntry.streamSeq!) {
        streamingEntry.streaming = false;
      }
    }

    ChatEntry? lastAssistant;
    for (int i = target.messages.length - 1; i >= 0; --i) {
      final entry = target.messages[i];
      if (entry.kind == MessageKind.user) break;
      if (entry.kind == MessageKind.assistant) {
        lastAssistant ??= entry;
        if (seq != null && entry.streamSeq == seq) {
          final isUnrelatedDesktopCollision = isDesktopNotify &&
              !entry.streaming &&
              entry.text != text &&
              !text.startsWith(entry.text) &&
              !entry.text.startsWith(text);
          if (!isUnrelatedDesktopCollision) {
            entry.text = text;
            entry.streaming = streaming;
            if (!streaming && messageId.isNotEmpty) {
              entry.messageId = messageId;
            }
            return;
          }
        }
      }
    }

    if (lastAssistant != null &&
        lastAssistant.text == text &&
        (seq == null || lastAssistant.streamSeq == null)) {
      if (seq != null) lastAssistant.streamSeq = seq;
      if (!streaming &&
          messageId.isNotEmpty &&
          lastAssistant.messageId.isEmpty) {
        lastAssistant.messageId = messageId;
      }
      return;
    }

    _insertStreamEntryOrdered(
      target,
      ChatEntry(
        kind: MessageKind.assistant,
        text: text,
        streaming: streaming,
        streamSeq: seq,
        messageId: streaming ? '' : messageId,
      ),
    );
  }

  void _insertStreamEntryOrdered(PocketSession target, ChatEntry entry) {
    final seq = entry.streamSeq;
    if (seq != null) {
      int insertIdx = target.messages.length;
      for (int i = target.messages.length - 1; i >= 0; --i) {
        final cur = target.messages[i];
        if (cur.kind == MessageKind.user) break;
        if (cur.kind == MessageKind.assistant &&
            cur.streamSeq != null &&
            cur.streamSeq! > seq) {
          insertIdx = i;
        }
      }
      if (insertIdx < target.messages.length) {
        target.messages.insert(insertIdx, entry);
        return;
      }
    }
    target.messages.add(entry);
  }

  String _shortTime(String iso) {
    final trimmed = iso.trim();
    if (trimmed.isEmpty) return '';
    final parsed = DateTime.tryParse(trimmed);
    if (parsed != null) {
      final local = parsed.toLocal();
      String two(int n) => n < 10 ? '0$n' : '$n';
      return '${two(local.month)}-${two(local.day)} ${two(local.hour)}:${two(local.minute)}';
    }
    if (trimmed.length >= 16) {
      return '${trimmed.substring(5, 10)} ${trimmed.substring(11, 16)}';
    }
    return trimmed;
  }

}
