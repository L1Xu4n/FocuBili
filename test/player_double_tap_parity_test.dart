import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:focubili/core/theme/app_theme.dart';
import 'package:focubili/features/player/player_page.dart';
import 'package:focubili/features/player/widgets/player_action_feedback.dart';
import 'package:focubili/features/profile/double_tap_regions_page.dart';
import 'package:focubili/models/playback_preferences.dart';
import 'package:focubili/platform/app_platform.dart';
import 'package:focubili/services/native_playback_service.dart';
import 'package:focubili/services/playback_preferences_service.dart';
import 'package:focubili/services/playback_video_surface.dart';
import 'package:focubili/services/windows_fullscreen_coordinator.dart';
import 'player_action_feedback_test.dart'
    show GesturePlayback, fits, paintedRect;
import 'player_ab_repeat_test.dart' show AbOverlay;
import 'refactor_r3_feedback_test.dart' show video;
import 'review_pr24_regression_test.dart' show ReviewOfflineLibrary;
import 'subscription_compact_ui_test.dart'
    show captureSubscriptionUi, loadBetaReviewFonts;

class _SurfacePlayback extends GesturePlayback implements PlaybackVideoSurface {
  int playCommands = 0;
  int pauseCommands = 0;

  @override
  Future<void> play() async => playCommands++;

  @override
  Future<void> pause() {
    pauseCommands++;
    return super.pause();
  }

  @override
  Widget buildVideoSurface() => const DecoratedBox(
    // Stand-in for decoded video: enough contrast to see the moving shade,
    // with no network, decoder, text controller or native texture.
    decoration: BoxDecoration(
      gradient: LinearGradient(
        colors: [Color(0xff5a8b9a), Color(0xff736f8d), Color(0xff326364)],
      ),
    ),
  );
}

class _BufferedSeekPlayback extends _SurfacePlayback {
  void emit(PlaybackPhase phase) => controller.add(
    PlaybackSnapshot(
      phase: phase,
      isPlaying: true,
      position: const Duration(seconds: 30),
      duration: const Duration(minutes: 2),
      message: phase == PlaybackPhase.loading ? '视频缓冲中' : null,
    ),
  );

  @override
  Future<void> seekBy(Duration offset) async {
    await super.seekBy(offset);
    // Emulate the native backend entering buffering before the first frame.
    emit(PlaybackPhase.loading);
  }
}

const _surface = Key('player-surface');
const _viewport = Key('player-feedback-viewport');
const _preview = Key('double-tap-region-preview');
const _backdrop = Key('double-tap-seek-backdrop');
const _retry = Key('retry-playback');

Future<void> _tapSide(
  WidgetTester tester, {
  required Finder surface,
  required bool forward,
  required PointerDeviceKind kind,
  bool center = false,
}) async {
  final rect = tester.getRect(surface);
  final point = Offset(
    // Keep portrait taps outside the floating settings card at all font metrics.
    rect.left +
        rect.width *
            (center
                ? .5
                : rect.width <= 360
                ? (forward ? .94 : .06)
                : (forward ? .83 : .17)),
    // With Ahem at 180% the bottom bar is taller than with system CJK
    // fonts. Target the actual gesture lane, not a button occupying mid-height.
    surface.evaluate().single.widget.key == _surface
        ? tester.getRect(find.byKey(_viewport)).center.dy
        : rect.center.dy,
  );
  if (kind == PointerDeviceKind.mouse) {
    final mouse = await tester.createGesture(kind: kind);
    await mouse.addPointer(location: point);
    await mouse.down(point);
    await mouse.up();
    await tester.pump(const Duration(milliseconds: 70));
    await mouse.down(point);
    await mouse.up();
    await mouse.removePointer();
  } else {
    await tester.tapAt(point, kind: kind);
    await tester.pump(const Duration(milliseconds: 70));
    await tester.tapAt(point, kind: kind);
  }
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 180));
}

