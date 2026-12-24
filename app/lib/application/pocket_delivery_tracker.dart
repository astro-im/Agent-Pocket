part of '../src/pocket_controller.dart';

/// Tracks outgoing message delivery confirmation from the desktop Connector
/// (`task.ack` / `stream.*` / `cli.event` / `session.history`) and protects
/// unsent, in-flight, or failed local messages from being overwritten on sync.
extension PocketDeliveryTrackerExtension on PocketController {
  /// Starts a timer waiting for the desktop Connector to acknowledge [entry].
  /// If no acknowledgement arrives before `_deliveryAckTimeout`, marks the
  /// message as failed (`status = 3`) so the user sees the retry badge.
  void _armDeliveryAckTimer(PocketSession sess, ChatEntry entry) {
    final key = entry.clientNonce.trim();
    if (key.isEmpty) return;
    _deliveryAckTimers.remove(key)?.cancel();
    _deliveryAckTimers[key] = Timer(_deliveryAckTimeout, () {
      _deliveryAckTimers.remove(key);
      if (entry.status != 2) return;
      entry.status = 3;
      final stillInFlight = sess.messages.any(
        (m) =>
            m.status == 0 ||
            m.status == 1 ||
            (m.status == 2 && _deliveryAckTimers.containsKey(m.clientNonce)),
      );
      if (!stillInFlight) {
        sess.running = false;
      }
      statusBanner = l10n.t(
        '电脑暂未响应消息，可能已休眠或离线（点击红色图标可重发）',
        'Desktop did not acknowledge in time (may be asleep/offline; tap red icon to retry)',
      );
      _scheduleSaveWorkspaceCache(immediate: true);
      _emitChange();
    });
  }

  void _cancelDeliveryAckTimer(String clientNonce) {
    final key = clientNonce.trim();
    if (key.isEmpty) return;
    _deliveryAckTimers.remove(key)?.cancel();
  }

  void _clearAllDeliveryAckTimers() {
    for (final t in _deliveryAckTimers.values) {
      t.cancel();
    }
    _deliveryAckTimers.clear();
  }

  /// Marks outgoing messages in [sess] that were waiting for desktop confirmation
  /// as delivered (`status = 5`) and cancels their ack timeout timers.
  void _markSessionOutgoingDelivered(PocketSession sess) {
    bool changed = false;
    for (final m in sess.messages) {
      if (m.kind != MessageKind.user && m.kind != MessageKind.cli) continue;
      final hasTimer =
          m.clientNonce.isNotEmpty && _deliveryAckTimers.containsKey(m.clientNonce);
      if (hasTimer) {
        _deliveryAckTimers.remove(m.clientNonce)?.cancel();
        if (m.status == 0 || m.status == 1 || m.status == 2) {
          m.status = 5;
          changed = true;
        }
      }
    }
    if (changed) {
      _scheduleSaveWorkspaceCache();
    }
  }

  bool _isOutgoingHistoryMatch(ChatEntry local, List<ChatEntry> remoteTail) {
    final localText = local.text.trim();
    final localAttCount = local.attachments.length;
    for (final remote in remoteTail) {
      if (remote.kind != local.kind) continue;
      if (remote.text.trim() != localText) continue;
      if (localAttCount == 0 || remote.attachments.length == localAttCount) {
        return true;
      }
    }
    return false;
  }

  /// Collects local outgoing messages that must survive a `session.history`
  /// refresh: sending (`0`/`1`), failed (`3`), cancelled (`4`), or awaiting
  /// desktop acknowledgement (`2` with an active ack timer).
  /// Any entry already present in the tail of [parsedRemote] is considered
  /// delivered and its ack timer is cleared instead of duplicating it.
  List<ChatEntry> _collectUnsyncedLocalOutgoing(
    PocketSession sess,
    List<ChatEntry> parsedRemote,
  ) {
    final tailStart = parsedRemote.length > 8 ? parsedRemote.length - 8 : 0;
    final remoteTail = parsedRemote.sublist(tailStart);
    final preserved = <ChatEntry>[];
    for (final m in sess.messages) {
      if (m.kind != MessageKind.user && m.kind != MessageKind.cli) continue;
      final awaitingAck = m.status == 2 &&
          m.clientNonce.isNotEmpty &&
          _deliveryAckTimers.containsKey(m.clientNonce);
      final isPendingOrFailed =
          m.status == 0 || m.status == 1 || m.status == 3 || m.status == 4;
      if (!awaitingAck && !isPendingOrFailed) continue;

      if (_isOutgoingHistoryMatch(m, remoteTail)) {
        _cancelDeliveryAckTimer(m.clientNonce);
        continue;
      }
      preserved.add(m);
    }
    return preserved;
  }
}
