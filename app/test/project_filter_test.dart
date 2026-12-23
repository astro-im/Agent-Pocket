import 'dart:async';

import 'package:agent_pocket_app/src/im_sdk_ffi.dart';
import 'package:agent_pocket_app/src/pocket_controller.dart';
import 'package:flutter_test/flutter_test.dart';

class _DummyRelaySdk implements ImRelaySdk {
  final StreamController<CustomMessageEvent> _incoming =
      StreamController<CustomMessageEvent>.broadcast();
  final StreamController<ConnectionSnapshot> _conn =
      StreamController<ConnectionSnapshot>.broadcast();

  @override
  Stream<CustomMessageEvent> get customMessages => _incoming.stream;

  @override
  Stream<ConnectionSnapshot> get connectionSnapshots => _conn.stream;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  group('ProjectFilterGroup & PocketController project filtering', () {
    test('normalizes trailing slashes and aggregates cross-tool sessions by path', () {
      final ctrl = PocketController(sdk: _DummyRelaySdk());
      ctrl.sessions.addAll([
        PocketSession(
          localId: 's1',
          toolId: 'antigravity',
          projectName: 'Agent-Pocket',
          cwd: '/Users/dylan/workspace/Agent-Pocket/',
          title: 'Fix drawer',
          running: true,
        ),
        PocketSession(
          localId: 's2',
          toolId: 'codex',
          projectName: '',
          cwd: '/Users/dylan/workspace/Agent-Pocket',
          title: 'Add unit tests',
        ),
        PocketSession(
          localId: 's3',
          toolId: 'cursor',
          projectName: 'OtherRepo',
          cwd: '/Users/dylan/workspace/OtherRepo',
          title: 'Need approval',
          needsAttention: true,
        ),
        PocketSession(
          localId: 's4',
          toolId: 'antigravity',
          projectName: 'outside-of-project',
          cwd: '',
          title: 'Quick chat',
        ),
      ]);

      final groups = ctrl.projectFilterGroups;
      expect(groups.length, 3);

      // Sorted: needsAttention first, then running, then unassigned last.
      expect(groups[0].name, 'OtherRepo');
      expect(groups[0].needCount, 1);
      expect(groups[0].sessionCount, 1);

      expect(groups[1].name, 'Agent-Pocket');
      expect(groups[1].key, '/Users/dylan/workspace/Agent-Pocket');
      expect(groups[1].sessionCount, 2);
      expect(groups[1].runningCount, 1);

      expect(groups[2].isUnassigned, isTrue);
      expect(groups[2].key, ProjectFilterGroup.unassignedKey);
      expect(groups[2].sessionCount, 1);

      // Filter by Agent-Pocket returns both antigravity and codex sessions.
      ctrl.setProjectFilter('/Users/dylan/workspace/Agent-Pocket');
      expect(ctrl.activeProjectFilterKey, '/Users/dylan/workspace/Agent-Pocket');
      expect(ctrl.sessionsForSelectedContext.map((s) => s.localId).toList(), ['s1', 's2']);

      // Fallback to 'all' if selected project no longer exists.
      ctrl.setProjectFilter('/nonexistent/path');
      expect(ctrl.activeProjectFilterKey, ProjectFilterGroup.allKey);
      expect(ctrl.sessionsForSelectedContext.length, 4);
    });

    test('shortPath abbreviates home directories', () {
      expect(
        ProjectFilterGroup.shortPath('/Users/dylan/workspace/Agent-Pocket/'),
        '~/workspace/Agent-Pocket',
      );
      expect(
        ProjectFilterGroup.shortPath('/home/dev/repo'),
        '~/repo',
      );
    });
  });
}
