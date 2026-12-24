part of '../../src/im_sdk_ffi.dart';

/// Private encrypted media upload and progress polling backed by `im_sdk/file.h`.
mixin _ImSdkMediaOps on _ImSdkBase {
  /// Queries active upload progress for an in-flight `im_sdk_file_send_private` op.
  /// Returns `null` when the operation is no longer active or the client is closed.
  MediaUploadProgress? queryPrivateMediaProgress(int operationId) {
    if (_client == nullptr || operationId == 0) return null;
    final rolePtr = calloc<Uint32>();
    final transferredPtr = calloc<Uint64>();
    final totalPtr = calloc<Uint64>();
    try {
      final active = _b.filePrivateProgress(
        _client,
        operationId,
        rolePtr,
        transferredPtr,
        totalPtr,
      );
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

  /// Encrypts and uploads a local image/video/file via `im_sdk_file_send_private`.
  Future<void> sendPrivateMedia(
    PrivateMediaUploadRequest request, {
    int timeoutMs = 120000,
    void Function(MediaUploadProgress progress)? onProgress,
  }) async {
    if (_client == nullptr) {
      throw StateError('sendPrivateMedia: client not initialized');
    }

    final completer = Completer<void>();
    late final NativeCallable<_OpCbNative> cb;
    cb = NativeCallable<_OpCbNative>.listener((
      int reqId,
      int code,
      Pointer<Utf8> msg,
      Pointer<Uint8> payload,
      int len,
      Pointer<Void> _,
    ) {
      final errText = _takeStr(msg);
      if (payload != nullptr) _b.freeBuf(payload.cast());
      scheduleMicrotask(cb.close);
      if (completer.isCompleted) return;
      if (code == 0) {
        completer.complete();
      } else {
        completer.completeError(
          StateError('sendPrivateMedia failed ($code): $errText'),
        );
      }
    });

    final slot = _b.allocCbSlot(cb.nativeFunction.cast());
    final opId = _invokeSendPrivateNative(request, timeoutMs, slot);

    if (opId == 0) {
      // Inline validation errors invoke the callback on the listener queue
      // before returning 0; wait briefly to surface the exact SDK error text.
      try {
        await completer.future.timeout(const Duration(milliseconds: 500));
      } on TimeoutException {
        _b.freeCbSlot(slot);
        scheduleMicrotask(cb.close);
        throw StateError('im_sdk_file_send_private returned 0');
      }
      return;
    }

    Timer? progressTimer;
    if (onProgress != null) {
      progressTimer = Timer.periodic(const Duration(milliseconds: 120), (_) {
        if (completer.isCompleted) {
          progressTimer?.cancel();
          return;
        }
        final snap = queryPrivateMediaProgress(opId);
        if (snap != null) {
          onProgress(snap);
        }
      });
    }

    final waitMs = timeoutMs > 0 ? timeoutMs + 5000 : 605000;
    try {
      await completer.future.timeout(Duration(milliseconds: waitMs));
    } on TimeoutException {
      _b.freeCbSlot(slot);
      _cancelNativeId(opId);
      scheduleMicrotask(cb.close);
      rethrow;
    } finally {
      progressTimer?.cancel();
    }
  }

  int _invokeSendPrivateNative(
    PrivateMediaUploadRequest req,
    int timeoutMs,
    Pointer<Void> slot,
  ) {
    final media = calloc<ImSdkPrivateMedia>();
    final peerPtr = req.peer.toNativeUtf8();
    final convPtr = req.conversationId.toNativeUtf8();
    final msgIdPtr = req.clientMsgId.toNativeUtf8();
    final srcPtr = req.sourcePath.toNativeUtf8();
    final namePtr = req.displayName.toNativeUtf8();
    final mimePtr = req.mimeType.toNativeUtf8();
    final thumbPtr =
        req.thumbnailPath.isNotEmpty ? req.thumbnailPath.toNativeUtf8() : nullptr;
    final thumbMimePtr = req.thumbnailMimeType.isNotEmpty
        ? req.thumbnailMimeType.toNativeUtf8()
        : nullptr;
    try {
      media.ref
        ..structSize = sizeOf<ImSdkPrivateMedia>()
        ..kind = req.kind.sdkCode
        ..peer = peerPtr
        ..conversationId = convPtr
        ..clientMsgId = msgIdPtr
        ..sourcePath = srcPtr
        ..displayName = namePtr
        ..mimeType = mimePtr
        ..thumbnailPath = thumbPtr
        ..thumbnailMimeType = thumbMimePtr
        ..width = req.width
        ..height = req.height
        ..durationMs = req.durationMs;
      // SDK copies all input strings before returning (see im_sdk/file.h).
      return _b.fileSendPrivate(_client, media, timeoutMs, _b.opTrampoline, slot);
    } finally {
      calloc.free(peerPtr);
      calloc.free(convPtr);
      calloc.free(msgIdPtr);
      calloc.free(srcPtr);
      calloc.free(namePtr);
      calloc.free(mimePtr);
      if (thumbPtr != nullptr) calloc.free(thumbPtr);
      if (thumbMimePtr != nullptr) calloc.free(thumbMimePtr);
      calloc.free(media);
    }
  }
}
