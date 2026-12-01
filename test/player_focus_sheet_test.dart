import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:focubili/features/focus/focus_mode_picker.dart';
import 'package:focubili/features/focus/focus_timer_controller.dart';
import 'package:focubili/features/focus/player_focus_sheet.dart';
import 'package:focubili/models/focus_session.dart';
import 'package:focubili/services/focus_preferences_service.dart';

/// 注册播放器专注面板的当前分P开始、来源记录和续时组件测试。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  /// 每项播放器专注测试使用空白本机偏好设置。
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  /// 验证从播放器按当前分P时长开始，并保存视频来源和增加五分钟。
  testWidgets('播放器专注面板记录当前分P并支持续时', (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1080, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final FocusTimerController controller = FocusTimerController(
      tickInterval: const Duration(days: 1),
    );
    addTearDown(controller.dispose);
    await controller.initialize();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PlayerFocusSheet(
            controller: controller,
            defaultGoal: '看完第二P',
            partRemainingDuration: const Duration(minutes: 12),
            bvid: 'BV1TEST',
            videoTitle: 'Flutter 入门',
            partCid: 456,
            partPageNumber: 2,
            partTitle: '状态管理',
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(const Key('player-focus-current-part')));
    await tester.tap(find.byKey(const Key('start-player-focus')));
    await tester.pump();

    expect(
      controller.activeSession?.plannedDuration,
      const Duration(minutes: 12),
    );
    expect(controller.activeSession?.sourceBvid, 'BV1TEST');
    expect(controller.activeSession?.sourcePartPageNumber, 2);
    expect(controller.activeSession?.mode, FocusSessionMode.part);
    expect(controller.activeSession?.targetPartCid, 456);
    expect(find.byKey(const Key('player-focus-active')), findsOneWidget);

    await tester.tap(find.byKey(const Key('extend-player-focus')));
    await tester.pump();
    expect(
      controller.activeSession?.plannedDuration,
      const Duration(minutes: 17),
    );

    await controller.endFocusEarly();
    await tester.pump();
  });

  /// 验证播放器面板同样支持自定义时长，取消弹窗不会破坏面板布局。
  testWidgets('播放器专注面板自定义时长可安全取消', (WidgetTester tester) async {
    final FocusTimerController controller = FocusTimerController(
      tickInterval: const Duration(days: 1),
    );
    addTearDown(controller.dispose);
    await controller.initialize();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PlayerFocusSheet(
            controller: controller,
            defaultGoal: '测试自定义',
            partRemainingDuration: const Duration(minutes: 20),
            bvid: 'BV1TEST',
            videoTitle: '测试视频',
            partCid: 456,
            partPageNumber: 1,
            partTitle: '第一P',
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(const Key('player-focus-custom')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('player-focus-ready')), findsOneWidget);
  });

  /// 切换按 P、番茄预设和自由模式，自由模式从零向上累计有效时长。
  testWidgets('三种专注模式可切换，自由模式正计时', (tester) async {
    var now = DateTime(2026, 12, 1, 9);
    final controller = FocusTimerController(clock: () => now);
    addTearDown(controller.dispose);
    await controller.initialize();
    await tester.pumpWidget(_testPanel(controller));

    await tester.tap(find.byKey(const Key('player-focus-current-part')));
    await tester.pump();
    expect(
      tester.widget<FocusModePicker>(find.byType(FocusModePicker)).mode,
      FocusSessionMode.part,
    );
    await tester.tap(find.byKey(const Key('player-focus-60')));
    await tester.pump();
    final picker = tester.widget<FocusModePicker>(find.byType(FocusModePicker));
    expect(picker.mode, FocusSessionMode.pomodoro);
    expect(picker.pomodoroMinutes, 60);
    await tester.tap(find.byKey(const Key('focus-mode-card-free')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('start-player-focus')));
    await tester.pump();
    expect(controller.activeSession?.mode, FocusSessionMode.free);
    expect(controller.activeSession?.plannedDuration, Duration.zero);
    expect(find.text('00:00'), findsOneWidget);

    now = now.add(const Duration(seconds: 7));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('00:07'), findsOneWidget);
    expect(find.byKey(const Key('extend-player-focus')), findsNothing);
    await controller.endFocusEarly();
    await tester.pump();
  });

  /// 收到实际暂停事件后开始缓冲，归零时挂起，恢复播放后重新计时。
  testWidgets('播放器展示思考缓冲、超时挂起与恢复', (tester) async {
    SharedPreferences.setMockInitialValues({
      FocusPreferencesService.pauseGraceMinutesKey: 3,
    });
    var now = DateTime(2026, 12, 1, 9);
    final controller = FocusTimerController(clock: () => now);
    addTearDown(controller.dispose);
    await controller.initialize();
    await tester.pumpWidget(_testPanel(controller));
    await tester.pump();
    expect(find.text('暂停视频保留 3 分钟思考缓冲'), findsOneWidget);

    await tester.tap(find.byKey(const Key('start-player-focus')));
    await tester.pumpAndSettle();
    await controller.handleBoundVideoPlaybackChanged(
      bvid: 'BV1TEST',
      cid: 456,
      isPlaying: false,
    );
    await tester.pump();
    expect(find.byKey(const Key('player-focus-pause-grace')), findsOneWidget);
    expect(find.text('思考缓冲中 · 剩余 03:00'), findsOneWidget);
    expect(find.byKey(const Key('pause-player-focus')), findsOneWidget);

    now = now.add(const Duration(minutes: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('思考缓冲中 · 剩余 02:00'), findsOneWidget);

    now = now.add(const Duration(minutes: 2));
    await tester.pump(const Duration(seconds: 1));
    expect(find.byKey(const Key('player-focus-pause-grace')), findsNothing);
    expect(find.text('已自动挂起 · 播放视频后恢复'), findsOneWidget);
    expect(find.byKey(const Key('resume-player-focus')), findsOneWidget);
    expect(find.byKey(const Key('end-player-focus')), findsOneWidget);

    await controller.handleBoundVideoPlaybackChanged(
      bvid: 'BV1TEST',
      cid: 456,
      isPlaying: true,
    );
    await tester.pump();
    expect(find.byKey(const Key('player-focus-auto-suspended')), findsNothing);
    expect(find.byKey(const Key('pause-player-focus')), findsOneWidget);
    await controller.endFocusEarly();
    await tester.pump();
  });
}

/// 使用同一个视频数据建立独立播放器专注面板。
Widget _testPanel(FocusTimerController controller) {
  return MaterialApp(
    home: Scaffold(
      body: PlayerFocusSheet(
        controller: controller,
        defaultGoal: '复习状态管理',
        partRemainingDuration: const Duration(minutes: 12),
        bvid: 'BV1TEST',
        videoTitle: 'Flutter 入门',
        partCid: 456,
        partPageNumber: 2,
        partTitle: '状态管理',
      ),
    ),
  );
}
