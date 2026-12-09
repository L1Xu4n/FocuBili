import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:focubili/features/player/player_page.dart';
import 'package:focubili/platform/app_platform.dart';
import 'package:focubili/services/native_playback_service.dart';
import 'package:focubili/services/playback_preferences_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'player_ab_repeat_test.dart' show AbOverlay, abVideo, unmountAb;
import 'review_pr24_regression_test.dart' show ReviewOfflineLibrary;

void main() {
  testWidgets(
    'Android terminal audio failure cannot issue a second Dart-side mode or transport request',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        PlaybackPreferencesService.defaultAudioOnlyKey: true,
      });
      const channel = MethodChannel('com.focubili.app/playback');
      final messenger = tester.binding.defaultBinaryMessenger;
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        // Acknowledgement is deliberately separate from Media3 state delivery.
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      final playback = NativePlaybackService(appPlatform: AppPlatform.android);
      Future<void> report(
        String phase, {
        bool audioOnly = false,
        bool play = true,
      }) async {
        await messenger.handlePlatformMessage(
          channel.name,
          const StandardMethodCodec().encodeMethodCall(
            MethodCall('playbackEvent', {
              'phase': phase,
              'sourceBvid': abVideo.bvid,
              'sourceCid': abVideo.cid,
              'sourceLocal': false,
              'audioOnly': audioOnly,
              'isPlaying': phase == 'ready' && play,
              'playRequested': play,
              'positionMs': 20000,
              'durationMs': 120000,
            }),
          ),
          (_) {},
        );
        await tester.pump();
      }

      await tester.pumpWidget(
        MaterialApp(
          home: PlayerPage(
            video: abVideo,
            appPlatform: AppPlatform.android,
            playbackService: playback,
            playerOverlayService: AbOverlay(),
            offlineVideoService: ReviewOfflineLibrary(),
          ),
        ),
      );
      await tester.pump();
      await report('loading');
      await report('ready');
      final attempts = calls.where((call) => call.method == 'setAudioOnly');
      expect(attempts, hasLength(1));

      await report('loading', audioOnly: true);
      await playback.pause();
      await report('loading', audioOnly: true, play: false);
      final beforeFailure = calls.length;

      // Failure / approval expiry is not always recoverable by native Media3.
      // Dart must not reopen it with old credentials/position/play intent.
      await report('error', audioOnly: true, play: false);
      expect(
        calls
            .skip(beforeFailure)
            .where(
              (call) => {
                'setAudioOnly',
                'seekTo',
                'play',
                'pause',
              }.contains(call.method),
            ),
        isEmpty,
      );

      expect(attempts.single.arguments, {
        'enabled': true,
        'restoreVideoOnFailure': true,
      });
      expect(tester.takeException(), isNull);
      await unmountAb(tester);
    },
  );
}
