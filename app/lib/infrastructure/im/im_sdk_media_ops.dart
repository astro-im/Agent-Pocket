part of '../../src/im_sdk_ffi.dart';

/// Cross-platform chat media upload backed by `FILE/prepareUpload` + OSS direct
/// upload + `CONTACT/send` (`FILE_MESSAGE`).
///
/// `im_sdk_file_send_private` / `im_sdk_file_download_private` require a Signal
/// E2EE conversation (`end_to_end == true`) and are compiled mobile-only
/// (`IM_SDK_MOBILE_SIGNAL`), so desktop Connectors cannot use them. Ordinary
/// chat attachments (`BusinessModule.MESSAGE = 10` + `FILE_MESSAGE`) work across
/// all platforms, and let Connector download from the private OSS bucket via
/// `im_sdk_file_download_chat_attachment` (auto-refreshing 24h signed GET URLs
/// via `CHAT/history` on HTTP 403).
mixin _ImSdkMediaOps on _ImSdkBase {
  static const int _kBusinessModuleMessage = 10;
  static const int _kMaxChatMediaBytes = 64 * 1024 * 1024;

  /// Queries active upload progress for an in-flight `im_sdk_file_send_private` op.
  MediaUploadProgress? queryPrivateMediaProgress(int operationId) {
    if (_client == nullptr || operationId == 0) return null;
    final rolePtr = calloc<Uint32>();
    final transferredPtr = calloc<Uint64>();
    final totalPtr = calloc<Uint64>();
    try {
      final active = _b.filePrivateProgress(_client, operationId, rolePtr, transferredPtr, totalPtr);
      if (active == 0) return null;
      return MediaUploadProgress(
        role: rolePtr.value,
        transferred: transferredPtr.value,
        total: totalPtr.value,
      );
    } finally {
      calloc.free(rolePtr);
      calloc.free(transferredPtr);
      calloc.free(totalPtr);
    }
  }

  /// Uploads a local image/video/file to the IM tenant OSS bucket and registers
  /// it as a standard single-chat `FILE_MESSAGE` so the Connector can fetch it
  /// securely via `im_sdk_file_download_chat_attachment`.
  Future<void> sendPrivateMedia(
    PrivateMediaUploadRequest request, {
    int timeoutMs = 120000,
    void Function(MediaUploadProgress progress)? onProgress,
  }) async {
    if (_client == nullptr) throw StateError('上传失败：IM 客户端未初始化');
    final senderId = _readLoggedInUserId();
    if (senderId.isEmpty) throw StateError('上传失败：当前账号未登录');
    final peer = request.peer.trim();
    if (peer.isEmpty) throw StateError('上传失败：缺少目标电脑 ID');

    final file = File(request.sourcePath);
    if (!await file.exists()) throw StateError('本地文件不存在，请重新选择');
    final bytes = await file.readAsBytes();
    if (bytes.isEmpty) throw StateError('文件内容为空，无法上传');
    if (bytes.length > _kMaxChatMediaBytes) throw StateError('附件超过 64 MB 大小上限');

    final contentType = _normalizeMimeType(request.mimeType, request.displayName, request.kind);
    final fileName = _normalizeUploadFileName(request.displayName, contentType, request.kind);
    final effectiveTimeout = timeoutMs > 0 ? timeoutMs : 120000;

    onProgress?.call(MediaUploadProgress(role: 0, transferred: 0, total: bytes.length));
    final grant = await _prepareChatUploadGrant(
      fileName: fileName,
      fileSize: bytes.length,
      contentType: contentType,
      timeoutMs: min(effectiveTimeout, 30000),
    );
    await _uploadBytesToOss(
      grant: grant,
      bytes: bytes,
      fileName: fileName,
      contentType: contentType,
      timeoutMs: effectiveTimeout,
      onProgress: (sent, total) =>
          onProgress?.call(MediaUploadProgress(role: 1, transferred: sent, total: total)),
    );
    final ack = await _sendChatFileMessage(
      senderId: senderId,
      peer: peer,
      conversationId: request.conversationId.trim(),
      clientMsgId: request.clientMsgId.trim(),
      fileUrl: grant.fileUrl,
      displayName: fileName,
      mimeType: contentType,
      fileSize: bytes.length,
    );
    request.onUploaded?.call(UploadedMediaDescriptor(
      fileUrl: grant.fileUrl,
      serverMsgId: ack.serverMsgId,
      conversationSeq: ack.conversationSeq,
      conversationId: ack.convId.isNotEmpty ? ack.convId : request.conversationId.trim(),
      mediaRole: 'fileUrl',
    ));
  }

  String _readLoggedInUserId() {
    if (_client == nullptr) return '';
    final buf = calloc<Uint8>(128).cast<Utf8>();
    try {
      return _b.loggedInUser(_client, buf, 128) == 0 ? buf.toDartString().trim() : '';
    } finally {
      calloc.free(buf);
    }
  }

  Future<Uint8List> _invokeRawRpc({
    required String opName,
    required String module,
    required String method,
    required List<int> bodyBytes,
    required int timeoutMs,
    String? routeTargetId,
  }) async {
    final modPtr = module.toNativeUtf8();
    final methodPtr = method.toNativeUtf8();
    final targetPtr = routeTargetId != null ? routeTargetId.toNativeUtf8() : nullptr;
    final bodyPtr = bodyBytes.isEmpty ? nullptr : calloc<Uint8>(bodyBytes.length);
    if (bodyBytes.isNotEmpty) bodyPtr.asTypedList(bodyBytes.length).setAll(0, bodyBytes);

    final completer = Completer<Uint8List>();
    late final NativeCallable<_OpCbNative> cb;
    cb = NativeCallable<_OpCbNative>.listener((
      int reqId, int code, Pointer<Utf8> msg, Pointer<Uint8> payload, int len, Pointer<Void> _,
    ) {
      final errText = _takeStr(msg);
      final bytes = (payload != nullptr && len > 0)
          ? Uint8List.fromList(payload.asTypedList(len))
          : Uint8List(0);
      if (payload != nullptr) _b.freeBuf(payload.cast());
      scheduleMicrotask(cb.close);
      if (completer.isCompleted) return;
      if (code == 0) {
        completer.complete(bytes);
      } else {
        completer.completeError(
          StateError('$opName failed ($code): ${errText.isEmpty ? 'request error' : errText}'),
        );
      }
    });

    final slot = _b.allocCbSlot(cb.nativeFunction.cast());
    int id = 0;
    try {
      id = routeTargetId != null
          ? _b.clientRequestTo(_client, modPtr, methodPtr, targetPtr, bodyPtr, bodyBytes.length,
              timeoutMs, _b.opTrampoline, slot)
          : _b.clientRequest(_client, modPtr, methodPtr, bodyPtr, bodyBytes.length,
              timeoutMs, _b.opTrampoline, slot);
    } finally {
      calloc.free(modPtr);
      calloc.free(methodPtr);
      if (targetPtr != nullptr) calloc.free(targetPtr);
      if (bodyPtr != nullptr) calloc.free(bodyPtr);
    }
    if (id == 0) {
      try {
        return await completer.future.timeout(const Duration(milliseconds: 500));
      } on TimeoutException {
        _b.freeCbSlot(slot);
        scheduleMicrotask(cb.close);
        throw StateError('$opName failed: IM 通道未就绪');
      }
    }
    try {
      return await completer.future.timeout(Duration(milliseconds: timeoutMs + 5000));
    } on TimeoutException {
      _b.freeCbSlot(slot);
      _cancelNativeId(id);
      scheduleMicrotask(cb.close);
      rethrow;
    }
  }

  Future<_ChatUploadGrant> _prepareChatUploadGrant({
    required String fileName,
    required int fileSize,
    required String contentType,
    required int timeoutMs,
  }) async {
    final reqPb = <int>[];
    _appendPbVarintField(reqPb, 1, _kBusinessModuleMessage);
    _appendPbStringField(reqPb, 2, fileName);
    _appendPbVarintField(reqPb, 3, fileSize);
    _appendPbStringField(reqPb, 4, contentType);
    final resp = await _invokeRawRpc(
      opName: 'prepareUpload',
      module: 'FILE',
      method: 'prepareUpload',
      bodyBytes: reqPb,
      timeoutMs: timeoutMs,
    );
    final grant = _decodeUploadTokenPb(resp);
    if (grant.uploadUrl.isEmpty || grant.fileUrl.isEmpty) {
      throw StateError('获取上传凭证失败：服务端未返回有效上传地址');
    }
    return grant;
  }

  Future<_ChatFileSendAck> _sendChatFileMessage({
    required String senderId,
    required String peer,
    required String conversationId,
    required String clientMsgId,
    required String fileUrl,
    required String displayName,
    required String mimeType,
    required int fileSize,
  }) async {
    final safeConvId = (conversationId.isEmpty ||
            conversationId == senderId ||
            conversationId == peer ||
            conversationId.startsWith('enc_') ||
            conversationId.startsWith('local:'))
        ? ''
        : conversationId;
    final msgPb = _encodeFileImMessagePb(
      from: senderId,
      to: peer,
      conversationId: safeConvId,
      clientMsgId: clientMsgId,
      sendTimeMs: DateTime.now().millisecondsSinceEpoch,
      fileSize: fileSize,
      fileName: displayName,
      fileUrl: fileUrl,
      mimeType: mimeType,
    );
    final resp = await _invokeRawRpc(
      opName: 'registerChatAttachment',
      module: 'CONTACT',
      method: 'send',
      routeTargetId: peer,
      bodyBytes: msgPb,
      timeoutMs: 15000,
    );
    final ack = _decodeSendAckPb(resp);
    if (ack.serverMsgId.isEmpty || ack.conversationSeq <= 0) {
      throw StateError('附件消息确认失败：服务端未返回有效回执');
    }
    return ack;
  }

  Future<void> _uploadBytesToOss({
    required _ChatUploadGrant grant,
    required Uint8List bytes,
    required String fileName,
    required String contentType,
    required int timeoutMs,
    required void Function(int sent, int total) onProgress,
  }) async {
    final uri = Uri.tryParse(grant.uploadUrl.trim());
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) throw StateError('上传凭证地址无效');
    final method = switch (grant.method) {
      0 => 'GET',
      1 => 'POST',
      2 => 'PUT',
      _ => throw StateError('不支持的上传 HTTP 方法 (${grant.method})'),
    };
    final headers = Map<String, String>.from(grant.headers);
    final safeName = fileName.replaceAll(RegExp(r'[\r\n"]'), '_');
    if (grant.formData.isEmpty &&
        !headers.keys.any((k) => k.toLowerCase() == 'content-type') &&
        contentType.isNotEmpty) {
      headers['Content-Type'] = contentType;
    }
    final body = grant.formData.isEmpty
        ? bytes
        : _buildMultipartBody(grant.formData, bytes, safeName, contentType, headers);

    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      final req = await client.openUrl(method, uri).timeout(Duration(milliseconds: timeoutMs));
      headers.forEach((k, v) => req.headers.set(k, v));
      req.contentLength = body.length;
      const chunk = 16 * 1024;
      for (int sent = 0; sent < body.length;) {
        final end = sent + chunk < body.length ? sent + chunk : body.length;
        req.add(body.sublist(sent, end));
        sent = end;
        onProgress(sent, body.length);
      }
      final resp = await req.close().timeout(Duration(milliseconds: timeoutMs));
      final snippetBytes = await resp
          .fold<List<int>>(<int>[], (acc, part) => acc.length < 512 ? (acc..addAll(part)) : acc)
          .timeout(const Duration(seconds: 15));
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        final snippet = utf8.decode(snippetBytes, allowMalformed: true).trim();
        final detail = snippet.length > 160 ? '${snippet.substring(0, 160)}...' : snippet;
        throw StateError(
          '对象存储上传失败 (HTTP ${resp.statusCode})${detail.isEmpty ? '' : ': $detail'}',
        );
      }
    } finally {
      client.close(force: true);
    }
  }
}

