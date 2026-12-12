import 'dart:async';
import 'package:focubili/services/playback_preferences_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:focubili/features/player/player_page.dart';
import 'package:focubili/features/player/widgets/player_control_widgets.dart';
import 'package:focubili/features/player/widgets/player_action_feedback.dart';
import 'package:focubili/services/native_playback_service.dart';
import 'package:focubili/models/video_preview.dart';
import 'player_action_feedback_test.dart' show GesturePlayback, doubleTap;
import 'refactor_r3_feedback_test.dart' show video;
import 'player_ab_repeat_test.dart' show AbPlayback, mountAb, unmountAb;

class _LevelsPlayback extends GesturePlayback {
  final levels = <double>[];
  @override
  Future<void> setScreenBrightness(double value) async => levels.add(value);
  @override
  Future<void> setMediaVolume(double value) async => levels.add(value);
}

class _DelayedSpeedPlayback extends _LevelsPlayback {
  final pendingSpeed = Completer<void>();
  @override
  Future<void> setPlaybackSpeed(double value) =>
      value == 3 ? pendingSpeed.future : Future.value();
}

class _OutOfOrderSpeedPlayback extends _LevelsPlayback {
  final slowBoost = Completer<void>();
  final appliedSpeeds = <double>[];

  @override
  Future<void> setPlaybackSpeed(double speed) async {
    if (speed == 3.25) await slowBoost.future;
    rate = speed;
    appliedSpeeds.add(speed);
  }
}

class _PartSpeedPlayback extends AbPlayback {
  final speedsAtOpen = <double>[];

