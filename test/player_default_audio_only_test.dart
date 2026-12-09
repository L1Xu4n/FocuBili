import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:focubili/features/player/player_page.dart';
import 'package:focubili/platform/app_platform.dart';
import 'package:focubili/services/listening_playback_service.dart';
import 'package:focubili/models/video_preview.dart';
import 'package:focubili/services/desktop_playback_source_service.dart';
import 'package:focubili/services/native_playback_service.dart';
import 'package:focubili/services/playback_preferences_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'player_ab_repeat_test.dart'
    show AbOverlay, AbPlayback, abVideo, menu, mountAb, unmountAb;
import 'review_pr24_regression_test.dart' show ReviewOfflineLibrary;

/// Replays the events that a nested player receives from Android's shared channel.
class _OpeningPlayback extends AbPlayback {
  final requests = <bool>[];
  bool failSwitch = false;

  void report(
    PlaybackPhase phase, {
    int cid = 101,
    bool local = false,
    bool restoring = false,
  }) {
    emit(
      PlaybackSnapshot(
        phase: phase,
        sourceIdentity: (bvid: abVideo.bvid, cid: cid, local: local),
        duration: const Duration(minutes: 2),
        position: const Duration(seconds: 20),
        isRestoringPosition: restoring,
        isPlaying: true,
        playRequested: true,
      ),
    );
  }

  @override
  Future<void> openVideo(
    VideoPreview video, {
    VideoPart? part,
    int quality = 64,
    Duration? initialPosition,
    PlaybackCodecPreference? codecPreference,
    bool preferDataSaving = false,
  }) async {
    // The method call is acknowledged before the new item is ready.
    report(PlaybackPhase.ready, cid: 999);
  }

  @override
  Future<void> setAudioOnly(bool enabled) async {
    requests.add(enabled);
    if (failSwitch) throw const DesktopPlaybackSourceException('音轨不可用');
    await super.setAudioOnly(enabled);
  }
}

/// Simulates the desktop backend: it reports transport intent but no source ID.
class _DesktopOpeningPlayback extends Fake
    implements PlaybackService, ListeningPlaybackService {
  final backend = _OpeningPlayback();
  @override
  Stream<PlaybackSnapshot> get states => backend.states;
  @override
  Future<int?> initialize() async => null;
  @override
  Future<SavedPlaybackState?> loadSavedPlaybackState(String bvid) async => null;
  @override
  Future<SystemPlaybackLevels> getSystemPlaybackLevels() =>
      backend.getSystemPlaybackLevels();
  @override
  Future<void> openVideo(
    VideoPreview video, {
    VideoPart? part,
    int quality = 64,
    Duration? initialPosition,
    PlaybackCodecPreference? codecPreference,
    bool preferDataSaving = false,
  }) async {
    backend.emit(
      const PlaybackSnapshot(
        phase: PlaybackPhase.loading,
        playRequested: true,
        duration: Duration(minutes: 2),
      ),
    );
  }

  @override
  Future<void> play() async {
    backend.plays++;
    backend.emit(backend.current.copyWith(playRequested: true));
  }

  @override
  Future<void> pause() => backend.pause();
  @override
  Future<void> setAudioOnly(bool enabled) => backend.setAudioOnly(enabled);
  @override
  Future<void> dispose() => backend.dispose();
}

void main() {
  testWidgets('原生默认听视频只由通道拥有者发起，手动路径不启用自动失败回退', (tester) async {
    const channel = MethodChannel('com.focubili.app/playback');
    final calls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      calls.add(call);
      return null;
    });
    final older = NativePlaybackService();
    final current = NativePlaybackService();
    try {
      await older.enableDefaultAudioOnly();
      await current.enableDefaultAudioOnly();
      await current.setAudioOnly(false);
      expect(calls.map((call) => call.method), [
        'setAudioOnly',
        'setAudioOnly',
      ]);
      expect(calls.map((call) => call.arguments), [
        {'enabled': true, 'restoreVideoOnFailure': true},
        {'enabled': false},
      ]);
    } finally {
      await older.dispose();
      await current.dispose();
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      );
    }
  });

  for (final resumeBeforeReady in [false, true]) {
    testWidgets('桌面空格暂停不取消默认听视频（就绪前继续：$resumeBeforeReady）', (tester) async {
      SharedPreferences.setMockInitialValues({
        PlaybackPreferencesService.defaultAudioOnlyKey: true,
      });
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final playback = _DesktopOpeningPlayback();
      final backend = playback.backend;
      await tester.pumpWidget(
        MaterialApp(
          home: PlayerPage(
            video: abVideo,
            appPlatform: AppPlatform.windows,
            playbackService: playback,
            playerOverlayService: AbOverlay(),
            offlineVideoService: ReviewOfflineLibrary(),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(backend.pauses, 1);
      expect(backend.current.playRequested, isFalse);
      if (resumeBeforeReady) {
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pump();
        expect(backend.plays, 1);
      }
      backend.emit(
        backend.current.copyWith(
          phase: PlaybackPhase.ready,
          isPlaying: resumeBeforeReady,
        ),
      );
      await tester.pumpAndSettle();
      expect(backend.requests, [true]);
      expect(backend.current.audioOnly, isTrue);
      expect(backend.current.playRequested, resumeBeforeReady);
      await unmountAb(tester);
    });
  }

  testWidgets('默认听视频仅在当前媒体就绪后启动一次，手动关闭后不再抢回', (tester) async {
    SharedPreferences.setMockInitialValues({
      PlaybackPreferencesService.defaultAudioOnlyKey: true,
    });
    final playback = _OpeningPlayback();
    await mountAb(tester, playback);
    expect(playback.requests, isEmpty);
    // Even the same BV and CID can belong to a previous route or a local copy.
    playback.report(PlaybackPhase.ready);
    playback.report(PlaybackPhase.loading, local: true);
    playback.report(PlaybackPhase.ready, local: true);
    await tester.pump();
    expect(playback.requests, isEmpty);
    playback.report(PlaybackPhase.loading);
    playback.report(PlaybackPhase.ready, cid: 999);
    playback.report(PlaybackPhase.ready, restoring: true);
    await tester.pump();
    expect(playback.requests, isEmpty);
    playback.report(PlaybackPhase.ready);
    await tester.pumpAndSettle();
    expect(playback.requests, [true]);
    await menu(tester, 'listening-menu-item');
    expect(playback.requests, [true, false]);
    playback.report(PlaybackPhase.loading);
    playback.report(PlaybackPhase.ready);
    await tester.pumpAndSettle();
    expect(playback.requests, [true, false]);
    await unmountAb(tester);
  });

  for (final enabled in [false, true]) {
    testWidgets('默认听视频开关 $enabled：音轨不可用不抛出异步错误或重复切换', (tester) async {
      SharedPreferences.setMockInitialValues(
        enabled ? {PlaybackPreferencesService.defaultAudioOnlyKey: true} : {},
      );
      final playback = _OpeningPlayback()..failSwitch = true;
      await mountAb(tester, playback);
      playback.report(PlaybackPhase.loading);
      playback.report(PlaybackPhase.ready);
      await tester.pumpAndSettle();
      playback.report(PlaybackPhase.ready);
      await tester.pumpAndSettle();
      expect(playback.requests, enabled ? [true] : isEmpty);
      expect(playback.current.audioOnly, isFalse);
      expect(tester.takeException(), isNull);
      await unmountAb(tester);
    });
  }
}
