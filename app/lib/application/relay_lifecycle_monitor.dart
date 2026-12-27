import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';

/// Coordinates OS network reachability and foreground recovery retries for the
/// IM relay SDK, keeping platform connectivity concerns out of `PocketController`.
class RelayLifecycleMonitor {
  RelayLifecycleMonitor({
    required this.onSystemNetworkChanged,
    required this.onTriggerEnsure,
    required this.isOnline,
    required this.isSignedIn,
    required this.log,
    Connectivity? connectivity,
    this.initialRetryDelay = const Duration(seconds: 5),
    this.maxRetryDelay = const Duration(seconds: 12),
  }) : _connectivity = connectivity;

  final void Function(bool available) onSystemNetworkChanged;
  final Future<bool> Function(int reason) onTriggerEnsure;
  final bool Function() isOnline;
  final bool Function() isSignedIn;
  final void Function(String tag, String msg) log;
  final Duration initialRetryDelay;
  final Duration maxRetryDelay;

  Connectivity? _connectivity;
  StreamSubscription<List<ConnectivityResult>>? _connSub;
  Timer? _recoveryTimer;
  bool _started = false;
  bool _disposed = false;
  bool _foreground = true;
  bool _networkAvailable = true;
  bool _checkInFlight = false;
  int _recoveryAttempt = 0;

  bool get isForeground => _foreground;
  bool get isNetworkAvailable => _networkAvailable;

  static bool hasUsableNetwork(List<ConnectivityResult> results) {
    if (results.isEmpty) return false;
    return results.any((r) => r != ConnectivityResult.none);
  }

  Future<void> start() async {
    if (_started || _disposed) return;
    _started = true;
    try {
      final conn = _connectivity ??= Connectivity();
      final initial = await conn.checkConnectivity();
      _applyNetworkState(hasUsableNetwork(initial), source: 'init');
      _connSub = conn.onConnectivityChanged.listen(
        (results) {
          final next = hasUsableNetwork(results);
          final prev = _networkAvailable;
          _applyNetworkState(next, source: 'change');
          if (next && !prev && _foreground && isSignedIn() && !isOnline()) {
            unawaited(_runEnsure(1, label: 'network_restored'));
          }
        },
        onError: (Object e) => log('network', 'connectivity stream error: $e'),
      );
    } catch (e) {
      // MissingPluginException in headless unit tests is expected; stay online-assumed.
      log('network', 'connectivity unavailable (assumed online): $e');
    }
  }

  void _applyNetworkState(bool available, {required String source}) {
    final changed = _networkAvailable != available;
    _networkAvailable = available;
    onSystemNetworkChanged(available);
    if (changed || source == 'init') {
      log('network', 'systemNetwork available=$available source=$source');
    }
    if (!available) {
      _cancelRecoveryTimer();
    }
  }

  Future<void> refreshSystemNetwork() async {
    if (_disposed) return;
    try {
      final conn = _connectivity ??= Connectivity();
      final results = await conn.checkConnectivity();
      _applyNetworkState(hasUsableNetwork(results), source: 'resume');
    } catch (_) {}
  }

  void setForeground(bool foreground) {
    _foreground = foreground;
    if (!foreground) {
      _cancelRecoveryTimer();
    } else if (isSignedIn() && !isOnline()) {
      scheduleRecoveryIfNeeded();
    }
  }

  void onOnlineStateChanged(bool online) {
    if (online) {
      _recoveryAttempt = 0;
      _cancelRecoveryTimer();
    } else if (_foreground && isSignedIn() && _networkAvailable) {
      scheduleRecoveryIfNeeded();
    }
  }

  void scheduleRecoveryIfNeeded() {
    if (_disposed || !_foreground || !isSignedIn() || isOnline() || !_networkAvailable) {
      return;
    }
    if (_recoveryTimer != null) return;
    final delay = _recoveryAttempt == 0 ? initialRetryDelay : maxRetryDelay;
    log('relay', 'schedule foreground recovery in ${delay.inSeconds}s (attempt=${_recoveryAttempt + 1})');
    _recoveryTimer = Timer(delay, () {
      _recoveryTimer = null;
      if (_disposed || !_foreground || !isSignedIn() || isOnline() || !_networkAvailable) {
        return;
      }
      _recoveryAttempt += 1;
      // IM_CHECK_MANUAL_RETRY (2) interrupts stale SDK backoff when user is actively waiting in foreground.
      unawaited(_runEnsure(2, label: 'fg_recovery'));
    });
  }

  Future<void> _runEnsure(int reason, {required String label}) async {
    if (_disposed || _checkInFlight) return;
    _checkInFlight = true;
    try {
      log('relay', 'lifecycle ensure start label=$label reason=$reason');
      final ok = await onTriggerEnsure(reason);
      if (ok) {
        _recoveryAttempt = 0;
        _cancelRecoveryTimer();
      } else {
        scheduleRecoveryIfNeeded();
      }
    } finally {
      _checkInFlight = false;
    }
  }

  void _cancelRecoveryTimer() {
    _recoveryTimer?.cancel();
    _recoveryTimer = null;
  }

  void dispose() {
    _disposed = true;
    _cancelRecoveryTimer();
    unawaited(_connSub?.cancel());
    _connSub = null;
  }
}
