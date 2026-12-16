import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:focubili/features/profile/double_tap_regions_page.dart';
import 'package:focubili/features/profile/fullscreen_settings_preview.dart';
import 'package:focubili/features/profile/personalization_settings_page.dart';
import 'package:focubili/features/profile/player_control_size_page.dart';
import 'package:focubili/models/playback_preferences.dart';
import 'package:focubili/platform/app_platform.dart';
import 'package:focubili/services/app_layout_preferences_service.dart';
import 'package:focubili/services/playback_preferences_service.dart';
import 'package:focubili/services/windows_fullscreen_coordinator.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _landscape = [
  'DeviceOrientation.landscapeLeft',
  'DeviceOrientation.landscapeRight',
];
const _portrait = ['DeviceOrientation.portraitUp'];

List<List<String>> _orientations(List<MethodCall> calls) => [
  for (final call in calls)
    if (call.method == 'SystemChrome.setPreferredOrientations')
      List<String>.from(call.arguments as List),
];

List<Object?> _uiModes(List<MethodCall> calls) => [
  for (final call in calls)
    if (call.method == 'SystemChrome.setEnabledSystemUIMode') call.arguments,
];

void _view(WidgetTester tester, Size size) {
  tester.view.devicePixelRatio = 2;
  tester.view.physicalSize = size * 2;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<BuildContext> _host(WidgetTester tester) async {
  late BuildContext host;
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) {
          host = context;
          return const Scaffold(body: Text('host'));
        },
      ),
    ),
  );
  return host;
}

