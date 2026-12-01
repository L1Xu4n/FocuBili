import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:focubili/features/focus/focus_timer_controller.dart';
import 'package:focubili/models/focus_session.dart';
import 'package:focubili/models/focus_statistics.dart';
import 'package:focubili/models/learning_list_entry.dart';
import 'package:focubili/models/video_preview.dart';
import 'package:focubili/services/focus_preferences_service.dart';
import 'package:focubili/services/focus_session_service.dart';
import 'package:focubili/services/learning_list_service.dart';
import 'package:focubili/services/unified_export_service.dart';
import 'package:focubili/services/unified_restore_preferences.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _bvid = 'BV1234567890';
const _cid = 101;

/// 覆盖方案 A、三种专注模式与视频暂停缓冲的数据行为。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late DateTime now;

  setUp(() {
    now = DateTime(2026, 12, 1, 10);
    SharedPreferences.setMockInitialValues({});
  });

  /// 创建由测试时钟驱动的控制器，使用生命周期回调触发一次真实 tick。
  Future<FocusTimerController> controllerForTest() async {
    final controller = FocusTimerController(
      clock: () => now,
      tickInterval: const Duration(days: 1),
    );
    addTearDown(controller.dispose);
    await controller.initialize();
    return controller;
  }

  // 首次只种一条续学任务，次日投影与手动移出都保留课程数据。
  test('方案 A 按自然日投影，同一 BV 只生成一个课程汇总', () async {
    const video = VideoPreview(
      bvid: _bvid,
      cid: _cid,
      title: '课程',
      ownerName: '讲师',
      parts: [
        VideoPart(
          cid: _cid,
          pageNumber: 1,
          title: '第一节',
          duration: Duration(minutes: 2),
        ),
        VideoPart(
          cid: 102,
          pageNumber: 2,
          title: '第二节',
          duration: Duration(minutes: 3),
        ),
      ],
    );
    final service = LearningListService();
    final secondService = LearningListService();
    final first = (await service.addVideo(
      video,
      part: video.parts.first,
      position: const Duration(minutes: 1),
    )).single;
    await service.addParts(video, [video.parts.last]);
    final revision = LearningListService.revision.value;
    final states = await Future.wait([
      service.ensureInitialTodaySeed(now: now),
      secondService.ensureInitialTodaySeed(now: now),
    ]);
    expect(LearningListService.revision.value, revision + 1);
    final entries = states.last.entries;
    final today = service.projectTodayEntries(entries, now: now);
    expect(today.single.stableId, first.stableId);
    expect(today.single.plannedDayKey, '2026-12-01');
    expect(
      service.projectTodayEntries(
        entries,
        now: now.add(const Duration(days: 1)),
      ),
      isEmpty,
    );
    final fromJson = LearningListEntry.tryParse({
      ...today.single.toJson(),
      'futureMetadata': {
        'flag': [1, true],
      },
    })!;
    expect(fromJson.plannedDayKey, '2026-12-01');
    expect(
      fromJson.copyWith(clearPlannedDayKey: true).toJson(),
      containsPair('futureMetadata', {
        'flag': [1, true],
      }),
    );
    expect(
      LearningListEntry.tryParse({
        ...fromJson.toJson(),
        'plannedDayKey': '2026-02-30',
      })?.plannedDayKey,
      isNull,
    );
    final course = service.groupByCourse(entries, now: now).single;
    expect(course.bvid, _bvid);
    expect(course.totalCount, 2);
    expect(course.inProgressCount, 1);
    expect(course.completedCount, 0);
    expect(course.todayCount, 1);
    expect(course.totalDuration, const Duration(minutes: 5));
    expect(course.watchedDuration, const Duration(minutes: 1));
    expect(course.progress, 0.2);

    const storageKey = 'focubili_learning_list_v2';
    final prefs = await SharedPreferences.getInstance();
    final backup = UnifiedRestorePreferences.inspect(
      UnifiedExportSection.learning,
      {
        'format': 'focubili.local.learning',
        'version': 1,
        'values': {storageKey: prefs.getString(storageKey)},
      },
    );
    final restored = UnifiedRestorePreferences.planWrites([backup], {});
    expect(
      restored.values[storageKey],
      contains('"plannedDayKey":"2026-12-01"'),
    );

    await secondService.setPlannedForDay(first.stableId, null);
    final cleared = await service.ensureInitialTodaySeed(now: now);
    expect(service.projectTodayEntries(cleared.entries, now: now), isEmpty);
    expect(cleared.entries, hasLength(2));
    expect(cleared.entries.first, first);
    final completed = await service.setEntryStatus(
      first.stableId,
      LearningListStatus.completed,
    );
    final afterCompletion = LearningListService.revision.value;
    await secondService.setEntryStatus(
      first.stableId,
      LearningListStatus.completed,
    );
    expect(LearningListService.revision.value, afterCompletion);
    expect(completed.entries.last.position, first.position);
    expect(service.groupByCourse(completed.entries).single.completedCount, 1);
    final afterProgress = await secondService.updateProgress(
      _bvid,
      part: video.parts.first,
      position: const Duration(seconds: 75),
      status: LearningListStatus.learning,
    );
    expect(afterProgress.last.status, LearningListStatus.completed);
  });

  // 冷启动使用已落盘的检查点，关机空档不能补计为缓冲。
  test('运行中的缓冲冷启动后仅保留已落盘时长', () async {
    final session = FocusSession.start(
      id: 'cold-grace',
      goal: '看视频做笔记',
      plannedDuration: const Duration(minutes: 25),
      now: now,
      mode: FocusSessionMode.pomodoro,
      targetBvid: _bvid,
      targetPartCid: _cid,
    ).beginPauseGraceAt(now.add(const Duration(minutes: 1)));
    expect(
      await FocusSessionService().saveState(
        activeSession: session,
        history: [],
      ),
      isTrue,
    );
    now = now.add(const Duration(hours: 1));
    final controller = await controllerForTest();
    expect(controller.activeSession!.mode, FocusSessionMode.pomodoro);
    expect(controller.activeSession!.targetPartCid, _cid);
    expect(controller.activeSession!.status, FocusSessionStatus.paused);
    expect(controller.isInPauseGrace, isFalse);
    expect(controller.elapsedDuration, const Duration(minutes: 1));
    await controller.handleBoundVideoPlaybackChanged(
      bvid: _bvid,
      cid: _cid,
      isPlaying: true,
    );
    expect(controller.activeSession!.status, FocusSessionStatus.paused);
  });

  // 缓冲内连续计时，超时封顶，自动恢复时跳过超限空档。
  test('绑定视频暂停缓冲支持及时恢复、超时挂起和自动恢复', () async {
    final controller = await controllerForTest();
    final preferences = FocusPreferencesService();
    expect((await preferences.load()).pauseGraceMinutes, 5);
    expect(await preferences.savePauseGraceMinutes(4), isFalse);
    expect(await preferences.savePauseGraceMinutes(3), isTrue);
    expect(
      await controller.startFocus(
        goal: '边看边记',
        duration: const Duration(minutes: 25),
        mode: FocusSessionMode.pomodoro,
        targetBvid: _bvid,
        targetPartCid: _cid,
      ),
      isTrue,
    );

    /// 向控制器提交绑定分 P 的播放事件。
    Future<void> playback(
      bool isPlaying, {
      int cid = _cid,
      bool seeking = false,
    }) => controller.handleBoundVideoPlaybackChanged(
      bvid: _bvid,
      cid: cid,
      isPlaying: isPlaying,
      isSeekingOrBuffering: seeking,
    );

    now = now.add(const Duration(minutes: 1));
    await playback(false, seeking: true);
    await playback(false, cid: _cid + 1);
    expect(controller.isInPauseGrace, isFalse);
    await playback(false);
    expect(controller.isInPauseGrace, isTrue);
    expect(controller.pauseGraceRemaining, const Duration(minutes: 3));
    final restoredGrace =
        (await FocusSessionService().loadState()).activeSession!;
    expect(restoredGrace.pauseGraceStartedAt, now);
    expect(
      restoredGrace.pauseGraceDeadlineAt,
      now.add(const Duration(minutes: 3)),
    );
    now = now.add(const Duration(minutes: 1));
    await playback(false);
    expect(controller.pauseGraceRemaining, const Duration(minutes: 2));
    expect(controller.elapsedDuration, const Duration(minutes: 2));
    await playback(true);
    expect(controller.isInPauseGrace, isFalse);
    expect(controller.activeSession!.totalGraceSeconds, 60);

    await playback(false);
    now = now.add(const Duration(minutes: 8));
    controller.didChangeAppLifecycleState(AppLifecycleState.resumed);
    expect(controller.isInPauseGrace, isFalse);
    expect(controller.pauseGraceRemaining, Duration.zero);
    expect(controller.isAutoSuspendedByPauseTimeout, isTrue);
    expect(controller.elapsedDuration, const Duration(minutes: 5));
    expect(controller.activeSession!.totalGraceSeconds, 240);
    final suspended = (await FocusSessionService().loadState()).activeSession!;
    expect(suspended.autoSuspendedByPauseTimeout, isTrue);
    expect(suspended.pauseGraceDeadlineAt, isNull);

    await playback(true);
    expect(controller.isAutoSuspendedByPauseTimeout, isFalse);
    now = now.add(const Duration(minutes: 1));
    expect(controller.elapsedDuration, const Duration(minutes: 6));

    await playback(false);
    now = now.add(const Duration(minutes: 3));
    controller.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await controller.pauseFocus();
    await playback(true);
    expect(controller.activeSession?.status, FocusSessionStatus.paused);
    expect(controller.isAutoSuspendedByPauseTimeout, isFalse);
    expect(controller.elapsedDuration, const Duration(minutes: 9));
  });

  // 分 P 可以使用真实短余量，书签迁移也不改变锁定目标。
  test('只对锁定目标 P 的真完播归档一次，续时保留实际投入', () async {
    final controller = await controllerForTest();
    expect(
      await controller.startFocus(
        goal: '完成本节',
        duration: const Duration(seconds: 20),
        mode: FocusSessionMode.part,
        targetBvid: _bvid,
        targetPartCid: _cid,
      ),
      isTrue,
    );
    await controller.associateVideo(
      bvid: 'BV0987654321',
      videoTitle: '另一课程',
      partCid: 202,
      partPageNumber: 1,
      partTitle: '另一节',
      isPlaying: true,
    );
    now = now.add(const Duration(seconds: 12));
    expect(
      await controller.handlePlaybackCompleted(bvid: _bvid, partCid: 202),
      isFalse,
    );
    expect(
      await controller.completeForPlaybackPart(bvid: _bvid, partCid: _cid),
      isTrue,
    );
    expect(
      await controller.handlePlaybackCompleted(bvid: _bvid, partCid: _cid),
      isFalse,
    );
    final finished = (await FocusSessionService().loadState()).history.single;
    expect(finished.mode, FocusSessionMode.part);
    expect(finished.status, FocusSessionStatus.completed);
    expect(finished.targetBvid, _bvid);
    expect(finished.targetPartCid, _cid);
    expect(finished.sourceBvid, 'BV0987654321');
    expect(finished.accumulatedFocusDuration, const Duration(seconds: 12));
    expect(
      await controller.extendCompletedFocus(const Duration(minutes: 1)),
      isTrue,
    );
    expect(controller.elapsedDuration, const Duration(seconds: 12));
    expect(controller.remainingDuration, const Duration(minutes: 1));
    expect(
      await controller.handlePlaybackCompleted(bvid: _bvid, partCid: _cid),
      isFalse,
    );
  });

  // 番茄保留最短时长和到点结算，自由正计时可超三小时且不稀释完成率。
  test('番茄按计划结算，自由计时须手动结束且正常计入时长', () async {
    final controller = await controllerForTest();
    expect(
      await controller.startFocus(
        goal: '番茄',
        duration: const Duration(seconds: 30),
        mode: FocusSessionMode.pomodoro,
      ),
      isFalse,
    );
    expect(
      await controller.startFocus(
        goal: '番茄',
        duration: const Duration(minutes: 1),
        mode: FocusSessionMode.pomodoro,
      ),
      isTrue,
    );
    now = now.add(const Duration(minutes: 1));
    controller.didChangeAppLifecycleState(AppLifecycleState.resumed);
    expect(controller.history.single.status, FocusSessionStatus.completed);

    expect(
      await controller.startFocus(
        goal: '自由阅读',
        duration: Duration.zero,
        mode: FocusSessionMode.free,
      ),
      isTrue,
    );
    now = now.add(const Duration(hours: 4));
    controller.didChangeAppLifecycleState(AppLifecycleState.resumed);
    expect(controller.hasActiveSession, isTrue);
    expect(controller.elapsedDuration, const Duration(hours: 4));
    expect(controller.remainingDuration, Duration.zero);
    expect(controller.progress, 0.0);
    await controller.endFocusEarly();

    final history = (await FocusSessionService().loadState()).history;
    expect(history.first.mode, FocusSessionMode.free);
    final stats = FocusStatisticsCalculator.build(
      history: history,
      range: FocusStatisticsRange.all,
      now: now,
    );
    expect(stats.sessionCount, 2);
    expect(stats.totalFocusedDuration, const Duration(hours: 4, minutes: 1));
    expect(stats.completionRate, 1.0);
  });
}
