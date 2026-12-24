part of '../../main.dart';

/// Unified top status bar for the global Astro IM relay connection state.
/// Renders nothing when online; shows reconnecting/offline state + retry action otherwise.
class _ConnectionStatusBanner extends StatelessWidget {
  final PocketController ctrl;
  final _PocketPalette p;

  const _ConnectionStatusBanner({required this.ctrl, required this.p});

  @override
  Widget build(BuildContext context) {
    final conn = ctrl.connectionState;
    if (conn.isOnline) return const SizedBox.shrink();

    final l = ctrl.l10n;
    final isConnecting = conn.isConnecting || ctrl.syncing;
    final accentColor = isConnecting ? p.warning : p.danger;
    final bgColor = isConnecting
        ? p.warningSoft
        : p.danger.withValues(alpha: p.isDark ? 0.18 : 0.10);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: bgColor,
        border: Border(
          bottom: BorderSide(color: accentColor.withValues(alpha: 0.35)),
        ),
      ),
      child: Row(
        children: [
          if (isConnecting)
            SizedBox(
              width: 13,
              height: 13,
              child: CircularProgressIndicator(strokeWidth: 1.8, color: accentColor),
            )
          else
            Icon(Icons.cloud_off_rounded, size: 15, color: accentColor),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              conn.detail.isNotEmpty
                  ? conn.detail
                  : (isConnecting
                      ? l.t('正在连接中转服务…', 'Connecting to relay…')
                      : l.t('与中转服务已断开', 'Disconnected from relay')),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: accentColor,
              ),
            ),
          ),
          if (!isConnecting) ...[
            const SizedBox(width: 8),
            GestureDetector(
              onTap: ctrl.reconnectRelay,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: accentColor.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(99),
                  border: Border.all(color: accentColor.withValues(alpha: 0.4)),
                ),
                child: Text(
                  l.t('重连', 'Retry'),
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: accentColor,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

Color _relayOrMachineDotColor(PocketController c, _PocketPalette p) {
  final conn = c.connectionState;
  if (conn.isConnecting) return p.warning;
  if (conn.isOffline) return p.danger;
  if (c.selectedMachineFilter != 'all') {
    return c.isMachineOnline(c.selectedMachineFilter) ? p.success : p.text3;
  }
  return c.onlineMachineCount > 0 ? p.success : p.text3;
}
