part of '../../main.dart';

class _WeChatVoiceOverlay extends StatelessWidget {
  final String transcript;
  final _VoiceHoldZone zone;
  final double soundLevel;
  final bool finalizing;
  final bool speechUnavailable;
  final String? speechError;
  final AppL10n l10n;

  const _WeChatVoiceOverlay({
    required this.transcript,
    required this.zone,
    required this.soundLevel,
    required this.finalizing,
    required this.speechUnavailable,
    this.speechError,
    required this.l10n,
  });

  @override
  Widget build(BuildContext context) {
    final isCancel = zone == _VoiceHoldZone.cancel;
    final isEdit = zone == _VoiceHoldZone.edit;
    final isSend = zone == _VoiceHoldZone.send;
    final bubbleColor = isCancel
        ? const Color(0xFFE56671)
        : (isEdit ? const Color(0xFF947EFF) : const Color(0xFF3EC486));
    const bubbleTextColor = Colors.white;
    final hintText = finalizing
        ? l10n.t('正在完成识别…', 'Finalizing recognition…')
        : (isCancel
            ? l10n.t('松手 取消', 'Release to cancel')
            : (isEdit
                ? l10n.t('松手 编辑', 'Release to edit')
                : l10n.t('松手 发送', 'Release to send')));

    final hasText = transcript.isNotEmpty;
    final displayText = hasText
        ? transcript
        : (speechError != null
            ? speechError!
            : (speechUnavailable
                ? l10n.t('当前设备无可用的离线语音服务', 'Offline speech recognition unavailable')
                : l10n.t('正在聆听，请直接说话…', 'Listening, start speaking…')));

    const barWeights = <double>[0.45, 0.78, 1.0, 0.78, 0.45];
    final normalizedLevel = (soundLevel / 10.0).clamp(0.0, 1.0);

    return Positioned.fill(
      child: IgnorePointer(
        child: Material(
          color: Colors.black.withValues(alpha: 0.74),
          child: Column(
            children: [
              const Spacer(flex: 3),
              // Center live transcription bubble (WeChat style)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 140),
                  width: double.infinity,
                  constraints: const BoxConstraints(minHeight: 88, maxHeight: 220),
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
                  decoration: BoxDecoration(
                    color: bubbleColor,
                    borderRadius: BorderRadius.circular(22),
                    boxShadow: [
                      BoxShadow(
                        color: bubbleColor.withValues(alpha: 0.28),
                        blurRadius: 20,
                        offset: const Offset(0, 6),
                      ),
                    ],
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Flexible(
                        child: SingleChildScrollView(
                          reverse: true,
                          child: Text(
                            displayText,
                            style: TextStyle(
                              fontSize: hasText ? 19 : 15,
                              fontWeight: hasText ? FontWeight.w500 : FontWeight.w400,
                              height: 1.42,
                              color: bubbleTextColor,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          if (hasText && !finalizing && !isCancel)
                            Text(
                              l10n.t('实时识别中', 'Live'),
                              style: TextStyle(
                                fontSize: 11.5,
                                color: bubbleTextColor.withValues(alpha: 0.75),
                              ),
                            )
                          else if (finalizing)
                            Text(
                              l10n.t('识别收尾中…', 'Finalizing…'),
                              style: TextStyle(
                                fontSize: 11.5,
                                color: bubbleTextColor.withValues(alpha: 0.85),
                              ),
                            ),
                          const Spacer(),
                          ...List.generate(barWeights.length, (i) {
                            final h = isCancel
                                ? 5.0
                                : (5.0 + normalizedLevel * 14.0 * barWeights[i]);
                            return AnimatedContainer(
                              duration: const Duration(milliseconds: 80),
                              width: 3,
                              height: h,
                              margin: const EdgeInsets.symmetric(horizontal: 1.5),
                              decoration: BoxDecoration(
                                color: bubbleTextColor.withValues(alpha: 0.65),
                                borderRadius: BorderRadius.circular(99),
                              ),
                            );
                          }),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                hintText,
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w600,
                  color: isCancel
                      ? const Color(0xFFFF9AA2)
                      : (isEdit ? const Color(0xFFC8BCFF) : Colors.white.withValues(alpha: 0.88)),
                ),
              ),
              if (isSend && !finalizing) ...[
                const SizedBox(height: 4),
                Text(
                  l10n.t('上滑左侧取消 · 上滑右侧编辑', 'Slide up-left to cancel · up-right to edit'),
                  style: TextStyle(
                    fontSize: 12,
                    color: Colors.white.withValues(alpha: 0.52),
                  ),
                ),
              ],
              const Spacer(flex: 3),

              // Left (取消) & Right (编辑) angled pill zones
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 18),
                child: Row(
                  children: [
                    Expanded(
                      child: AnimatedScale(
                        scale: isCancel ? 1.06 : 1.0,
                        duration: const Duration(milliseconds: 140),
                        child: Transform.rotate(
                          angle: -0.11,
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 140),
                            height: 64,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: isCancel
                                  ? const Color(0xFFE2636E)
                                  : Colors.white.withValues(alpha: 0.18),
                              borderRadius: BorderRadius.circular(32),
                              border: Border.all(
                                color: isCancel
                                    ? Colors.white.withValues(alpha: 0.55)
                                    : Colors.white.withValues(alpha: 0.14),
                                width: isCancel ? 1.5 : 1.0,
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.close_rounded,
                                  size: 19,
                                  color: Colors.white.withValues(alpha: isCancel ? 1.0 : 0.85),
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  l10n.t('取消', 'Cancel'),
                                  style: TextStyle(
                                    fontSize: 15.5,
                                    fontWeight: isCancel ? FontWeight.w600 : FontWeight.w500,
                                    color: Colors.white,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 22),
                    Expanded(
                      child: AnimatedScale(
                        scale: isEdit ? 1.06 : 1.0,
                        duration: const Duration(milliseconds: 140),
                        child: Transform.rotate(
                          angle: 0.11,
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 140),
                            height: 64,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: isEdit
                                  ? const Color(0xFF947EFF)
                                  : Colors.white.withValues(alpha: 0.18),
                              borderRadius: BorderRadius.circular(32),
                              border: Border.all(
                                color: isEdit
                                    ? Colors.white.withValues(alpha: 0.55)
                                    : Colors.white.withValues(alpha: 0.14),
                                width: isEdit ? 1.5 : 1.0,
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.edit_rounded,
                                  size: 18,
                                  color: Colors.white.withValues(alpha: isEdit ? 1.0 : 0.85),
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  l10n.t('编辑', 'Edit'),
                                  style: TextStyle(
                                    fontSize: 15.5,
                                    fontWeight: isEdit ? FontWeight.w600 : FontWeight.w500,
                                    color: Colors.white,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),

              // Bottom curved speaking arc
              ClipRect(
                child: Align(
                  alignment: Alignment.topCenter,
                  heightFactor: 0.52,
                  child: Container(
                    width: MediaQuery.of(context).size.width * 1.25,
                    height: 190,
                    decoration: BoxDecoration(
                      color: isSend
                          ? Colors.white.withValues(alpha: 0.82)
                          : Colors.white.withValues(alpha: 0.24),
                      borderRadius: const BorderRadius.vertical(
                        top: Radius.elliptical(340, 120),
                      ),
                    ),
                    padding: const EdgeInsets.only(top: 32),
                    alignment: Alignment.topCenter,
                    child: Icon(
                      Icons.graphic_eq_rounded,
                      size: 28,
                      color: isSend
                          ? const Color(0xFF222631)
                          : Colors.white70,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
