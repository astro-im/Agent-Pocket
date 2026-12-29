part of '../../src/im_sdk_ffi.dart';

/// Friend, contact-list, friend-request, and online presence operations backed by `im_net_sdk`.
mixin _ImSdkPresenceOps on _ImSdkBase {
  Future<void> sendFriendRequest(String targetUserId, String message) async {
    if (_client == nullptr || targetUserId.isEmpty) {
      throw StateError('sendFriendRequest: client not initialized');
    }
    final targetPtr = targetUserId.toNativeUtf8();
    final msgPtr = message.toNativeUtf8();
    try {
      await _runGuardedOp(
        opName: 'sendFriendRequest',
        timeout: const Duration(seconds: 12),
        start: (tramp, slot) => _b.addContact(
          _client,
          targetPtr,
          0, // kAddByUserId
          targetPtr,
          msgPtr,
          10000,
          tramp,
          slot,
        ),
      );
    } finally {
      calloc.free(targetPtr);
      calloc.free(msgPtr);
    }
  }

  Future<void> removeContact(String targetUserId) async {
    if (_client == nullptr || targetUserId.isEmpty) return;
    final body = _encodeContactRemove(targetUserId);
    final modPtr = 'CONTACT'.toNativeUtf8();
    final methodPtr = 'remove'.toNativeUtf8();
    final targetPtr = targetUserId.toNativeUtf8();
    final bodyPtr = body.isEmpty ? nullptr : calloc<Uint8>(body.length);
    if (body.isNotEmpty) {
      bodyPtr.asTypedList(body.length).setAll(0, body);
    }
    try {
      await _runGuardedOp(
        opName: 'removeContact',
        timeout: const Duration(seconds: 10),
        throwOnZeroId: false,
        swallowTimeout: true,
        ignoreErrorCode: true,
        start: (tramp, slot) => _b.clientRequestTo(
          _client,
          modPtr,
          methodPtr,
          targetPtr,
          bodyPtr,
          body.length,
          8000,
          tramp,
          slot,
        ),
      );
    } finally {
      calloc.free(modPtr);
      calloc.free(methodPtr);
      calloc.free(targetPtr);
      if (bodyPtr != nullptr) calloc.free(bodyPtr);
    }
  }

  Future<void> setContactRemark(String targetUserId, String remark) async {
    if (_client == nullptr || targetUserId.isEmpty) {
      throw StateError('setContactRemark: client not initialized');
    }
    final body = _encodeContactRemark(targetUserId, remark);
    final modPtr = 'CONTACT'.toNativeUtf8();
    final methodPtr = 'remark'.toNativeUtf8();
    final targetPtr = targetUserId.toNativeUtf8();
    final bodyPtr = body.isEmpty ? nullptr : calloc<Uint8>(body.length);
    if (body.isNotEmpty) {
      bodyPtr.asTypedList(body.length).setAll(0, body);
    }
    try {
      await _runGuardedOp(
        opName: 'setContactRemark',
        timeout: const Duration(seconds: 10),
        start: (tramp, slot) => _b.clientRequestTo(
          _client,
          modPtr,
          methodPtr,
          targetPtr,
          bodyPtr,
          body.length,
          8000,
          tramp,
          slot,
        ),
      );
    } finally {
      calloc.free(modPtr);
      calloc.free(methodPtr);
      calloc.free(targetPtr);
      if (bodyPtr != nullptr) calloc.free(bodyPtr);
    }
  }

  Future<Uint8List?> _rawSelfRequest(String module, String method, List<int> bodyBytes) async {
    if (_client == nullptr) return null;
    final modPtr = module.toNativeUtf8();
    final methodPtr = method.toNativeUtf8();
    final bodyPtr = bodyBytes.isEmpty ? nullptr : calloc<Uint8>(bodyBytes.length);
    if (bodyBytes.isNotEmpty) {
      bodyPtr.asTypedList(bodyBytes.length).setAll(0, bodyBytes);
    }
    final completer = Completer<Uint8List?>();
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
      if (!completer.isCompleted) {
        completer.complete(code == 0 ? bytes : null);
      }
    });
    final slot = _b.allocCbSlot(cb.nativeFunction.cast());
    int id = 0;
    try {
      id = _b.clientRequest(
        _client,
        modPtr,
        methodPtr,
        bodyPtr,
        bodyBytes.length,
        8000,
        _b.opTrampoline,
        slot,
      );
    } finally {
      calloc.free(modPtr);
      calloc.free(methodPtr);
      if (bodyPtr != nullptr) calloc.free(bodyPtr);
    }
    if (id == 0) {
      _b.freeCbSlot(slot);
      scheduleMicrotask(cb.close);
      return null;
    }
    try {
      return await completer.future.timeout(const Duration(seconds: 10));
    } on TimeoutException {
      _b.freeCbSlot(slot);
      _cancelNativeId(id);
      scheduleMicrotask(cb.close);
      return null;
    }
  }

  Future<List<ContactEntry>> listContacts() async {
    // ContactQuery { relationship=1 (FRIEND), page=1, page_size=100 }
    final bytes = await _rawSelfRequest('CONTACT', 'list', const [0x08, 0x01, 0x18, 0x01, 0x20, 0x64]);
    if (bytes == null || bytes.isEmpty) return const [];
    return _decodeContactList(bytes);
  }

  Future<List<SentFriendRequestEntry>> listSentFriendRequests({int status = 2}) async {
    // RequestQuery { status=status, page=1, page_size=20, role=1 (SENT) }
    final query = <int>[0x08, status & 0x7f, 0x10, 0x01, 0x18, 0x14, 0x20, 0x01];
    final bytes = await _rawSelfRequest('CONTACT', 'requests', query);
    if (bytes == null || bytes.isEmpty) return const [];
    return _decodeSentFriendRequestList(bytes);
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

List<ContactEntry> _decodeContactList(Uint8List data) {
  final out = <ContactEntry>[];
  int pos = 0;
  final end = data.length;
  while (pos < end) {
    final tag = _pbReadVarint(data, pos, end);
    if (tag == null) break;
    pos = tag.$2;
    final field = tag.$1 >> 3;
    final wire = tag.$1 & 7;
    if (field == 1 && wire == 2) {
      final len = _pbReadVarint(data, pos, end);
      if (len == null || len.$2 + len.$1 > end) break;
      final item = _decodeContactEntry(data, len.$2, len.$2 + len.$1);
      if (item != null) out.add(item);
      pos = len.$2 + len.$1;
    } else {
      final next = _pbSkipValue(data, pos, end, wire);
      if (next == null) break;
      pos = next;
    }
  }
  return out;
}

List<int> _encodeVarint(int value) {
  final out = <int>[];
  var v = value;
  while (v >= 0x80) {
    out.add((v & 0x7f) | 0x80);
    v >>= 7;
  }
  out.add(v & 0x7f);
  return out;
}

void _appendPbStringField(List<int> out, int fieldNumber, String value) {
  if (value.isEmpty) return;
  final bytes = utf8.encode(value);
  out.addAll(_encodeVarint((fieldNumber << 3) | 2));
  out.addAll(_encodeVarint(bytes.length));
  out.addAll(bytes);
}

List<int> _encodeContactRemove(String targetUserId) {
  final out = <int>[];
  _appendPbStringField(out, 1, targetUserId);
  return out;
}

List<int> _encodeContactRemark(String targetUserId, String remark) {
  final out = <int>[];
  _appendPbStringField(out, 1, targetUserId);
  _appendPbStringField(out, 2, remark);
  return out;
}

ContactEntry? _decodeContactEntry(Uint8List data, int start, int end) {
  String uid = '';
  String nickname = '';
  String remark = '';
  int relationship = 1;
  int onlineStatus = 0;
  int pos = start;
  while (pos < end) {
    final tag = _pbReadVarint(data, pos, end);
    if (tag == null) return null;
    pos = tag.$2;
    final field = tag.$1 >> 3;
    final wire = tag.$1 & 7;
    if ((field == 1 || field == 3 || field == 5) && wire == 2) {
      final len = _pbReadVarint(data, pos, end);
      if (len == null || len.$2 + len.$1 > end) return null;
      final s = utf8.decode(data.sublist(len.$2, len.$2 + len.$1), allowMalformed: true).trim();
      if (field == 1) uid = s;
      if (field == 3) nickname = s;
      if (field == 5) remark = s;
      pos = len.$2 + len.$1;
    } else if ((field == 6 || field == 7) && wire == 0) {
      final v = _pbReadVarint(data, pos, end);
      if (v == null) return null;
      if (field == 6) relationship = v.$1;
      if (field == 7) onlineStatus = v.$1;
      pos = v.$2;
    } else {
      final next = _pbSkipValue(data, pos, end, wire);
      if (next == null) return null;
      pos = next;
    }
  }
  if (uid.isEmpty || (relationship != 0 && relationship != 1)) return null;
  return ContactEntry(
    userId: uid,
    nickname: nickname,
    remark: remark,
    online: onlineStatus != 0,
  );
}

List<SentFriendRequestEntry> _decodeSentFriendRequestList(Uint8List data) {
  final out = <SentFriendRequestEntry>[];
  int pos = 0;
  final end = data.length;
  while (pos < end) {
    final tag = _pbReadVarint(data, pos, end);
    if (tag == null) break;
    pos = tag.$2;
    final field = tag.$1 >> 3;
    final wire = tag.$1 & 7;
    if (field == 1 && wire == 2) {
      final len = _pbReadVarint(data, pos, end);
      if (len == null || len.$2 + len.$1 > end) break;
      final item = _decodeSentFriendRequestEntry(data, len.$2, len.$2 + len.$1);
      if (item != null) out.add(item);
      pos = len.$2 + len.$1;
    } else {
      final next = _pbSkipValue(data, pos, end, wire);
      if (next == null) break;
      pos = next;
    }
  }
  return out;
}

SentFriendRequestEntry? _decodeSentFriendRequestEntry(Uint8List data, int start, int end) {
  int reqId = 0;
  String targetId = '';
  String message = '';
  String reason = '';
  int status = 0;
  int reqTime = 0;
  int pos = start;
  while (pos < end) {
    final tag = _pbReadVarint(data, pos, end);
    if (tag == null) return null;
    pos = tag.$2;
    final field = tag.$1 >> 3;
    final wire = tag.$1 & 7;
    if ((field == 5 || field == 11 || field == 12) && wire == 2) {
      final len = _pbReadVarint(data, pos, end);
      if (len == null || len.$2 + len.$1 > end) return null;
      final s = utf8.decode(data.sublist(len.$2, len.$2 + len.$1), allowMalformed: true).trim();
      if (field == 5) message = s;
      if (field == 11) reason = s;
      if (field == 12) targetId = s;
      pos = len.$2 + len.$1;
    } else if ((field == 1 || field == 7 || field == 8) && wire == 0) {
      final v = _pbReadVarint(data, pos, end);
      if (v == null) return null;
      if (field == 1) reqId = v.$1;
      if (field == 7) status = v.$1;
      if (field == 8) reqTime = v.$1;
      pos = v.$2;
    } else {
      final next = _pbSkipValue(data, pos, end, wire);
      if (next == null) return null;
      pos = next;
    }
  }
  if (targetId.isEmpty && reqId == 0) return null;
  return SentFriendRequestEntry(
    requestId: reqId,
    targetId: targetId,
    message: message,
    reason: reason,
    status: status,
    requestTimeMs: reqTime,
  );
}
