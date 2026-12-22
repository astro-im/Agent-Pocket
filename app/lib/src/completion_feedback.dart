import 'dart:async';

import 'package:flutter/services.dart';

/// Plays Agent-Pocket's custom completion chime and tactile feedback via
/// platform-native channels (AVAudioPlayer + UINotificationFeedbackGenerator on
/// iOS; SoundPool + Vibrator waveform on Android) with a graceful fallback for
/// tests and unsupported platforms.
class CompletionFeedback {
  CompletionFeedback._();

  static const MethodChannel _channel = MethodChannel('com.agentpocket/feedback');

  static const String doneSoundAsset = 'assets/sounds/agent_done.wav';
  static const String questionSoundAsset = 'assets/sounds/agent_question.wav';

  static DateTime? _lastTriggeredAt;

  /// Triggers completion or prompt feedback.
  ///
  /// When [force] is false, rapid duplicate triggers within 300ms (e.g.
  /// `stream.final` immediately followed by `session.notify`) are coalesced.
  static Future<void> play({
    required bool sound,
    required bool haptic,
    bool isQuestion = false,
    bool force = false,
  }) async {
    if (!sound && !haptic) return;
    final now = DateTime.now();
    if (!force &&
        _lastTriggeredAt != null &&
        now.difference(_lastTriggeredAt!).inMilliseconds < 300) {
      return;
    }
    _lastTriggeredAt = now;

    final asset = isQuestion ? questionSoundAsset : doneSoundAsset;
    final kind = isQuestion ? 'question' : 'done';

    try {
      await _channel.invokeMethod<void>('trigger', <String, Object>{
        'asset': asset,
        'sound': sound,
        'haptic': haptic,
        'kind': kind,
      });
      return;
    } on MissingPluginException {
      // Fallback for unit tests or desktop platforms.
    } on PlatformException {
      // Fallback to basic haptic if native invocation fails.
    } catch (_) {
      // Ignore unexpected platform errors to never disrupt chat flow.
    }

    if (haptic) {
      await _fallbackHaptic(isQuestion: isQuestion);
    }
  }

  static Future<void> _fallbackHaptic({required bool isQuestion}) async {
    try {
      await HapticFeedback.mediumImpact();
      await Future<void>.delayed(Duration(milliseconds: isQuestion ? 110 : 85));
      await HapticFeedback.lightImpact();
    } catch (_) {}
  }
}
