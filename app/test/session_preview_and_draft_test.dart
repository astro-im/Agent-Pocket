import 'package:agent_pocket_app/src/pocket_controller.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('stripMarkdownForPreview removes common markdown formatting cleanly', () {
    const sample = '''
### 修复总结
- 已修复 **对话框崩溃** 与 _列表不刷新_ 问题
- 代码：`setContactRemark(uid, remark)`
- 查看 [说明文档](https://example.com/doc) 和 ![图标](https://example.com/a.png)
> 注意：~~旧方案~~已废弃
```dart
final x = 1;
```
''';
    final plain = stripMarkdownForPreview(sample);
    expect(plain.contains('###'), isFalse);
    expect(plain.contains('**'), isFalse);
    expect(plain.contains('`'), isFalse);
    expect(plain.contains('~~'), isFalse);
    expect(plain.contains('https://example.com'), isFalse);
    expect(plain, contains('修复总结'));
    expect(plain, contains('已修复 对话框崩溃 与 列表不刷新 问题'));
    expect(plain, contains('setContactRemark(uid, remark)'));
    expect(plain, contains('说明文档'));
    expect(plain, contains('旧方案已废弃'));
  });

  test('PocketSession persists draftText in JSON roundtrip', () {
    final s = PocketSession(
      localId: 's_1',
      toolId: 'antigravity',
      cwd: '/tmp/demo',
      title: '测试会话',
      draftText: '还没发出去的消息草稿',
    );
    final restored = PocketSession.fromJson(s.toJson());
    expect(restored.draftText, '还没发出去的消息草稿');
  });
}
