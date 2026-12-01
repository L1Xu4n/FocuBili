import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:focubili/features/focus/focus_completion_dialog.dart';
import 'package:focubili/models/focus_session.dart';

/// 注册正常完成庆祝动画和续时操作的组件测试。
void main() {
  /// 验证完成弹窗展示礼花，并把五分钟续时选择返回调用页面。
  testWidgets('专注完成弹窗庆祝并支持续时', (WidgetTester tester) async {
    Duration? selectedExtension;
    final FocusSession session =
        FocusSession.start(
          id: 'completed-1',
          goal: '看完课程',
          plannedDuration: const Duration(minutes: 25),
          now: DateTime(2026, 7, 18, 9),
        ).finishAt(
          DateTime(2026, 7, 18, 9, 25),
          finalStatus: FocusSessionStatus.completed,
        );
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (BuildContext context) => Scaffold(
            body: FilledButton(
              // 打开函数显示待测庆祝弹窗并保存返回的续时时长。
              onPressed: () async {
                selectedExtension = await showFocusCompletionDialog(
                  context,
                  session,
                );
              },
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开'));
    await tester.pump();
    expect(find.byKey(const Key('focus-completion-confetti')), findsOneWidget);
    final Size confettiSize = tester.getSize(
      find.byKey(const Key('focus-completion-confetti')),
    );
    expect(confettiSize.width, greaterThan(500));
    expect(confettiSize.height, greaterThan(400));
    expect(find.text('专注已结束，做得好！'), findsOneWidget);
    await tester.tap(find.byKey(const Key('extend-completed-focus')));
    await tester.pumpAndSettle();

    expect(selectedExtension, const Duration(minutes: 5));
  });

  /// 自然完成时预勾关联清单，手动提交才返回动作。
  testWidgets('新版结算默认勾选自然完成的清单项', (tester) async {
    final session = _finishedSession(FocusSessionStatus.completed);
    FocusSettlementResult? result;
    await tester.pumpWidget(
      _settlementHost((context) async {
        result = await showFocusSettlementDialog(
          context,
          session,
          hasLearningEntry: true,
          linkedPartLabel: 'Flutter 入门 · P2 状态管理',
          canOpenNextPart: true,
        );
      }),
    );
    await tester.tap(find.text('打开结算'));
    await tester.pumpAndSettle();
    final checkbox = find.byKey(const Key('settlement-mark-done-checkbox'));
    expect(tester.widget<CheckboxListTile>(checkbox).value, isTrue);
    expect(find.text('Flutter 入门 · P2 状态管理'), findsOneWidget);
    expect(find.text('12 分 15 秒'), findsOneWidget);

    await tester.pump(const Duration(seconds: 10));
    expect(result, isNull);
    await tester.tap(find.byKey(const Key('settlement-next-part')));
    await tester.pumpAndSettle();
    expect(result?.action, FocusSettlementAction.nextPart);
    expect(result?.extendDuration, isNull);
    expect(result?.markLearningEntryCompleted, isTrue);

    await tester.tap(find.text('打开结算'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('extend-completed-focus')));
    await tester.pumpAndSettle();
    expect(result?.action, FocusSettlementAction.extend);
    expect(result?.extendDuration, const Duration(minutes: 5));
    expect(result?.markLearningEntryCompleted, isFalse);
  });

  /// 提前结束时默认不勾，可以主动勾选后返回休息动作。
  testWidgets('提前结束的清单勾选随休息动作返回', (tester) async {
    FocusSettlementResult? result;
    final session = _finishedSession(FocusSessionStatus.endedEarly);
    await tester.pumpWidget(
      _settlementHost((context) async {
        result = await showFocusSettlementDialog(
          context,
          session,
          hasLearningEntry: true,
        );
      }),
    );
    await tester.tap(find.text('打开结算'));
    await tester.pumpAndSettle();
    final checkbox = find.byKey(const Key('settlement-mark-done-checkbox'));
    expect(tester.widget<CheckboxListTile>(checkbox).value, isFalse);
    expect(find.byKey(const Key('focus-completion-confetti')), findsNothing);
    await tester.tap(checkbox);
    await tester.pump();
    await tester.tap(find.byKey(const Key('rest-after-focus')));
    await tester.pumpAndSettle();
    expect(result?.action, FocusSettlementAction.rest);
    expect(result?.extendDuration, isNull);
    expect(result?.markLearningEntryCompleted, isTrue);
  });
}

/// 构造实际时长与计划不同的结算记录。
FocusSession _finishedSession(FocusSessionStatus status) {
  final start = DateTime(2026, 12, 1, 9);
  final session = FocusSession.start(
    id: 'settlement-${status.name}',
    goal: '复习状态管理',
    plannedDuration: const Duration(minutes: 25),
    mode: FocusSessionMode.part,
    now: start,
    sourceVideoTitle: 'Flutter 入门',
    sourcePartPageNumber: 2,
    sourcePartTitle: '状态管理',
  );
  final end = start.add(const Duration(minutes: 12, seconds: 15));
  return status == FocusSessionStatus.completed
      ? session.finishAtPartEnd(end)
      : session.finishAt(end, finalStatus: status);
}

/// 用真实导航器打开新版结算，对照弹窗的返回值。
Widget _settlementHost(Future<void> Function(BuildContext) open) {
  return MaterialApp(
    home: Builder(
      builder: (context) => Scaffold(
        body: FilledButton(
          onPressed: () => open(context),
          child: const Text('打开结算'),
        ),
      ),
    ),
  );
}
