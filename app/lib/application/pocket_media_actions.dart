part of '../src/pocket_controller.dart';

extension PocketMediaActionsExtension on PocketController {
  static int _mediaIdSeq = 0;

  bool get isUploadingMedia => activeMediaUpload != null;

  bool isUploadingMediaFor(String sessionLocalId) =>
      activeMediaUpload?.sessionLocalId == sessionLocalId;

  Future<String> _resolveConversationIdForMachine(String nodeUid) async {
    if (nodeUid.isEmpty) return '';
    for (final m in machines) {
      if (m.nodeUid == nodeUid && m.conversationId.trim().isNotEmpty) {
        return m.conversationId.trim();
      }
    }
    try {
      final rows = await _sdk.refreshConversations();
      ConversationRow? best;
      for (final row in rows) {
        if (row.targetId != nodeUid || row.conversationId.trim().isEmpty) {
          continue;
        }
        if (row.conversationType == 1) {
          best = row;
          break;
        }
        best ??= row;
      }
      if (best != null) {
        final convId = best.conversationId.trim();
        for (final m in machines) {
          if (m.nodeUid == nodeUid) {
            m.conversationId = convId;
            unawaited(_saveMachinesToPrefs());
            break;
          }
        }
        return convId;
      }
    } catch (_) {}
    return '';
  }

  String _nextMediaClientMsgId(int index) {
    _mediaIdSeq = (_mediaIdSeq + 1) % 100000;
    final ts = DateTime.now().microsecondsSinceEpoch;
    return 'pm_${ts}_${index}_$_mediaIdSeq';
  }

  String _formatMediaError(Object err) {
    final raw = err.toString().replaceFirst(RegExp(r'^Bad state:\s*'), '').trim();
    if (raw.contains('TimeoutException')) return '上传超时，请检查网络后重试';
    if (raw.contains('encrypted media transfer unavailable')) {
      return '当前会话不支持端到端加密附件通道，请升级 App 后重试';
    }
    if (raw.contains('SocketException') || raw.contains('HandshakeException')) {
      return '网络连接异常，无法连接附件存储服务，请稍后重试';
    }
    return raw.isEmpty ? '未知错误' : raw;
  }

  String _attachmentPreviewLabel(String text, List<ChatAttachment> attachments) {
    final clean = text.trim();
    if (clean.isNotEmpty) return clean;
    final imgCount = attachments.where((a) => a.isImage).length;
    final vidCount = attachments.where((a) => a.isVideo).length;
    if (imgCount > 0 && vidCount == 0) {
      return imgCount == 1 ? '[图片]' : '[$imgCount 张图片]';
    }
    if (vidCount > 0 && imgCount == 0) {
      return vidCount == 1 ? '[视频]' : '[$vidCount 个视频]';
    }
    return '[${attachments.length} 个媒体附件]';
  }

  Future<ChatAttachment> _uploadSingleAttachment({
    required PocketSession sess,
    required OutgoingAttachment item,
    required int index,
    required int totalCount,
    required String peer,
    required String conversationId,
    required String senderId,
  }) async {
    final clientMsgId = _nextMediaClientMsgId(index);
    activeMediaUpload = MediaUploadStatus(
      sessionLocalId: sess.localId,
      currentIndex: index + 1,
      totalCount: totalCount,
      currentName: item.name,
      progress: 0.0,
      phaseLabel: '准备上传',
    );
    _emitChange();

    UploadedMediaDescriptor? uploaded;
    await _sdk.sendPrivateMedia(
      PrivateMediaUploadRequest(
        kind: item.kind,
        peer: peer,
        conversationId: conversationId,
        clientMsgId: clientMsgId,
        sourcePath: item.localPath,
        displayName: item.name,
        mimeType: item.mime,
        width: item.width,
        height: item.height,
        durationMs: item.durationMs,
        onUploaded: (desc) => uploaded = desc,
      ),
      onProgress: (prog) {
        final phase = prog.role == 0
            ? '准备上传'
            : (prog.role == 2 ? '上传缩略图' : '上传中');
        activeMediaUpload = MediaUploadStatus(
          sessionLocalId: sess.localId,
          currentIndex: index + 1,
          totalCount: totalCount,
          currentName: item.name,
          progress: prog.fraction,
          phaseLabel: phase,
        );
        _emitChange();
      },
    );

    final effectiveConvId = (uploaded?.conversationId.isNotEmpty ?? false)
        ? uploaded!.conversationId
        : conversationId;
    if (effectiveConvId.isNotEmpty && effectiveConvId != conversationId) {
      for (final m in machines) {
        if (m.nodeUid == peer && m.conversationId.trim().isEmpty) {
          m.conversationId = effectiveConvId;
          unawaited(_saveMachinesToPrefs());
          break;
        }
      }
    }

    return ChatAttachment(
      kind: item.kind.wireName,
      clientMsgId: clientMsgId,
      senderId: senderId,
      conversationId: effectiveConvId,
      peer: peer,
      name: item.name,
      mime: item.mime,
      size: item.size,
      width: item.width,
      height: item.height,
      durationMs: item.durationMs,
      localPath: item.localPath,
      fileUrl: uploaded?.fileUrl ?? '',
      serverMsgId: uploaded?.serverMsgId ?? '',
      conversationSeq: uploaded?.conversationSeq ?? 0,
      mediaRole: (uploaded?.hasChatAttachmentRef ?? false) ? uploaded!.mediaRole : '',
    );
  }

