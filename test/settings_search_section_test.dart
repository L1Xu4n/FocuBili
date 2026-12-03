import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:focubili/features/profile/settings_search_section.dart';

/// 核验完全没有登记别名的新设置，也能按可见标题与说明搜索且可点击。
void main() {
  testWidgets('清理天数与订阅合集别名均可找到对应设置', (tester) async {
    for (final (query, key) in [
      ('保留天数', 'learning-completed-retention-tile'),
      ('30天', 'learning-completed-retention-tile'),
      ('订阅合集', 'enable-account-read-only'),
    ]) {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SettingsSearchSection(
              icon: Icons.settings,
              title: '测试分类',
              query: query,
              children: const [
                ListTile(
                  key: Key('learning-completed-retention-tile'),
                  title: Text('学习清单已完成自动清理'),
                ),
                ListTile(
                  key: Key('enable-account-read-only'),
                  title: Text('账号只读'),
                ),
              ],
            ),
          ),
        ),
      );
      expect(find.byKey(Key(key)), findsOneWidget);
      final otherKey = key == 'enable-account-read-only'
          ? 'learning-completed-retention-tile'
          : 'enable-account-read-only';
      expect(find.byKey(Key(otherKey)), findsNothing);
    }
  });

  testWidgets('未配置关键词的新设置自动按标题和说明命中', (tester) async {
    var clicked = 0;
    for (final query in ['未来新增选项', '自动整理学习任务']) {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SettingsSearchSection(
              icon: Icons.settings,
              title: '测试分类',
              query: query,
              children: [
                ListTile(
                  key: const Key('unregistered-new-setting'),
                  title: const Text('未来新增选项'),
                  subtitle: const Text('开启后自动整理学习任务'),
                  onTap: () => clicked++,
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('unregistered-new-setting')), findsOneWidget);
      await tester.tap(find.byKey(const Key('unregistered-new-setting')));
    }
    expect(clicked, 2);
  });
}