Finder _background() => find.byKey(_backdrop).evaluate().isNotEmpty
    ? find.byKey(_backdrop)
    : find.descendant(
        of: find.byType(PlayerSeekFeedback),
        matching: find.byType(DecoratedBox),
      );

Finder _triangles() => find.descendant(
  of: find.byType(PlayerSeekFeedback),
  matching: find.byType(CustomPaint),
);

Future<void> _mount(
  WidgetTester tester, {
  required GlobalKey boundary,
  required Widget page,
  required double textScale,
}) async {
  final theme = AppTheme.dark();
  const capture = String.fromEnvironment('BETA3_CAPTURE_DIR');
  await tester.pumpWidget(
    RepaintBoundary(
      key: boundary,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: capture.isEmpty
            ? theme
            : theme.copyWith(
                textTheme: theme.textTheme.apply(fontFamily: 'BetaReview'),
              ),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: page,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final (name, size, platform, textScale, forward) in [
    ('portrait-180pct', const Size(320, 760), AppPlatform.android, 1.8, false),
    ('portrait-240pct', const Size(320, 760), AppPlatform.android, 2.4, true),
    ('landscape', const Size(820, 390), AppPlatform.android, 1.0, true),
    ('desktop', const Size(1280, 900), AppPlatform.linux, 1.0, true),
    ('desktop-rewind', const Size(1000, 720), AppPlatform.windows, 1.8, false),
  ]) {
    testWidgets(
      'preview and real surface use the same normalized seek shape: $name',
      (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await loadBetaReviewFonts(tester);
        final boundary = GlobalKey();
        // The settings simulation and actual desktop mouse share edge zones.
        final previewKind = platform.isDesktop
            ? PointerDeviceKind.mouse
            : PointerDeviceKind.touch;
        await _mount(
          tester,
          boundary: boundary,
          page: const DoubleTapRegionsPage(
            regions: DoubleTapRegions(),
            service: PlaybackPreferencesService(),
          ),
          textScale: textScale,
        );
        final preview = find.byKey(_preview);
        expect(find.textContaining('桌面鼠标双击共用边缘范围'), findsOneWidget);
        await _tapSide(
          tester,
          surface: preview,
          forward: forward,
          kind: previewKind,
        );
        await captureSubscriptionUi(
          tester,
          boundary,
          'preview-$name',
          settle: false,
        );
        final previewShape = paintedRect(tester, _background());
        final previewRect = tester.getRect(preview);
        final previewArrows = paintedRect(tester, _triangles());

        final fullscreenRequests = <bool>[];
        final windowCalls = <MethodCall>[];
        if (platform.isDesktop) {
          const channel = MethodChannel('window_manager');
          final messenger =
              TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
          messenger.setMockMethodCallHandler(channel, (call) async {
            windowCalls.add(call);
            if (platform == AppPlatform.windows) return null;
            if (call.method == 'isMaximized') return false;
            if (call.method == 'setFullScreen') {
              fullscreenRequests.add(
                (call.arguments as Map)['isFullScreen'] as bool,
              );
            }
            return null;
          });
          addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
          if (platform == AppPlatform.windows) {
            addTearDown(WindowsFullscreenCoordinator.instance.resetForTesting);
            const experience = MethodChannel(
              'com.focubili.app/windows_experience',
            );
            messenger.setMockMethodCallHandler(experience, (call) async {
              expect(call.method, 'setWindowFullscreen');
              fullscreenRequests.add(
                (call.arguments as Map)['enabled'] as bool,
              );
              return true;
            });
            addTearDown(
              () => messenger.setMockMethodCallHandler(experience, null),
            );
          }
        }
        final playback = _SurfacePlayback();
        await _mount(
          tester,
          boundary: boundary,
          page: PlayerPage(
            video: video,
            appPlatform: platform,
            playbackService: playback,
            offlineVideoService: ReviewOfflineLibrary(),
            playerOverlayService: AbOverlay(),
          ),
          textScale: textScale,
        );
        final surface = find.byKey(_surface);
        if (platform == AppPlatform.android && size.width > size.height) {
          await tester.tap(find.byTooltip('进入全屏'));
          await tester.pumpAndSettle();
          expect(tester.getSize(surface), size);
        }
        if (name == 'portrait-240pct') {
          expect(
            tester.getSize(find.byKey(_viewport)).height,
            greaterThanOrEqualTo(44),
          );
          final strip = find.byKey(
            const Key('player-secondary-controls-scroll'),
          );
          expect(strip, findsOneWidget);
          // All actions stay reachable without sacrificing tap room or font size.
          await tester.drag(strip, const Offset(-450, 0));
          await tester.pumpAndSettle();
          expect(find.byTooltip('播放倍速').hitTestable(), findsOneWidget);
          expect(find.byTooltip('进入全屏').hitTestable(), findsOneWidget);
        }
        await _tapSide(
          tester,
          surface: surface,
          forward: forward,
          kind: PointerDeviceKind.touch,
        );
        await captureSubscriptionUi(
          tester,
          boundary,
          'player-$name',
          settle: false,
        );
        final realShape = paintedRect(tester, _background());
        final surfaceRect = tester.getRect(surface);
        final realArrows = paintedRect(tester, _triangles());
        final feedbackLane = tester.getRect(find.byKey(_viewport));
        final label = find.text(forward ? '快进 5 秒' : '快退 5 秒');
        debugPrint(
          '$name: preview ${previewShape.size}/${previewRect.size}; real ${realShape.size}/${surfaceRect.size}; arrows ${realArrows.size}; label ${paintedRect(tester, label).size}',
        );

        expect(
          realShape.height / surfaceRect.height,
          closeTo(previewShape.height / previewRect.height, .01),
        );
        expect(
          realShape.width / surfaceRect.width,
          closeTo(previewShape.width / previewRect.width, .01),
        );
        expect(
          realArrows.width / realArrows.height,
          closeTo(previewArrows.width / previewArrows.height, .05),
        );
        expect(
          forward ? realShape.right : realShape.left,
          closeTo(forward ? surfaceRect.right : surfaceRect.left, .1),
        );
        fits(paintedRect(tester, label), feedbackLane);
        fits(realArrows, feedbackLane);
        expect(paintedRect(tester, label).height, greaterThanOrEqualTo(14));

        // Repeat while the direction band is still painted. Its full height
        // must not consume the next touch gesture.
        await _tapSide(
          tester,
          surface: surface,
          forward: forward,
          kind: PointerDeviceKind.touch,
        );
        expect(
          playback.offsets.map((e) => e.inSeconds),
          forward ? [5, 5] : [-5, -5],
        );
        await tester.pump(const Duration(milliseconds: 1201));
        expect(_background(), findsNothing);
        expect(find.byType(PlayerSeekFeedback), findsNothing);

        if (platform.isDesktop) {
          // Desktop edges produce the identical seek visual; center alone
          // switches fullscreen without seeking or dispatching a single.
          await _tapSide(
            tester,
            surface: surface,
            forward: forward,
            kind: PointerDeviceKind.mouse,
          );
          final mouseShape = paintedRect(tester, _background());
          expect(mouseShape, realShape);
          await tester.pump(const Duration(milliseconds: 1201));
          expect(_background(), findsNothing);
          for (final fullscreen in [true, false]) {
            await _tapSide(
              tester,
              surface: surface,
              forward: forward,
              kind: PointerDeviceKind.mouse,
              center: true,
            );
            await tester.pump(kDoubleTapTimeout);
            await tester.pumpAndSettle();
            expect(
              tester.getSize(surface),
              fullscreen ? size : surfaceRect.size,
              reason: 'mouse fullscreen transition on the same video surface',
            );
            final expectedRequests = fullscreen ? [true] : [true, false];
            expect(fullscreenRequests, expectedRequests);
            expect(
              playback.offsets.map((offset) => offset.inSeconds),
              forward ? [5, 5, 5] : [-5, -5, -5],
            );
            expect(_background(), findsNothing);
            expect(find.byType(PlayerSeekFeedback), findsNothing);
            expect(find.byType(PlayerActionFeedback), findsNothing);
            expect(playback.playCommands, 0);
            expect(playback.pauseCommands, 0);
          }
        }
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        if (platform == AppPlatform.windows) {
          expect(windowCalls, isEmpty);
        }
      },
    );
  }

  for (final size in [const Size(900, 850), const Size(420, 760)]) {
    testWidgets(
      'desktop letterboxed seek stays centered on its first buffered frame at $size',
      (tester) async {
        addTearDown(WindowsFullscreenCoordinator.instance.resetForTesting);
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        const window = MethodChannel('window_manager');
        const experience = MethodChannel('com.focubili.app/windows_experience');
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        final windowCalls = <MethodCall>[];
        final fullscreenRequests = <bool>[];
        messenger.setMockMethodCallHandler(window, (call) async {
          windowCalls.add(call);
          return null;
        });
        messenger.setMockMethodCallHandler(experience, (call) async {
          expect(call.method, 'setWindowFullscreen');
          fullscreenRequests.add((call.arguments as Map)['enabled'] as bool);
          return true;
        });
        addTearDown(() {
          messenger.setMockMethodCallHandler(window, null);
          messenger.setMockMethodCallHandler(experience, null);
        });
        final playback = _BufferedSeekPlayback();
        await _mount(
          tester,
          boundary: GlobalKey(),
          page: PlayerPage(
            video: video,
            appPlatform: AppPlatform.windows,
            playbackService: playback,
            offlineVideoService: ReviewOfflineLibrary(),
            playerOverlayService: AbOverlay(),
          ),
          textScale: 1.2,
        );
        await tester.tap(find.byTooltip('进入全屏'));
        await tester.pumpAndSettle();
        final surface = find.byKey(_surface);
        expect(tester.getSize(surface), size);
        Focus.of(tester.element(surface)).requestFocus();
        await tester.pump();
        final picture = paintedRect(
          tester,
          find.byKey(const Key('video-fit-contain')),
        );
        final lane = paintedRect(tester, find.byKey(_viewport));
        expect(
          picture.top,
          greaterThan(lane.top + 36),
          reason: 'the test must reproduce a substantial top letterbox',
        );
        final glyphs = find.byKey(const Key('double-tap-seek-glyphs'));
        Rect? previousOnSameSide;
        for (final seconds in [-5, -10, -15, 5, 10]) {
          final forward = seconds > 0;
          await tester.sendKeyEvent(
            forward
                ? LogicalKeyboardKey.arrowRight
                : LogicalKeyboardKey.arrowLeft,
          );
          await tester.pump();
          expect(
            find.text(forward ? '快进 $seconds 秒' : '快退 ${-seconds} 秒'),
            findsOneWidget,
          );
          expect(find.text('视频缓冲中'), findsOneWidget);
          final first = paintedRect(tester, glyphs);
          expect(first.top, greaterThan(picture.top));
          expect(
            first.center.dy,
            closeTo(lane.center.dy, .1),
            reason: 'buffering must not move the seek feedback up',
          );
          final loading = paintedRect(tester, find.text('视频缓冲中'));
          if (forward) {
            expect(first.center.dx, greaterThan(lane.center.dx));
            expect(loading.right, lessThanOrEqualTo(first.left));
          } else {
            expect(first.center.dx, lessThan(lane.center.dx));
            expect(loading.left, greaterThanOrEqualTo(first.right));
          }
          if (seconds != -5 && seconds != 5) {
            expect(first.center.dx, closeTo(previousOnSameSide!.center.dx, .1));
            expect(first.center.dy, closeTo(previousOnSameSide.center.dy, .1));
          }
          previousOnSameSide = first;
          playback.emit(PlaybackPhase.ready);
          await tester.pump(const Duration(milliseconds: 80));
          final ready = paintedRect(tester, glyphs);
          expect(ready.center, first.center);
          expect(ready.size, first.size);
        }
        expect(playback.offsets.map((offset) => offset.inSeconds), [
          -5,
          -5,
          -5,
          5,
          5,
        ]);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        expect(windowCalls, isEmpty);
        expect(fullscreenRequests, [true, false]);
      },
    );
  }

  testWidgets(
    'short portrait loading keeps a readable line and does not shrink the band',
    (tester) async {
      tester.view.physicalSize = const Size(320, 760);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await loadBetaReviewFonts(tester);
      final boundary = GlobalKey();
      final playback = _SurfacePlayback();
      await _mount(
        tester,
        boundary: boundary,
        page: PlayerPage(
          video: video,
          appPlatform: AppPlatform.android,
          playbackService: playback,
          offlineVideoService: ReviewOfflineLibrary(),
          playerOverlayService: AbOverlay(),
        ),
        textScale: 1.8,
      );
      final surface = find.byKey(_surface);
      await _tapSide(
        tester,
        surface: surface,
        forward: true,
        kind: PointerDeviceKind.touch,
      );
      playback.controller.add(
        const PlaybackSnapshot(
          phase: PlaybackPhase.loading,
          duration: Duration(minutes: 2),
          message: '视频缓冲中',
        ),
      );
      await tester.pump(const Duration(milliseconds: 120));
      await captureSubscriptionUi(
        tester,
        boundary,
        'portrait-loading-180pct',
        settle: false,
      );
      expect(
        tester.getSize(_background()).height,
        tester.getSize(surface).height,
      );
      final label = paintedRect(tester, find.text('快进 5 秒'));
      final loading = paintedRect(tester, find.text('视频缓冲中'));
      expect(label.height, greaterThanOrEqualTo(14));
      expect(loading.right, lessThanOrEqualTo(label.left));
      fits(loading, tester.getRect(find.byKey(_viewport)));
      await tester.pump(const Duration(milliseconds: 560));
      final fadingBand = find.ancestor(
        of: find.byKey(_backdrop),
        matching: find.byType(Opacity),
      );
      final fadingGlyphs = find.descendant(
        of: find.byType(PlayerSeekFeedback),
        matching: find.byType(Opacity),
      );
      final opacity = tester.widget<Opacity>(fadingBand.first).opacity;
      expect(opacity, inExclusiveRange(0.0, 1.0));
      expect(
        tester.widget<Opacity>(fadingGlyphs).opacity,
        closeTo(opacity, .005),
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'retry owns its full lane while the noninteractive backdrop fades',
    (tester) async {
      tester.view.physicalSize = const Size(820, 390);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await loadBetaReviewFonts(tester);
      final boundary = GlobalKey();
      final playback = _SurfacePlayback();
      await _mount(
        tester,
        boundary: boundary,
        page: PlayerPage(
          video: video,
          appPlatform: AppPlatform.android,
          playbackService: playback,
          offlineVideoService: ReviewOfflineLibrary(),
          playerOverlayService: AbOverlay(),
        ),
        textScale: 1.8,
      );
      await tester.tap(find.byTooltip('进入全屏'));
      await tester.pumpAndSettle();
      await _tapSide(
        tester,
        surface: find.byKey(_surface),
        forward: true,
        kind: PointerDeviceKind.touch,
      );
      playback.controller.add(
        const PlaybackSnapshot(
          phase: PlaybackPhase.error,
          message: '无法播放此视频',
          duration: Duration(minutes: 2),
        ),
      );
      await tester.pump(const Duration(milliseconds: 80));
      await captureSubscriptionUi(
        tester,
        boundary,
        'landscape-retry-180pct',
        settle: false,
      );
      expect(_background(), findsOneWidget);
      expect(find.byType(PlayerSeekFeedback), findsNothing);
      expect(find.byKey(_retry).hitTestable(), findsOneWidget);
      final calls = playback.onlineOpens;
      await tester.tap(find.byKey(_retry));
      await tester.pump();
      expect(playback.onlineOpens, greaterThan(calls));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
