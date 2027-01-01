import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:focubili/features/learning/learning_list_page.dart';
import 'package:focubili/models/learning_list_entry.dart';
import 'package:focubili/models/video_preview.dart';
import 'package:focubili/services/learning_list_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _course = VideoPreview(
  bvid: 'BVPlanA',
  cid: 11,
  title: '线性代数',
  ownerName: '数学课堂',
  parts: [
    VideoPart(
      pageNumber: 1,
      cid: 11,
      title: '向量',
      duration: Duration(minutes: 12),
    ),
    VideoPart(
      pageNumber: 2,
      cid: 12,
      title: '矩阵',
      duration: Duration(minutes: 20),
    ),
  ],
);

/// 在手机尺寸中打开指定清单视图，并等待本机数据加载完毕。
Future<void> _showPage(
  WidgetTester tester,
  LearningListService service, {
  LearningListViewMode mode = LearningListViewMode.courses,
}) async {
  await tester.binding.setSurfaceSize(const Size(440, 900));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      home: LearningListPage(
        learningListService: service,
        initialViewMode: mode,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// 点击按键定位的操作，等待写入、修订通知和重建。
Future<void> _tap(WidgetTester tester, String key) async {
  final target = find.byKey(Key(key));
  await tester.ensureVisible(target);
  await tester.tap(target);
  await tester.pumpAndSettle();
}

/// 覆盖课程聚合、今日计划写回和空态之间的完整交互。
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('同 BV 的两节默认展开在同一课程卡，并可一起收起', (tester) async {
    final service = LearningListService();
    await service.addVideo(_course, part: _course.parts.first);
    await service.addVideo(_course, part: _course.parts.last);
    await _showPage(tester, service);

    final card = find.byKey(const Key('course-card-BVPlanA'));
    expect(card, findsOneWidget);
    for (final cid in [11, 12]) {
      expect(
        find.descendant(
          of: card,
          matching: find.byKey(Key('learning-list-BVPlanA:$cid')),
        ),
        findsOneWidget,
      );
    }
    await _tap(tester, 'course-toggle-BVPlanA');
    expect(find.byKey(const Key('learning-list-BVPlanA:11')), findsNothing);
    expect(find.byKey(const Key('learning-list-BVPlanA:12')), findsNothing);
    await _tap(tester, 'course-toggle-BVPlanA');
    expect(find.byKey(const Key('learning-list-BVPlanA:12')), findsOneWidget);
  });

  testWidgets('空队列可去选课，加入和移出今日保留原课程', (tester) async {
    final service = LearningListService();
    await service.ensureInitialTodaySeed();
    await service.addVideo(_course, part: _course.parts.first);
    await _showPage(tester, service, mode: LearningListViewMode.today);

    expect(find.text('今天还没有安排待学的分 P'), findsOneWidget);
    await _tap(tester, 'learning-today-browse-courses');
    expect(find.byKey(const Key('learning-list-BVPlanA:11')), findsOneWidget);
    await _tap(tester, 'learning-plan-BVPlanA:11');
    expect(
      (await service.loadEntries()).single.plannedDayKey,
      LearningListService.dayKeyFor(DateTime.now()),
    );
    await _tap(tester, 'learning-view-today');
    expect(find.byKey(const Key('learning-today-BVPlanA:11')), findsOneWidget);
    await _tap(tester, 'learning-today-remove-BVPlanA:11');
    expect(find.text('今天还没有安排待学的分 P'), findsOneWidget);
    expect((await service.loadEntries()).single.plannedDayKey, isNull);
    await _tap(tester, 'learning-view-courses');
    expect(find.byKey(const Key('learning-list-BVPlanA:11')), findsOneWidget);
  });

  testWidgets('今日勾选同步到课程计数，外部修改同步回今日', (tester) async {
    final service = LearningListService();
    await service.addVideo(_course, part: _course.parts.first);
    await _showPage(tester, service, mode: LearningListViewMode.today);

    await _tap(tester, 'learning-today-complete-BVPlanA:11');
    expect(
      (await service.loadEntries()).single.status,
      LearningListStatus.completed,
    );
    expect(find.text('今日已规划 1 节 · 已完成 1 节'), findsOneWidget);
    await _tap(tester, 'learning-view-courses');
    expect(find.text('已学 1 / 1 P'), findsOneWidget);
    await _tap(tester, 'learning-view-today');
    await LearningListService().setEntryStatus(
      'BVPlanA:11',
      LearningListStatus.learning,
    );
    await tester.pumpAndSettle();
    final checkbox = find.byKey(
      const Key('learning-today-complete-BVPlanA:11'),
    );
    expect(tester.widget<Checkbox>(checkbox).value, isFalse);
    expect(find.text('今日已规划 1 节 · 已完成 0 节'), findsOneWidget);
  });
}
