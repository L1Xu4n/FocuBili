import 'package:flutter_test/flutter_test.dart';
import 'package:focubili/models/video_preview.dart';
import 'package:focubili/services/desktop_playback_source_service.dart';
import 'package:focubili/services/native_playback_service.dart';
import 'package:focubili/services/playback_preferences_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'player_ab_repeat_test.dart'
    show AbPlayback, abVideo, menu, mountAb, unmountAb;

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

/// Simulates Android's asynchronous switch: the method call returns first and
/// the actual failure arrives later through the playback state stream.
class _AsyncFailingAudioPlayback extends _OpeningPlayback {
  @override
  Future<void> setAudioOnly(bool enabled) async {
    requests.add(enabled);
    final before = current;
    emit(
      before.copyWith(
        phase: PlaybackPhase.loading,
        isPlaying: false,
        duration: Duration.zero,
      ),
    );
    if (enabled) {
      emit(
        before.copyWith(
          phase: PlaybackPhase.error,
          audioOnly: true,
          message: '音轨不可用',
        ),
      );
    } else {
      emit(before.copyWith(phase: PlaybackPhase.ready, audioOnly: false));
    }
  }
}

void main() {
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

  testWidgets('自动听视频异步失败后恢复视频、原位置与播放状态', (tester) async {
    SharedPreferences.setMockInitialValues({
      PlaybackPreferencesService.defaultAudioOnlyKey: true,
    });
    final playback = _AsyncFailingAudioPlayback();
    await mountAb(tester, playback);
    playback.report(PlaybackPhase.loading);
    playback.report(PlaybackPhase.ready);
    await tester.pumpAndSettle();
    expect(playback.requests, [true, false]);
    expect(playback.seeks, [const Duration(seconds: 20)]);
    expect(playback.current.audioOnly, isFalse);
    expect(playback.current.isPlaying, isTrue);
    expect(tester.takeException(), isNull);
    await unmountAb(tester);
  });
}