  @override
  Future<void> openVideo(
    VideoPreview video, {
    VideoPart? part,
    int quality = 64,
    Duration? initialPosition,
    PlaybackCodecPreference? codecPreference,
    bool preferDataSaving = false,
  }) async {
    speedsAtOpen.add(current.speed);
    await super.openVideo(
      video,
      part: part,
      quality: quality,
      initialPosition: initialPosition,
      codecPreference: codecPreference,
      preferDataSaving: preferDataSaving,
    );
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  testWidgets(
    'mouse hold cancel and rapid re-hold restore the pre-hold speed',
    (tester) async {
      await const PlaybackPreferencesService().saveLongPressPlaybackSpeed(3.25);
      final playback = _OutOfOrderSpeedPlayback();
      await tester.pumpWidget(
        MaterialApp(
          home: PlayerPage(video: video, playbackService: playback),
        ),
      );
      await tester.pumpAndSettle();
      playback.rate = 1.5;
      playback.controller.add(
        const PlaybackSnapshot(
          phase: PlaybackPhase.ready,
          isPlaying: true,
          position: Duration(seconds: 20),
          duration: Duration(minutes: 2),
          speed: 1.5,
        ),
      );
      await tester.pump();
      final center = tester.getCenter(find.byKey(const Key('player-surface')));
      final first = await tester.startGesture(
        center,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump(const Duration(milliseconds: 650));
      expect(find.text('无极倍速·3.25x'), findsOneWidget);
      await first.cancel();
      await tester.pump();
      final second = await tester.startGesture(
        center,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump(const Duration(milliseconds: 650));
      await second.up();
      await tester.pump();

      // The boost only takes effect when its backend call completes. A UI-only
      // request guard leaves actual playback at 3.25x in this order.
      playback.slowBoost.complete();
      await tester.pumpAndSettle();
      expect(playback.appliedSpeeds, [3.25, 1.5]);
      expect(playback.rate, 1.5);
      expect(find.text('无极倍速·3.25x'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('switching P while the pointer is still down ends the boost', (
    tester,
  ) async {
    await const PlaybackPreferencesService().saveLongPressPlaybackSpeed(4.5);
    final playback = _PartSpeedPlayback();
    await mountAb(tester, playback);
    playback.at(20, speed: 1.5);
    await tester.pump();
    final center = tester.getCenter(find.byKey(const Key('player-surface')));
    final hold = await tester.startGesture(center);
    await tester.pump(const Duration(milliseconds: 650));
    expect(playback.current.speed, 4.5);
    await tester.tap(find.byKey(const Key('next-part-button')));
    await tester.pumpAndSettle();
    expect(playback.currentCid, 102);
    expect(playback.speedsAtOpen, [1.0, 1.5]);
    expect(find.text('无极倍速·4.5x'), findsNothing);
    await hold.up();
    await tester.pumpAndSettle();
    expect(playback.current.speed, 1.5);
    await unmountAb(tester);
  });

  testWidgets('松开长按后迟到的倍速回包不能把UI改回三倍速', (tester) async {
    final playback = _DelayedSpeedPlayback();
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(video: video, playbackService: playback),
      ),
    );
    await tester.pumpAndSettle();
    final surface = tester.getRect(find.byKey(const Key('player-surface')));
    final hold = await tester.startGesture(surface.center);
    await tester.pump(const Duration(milliseconds: 650));
    await hold.up();
    await tester.pump();
    playback.pendingSpeed.complete();
    await tester.pumpAndSettle();
    expect(find.text('1x'), findsOneWidget);
    expect(find.text('3x'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  for (final size in [const Size(360, 800), const Size(1280, 900)]) {
    testWidgets('真实PlayerPage双击暂停保持隐藏控制栏 $size', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final playback = _LevelsPlayback();
      await tester.pumpWidget(
        MaterialApp(
          home: PlayerPage(video: video, playbackService: playback),
        ),
      );
      await tester.pumpAndSettle();
      final surface = tester.getRect(find.byKey(const Key('player-surface')));
      await tester.tapAt(surface.center);
      await tester.pump(const Duration(milliseconds: 550));
      expect(
        tester
            .widget<AnimatedOpacity>(find.byKey(const Key('player-controls')))
            .opacity,
        0,
      );
      await doubleTap(tester, surface.center);
      await tester.pump(const Duration(milliseconds: 80));
      expect(find.byType(PlayerActionFeedback), findsOneWidget);
      expect(
        tester
            .widget<AnimatedOpacity>(find.byKey(const Key('player-controls')))
            .opacity,
        0,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
  testWidgets('实际播放器侧滑音量亮度不呼出控制栏，缓存段到达实际滑块', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final playback = _LevelsPlayback();
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(video: video, playbackService: playback),
      ),
    );
    await tester.pumpAndSettle();
    playback.controller.add(
      const PlaybackSnapshot(
        phase: PlaybackPhase.ready,
        isPlaying: true,
        position: Duration(seconds: 20),
        duration: Duration(minutes: 2),
        bufferedRanges: [
          PlaybackBufferRange(
            start: Duration(seconds: 20),
            end: Duration(seconds: 45),
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<PlayerProgressSlider>(find.byType(PlayerProgressSlider))
          .bufferedRanges
          .single
          .end,
      const Duration(seconds: 45),
    );
    final surface = tester.getRect(find.byKey(const Key('player-surface')));
    await tester.tapAt(surface.center);
    await tester.pump(const Duration(milliseconds: 550));
    for (final side in [.2, .8]) {
      final gesture = await tester.startGesture(
        Offset(surface.left + surface.width * side, surface.center.dy),
      );
      await gesture.moveBy(const Offset(0, -60));
      await tester.pump();
      await gesture.moveBy(const Offset(0, -30));
      await tester.pump();
      await gesture.up();
      await tester.pump();
      expect(
        tester
            .widget<AnimatedOpacity>(find.byKey(const Key('player-controls')))
            .opacity,
        0,
      );
    }
    expect(playback.levels.length, greaterThanOrEqualTo(2));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('原生跳转进入缓冲时加载提示不覆盖方向动画', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final playback = _LevelsPlayback();
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(video: video, playbackService: playback),
      ),
    );
    await tester.pumpAndSettle();
    final surface = tester.getRect(find.byKey(const Key('player-surface')));
    await doubleTap(
      tester,
      Offset(surface.left + surface.width * .8, surface.center.dy),
    );
    final glyphs = find.byKey(const Key('double-tap-seek-glyphs'));
    final ready = tester.getRect(glyphs);
    playback.controller.add(
      const PlaybackSnapshot(
        phase: PlaybackPhase.loading,
        duration: Duration(minutes: 2),
        message: '缓冲回归测试',
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final seek = tester.getRect(glyphs);
    final hint = tester.getRect(find.text('缓冲回归测试'));
    expect(seek.center, ready.center);
    expect(hint.right, lessThanOrEqualTo(seek.left));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('长按读取已保存自定义倍速并在松手恢复原速度', (tester) async {
    await const PlaybackPreferencesService().saveLongPressPlaybackSpeed(2.5);
    final playback = _LevelsPlayback();
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(video: video, playbackService: playback),
      ),
    );
    await tester.pumpAndSettle();
    final hold = await tester.startGesture(
      tester.getCenter(find.byKey(const Key('player-surface'))),
    );
    await tester.pump(const Duration(milliseconds: 650));
    expect(playback.rate, 2.5);
    expect(find.text('无极倍速·2.5x'), findsOneWidget);
    await hold.up();
    await tester.pumpAndSettle();
    expect(playback.rate, 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  for (final enabled in [true, false]) {
    testWidgets('长按横滑倍速开关、死区与松手恢复 enabled=$enabled', (
      tester,
    ) async {
      const preferences = PlaybackPreferencesService();
      await preferences.saveLongPressPlaybackSpeed(2.35);
      await preferences.saveSteplessPlaybackSpeedEnabled(enabled);
      final playback = _LevelsPlayback();
      await tester.pumpWidget(
        MaterialApp(
          home: PlayerPage(video: video, playbackService: playback),
        ),
      );
      await tester.pumpAndSettle();
      final center = tester.getCenter(find.byKey(const Key('player-surface')));
      final hold = await tester.startGesture(center);
      await tester.pump(const Duration(milliseconds: 650));
      expect(playback.rate, 2.35);
      await hold.moveBy(const Offset(10, 0));
      await tester.pump();
      expect(playback.rate, 2.35);
      await hold.moveBy(const Offset(31, 0));
      await tester.pump();
      expect(playback.rate, enabled ? 2.85 : 2.35);
      if (enabled) {
        expect(find.text('无极倍速·2.85x'), findsOneWidget);
      }
      await hold.moveBy(const Offset(-82, 0));
      await tester.pump();
      expect(playback.rate, enabled ? 1.85 : 2.35);
      await hold.cancel();
      await tester.pumpAndSettle();
      expect(playback.rate, 1);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
  for (final initiallyHidden in [true, false]) {
    testWidgets('系统取消侧滑后清除提示并恢复自动隐藏：hidden=$initiallyHidden', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final playback = _LevelsPlayback();
      await tester.pumpWidget(
        MaterialApp(
          home: PlayerPage(video: video, playbackService: playback),
        ),
      );
      await tester.pumpAndSettle();
      final surface = tester.getRect(find.byKey(const Key('player-surface')));
      if (initiallyHidden) {
        await tester.tapAt(surface.center);
        await tester.pump(const Duration(milliseconds: 550));
      }
      final gesture = await tester.startGesture(
        Offset(surface.left + surface.width * .2, surface.center.dy),
      );
      await gesture.moveBy(const Offset(0, -60));
      await tester.pump();
      await gesture.moveBy(const Offset(0, -30));
      await tester.pump();
      expect(find.textContaining(RegExp(r'亮度 \d+%')), findsOneWidget);
      await gesture.cancel();
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
      expect(find.textContaining(RegExp(r'亮度 \d+%')), findsNothing);
      expect(
        tester
            .widget<AnimatedOpacity>(find.byKey(const Key('player-controls')))
            .opacity,
        0,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
