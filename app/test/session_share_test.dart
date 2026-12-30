import 'package:agent_pocket_app/src/pocket_controller.dart';
import 'package:agent_pocket_app/domain/session_share_formatter.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('SessionShareFormatter', () {
    final session = PocketSession(
      localId: 's_share_1',
      runtimeSessionId: 'rs_share_1',
      machineUid: 'pc_mac',
      toolId: 'codex',
      cwd: '/Users/dylan/workspace/Agent-Pocket',
      projectName: 'Agent-Pocket',
      title: '排查配对与分享设计: v1',
      model: 'gpt-5.3-codex',
      messages: [
        ChatEntry(kind: MessageKind.user, text: '第一轮提问'),
        ChatEntry(kind: MessageKind.assistant, text: '第一轮回答'),
        ChatEntry(kind: MessageKind.status, text: '同步中…'),
        ChatEntry(kind: MessageKind.user, text: '撤回的消息', recalled: true),
        ChatEntry(
          kind: MessageKind.user,
          text: '帮我检查 /Users/dylan/workspace/Agent-Pocket/app 里的配置',
        ),
        ChatEntry(
          kind: MessageKind.assistant,
          text: '[//]: # (ap:artifact:hidden)\n已检查 `/Users/dylan/workspace/Agent-Pocket/app/pubspec.yaml`，没有问题。',
        ),
      ],
    );

    test('filters recalled/status messages and selects latest turn by default', () {
      final shareable = SessionShareFormatter.shareableEntries(session.messages);
      expect(shareable.length, 4);

      final latest = SessionShareFormatter.selectEntries(
        shareable,
        scope: SessionShareScope.latestTurn,
      );
      expect(latest.length, 2);
      expect(latest.first.kind, MessageKind.user);
      expect(latest.first.text, contains('帮我检查'));
      expect(latest.last.kind, MessageKind.assistant);

      final all = SessionShareFormatter.selectEntries(
        shareable,
        scope: SessionShareScope.allMessages,
      );
      expect(all.length, 4);

      final custom = SessionShareFormatter.selectEntries(
        shareable,
        scope: SessionShareScope.custom,
        customIndices: {3, 0},
      );
      expect(custom.length, 2);
      expect(custom.first.text, '第一轮提问');
      expect(custom.last.text, contains('pubspec.yaml'));
    });

    test('masks macOS/Linux/Windows home paths and strips hidden artifact comments', () {
      final masked = SessionShareFormatter.sanitizeText(
        '[//]: # (ap:artifact:1)\n/Users/dylan/repo and /home/alice/app and C:\\Users\\bob\\proj',
        maskPaths: true,
      );
      expect(masked, '~/repo and ~/app and %USERPROFILE%\\proj');
      expect(masked, isNot(contains('ap:artifact')));

      final unmasked = SessionShareFormatter.sanitizeText(
        '/Users/dylan/repo',
        maskPaths: false,
      );
      expect(unmasked, '/Users/dylan/repo');
    });

    test('builds clean Markdown, plain text, and safe file stem', () {
      final shareable = SessionShareFormatter.shareableEntries(session.messages);
      final latest = SessionShareFormatter.latestTurnEntries(shareable);

      final md = SessionShareFormatter.buildMarkdown(
        session: session,
        entries: latest,
        toolDisplayName: 'Codex',
        maskPaths: true,
        modelLabel: 'gpt-5.3-codex',
      );
      expect(md, contains('# 排查配对与分享设计: v1'));
      expect(md, contains('工具：Codex · 项目：Agent-Pocket · 模型：gpt-5.3-codex'));
      expect(md, contains('~/workspace/Agent-Pocket/app'));
      expect(md, isNot(contains('/Users/dylan')));

      final plain = SessionShareFormatter.buildPlainText(
        session: session,
        entries: latest,
        toolDisplayName: 'Codex',
        maskPaths: true,
      );
      expect(plain, contains('【排查配对与分享设计: v1】'));
      expect(plain, contains('我：'));
      expect(plain, contains('Codex：'));
      expect(plain, contains('语兜 (Agent-Pocket)'));
      expect(plain, contains('https://codepixel.top/agent-pocket/'));

      expect(
        SessionShareFormatter.buildSafeFileStem('排查: foo/bar*baz?'),
        '排查_foo_bar_baz',
      );
    });
  });
}
