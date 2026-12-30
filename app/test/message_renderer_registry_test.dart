import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:agent_pocket_app/main.dart';
import 'package:agent_pocket_app/src/app_l10n.dart';
import 'package:agent_pocket_app/src/pocket_controller.dart';

class _FakeMessageActions implements MessageActionCallbacks {
  final List<String> log = [];

  @override
  void onLongPressMessage(BuildContext context, ChatEntry entry) =>
      log.add('longPress:${entry.kind.name}');

  @override
  void onCancelSend(ChatEntry entry) => log.add('cancelSend:${entry.text}');

  @override
  void onResend(ChatEntry entry) => log.add('resend:${entry.text}');

  @override
  void onRunCommand(String command) => log.add('run:$command');

  @override
  void onOpenQuickCommit(BuildContext context) => log.add('quickCommit');

  @override
  Future<void> onReplyQuestion(
    ChatEntry entry,
    String answer, {
    List<String>? selectedOptions,
  }) async {
    log.add('replyQuestion:$answer');
  }

  @override
  void onSubmitApproval(ChatEntry entry, String decision) =>
      log.add('approval:${entry.approvalId}:$decision');

  @override
  void onOpenApprovalSheet(BuildContext context, ChatEntry entry) =>
      log.add('approvalSheet:${entry.approvalId}');

  @override
  void onOpenLink(BuildContext context, String href, String title) =>
      log.add('openLink:$href');
}

Widget _wrapShell(ChatEntry entry, _FakeMessageActions actions) {
  return MaterialApp(
    theme: ThemeData.dark(),
    home: Scaffold(
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: MessageRowShell(
          entry: entry,
          toolId: 'codex',
          l10n: AppL10n.resolve(AppLocaleMode.zh, const Locale('zh')),
          actions: actions,
        ),
      ),
    ),
  );
}

