part of '../../src/im_sdk_ffi.dart';

/// Custom message sending, message mutations, and conversation management operations.
mixin _ImSdkMessagingOps on _ImSdkBase {
  Future<void> sendCustom({
    required String toUid,
    required Map<String, dynamic> envelope,
    bool needPersist = true,
  }) async {
    final toPtr = toUid.toNativeUtf8();
    final emptyPtr = ''.toNativeUtf8();
    final dataPtr = jsonEncode(envelope).toNativeUtf8();
    final headers = calloc<ImSdkHeaderEntry>(2);
    final k1 = 'need_persist'.toNativeUtf8();
    final v1 = (needPersist ? 'true' : 'false').toNativeUtf8();
    // Note: in Astro IM, need_push="false" suppresses online MQTT push to the recipient too.
    // Always keep need_push="true" for live bidirectional relay delivery.
    final k2 = 'need_push'.toNativeUtf8();
    final v2 = 'true'.toNativeUtf8();
    headers[0]
      ..key = k1
      ..value = v1;
    headers[1]
      ..key = k2
      ..value = v2;
    try {
      await _runGuardedOp(
        opName: 'sendCustom',
        timeout: const Duration(seconds: 15),
        start: (tramp, slot) => _b.sendCustom(
          _client,
          toPtr,
          1, // SINGLE
          emptyPtr,
          dataPtr,
          emptyPtr,
          headers,
          2,
          10000,
          tramp,
          slot,
        ),
      );
    } finally {
      calloc.free(toPtr);
      calloc.free(emptyPtr);
      calloc.free(dataPtr);
      calloc.free(k1);
      calloc.free(v1);
      calloc.free(k2);
      calloc.free(v2);
      calloc.free(headers);
    }
  }

  bool cancelSend(String clientMsgId) {
    if (_client == nullptr || clientMsgId.isEmpty) return false;
    final ptr = clientMsgId.toNativeUtf8();
    try {
      return _b.cancelSend(_client, ptr) != 0;
    } finally {
      calloc.free(ptr);
    }
  }

  void cancelOperation(int operationId) => _cancelNativeId(operationId);

  Future<void> _runSingleStringOp(
    String opName,
    String arg,
    int Function(
      Pointer<Void>,
      Pointer<Utf8>,
      int,
      Pointer<NativeFunction<_OpCbNative>>,
      Pointer<Void>,
    ) nativeFn,
  ) async {
    if (_client == nullptr || arg.isEmpty) {
      throw StateError('$opName: invalid client or empty id');
    }
    final ptr = arg.toNativeUtf8();
    try {
      await _runGuardedOp(
        opName: opName,
        timeout: const Duration(seconds: 12),
        start: (tramp, slot) => nativeFn(_client, ptr, 10000, tramp, slot),
      );
    } finally {
      calloc.free(ptr);
    }
  }

  Future<void> resendMessage(String messageId) =>
      _runSingleStringOp('resendMessage', messageId, _b.resendMessage);

  Future<void> recallMessage(String serverMsgId) =>
      _runSingleStringOp('recallMessage', serverMsgId, _b.recallMessage);

  Future<void> deleteMessage(String serverMsgId) =>
      _runSingleStringOp('deleteMessage', serverMsgId, _b.deleteMessage);

  Future<void> editMessage(String originalMsgId, String editedContent) async {
    if (_client == nullptr || originalMsgId.isEmpty) {
      throw StateError('editMessage: invalid client or empty id');
    }
    final idPtr = originalMsgId.toNativeUtf8();
    final contentPtr = editedContent.toNativeUtf8();
    try {
      await _runGuardedOp(
        opName: 'editMessage',
        timeout: const Duration(seconds: 12),
        start: (tramp, slot) => _b.editMessage(_client, idPtr, contentPtr, 10000, tramp, slot),
      );
    } finally {
      calloc.free(idPtr);
      calloc.free(contentPtr);
    }
  }

  Future<void> markConversationRead(String conversationId) async {
    if (_client == nullptr || conversationId.isEmpty) return;
    final convPtr = conversationId.toNativeUtf8();
    try {
      await _runGuardedOp(
        opName: 'markConversationRead',
        timeout: const Duration(seconds: 8),
        throwOnZeroId: false,
        swallowTimeout: true,
        ignoreErrorCode: true,
        start: (tramp, slot) => _b.markConversationRead(_client, convPtr, tramp, slot),
      );
    } finally {
      calloc.free(convPtr);
    }
  }

  Future<List<ConversationRow>> refreshConversations() async {
    if (_client == nullptr) return const [];
    final completer = Completer<List<ConversationRow>>();
    final localRows = <ConversationRow>[];
    final syncedRows = <ConversationRow>[];

    late final NativeCallable<_ConvRowCbNative> rowCb;
    late final NativeCallable<_OpCbNative> doneCb;

    rowCb = NativeCallable<_ConvRowCbNative>.listener(
      (Pointer<ImSdkConversationState> rowPtr, Pointer<Void> _) {
        if (rowPtr == nullptr) return;
        try {
          final r = rowPtr.ref;
          final convId = _takeStr(r.conversationId);
          final targetId = _takeStr(r.targetId);
          final item = ConversationRow(
            conversationId: convId,
            targetId: targetId,
            conversationType: r.conversationType,
            updatedAtMs: r.updatedAtMs,
            source: r.source,
            convMaxSeq: r.convMaxSeq,
          );
          if (r.source == 1) {
            syncedRows.add(item);
          } else {
            localRows.add(item);
          }
        } finally {
          _b.freeConvState(rowPtr);
        }
      },
    );

    doneCb = NativeCallable<_OpCbNative>.listener(
      (int reqId, int code, Pointer<Utf8> msg, Pointer<Uint8> payload, int len, Pointer<Void> _) {
        final errMsg = _takeStr(msg);
        if (payload != nullptr) _b.freeBuf(payload.cast());
        Future<void>.delayed(const Duration(milliseconds: 40), () {
          rowCb.close();
          doneCb.close();
          if (completer.isCompleted) return;
          if (code == 0) {
            completer.complete(syncedRows.isNotEmpty ? syncedRows : localRows);
          } else if (localRows.isNotEmpty) {
            completer.complete(localRows);
          } else {
            completer.completeError(
              StateError('refreshConversations failed ($code): $errMsg'),
            );
          }
        });
      },
    );

    final outToken = calloc<Pointer<Void>>();
    late final Pointer<Void> convToken;
    late final int opId;
    try {
      opId = _b.refreshConversations(
        _client,
        rowCb.nativeFunction,
        doneCb.nativeFunction,
        outToken,
      );
      convToken = outToken.value;
    } finally {
      calloc.free(outToken);
    }

    if (opId == 0) {
      _b.freeConvSlot(convToken);
      scheduleMicrotask(() {
        rowCb.close();
        doneCb.close();
      });
      return const [];
    }
    return completer.future.timeout(
      const Duration(seconds: 15),
      onTimeout: () {
        // Atomically detach C slot before closing callables so late C++ callbacks cannot fault.
        _b.freeConvSlot(convToken);
        _cancelNativeId(opId);
        Future<void>.delayed(const Duration(milliseconds: 40), () {
          rowCb.close();
          doneCb.close();
        });
        return syncedRows.isNotEmpty ? syncedRows : localRows;
      },
    );
  }

  int pullCustomMessages({
    required String peerUid,
    String conversationId = '',
    required int lastConvSeq,
    int limit = 50,
    int timeoutMs = 10000,
  }) {
    if (_client == nullptr || peerUid.isEmpty) return 0;
    final peerPtr = peerUid.toNativeUtf8();
    final convPtr = conversationId.toNativeUtf8();
    try {
      return _b.pullCustomMessages(
        _client,
        peerPtr,
        convPtr,
        lastConvSeq > 0 ? lastConvSeq : 0,
        limit > 0 ? limit : 50,
        timeoutMs > 0 ? timeoutMs : 10000,
      );
    } finally {
      calloc.free(peerPtr);
      calloc.free(convPtr);
    }
  }

  Future<void> deleteConversation(String conversationId) async {
    if (_client == nullptr || conversationId.isEmpty) return;
    final convPtr = conversationId.toNativeUtf8();
    try {
      await _runGuardedOp(
        opName: 'deleteConversation',
        timeout: const Duration(seconds: 12),
        throwOnZeroId: false,
        start: (tramp, slot) => _b.deleteConversation(_client, convPtr, 10000, tramp, slot),
      );
    } finally {
      calloc.free(convPtr);
    }
  }
}