class _ChatUploadGrant {
  final String uploadUrl;
  final int method;
  final Map<String, String> headers;
  final Map<String, String> formData;
  final String fileUrl;
  const _ChatUploadGrant({
    required this.uploadUrl,
    required this.method,
    required this.headers,
    required this.formData,
    required this.fileUrl,
  });
}

class _ChatFileSendAck {
  final String serverMsgId;
  final int conversationSeq;
  final String convId;
  const _ChatFileSendAck({
    required this.serverMsgId,
    required this.conversationSeq,
    required this.convId,
  });
}

Uint8List _buildMultipartBody(
  Map<String, String> form,
  Uint8List bytes,
  String fileName,
  String contentType,
  Map<String, String> headers,
) {
  final boundary = 'ap${DateTime.now().microsecondsSinceEpoch}';
  headers['Content-Type'] = 'multipart/form-data; boundary=$boundary';
  final body = BytesBuilder(copy: false);
  form.forEach((key, value) {
    body.add(utf8.encode('--$boundary\r\nContent-Disposition: form-data; name="$key"\r\n\r\n$value\r\n'));
  });
  final type = contentType.isEmpty ? 'application/octet-stream' : contentType;
  body.add(utf8.encode(
    '--$boundary\r\nContent-Disposition: form-data; name="file"; filename="$fileName"\r\nContent-Type: $type\r\n\r\n',
  ));
  body.add(bytes);
  body.add(utf8.encode('\r\n--$boundary--\r\n'));
  return body.takeBytes();
}