class _FailingPreferences extends PlaybackPreferencesService {
  @override
  Future<void> saveDoubleTapRegions(DoubleTapRegions regions) async =>
      throw StateError('synthetic save failure');
  @override
  Future<void> saveControlScale(double scale) async =>
      throw StateError('synthetic save failure');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final systemCalls = <MethodCall>[];
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AppLayoutPreferencesService.activeMode = AppLayoutMode.adaptive;
    systemCalls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          systemCalls.add(call);
          return null;
        });
  });
  tearDown(() {
    AppLayoutPreferencesService.activeMode = AppLayoutMode.adaptive;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  /// Checks the three-zone settings diagram and the dark full-screen editor.
  testWidgets('双击触发区使用已保存比例和深色全屏预览', (tester) async {
    _view(tester, const Size(844, 390));
    const service = PlaybackPreferencesService();
    const regions = DoubleTapRegions(leftWidth: 0.2, rightWidth: 0.4);
    await service.saveDoubleTapRegions(regions);
    await tester.pumpWidget(
      const MaterialApp(
        home: PersonalizationSettingsPage(
          appPlatform: AppPlatform.ios,
          preferencesService: service,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('open-playback-focus-settings')));
    await tester.pumpAndSettle();
    final tile = find.byKey(const Key('double-tap-regions-preference'));
    await tester.ensureVisible(tile);
    await tester.pumpAndSettle();
    expect(find.text('左 20%'), findsOneWidget);
    expect(find.text('中 40%'), findsOneWidget);
    expect(find.text('右 40%'), findsOneWidget);
    final diagram = find.byKey(const Key('double-tap-zones-preview'));
    await tester.tap(diagram);
    await tester.pumpAndSettle();
    final editor = find.byType(DoubleTapRegionsPage);
    expect(Theme.of(tester.element(editor)).brightness, Brightness.dark);
    expect(find.byKey(const Key('rewind-trigger-zone')), findsOneWidget);
    expect(find.byKey(const Key('forward-trigger-zone')), findsOneWidget);
    expect(_orientations(systemCalls), [_landscape]);

    Navigator.of(tester.element(editor)).pop();
    await tester.pumpAndSettle();
    expect(editor, findsNothing);
    expect(_orientations(systemCalls), [_landscape, _portrait]);
    expect(tester.takeException(), isNull);
  });

  for (final platform in [AppPlatform.android, AppPlatform.ios]) {
    for (final device in [
      (name: 'phone portrait', size: const Size(390, 844), adaptive: _portrait),
      (
        name: 'phone landscape',
        size: const Size(844, 390),
        adaptive: _portrait,
      ),
      (
        name: 'tablet portrait',
        size: const Size(800, 1280),
        adaptive: _landscape,
      ),
      (
        name: 'tablet landscape',
        size: const Size(1280, 800),
        adaptive: _landscape,
      ),
    ]) {
      for (final mode in AppLayoutMode.values) {
        testWidgets(
          '${platform.name} ${device.name} ${mode.name} preview cancel restores policy',
          (tester) async {
            _view(tester, device.size);
            AppLayoutPreferencesService.activeMode = mode;
            final context = await _host(tester);
            final pending = showFullscreenSettingsPreview<Object>(
              context: context,
              platform: platform,
              builder: (_) => const Scaffold(body: Text('preview')),
            );
            await tester.pumpAndSettle();
            expect(find.text('preview'), findsOneWidget);
            expect(_orientations(systemCalls), [_landscape]);
            Navigator.of(context).pop();
            await tester.pumpAndSettle();
            expect(await pending, isNull);
            final expected = switch (mode) {
              AppLayoutMode.adaptive => device.adaptive,
              AppLayoutMode.landscape => _landscape,
              AppLayoutMode.portrait => _portrait,
            };
            expect(_orientations(systemCalls), [_landscape, expected]);
            expect(_uiModes(systemCalls), [
              'SystemUiMode.immersiveSticky',
              'SystemUiMode.edgeToEdge',
            ]);
          },
        );
      }
    }

    for (final failingMethod in [
      'SystemChrome.setPreferredOrientations',
      'SystemChrome.setEnabledSystemUIMode',
    ]) {
      testWidgets(
        '${platform.name} restores policy after $failingMethod entry failure',
        (tester) async {
          _view(tester, const Size(1280, 800));
          AppLayoutPreferencesService.activeMode = AppLayoutMode.portrait;
          final context = await _host(tester);
          var failed = false;
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(SystemChannels.platform, (call) async {
                systemCalls.add(call);
                if (!failed && call.method == failingMethod) {
                  failed = true;
                  throw PlatformException(code: 'synthetic_entry_failure');
                }
                return null;
              });
          final pending = showFullscreenSettingsPreview<Object>(
            context: context,
            platform: platform,
            builder: (_) => const Scaffold(body: Text('preview')),
          );
          final failure = expectLater(
            pending,
            throwsA(isA<PlatformException>()),
          );
          await tester.pumpAndSettle();
          await failure;
          expect(find.text('preview'), findsNothing);
          expect(_orientations(systemCalls), [_landscape, _portrait]);
          expect(_uiModes(systemCalls).last, 'SystemUiMode.edgeToEdge');
        },
      );
    }

    testWidgets('${platform.name} restores when host unmounts during entry', (
      tester,
    ) async {
      _view(tester, const Size(844, 390));
      AppLayoutPreferencesService.activeMode = AppLayoutMode.portrait;
      final context = await _host(tester);
      final ready = Completer<void>();
      var held = false;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            systemCalls.add(call);
            if (!held &&
                call.method == 'SystemChrome.setPreferredOrientations') {
              held = true;
              await ready.future;
            }
            return null;
          });
      final pending = showFullscreenSettingsPreview<Object>(
        context: context,
        platform: platform,
        builder: (_) => const Scaffold(body: Text('preview')),
      );
      await tester.pumpWidget(const SizedBox.shrink());
      ready.complete();
      await tester.pumpAndSettle();
      expect(await pending, isNull);
      expect(_orientations(systemCalls), [_landscape, _portrait]);
      expect(_uiModes(systemCalls).last, 'SystemUiMode.edgeToEdge');
    });
  }

  for (final editor in ['double tap', 'control size']) {
    for (final fails in [false, true]) {
      testWidgets(
        'ios $editor editor restores after ${fails ? 'save failure and cancel' : 'save'}',
        (tester) async {
          _view(tester, const Size(844, 390));
          AppLayoutPreferencesService.activeMode = AppLayoutMode.portrait;
          final context = await _host(tester);
          final service = fails
              ? _FailingPreferences()
              : const PlaybackPreferencesService();
          final Future<Object?> pending;
          final Key save;
          if (editor == 'double tap') {
            pending = showDoubleTapRegionsEditor(
              context: context,
              regions: const DoubleTapRegions(),
              service: service,
              platform: AppPlatform.ios,
            );
            save = const Key('save-double-tap-regions');
          } else {
            pending = showPlayerControlSizeEditor(
              context: context,
              scale: 1,
              service: service,
              platform: AppPlatform.ios,
            );
            save = const Key('save-player-control-size');
          }
          await tester.pumpAndSettle();
          await tester.ensureVisible(find.byKey(save));
          await tester.tap(find.byKey(save));
          await tester.pumpAndSettle();
          if (fails) {
            expect(find.byKey(save), findsOneWidget);
            expect(_orientations(systemCalls), [_landscape]);
            Navigator.of(context).pop();
            await tester.pumpAndSettle();
            expect(await pending, isNull);
          } else {
            expect(
              await pending,
              editor == 'double tap' ? isA<DoubleTapRegions>() : 1,
            );
          }
          expect(_orientations(systemCalls), [_landscape, _portrait]);
          expect(_uiModes(systemCalls).last, 'SystemUiMode.edgeToEdge');
        },
      );
    }
  }

  for (final platform in [AppPlatform.macos, AppPlatform.linux]) {
    for (final wasFullscreen in [false, true]) {
      testWidgets(
        '${platform.name} retains desktop window restoration from fullscreen=$wasFullscreen',
        (tester) async {
          final windowCalls = <MethodCall>[];
          const channel = MethodChannel('window_manager');
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(channel, (call) async {
                windowCalls.add(call);
                if (call.method == 'isFullScreen') return wasFullscreen;
                if (call.method == 'isMaximized') return true;
                return null;
              });
          addTearDown(
            () => TestDefaultBinaryMessengerBinding
                .instance
                .defaultBinaryMessenger
                .setMockMethodCallHandler(channel, null),
          );
          final context = await _host(tester);
          final pending = showFullscreenSettingsPreview<int>(
            context: context,
            platform: platform,
            builder: (_) => const Scaffold(body: Text('preview')),
          );
          await tester.pumpAndSettle();
          Navigator.of(context).pop(3);
          await tester.pumpAndSettle();
          expect(await pending, 3);
          expect(windowCalls.map((call) => call.method), [
            'isFullScreen',
            'isMaximized',
            if (!wasFullscreen) 'unmaximize',
            'setFullScreen',
            'setFullScreen',
            if (!wasFullscreen) 'maximize',
          ]);
          expect(
            windowCalls
                .where((call) => call.method == 'setFullScreen')
                .map((call) => call.arguments),
            [
              {'isFullScreen': true},
              {'isFullScreen': wasFullscreen},
            ],
          );
          expect(_orientations(systemCalls), isEmpty);
          expect(_uiModes(systemCalls), isEmpty);
        },
      );
    }
  }

  for (final wasFullscreen in [false, true]) {
    // The Windows preview releases only fullscreen it entered itself.
    testWidgets('Windows preview, fullscreen=$wasFullscreen', (tester) async {
      addTearDown(WindowsFullscreenCoordinator.instance.resetForTesting);
      const windowChannel = MethodChannel('window_manager');
      const experienceChannel = MethodChannel(
        'com.focubili.app/windows_experience',
      );
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final windowCalls = <MethodCall>[];
      final experienceCalls = <MethodCall>[];
      messenger.setMockMethodCallHandler(windowChannel, (call) async {
        windowCalls.add(call);
        return null;
      });
      messenger.setMockMethodCallHandler(experienceChannel, (call) async {
        experienceCalls.add(call);
        return call.method == 'isWindowFullscreen' ? wasFullscreen : true;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(windowChannel, null);
        messenger.setMockMethodCallHandler(experienceChannel, null);
      });

      final context = await _host(tester);
      final pending = showFullscreenSettingsPreview<int>(
        context: context,
        platform: AppPlatform.windows,
        builder: (_) => const Scaffold(body: Text('preview')),
      );
      await tester.pumpAndSettle();
      expect(find.text('preview'), findsOneWidget);
      Navigator.of(context).pop(3);
      await tester.pumpAndSettle();

      expect(await pending, 3);
      expect(experienceCalls.map((call) => call.method), [
        'isWindowFullscreen',
        if (!wasFullscreen) ...['setWindowFullscreen', 'setWindowFullscreen'],
      ]);
      expect(experienceCalls.map((call) => call.arguments), [
        null,
        if (!wasFullscreen) ...[
          {'enabled': true},
          {'enabled': false},
        ],
      ]);
      expect(windowCalls, isEmpty);
      expect(_orientations(systemCalls), isEmpty);
      expect(_uiModes(systemCalls), isEmpty);
    });

    // Concurrent Windows previews keep the same window until both close.
    testWidgets('Windows overlapping previews, fullscreen=$wasFullscreen', (
      tester,
    ) async {
      addTearDown(WindowsFullscreenCoordinator.instance.resetForTesting);
      const windowChannel = MethodChannel('window_manager');
      const experienceChannel = MethodChannel(
        'com.focubili.app/windows_experience',
      );
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final windowCalls = <MethodCall>[];
      final experienceCalls = <MethodCall>[];
      final fullscreenStatus = Completer<bool>();
      messenger.setMockMethodCallHandler(windowChannel, (call) async {
        windowCalls.add(call);
        return null;
      });
      messenger.setMockMethodCallHandler(experienceChannel, (call) async {
        experienceCalls.add(call);
        if (call.method == 'isWindowFullscreen') {
          return fullscreenStatus.future;
        }
        return true;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(windowChannel, null);
        messenger.setMockMethodCallHandler(experienceChannel, null);
      });

      final context = await _host(tester);
      final navigator = Navigator.of(context);
      final first = showFullscreenSettingsPreview<int>(
        context: context,
        platform: AppPlatform.windows,
        builder: (_) => const Scaffold(body: Text('first preview')),
      );
      final second = showFullscreenSettingsPreview<int>(
        context: context,
        platform: AppPlatform.windows,
        builder: (_) => const Scaffold(body: Text('second preview')),
      );
      await tester.pump();
      expect(experienceCalls.single.method, 'isWindowFullscreen');
      fullscreenStatus.complete(wasFullscreen);
      await tester.pumpAndSettle();

      expect(find.text('second preview'), findsOneWidget);
      final entryMethods = [
        'isWindowFullscreen',
        if (!wasFullscreen) 'setWindowFullscreen',
      ];
      expect(experienceCalls.map((call) => call.method), entryMethods);

      navigator.pop(2);
      await tester.pumpAndSettle();
      expect(await second, 2);
      expect(find.text('first preview'), findsOneWidget);
      expect(experienceCalls.map((call) => call.method), entryMethods);

      navigator.pop(1);
      await tester.pumpAndSettle();
      expect(await first, 1);
      expect(experienceCalls.map((call) => call.method), [
        ...entryMethods,
        if (!wasFullscreen) 'setWindowFullscreen',
      ]);
      expect(experienceCalls.map((call) => call.arguments), [
        null,
        if (!wasFullscreen) ...[
          {'enabled': true},
          {'enabled': false},
        ],
      ]);
      expect(windowCalls, isEmpty);
    });
  }

  // A new preview must share the fullscreen session the player recovered.
  testWidgets('Windows player takes over after a preview exit fails', (
    tester,
  ) async {
    const windowChannel = MethodChannel('window_manager');
    const experienceChannel = MethodChannel(
      'com.focubili.app/windows_experience',
    );
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final coordinator = WindowsFullscreenCoordinator.instance;
    final playerToken = Object();
    final windowCalls = <MethodCall>[];
    final experienceCalls = <MethodCall>[];
    var nativeFullscreen = false;
    var allowExit = false;
    messenger.setMockMethodCallHandler(windowChannel, (call) async {
      windowCalls.add(call);
      return null;
    });
    messenger.setMockMethodCallHandler(experienceChannel, (call) async {
      experienceCalls.add(call);
      if (call.method == 'isWindowFullscreen') return nativeFullscreen;
      expectSync(call.method, 'setWindowFullscreen');
      final enabled = (call.arguments as Map)['enabled'] as bool;
      if (!enabled && !allowExit) return false;
      nativeFullscreen = enabled;
      return true;
    });
    addTearDown(() {
      coordinator.resetForTesting();
      messenger.setMockMethodCallHandler(windowChannel, null);
      messenger.setMockMethodCallHandler(experienceChannel, null);
    });

    final context = await _host(tester);
    final navigator = Navigator.of(context);
    final first = showFullscreenSettingsPreview<int>(
      context: context,
      platform: AppPlatform.windows,
      builder: (_) => const Scaffold(body: Text('preview A')),
    );
    await tester.pumpAndSettle();
    expect(find.text('preview A'), findsOneWidget);
    navigator.pop(1);
    await tester.pumpAndSettle();
    expect(await first, 1);
    expect(nativeFullscreen, isTrue);
    expect(experienceCalls.map((call) => call.arguments), [
      null,
      {'enabled': true},
      {'enabled': false},
      {'enabled': false},
    ]);

    experienceCalls.clear();
    expect(await coordinator.acquire(playerToken), isTrue);
    expect(experienceCalls.single.method, 'setWindowFullscreen');
    expect(experienceCalls.single.arguments, {'enabled': true});
    allowExit = true;
    experienceCalls.clear();

    final second = showFullscreenSettingsPreview<int>(
      context: context,
      platform: AppPlatform.windows,
      builder: (_) => const Scaffold(body: Text('preview B')),
    );
    await tester.pumpAndSettle();
    expect(find.text('preview B'), findsOneWidget);
    expect(experienceCalls, isEmpty);
    navigator.pop(2);
    await tester.pumpAndSettle();
    expect(await second, 2);
    expect(experienceCalls, isEmpty);
    expect(nativeFullscreen, isTrue);

    expect(await coordinator.release(playerToken), isTrue);
    expect(experienceCalls.single.method, 'setWindowFullscreen');
    expect(experienceCalls.single.arguments, {'enabled': false});
    expect(nativeFullscreen, isFalse);
    expect(windowCalls, isEmpty);
  });
}
