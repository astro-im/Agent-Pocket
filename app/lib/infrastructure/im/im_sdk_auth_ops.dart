part of '../../src/im_sdk_ffi.dart';

/// User authentication, session token refresh, and account settings operations.
mixin _ImSdkAuthOps on _ImSdkBase {
  Future<void> logout() async {
    if (_client == nullptr) return;
    try {
      await _runGuardedOp(
        opName: 'logout',
        timeout: const Duration(seconds: 5),
        throwOnZeroId: false,
        swallowTimeout: true,
        ignoreErrorCode: true,
        start: (tramp, slot) => _b.logout(_client, tramp, slot),
      );
    } catch (_) {}
  }

  Future<void> createUser(String account, String password, String nickname) async {
    final a = account.toNativeUtf8();
    final p = password.toNativeUtf8();
    final n = nickname.toNativeUtf8();
    final empty = ''.toNativeUtf8();
    try {
      await _runGuardedOp(
        opName: 'createUser',
        timeout: const Duration(seconds: 20),
        start: (tramp, slot) =>
            _b.createUser(_client, a, p, n, empty, empty, 15000, tramp, slot),
      );
    } finally {
      calloc.free(a);
      calloc.free(p);
      calloc.free(n);
      calloc.free(empty);
    }
  }

  Future<AuthSessionResult> _runSessionOp({
    required String opName,
    required Duration timeout,
    required int Function(
      Pointer<NativeFunction<_SessionCbNative>> trampoline,
      Pointer<Void> slot,
    ) start,
    required AuthSessionResult? Function(
      int code,
      String userId,
      String accessToken,
      String refreshToken,
      int exp,
      int rexp,
    ) buildResult,
  }) async {
    final completer = Completer<AuthSessionResult>();
    late final NativeCallable<_SessionCbNative> cb;
    cb = NativeCallable<_SessionCbNative>.listener(
      (
        int opId,
        int code,
        Pointer<Utf8> msg,
        Pointer<Utf8> uid,
        Pointer<Utf8> at,
        Pointer<Utf8> rt,
        int exp,
        int rexp,
        Pointer<Void> _,
      ) {
        final errText = _takeStr(msg);
        final userId = _takeStr(uid);
        final accessToken = _takeStr(at);
        final refreshToken = _takeStr(rt);
        scheduleMicrotask(cb.close);
        if (completer.isCompleted) return;
        final built = buildResult(code, userId, accessToken, refreshToken, exp, rexp);
        if (built != null) {
          completer.complete(built);
        } else {
          completer.completeError(StateError('$opName failed ($code): $errText'));
        }
      },
    );
    final slot = _b.allocCbSlot(cb.nativeFunction.cast());
    final id = start(_b.sessionTrampoline, slot);
    if (id == 0) {
      _b.freeCbSlot(slot);
      scheduleMicrotask(cb.close);
      throw StateError('$opName returned 0');
    }
    try {
      return await completer.future.timeout(timeout);
    } on TimeoutException {
      _b.freeCbSlot(slot);
      _cancelNativeId(id);
      scheduleMicrotask(cb.close);
      rethrow;
    }
  }

  Future<AuthSessionResult> signInWithSession(String account, String password) async {
    final a = account.toNativeUtf8();
    final p = password.toNativeUtf8();
    try {
      return await _runSessionOp(
        opName: 'signIn',
        timeout: const Duration(seconds: 20),
        start: (tramp, slot) => _b.signIn(_client, a, p, 15000, tramp, slot),
        buildResult: (code, uid, at, rt, exp, rexp) => (code == 0 && uid.isNotEmpty)
            ? AuthSessionResult(
                userId: uid,
                accessToken: at,
                refreshToken: rt,
                expiresAt: exp,
                refreshExpiresAt: rexp,
              )
            : null,
      );
    } finally {
      calloc.free(a);
      calloc.free(p);
    }
  }

  Future<AuthSessionResult> authWithToken(String accessToken) async {
    final tPtr = accessToken.toNativeUtf8();
    try {
      return await _runSessionOp(
        opName: 'authWithToken',
        timeout: const Duration(seconds: 15),
        start: (tramp, slot) => _b.authToken(_client, tPtr, 12000, tramp, slot),
        buildResult: (code, uid, at, rt, exp, rexp) => (code == 0 && uid.isNotEmpty)
            ? AuthSessionResult(
                userId: uid,
                accessToken: at.isNotEmpty ? at : accessToken,
                refreshToken: rt,
                expiresAt: exp,
                refreshExpiresAt: rexp,
              )
            : null,
      );
    } finally {
      calloc.free(tPtr);
    }
  }

  Future<AuthSessionResult> refreshToken(String userId, String refreshToken) async {
    final uPtr = userId.toNativeUtf8();
    final rPtr = refreshToken.toNativeUtf8();
    try {
      return await _runSessionOp(
        opName: 'refreshToken',
        timeout: const Duration(seconds: 15),
        start: (tramp, slot) => _b.refreshToken(_client, uPtr, rPtr, 12000, tramp, slot),
        buildResult: (code, uid, at, rt, exp, rexp) => (code == 0 && at.isNotEmpty)
            ? AuthSessionResult(
                userId: uid.isNotEmpty ? uid : userId,
                accessToken: at,
                refreshToken: rt.isNotEmpty ? rt : refreshToken,
                expiresAt: exp,
                refreshExpiresAt: rexp,
              )
            : null,
      );
    } finally {
      calloc.free(uPtr);
      calloc.free(rPtr);
    }
  }

  Future<String> signIn(String account, String password) async {
    final res = await signInWithSession(account, password);
    return res.userId;
  }

  Future<void> configureFriendOnlyPrivacy() async {
    final completer = Completer<void>();
    late final NativeCallable<_SettingsCbNative> cb;
    cb = NativeCallable<_SettingsCbNative>.listener((
      int reqId,
      int code,
      Pointer<Utf8> msg,
      Pointer<Void> _,
      Pointer<Void> __,
    ) {
      _takeStr(msg);
      scheduleMicrotask(cb.close);
      if (!completer.isCompleted) completer.complete();
    });
    final patch = calloc<ImSdkUserSettingsPatch>();
    try {
      patch.ref.structSize = sizeOf<ImSdkUserSettingsPatch>();
      patch.ref.hasAllowAddById = 1;
      patch.ref.allowAddById = 1;
      patch.ref.hasFriendNeedVerify = 1;
      patch.ref.friendNeedVerify = 0;
      patch.ref.hasWhoCanMessage = 1;
      patch.ref.whoCanMessage = 0; // IM_WHO_CAN_MESSAGE_FRIENDS
      final slot = _b.allocCbSlot(cb.nativeFunction.cast());
      final id = _b.updateSettings(_client, patch, 10000, _b.settingsTrampoline, slot);
      if (id == 0) {
        _b.freeCbSlot(slot);
        scheduleMicrotask(cb.close);
        return;
      }
      try {
        await completer.future.timeout(const Duration(seconds: 12));
      } on TimeoutException {
        _b.freeCbSlot(slot);
        _cancelNativeId(id);
        scheduleMicrotask(cb.close);
        rethrow;
      }
    } finally {
      calloc.free(patch);
    }
  }
}