String _normalizeMimeType(String rawMime, String rawName, PrivateMediaKind kind) {
  final m = rawMime.trim().toLowerCase();
  if (m.isNotEmpty && m.contains('/')) return m;
  final lower = rawName.trim().toLowerCase();
  if (lower.endsWith('.png')) return 'image/png';
  if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) return 'image/jpeg';
  if (lower.endsWith('.webp')) return 'image/webp';
  if (lower.endsWith('.gif')) return 'image/gif';
  if (lower.endsWith('.mp4')) return 'video/mp4';
  if (lower.endsWith('.mov')) return 'video/quicktime';
  if (lower.endsWith('.webm')) return 'video/webm';
  if (lower.endsWith('.pdf')) return 'application/pdf';
  if (kind == PrivateMediaKind.image) return 'image/jpeg';
  if (kind == PrivateMediaKind.video) return 'video/mp4';
  return 'application/octet-stream';
}

String _normalizeUploadFileName(String rawName, String mimeType, PrivateMediaKind kind) {
  var name = rawName.trim();
  if (name.isEmpty) {
    name = kind == PrivateMediaKind.image
        ? 'image'
        : (kind == PrivateMediaKind.video ? 'video' : 'attachment');
  }
  final dot = name.lastIndexOf('.');
  if (dot > 0 && dot + 1 < name.length && name.length - dot <= 10) return name;
  final ext = switch (mimeType) {
    'image/png' => '.png',
    'image/jpeg' => '.jpg',
    'image/webp' => '.webp',
    'image/gif' => '.gif',
    'video/mp4' => '.mp4',
    'video/quicktime' => '.mov',
    'video/webm' => '.webm',
    'application/pdf' => '.pdf',
    _ => kind == PrivateMediaKind.image
        ? '.jpg'
        : (kind == PrivateMediaKind.video ? '.mp4' : '.bin'),
  };
  return '$name$ext';
}

