part of '../src/pocket_controller.dart';

extension PocketIncomingHandlerExtension on PocketController {
  bool _isPairedMachineUid(String uid) =>
      uid.isNotEmpty &&
      (uid == pairedNodeUid || machines.any((m) => m.nodeUid == uid));

  void _onIncomingCustom(CustomMessageEvent ev) async {
    if (ev.senderUserId == phoneUid) {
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

    if (kind == 'pair.meta' && ev.senderUserId == _pendingPairUid) {
      pairedHostName = (payload['host'] ?? ev.senderUserId).toString();
      pairMessage = '校验通过（$pairedHostName），正在确认绑定…';
      statusBanner = pairMessage;
      _armPairTimeout(_pendingPairUid!, seconds: 12);
      _emitChange();
      await _sdk.sendCustom(
        toUid: _pendingPairUid!,
        envelope: {
          'v': 1,
          'kind': 'pair.confirm',
          'id': 'confirm_${DateTime.now().millisecondsSinceEpoch}',
          'code': _pendingPairCode ?? '',
          'owner_pub': 'ed25519_flutter_sim',
        },
      );
      return;
    }

    if (kind == 'pair.ack' && ev.senderUserId == _pendingPairUid) {
      _pairTimer?.cancel();
      _pairTimer = null;
      _pendingPairUid = null;
      _pendingPairCode = null;
      pairState = PairState.idle;
      pairMessage = '';
      final host = (payload['host'] ?? ev.senderUserId).toString();
      final existing = machines.where((m) => m.nodeUid == ev.senderUserId);
      if (existing.isNotEmpty) {
        existing.first.hostName = host;
        existing.first.online = true;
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
      pairedNodeUid = ev.senderUserId;
      pairedHostName = host;
      _parseTools(payload['tools']);
      _parseProjects(payload['projects']);
      _mergeRemoteSessions(payload['sessions'], ev.senderUserId, host, true);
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

    if (kind == 'node.sync' && _isPairedMachineUid(ev.senderUserId)) {
      final host = (payload['host'] ?? pairedHostName ?? ev.senderUserId).toString();
      _applyMachineMeta(ev.senderUserId, payload);
      if (ev.senderUserId == pairedNodeUid) {
        pairedHostName = host;
        _parseTools(payload['tools']);
        _parseProjects(payload['projects']);
      }
      _mergeRemoteSessions(payload['sessions'], ev.senderUserId, host, true);
      unawaited(_saveMachinesToPrefs());
      _scheduleSaveWorkspaceCache();
      syncing = false;
      _syncTimeoutTimer?.cancel();
      lastSyncLabel = '刚同步';
      statusBanner = '已在线 · $host';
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
        _historyTimers.remove(target.localId)?.cancel();
        target.loadingHistory = false;
        final hasLocalStreaming = target.messages.any((m) => m.streaming);
        if (rawMsgs is List && (!hasLocalStreaming || target.messages.isEmpty)) {
          final keepPendingQuestion = payload['has_pending_question'] == true;
          final keepPendingApproval = payload['has_pending_approval'] == true;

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
              if (text.trim().isEmpty) continue;
              parsed.add(ChatEntry(
                kind: role == 'user' ? MessageKind.user : MessageKind.assistant,
                text: text,
              ));
            }
          }
          if (parsed.isNotEmpty ||
              payload.containsKey('has_pending_question') ||
              payload.containsKey('has_pending_approval')) {
            target.messages
              ..clear()
              ..addAll(parsed)
              ..addAll(preservedPending);
            target.needsAttention = preservedPending.isNotEmpty;
            _scheduleSaveWorkspaceCache();
          }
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
      if (target != null && md.isNotEmpty) {
        if (sid.isNotEmpty) target.runtimeSessionId = sid;
        ChatEntry? streamingEntry;
        for (int i = target.messages.length - 1; i >= 0; --i) {
          if (target.messages[i].streaming) {
            streamingEntry = target.messages[i];
            break;
          }
        }
        if (streamingEntry != null) {
          streamingEntry.text = md;
        } else {
          target.messages.add(ChatEntry(
            kind: MessageKind.assistant,
            text: md,
            streaming: true,
          ));
        }
        _scheduleSaveWorkspaceCache();
        _emitChange();
      }
      return;
    }

    if (kind == 'stream.final' && _isPairedMachineUid(ev.senderUserId)) {
      final target = _findSession(payload, senderUid: ev.senderUserId);
      final md = (payload['markdown'] ?? '').toString();
      final sid = (payload['runtime_session_id'] ?? '').toString();
      if (target != null) {
        if (sid.isNotEmpty) target.runtimeSessionId = sid;
        target.running = false;
        ChatEntry? streamingEntry;
        for (int i = target.messages.length - 1; i >= 0; --i) {
          if (target.messages[i].streaming) {
            streamingEntry = target.messages[i];
            break;
          }
        }
        if (streamingEntry != null) {
          streamingEntry.text = md;
          streamingEntry.streaming = false;
          if (ev.messageId.isNotEmpty) streamingEntry.messageId = ev.messageId;
        } else {
          // Avoid duplicate assistant bubble only if no user message came after it
          ChatEntry? lastAssistant;
          for (int i = target.messages.length - 1; i >= 0; --i) {
            final k = target.messages[i].kind;
            if (k == MessageKind.user) break;
            if (k == MessageKind.assistant) {
              lastAssistant = target.messages[i];
              break;
            }
          }
          if (lastAssistant == null || lastAssistant.text != md) {
            target.messages.add(ChatEntry(
              kind: MessageKind.assistant,
              text: md,
              messageId: ev.messageId,
            ));
          } else if (ev.messageId.isNotEmpty && lastAssistant.messageId.isEmpty) {
            lastAssistant.messageId = ev.messageId;
          }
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
        target.running = false;
        if (md.isNotEmpty && target.messages.isNotEmpty) {
          ChatEntry? lastAssistant;
          for (int i = target.messages.length - 1; i >= 0; --i) {
            if (target.messages[i].kind == MessageKind.assistant) {
              lastAssistant = target.messages[i];
              break;
            }
          }
          if (lastAssistant == null || lastAssistant.text != md) {
            target.messages.add(ChatEntry(kind: MessageKind.assistant, text: md));
          }
        }
        _notifyNewReply(target, md.isEmpty ? '电脑端会话有新进展' : md);
        _scheduleSaveWorkspaceCache();
        _emitChange();
        if (activeSession == target && !target.running) {
          unawaited(_requestSessionHistory(target, showLoading: false));
        }
      }
      return;
    }

    if (kind == 'approval.request' && _isPairedMachineUid(ev.senderUserId)) {
      var target = _findSessionExact(payload, senderUid: ev.senderUserId) ??
          _findSession(payload, senderUid: ev.senderUserId);
      if (target == null) {
        final tool = (payload['tool'] ?? 'antigravity').toString();
        final rsid = (payload['runtime_session_id'] ?? '').toString();
        if (rsid.isNotEmpty) {
          target = PocketSession(
            localId: 'r_${tool}_$rsid',
            runtimeSessionId: rsid,
            machineUid: ev.senderUserId,
            machineName: _machineNameForUid(ev.senderUserId),
            toolId: tool,
            projectName: (payload['project_name'] ?? tool).toString(),
            cwd: (payload['project_path'] ?? '').toString(),
            title: (payload['title'] ?? rsid).toString(),
            updatedAt: '刚刚',
          );
          sessions.insert(0, target);
        }
      }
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
            final entry = ChatEntry(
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
            );
            target.messages.add(entry);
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
      return;
    }

    if (kind == 'approval.ack' && _isPairedMachineUid(ev.senderUserId)) {
      final target = _findSessionExact(payload, senderUid: ev.senderUserId) ??
          _findSession(payload, senderUid: ev.senderUserId);
      final approvalId = (payload['approval_id'] ?? '').toString();
      final decision = (payload['decision'] ?? '').toString();
      if (target != null && approvalId.isNotEmpty) {
        for (final m in target.messages) {
          if (m.kind == MessageKind.approval && m.approvalId == approvalId) {
            m.approvalDecision ??= decision;
          }
        }
        _scheduleSaveWorkspaceCache(immediate: true);
        _emitChange();
      }
      return;
    }

    if (kind == 'question.request' && _isPairedMachineUid(ev.senderUserId)) {
      var target = _findSessionExact(payload, senderUid: ev.senderUserId) ??
          _findSession(payload, senderUid: ev.senderUserId);
      if (target == null) {
        final tool = (payload['tool'] ?? 'antigravity').toString();
        final rsid = (payload['runtime_session_id'] ?? '').toString();
        if (rsid.isNotEmpty) {
          target = PocketSession(
            localId: 'r_${tool}_$rsid',
            runtimeSessionId: rsid,
            machineUid: ev.senderUserId,
            machineName: _machineNameForUid(ev.senderUserId),
            toolId: tool,
            projectName: (payload['project_name'] ?? tool).toString(),
            cwd: (payload['project_path'] ?? '').toString(),
            title: (payload['title'] ?? rsid).toString(),
            updatedAt: '刚刚',
          );
          sessions.insert(0, target);
        }
      }
      final canReply = payload['can_reply_remotely'] != false;
      final dataObj = payload['data'];
      if (target != null && dataObj is Map<String, dynamic>) {
        target.running = false;
        target.loadingHistory = false;
        target.needsAttention = true;
        final qs = dataObj['questions'];
        if (qs is List && qs.isNotEmpty) {
          String firstQ = '';
          bool addedAny = false;
          for (final item in qs) {
            if (item is Map<String, dynamic>) {
              final qText =
                  (item['question'] ?? item['title'] ?? item['header'] ?? '请选择一项').toString();
              if (firstQ.isEmpty) firstQ = qText;
              final opts = <String>[];
              if (item['options'] is List) {
                for (final o in (item['options'] as List)) {
                  if (o is Map) {
                    final label = (o['label'] ?? o['title'] ?? o['value'] ?? '').toString().trim();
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
              final isMulti = item['is_multi_select'] == true || item['multi_select'] == true;
              final allowCustom = item['allow_custom'] != false;
              final dup = target.messages.any(
                (m) =>
                    m.kind == MessageKind.question &&
                    m.selectedOption == null &&
                    m.text == qText,
              );
              if (!dup) {
                addedAny = true;
                target.messages.add(ChatEntry(
                  kind: MessageKind.question,
                  text: qText,
                  options: opts,
                  canReplyRemotely: canReply,
                  isMultiSelect: isMulti,
                  allowCustom: allowCustom,
                ));
              }
            }
          }
          if (addedAny) {
            _notifyNewReply(target, firstQ, isQuestion: true);
          }
          _scheduleSaveWorkspaceCache(immediate: true);
          _emitChange();
        }
      }
      return;
    }

    if (kind == 'cli.event' && _isPairedMachineUid(ev.senderUserId)) {
      final target = _findSession(payload, senderUid: ev.senderUserId);
      final code = payload['exit_code'];
      final out = (payload['output'] ?? '').toString();
      if (target != null) {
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
      if (pairState == PairState.connecting ||
          code == 'PAIR_CODE_INVALID' ||
          code == 'ALREADY_PAIRED') {
        _pairTimer?.cancel();
        _pendingPairUid = null;
        _pendingPairCode = null;
        pairState = PairState.failed;
        if (code == 'PAIR_CODE_INVALID') {
          final rotated = payload['rotated'] == true;
          pairMessage = rotated
              ? '配对码错误或已过期，电脑端已自动换新码，请重新查看后输入。'
              : '配对码错误或已过期，请核对电脑端显示的 6 位配对码后重试。';
        } else if (code == 'ALREADY_PAIRED') {
          pairMessage = '该电脑已绑定其他账号。请在电脑终端执行 agent-pocket unpair 后重新连接。';
        } else {
          pairMessage = hint.isEmpty ? msg : '$msg（$hint）';
        }
        statusBanner = pairMessage;
      } else if (code == 'AUTH_REQUIRED' || code == 'TOOL_NOT_READY') {
        statusBanner = hint.isEmpty ? '需要先完成工具授权：$msg' : '$msg\n👉 $hint';
      } else {
        statusBanner = hint.isEmpty ? '错误: $msg' : '错误: $msg（$hint）';
      }
      if (code == 'UNAUTHORIZED_OWNER') {
        lastSyncLabel = '无权访问（需重新配对）';
      }
      if (target != null) {
        target.running = false;
        target.loadingHistory = false;
        target.messages.add(ChatEntry(kind: MessageKind.error, text: statusBanner));
        _scheduleSaveWorkspaceCache();
      }
      _emitChange();
    }
  }

  String _machineNameForUid(String uid) {
    if (uid.isEmpty) return pairedHostName ?? '';
    for (final m in machines) {
      if (m.nodeUid == uid && m.hostName.isNotEmpty) return m.hostName;
    }
    if (uid == pairedNodeUid && (pairedHostName ?? '').isNotEmpty) {
      return pairedHostName!;
    }
    return uid;
  }

  void _parseTools(dynamic raw) {
    if (raw is List) {
      tools = raw
          .whereType<Map<String, dynamic>>()
          .map(ToolBadge.fromJson)
          .toList();
    }
  }

  void _parseProjects(dynamic raw) {
    if (raw is List) {
      projects = raw
          .whereType<Map<String, dynamic>>()
          .map(ProjectItem.fromJson)
          .toList();
    }
  }

  void _mergeRemoteSessions(
    dynamic raw, [
    String machineUid = '',
    String machineName = '',
    bool pruneMissing = false,
  ]) {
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
        existing.running = status == 'RUN_STATE_RUNNING';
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

    // Prune sessions that were deleted/archived on this computer since last sync.
    if (pruneMissing && effUid.isNotEmpty) {
      sessions.removeWhere((s) {
        if (s.machineUid != effUid) return false;
        if (s.runtimeSessionId.isEmpty) return false;
        if (s.running) return false;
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