void main() {
  test('defaultMessageRendererRegistry routes all 8 kinds and recalled priority', () {
    expect(
      defaultMessageRendererRegistry.resolve(
        ChatEntry(kind: MessageKind.user, text: 'hi', recalled: true),
      ),
      isA<RecalledMessageRenderer>(),
    );
    expect(
      defaultMessageRendererRegistry.resolve(
        ChatEntry(kind: MessageKind.status, text: 'connected'),
      ),
      isA<StatusMessageRenderer>(),
    );
    expect(
      defaultMessageRendererRegistry.resolve(
        ChatEntry(kind: MessageKind.user, text: 'hello'),
      ),
      isA<UserTextMessageRenderer>(),
    );
    expect(
      defaultMessageRendererRegistry.resolve(
        ChatEntry(kind: MessageKind.assistant, text: '**ok**'),
      ),
      isA<AssistantMarkdownRenderer>(),
    );
    expect(
      defaultMessageRendererRegistry.resolve(
        ChatEntry(kind: MessageKind.cli, text: 'git status'),
      ),
      isA<CliOutputMessageRenderer>(),
    );
    expect(
      defaultMessageRendererRegistry.resolve(
        ChatEntry(kind: MessageKind.error, text: 'boom'),
      ),
      isA<ErrorMessageRenderer>(),
    );
    expect(
      defaultMessageRendererRegistry.resolve(
        ChatEntry(kind: MessageKind.diff, text: 'M a.dart', changedFiles: 1),
      ),
      isA<DiffCardMessageRenderer>(),
    );
    expect(
      defaultMessageRendererRegistry.resolve(
        ChatEntry(kind: MessageKind.question, text: 'pick?', options: const ['A']),
      ),
      isA<QuestionCardMessageRenderer>(),
    );
    expect(
      defaultMessageRendererRegistry.resolve(
        ChatEntry(kind: MessageKind.approval, text: 'rm', approvalId: 'a1'),
      ),
      isA<ApprovalCardMessageRenderer>(),
    );
  });

  testWidgets('DiffCardMessageRenderer fires narrow callbacks without PocketController', (
    tester,
  ) async {
    final actions = _FakeMessageActions();
    final entry = ChatEntry(
      kind: MessageKind.diff,
      text: ' M lib/main.dart',
      gitBranch: 'main',
      changedFiles: 1,
    );

    await tester.pumpWidget(_wrapShell(entry, actions));
    expect(find.text('工作区改动 · 1 个文件'), findsOneWidget);
    expect(find.text('main'), findsOneWidget);

    await tester.tap(find.text('查看 Diff'));
    await tester.tap(find.text('一键提交'));
    await tester.pump();

    expect(actions.log, [
      'run:/run git diff --stat && git diff | head -n 120',
      'quickCommit',
    ]);
  });

  testWidgets('ApprovalCardMessageRenderer renders risk badge and dispatches decision', (
    tester,
  ) async {
    final actions = _FakeMessageActions();
    final entry = ChatEntry(
      kind: MessageKind.approval,
      text: '执行清理命令',
      approvalId: 'apr_42',
      approvalActionTitle: '删除临时文件',
      approvalCommand: 'rm -rf build/',
      approvalRisk: 'high',
    );

    await tester.pumpWidget(_wrapShell(entry, actions));
    expect(find.text('高风险'), findsOneWidget);
    expect(find.text('rm -rf build/'), findsOneWidget);

    await tester.tap(find.text('拒绝'));
    await tester.tap(find.text('查看详情并处理'));
    await tester.pump();

    expect(actions.log, [
      'approval:apr_42:deny',
      'approvalSheet:apr_42',
    ]);
  });

  testWidgets('ApprovalCardMessageRenderer hides remote decision buttons when canReplyRemotely is false', (
    tester,
  ) async {
    final actions = _FakeMessageActions();
    final entry = ChatEntry(
      kind: MessageKind.approval,
      text: '桌面授权 · 部署服务',
      canReplyRemotely: false,
      approvalId: 'agy_native_10',
      approvalActionTitle: '桌面授权 · 部署服务',
      approvalCommand: 'scp a root@host:/opt/',
      approvalRisk: 'high',
    );

    await tester.pumpWidget(_wrapShell(entry, actions));
    expect(find.text('拒绝'), findsNothing);
    expect(find.text('查看详情并处理'), findsNothing);
    expect(find.text('查看详情'), findsOneWidget);
    expect(find.textContaining('电脑端原生安全弹窗'), findsOneWidget);

    await tester.tap(find.text('查看详情'));
    await tester.pump();
    expect(actions.log, ['approvalSheet:agy_native_10']);
  });

  testWidgets('MessageRowShell renders recalled pill and user failed resend button', (
    tester,
  ) async {
    final actions = _FakeMessageActions();
    final recalledEntry = ChatEntry(
      kind: MessageKind.user,
      text: '',
      recalled: true,
    );
    await tester.pumpWidget(_wrapShell(recalledEntry, actions));
    expect(find.text('已撤回一条消息'), findsOneWidget);

    final failedUserEntry = ChatEntry(
      kind: MessageKind.user,
      text: 'retry me',
      status: 3,
      edited: true,
    );
    await tester.pumpWidget(_wrapShell(failedUserEntry, actions));
    expect(find.text('retry me'), findsOneWidget);
    expect(find.text('已编辑'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.error_outline_rounded));
    await tester.pump();
    expect(actions.log, ['resend:retry me']);
  });

  testWidgets('ArtifactCardMessageRenderer renders daily report preview card and opens file', (
    tester,
  ) async {
    const raw =
        '[//]: # (ap:artifact:{"v":1,"title":"Daily Report Preview","file":"daily_report_preview.md","path":"/tmp/brain/s1/daily_report_preview.md","summary":"今日完成 3 项核心需求并修复同步延迟。","request_feedback":false})\n'
        '📄 **Daily Report Preview**\n\n'
        '> 今日完成 3 项核心需求并修复同步延迟。\n\n'
        '[打开预览 · daily_report_preview.md](file:///tmp/brain/s1/daily_report_preview.md)';

    final entry = ChatEntry(kind: MessageKind.assistant, text: raw);
    expect(
      defaultMessageRendererRegistry.resolve(entry),
      isA<ArtifactCardMessageRenderer>(),
    );
    expect(
      stripMarkdownForPreview(raw),
      isNot(contains('ap:artifact')),
    );
    expect(stripMarkdownForPreview(raw), contains('Daily Report Preview'));

    final actions = _FakeMessageActions();
    await tester.pumpWidget(_wrapShell(entry, actions));

    expect(find.text('文档预览'), findsOneWidget);
    expect(find.text('Daily Report Preview'), findsOneWidget);
    expect(find.text('daily_report_preview.md'), findsOneWidget);
    expect(find.text('今日完成 3 项核心需求并修复同步延迟。'), findsOneWidget);
    expect(find.byKey(const ValueKey('artifact_proceed_btn')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('artifact_open_preview_btn')));
    await tester.pump();
    expect(actions.log, ['openLink:file:///tmp/brain/s1/daily_report_preview.md']);
  });

  testWidgets('ArtifactCardMessageRenderer shows Proceed button for request_feedback plan', (
    tester,
  ) async {
    const raw =
        '[//]: # (ap:artifact:{"v":1,"title":"Implementation Plan \\u0028v2\\u0029","file":"implementation_plan.md","path":"/tmp/brain/s1/implementation_plan.md","summary":"分三步完成 Artifact 兼容。","request_feedback":true})\n'
        '📄 **Implementation Plan (v2)** · 待确认\n';

    final entry = ChatEntry(kind: MessageKind.assistant, text: raw);
    final actions = _FakeMessageActions();
    await tester.pumpWidget(_wrapShell(entry, actions));

    expect(find.text('方案预览 · 待确认'), findsOneWidget);
    expect(find.text('Implementation Plan (v2)'), findsOneWidget);
    expect(find.byKey(const ValueKey('artifact_proceed_btn')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('artifact_open_preview_btn')));
    await tester.tap(find.byKey(const ValueKey('artifact_proceed_btn')));
    await tester.pump();

    expect(actions.log, [
      'openLink:file:///tmp/brain/s1/implementation_plan.md',
      'run:确认方案，请按此计划继续执行。',
    ]);
  });
}
