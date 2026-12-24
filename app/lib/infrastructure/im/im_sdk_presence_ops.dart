part of '../../src/im_sdk_ffi.dart';

/// Friend & online presence operations backed by `im_net_sdk` contact APIs.
mixin _ImSdkPresenceOps on _ImSdkBase {
  Future<void> addFriend(String targetUserId) async {
    if (_client == nullptr || targetUserId.isEmpty) return;
    final targetPtr = targetUserId.toNativeUtf8();
    final msgPtr = 'agent-pocket'.toNativeUtf8();
    try {
      await _runGuardedOp(
        opName: 'addFriend',
        timeout: const Duration(seconds: 10),
        throwOnZeroId: false,
        swallowTimeout: true,
        ignoreErrorCode: true,
        start: (tramp, slot) => _b.addContact(
          _client,
          targetPtr,
          0, // kAddByUserId
          targetPtr,
          msgPtr,
          8000,
          tramp,
          slot,
        ),
      );
    } finally {
      calloc.free(targetPtr);
      calloc.free(msgPtr);
    }
  }

  Future<Map<String, bool>> batchCheckOnlineStatus(List<String> userIds) async {
    final ids = userIds.where((e) => e.trim().isNotEmpty).toSet().toList();
    if (_client == nullptr || ids.isEmpty) return const {};

    final ptrs = calloc<Pointer<Utf8>>(ids.length);
    final allocs = <Pointer<Utf8>>[];
    for (int i = 0; i < ids.length; i++) {
      final p = ids[i].toNativeUtf8();
      allocs.add(p);
      ptrs[i] = p;
    }

    final completer = Completer<Map<String, bool>>();
    late final NativeCallable<_OpCbNative> cb;
    cb = NativeCallable<_OpCbNative>.listener((
      int reqId,
      int code,
      Pointer<Utf8> msg,
      Pointer<Uint8> payload,
      int len,
      Pointer<Void> _,
    ) {
      _takeStr(msg);
      Uint8List? bytes;
      if (payload != nullptr && len > 0) {
        bytes = Uint8List.fromList(payload.asTypedList(len));
      }
      if (payload != nullptr) _b.freeBuf(payload.cast());
      scheduleMicrotask(cb.close);
      if (completer.isCompleted) return;
      if (code == 0 && bytes != null && bytes.isNotEmpty) {
        completer.complete(_decodeConnectStatusList(bytes));
      } else {
        completer.complete(const {});
      }
    });

    final slot = _b.allocCbSlot(cb.nativeFunction.cast());
    int id = 0;
    try {
      id = _b.batchCheckOnlineStatus(
        _client,
        ptrs,
        ids.length,
        8000,
        _b.opTrampoline,
        slot,
      );
    } finally {
      for (final p in allocs) {
        calloc.free(p);
      }
      calloc.free(ptrs);
    }

    if (id == 0) {
      _b.freeCbSlot(slot);
      scheduleMicrotask(cb.close);
      return const {};
    }
    try {
      return await completer.future.timeout(const Duration(seconds: 10));
    } on TimeoutException {
      _b.freeCbSlot(slot);
      _cancelNativeId(id);
      scheduleMicrotask(cb.close);
      return const {};
    }
  }
}

/// Decodes protobuf `connect.StatusList` (repeated Status statuses = 1),
/// where each `Status` has `user_id = 1` (string) and `is_online = 2` (bool).
Map<String, bool> _decodeConnectStatusList(Uint8List data) {
  final result = <String, bool>{};
  int pos = 0;
  final end = data.length;
  while (pos < end) {
    final tagRes = _pbReadVarint(data, pos, end);
    if (tagRes == null) break;
    pos = tagRes.$2;
    final field = tagRes.$1 >> 3;
    final wire = tagRes.$1 & 7;
    if (field == 1 && wire == 2) {
      final lenRes = _pbReadVarint(data, pos, end);
      if (lenRes == null) break;
      final subStart = lenRes.$2;
      final subEnd = subStart + lenRes.$1;
      if (subEnd > end) break;
      final entry = _decodeConnectStatus(data, subStart, subEnd);
      if (entry != null) {
        result[entry.$1] = entry.$2;
      }
      pos = subEnd;
    } else {
      final next = _pbSkipValue(data, pos, end, wire);
      if (next == null) break;
      pos = next;
    }
  }
  return result;
}

(String, bool)? _decodeConnectStatus(Uint8List data, int start, int end) {
  String uid = '';
  bool online = false;
  int pos = start;
  while (pos < end) {
    final tagRes = _pbReadVarint(data, pos, end);
    if (tagRes == null) return null;
    pos = tagRes.$2;
    final field = tagRes.$1 >> 3;
    final wire = tagRes.$1 & 7;
    if (field == 1 && wire == 2) {
      final lenRes = _pbReadVarint(data, pos, end);
      if (lenRes == null) return null;
      final sStart = lenRes.$2;
      final sEnd = sStart + lenRes.$1;
      if (sEnd > end) return null;
      uid = utf8.decode(data.sublist(sStart, sEnd), allowMalformed: true).trim();
      pos = sEnd;
    } else if (field == 2 && wire == 0) {
      final valRes = _pbReadVarint(data, pos, end);
      if (valRes == null) return null;
      online = valRes.$1 != 0;
      pos = valRes.$2;
    } else {
      final next = _pbSkipValue(data, pos, end, wire);
      if (next == null) return null;
      pos = next;
    }
  }
  return uid.isEmpty ? null : (uid, online);
}

(int, int)? _pbReadVarint(Uint8List data, int pos, int end) {
  int val = 0;
  int shift = 0;
  while (pos < end && shift < 63) {
    final b = data[pos++];
    val |= (b & 0x7f) << shift;
    if ((b & 0x80) == 0) return (val, pos);
    shift += 7;
  }
  return null;
}

int? _pbSkipValue(Uint8List data, int pos, int end, int wire) {
  switch (wire) {
    case 0:
      return _pbReadVarint(data, pos, end)?.$2;
    case 1:
      return pos + 8 <= end ? pos + 8 : null;
    case 2:
      final lenRes = _pbReadVarint(data, pos, end);
      if (lenRes == null) return null;
      final next = lenRes.$2 + lenRes.$1;
      return next <= end ? next : null;
    case 5:
      return pos + 4 <= end ? pos + 4 : null;
    default:
      return null;
  }
}
