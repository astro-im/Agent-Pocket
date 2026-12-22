import 'package:agent_pocket_app/src/completion_feedback.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('com.agentpocket/feedback');
  final calls = <MethodCall>[];

  setUp(() {
    calls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('triggers done and question feedback with expected assets', () async {
    await CompletionFeedback.play(
      sound: true,
      haptic: true,
      isQuestion: false,
      force: true,
    );
    await CompletionFeedback.play(
      sound: true,
      haptic: false,
      isQuestion: true,
      force: true,
    );

    expect(calls, hasLength(2));
    expect(calls[0].method, 'trigger');
    expect(calls[0].arguments, <String, Object>{
      'asset': CompletionFeedback.doneSoundAsset,
      'sound': true,
      'haptic': true,
      'kind': 'done',
    });
    expect(calls[1].arguments, <String, Object>{
      'asset': CompletionFeedback.questionSoundAsset,
      'sound': true,
      'haptic': false,
      'kind': 'question',
    });
  });

  test('skips channel when both sound and haptic are disabled', () async {
    await CompletionFeedback.play(
      sound: false,
      haptic: false,
      force: true,
    );
    expect(calls, isEmpty);
  });

  test('coalesces rapid duplicate triggers unless forced', () async {
    await CompletionFeedback.play(
      sound: true,
      haptic: true,
      force: true,
    );
    await CompletionFeedback.play(
      sound: true,
      haptic: true,
      force: false,
    );
    expect(calls, hasLength(1));
  });
}
