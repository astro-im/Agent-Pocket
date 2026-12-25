part of '../src/pocket_controller.dart';

/// Tracks desktop read/receipt state for outgoing messages (`task.ack`,
/// `stream.*`, `cli.event`, `session.history`) with desktop as the source of
/// truth, and protects unsent, unread, or failed local messages on sync.
extension PocketDeliveryTrackerExtension on PocketController {
  /// Starts a soft wait timer for desktop acknowledgement.
  /// Unlike send errors (`status = 3`), a sleeping/offline desktop does NOT
  /// mark the message as failed (the message is already persisted on IM relay
  /// and will be delivered automatically when the desktop wakes up). Instead,
  /// it keeps `status = 2` (unread) and stops the local `running` spinner so
  /// the UI does not appear stuck.
  void _armDeliveryAckTimer(PocketSession sess, ChatEntry entry) {
    final key = entry.clientNonce.trim();
    if (key.isEmpty) return;
    _deliveryAckTimers.remove(key)?.cancel();
    _deliveryAckTimers[key] = Timer(_deliveryAckTimeout, () {
      _deliveryAckTimers.remove(key);
      if (entry.status != 2) return;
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
        '消息已暂存云端，等待电脑上线接收',
        'Message queued on relay; waiting for desktop to come online',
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

  /// Marks outgoing messages in [sess] that were waiting for desktop receipt
  /// as read by desktop (`status = 6`) and cancels their wait timers.
  void _markSessionOutgoingDelivered(PocketSession sess) {
    bool changed = false;
    for (final m in sess.messages) {
      if (m.kind != MessageKind.user && m.kind != MessageKind.cli) continue;
      final hasTimer =
          m.clientNonce.isNotEmpty && _deliveryAckTimers.containsKey(m.clientNonce);
      final isLocalUnread = m.clientNonce.isNotEmpty && m.status == 2;
      if (hasTimer) {
        _deliveryAckTimers.remove(m.clientNonce)?.cancel();
      }
      if ((hasTimer && (m.status == 0 || m.status == 1 || m.status == 2)) ||
          isLocalUnread) {
        m.status = 6; // read by desktop
        changed = true;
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
  /// refresh: sending (`0`/`1`), failed (`3`), cancelled (`4`), or unread by
  /// desktop (`2` with a clientNonce). Any entry already present in the tail
  /// of [parsedRemote] is considered read/synced by desktop and deduplicated.
  List<ChatEntry> _collectUnsyncedLocalOutgoing(
    PocketSession sess,
    List<ChatEntry> parsedRemote,
  ) {
    final tailStart = parsedRemote.length > 8 ? parsedRemote.length - 8 : 0;
    final remoteTail = parsedRemote.sublist(tailStart);
    final preserved = <ChatEntry>[];
    for (final m in sess.messages) {
      if (m.kind != MessageKind.user && m.kind != MessageKind.cli) continue;
      final isLocalUnread = m.status == 2 && m.clientNonce.isNotEmpty;
      final isPendingOrFailed =
          m.status == 0 || m.status == 1 || m.status == 3 || m.status == 4;
      if (!isLocalUnread && !isPendingOrFailed) continue;

      if (_isOutgoingHistoryMatch(m, remoteTail)) {
        _cancelDeliveryAckTimer(m.clientNonce);
        continue;
      }
      preserved.add(m);
    }
    return preserved;
  }
}