  /// Uploads optional local media attachments via `im_sdk_file_send_private`
  /// and then dispatches `task.submit` (or `session.create`) with `attachments[]`.
  /// Allows empty [text] when [attachments] is non-empty.
  Future<MediaSendResult> sendInActiveSessionWithMedia({
    required String text,
    required List<OutgoingAttachment> attachments,
    String projectId = '',
  }) async {
    final clean = text.trim();
    if (attachments.isEmpty) {
      if (clean.isEmpty) {
        return const MediaSendResult(ok: false, errorMessage: '请输入内容或选择图片/视频');
      }
      await sendInActiveSession(clean);
      return const MediaSendResult(ok: true, entryAdded: true);
    }

    if (activeMediaUpload != null) {
      return const MediaSendResult(ok: false, errorMessage: '正在上传附件，请稍候');
    }

    final sess = activeSession;
    final targetNodeUid = _targetNodeUidFor(sess);
    if (sess == null || targetNodeUid.isEmpty) {
      return const MediaSendResult(ok: false, errorMessage: '未连接电脑，无法发送附件');
    }
    if (!relayReady) {
      return const MediaSendResult(ok: false, errorMessage: '中转连接未就绪，请稍后重试');
    }

    final senderId = phoneUid.isNotEmpty ? phoneUid : _sdk.loggedInUser();
    if (senderId.isEmpty) {
      return const MediaSendResult(ok: false, errorMessage: '当前账号未登录，无法上传附件');
    }

    final conversationId = await _resolveConversationIdForMachine(targetNodeUid);

    final uploaded = <ChatAttachment>[];
    for (int i = 0; i < attachments.length; i++) {
      try {
        final done = await _uploadSingleAttachment(
          sess: sess,
          item: attachments[i],
          index: i,
          totalCount: attachments.length,
          peer: targetNodeUid,
          conversationId: conversationId,
          senderId: senderId,
        );
        uploaded.add(done);
      } catch (e) {
        activeMediaUpload = null;
        _emitChange();
        return MediaSendResult(
          ok: false,
          errorMessage: '上传「${attachments[i].name}」失败：${_formatMediaError(e)}',
        );
      }
    }

    return _dispatchMediaEnvelope(
      sess: sess,
      targetNodeUid: targetNodeUid,
      cleanText: clean,
      uploaded: uploaded,
      projectId: projectId,
    );
  }

  Future<MediaSendResult> _dispatchMediaEnvelope({
    required PocketSession sess,
    required String targetNodeUid,
    required String cleanText,
    required List<ChatAttachment> uploaded,
    String projectId = '',
  }) async {
    activeMediaUpload = MediaUploadStatus(
      sessionLocalId: sess.localId,
      currentIndex: uploaded.length,
      totalCount: uploaded.length,
      currentName: uploaded.last.name,
      progress: 1.0,
      phaseLabel: '发送任务中',
    );

    final isCreate = sess.runtimeSessionId.isEmpty;
    final envId =
        '${isCreate ? 'create' : 'submit'}_${DateTime.now().millisecondsSinceEpoch}';
    final entry = ChatEntry(
      kind: MessageKind.user,
      text: cleanText,
      attachments: uploaded,
      clientNonce: envId,
      status: 1,
    );
    sess.messages.add(entry);
    sess.running = true;
    sess.lastPreview = _attachmentPreviewLabel(cleanText, uploaded);
    sess.updatedAt = '刚刚';
    sess.updatedAtMs = DateTime.now().millisecondsSinceEpoch;
    _sortSessionsByRecent();
    _scheduleSaveWorkspaceCache(immediate: true);
    _emitChange();

    final wireAttachments = uploaded.map((a) => a.toWireJson()).toList();
    final envelope = isCreate
        ? <String, dynamic>{
            'v': 1,
            'kind': 'session.create',
            'id': envId,
            'session_id': sess.localId,
            'tool': sess.toolId,
            if (projectId.isNotEmpty) 'project_id': projectId,
            'cwd': sess.cwd,
            'prompt': cleanText,
            'attachments': wireAttachments,
            if (sess.model.isNotEmpty) 'model': sess.model,
            if (sess.permissionMode.isNotEmpty)
              'permission_mode': sess.permissionMode,
          }
        : <String, dynamic>{
            'v': 1,
            'kind': 'task.submit',
            'id': envId,
            'session_id': sess.localId,
            'tool': sess.toolId,
            'runtime_session_id': sess.runtimeSessionId,
            'cwd': sess.cwd,
            'prompt': cleanText,
            'attachments': wireAttachments,
            if (sess.model.isNotEmpty) 'model': sess.model,
            if (sess.permissionMode.isNotEmpty)
              'permission_mode': sess.permissionMode,
          };

    try {
      await _sdk.sendCustom(toUid: targetNodeUid, envelope: envelope);
      if (entry.status == 1) {
        entry.status = 2;
        _armDeliveryAckTimer(sess, entry);
      }
      activeMediaUpload = null;
      _scheduleSaveWorkspaceCache(immediate: true);
      _emitChange();
      return const MediaSendResult(ok: true, entryAdded: true);
    } catch (e) {
      _cancelDeliveryAckTimer(entry.clientNonce);
      entry.status = 3;
      sess.running = false;
      activeMediaUpload = null;
      _scheduleSaveWorkspaceCache(immediate: true);
      _emitChange();
      return MediaSendResult(
        ok: false,
        errorMessage: '任务发送失败，可点击失败图标重试：${_formatMediaError(e)}',
        entryAdded: true,
      );
    }
  }
}
