part of '../src/pocket_controller.dart';

/// Workspace payload parsing, remote session merging, stream ordering, and
/// local-media reattachment helpers used by incoming message handlers.
extension PocketWorkspaceSyncParserExtension on PocketController {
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

  /// Re-attaches locally cached outgoing image/video attachments onto
  /// desktop `session.history` user messages (which only store text + injected
  /// `[附件]` paths) so user-sent media stays visible after history refreshes.
  void _reattachLocalMediaToHistory(
    List<ChatEntry> existing,
    List<ChatEntry> parsed,
  ) {
    final localWithMedia = existing
        .where((m) => m.kind == MessageKind.user && m.attachments.isNotEmpty)
        .toList();
    if (localWithMedia.isEmpty) return;

    final used = <int>{};
    for (int i = 0; i < parsed.length; i++) {
      final remote = parsed[i];
      if (remote.kind != MessageKind.user || remote.attachments.isNotEmpty) {
        continue;
      }
      final rawText = remote.text;
      final markerIdx = rawText.indexOf('[附件]');
      final hasMarker = markerIdx >= 0;
      String cleanRemoteText = hasMarker
          ? rawText.substring(0, markerIdx).trim()
          : rawText.trim();
      if (cleanRemoteText == '请查看我发送的附件') {
        cleanRemoteText = '';
      }

      int matchIdx = -1;
      if (hasMarker) {
        final attSection = rawText.substring(markerIdx);
        for (int j = 0; j < localWithMedia.length; j++) {
          if (used.contains(j)) continue;
          final matchedByName = localWithMedia[j].attachments.any(
            (a) => a.name.isNotEmpty && attSection.contains(a.name),
          );
          if (matchedByName) {
            matchIdx = j;
            break;
          }
        }
      }
      if (matchIdx < 0) {
        for (int j = 0; j < localWithMedia.length; j++) {
          if (used.contains(j)) continue;
          final localText = localWithMedia[j].text.trim();
          if (localText == cleanRemoteText &&
              (hasMarker || localText.isNotEmpty)) {
            matchIdx = j;
            break;
          }
        }
      }
      if (matchIdx >= 0) {
        used.add(matchIdx);
        final local = localWithMedia[matchIdx];
        parsed[i] = ChatEntry(
          kind: remote.kind,
          text: hasMarker ? local.text : remote.text,
          attachments: List<ChatAttachment>.from(local.attachments),
          status: remote.status,
          clientNonce: local.clientNonce,
        );
      }
    }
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
        _applyRemoteUpdatedAt(existing, updated);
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
        updatedAtMs: _parseUpdatedAtMs(updated),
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

    // Keep most recently updated sessions on top by true epoch timestamp.
    _sortSessionsByRecent();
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

  int _parseUpdatedAtMs(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return 0;
    final parsed = DateTime.tryParse(trimmed);
    if (parsed != null) return parsed.millisecondsSinceEpoch;
    final numeric = int.tryParse(trimmed);
    if (numeric != null && numeric > 0) {
      return numeric > 100000000000 ? numeric : numeric * 1000;
    }
    return 0;
  }

  void _applyRemoteUpdatedAt(PocketSession session, String raw) {
    final ms = _parseUpdatedAtMs(raw);
    final shortUpd = _shortTime(raw);
    if (ms > 0) {
      session.updatedAtMs = ms;
      if (shortUpd.isNotEmpty) session.updatedAt = shortUpd;
    } else if (shortUpd.isNotEmpty && session.updatedAt.isEmpty) {
      session.updatedAt = shortUpd;
    }
  }

  void _sortSessionsByRecent() {
    sessions.sort((a, b) {
      final cmp = b.updatedAtMs.compareTo(a.updatedAtMs);
      if (cmp != 0) return cmp;
      return b.updatedAt.compareTo(a.updatedAt);
    });
  }

  int _resolveIncomingEventTimeMs(
    Map<String, dynamic> payload,
    CustomMessageEvent ev,
  ) {
    final payloadMs = _parseUpdatedAtMs((payload['updated_at'] ?? '').toString());
    if (payloadMs > 0) return payloadMs;
    if (ev.createdAtMs > 0) return ev.createdAtMs;
    return DateTime.now().millisecondsSinceEpoch;
  }

  String _formatEventTimeLabel(int epochMs) {
    if (epochMs <= 0) return '刚刚';
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    if ((nowMs - epochMs).abs() < 2 * 60 * 1000) return '刚刚';
    final local = DateTime.fromMillisecondsSinceEpoch(epochMs).toLocal();
    String two(int n) => n < 10 ? '0$n' : '$n';
    return '${two(local.month)}-${two(local.day)} ${two(local.hour)}:${two(local.minute)}';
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