void _appendPbVarintField(List<int> out, int fieldNumber, int value) {
  if (value < 0) return;
  out.addAll(_encodeVarint((fieldNumber << 3) | 0));
  out.addAll(_encodeVarint(value));
}

void _appendPbBytesField(List<int> out, int fieldNumber, List<int> bytes) {
  if (bytes.isEmpty) return;
  out.addAll(_encodeVarint((fieldNumber << 3) | 2));
  out.addAll(_encodeVarint(bytes.length));
  out.addAll(bytes);
}

List<int> _encodeFileImMessagePb({
  required String from,
  required String to,
  required String conversationId,
  required String clientMsgId,
  required int sendTimeMs,
  required int fileSize,
  required String fileName,
  required String fileUrl,
  required String mimeType,
}) {
  final metadata = <int>[];
  _appendPbStringField(metadata, 1, clientMsgId);
  _appendPbStringField(metadata, 2, from);
  _appendPbStringField(metadata, 3, from);
  _appendPbStringField(metadata, 4, to);
  _appendPbVarintField(metadata, 5, sendTimeMs);
  _appendPbStringField(metadata, 9, clientMsgId);

  final fileBody = <int>[];
  if (fileSize > 0) _appendPbVarintField(fileBody, 1, fileSize);
  _appendPbStringField(fileBody, 2, fileName);
  _appendPbStringField(fileBody, 3, fileUrl);
  _appendPbStringField(fileBody, 4, mimeType);

  final msg = <int>[];
  _appendPbBytesField(msg, 1, metadata);
  _appendPbVarintField(msg, 2, 4); // MessageType.FILE = 4
  _appendPbStringField(msg, 3, conversationId);
  _appendPbVarintField(msg, 6, 1); // ConversationType.SINGLE = 1
  _appendPbBytesField(msg, 13, fileBody); // ImMessage.file_message = 13
  return msg;
}

_ChatUploadGrant _decodeUploadTokenPb(Uint8List data) {
  String uploadUrl = '', fileUrl = '';
  int method = 1;
  final headers = <String, String>{}, formData = <String, String>{};
  for (int pos = 0, end = data.length; pos < end;) {
    final tag = _pbReadVarint(data, pos, end);
    if (tag == null) break;
    pos = tag.$2;
    final field = tag.$1 >> 3, wire = tag.$1 & 7;
    if (wire == 2) {
      final len = _pbReadVarint(data, pos, end);
      if (len == null || len.$2 + len.$1 > end) break;
      final s = len.$2, e = s + len.$1;
      if (field == 2) uploadUrl = utf8.decode(data.sublist(s, e), allowMalformed: true);
      if (field == 4) _decodePbStringMapEntry(data, s, e, headers);
      if (field == 5) _decodePbStringMapEntry(data, s, e, formData);
      if (field == 7) fileUrl = utf8.decode(data.sublist(s, e), allowMalformed: true);
      pos = e;
    } else if (wire == 0 && field == 3) {
      final v = _pbReadVarint(data, pos, end);
      if (v == null) break;
      method = v.$1;
      pos = v.$2;
    } else {
      final next = _pbSkipValue(data, pos, end, wire);
      if (next == null) break;
      pos = next;
    }
  }
  return _ChatUploadGrant(
    uploadUrl: uploadUrl, method: method, headers: headers, formData: formData, fileUrl: fileUrl,
  );
}

void _decodePbStringMapEntry(Uint8List data, int start, int end, Map<String, String> target) {
  String k = '', v = '';
  for (int pos = start; pos < end;) {
    final tag = _pbReadVarint(data, pos, end);
    if (tag == null) break;
    pos = tag.$2;
    final field = tag.$1 >> 3, wire = tag.$1 & 7;
    if (wire == 2 && (field == 1 || field == 2)) {
      final len = _pbReadVarint(data, pos, end);
      if (len == null || len.$2 + len.$1 > end) break;
      final str = utf8.decode(data.sublist(len.$2, len.$2 + len.$1), allowMalformed: true);
      if (field == 1) k = str;
      if (field == 2) v = str;
      pos = len.$2 + len.$1;
    } else {
      final next = _pbSkipValue(data, pos, end, wire);
      if (next == null) break;
      pos = next;
    }
  }
  if (k.isNotEmpty) target[k] = v;
}

_ChatFileSendAck _decodeSendAckPb(Uint8List data) {
  String serverMsgId = '', convId = '';
  int conversationSeq = 0;
  for (int pos = 0, end = data.length; pos < end;) {
    final tag = _pbReadVarint(data, pos, end);
    if (tag == null) break;
    pos = tag.$2;
    final field = tag.$1 >> 3, wire = tag.$1 & 7;
    if (wire == 2 && (field == 1 || field == 8)) {
      final len = _pbReadVarint(data, pos, end);
      if (len == null || len.$2 + len.$1 > end) break;
      final str = utf8.decode(data.sublist(len.$2, len.$2 + len.$1), allowMalformed: true);
      if (field == 1) serverMsgId = str;
      if (field == 8) convId = str;
      pos = len.$2 + len.$1;
    } else if (wire == 0 && field == 3) {
      final v = _pbReadVarint(data, pos, end);
      if (v == null) break;
      conversationSeq = v.$1;
      pos = v.$2;
    } else {
      final next = _pbSkipValue(data, pos, end, wire);
      if (next == null) break;
      pos = next;
    }
  }
  return _ChatFileSendAck(
    serverMsgId: serverMsgId, conversationSeq: conversationSeq, convId: convId,
  );
}
