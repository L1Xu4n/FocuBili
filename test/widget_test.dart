import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'subscription_compact_ui_test.dart'
    show captureSubscriptionUi, loadBetaReviewFonts;
import 'package:flutter/gestures.dart' show TapGestureRecognizer;
import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:focubili/app.dart';
import 'package:focubili/features/focus/focus_timer_controller.dart';
import 'package:focubili/features/player/player_page.dart';
import 'package:focubili/features/player/widgets/player_subtitle_caption.dart';
import 'package:focubili/features/player/widgets/player_subtitle_preview.dart';
import 'package:focubili/features/player/widgets/player_timeline.dart';
import 'package:focubili/features/player/widgets/player_action_feedback.dart';
import 'package:focubili/features/profile/login_page.dart';
import 'package:focubili/features/profile/user_profile_page.dart';
import 'package:focubili/features/search/search_page.dart';
import 'package:focubili/models/video_preview.dart';
import 'package:focubili/models/app_favorite.dart';
import 'package:focubili/models/focus_session.dart';
import 'package:focubili/core/theme/app_theme.dart';
import 'package:focubili/models/video_note.dart';
import 'package:focubili/models/video_shot_preview.dart';
import 'package:focubili/models/watch_history_entry.dart';
import 'package:focubili/models/learning_list_entry.dart';
import 'package:focubili/models/player_enhancement.dart';
import 'package:focubili/models/playback_preferences.dart';
import 'package:focubili/services/bilibili_service.dart';
import 'package:focubili/services/bilibili_interaction_service.dart';
import 'package:focubili/services/app_theme_mode_service.dart';
import 'package:focubili/services/app_favorites_service.dart';
import 'package:focubili/services/cache_lifecycle.dart';
import 'package:focubili/services/device_status_service.dart';
import 'package:focubili/services/danmaku_preferences_service.dart';
import 'package:focubili/services/live_video_frame_playback_service.dart';
import 'package:focubili/services/native_playback_service.dart';
import 'package:focubili/services/listening_playback_service.dart';
import 'package:focubili/services/player_overlay_service.dart';
import 'package:focubili/services/subtitle_diagnostic_log.dart';
import 'package:focubili/core/theme/app_text_scale.dart';
import 'package:focubili/features/profile/app_text_scale_controller.dart';
import 'package:focubili/services/playback_preferences_service.dart';
import 'package:focubili/services/playback_video_surface.dart';
import 'package:focubili/services/search_history_service.dart';
import 'package:focubili/services/first_launch_service.dart';
import 'package:focubili/services/focus_notification_service.dart';
import 'package:focubili/services/focus_preferences_service.dart';
import 'package:focubili/services/watch_history_service.dart';
import 'package:focubili/services/learning_list_service.dart';
import 'package:focubili/services/video_shot_service.dart';
import 'package:focubili/services/image_resource_cache.dart';
import 'package:focubili/services/video_note_service.dart';
import 'package:focubili/services/windows_fullscreen_coordinator.dart';
import 'package:focubili/services/bilibili_player_enhancement_service.dart';
import 'package:focubili/models/player_overlay_data.dart';
import 'package:focubili/platform/app_platform.dart';
import 'package:focubili/platform/platform_services.dart';

import 'support/checkbox_sweep.dart';

/// 提供可手动推进的时间，让播放器专注测试不必真实等待一分钟。
class _PlayerFocusTestClock {
  /// 创建以指定时刻为起点的播放器专注测试时钟。
  _PlayerFocusTestClock(this.value);

  DateTime value;

  /// 返回当前测试时刻，签名可直接注入专注控制器。
  DateTime call() => value;

  /// 向前推进指定时长，模拟视频持续播放。
  void advance(Duration duration) {
    value = value.add(duration);
  }
}

/// 记录视频详情请求地址并返回固定 JSON，验证服务解析时不依赖真实网络。
class _RecordingJsonRequest {
  Uri? requestedUri;

  /// 保存服务请求的地址，并返回一份最小的公开视频详情响应。
  Future<String> call(Uri uri) async {
    requestedUri = uri;
    if (uri.path == '/x/tag/archive/tags') {
      return '''
        {
          "code": 0,
          "data": [
            {"tag_name": "地理"},
            {"tag_name": "科普"}
          ]
        }
      ''';
    }
    return '''
      {
        "code": 0,
        "message": "0",
        "data": {
          "aid": 116916878313252,
          "bvid": "BV1GJ411x7h7",
          "cid": 137649199,
          "title": "真实接口标题",
          "duration": 213,
          "desc": "这是一段@真实简介\\nhttps://example.com/course！",
          "desc_v2": [
            {"raw_text": "这是一段", "type": 2, "biz_id": 0},
            {"raw_text": "@真实简介", "type": 1, "biz_id": 778899},
            {"raw_text": "\\nhttps://example.com/course！", "type": 2, "biz_id": 0}
          ],
          "pubdate": 1704067200,
          "pic": "http://i0.hdslb.com/main.jpg",
          "owner": {
            "mid": 3546574294616231,
            "name": "真实接口 UP 主",
            "face": "//i0.hdslb.com/avatar.jpg"
          },
          "stat": {
            "view": 120000,
            "danmaku": 321,
            "reply": 45,
            "favorite": 67,
            "coin": 89,
            "share": 12,
            "like": 345
          },
          "pages": [
            {"page": 1, "cid": 137649199, "part": "第一P", "duration": 120},
            {"page": 2, "cid": 137649200, "part": "第二P", "duration": 93}
          ],
          "ugc_season": {
            "id": 9900,
            "title": "独立视频合集",
            "intro": "合集简介",
            "cover": "https://archive.biliimg.com/collection.jpg",
            "mid": 7788,
            "ep_count": 2,
            "sections": [
              {
                "episodes": [
                  {
                    "aid": 123456,
                    "bvid": "BV1GJ411x7h7",
                    "cid": 137649199,
                    "title": "合集第一支视频",
                    "arc": {
                      "pic": "http://i0.hdslb.com/one.jpg",
                      "duration": 213,
                      "pubdate": 1704067200,
                      "stat": {"view": 100, "danmaku": 10}
                    }
                  },
                  {
                    "aid": 654321,
                    "bvid": "BV1Q541167Qg",
                    "cid": 137649300,
                    "title": "合集第二支视频",
                    "arc": {
                      "pic": "http://i0.hdslb.com/two.jpg",
                      "duration": 300,
                      "stat": {"view": 200, "danmaku": 20}
                    }
                  }
                ]
              }
            ]
          }
        }
      }
    ''';
  }
}

/// 为合集切换测试返回第二支完整视频，其他能力保持空结果。
class _CollectionSwitchVideoService implements BilibiliService {
  int lookupRequests = 0;

  /// 返回合集中的第二支完整视频并记录查询次数。
  @override
  Future<VideoPreview> lookupVideo(String input) async {
    lookupRequests += 1;
    return _createSecondCollectionVideo();
  }

  /// 合集切换测试不使用关键词搜索，因此返回空页。
  @override
  Future<VideoSearchPage> searchVideos(
    String keyword, {
    int page = 1,
    VideoSearchFilter filter = const VideoSearchFilter(),
  }) async {
    return VideoSearchPage(
      results: const <VideoSearchResult>[],
      page: page,
      totalPages: page,
    );
  }

  /// 合集切换测试不使用搜索建议，因此返回空列表。
  @override
  Future<List<String>> suggestKeywords(String input) async {
    return const <String>[];
  }
}

/// 为横向拖动组件测试提供一张固定雪碧预览图。
class _FakeVideoShotService implements VideoShotService {
  int requests = 0;

  /// 返回包含两个时间点的固定截图元数据。
  @override
  Future<VideoShotPreview?> loadPreview({
    required String bvid,
    required int cid,
  }) async {
    requests += 1;
    return const VideoShotPreview(
      imageUrls: <String>['https://i0.hdslb.com/test-sprite.jpg'],
      sampleSeconds: <int>[0, 30],
      columns: 2,
      rows: 1,
      frameWidth: 160,
      frameHeight: 90,
    );
  }
}

/// 保持图集传输未完成，用来区分元数据、解码和播放器 seek。
class _PendingVideoShotCache extends ImageResourceCache {
  final pending = Completer<CachedImageBytes>();

  @override
  Future<CachedImageBytes> load(
    String url, {
    Map<String, String> headers = const {},
  }) => pending.future;
}

/// 返回固定关键词搜索 JSON，验证真实搜索结果转换不依赖外网。
class _SearchJsonRequest {
  Uri? requestedUri;

  /// 保存搜索地址，并返回一条带 HTML 高亮标题的视频结果。
  Future<String> call(Uri uri) async {
    requestedUri = uri;
    return '''
      {
        "code": 0,
        "message": "OK",
        "data": {
          "page": 1,
          "numPages": 3,
          "result": [
            {
              "bvid": "BV1GJ411x7h7",
              "title": "学习<em class='keyword'>编程</em>",
              "author": "测试 UP 主",
              "duration": "1:02:03",
              "pic": "//i0.hdslb.com/test.jpg",
              "pubdate": 1704067200,
              "play": 120000,
              "danmaku": 321,
              "episode_count_text": "全12集"
            }
          ]
        }
      }
    ''';
  }
}

/// 返回固定搜索候选 JSON，验证输入建议解析时不依赖真实网络。
class _SuggestionJsonRequest {
  Uri? requestedUri;

  /// 保存候选词地址，并返回两条带重复项的建议用于验证去重。
  Future<String> call(Uri uri) async {
    requestedUri = uri;
    return '''
      {
        "result": {
          "tag": [
            {"value": "星球研究所"},
            {"value": "星球研究所视频"},
            {"value": "星球研究所"}
          ]
        }
      }
    ''';
  }
}

/// 提供听视频开关与后端定时记录，验证真实播放器入口的连接方式。
class _FakeListeningPlaybackService extends _FakePlaybackService
    implements ListeningPlaybackService {
  Duration? timerDuration;

  /// 将后端剩余时间附在状态事件中，验证页面不另建第二个暂停计时器。
  @override
  Stream<PlaybackSnapshot> get states => super.states.map(
    (snapshot) =>
        snapshot.copyWith(sleepTimerRemaining: timerDuration ?? Duration.zero),
  );

  /// 更新模式并推送快照，模拟平台已经切换为音轨。
  @override
  Future<void> setAudioOnly(bool enabled) async {
    audioOnly = enabled;
    _emit();
  }

  /// 保存后端计时参数，不创建第二份真实计时器。
  @override
  Future<void> setSleepTimer(Duration? duration) async {
    timerDuration = duration;
    _emit();
  }
}

class _FakeGuestPlaybackService extends _FakePlaybackService
    implements GuestPlaybackService {
  int guestRequests = 0;
  void emitUnknownSession() => _emit(
    phase: PlaybackPhase.error,
    canContinueAsGuest: true,
    message: '暂时无法读取登录会话，可重试或仅以游客播放本次视频。',
  );
  @override
  Future<void> continueAsGuest() async {
    guestRequests++;
    emitReady();
  }
}

/// 提供无 Android 平台依赖的播放器替身，让组件测试只检查 Flutter 控制层交互。
class _FakePlaybackService
    implements PlaybackService, LiveVideoFramePlaybackService {
  /// 创建用于播放器组件测试的无网络服务替身。
  _FakePlaybackService({
    this.savedState,
    this.savedStateLoader,
    this.rejectQuality = false,
    this.emitReadyOnOpen = true,
    this.emitLoadingDuringSeek = false,
    this.duration = _defaultDuration,
    this.textureId,
    this.frameCapturePath = 'C:\\fake-video-note-frame.jpg',
    this.frameCaptureLoader,
    this.pauseGate,
  });

  final StreamController<PlaybackSnapshot> _states =
      StreamController<PlaybackSnapshot>.broadcast();
  static const Duration _defaultDuration = Duration(minutes: 3, seconds: 32);
  final Duration duration;
  final int? textureId;
  final String? frameCapturePath;
  final Future<String?> Function()? frameCaptureLoader;
  final Future<void> Function()? pauseGate;
  bool _isPlaying = false;
  bool audioOnly = false;
  bool _ended = false;
  Duration _position = Duration.zero;
  double _speed = 1;
  int _quality = 64;
  String? openedBvid;
  int? openedCid;
  int openVideoRequests = 0;
  final List<String> openedBvids = <String>[];
  final List<int> openedCids = <int>[];
  final List<int> openedQualities = <int>[];
  final List<Duration?> openedInitialPositions = <Duration?>[];
  final List<int> selectedQualities = <int>[];
  Completer<void>? retryOpenCompleter;
  final SavedPlaybackState? savedState;
  final Future<SavedPlaybackState?> Function()? savedStateLoader;
  final bool rejectQuality;
  final bool emitReadyOnOpen;
  final bool emitLoadingDuringSeek;
  int pictureInPictureRequests = 0;
  int playRequests = 0;
  int pauseRequests = 0;
  int seekByRequests = 0;
  int seekToRequests = 0;
  final List<(String?, Duration)> seekToIdentities = [];
  int frameCaptureRequests = 0;
  final List<Duration> frameCapturePositions = <Duration>[];
  final List<int?> frameCaptureCids = <int?>[];
  double brightness = 0.5;
  double volume = 0.5;

  /// 把假播放器状态提供给待测播放页面。
  @override
  Stream<PlaybackSnapshot> get states => _states.stream;

  /// 默认返回空纹理；画幅测试可以注入假编号，只验证 Flutter 缩放布局而不播放视频。
  @override
  Future<int?> initialize() async => textureId;

  /// 模拟打开视频完成，记录分P和清晰度，并在需要时等待测试控制的重试请求。
  @override
  Future<void> openVideo(
    VideoPreview video, {
    VideoPart? part,
    int quality = 64,
    Duration? initialPosition,
    PlaybackCodecPreference? codecPreference,
    bool preferDataSaving = false,
  }) async {
    final VideoPart targetPart = part ?? video.initialPart;
    openVideoRequests += 1;
    openedBvid = video.bvid;
    openedCid = targetPart.cid;
    openedBvids.add(video.bvid);
    openedCids.add(targetPart.cid);
    openedQualities.add(quality);
    openedInitialPositions.add(initialPosition);
    final Completer<void>? pendingRetry = retryOpenCompleter;
    if (openVideoRequests > 1 &&
        pendingRetry != null &&
        !pendingRetry.isCompleted) {
      await pendingRetry.future;
    }
    _quality = quality;
    final Duration? effectiveInitialPosition =
        initialPosition ??
        (savedState?.cid == targetPart.cid ? savedState?.position : null);
    if (effectiveInitialPosition != null &&
        effectiveInitialPosition > Duration.zero) {
      _position = effectiveInitialPosition;
    }
    if (emitReadyOnOpen) {
      _emit(restoredPosition: effectiveInitialPosition ?? Duration.zero);
    }
  }

  /// 模拟原生播放器开始播放并推送新状态。
  @override
  Future<void> play() async {
    playRequests += 1;
    if (_ended) {
      _position = Duration.zero;
    }
    _ended = false;
    _isPlaying = true;
    _emit();
  }

  /// 模拟暂停并允许阻塞回包，复现切视频与旧分 P 请求交错完成。
  @override
  Future<void> pause() async {
    pauseRequests += 1;
    _isPlaying = false;
    _emit();
    await pauseGate?.call();
  }

  /// 模拟按相对时长快进或快退，并把位置限制在视频有效范围内。
  @override
  Future<void> seekBy(Duration offset) async {
    seekByRequests += 1;
    if (emitLoadingDuringSeek) {
      _emit(phase: PlaybackPhase.loading);
      await Future<void>.delayed(Duration.zero);
    }
    final int nextMilliseconds =
        (_position.inMilliseconds + offset.inMilliseconds)
            .clamp(0, duration.inMilliseconds)
            .toInt();
    _position = Duration(milliseconds: nextMilliseconds);
    if (_position < duration) {
      _ended = false;
    }
    _emit();
  }

  /// 模拟跳转到给定位置，并把位置限制在视频有效范围内。
  @override
  Future<void> seekTo(Duration position) async {
    seekToRequests += 1;
    seekToIdentities.add((openedBvid, position));
    if (emitLoadingDuringSeek) {
      _emit(phase: PlaybackPhase.loading);
      await Future<void>.delayed(Duration.zero);
    }
    _position = Duration(
      milliseconds: position.inMilliseconds
          .clamp(0, duration.inMilliseconds)
          .toInt(),
    );
    if (_position < duration) {
      _ended = false;
    }
    _emit();
  }

  /// 模拟原生播放器切换倍速并推送新状态。
  @override
  Future<void> setPlaybackSpeed(double speed) async {
    _speed = speed;
    _emit();
  }

  /// 模拟原生播放器切换清晰度并推送新状态。
  @override
  Future<void> selectQuality(int quality) async {
    selectedQualities.add(quality);
    _emit(phase: PlaybackPhase.loading, currentQuality: quality);
    if (!rejectQuality) {
      _quality = quality;
    }
    _emit();
  }

  /// 记录组件是否请求 Android 原生画中画，并在测试中直接返回成功。
  @override
  Future<bool> enterPictureInPicture(double aspectRatio) async {
    pictureInPictureRequests += 1;
    return true;
  }

  /// 记录截图时真实分P和播放位置，并返回测试用的固定本机路径。
  @override
  Future<String?> captureCurrentFrame() async {
    frameCaptureRequests += 1;
    frameCapturePositions.add(_position);
    frameCaptureCids.add(openedCid);
    return frameCaptureLoader == null
        ? frameCapturePath
        : await frameCaptureLoader!();
  }

  @override
  Future<LiveVideoFrame?> captureLiveVideoFrame() async {
    final bvid = openedBvid;
    final cid = openedCid;
    final position = _position;
    final path = await captureCurrentFrame();
    return path == null || bvid == null || cid == null
        ? null
        : LiveVideoFrame(path: path, position: position, bvid: bvid, cid: cid);
  }

  /// 返回测试预先设置的最后观看分P和进度。
  @override
  Future<SavedPlaybackState?> loadSavedPlaybackState(String bvid) async {
    return savedStateLoader == null ? savedState : await savedStateLoader!();
  }

  /// 返回固定亮度和音量，避免组件测试依赖 Android 系统服务。
  @override
  Future<SystemPlaybackLevels> getSystemPlaybackLevels() async {
    return SystemPlaybackLevels(brightness: brightness, volume: volume);
  }

  /// 记录播放器竖向手势设置的测试亮度。
  @override
  Future<void> setScreenBrightness(double value) async {
    brightness = value;
  }

  /// 记录播放器竖向手势设置的测试音量。
  @override
  Future<void> setMediaVolume(double value) async {
    volume = value;
  }

  /// 向测试页面广播指定阶段的假播放器状态，默认模拟可正常播放的就绪状态。
  void _emit({
    PlaybackPhase phase = PlaybackPhase.ready,
    String? message,
    int? currentQuality,
    bool isRestoringPosition = false,
    bool canContinueAsGuest = false,
    Duration restoredPosition = Duration.zero,
  }) {
    _states.add(
      PlaybackSnapshot(
        phase: phase,
        isPlaying: _isPlaying,
        audioOnly: audioOnly,
        position: _position,
        duration: duration,
        speed: _speed,
        currentQuality: currentQuality ?? _quality,
        availableQualities: const <PlaybackQuality>[
          PlaybackQuality(id: 64, label: '高清 720P'),
          PlaybackQuality(id: 32, label: '清晰 480P'),
        ],
        isRestoringPosition: isRestoringPosition,
        canContinueAsGuest: canContinueAsGuest,
        restoredPosition: restoredPosition,
        message: message,
      ),
    );
  }

  /// 向播放器页面推送一条错误快照，供重试按钮相关组件测试使用。
  void emitPlaybackError(String message) {
    _emit(phase: PlaybackPhase.error, message: message);
  }

  /// 向播放器页面推送加载快照，验证加载提示不会暴露可点击的重试入口。
  void emitLoading() {
    _emit(phase: PlaybackPhase.loading, message: '正在准备播放…');
  }

  /// 模拟 Windows 正在恢复历史位置，验证页面会遮住零秒画面但保留底层视频组件。
  void emitRestoringPosition() {
    _emit(
      phase: PlaybackPhase.loading,
      message: '正在恢复上次播放位置…',
      isRestoringPosition: true,
    );
  }

  /// 向播放器页面推送一次就绪快照，供观看记录只在真正可播放后写入的测试使用。
  void emitReady() {
    _emit();
  }

  /// 把播放位置推进到互动节点的指定秒数，并保留当前是否正在播放的状态。
  void emitPosition(Duration position) {
    _position = Duration(
      milliseconds: position.inMilliseconds
          .clamp(0, duration.inMilliseconds)
          .toInt(),
    );
    _emit();
  }

  /// 向播放器页面推送一条完播状态，验证 Flutter 不会自行自动连播下一分P。
  void emitEnded() {
    _ended = true;
    _isPlaying = false;
    _position = duration;
    _emit(phase: PlaybackPhase.ended, message: '播放结束');
  }

  /// 关闭测试使用的状态流，模拟页面离开时释放播放器。
  @override
  Future<void> dispose() => _states.close();
}

/// 模拟能直接提供 Flutter 视频画面的 Windows 播放服务，用于验证桌面专属控件分支。
class _FakeDesktopPlaybackService extends _FakePlaybackService
    implements PlaybackVideoSurface {
  /// 创建不访问 media_kit 或 Windows 插件的桌面播放器替身。
  _FakeDesktopPlaybackService();

  /// 返回固定黑色视频画面，让测试只检查播放器页面如何组合桌面画面与控制层。
  @override
  Widget buildVideoSurface() {
    return const ColoredBox(
      key: Key('fake-desktop-video-surface'),
      color: Colors.black,
    );
  }
}

/// 为播放器互动组件提供内存中的关注、投币、收藏和合集订阅服务。
class _FakePlayerInteractionService extends BilibiliInteractionService {
  bool following = false;
  final Map<int, bool> followingByMid = <int, bool>{};
  final Map<int, bool> collectionSubscribedBySeasonId = <int, bool>{};
  int coinCount = 0;
  int? lastCoinMultiply;
  String? createdFolderTitle;
  bool? createdFolderIsPrivate;
  int? lastFavoriteMediaId;
  bool? lastFavoriteValue;
  Set<int> lastAddedFavoriteMediaIds = <int>{};
  Set<int> lastDeletedFavoriteMediaIds = <int>{};
  List<BilibiliFavoriteFolder> folders = <BilibiliFavoriteFolder>[
    const BilibiliFavoriteFolder(mediaId: 501, title: '学习收藏', mediaCount: 6),
  ];

  /// 返回测试内存中的互动状态。
  @override
  Future<BilibiliInteractionState> loadVideoState({
    required String bvid,
    required int aid,
    required int ownerMid,
  }) async {
    final Set<int> favoriteMediaIds = folders
        .where((BilibiliFavoriteFolder folder) => folder.containsVideo)
        .map((BilibiliFavoriteFolder folder) => folder.mediaId)
        .toSet();
    return BilibiliInteractionState(
      isFollowing: followingByMid[ownerMid] ?? following,
      coinCount: coinCount,
      isFavorited: favoriteMediaIds.isNotEmpty,
      favoriteMediaId: favoriteMediaIds.isEmpty ? null : favoriteMediaIds.first,
      favoriteMediaIds: favoriteMediaIds,
    );
  }

  /// 返回指定作者在测试内存中的独立关注状态。
  @override
  Future<bool> loadFollowingState(int mid) async {
    return followingByMid[mid] ?? false;
  }

  /// 记录播放器作者卡发出的关注或取消关注操作。
  @override
  Future<void> setFollowing({required int mid, required bool following}) async {
    followingByMid[mid] = following;
    this.following = following;
  }

  /// 返回该合集在测试内存中的订阅状态，默认未订阅。
  @override
  Future<bool> loadCollectionSubscribedState(int seasonId) async {
    return collectionSubscribedBySeasonId[seasonId] ?? false;
  }

  /// 按合集编号记录订阅或取消订阅操作。
  @override
  Future<void> setCollectionSubscribed({
    required int seasonId,
    required bool subscribe,
  }) async {
    collectionSubscribedBySeasonId[seasonId] = subscribe;
  }

  /// 允许测试账号写入，省去读取实际账号偏好。
  @override
  Future<void> ensureAccountWritable() async {}

  /// 记录用户在投币面板中选择的硬币数量。
  @override
  Future<void> addCoin({required int aid, int multiply = 1}) async {
    lastCoinMultiply = multiply;
    coinCount += multiply;
  }

  /// 返回测试准备的收藏夹列表。
  @override
  Future<List<BilibiliFavoriteFolder>> loadFavoriteFolders({
    required int aid,
  }) async {
    return folders;
  }

  /// 记录新收藏夹名称并返回固定目录编号。
  @override
  Future<BilibiliFavoriteFolder> createFavoriteFolder({
    required String title,
    bool isPrivate = false,
  }) async {
    createdFolderTitle = title;
    createdFolderIsPrivate = isPrivate;
    return BilibiliFavoriteFolder(mediaId: 999, title: title);
  }

  /// 记录视频最终加入或移出的收藏夹编号。
  @override
  Future<void> setFavoriteFolder({
    required int aid,
    required int mediaId,
    required bool favorited,
  }) async {
    lastFavoriteMediaId = mediaId;
    lastFavoriteValue = favorited;
  }

  /// 记录一次多收藏夹提交中的新增和移除编号。
  @override
  Future<void> setFavoriteFolders({
    required int aid,
    Iterable<int> addMediaIds = const <int>[],
    Iterable<int> deleteMediaIds = const <int>[],
  }) async {
    lastAddedFavoriteMediaIds = addMediaIds.toSet();
    lastDeletedFavoriteMediaIds = deleteMediaIds.toSet();
  }
}

/// 为播放器组件测试提供固定章节和互动剧情，不访问真实 B 站接口。
class _FakePlayerEnhancementService
    implements BilibiliPlayerEnhancementService {
  /// 创建可配置元数据、起始节点和分支节点的播放器增强替身。
  _FakePlayerEnhancementService({
    required this.metadata,
    this.initialNode,
    this.branchNode,
  });

  final PlayerEnhancementMetadata metadata;
  final InteractiveVideoNode? initialNode;
  final InteractiveVideoNode? branchNode;
  final List<int?> requestedEdgeIds = <int?>[];

  /// 返回测试预先设置的章节和互动入口信息。
  @override
  Future<PlayerEnhancementMetadata> loadMetadata({
    required String bvid,
    required int cid,
  }) async {
    return metadata;
  }

  /// 根据 edge_id 返回起始或后续剧情节点，并记录播放器请求。
  @override
  Future<InteractiveVideoNode> loadInteractiveNode({
    required String bvid,
    required int graphVersion,
    int? edgeId,
  }) async {
    requestedEdgeIds.add(edgeId);
    final InteractiveVideoNode? node = edgeId == null
        ? initialNode
        : branchNode;
    if (node == null) {
      throw const PlayerEnhancementException('测试没有准备互动节点。');
    }
    return node;
  }
}

/// 记录播放器请求的观看历史，避免组件测试依赖 SharedPreferences 真正写入磁盘。
class _RecordingWatchHistoryService extends WatchHistoryService {
  /// 创建只把写入内容保存在内存中的观看记录服务替身。
  _RecordingWatchHistoryService();

  final List<WatchHistoryEntry> recordedEntries = <WatchHistoryEntry>[];

  /// 保存一份传入的记录副本，并返回当前测试可检查的内存记录列表。
  @override
  Future<List<WatchHistoryEntry>> record(WatchHistoryEntry entry) async {
    recordedEntries.add(entry);
    return List<WatchHistoryEntry>.unmodifiable(recordedEntries);
  }
}

/// 为全屏播放器测试提供稳定的电量读数，避免组件测试依赖真实 Android 电池。
class _FakeDeviceStatusService implements DeviceStatusService {
  /// 创建返回固定电量和网络类型的设备状态服务替身。
  const _FakeDeviceStatusService(
    this.batteryPercent, {
    this.networkType = DeviceNetworkType.wifi,
  });

  final int? batteryPercent;
  final DeviceNetworkType networkType;

  /// 返回构造时传入的电量百分比，不访问任何原生方法通道。
  @override
  Future<int?> loadBatteryPercent() async => batteryPercent;

  /// 返回构造时传入的网络类型，不读取 Android 连接信息。
  @override
  Future<DeviceNetworkType> loadNetworkType() async => networkType;

  @override
  Future<DeviceNetworkStatus> loadNetworkStatus() async =>
      DeviceNetworkStatus.fromLegacyType(networkType);
}

/// 为播放器组件测试提供固定字幕轨道和条目，不访问 Android 通道或真实字幕地址。
class _FakePlayerOverlayService implements PlayerOverlayService {
  /// 创建可配置字幕、弹幕结果或延迟弹幕加载函数的本地服务替身。
  _FakePlayerOverlayService({
    required this.tracksResult,
    required this.cuesResult,
    this.danmakuResult = const DanmakuSegmentLoadResult.empty(),
    this.danmakuLoader,
    this.tracksLoader,
    this.cuesLoader,
  });

  final SubtitleTrackLoadResult tracksResult;
  final SubtitleCueLoadResult cuesResult;
  final Future<SubtitleTrackLoadResult> Function(int cid)? tracksLoader;
  final Future<SubtitleCueLoadResult> Function(int cid, String trackId)?
  cuesLoader;
  final List<int> subtitleTrackRequests = <int>[];
  final List<(String, int)> subtitleTrackIdentities = [];
  final List<int> subtitleCueRequests = <int>[];
  final List<(String, int)> subtitleCueIdentities = [];
  final List<String> subtitleCueTrackIds = [];
  final DanmakuSegmentLoadResult danmakuResult;
  final Future<DanmakuSegmentLoadResult> Function(int segmentIndex)?
  danmakuLoader;
  final List<int> danmakuSegmentRequests = <int>[];

  /// 返回测试配置的字幕轨道列表，不接触登录会话或网络。
  @override
  Future<SubtitleTrackLoadResult> loadSubtitleTracks({
    required String bvid,
    required int cid,
  }) async {
    subtitleTrackRequests.add(cid);
    subtitleTrackIdentities.add((bvid, cid));
    return tracksLoader == null ? tracksResult : await tracksLoader!(cid);
  }

  /// 返回测试配置的字幕条目，不接触临时字幕地址或 Cookie。
  @override
  Future<SubtitleCueLoadResult> loadSubtitleCues({
    required String bvid,
    required int cid,
    required String trackId,
  }) async {
    subtitleCueRequests.add(cid);
    subtitleCueIdentities.add((bvid, cid));
    subtitleCueTrackIds.add(trackId);
    return cuesLoader == null ? cuesResult : await cuesLoader!(cid, trackId);
  }

  /// 记录段号并返回即时或延迟结果，用于覆盖正常加载与网络晚到两种弹幕场景。
  @override
  Future<DanmakuSegmentLoadResult> loadDanmakuSegment({
    required String bvid,
    required int cid,
    required int segmentIndex,
  }) async {
    danmakuSegmentRequests.add(segmentIndex);
    if (danmakuLoader != null) {
      return danmakuLoader!(segmentIndex);
    }
    return danmakuResult;
  }
}

/// 创建包含两个分P的固定视频，供播放器多P切换组件测试使用。
VideoPreview _createMultiPartVideo() {
  return const VideoPreview(
    bvid: 'BV1GJ411x7h7',
    cid: 137649199,
    title: '多P测试视频',
    ownerName: '焦点哔哩',
    duration: Duration(minutes: 2),
    parts: <VideoPart>[
      VideoPart(
        pageNumber: 1,
        cid: 137649199,
        title: '第一P',
        duration: Duration(minutes: 2),
      ),
      VideoPart(
        pageNumber: 2,
        cid: 137649200,
        title: '第二P',
        duration: Duration(minutes: 3),
      ),
    ],
  );
}

/// 创建带超长分P标题的测试视频，验证折叠和展开选集不会产生布局异常。
VideoPreview _createLongPartTitleVideo() {
  return const VideoPreview(
    bvid: 'BV1GJ411x7h7',
    cid: 137649199,
    title: '超长分P标题测试视频',
    ownerName: '焦点哔哩',
    parts: <VideoPart>[
      VideoPart(
        pageNumber: 1,
        cid: 137649199,
        title: '这一条非常非常长的分P标题用于验证在按钮内部超过两行后能够竖向循环显示并且不会造成布局溢出',
        duration: Duration(minutes: 2),
      ),
      VideoPart(
        pageNumber: 2,
        cid: 137649200,
        title: '短标题',
        duration: Duration(minutes: 3),
      ),
    ],
  );
}

/// 创建会触发全屏标题滚动分支的超长标题视频。
VideoPreview _createLongTitleVideo() {
  return const VideoPreview(
    bvid: 'BV1GJ411x7h7',
    cid: 137649199,
    title: 'J26最新版，包含所有干货！七天就能从小白到大神！少走99%的弯路！存下吧！很难找全的！',
    ownerName: '焦点哔哩',
    parts: <VideoPart>[
      VideoPart(
        pageNumber: 1,
        cid: 137649199,
        title: '超长标题测试',
        duration: Duration(minutes: 3),
      ),
    ],
  );
}

/// 创建同时具有两个分P和两支独立合集视频的测试详情，用于验证概念不会混淆。
VideoPreview _createCollectionVideo() {
  return VideoPreview(
    aid: 123456,
    bvid: 'BV1GJ411x7h7',
    cid: 137649199,
    title: '合集中的当前视频',
    ownerName: '合集UP主',
    ownerMid: 7,
    description: '这是一段视频简介。',
    stats: const VideoStats(
      viewCount: 120000,
      danmakuCount: 321,
      likeCount: 345,
      coinCount: 89,
      favoriteCount: 67,
      shareCount: 12,
    ),
    collection: VideoCollection(
      id: 900,
      title: '山河合集',
      ownerMid: 7,
      totalCount: 8,
      entries: <VideoCollectionEntry>[
        VideoCollectionEntry(
          bvid: 'BV1GJ411x7h7',
          cid: 137649199,
          title: '合集第一支视频',
          thumbnailUrl: '',
          duration: const Duration(minutes: 2),
          publishedAt: DateTime(2024, 1, 2),
        ),
        VideoCollectionEntry(
          bvid: 'BV1Q541167Qg',
          cid: 137649300,
          title: '合集第二支视频',
          thumbnailUrl: '',
          duration: const Duration(minutes: 3),
          publishedAt: DateTime(2024, 1, 3),
        ),
        ...List<VideoCollectionEntry>.generate(
          6,
          (int index) => VideoCollectionEntry(
            bvid: 'BV1TestLong${index + 3}',
            cid: 137649301 + index,
            title: '合集第${index + 3}支视频',
            thumbnailUrl: '',
            duration: Duration(minutes: index + 4),
            publishedAt: DateTime(2024, 1, index + 4),
          ),
        ),
      ],
    ),
    parts: <VideoPart>[
      const VideoPart(
        pageNumber: 1,
        cid: 137649199,
        title: '第一P',
        duration: Duration(minutes: 1),
      ),
      const VideoPart(
        pageNumber: 2,
        cid: 137649200,
        title: '第二P',
        duration: Duration(minutes: 1),
      ),
    ],
  );
}

/// 创建合集第二支完整视频，使页面可在同一播放器内切换并返回第一支。
VideoPreview _createSecondCollectionVideo() {
  final VideoCollection collection = _createCollectionVideo().collection!;
  return VideoPreview(
    aid: 654321,
    bvid: 'BV1Q541167Qg',
    cid: 137649300,
    title: '合集第二支完整视频',
    ownerName: '合集UP主',
    ownerMid: 7,
    collection: collection,
    duration: const Duration(minutes: 3),
    parts: const <VideoPart>[
      VideoPart(
        pageNumber: 1,
        cid: 137649300,
        title: '第二支视频第一P',
        duration: Duration(minutes: 3),
      ),
    ],
  );
}

/// 验证应用能够显示首页、搜索入口和底部一级导航。
/// 创建旗标回归用的笔记，并允许指定分 P 或 BV 身份。
VideoNote _flagNote(
  String id,
  int seconds, {
  int cid = 137649199,
  String bvid = 'BV1GJ411x7h7',
}) => VideoNote(
  id: id,
  bvid: bvid,
  videoTitle: '测试视频',
  ownerName: 'UP',
  partCid: cid,
  partPageNumber: 1,
  partTitle: '分 P',
  title: id,
  body: '$id 正文',
  createdAt: DateTime(2026),
  updatedAt: DateTime(2026),
  position: Duration(seconds: seconds),
);

/// 控制首次读取的返回顺序，模拟旧分 P 的结果迟到。
class _DelayedFlagNotes extends VideoNoteService {
  final first = Completer<List<VideoNote>>();
  int calls = 0;

  /// 第一轮等待手动释放，后续请求立即返回当前本机列表。
  @override
  Future<List<VideoNote>> loadNotesForVideo(String bvid) {
    if (++calls == 1) return first.future;
    return super.loadNotesForVideo(bvid);
  }
}

class _DelayedWriteNotes extends VideoNoteService {
  Completer<void>? saveGate;
  int saveRequests = 0;

  @override
  Future<void> saveNote(VideoNote note) async {
    saveRequests++;
    await saveGate?.future;
    await super.saveNote(note);
  }
}

/// Set the view metrics the app actually sees, not just the render surface.
void _setPlayerPortraitViewport(WidgetTester tester, Size size) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
}

/// 注册播放器已有功能及笔记旗标的必要回归。
void main() {
  Future<void> openPlayerTools(WidgetTester tester) async {
    final trigger = find.byKey(const Key('more-settings-menu'));
    if (trigger.hitTestable().evaluate().isEmpty) {
      await tester.tap(find.byKey(const Key('player-surface')).first);
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
    }
    expect(trigger.hitTestable(), findsOneWidget);
    await tester.tap(trigger);
    await tester.pumpAndSettle();
  }

  Future<void> tapPlayerTool(WidgetTester tester, String key) async {
    final item = find.byKey(Key(key));
    await tester.ensureVisible(item);
    await tester.tap(item);
  }

  /// 进入时读取已有标记，点击单笔记只打开正文，跨实例增删后及时更新。
  testWidgets('笔记旗标进入即显示点击不seek并随增删刷新', (tester) async {
    final service = _FakePlaybackService();
    final notes = VideoNoteService();
    await notes.saveNote(_flagNote('已有笔记', 42));
    await notes.saveNote(_flagNote('异分P', 10, cid: 137649200));
    await notes.saveNote(_flagNote('异BV', 20, bvid: 'BVother'));
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          interactionService: _FakePlayerInteractionService(),
          video: _createCollectionVideo(),
          playbackService: service,
          videoNoteService: notes,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('player-note-flag-42')), findsOneWidget);
    expect(find.byIcon(Icons.flag_rounded), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('player-note-flag-hit-0')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('note-title-field')))
          .controller!
          .text,
      '已有笔记',
    );
    expect(service.seekToRequests, 0);
    await VideoNoteService().saveNote(_flagNote('新增笔记', 100));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('player-note-flag-100')), findsOneWidget);
    await VideoNoteService().deleteNote('新增笔记');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('player-note-flag-100')), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  /// 取消同时间点列表保留当前输入，选中后先保存草稿再载入已有笔记。
  testWidgets('笔记旗标选择取消及打开均保护未保存草稿', (tester) async {
    final service = _FakePlaybackService();
    final notes = VideoNoteService();
    await notes.saveNote(_flagNote('同秒A', 42));
    await notes.saveNote(_flagNote('同秒B', 42));
    _setPlayerPortraitViewport(tester, const Size(920, 2000));
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          interactionService: _FakePlayerInteractionService(),
          video: _createCollectionVideo(),
          playbackService: service,
          videoNoteService: notes,
          appPlatform: AppPlatform.linux,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('player-note-flag-hit-0')));
    await tester.pumpAndSettle();
    expect(find.text('选择笔记'), findsOneWidget);
    expect(find.semantics.byLabel('选择笔记'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('choose-note-同秒A')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('park-video-notes-barrier')), findsNothing);
    expect(find.semantics.byLabel('时间点笔记'), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('note-body-field')),
      '当前尚未保存的草稿',
    );
    await tester.tap(find.byKey(const ValueKey('player-note-flag-hit-0')));
    await tester.pump();
    await tester.tap(find.text('关闭'));
    await tester.pump();
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('note-body-field')))
          .controller!
          .text,
      '当前尚未保存的草稿',
    );
    await tester.tap(find.byKey(const ValueKey('player-note-flag-hit-0')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('choose-note-同秒B')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('note-title-field')))
          .controller!
          .text,
      '同秒B',
    );
    expect(
      (await notes.loadNotes()).firstWhere((note) => note.id == '同秒A').body,
      '当前尚未保存的草稿',
    );
    expect(service.seekToRequests, 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  /// 切 P 后先清空旧标记，旧请求迟到也不能覆盖新分 P。
  testWidgets('笔记旗标切分P隔离旧异步请求并持久关闭', (tester) async {
    final service = _FakePlaybackService();
    final notes = _DelayedFlagNotes();
    await notes.saveNote(_flagNote('第二P笔记', 80, cid: 137649200));
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          interactionService: _FakePlayerInteractionService(),
          video: _createCollectionVideo(),
          playbackService: service,
          videoNoteService: notes,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('next-part-button')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('player-note-flag-80')), findsOneWidget);
    notes.first.complete([_flagNote('旧分P', 42)]);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('player-note-flag-80')), findsOneWidget);
    expect(find.byKey(const ValueKey('player-note-flag-42')), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await const PlaybackPreferencesService().saveShowNoteTimeMarkers(false);
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          interactionService: _FakePlayerInteractionService(),
          video: _createCollectionVideo(),
          playbackService: _FakePlaybackService(),
          videoNoteService: notes,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(PlayerNoteFlags), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  /// 每项组件测试从空白本机偏好开始，避免网络清晰度选择跨用例泄漏。
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    // 默认账号调用使用内存安全容器，业务替身仍可单独提供登录会话。
    FlutterSecureStorage.setMockInitialValues(<String, String>{});
  });

  /// 验证公开详情服务能解析 BV 号、大编号、UP 主、时长和多P列表。
  test('公开视频详情服务能解析 BV 链接和大编号', () async {
    final _RecordingJsonRequest requester = _RecordingJsonRequest();
    final BilibiliVideoInfoService service = BilibiliVideoInfoService(
      requestJson: requester.call,
    );

    final VideoPreview video = await service.lookupVideo(
      'https://www.bilibili.com/video/BV1GJ411x7h7/',
    );

    expect(requester.requestedUri?.host, 'api.bilibili.com');
    expect(requester.requestedUri?.queryParameters['bvid'], 'BV1GJ411x7h7');
    expect(video.cid, 137649199);
    expect(video.title, '真实接口标题');
    expect(video.ownerName, '真实接口 UP 主');
    expect(video.duration, const Duration(seconds: 120));
    expect(video.parts.length, 2);
    expect(video.parts.last.title, '第二P');
    expect(video.aid, 116916878313252);
    expect(video.ownerMid, 3546574294616231);
    expect(video.description, '这是一段@真实简介\nhttps://example.com/course！');
    expect(video.descriptionSegments, hasLength(5));
    expect(video.descriptionSegments[1].text, '@真实简介');
    expect(video.descriptionSegments[1].mentionedMid, 778899);
    expect(video.descriptionSegments[3].text, 'https://example.com/course');
    expect(video.descriptionSegments[3].linkUri?.host, 'example.com');
    expect(video.descriptionSegments.last.text, '！');
    expect(
      video.thumbnailUrl,
      'https://i0.hdslb.com/main.jpg@320w_200h_1c.webp',
    );
    expect(video.stats.viewCount, 120000);
    expect(video.collection?.title, '独立视频合集');
    expect(video.collection?.entries, hasLength(2));
    expect(video.collection?.entries.last.bvid, 'BV1Q541167Qg');
    expect(video.tags, isEmpty);
    expect(requester.requestedUri?.path, '/x/web-interface/wbi/view');
    expect(await service.loadVideoTags(video.bvid), <String>['地理', '科普']);
    expect(
      video.collection?.entries.last.thumbnailUrl,
      'https://i0.hdslb.com/two.jpg@320w_200h_1c.webp',
    );
  });

  /// 验证详情直达仍要求输入 BV 号，避免把关键词误当成视频编号。
  test('详情直达要求有效 BV 号', () async {
    final BilibiliVideoInfoService service = BilibiliVideoInfoService();

    await expectLater(
      service.lookupVideo('焦点哔哩'),
      throwsA(isA<BilibiliLookupException>()),
    );
  });

  /// 验证关键词搜索会请求视频搜索端点，并解析标题、时长和封面地址。
  test('关键词可以返回真实视频搜索结果', () async {
    final _SearchJsonRequest requester = _SearchJsonRequest();
    final BilibiliVideoInfoService service = BilibiliVideoInfoService(
      requestJson: requester.call,
    );

    final VideoSearchPage resultPage = await service.searchVideos('编程');
    final List<VideoSearchResult> results = resultPage.results;

    expect(requester.requestedUri?.path, '/x/web-interface/wbi/search/type');
    expect(requester.requestedUri?.queryParameters['keyword'], '编程');
    expect(results, hasLength(1));
    expect(results.single.title, '学习编程');
    expect(
      results.single.duration,
      const Duration(hours: 1, minutes: 2, seconds: 3),
    );
    expect(
      results.single.thumbnailUrl,
      'https://i0.hdslb.com/test.jpg@320w_200h_1c.webp',
    );
    expect(results.single.playCount, 120000);
    expect(results.single.danmakuCount, 321);
    expect(results.single.episodeCountText, '全12集');
    expect(resultPage.totalPages, 3);
  });

  /// 验证下一页、排序、日期、时长和分区都会转换成真实搜索参数。
  test('关键词搜索支持分页和筛选参数', () async {
    final _SearchJsonRequest requester = _SearchJsonRequest();
    final BilibiliVideoInfoService service = BilibiliVideoInfoService(
      requestJson: requester.call,
    );

    final VideoSearchPage resultPage = await service.searchVideos(
      '星球研究所',
      page: 2,
      filter: const VideoSearchFilter(
        order: VideoSearchOrder.newest,
        publishedRange: VideoPublishedRange.lastWeek,
        durationRange: VideoDurationRange.tenToThirtyMinutes,
        categoryId: 36,
        categoryLabel: '知识',
      ),
    );

    final Map<String, String> query = requester.requestedUri!.queryParameters;
    expect(query['page'], '2');
    expect(query['order'], 'pubdate');
    expect(query['duration'], '2');
    expect(query['tids'], '36');
    expect(query['pubtime_begin_s'], isNotNull);
    expect(query['pubtime_end_s'], isNotNull);
    expect(resultPage.page, 2);
  });

  /// 验证搜索候选会读取 B 站建议接口并按原顺序删除重复文字。
  test('搜索输入可以返回候选词', () async {
    final _SuggestionJsonRequest requester = _SuggestionJsonRequest();
    final BilibiliVideoInfoService service = BilibiliVideoInfoService(
      requestJson: requester.call,
    );

    final List<String> suggestions = await service.suggestKeywords('星球');

    expect(requester.requestedUri?.host, 's.search.bilibili.com');
    expect(requester.requestedUri?.queryParameters['term'], '星球');
    expect(suggestions, <String>['星球研究所', '星球研究所视频']);
  });

  /// 验证没有保存外观偏好时，根组件默认跟随系统并正常显示首页。
  testWidgets('新框架首页可以正常启动', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      FirstLaunchService.agreementAcceptedKey: true,
      FirstLaunchService.loginGuideShownKey: true,
    });
    await tester.pumpWidget(const FocuBiliApp());
    await tester.pumpAndSettle();

    final MaterialApp app = tester.widget<MaterialApp>(
      find.byType(MaterialApp),
    );
    expect(app.locale, const Locale('zh', 'CN'));
    expect(app.themeMode, ThemeMode.system);
    expect(find.text('焦点哔哩'), findsWidgets);
    expect(find.text('今天要学点什么？'), findsOneWidget);
    expect(find.byKey(const Key('home-start-search')), findsOneWidget);
    expect(find.byKey(const Key('mobile-bottom-nav')), findsOneWidget);
    expect(find.text('首页'), findsWidgets);
    expect(find.text('我的'), findsWidgets);
  });

  /// 验证根组件启动时恢复本机深色选择，而不是每次强制跟随系统。
  testWidgets('应用根组件恢复已保存的深色模式', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      FirstLaunchService.agreementAcceptedKey: true,
      FirstLaunchService.loginGuideShownKey: true,
    });
    await const AppThemeModeService().save(ThemeMode.dark);

    await tester.pumpWidget(const FocuBiliApp());
    await tester.pumpAndSettle();

    final MaterialApp app = tester.widget<MaterialApp>(
      find.byType(MaterialApp),
    );
    expect(app.themeMode, ThemeMode.dark);
  });

  /// 验证 Android 登录页展示官方手机号入口，并允许切换到 Cookie 表单。
  testWidgets('Android 登录页提供官方登录和Cookie入口', (WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: LoginPage(
          platformServices: PlatformServices.forPlatform(AppPlatform.android),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('进入官方手机号登录'), findsOneWidget);
    expect(find.text('密码'), findsOneWidget);
    expect(find.text('Cookie'), findsOneWidget);

    await tester.tap(find.text('Cookie'));
    await tester.pumpAndSettle();
    expect(find.text('使用 Cookie 登录'), findsOneWidget);
    expect(find.text('需要包含 SESSDATA'), findsOneWidget);
    expect(find.text('打开 B 站网页登录'), findsOneWidget);
  });

  testWidgets('Cookie 教程可放大截图并返回原表单', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: LoginPage(
          platformServices: PlatformServices.forPlatform(AppPlatform.windows),
        ),
      ),
    );
    expect(find.text('查看教程'), findsNothing);
    await tester.tap(find.text('Cookie'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'test-input');
    await tester.tap(find.text('查看教程'));
    await tester.pumpAndSettle();
    expect(find.text('Cookie 登录教程'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('放大查看网络选项卡'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('网络选项卡'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('返回登录'), 300);
    await tester.tap(find.text('返回登录'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      'test-input',
    );
    expect(find.text('使用 Cookie 登录'), findsOneWidget);
  });

  /// 验证 Windows 登录页保留扫码和 Cookie，并把不稳定的密码入口明确标记为待开发。
  testWidgets('Windows 登录页提供扫码密码和Cookie入口', (WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: LoginPage(
          platformServices: PlatformServices.forPlatform(AppPlatform.windows),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('打开 B 站扫码登录'), findsOneWidget);
    expect(find.text('扫码'), findsOneWidget);
    expect(find.text('密码'), findsOneWidget);
    expect(find.text('Cookie'), findsOneWidget);

    await tester.tap(find.text('密码'));
    await tester.pumpAndSettle();
    expect(find.text('Windows 密码登录：待开发'), findsOneWidget);
    expect(find.text('密码登录待开发'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, '密码登录待开发'))
          .onPressed,
      isNull,
    );

    await tester.tap(find.text('Cookie'));
    await tester.pumpAndSettle();
    expect(find.text('使用 Cookie 登录'), findsOneWidget);
    expect(find.text('需要包含 SESSDATA'), findsOneWidget);
    expect(find.text('打开 B 站扫码登录'), findsOneWidget);
  });

  /// 验证尚未接入的平台展示安全说明，不误用 Android 登录入口。
  testWidgets('Linux 登录页提供扫码和安全 Cookie 入口', (WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: LoginPage(
          platformServices: PlatformServices.forPlatform(AppPlatform.linux),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Linux 暂不支持账号登录'), findsNothing);
    expect(find.text('打开 B 站扫码登录'), findsWidgets);
    expect(find.text('Cookie'), findsOneWidget);
  });

  /// 验证播放器只在真实就绪后写一次历史，并在切换分P后的下一次就绪更新同一视频。
  testWidgets('播放器就绪后记录观看历史且分P切换后更新', (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1080, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final _FakePlaybackService playbackService = _FakePlaybackService(
      emitReadyOnOpen: false,
    );
    final _RecordingWatchHistoryService historyService =
        _RecordingWatchHistoryService();
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: _createMultiPartVideo(),
          playbackService: playbackService,
          watchHistoryService: historyService,
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(historyService.recordedEntries, isEmpty);
    playbackService.emitLoading();
    playbackService.emitPlaybackError('网络暂时不可用');
    await tester.pump();
    await tester.pump();
    expect(historyService.recordedEntries, isEmpty);

    playbackService.emitReady();
    await tester.pump();
    await tester.pump();
    expect(historyService.recordedEntries, hasLength(1));
    expect(historyService.recordedEntries.single.lastPartPageNumber, 1);
    playbackService.emitReady();
    await tester.pump();
    expect(historyService.recordedEntries, hasLength(1));

    playbackService.emitPlaybackError('线路再次出错');
    playbackService.emitReady();
    await tester.pump();
    await tester.pump();
    expect(historyService.recordedEntries, hasLength(1));

    await tester.tap(find.byKey(const Key('part-2')));
    await tester.pump();
    await tester.pump();
    expect(historyService.recordedEntries, hasLength(1));
    playbackService.emitReady();
    await tester.pump();
    await tester.pump();
    expect(historyService.recordedEntries, hasLength(2));
    expect(historyService.recordedEntries.last.bvid, 'BV1GJ411x7h7');
    expect(historyService.recordedEntries.last.lastPartPageNumber, 2);
    playbackService.emitReady();
    await tester.pump();
    expect(historyService.recordedEntries, hasLength(2));
  });

  /// 验证画面空白处单击只隐藏控制层，不会触发中央播放按钮。
  testWidgets('播放器单击只切换控制层，不直接切换播放状态', (WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: VideoPreview.placeholder(),
          playbackService: _FakePlaybackService(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final Finder controls = find.byKey(const Key('player-controls'));
    final Finder playerSurface = find.byKey(const Key('player-surface'));
    expect(tester.widget<AnimatedOpacity>(controls).opacity, 1);

    final Rect playerBounds = tester.getRect(playerSurface);
    await tester.tapAt(Offset(playerBounds.left + 12, playerBounds.center.dy));
    await tester.pump(const Duration(milliseconds: 400));

    expect(tester.widget<AnimatedOpacity>(controls).opacity, 0);
    expect(find.byTooltip('播放'), findsOneWidget);
  });

  /// 验证桌面键盘可控制播放、五秒跳转、音量和全屏，并由 Esc 退出全屏。
  testWidgets('播放器支持桌面键盘快捷键', (WidgetTester tester) async {
    final _FakePlaybackService service = _FakePlaybackService();
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: VideoPreview.placeholder(),
          playbackService: service,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    expect(service.playRequests, 1);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(service.seekByRequests, 2);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(service.volume, closeTo(0.55, 0.001));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(service.volume, closeTo(0.5, 0.001));

    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.pumpAndSettle();
    expect(find.byTooltip('退出全屏'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byTooltip('进入全屏'), findsOneWidget);
  });

  /// 验证 Windows 桌面视频后端会渲染自身画面，并隐藏当前无法实现的画中画入口。
  testWidgets('桌面播放器隐藏不支持的画中画入口', (WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: VideoPreview.placeholder(),
          playbackService: _FakeDesktopPlaybackService(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('fake-desktop-video-surface')), findsOneWidget);
    expect(find.byKey(const Key('picture-in-picture')), findsNothing);
  });

  /// 验证全屏观看收起控制栏会隐藏鼠标，而打开笔记编辑后仍保留鼠标。
  testWidgets('Windows 全屏控制层收起时隐藏鼠标', (WidgetTester tester) async {
    addTearDown(WindowsFullscreenCoordinator.instance.resetForTesting);
    const MethodChannel experienceChannel = MethodChannel(
      'com.focubili.app/windows_experience',
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(experienceChannel, (MethodCall call) async {
          return call.method == 'setWindowFullscreen' ? true : null;
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(experienceChannel, null);
    });
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: VideoPreview.placeholder(),
          playbackService: _FakeDesktopPlaybackService(),
          appPlatform: AppPlatform.windows,
        ),
      ),
    );
    await tester.pumpAndSettle();

    MouseRegion mouseRegion = tester.widget<MouseRegion>(
      find.byKey(const Key('player-mouse-region')),
    );
    expect(mouseRegion.cursor, MouseCursor.defer);

    await tester.tap(find.byTooltip('进入全屏'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('退出全屏'), findsOneWidget);

    await tester.tapAt(
      tester.getRect(find.byKey(const Key('player-surface'))).center,
    );
    await tester.pump(const Duration(milliseconds: 350));
    expect(
      tester
          .widget<AnimatedOpacity>(find.byKey(const Key('player-controls')))
          .opacity,
      0,
    );
    mouseRegion = tester.widget<MouseRegion>(
      find.byKey(const Key('player-mouse-region')),
    );
    expect(mouseRegion.cursor, SystemMouseCursors.none);

    await tester.tapAt(
      tester.getRect(find.byKey(const Key('player-surface'))).center,
    );
    await tester.pump(const Duration(milliseconds: 350));
    mouseRegion = tester.widget<MouseRegion>(
      find.byKey(const Key('player-mouse-region')),
    );
    expect(mouseRegion.cursor, MouseCursor.defer);

    await tester.tap(find.byKey(const Key('fullscreen-note-button')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('fullscreen-video-notes-panel')),
      findsOneWidget,
    );
    // 点击笔记面板左侧的画面，避免把输入框上的点击误当视频手势。
    final Rect surface = tester.getRect(
      find.byKey(const Key('player-surface')),
    );
    await tester.tapAt(Offset(surface.left + 40, surface.center.dy));
    await tester.pump(const Duration(seconds: 6));
    expect(
      tester
          .widget<MouseRegion>(find.byKey(const Key('player-mouse-region')))
          .cursor,
      MouseCursor.defer,
    );
  });

  const windowChannel = MethodChannel('window_manager');
  const experienceChannel = MethodChannel(
    'com.focubili.app/windows_experience',
  );

  /// 挂载可测试的 Windows 视频表面，等待播放器控件就绪。
  Future<void> mountWindowsFullscreenPlayer(WidgetTester tester) async {
    addTearDown(WindowsFullscreenCoordinator.instance.resetForTesting);
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: VideoPreview.placeholder(),
          playbackService: _FakeDesktopPlaybackService(),
          appPlatform: AppPlatform.windows,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// 验证 Windows 播放器只通过 Runner 进入和退出原生全屏。
  testWidgets('Windows 播放器通过 Runner 进入和退出全屏', (tester) async {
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
      return true;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(windowChannel, null);
      messenger.setMockMethodCallHandler(experienceChannel, null);
    });
    await mountWindowsFullscreenPlayer(tester);

    await tester.tap(find.byTooltip('进入全屏'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('退出全屏'));
    await tester.pumpAndSettle();

    expect(find.byTooltip('进入全屏'), findsOneWidget);
    expect(windowCalls, isEmpty);
    expect(experienceCalls.map((call) => call.method), [
      'setWindowFullscreen',
      'setWindowFullscreen',
    ]);
    expect(experienceCalls.map((call) => call.arguments), [
      {'enabled': true},
      {'enabled': false},
    ]);
  });

  for (final throwsPlatformException in [false, true]) {
    // Both native failure responses must leave the inline controls visible.
    testWidgets('Windows 全屏失败时保持窗口布局（抛出异常=$throwsPlatformException）', (
      tester,
    ) async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(experienceChannel, (call) async {
        calls.add(call);
        if (call.method == 'isWindowFullscreen') return false;
        if (throwsPlatformException) {
          throw PlatformException(code: 'fullscreen_failed');
        }
        return false;
      });
      addTearDown(() {
        WindowsFullscreenCoordinator.instance.resetForTesting();
        messenger.setMockMethodCallHandler(experienceChannel, null);
      });
      await mountWindowsFullscreenPlayer(tester);

      await tester.tap(find.byTooltip('进入全屏'));
      await tester.pumpAndSettle();

      expect(calls.map((call) => call.method), [
        'setWindowFullscreen',
        'isWindowFullscreen',
      ]);
      expect(calls.first.arguments, {'enabled': true});
      expect(find.byTooltip('进入全屏'), findsOneWidget);
      expect(find.byTooltip('退出全屏'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  /// 验证进入全屏失败且原生回滚也未完成时，协调器自动补发退出恢复窗口。
  testWidgets('Windows 全屏进入与回滚双重失败后自动触发恢复', (tester) async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    var unrestoredSnapshot = false;
    messenger.setMockMethodCallHandler(experienceChannel, (call) async {
      calls.add(call);
      if (call.method == 'isWindowFullscreen') return unrestoredSnapshot;
      final enabled = (call.arguments as Map)['enabled'] as bool;
      if (enabled) {
        unrestoredSnapshot = true;
        return false;
      }
      unrestoredSnapshot = false;
      return true;
    });
    addTearDown(() {
      WindowsFullscreenCoordinator.instance.resetForTesting();
      messenger.setMockMethodCallHandler(experienceChannel, null);
    });
    await mountWindowsFullscreenPlayer(tester);

    await tester.tap(find.byTooltip('进入全屏'));
    await tester.pumpAndSettle();

    expect(unrestoredSnapshot, isFalse);
    expect(find.byTooltip('进入全屏'), findsOneWidget);
    expect(find.byTooltip('退出全屏'), findsNothing);
    expect(calls.map((call) => call.method), [
      'setWindowFullscreen',
      'isWindowFullscreen',
      'setWindowFullscreen',
    ]);
    expect(calls.map((call) => call.arguments), [
      {'enabled': true},
      null,
      {'enabled': false},
    ]);
    expect(tester.takeException(), isNull);
  });

  /// 验证进入与回滚双重失败且自动恢复仍失败后，再次进入会强制重进原生全屏。
  testWidgets('Windows 双重失败恢复未完成时再次进入会重新校验原生全屏', (tester) async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    var failEntry = true;
    var allowExit = false;
    messenger.setMockMethodCallHandler(experienceChannel, (call) async {
      calls.add(call);
      if (call.method == 'isWindowFullscreen') return true;
      final enabled = (call.arguments as Map)['enabled'] as bool;
      if (enabled) return !failEntry;
      return allowExit;
    });
    addTearDown(() {
      WindowsFullscreenCoordinator.instance.resetForTesting();
      messenger.setMockMethodCallHandler(experienceChannel, null);
    });
    await mountWindowsFullscreenPlayer(tester);

    await tester.tap(find.byTooltip('进入全屏'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('进入全屏'), findsOneWidget);

    calls.clear();
    failEntry = false;
    await tester.tap(find.byTooltip('进入全屏'));
    await tester.pumpAndSettle();

    expect(find.byTooltip('退出全屏'), findsOneWidget);
    expect(calls.single.method, 'setWindowFullscreen');
    expect(calls.single.arguments, {'enabled': true});

    calls.clear();
    allowExit = true;
    await tester.tap(find.byTooltip('退出全屏'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('进入全屏'), findsOneWidget);
    expect(calls.single.method, 'setWindowFullscreen');
    expect(calls.single.arguments, {'enabled': false});
  });

  for (final throwsPlatformException in [false, true]) {
    // Either native exit failure keeps the fullscreen exit control available.
    testWidgets('Windows 退出全屏失败后可重试（抛出异常=$throwsPlatformException）', (
      tester,
    ) async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(experienceChannel, (call) async {
        calls.add(call);
        if (calls.length != 2) return true;
        if (throwsPlatformException) {
          throw PlatformException(code: 'fullscreen_exit_failed');
        }
        return false;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(experienceChannel, null),
      );
      await mountWindowsFullscreenPlayer(tester);

      await tester.tap(find.byTooltip('进入全屏'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('退出全屏'));
      await tester.pumpAndSettle();

      expect(find.byTooltip('退出全屏'), findsOneWidget);
      expect(find.byTooltip('进入全屏'), findsNothing);
      expect(tester.takeException(), isNull);

      await tester.tap(find.byTooltip('退出全屏'));
      await tester.pumpAndSettle();

      expect(find.byTooltip('进入全屏'), findsOneWidget);
      expect(find.byTooltip('退出全屏'), findsNothing);
      expect(calls.map((call) => call.method), [
        'setWindowFullscreen',
        'setWindowFullscreen',
        'setWindowFullscreen',
      ]);
      expect(calls.map((call) => call.arguments), [
        {'enabled': true},
        {'enabled': false},
        {'enabled': false},
      ]);
    });
  }

  /// 验证播放器销毁后，迟到的原生进入成功会补发退出请求。
  testWidgets('Windows 全屏请求完成前销毁播放器会恢复窗口', (tester) async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final entered = Completer<bool>();
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(experienceChannel, (call) async {
      calls.add(call);
      if ((call.arguments as Map)['enabled'] == true) return entered.future;
      return true;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(experienceChannel, null),
    );
    await mountWindowsFullscreenPlayer(tester);

    await tester.tap(find.byTooltip('进入全屏'));
    await tester.pump();
    expect(calls.single.arguments, {'enabled': true});

    await tester.pumpWidget(const SizedBox.shrink());
    expect(calls, hasLength(1));
    entered.complete(true);
    await tester.pumpAndSettle();

    expect(calls.map((call) => call.method), [
      'setWindowFullscreen',
      'setWindowFullscreen',
    ]);
    expect(calls.map((call) => call.arguments), [
      {'enabled': true},
      {'enabled': false},
    ]);
    expect(tester.takeException(), isNull);
  });

  /// 验证在途退出失败后，播放器销毁时排队的释放会重试。
  testWidgets('Windows 退出全屏在途时销毁播放器会重试失败的退出', (tester) async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final firstExit = Completer<bool>();
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(experienceChannel, (call) async {
      expect(call.method, 'setWindowFullscreen');
      calls.add(call);
      return calls.length == 2 ? await firstExit.future : true;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(experienceChannel, null),
    );
    await mountWindowsFullscreenPlayer(tester);

    await tester.tap(find.byTooltip('进入全屏'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('退出全屏'));
    await tester.pump();
    expect(calls.map((call) => call.arguments), [
      {'enabled': true},
      {'enabled': false},
    ]);

    await tester.pumpWidget(const SizedBox.shrink());
    expect(calls, hasLength(2));
    firstExit.complete(false);
    await tester.pumpAndSettle();

    expect(calls.map((call) => call.arguments), [
      {'enabled': true},
      {'enabled': false},
      {'enabled': false},
    ]);
    expect(tester.takeException(), isNull);
  });

  /// 验证历史位置尚未定位时只遮住画面，定位完成后立即恢复同一个桌面视频表面。
  testWidgets('桌面播放器恢复历史位置时遮住零秒画面', (WidgetTester tester) async {
    final _FakeDesktopPlaybackService service = _FakeDesktopPlaybackService();
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: VideoPreview.placeholder(),
          playbackService: service,
        ),
      ),
    );
    await tester.pumpAndSettle();

    service.emitRestoringPosition();
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const Key('fake-desktop-video-surface')), findsOneWidget);
    expect(
      find.byKey(const Key('player-resume-position-gate')),
      findsOneWidget,
    );

    service.emitReady();
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const Key('fake-desktop-video-surface')), findsOneWidget);
    expect(find.byKey(const Key('player-resume-position-gate')), findsNothing);
  });

  /// 验证竖屏播放器右上角提供常用控制，并会随着详情页上滑连续收起至接近零高度。
  testWidgets('竖屏播放器显示右上角控制并随页面滚动收起', (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(450, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: _createCollectionVideo(),
          playbackService: _FakePlaybackService(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final Finder playerSurface = find.byKey(const Key('player-surface'));
    final Finder pageScroll = find.byKey(const Key('collapsing-player-scroll'));
    final double initialHeight = tester.getSize(playerSurface).height;
    expect(find.byKey(const Key('picture-in-picture')), findsOneWidget);
    expect(find.byKey(const Key('danmaku-toggle')), findsOneWidget);
    expect(find.byKey(const Key('more-settings-menu')), findsOneWidget);

    await tester.drag(pageScroll, const Offset(0, -120));
    await tester.pumpAndSettle();
    expect(tester.getSize(playerSurface).height, lessThan(initialHeight));

    await tester.drag(pageScroll, const Offset(0, -600));
    await tester.pumpAndSettle();
    expect(playerSurface, findsNothing);
    expect(tester.takeException(), isNull);
  });

  /// 实际详情滚动会改变画布高度；可用轨道数不变时必须复用同一规划。
  testWidgets('竖屏上滑时复用弹幕布局缓存', (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(450, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    SharedPreferences.setMockInitialValues(<String, Object>{
      DanmakuPreferencesService.storageKey:
          '{"enabled":true,"laneCount":2,"displayArea":1}',
    });
    final overlay = _FakePlayerOverlayService(
      tracksResult: const SubtitleTrackLoadResult.empty(),
      cuesResult: const SubtitleCueLoadResult.empty(),
      danmakuResult: DanmakuSegmentLoadResult(
        status: DanmakuLoadStatus.available,
        message: '',
        segmentIndex: 1,
        entries: List<DanmakuEntry>.generate(
          120,
          (int index) => DanmakuEntry(
            position: Duration(milliseconds: 1000 + index * 750),
            content: '测试弹幕 $index',
            color: 0xFFFFFF,
            mode: 1,
          ),
        ),
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: _createCollectionVideo(),
          playbackService: _FakePlaybackService(),
          playerOverlayService: overlay,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final Finder canvas = find.byKey(const Key('danmaku-canvas'));
    final dynamic painter = tester.widget<CustomPaint>(canvas).painter;
    final Size initialSize = tester.getSize(canvas);
    final List<dynamic> before = painter.lanePlanner.plan(
      painter.entries,
      initialSize,
      painter.preferences,
    );
    expect(before, isNotEmpty);

    final Finder scroll = find
        .descendant(
          of: find.byKey(const Key('collapsing-player-scroll')),
          matching: find.byType(Scrollable),
        )
        .first;
    tester.state<ScrollableState>(scroll).position.jumpTo(12);
    await tester.pump();
    final Size nextSize = tester.getSize(canvas);
    expect(nextSize.height, lessThan(initialSize.height));
    expect(nextSize.width, initialSize.width);
    final dynamic nextPainter = tester.widget<CustomPaint>(canvas).painter;
    expect(
      nextPainter.lanePlanner.plan(
        nextPainter.entries,
        nextSize,
        nextPainter.preferences,
      ),
      same(before),
    );
    expect(overlay.danmakuSegmentRequests, <int>[1]);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  /// 规划只在实际轨道、宽度、内容或样式改变时失效，缩减轨道仍应安全避让。
  testWidgets('弹幕轨道变化复用文字布局且正确失效', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      DanmakuPreferencesService.storageKey: '{"enabled":true}',
    });
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: VideoPreview.placeholder(),
          playbackService: _FakePlaybackService(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final dynamic painter = tester
        .widget<CustomPaint>(find.byKey(const Key('danmaku-canvas')))
        .painter;
    final dynamic planner = painter.lanePlanner;
    final dynamic prefs = painter.preferences.copyWith(
      fontSize: 20.0,
      displayArea: 1.0,
      laneCount: 6,
    );
    final List<DanmakuEntry> entries = List<DanmakuEntry>.generate(
      8,
      (int index) => DanmakuEntry(
        position: const Duration(seconds: 10),
        content: '测试文字 $index',
        color: 0xFFFFFF,
        mode: 1,
      ),
    );
    final List<dynamic> wide = planner.plan(
      entries,
      const Size(320, 125),
      prefs,
    );
    expect(wide, hasLength(4));
    expect(planner.plan(entries, const Size(320, 130), prefs), same(wide));

    final List<dynamic> narrow = planner.plan(
      entries,
      const Size(320, 63),
      prefs,
    );
    expect(narrow, isNot(same(wide)));
    expect(narrow, hasLength(2));
    expect(narrow.map((item) => item.lane).toSet(), <int>{0, 1});
    for (final dynamic item in narrow) {
      final dynamic previous = wide.firstWhere(
        (old) => identical(old.entry, item.entry),
      );
      expect(item.fillPainter, same(previous.fillPainter));
      expect(item.outlinePainter, same(previous.outlinePainter));
    }

    final List<dynamic> resized = planner.plan(
      entries,
      const Size(300, 63),
      prefs,
    );
    expect(resized, isNot(same(narrow)));
    expect(resized.first.fillPainter, isNot(same(narrow.first.fillPainter)));
    final dynamic changedPrefs = prefs.copyWith(strokeWidth: 0.0);
    final List<dynamic> restyled = planner.plan(
      entries,
      const Size(300, 63),
      changedPrefs,
    );
    expect(restyled, isNot(same(resized)));
    expect(restyled.every((item) => item.outlinePainter == null), isTrue);
    final List<DanmakuEntry> updated = List<DanmakuEntry>.of(entries);
    final List<dynamic> replaced = planner.plan(
      updated,
      const Size(300, 63),
      changedPrefs,
    );
    expect(replaced, isNot(same(restyled)));
    expect(replaced.first.fillPainter, isNot(same(restyled.first.fillPainter)));
    planner.clear();
    expect(
      planner.plan(updated, const Size(300, 63), changedPrefs),
      isNot(same(replaced)),
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  /// 验证画面右侧双击会触发五秒快进手势。
  testWidgets('播放器右侧双击会快进五秒', (WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: VideoPreview.placeholder(),
          playbackService: _FakePlaybackService(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final Rect playerBounds = tester.getRect(
      find.byKey(const Key('player-surface')),
    );
    final Offset rightTap = Offset(
      playerBounds.right - 12,
      playerBounds.center.dy,
    );
    await tester.tapAt(rightTap);
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tapAt(rightTap);
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('0:05 / 3:32'), findsOneWidget);
  });

  /// 验证快进、视频暂停和播放不会切换专注会话的勿扰状态。
  testWidgets('专注播放快进和暂停视频都不切换勿扰', (WidgetTester tester) async {
    const MethodChannel channel = MethodChannel(
      'com.focubili.app/test_player_seek_do_not_disturb',
    );
    final List<bool> doNotDisturbStates = <bool>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (MethodCall call) async {
          if (call.method == 'hasDoNotDisturbAccess') {
            return true;
          }
          if (call.method == 'setFocusDoNotDisturb') {
            doNotDisturbStates.add(
              Map<Object?, Object?>.from(call.arguments as Map)['enabled'] ==
                  true,
            );
            return true;
          }
          return null;
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final SharedPreferences preferences = await SharedPreferences.getInstance();
    final FocusPreferencesService preferencesService = FocusPreferencesService(
      preferencesLoader: () async => preferences,
    );
    await preferencesService.saveDoNotDisturbEnabled(true);
    await preferencesService.markPlayerDoNotDisturbGuideSeen();
    final FocusTimerController focusController = FocusTimerController(
      tickInterval: const Duration(days: 1),
      notificationService: const FocusNotificationService(channel: channel),
      focusPreferencesService: preferencesService,
    );
    addTearDown(focusController.dispose);
    await focusController.initialize();
    final VideoPreview video = VideoPreview.placeholder();
    await focusController.startFocus(
      goal: '验证勿扰切换',
      duration: const Duration(minutes: 25),
      sourceBvid: video.bvid,
      sourcePartCid: video.initialPart.cid,
    );
    final _FakePlaybackService playbackService = _FakePlaybackService(
      emitLoadingDuringSeek: true,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: video,
          playbackService: playbackService,
          focusTimerController: focusController,
          appPlatform: AppPlatform.android,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await playbackService.play();
    await tester.pump();
    doNotDisturbStates.clear();

    final Rect playerBounds = tester.getRect(
      find.byKey(const Key('player-surface')),
    );
    final Offset rightTap = Offset(
      playerBounds.right - 12,
      playerBounds.center.dy,
    );
    await tester.tapAt(rightTap);
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tapAt(rightTap);
    await tester.pump(const Duration(milliseconds: 400));
    expect(playbackService.seekByRequests, 1);
    expect(doNotDisturbStates, isEmpty, reason: '快进加载只是播放器内部过渡，不应把系统勿扰关闭后再开启。');

    await tester.tap(find.byKey(const Key('play-pause-button')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('play-pause-button')));
    await tester.pump();
    expect(doNotDisturbStates, isEmpty);
    await focusController.endFocusEarly();
    await tester.pump();
  });

  /// 验证控制栏菜单不再参与画面双击竞争，并在第一帧建立短动画菜单路由。
  testWidgets('播放器清晰度菜单点击立即打开', (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1080, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: VideoPreview.placeholder(),
          playbackService: _FakePlaybackService(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final PopupMenuButton<int> qualityMenu = tester.widget(
      find.byKey(const Key('quality-menu')),
    );
    expect(
      qualityMenu.popUpAnimationStyle,
      const AnimationStyle(
        duration: Duration(milliseconds: 100),
        reverseDuration: Duration(milliseconds: 80),
        curve: Curves.easeOut,
        reverseCurve: Curves.easeIn,
      ),
    );

    await tester.tap(find.byKey(const Key('quality-menu')));
    await tester.pump();

    expect(find.byKey(const Key('quality-64')), findsOneWidget);
  });

  /// 验证倍速菜单能把用户选择传给原生播放器服务接口。
  testWidgets('播放器可以选择倍速', (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1080, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final _FakePlaybackService service = _FakePlaybackService();
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: VideoPreview.placeholder(),
          playbackService: service,
        ),
      ),
    );
    await tester.pumpAndSettle();

    final PopupMenuButton<double> speedMenu = tester.widget(
      find.byKey(const Key('speed-menu')),
    );
    speedMenu.onSelected!(1.5);
    await tester.pumpAndSettle();

    expect(service._speed, 1.5);
    speedMenu.onSelected!(3);
    await tester.pumpAndSettle();
    expect(service._speed, 3);
  });

  /// 验证学习清单按钮位于“记笔记”左侧，第二次点击会确认并取消本机任务。
  testWidgets('播放器顶部学习清单按钮可确认取消加入', (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1080, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final SharedPreferences preferences = await SharedPreferences.getInstance();
    final LearningListService learningListService = LearningListService(
      preferencesLoader: () async => preferences,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: VideoPreview.placeholder(),
          playbackService: _FakePlaybackService(),
          learningListService: learningListService,
        ),
      ),
    );
    await tester.pumpAndSettle();

    final Finder learningButton = find.byKey(
      const Key('current-video-learning-list-button'),
    );
    final Finder noteButton = find.byKey(const Key('portrait-note-button'));
    final Rect learningBounds = tester.getRect(learningButton);
    final Rect noteBounds = tester.getRect(noteButton);
    expect(learningBounds.center.dy, closeTo(noteBounds.center.dy, 1));
    expect(learningBounds.center.dx, lessThan(noteBounds.center.dx));

    await tester.tap(learningButton);
    await tester.pumpAndSettle();
    expect(await learningListService.loadEntries(), isEmpty);
    await tester.tap(find.widgetWithText(FilledButton, '确认加入'));
    await tester.pumpAndSettle();
    expect(find.text('已加入所选分 P，已有进度已保留'), findsOneWidget);
    expect(find.byKey(const Key('player-floating-notice')), findsNothing);
    expect(
      find.descendant(of: learningButton, matching: find.text('P1 已加入')),
      findsOneWidget,
    );

    await tester.tap(learningButton);
    await tester.pumpAndSettle();
    expect(find.text('当前 P 已在学习清单'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, '取消加入'));
    await tester.pumpAndSettle();

    expect(await learningListService.loadEntries(), isEmpty);
    expect(find.byType(SnackBar), findsOneWidget);
    expect(find.text('已将当前分 P 移出学习清单'), findsOneWidget);
    expect(find.byKey(const Key('player-floating-notice')), findsNothing);
    expect(
      find.descendant(of: learningButton, matching: find.text('加入 P1')),
      findsOneWidget,
    );
  });

  for (final (label, size, scale, stacked) in <(String, Size, double, bool)>[
    ('桌面', const Size(1200, 800), 1, false),
    ('窄屏大字号', const Size(320, 568), 2, true),
  ]) {
    testWidgets('当前 P 已在学习清单：$label 的操作按钮居中', (tester) async {
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final LearningListService learningListService = LearningListService();
      final VideoPreview video = _createLongTitleVideo();
      await learningListService.addVideo(video, part: video.parts.first);
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: PlayerPage(
            video: video,
            playbackService: _FakePlaybackService(),
            learningListService: learningListService,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final Finder learningButton = find.byKey(
        const Key('current-video-learning-list-button'),
      );
      await tester.ensureVisible(learningButton);
      await tester.tap(learningButton);
      await tester.pumpAndSettle();

      final Finder dialog = find.byType(AlertDialog);
      expect(find.text('当前 P 已在学习清单'), findsOneWidget);
      final Finder surface = find.descendant(
        of: dialog,
        matching: find.byWidgetPredicate(
          (widget) => widget is Material && widget.type == MaterialType.card,
        ),
      );
      final double centerX = tester.getCenter(surface).dx;
      final Finder select = find.widgetWithText(TextButton, '选择其他 P');
      final Finder keep = find.widgetWithText(TextButton, '保留');
      final Finder remove = find.widgetWithText(FilledButton, '取消加入');
      final Rect selectRect = tester.getRect(select);
      final Rect keepRect = tester.getRect(keep);
      final Rect removeRect = tester.getRect(remove);
      if (stacked) {
        expect(selectRect.center.dy, lessThan(keepRect.center.dy));
        expect(keepRect.center.dy, lessThan(removeRect.center.dy));
        for (final Rect rect in [selectRect, keepRect, removeRect]) {
          expect(rect.center.dx, closeTo(centerX, 1));
        }
        final Finder scrollable = find.descendant(
          of: dialog,
          matching: find.byType(Scrollable),
        );
        final ScrollPosition position = tester
            .state<ScrollableState>(scrollable)
            .position;
        expect(position.maxScrollExtent, greaterThan(0));
        await tester.drag(scrollable, const Offset(0, -200));
        await tester.pumpAndSettle();
        expect(position.pixels, greaterThan(0));
        expect(tester.getRect(remove), removeRect);
      } else {
        expect(selectRect.center.dy, closeTo(keepRect.center.dy, 1));
        expect(keepRect.center.dy, closeTo(removeRect.center.dy, 1));
        expect(selectRect.center.dx, lessThan(keepRect.center.dx));
        expect(keepRect.center.dx, lessThan(removeRect.center.dx));
        expect((selectRect.left + removeRect.right) / 2, closeTo(centerX, 1));
      }

      await tester.tap(keep);
      await tester.pumpAndSettle();
      expect(dialog, findsNothing);
      expect(
        (await learningListService.loadEntries()).single.partCid,
        video.parts.first.cid,
      );
      await tester.tap(learningButton);
      await tester.pumpAndSettle();
      expect(dialog, findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(dialog, findsNothing);
      expect(
        (await learningListService.loadEntries()).single.partCid,
        video.parts.first.cid,
      );
      expect(tester.takeException(), isNull);
    });
  }

  /// 验证同一视频只有真正加入的分 P 显示已加入，切换分 P 不会复用旧按钮状态。
  testWidgets('播放器学习清单按钮按分P独立显示状态', (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1080, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final SharedPreferences preferences = await SharedPreferences.getInstance();
    final LearningListService learningListService = LearningListService(
      preferencesLoader: () async => preferences,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: _createMultiPartVideo(),
          playbackService: _FakePlaybackService(),
          learningListService: learningListService,
        ),
      ),
    );
    await tester.pumpAndSettle();

    final Finder learningButton = find.byKey(
      const Key('current-video-learning-list-button'),
    );
    await tester.tap(learningButton);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '确认加入'));
    await tester.pumpAndSettle();
    expect(find.text('P1 已加入'), findsOneWidget);

    await tester.tap(find.byKey(const Key('part-2')).first);
    await tester.pumpAndSettle();
    expect(find.text('加入 P2'), findsOneWidget);
    expect(find.text('P2 已加入'), findsNothing);
    final List<LearningListEntry> onlyFirstPart = await learningListService
        .loadEntries();
    expect(onlyFirstPart, hasLength(1));
    expect(onlyFirstPart.single.partCid, 137649199);

    await tester.tap(learningButton);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '确认加入'));
    await tester.pumpAndSettle();
    expect(find.text('P2 已加入'), findsOneWidget);
    expect(await learningListService.loadEntries(), hasLength(2));

    await tester.tap(find.byKey(const Key('part-1')).first);
    await tester.pumpAndSettle();
    expect(find.text('P1 已加入'), findsOneWidget);
  });

  /// 验证已完成任务再次播放时仍保持完成，自动进度保存不能把它降级成学习中。
  testWidgets('播放器不会把已完成学习任务改回学习中', (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1080, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final SharedPreferences preferences = await SharedPreferences.getInstance();
    final LearningListService learningListService = LearningListService(
      preferencesLoader: () async => preferences,
    );
    final VideoPreview video = VideoPreview.placeholder();
    await learningListService.addVideo(video, part: video.initialPart);
    await learningListService.updateStatus(
      video.bvid,
      LearningListStatus.completed,
      partCid: video.initialPart.cid,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: video,
          playbackService: _FakePlaybackService(),
          learningListService: learningListService,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('P1 已完成'), findsOneWidget);
    await tester.tap(find.byKey(const Key('play-pause-button')));
    await tester.pumpAndSettle();

    expect(
      (await learningListService.loadEntries()).single.status,
      LearningListStatus.completed,
    );
    expect(find.text('P1 已完成'), findsOneWidget);
  });

  /// 验证清晰度菜单能把选中的质量编号传给原生播放器。
  testWidgets('播放器可以选择清晰度', (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1080, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final _FakePlaybackService service = _FakePlaybackService();
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: VideoPreview.placeholder(),
          playbackService: service,
        ),
      ),
    );
    await tester.pumpAndSettle();

    final PopupMenuButton<int> qualityMenu = tester.widget(
      find.byKey(const Key('quality-menu')),
    );
    qualityMenu.onSelected!(32);
    await tester.pumpAndSettle();

    expect(service._quality, 32);
    expect(find.byKey(const Key('player-floating-notice')), findsNothing);
  });

  /// 验证 Wi-Fi 默认请求 1080P，而视频只提供较低档时自动降到 720P。
  testWidgets('Wi-Fi 默认清晰度不可用时只向下回退', (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1080, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    SharedPreferences.setMockInitialValues(<String, Object>{});
    const PlaybackPreferencesService preferencesService =
        PlaybackPreferencesService();
    await preferencesService.saveWifiDefaultQuality(
      PreferredPlaybackQuality.p1080,
    );
    final _FakePlaybackService service = _FakePlaybackService();

    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: VideoPreview.placeholder(),
          playbackService: service,
          playbackPreferencesService: preferencesService,
          deviceStatusService: const _FakeDeviceStatusService(
            70,
            networkType: DeviceNetworkType.wifi,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(service.openedQualities, <int>[80]);
    expect(service.selectedQualities, <int>[64]);
    expect(service._quality, 64);
  });

  /// 验证移动网络使用独立的低流量默认清晰度，不沿用 Wi-Fi 选择。
  testWidgets('移动网络使用独立默认清晰度', (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1080, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    SharedPreferences.setMockInitialValues(<String, Object>{});
    const PlaybackPreferencesService preferencesService =
        PlaybackPreferencesService();
    await preferencesService.saveWifiDefaultQuality(
      PreferredPlaybackQuality.p1080,
    );
    await preferencesService.saveMobileDefaultQuality(
      PreferredPlaybackQuality.p480,
    );
    final _FakePlaybackService service = _FakePlaybackService();

    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: VideoPreview.placeholder(),
          playbackService: service,
          playbackPreferencesService: preferencesService,
          deviceStatusService: const _FakeDeviceStatusService(
            70,
            networkType: DeviceNetworkType.mobile,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(service.openedQualities, <int>[32]);
    expect(service.selectedQualities, isEmpty);
  });

  /// 验证服务端回退到原画质时，页面明确提示大会员或账号权限原因。
  testWidgets('高画质切换失败提示检查登录和请求诊断', (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1080, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final _FakePlaybackService service = _FakePlaybackService(
      rejectQuality: true,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: VideoPreview.placeholder(),
          playbackService: service,
        ),
      ),
    );
    await tester.pumpAndSettle();

    final PopupMenuButton<int> qualityMenu = tester.widget(
      find.byKey(const Key('quality-menu')),
    );
    qualityMenu.onSelected!(32);
    await tester.pump();

    expect(find.textContaining('请检查登录状态'), findsOneWidget);
    expect(find.byKey(const Key('player-floating-notice')), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);
  });

  for (final platform in [
    AppPlatform.windows,
    AppPlatform.macos,
    AppPlatform.linux,
    AppPlatform.ios,
  ]) {
    testWidgets('${platform.name} 共用画质提示不声称提供 Android 请求记录或游客入口', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(1080, 2400));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final service = _FakePlaybackService(rejectQuality: true);
      await tester.pumpWidget(
        MaterialApp(
          home: PlayerPage(
            video: _createMultiPartVideo(),
            appPlatform: platform,
            playbackService: service,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final PopupMenuButton<int> menu = tester.widget(
        find.byKey(const Key('quality-menu')),
      );
      menu.onSelected!(32);
      await tester.pump();
      expect(find.textContaining('请检查登录状态'), findsOneWidget);
      expect(find.textContaining('查看请求记录'), findsNothing);
      service._emit(
        phase: PlaybackPhase.error,
        canContinueAsGuest: true,
        message: '网络暂时不可用',
      );
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const Key('continue-playback-as-guest')), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('未知会话的游客入口需用户点击，普通错误不显示', (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final service = _FakeGuestPlaybackService();
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: _createMultiPartVideo(),
          playbackService: service,
        ),
      ),
    );
    await tester.pumpAndSettle();
    service.emitUnknownSession();
    await tester.pump();
    await tester.pump();
    final guest = find.byKey(const Key('continue-playback-as-guest'));
    expect(guest, findsOneWidget);
    expect(service.guestRequests, 0);
    expect(tester.takeException(), isNull);
    await tester.tap(guest);
    await tester.pumpAndSettle();
    expect(service.guestRequests, 1);
    expect(guest, findsNothing);
    service.emitPlaybackError('不同域的登录会话存在冲突，请重新登录。');
    await tester.pump();
    await tester.pump();
    expect(guest, findsNothing);
    expect(find.byKey(const Key('retry-playback')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  /// 验证播放错误显示重试入口，重复点击只会发起一次请求且保留当前分P与清晰度。
  testWidgets('播放错误重试只请求一次并保留分P和清晰度', (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1080, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final _FakePlaybackService service = _FakePlaybackService();
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: _createMultiPartVideo(),
          playbackService: service,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('part-2')));
    await tester.pumpAndSettle();
    final PopupMenuButton<int> qualityMenu = tester.widget(
      find.byKey(const Key('quality-menu')),
    );
    qualityMenu.onSelected!(32);
    await tester.pumpAndSettle();

    final int requestsBeforeRetry = service.openVideoRequests;
    final Completer<void> pendingRetry = Completer<void>();
    service.retryOpenCompleter = pendingRetry;
    service.emitPlaybackError('网络暂时不可用');
    await tester.pump();
    // 广播流会在下一轮事件循环通知页面，再额外绘制一帧以接收错误状态。
    await tester.pump();

    final Finder retryButton = find.byKey(const Key('retry-playback'));
    expect(find.byKey(const Key('playback-error')), findsOneWidget);
    expect(retryButton, findsOneWidget);
    expect(find.text('网络暂时不可用'), findsOneWidget);
    expect(tester.widget<OutlinedButton>(retryButton).onPressed, isNotNull);

    await tester.tap(retryButton);
    await tester.pump();
    await tester.tap(retryButton);
    await tester.pump();

    expect(service.openVideoRequests, requestsBeforeRetry + 1);
    expect(service.openedCids.last, 137649200);
    expect(service.openedQualities.last, 32);
    expect(find.text('网络暂时不可用'), findsOneWidget);
    expect(tester.widget<OutlinedButton>(retryButton).onPressed, isNull);

    pendingRetry.complete();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('retry-playback')), findsNothing);
  });

  /// 验证加载提示不提供重试按钮，避免未结束的加载请求被重复发起。
  testWidgets('播放加载时不显示可点击重试按钮', (WidgetTester tester) async {
    final _FakePlaybackService service = _FakePlaybackService();
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: VideoPreview.placeholder(),
          playbackService: service,
        ),
      ),
    );
    await tester.pumpAndSettle();

    service.emitLoading();
    await tester.pump();
    // 同上：等待异步状态流被播放器页面写入 State。
    await tester.pump();

    expect(find.text('正在准备播放…'), findsOneWidget);
    expect(find.byKey(const Key('retry-playback')), findsNothing);
  });

  /// 验证页面内往返切分P时不传零位置，让后端恢复每个 CID 自己的进度。
  testWidgets('播放器可以切换多P', (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1080, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final _FakePlaybackService service = _FakePlaybackService();
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(splashFactory: NoSplash.splashFactory),
        home: PlayerPage(
          video: _createMultiPartVideo(),
          playbackService: service,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('part-selector-button')), findsNothing);
    expect(find.byKey(const Key('previous-part-button')), findsOneWidget);
    expect(find.byKey(const Key('next-part-button')), findsOneWidget);
    expect(
      find.byKey(const Key('detail-part-selector-expand')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('part-2')));
    await tester.pumpAndSettle();

    expect(service.openedCid, 137649200);
    expect(service.openedInitialPositions.last, isNull);

    await tester.tap(find.byKey(const Key('part-1')));
    await tester.pumpAndSettle();

    expect(service.openedCid, 137649199);
    expect(service.openedInitialPositions.last, isNull);
  });

  /// 全局专注无需确认绑定；分P切换和播放器路由更替都保留同一会话。
  testWidgets('专注跨分P与播放器更替连续计时无需重新确认', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await tester.binding.setSurfaceSize(const Size(1080, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final clock = _PlayerFocusTestClock(DateTime(2026, 10, 18, 10));
    final controller = FocusTimerController(
      clock: clock.call,
      tickInterval: const Duration(days: 1),
    );
    addTearDown(controller.dispose);
    await controller.initialize();
    await controller.startFocus(
      goal: '连续学习',
      duration: const Duration(minutes: 25),
    );
    final id = controller.activeSession!.id;
    final first = _FakePlaybackService();
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          key: const ValueKey('first'),
          video: _createMultiPartVideo(),
          playbackService: first,
          focusTimerController: controller,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('confirm-focus-video-association')),
      findsNothing,
    );
    expect(controller.activeSession!.sourceBvid, _createMultiPartVideo().bvid);
    clock.advance(const Duration(seconds: 15));
    await tester.tap(find.byKey(const Key('part-2')));
    await tester.pumpAndSettle();
    expect(controller.activeSession!.sourcePartCid, 137649200);
    expect(controller.activeSession!.id, id);
    expect(controller.elapsedDuration, const Duration(seconds: 15));
    final second = _FakePlaybackService();
    const nextVideo = VideoPreview(
      bvid: 'BVnextCourse',
      cid: 100,
      title: '下一门课',
      ownerName: '作者',
      parts: [
        VideoPart(
          pageNumber: 1,
          cid: 100,
          title: '第一节',
          duration: Duration(minutes: 5),
        ),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          key: const ValueKey('second'),
          video: nextVideo,
          playbackService: second,
          focusTimerController: controller,
        ),
      ),
    );
    await tester.pumpAndSettle();
    clock.advance(const Duration(seconds: 15));
    expect(controller.activeSession!.id, id);
    expect(controller.activeSession!.sourceBvid, 'BVnextCourse');
    expect(controller.elapsedDuration, const Duration(seconds: 30));
    expect(controller.history, isEmpty);
    await controller.endFocusEarly();
    await tester.pump();
  });

  testWidgets('播放器取帧为空仍保留书签和独立会话', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final controller = FocusTimerController(
      tickInterval: const Duration(days: 1),
    );
    addTearDown(controller.dispose);
    await controller.initialize();
    await controller.startFocus(
      goal: '无截图也能专注',
      duration: const Duration(minutes: 25),
    );
    final video = _createMultiPartVideo();
    final service = _FakePlaybackService(frameCapturePath: null);
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: video,
          playbackService: service,
          focusTimerController: controller,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('confirm-focus-video-association')),
      findsNothing,
    );
    expect(controller.activeSession!.sourceBvid, video.bvid);
    expect(controller.activeSession!.sourceFramePath, null);
    expect(controller.activeSession!.status, FocusSessionStatus.running);
    await controller.endFocusEarly();
    await tester.pump();
  });

  testWidgets('播放器真实完播不会提前结束专注会话', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final clock = _PlayerFocusTestClock(DateTime(2026, 10, 18, 10));
    final controller = FocusTimerController(
      clock: clock.call,
      tickInterval: const Duration(days: 1),
    );
    addTearDown(controller.dispose);
    await controller.initialize();
    final service = _FakePlaybackService();
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: _createMultiPartVideo(),
          playbackService: service,
          focusTimerController: controller,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await controller.startFocus(
      goal: '跨课程学习',
      duration: const Duration(minutes: 2),
    );
    final id = controller.activeSession!.id;
    await service.play();
    await tester.pump();
    clock.advance(const Duration(seconds: 30));
    service.emitEnded();
    await tester.pump();
    await tester.pump();
    expect(controller.activeSession!.id, id);
    expect(controller.elapsedDuration, const Duration(seconds: 30));
    expect(controller.history, isEmpty);
    clock.advance(const Duration(seconds: 90));
    controller.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await tester.pump();
    await tester.pump();
    expect(controller.activeSession, null);
    expect(controller.history.single.status, FocusSessionStatus.completed);
  });

  testWidgets('视频重复完播事件不重复归档，新会话不会消费旧完播', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final controller = FocusTimerController(
      tickInterval: const Duration(days: 1),
    );
    addTearDown(controller.dispose);
    await controller.initialize();
    final service = _FakePlaybackService();
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: _createMultiPartVideo(),
          playbackService: service,
          focusTimerController: controller,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await controller.startFocus(
      goal: '第一轮',
      duration: const Duration(minutes: 2),
    );
    service.emitEnded();
    service.emitEnded();
    await tester.pump();
    expect(controller.history, isEmpty);
    await controller.endFocusEarly();
    await tester.pump();
    await controller.startFocus(
      goal: '第二轮',
      duration: const Duration(minutes: 2),
    );
    service.emitEnded();
    await tester.pump();
    expect(controller.activeSession!.goal, '第二轮');
    expect(controller.history, hasLength(1));
    await controller.endFocusEarly();
    await tester.pump();
  });

  testWidgets('专注暂停后播放视频不会恢复，主动继续无需正在播放', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final clock = _PlayerFocusTestClock(DateTime(2026, 8, 12, 15));
    final controller = FocusTimerController(
      clock: clock.call,
      tickInterval: const Duration(days: 1),
    );
    addTearDown(controller.dispose);
    await controller.initialize();
    final service = _FakePlaybackService();
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: _createMultiPartVideo(),
          playbackService: service,
          focusTimerController: controller,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await controller.startFocus(
      goal: '专注一分钟',
      duration: const Duration(minutes: 1),
    );
    clock.advance(const Duration(seconds: 15));
    await controller.pauseFocus();
    await service.play();
    await tester.pump();
    clock.advance(const Duration(seconds: 10));
    expect(controller.activeSession!.status, FocusSessionStatus.paused);
    expect(controller.remainingDuration, const Duration(seconds: 45));
    await service.pause();
    await controller.resumeFocus();
    await tester.pump();
    clock.advance(const Duration(seconds: 5));
    expect(controller.remainingDuration, const Duration(seconds: 40));
    await controller.endFocusEarly();
    await tester.pump();
  });

  /// 验证全屏底栏选集会打开右侧双列面板，并能从面板切换分P。
  testWidgets('全屏选集从右侧展开并切换分P', (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1080, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final _FakePlaybackService service = _FakePlaybackService();
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          interactionService: _FakePlayerInteractionService(),
          video: _createMultiPartVideo(),
          playbackService: service,
        ),
      ),
    );
    await tester.pumpAndSettle();

    final IconButton fullscreenButton = tester.widget<IconButton>(
      find.byWidgetPredicate(
        (Widget widget) => widget is IconButton && widget.tooltip == '进入全屏',
      ),
    );
    fullscreenButton.onPressed!();
    // 组件测试不会随系统方向请求旋转视口，手动切换到真实横屏尺寸。
    await tester.binding.setSurfaceSize(const Size(960, 540));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byKey(const Key('player-bar-title')),
        matching: find.text('第一P'),
      ),
      findsOneWidget,
    );
    final Rect partSelectorRect = tester.getRect(
      find.byKey(const Key('part-selector-button')),
    );
    final Rect qualityMenuRect = tester.getRect(
      find.byKey(const Key('quality-menu')),
    );
    expect(
      (partSelectorRect.center.dy - qualityMenuRect.center.dy).abs(),
      lessThan(1),
    );
    tester
        .widget<InkWell>(find.byKey(const Key('part-selector-button')))
        .onTap!();
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('fullscreen-part-selector')), findsOneWidget);
    await tester.tap(find.byKey(const Key('part-2')));
    await tester.pumpAndSettle();
    expect(service.openedCid, 137649200);
    expect(find.byKey(const Key('fullscreen-part-selector')), findsNothing);
    expect(
      find.descendant(
        of: find.byKey(const Key('player-bar-title')),
        matching: find.text('第二P'),
      ),
      findsOneWidget,
    );
  });

  /// 最大播放栏比例下按钮和滑块放大，顶部与底部均在窄屏内可达。
  testWidgets('200%播放栏在320宽播放器可点击且不重叠', (tester) async {
    SharedPreferences.setMockInitialValues({});
    const preferences = PlaybackPreferencesService();
    await preferences.saveControlScale(2);
    await tester.binding.setSurfaceSize(const Size(320, 760));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final service = _FakePlaybackService(rejectQuality: true);
    final focus = FocusTimerController(tickInterval: const Duration(days: 1));
    await focus.initialize();
    addTearDown(focus.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: _createMultiPartVideo(),
          playbackService: service,
          playbackPreferencesService: preferences,
          focusTimerController: focus,
          interactionService: _FakePlayerInteractionService(),
          playerOverlayService: _FakePlayerOverlayService(
            tracksResult: const SubtitleTrackLoadResult.empty(),
            cuesResult: const SubtitleCueLoadResult.empty(),
          ),
          playerEnhancementService: _FakePlayerEnhancementService(
            metadata: const PlayerEnhancementMetadata(
              chapters: [
                VideoChapter(
                  title: '章节',
                  start: Duration.zero,
                  end: Duration(minutes: 3),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final play = tester.getRect(find.byKey(const Key('play-pause-button')));
    final top = tester.getRect(find.byKey(const Key('top-player-bar')));
    final slider = tester.getRect(
      find.byKey(const Key('player-progress-slider')),
    );
    final surface = tester.getRect(find.byKey(const Key('player-surface')));
    expect(play.width, closeTo(68, 0.1));
    expect(slider.height, closeTo(48, 0.1));
    expect(top.bottom, lessThanOrEqualTo(slider.top));
    expect(play.bottom, lessThanOrEqualTo(surface.bottom));
    await tester.tapAt(Offset(play.right - 2, play.center.dy));
    await tester.pump(const Duration(milliseconds: 50));
    expect(service._isPlaying, isTrue);
    tester
        .widget<IconButton>(
          find.byWidgetPredicate(
            (widget) => widget is IconButton && widget.tooltip == '进入全屏',
          ),
        )
        .onPressed!();
    await tester.pumpAndSettle();
    await tester.binding.setSurfaceSize(const Size(640, 360));
    await tester.pumpAndSettle();
    tester
        .widget<PopupMenuButton<int>>(find.byKey(const Key('quality-menu')))
        .onSelected!(32);
    await tester.pump(const Duration(milliseconds: 100));
    await openPlayerTools(tester);
    await tapPlayerTool(tester, 'playback-loop-menu-item');
    await tester.pump(const Duration(milliseconds: 300));
    final viewport = tester.getRect(
      find.byKey(const Key('player-feedback-viewport')),
    );
    expect(
      viewport.top,
      greaterThan(
        tester.getRect(find.byKey(const Key('top-player-bar'))).bottom,
      ),
    );
    expect(
      viewport.bottom,
      lessThan(tester.getRect(find.byKey(const Key('bottom-player-bar'))).top),
    );
    final failure = tester.getRect(
      find.byKey(const Key('player-floating-notice')),
    );
    final loop = tester.getRect(
      find.byKey(const ValueKey('player-notice-已开启当前分P循环播放')),
    );
    expect(failure.bottom, lessThan(loop.top));
    expect(find.byType(SnackBar), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  /// 窄屏大字和长时长多 P 时，所有操作保持可达，章节与旗标跟随实际控制栏高度。
  testWidgets(
    '320宽大字多P长时长控制栏换行且时间轴不重叠',
    (tester) async {
      // 使用采集画面相同的雅黑字体，复现真实字宽；默认 Ahem 方块字体会改变外围详情布局。
      final font = FontLoader('PlayerNarrowLayout');
      font.addFont(
        Future.value(
          ByteData.sublistView(
            File('C:/Windows/Fonts/msyh.ttc').readAsBytesSync(),
          ),
        ),
      );
      await font.load();
      await tester.binding.setSurfaceSize(const Size(320, 760));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final playback = _FakePlaybackService(
        duration: const Duration(hours: 120),
      );
      final notes = VideoNoteService();
      await notes.saveNote(_flagNote('起点笔记', 0));
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(fontFamily: 'PlayerNarrowLayout'),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(1.6)),
            child: child!,
          ),
          home: PlayerPage(
            interactionService: _FakePlayerInteractionService(),
            video: _createMultiPartVideo(),
            playbackService: playback,
            videoNoteService: notes,
            playerEnhancementService: _FakePlayerEnhancementService(
              metadata: const PlayerEnhancementMetadata(
                chapters: [
                  VideoChapter(
                    title: '测试章节',
                    start: Duration.zero,
                    end: Duration(hours: 120),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      // 只等待异步初始化与控制栏动画，章节标题可能保持循环滚动。
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.takeException(), isNull);
      final player = tester.getRect(find.byKey(const Key('player-surface')));
      final slider = tester.getRect(
        find.byKey(const Key('player-progress-slider')),
      );
      final annotations = tester.getRect(
        find.byKey(const Key('player-timeline-annotations')),
      );
      final chapter = tester.getRect(
        find.byKey(const Key('video-chapter-strip')),
      );
      final playbackGroup = tester.getRect(
        find.byKey(const Key('player-playback-control-group')),
      );
      final displayGroup = tester.getRect(
        find.byKey(const Key('player-display-control-group')),
      );
      expect(displayGroup.top, greaterThanOrEqualTo(playbackGroup.bottom));
      expect(displayGroup.bottom, lessThanOrEqualTo(player.bottom));
      expect(annotations.top, greaterThanOrEqualTo(player.top));
      expect(annotations.bottom, lessThanOrEqualTo(slider.top));
      expect(chapter.left, closeTo(slider.left + 8, 0.1));
      expect(chapter.right, closeTo(slider.right - 8, 0.1));
      expect(find.byKey(const Key('previous-part-button')), findsOneWidget);
      expect(find.byKey(const Key('next-part-button')), findsOneWidget);
      expect(find.byKey(const Key('quality-menu')), findsOneWidget);
      expect(find.byKey(const Key('speed-menu')), findsOneWidget);
      expect(find.text('0:00 / 120:00:00'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    // This layout fixture requires the same Windows font as the screenshot.
    skip: !File('C:/Windows/Fonts/msyh.ttc').existsSync(),
  );

  /// 验证播放器日期包含时间、长简介收起时省略，并能长按复制 BV 号。
  testWidgets('视频信息显示时间省略长简介并复制BV', (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1080, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    String? copiedText;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (
          MethodCall call,
        ) async {
          if (call.method == 'Clipboard.setData') {
            copiedText =
                (call.arguments as Map<Object?, Object?>)['text'] as String?;
          }
          return null;
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });
    final String description = List<String>.filled(40, '这是一段很长的简介').join();
    final VideoPreview video = VideoPreview(
      aid: 123,
      bvid: 'BV1GJ411x7h7',
      cid: 137649199,
      title: '详情交互测试',
      ownerName: '测试UP',
      description: description,
      publishedAt: DateTime(2024, 1, 2, 3, 4),
      parts: const <VideoPart>[
        VideoPart(
          pageNumber: 1,
          cid: 137649199,
          title: '第一P',
          duration: Duration(minutes: 1),
        ),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(video: video, playbackService: _FakePlaybackService()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('2024-01-02 03:04'), findsOneWidget);
    final Text descriptionText = tester.widget<Text>(
      find.byKey(const Key('video-description')),
    );
    expect(
      find.ancestor(
        of: find.byKey(const Key('video-title')),
        matching: find.byType(SelectionArea),
      ),
      findsOneWidget,
    );
    expect(
      find.ancestor(
        of: find.byKey(const Key('video-description')),
        matching: find.byType(SelectionArea),
      ),
      findsOneWidget,
    );
    expect(descriptionText.maxLines, 3);
    expect(descriptionText.overflow, TextOverflow.ellipsis);
    expect(find.text('展开'), findsOneWidget);
    await tester.longPress(find.byKey(const Key('copy-bvid')));
    await tester.pump();
    expect(copiedText, 'BV1GJ411x7h7');
    expect(find.text('已复制 BV1GJ411x7h7'), findsOneWidget);
  });

  /// 验证互动栏保留公开数量，并给主作者和合作作者分别显示可取消的关注按钮。
  testWidgets('播放器互动显示数量且所有作者都有关注按钮', (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1080, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final _FakePlayerInteractionService interactionService =
        _FakePlayerInteractionService();
    final VideoPreview video = VideoPreview(
      aid: 123,
      bvid: 'BV1GJ411x7h7',
      cid: 137649199,
      title: '互动数量测试',
      ownerName: '测试作者',
      ownerMid: 42,
      authors: const <VideoAuthor>[
        VideoAuthor(mid: 42, name: '测试作者'),
        VideoAuthor(mid: 84, name: '合作作者', role: '参演'),
      ],
      stats: const VideoStats(
        likeCount: 345,
        coinCount: 89,
        favoriteCount: 67,
        shareCount: 12,
      ),
      parts: const <VideoPart>[
        VideoPart(
          pageNumber: 1,
          cid: 137649199,
          title: '第一P',
          duration: Duration(minutes: 1),
        ),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: video,
          playbackService: _FakePlaybackService(),
          interactionService: interactionService,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('345'), findsOneWidget);
    expect(find.text('89'), findsOneWidget);
    expect(find.text('67'), findsOneWidget);
    expect(find.text('12'), findsOneWidget);
    expect(find.byKey(const Key('video-follow-button')), findsNothing);
    expect(find.byKey(const Key('video-owner-follow-button')), findsOneWidget);
    expect(
      find.byKey(const Key('video-author-follow-button-84')),
      findsOneWidget,
    );
    expect(find.text('关注'), findsNWidgets(2));

    await tester.tap(find.byKey(const Key('video-owner-follow-button')));
    await tester.pumpAndSettle();
    expect(interactionService.following, isTrue);
    expect(find.text('已关注'), findsOneWidget);

    await tester.tap(find.byKey(const Key('video-owner-follow-button')));
    await tester.pumpAndSettle();
    expect(interactionService.following, isFalse);
    expect(find.text('关注'), findsNWidgets(2));

    await tester.tap(find.byKey(const Key('video-author-follow-button-84')));
    await tester.pumpAndSettle();
    expect(interactionService.followingByMid[84], isTrue);
    expect(find.text('已关注'), findsOneWidget);
  });

  /// 验证投币面板可以选择两枚，并把成功数量反映到公开计数。
  testWidgets('播放器投币弹窗支持选择两枚', (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1080, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final _FakePlayerInteractionService interactionService =
        _FakePlayerInteractionService();
    final VideoPreview video = VideoPreview(
      aid: 123,
      bvid: 'BV1GJ411x7h7',
      cid: 137649199,
      title: '投币弹窗测试',
      ownerName: '测试作者',
      ownerMid: 42,
      stats: const VideoStats(coinCount: 89),
      parts: const <VideoPart>[
        VideoPart(
          pageNumber: 1,
          cid: 137649199,
          title: '第一P',
          duration: Duration(minutes: 1),
        ),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: video,
          playbackService: _FakePlaybackService(),
          interactionService: interactionService,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('video-coin-button')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('coin-option-1')), findsOneWidget);
    expect(find.byKey(const Key('coin-option-2')), findsOneWidget);

    await tester.tap(find.byKey(const Key('coin-option-2')));
    await tester.pumpAndSettle();
    expect(interactionService.lastCoinMultiply, 2);
    expect(find.text('91'), findsOneWidget);
  });

  /// 验证收藏面板展示已有目录，并能创建新目录后直接收藏当前视频。
  testWidgets('播放器收藏弹窗支持创建新收藏夹', (WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final imageKey = GlobalKey();
    await loadBetaReviewFonts(tester);
    final _FakePlayerInteractionService interactionService =
        _FakePlayerInteractionService();
    final VideoPreview video = VideoPreview(
      aid: 123,
      bvid: 'BV1GJ411x7h7',
      cid: 137649199,
      title: '收藏弹窗测试',
      ownerName: '测试作者',
      ownerMid: 42,
      stats: const VideoStats(favoriteCount: 67),
      parts: const <VideoPart>[
        VideoPart(
          pageNumber: 1,
          cid: 137649199,
          title: '第一P',
          duration: Duration(minutes: 1),
        ),
      ],
    );
    await tester.pumpWidget(
      RepaintBoundary(
        key: imageKey,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: const String.fromEnvironment('BETA3_CAPTURE_DIR').isEmpty
              ? AppTheme.light()
              : AppTheme.light().copyWith(
                  textTheme: AppTheme.light().textTheme.apply(
                    fontFamily: 'BetaReview',
                  ),
                ),
          home: PlayerPage(
            video: video,
            playbackService: _FakePlaybackService(),
            interactionService: interactionService,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('video-favorite-button')));
    await tester.pumpAndSettle();
    expect(find.text('学习收藏'), findsOneWidget);
    await tester.tap(find.byKey(const Key('create-favorite-folder')));
    await tester.pumpAndSettle();
    expect(find.text('公开，其他人可见'), findsOneWidget);
    await captureSubscriptionUi(
      tester,
      imageKey,
      'remote-folder-public',
      settle: false,
    );
    await tester.tap(find.byKey(const Key('favorite-folder-private')));
    await tester.pumpAndSettle();
    expect(find.text('仅自己可见'), findsOneWidget);
    await captureSubscriptionUi(
      tester,
      imageKey,
      'remote-folder-private',
      settle: false,
    );
    // Cancel does not create a folder or carry a privacy choice to the next one.
    await tester.tap(find.widgetWithText(TextButton, '取消'));
    await tester.pumpAndSettle();
    expect(interactionService.createdFolderTitle, isNull);
    await tester.tap(find.byKey(const Key('video-favorite-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('create-favorite-folder')));
    await tester.pumpAndSettle();
    expect(find.text('公开，其他人可见'), findsOneWidget);
    await tester.tap(find.byKey(const Key('favorite-folder-private')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('favorite-folder-name')),
      '新建目录',
    );
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, '创建'));
    await tester.pumpAndSettle();

    expect(interactionService.createdFolderTitle, '新建目录');
    expect(interactionService.createdFolderIsPrivate, isTrue);
    expect(interactionService.lastAddedFavoriteMediaIds, <int>{999});
    expect(interactionService.lastDeletedFavoriteMediaIds, isEmpty);
    // An account change after editing is not consent to create in the next account.
    await tester.tap(find.byKey(const Key('video-favorite-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('create-favorite-folder')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('favorite-folder-name')),
      '切号前草稿',
    );
    await tester.pump();
    CacheLifecycle.accountChanged();
    await tester.tap(find.widgetWithText(FilledButton, '创建'));
    await tester.pumpAndSettle();
    expect(interactionService.createdFolderTitle, '新建目录');

    expect(find.text('68'), findsOneWidget);
  });

  /// 验证收藏弹窗可以在一次提交中同时新增和移除多个收藏夹。
  testWidgets('播放器 B 站收藏弹窗支持扫选并批量更新', (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1080, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final _FakePlayerInteractionService interactionService =
        _FakePlayerInteractionService()
          ..folders = <BilibiliFavoriteFolder>[
            const BilibiliFavoriteFolder(
              mediaId: 111,
              title: '默认收藏夹',
              mediaCount: 73,
              containsVideo: true,
            ),
            const BilibiliFavoriteFolder(
              mediaId: 222,
              title: '做菜',
              mediaCount: 10,
            ),
            const BilibiliFavoriteFolder(
              mediaId: 333,
              title: '保留目录',
              mediaCount: 2,
              containsVideo: true,
            ),
          ];
    final VideoPreview video = VideoPreview(
      aid: 123,
      bvid: 'BV1GJ411x7h7',
      cid: 137649199,
      title: '收藏多选测试',
      ownerName: '测试作者',
      ownerMid: 42,
      stats: const VideoStats(favoriteCount: 67),
      parts: const <VideoPart>[
        VideoPart(
          pageNumber: 1,
          cid: 137649199,
          title: '第一P',
          duration: Duration(minutes: 1),
        ),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: video,
          playbackService: _FakePlaybackService(),
          interactionService: interactionService,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('video-favorite-button')));
    await tester.pumpAndSettle();
    final first = checkboxIn(find.byKey(const Key('favorite-folder-111')));
    final second = checkboxIn(find.byKey(const Key('favorite-folder-222')));
    final third = checkboxIn(find.byKey(const Key('favorite-folder-333')));
    expect(tester.widget<Checkbox>(first).value, isTrue);
    expect(tester.widget<Checkbox>(second).value, isFalse);
    expect(tester.widget<Checkbox>(third).value, isTrue);
    await sweepCheckboxes(tester, third, first);
    expect(tester.widget<Checkbox>(first).value, isFalse);
    expect(tester.widget<Checkbox>(second).value, isFalse);
    expect(tester.widget<Checkbox>(third).value, isFalse);
    expect(interactionService.lastDeletedFavoriteMediaIds, isEmpty);
    expect(interactionService.lastAddedFavoriteMediaIds, isEmpty);
    await tester.tap(second);
    await tester.tap(third);
    await tester.tap(find.byKey(const Key('confirm-favorite-folders')));
    await tester.pumpAndSettle();

    expect(interactionService.lastAddedFavoriteMediaIds, <int>{222});
    expect(interactionService.lastDeletedFavoriteMediaIds, <int>{111});
    expect(find.text('67'), findsOneWidget);
  });

  testWidgets('播放器软件收藏弹窗扫选直到确认才写入本机', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1080, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final local = AppFavoritesService();
    final firstFolder = (await local.createFolder('已收藏目录'))!;
    final secondFolder = (await local.createFolder('备选目录'))!;
    final thirdFolder = (await local.createFolder('另一个备选目录'))!;
    const video = VideoPreview(
      bvid: 'BV1GJ411x7h7',
      cid: 137649199,
      title: '软件收藏扫选测试',
      ownerName: '测试作者',
      parts: [
        VideoPart(
          pageNumber: 1,
          cid: 137649199,
          title: '第一 P',
          duration: Duration(minutes: 1),
        ),
      ],
    );
    await local.addItem(
      AppFavoriteItem(
        folderId: firstFolder.id,
        bvid: video.bvid,
        title: video.title,
        coverUrl: '',
        ownerName: '',
        durationText: '',
        addedAt: DateTime(2026),
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: video,
          playbackService: _FakePlaybackService(),
          interactionService: _FakePlayerInteractionService(),
          appFavoritesService: local,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final openPicker = find.byKey(
      const Key('current-video-app-favorite-button'),
    );
    final first = checkboxIn(
      find.byKey(Key('app-favorite-folder-${firstFolder.id}')),
    );
    final second = checkboxIn(
      find.byKey(Key('app-favorite-folder-${secondFolder.id}')),
    );
    final third = checkboxIn(
      find.byKey(Key('app-favorite-folder-${thirdFolder.id}')),
    );

    Future<void> openAndSweep() async {
      await tester.ensureVisible(openPicker);
      await tester.tap(openPicker);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(tester.widget<Checkbox>(first).value, isTrue);
      expect(tester.widget<Checkbox>(second).value, isFalse);
      expect(tester.widget<Checkbox>(third).value, isFalse);
      await sweepCheckboxes(tester, second, third);
      expect(tester.widget<Checkbox>(first).value, isTrue);
      expect(tester.widget<Checkbox>(second).value, isTrue);
      expect(tester.widget<Checkbox>(third).value, isTrue);
      expect(await local.loadItems(secondFolder.id), isEmpty);
      expect(await local.loadItems(thirdFolder.id), isEmpty);
    }

    await openAndSweep();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    await openAndSweep();
    await tester.tap(find.byKey(const Key('confirm-app-favorite-folders')));
    await tester.pumpAndSettle();
    for (final folder in [firstFolder, secondFolder, thirdFolder]) {
      expect((await local.loadItems(folder.id)).single.bvid, video.bvid);
    }
  });

  /// 验证结构化简介把 @UP 和链接标蓝，且外链必须确认风险后才交给默认浏览器启动器。
  testWidgets('视频简介提及可点击且外链先确认风险', (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1080, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final Uri externalUri = Uri.parse('https://example.com/course');
    Uri? launchedUri;
    final VideoPreview video = VideoPreview(
      bvid: 'BV1GJ411x7h7',
      cid: 137649199,
      title: '结构化简介测试',
      ownerName: '测试UP',
      description: '欢迎@课程老师，资料：https://example.com/course',
      descriptionSegments: <VideoDescriptionSegment>[
        const VideoDescriptionSegment(text: '欢迎'),
        const VideoDescriptionSegment(text: '@课程老师', mentionedMid: 778899),
        const VideoDescriptionSegment(text: '，资料：'),
        VideoDescriptionSegment(
          text: externalUri.toString(),
          linkUri: externalUri,
        ),
      ],
      parts: const <VideoPart>[
        VideoPart(
          pageNumber: 1,
          cid: 137649199,
          title: '第一P',
          duration: Duration(minutes: 1),
        ),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: video,
          playbackService: _FakePlaybackService(),
          externalLinkLauncher: (Uri uri) async {
            launchedUri = uri;
            return true;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    final Finder description = find.byKey(const Key('video-description'));
    expect(
      find.ancestor(of: description, matching: find.byType(SelectionArea)),
      findsOneWidget,
    );
    final Text descriptionText = tester.widget<Text>(description);
    final TextSpan rootSpan = descriptionText.textSpan! as TextSpan;
    final List<InlineSpan> spans = rootSpan.children!;
    final TextSpan mention = spans[1] as TextSpan;
    final TextSpan link = spans[3] as TextSpan;
    expect(mention.style?.color, isNotNull);
    expect(mention.recognizer, isNotNull);
    expect(link.style?.decoration, TextDecoration.underline);
    expect(link.recognizer, isNotNull);

    final TapGestureRecognizer mentionRecognizer =
        mention.recognizer! as TapGestureRecognizer;
    mentionRecognizer.onTap!();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
    expect(find.byType(UserProfilePage), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(seconds: 1));

    final TapGestureRecognizer linkRecognizer =
        link.recognizer! as TapGestureRecognizer;
    linkRecognizer.onTap!();
    await tester.pumpAndSettle();
    expect(find.text('即将打开外部链接'), findsOneWidget);
    expect(find.textContaining('内容和安全性'), findsOneWidget);
    expect(launchedUri, isNull);
    await tester.tap(find.byKey(const Key('cancel-external-link')));
    await tester.pumpAndSettle();
    expect(launchedUri, isNull);

    linkRecognizer.onTap!();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('confirm-external-link')));
    await tester.pumpAndSettle();
    expect(launchedUri, externalUri);
  });

  /// 验证播放页把单视频分P和多视频 UGC 合集放在不同区域，且不提供评论或发弹幕入口。
  testWidgets('播放页区分分P和UGC合集', (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1080, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final _FakePlaybackService playbackService = _FakePlaybackService();

    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: _createCollectionVideo(),
          playbackService: playbackService,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('video-description')), findsOneWidget);
    expect(find.byKey(const Key('part-selector-button')), findsNothing);
    expect(
      find.byKey(const Key('detail-part-selector-expand')),
      findsOneWidget,
    );
    expect(find.byKey(const Key('video-collection-card')), findsOneWidget);
    final ListView collectionPreviewList = tester.widget<ListView>(
      find.byKey(const Key('collection-preview-list')),
    );
    expect(collectionPreviewList.scrollDirection, Axis.horizontal);
    expect(find.text('2024-01-02'), findsOneWidget);
    expect(
      find.byKey(const Key('collection-title-BV1GJ411x7h7')),
      findsOneWidget,
    );
    expect(find.textContaining('合集 · 山河合集'), findsOneWidget);
    await tester.drag(
      find.byKey(const Key('collection-preview-list')),
      const Offset(-2400, 0),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('collection-preview-BV1TestLong8')),
      findsOneWidget,
    );
    expect(find.text('评论'), findsNothing);
    expect(find.text('发弹幕'), findsNothing);
  });

  /// 验证合集展开面板可以搜索、排序，并一键回到当前播放视频。
  testWidgets('合集展开面板支持搜索排序和定位', (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1080, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: _createCollectionVideo(),
          playbackService: _FakePlaybackService(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('video-collection-card')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('collection-search-field')), findsOneWidget);
    expect(find.byKey(const Key('collection-sort-button')), findsOneWidget);
    expect(find.byKey(const Key('collection-locate-current')), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('collection-search-field')),
      '第8支',
    );
    await tester.pumpAndSettle();
    final Finder sheetList = find.byKey(const Key('collection-sheet-list'));
    expect(
      find.descendant(of: sheetList, matching: find.text('合集第8支视频')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: sheetList, matching: find.text('合集第二支视频')),
      findsNothing,
    );

    await tester.tap(find.byKey(const Key('collection-locate-current')));
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: sheetList, matching: find.text('合集第一支视频')),
      findsOneWidget,
    );
  });

  for (final inFlight in [false, true]) {
    testWidgets(inFlight ? '删除笔记等待在途自动保存后不复活记录' : '删除笔记取消尚未触发的自动保存', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      await tester.binding.setSurfaceSize(const Size(1080, 2400));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final notes = _DelayedWriteNotes();
      await notes.saveNote(_flagNote('delete-race', 0));
      await tester.pumpWidget(
        MaterialApp(
          home: PlayerPage(
            video: _createCollectionVideo(),
            interactionService: _FakePlayerInteractionService(),
            playbackService: _FakePlaybackService(),
            videoNoteService: notes,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('player-note-flag-hit-0')));
      await tester.pumpAndSettle();
      if (inFlight) {
        notes.saveGate = Completer<void>();
        addTearDown(() {
          if (!notes.saveGate!.isCompleted) notes.saveGate!.complete();
        });
      }
      await tester.enterText(
        find.byKey(const Key('note-body-field')),
        'edited before deletion',
      );
      await tester.tap(find.byKey(const Key('delete-video-note')));
      await tester.pump(const Duration(milliseconds: 200));
      if (inFlight) {
        await tester.pump(const Duration(milliseconds: 900));
        expect(notes.saveRequests, 2);
      } else {
        expect(notes.saveRequests, 1);
      }
      await tester.tap(find.widgetWithText(FilledButton, '删除'));
      await tester.pump(const Duration(milliseconds: 100));
      if (inFlight) {
        expect(await notes.loadNotes(), hasLength(1));
        notes.saveGate!.complete();
      }
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(await notes.loadNotes(), isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      expect(await notes.loadNotes(), isEmpty);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('追加截图回包晚到时合集不等待且清理撤销画面', (tester) async {
    SharedPreferences.setMockInitialValues({});
    _setPlayerPortraitViewport(tester, const Size(1080, 2400));
    final directory = await tester.runAsync(
      () => Directory.systemTemp.createTemp('focubili-capture-race-'),
    );
    addTearDown(() => directory!.delete(recursive: true));
    final captured = File('${directory!.path}/cancelled-frame.png');
    await tester.runAsync(() => captured.writeAsBytes([1, 2, 3]));
    final capture = Completer<String?>();
    final playback = _FakePlaybackService(
      frameCaptureLoader: () => capture.future,
    );
    final notes = VideoNoteService();
    await notes.saveNote(_flagNote('capture-race', 0));
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: _createCollectionVideo(),
          interactionService: _FakePlayerInteractionService(),
          playbackService: playback,
          bilibiliService: _CollectionSwitchVideoService(),
          videoNoteService: notes,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final openNext = tester
        .widget<InkWell>(
          find.byKey(const Key('collection-preview-BV1Q541167Qg')),
        )
        .onTap!;
    await tester.tap(find.byKey(const ValueKey('player-note-flag-hit-0')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('park-video-notes-barrier')), findsNothing);
    await playback.seekTo(const Duration(seconds: 75));
    await playback.play();
    await tester.pump();
    tester
        .widget<OutlinedButton>(
          find.byKey(const Key('append-video-note-frame')),
        )
        .onPressed!();
    await tester.pump();
    expect(playback.frameCaptureRequests, 1);

    // User switches before PixelCopy returns. Actual storage writes can be
    // drained, but there must be no wait for the frame read itself.
    openNext();
    await tester.pumpAndSettle();
    expect(playback.openedBvid, 'BV1Q541167Qg');
    expect(playback.openedCid, 137649300);
    capture.complete(captured.path);
    for (var attempt = 0; attempt < 25; attempt++) {
      await tester.pump(const Duration(milliseconds: 20));
      if (await tester.runAsync(captured.exists) == false) break;
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
    }
    expect(playback.seekToIdentities.map((request) => request.$1), [
      'BV1GJ411x7h7',
    ]);
    expect((await notes.loadNotes()).single.allFrames, isEmpty);
    expect(await tester.runAsync(captured.exists), isFalse);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  /// 验证竖屏笔记面板固定播放器，并保存标题、正文、时间点和可选当前画面。
  testWidgets('竖屏时间点笔记固定播放器并保存到本机', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final SharedPreferences preferences = await SharedPreferences.getInstance();
    final VideoNoteService noteService = VideoNoteService(
      preferencesLoader: () async => preferences,
    );
    final _FakePlaybackService playbackService = _FakePlaybackService();
    _setPlayerPortraitViewport(tester, const Size(1080, 2400));

    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          interactionService: _FakePlayerInteractionService(),
          video: _createCollectionVideo(),
          playbackService: playbackService,
          videoNoteService: noteService,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('portrait-note-button')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('park-video-notes-barrier')), findsNothing);
    expect(find.byKey(const Key('portrait-video-notes-panel')), findsOneWidget);
    expect(find.byKey(const Key('collapsing-player-scroll')), findsNothing);
    final TextField portraitTitleField = tester.widget<TextField>(
      find.byKey(const Key('note-title-field')),
    );
    expect(portraitTitleField.decoration?.border, InputBorder.none);
    // 用真实点击核验新的点击识别器，笔记打开时视频仍能切换控制层。
    final Rect noteSurface = tester.getRect(
      find.byKey(const Key('player-surface')),
    );
    await tester.tapAt(noteSurface.center);
    await tester.pump(const Duration(milliseconds: 350));
    expect(
      tester
          .widget<AnimatedOpacity>(find.byKey(const Key('player-controls')))
          .opacity,
      0,
    );
    await tester.tapAt(noteSurface.center);
    await tester.pump(const Duration(milliseconds: 350));
    final IconButton activePlayButton = tester.widget<IconButton>(
      find.byKey(const Key('play-pause-button')),
    );
    expect(activePlayButton.onPressed, isNotNull);
    activePlayButton.onPressed!();
    await tester.pump();
    expect(playbackService._isPlaying, isTrue);
    final Rect playerBeforeDrag = tester.getRect(
      find.byKey(const Key('player-surface')),
    );

    await tester.drag(
      find.byKey(const Key('portrait-video-notes-panel')),
      const Offset(0, -500),
    );
    await tester.pump();
    final Rect playerAfterDrag = tester.getRect(
      find.byKey(const Key('player-surface')),
    );
    expect(playerAfterDrag, playerBeforeDrag);

    await tester.enterText(find.byKey(const Key('note-title-field')), '关键观点');
    final Finder portraitBodyField = find.byKey(const Key('note-body-field'));
    await tester.tap(portraitBodyField);
    await tester.enterText(portraitBodyField, '这是正文内容。');
    await tester.pump();
    expect(tester.testTextInput.isVisible, isTrue);
    // 自动保存到期会刷新笔记列表，但不能禁用正文输入或收起键盘。
    await tester.pump(const Duration(milliseconds: 900));
    expect(tester.testTextInput.isVisible, isTrue);
    expect(tester.widget<TextField>(portraitBodyField).enabled, isTrue);
    final frameOption = tester.widget<FilterChip>(
      find.byKey(const Key('include-current-frame')),
    );
    expect(frameOption.showCheckmark, isFalse);
    expect(frameOption.onSelected, isNotNull);
    // 停止输入后，草稿会在去抖时间内自动写入本机，不依赖手动保存按钮。
    await tester.pumpAndSettle();
    expect(await noteService.loadNotes(), hasLength(1));
    expect((await noteService.loadNotes()).single.body, '这是正文内容。');
    // 模拟写笔记期间视频继续播放，截图仍应回到新建笔记时锁定的 00:00。
    await playbackService.seekTo(const Duration(seconds: 75));
    await tester.pump();
    await tester.tap(find.byKey(const Key('include-current-frame')));
    await tester.tap(find.byKey(const Key('save-video-note')));
    await tester.pumpAndSettle();

    final List<VideoNote> notes = await noteService.loadNotes();
    expect(notes, hasLength(1));
    expect(notes.single.title, '关键观点');
    expect(notes.single.body, '这是正文内容。');
    expect(notes.single.framePath, 'C:\\fake-video-note-frame.jpg');
    expect(playbackService.frameCaptureRequests, 1);
    expect(playbackService.frameCapturePositions, <Duration>[Duration.zero]);
    expect(playbackService.frameCaptureCids, <int?>[137649199]);
    expect(playbackService._position, const Duration(seconds: 75));
    expect(playbackService._isPlaying, isTrue);
    expect(find.byKey(const Key('regular-note-part-label')), findsOneWidget);
    expect(find.text('P1'), findsNWidgets(2));
    expect(
      find.byKey(Key('portrait-video-note-part-${notes.single.id}')),
      findsOneWidget,
    );

    // 同一笔记追加另一时刻的画面，原笔记锚点和播放位置均保留。
    tester
        .widget<OutlinedButton>(
          find.byKey(const Key('append-video-note-frame')),
        )
        .onPressed!();
    await tester.pumpAndSettle();
    final withTwoFrames = (await noteService.loadNotes()).single;
    expect(withTwoFrames.position, Duration.zero);
    expect(withTwoFrames.allFrames.map((frame) => frame.position), [
      Duration.zero,
      const Duration(seconds: 75),
    ]);
    expect(playbackService.frameCapturePositions, [
      Duration.zero,
      const Duration(seconds: 75),
    ]);
    expect(playbackService._position, const Duration(seconds: 75));
    tester
        .widget<IconButton>(find.byKey(const ValueKey('move-note-frame-up-1')))
        .onPressed!();
    await tester.pump(const Duration(milliseconds: 900));
    await tester.pumpAndSettle();
    expect(
      (await noteService.loadNotes()).single.allFrames.map(
        (frame) => frame.position,
      ),
      [const Duration(seconds: 75), Duration.zero],
    );

    await tester.tap(find.byKey(const Key('delete-video-note')));
    await tester.pumpAndSettle();
    expect(find.text('确定删除“关键观点”吗？此操作无法撤销。'), findsOneWidget);
    expect(await noteService.loadNotes(), hasLength(1));
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(await noteService.loadNotes(), hasLength(1));
  });

  /// 截图不可用时仍保存标题和正文，并明确提示截图重试。
  testWidgets('时间点笔记截图失败仍保存文字', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final service = _FakePlaybackService(frameCapturePath: null);
    final notes = VideoNoteService();
    _setPlayerPortraitViewport(tester, const Size(1080, 2400));
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          interactionService: _FakePlayerInteractionService(),
          video: _createCollectionVideo(),
          playbackService: service,
          videoNoteService: notes,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('portrait-note-button')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('park-video-notes-barrier')), findsNothing);
    await tester.enterText(
      find.byKey(const Key('note-title-field')),
      'Screenshot failure',
    );
    await tester.enterText(
      find.byKey(const Key('note-body-field')),
      'Keep this text',
    );
    await tester.tap(find.byKey(const Key('include-current-frame')));
    await tester.tap(find.byKey(const Key('save-video-note')));
    await tester.pumpAndSettle();
    final saved = (await notes.loadNotes()).single;
    expect(saved.body, 'Keep this text');
    expect(saved.framePath, isNull);
    expect(service.frameCaptureRequests, 1);
    expect(find.textContaining('笔记文字已保存，截图未成功'), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('note-body-field')),
      'Keep edited text after append failure',
    );
    tester
        .widget<OutlinedButton>(
          find.byKey(const Key('append-video-note-frame')),
        )
        .onPressed!();
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 900));
    await tester.pumpAndSettle();
    expect(
      (await notes.loadNotes()).single.body,
      'Keep edited text after append failure',
    );
    expect(service.frameCaptureRequests, 2);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  /// 验证全屏笔记列表只选中内容，且必须点击独立按钮才会跳转时间点。
  testWidgets('全屏时间点笔记显示半透明列表并显式跳转进度', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final SharedPreferences preferences = await SharedPreferences.getInstance();
    final VideoNoteService noteService = VideoNoteService(
      preferencesLoader: () async => preferences,
    );
    final DateTime now = DateTime(2026, 7, 15, 19, 1);
    await noteService.saveNote(
      VideoNote(
        id: 'fullscreen-note',
        bvid: 'BV1GJ411x7h7',
        videoTitle: '合集中的当前视频',
        ownerName: '合集UP主',
        partCid: 137649199,
        partPageNumber: 1,
        partTitle: '第一P',
        title: '这是一条很长很长需要自动滚动显示的笔记标题',
        body: '全屏笔记正文',
        createdAt: now,
        updatedAt: now,
        position: const Duration(seconds: 42),
      ),
    );
    final _FakePlaybackService playbackService = _FakePlaybackService();
    await tester.binding.setSurfaceSize(const Size(920, 2000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          interactionService: _FakePlayerInteractionService(),
          video: _createCollectionVideo(),
          playbackService: playbackService,
          videoNoteService: noteService,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final IconButton fullscreenButton = tester.widget<IconButton>(
      find.byWidgetPredicate(
        (Widget widget) => widget is IconButton && widget.tooltip == '进入全屏',
      ),
    );
    fullscreenButton.onPressed!();
    await tester.binding.setSurfaceSize(const Size(2000, 920));
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byKey(const Key('fullscreen-note-button')), findsOneWidget);
    final Rect fullscreenSurface = tester.getRect(
      find.byKey(const Key('player-surface')),
    );
    await tester.tapAt(fullscreenSurface.center);
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.byKey(const Key('fullscreen-note-button')), findsNothing);
    await tester.tapAt(fullscreenSurface.center);
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.byKey(const Key('fullscreen-note-button')), findsOneWidget);

    await tester.tap(find.byKey(const Key('fullscreen-note-button')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('fullscreen-video-notes-panel')),
      findsOneWidget,
    );
    expect(find.byKey(const Key('fullscreen-video-note-list')), findsOneWidget);
    final Material panelMaterial = tester.widget<Material>(
      find.byKey(const Key('fullscreen-video-notes-material')),
    );
    expect(panelMaterial.color!.a, lessThan(1.0));
    final Size panelSize = tester.getSize(
      find.byKey(const Key('fullscreen-video-notes-panel')),
    );
    expect(panelSize.width, closeTo(2000 * 0.64, 1));
    expect(panelSize.width, lessThan(2000 * 2 / 3));
    final AnimatedSlide openedPanelSlide = tester.widget<AnimatedSlide>(
      find.byKey(const Key('fullscreen-video-notes-slide')),
    );
    expect(openedPanelSlide.offset, Offset.zero);
    expect(openedPanelSlide.duration, const Duration(milliseconds: 280));
    final double compactHeaderTop = tester
        .getTopLeft(find.byKey(const Key('compact-note-header')))
        .dy;
    final double panelTop = tester
        .getTopLeft(find.byKey(const Key('fullscreen-video-notes-material')))
        .dy;
    expect(compactHeaderTop - panelTop, lessThan(14));
    final TextField fullscreenTitleField = tester.widget<TextField>(
      find.byKey(const Key('note-title-field')),
    );
    expect(fullscreenTitleField.decoration?.border, InputBorder.none);
    expect(fullscreenTitleField.decoration?.filled, isFalse);
    expect(fullscreenTitleField.style?.fontWeight, FontWeight.w900);
    final TextField fullscreenBodyField = tester.widget<TextField>(
      find.byKey(const Key('note-body-field')),
    );
    expect(fullscreenBodyField.decoration?.border, InputBorder.none);
    expect(fullscreenBodyField.decoration?.filled, isFalse);

    tester
        .widget<IconButton>(
          find.byKey(const Key('collapse-fullscreen-note-list')),
        )
        .onPressed!();
    await tester.pump();
    expect(find.byKey(const Key('fullscreen-video-note-list')), findsNothing);
    expect(
      find.byKey(const Key('expand-fullscreen-note-list')),
      findsOneWidget,
    );
    tester
        .widget<IconButton>(
          find.byKey(const Key('expand-fullscreen-note-list')),
        )
        .onPressed!();
    await tester.pump();
    expect(find.byKey(const Key('fullscreen-video-note-list')), findsOneWidget);

    final InkWell noteEntry = tester.widget<InkWell>(
      find.byKey(const Key('fullscreen-video-note-fullscreen-note')),
    );
    noteEntry.onTap!();
    await tester.pump();
    expect(playbackService.seekToRequests, 0);
    expect(find.text('视频位置：00:42'), findsOneWidget);
    await tester.tap(find.byKey(const Key('jump-to-video-note-position')));
    await tester.pump();
    expect(playbackService.seekToRequests, 1);

    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(
      find.byKey(const Key('fullscreen-video-notes-panel')),
      findsOneWidget,
    );
    final AnimatedSlide closingPanelSlide = tester.widget<AnimatedSlide>(
      find.byKey(const Key('fullscreen-video-notes-slide')),
    );
    expect(closingPanelSlide.offset.dx, greaterThan(1));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const Key('fullscreen-video-notes-panel')), findsNothing);
    expect(find.byTooltip('退出全屏'), findsOneWidget);
  });

  /// 验证 Windows 窗口跨过手机/工作台断点时不会触发移动端自动全屏循环。
  testWidgets('Windows 播放页调整为手机宽度时保持窗口模式', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final _FakePlaybackService playbackService = _FakePlaybackService();
    await tester.binding.setSurfaceSize(const Size(1200, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: VideoPreview.placeholder(),
          playbackService: playbackService,
          appPlatform: AppPlatform.windows,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.binding.setSurfaceSize(const Size(800, 500));
    await tester.pump(const Duration(milliseconds: 400));

    expect(
      find.byWidgetPredicate(
        (Widget widget) => widget is IconButton && widget.tooltip == '进入全屏',
      ),
      findsOneWidget,
    );
    expect(
      find.byWidgetPredicate(
        (Widget widget) => widget is IconButton && widget.tooltip == '退出全屏',
      ),
      findsNothing,
    );
  });

  /// 验证从笔记详情进入播放器时，外部指定分P和时间点优先于本机观看记录。
  testWidgets('播放器优先打开笔记指定分P和时间点', (WidgetTester tester) async {
    final _FakePlaybackService playbackService = _FakePlaybackService(
      savedState: const SavedPlaybackState(
        cid: 137649199,
        pageNumber: 1,
        position: Duration(seconds: 8),
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          interactionService: _FakePlayerInteractionService(),
          video: _createCollectionVideo(),
          playbackService: playbackService,
          initialPartCid: 137649200,
          initialPosition: const Duration(seconds: 42),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(playbackService.openedCid, 137649200);
    expect(
      playbackService.openedInitialPositions.single,
      const Duration(seconds: 42),
    );
    expect(playbackService.seekToRequests, 0);
    expect(playbackService._position, const Duration(seconds: 42));
  });

  /// 验证专注记录跳转使用专注文案，不再错误显示为笔记位置。
  testWidgets('播放器显示专注记录跳转位置', (WidgetTester tester) async {
    final _FakePlaybackService playbackService = _FakePlaybackService(
      duration: const Duration(minutes: 25),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: _createCollectionVideo(),
          playbackService: playbackService,
          initialPartCid: 137649200,
          initialPosition: const Duration(minutes: 15),
          initialPositionSource: PlayerInitialPositionSource.focus,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(playbackService._position, const Duration(minutes: 15));
    expect(find.text('已跳转到专注位置：15:00'), findsOneWidget);
    expect(find.textContaining('笔记位置'), findsNothing);
  });

  /// 验证合集视频复用当前播放器加载，并在返回时恢复切换前的视频而不退出页面。
  testWidgets('合集切换不会卡住且返回上一支视频', (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1080, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final _FakePlaybackService playbackService = _FakePlaybackService();
    final _CollectionSwitchVideoService videoService =
        _CollectionSwitchVideoService();
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: _createCollectionVideo(),
          interactionService: _FakePlayerInteractionService(),
          playbackService: playbackService,
          bilibiliService: videoService,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('collection-preview-BV1Q541167Qg')));
    await tester.pumpAndSettle();

    expect(videoService.lookupRequests, 1);
    expect(playbackService.openedCid, 137649300);
    expect(find.text('合集第二支完整视频'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(playbackService.openedCid, 137649199);
    expect(find.text('合集中的当前视频'), findsOneWidget);
    expect(find.byType(PlayerPage), findsOneWidget);
  });

  /// 验证进入视频页时会优先打开本机保存的第二P。
  testWidgets('播放器会恢复最后观看的分P', (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1080, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final _FakePlaybackService service = _FakePlaybackService(
      savedState: const SavedPlaybackState(
        cid: 137649200,
        pageNumber: 2,
        position: Duration(seconds: 12),
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: _createMultiPartVideo(),
          playbackService: service,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(service.openedCid, 137649200);
    expect(find.text('已跳转到上次分P：P2'), findsOneWidget);
  });

  /// 验证搜索等普通入口在播放器后端记录缺失时，会使用观看记录的分P和时间点直接打开。
  testWidgets('播放器使用观看记录兜底恢复搜索入口进度', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final VideoPreview video = _createMultiPartVideo();
    final WatchHistoryService historyService = WatchHistoryService();
    await historyService.record(
      WatchHistoryEntry(
        bvid: video.bvid,
        title: video.title,
        ownerName: video.ownerName,
        lastPartTitle: video.parts[1].title,
        lastPartPageNumber: video.parts[1].pageNumber,
        watchedAt: DateTime(2026, 8, 13, 12),
        lastPosition: const Duration(seconds: 47),
      ),
    );
    final _FakePlaybackService playbackService = _FakePlaybackService(
      savedState: SavedPlaybackState(
        cid: video.parts[0].cid,
        pageNumber: video.parts[0].pageNumber,
        position: Duration.zero,
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: video,
          playbackService: playbackService,
          watchHistoryService: historyService,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(playbackService.openedCid, video.parts[1].cid);
    expect(
      playbackService.openedInitialPositions.single,
      const Duration(seconds: 47),
    );
    expect(playbackService._position, const Duration(seconds: 47));
    expect(find.text('已跳转到上次进度：0:47'), findsOneWidget);
  });

  /// 验证播放器后端已有合法续播记录时不会被较旧的观看记录覆盖。
  testWidgets('播放器自身续播记录优先于观看记录兜底', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final VideoPreview video = _createMultiPartVideo();
    final WatchHistoryService historyService = WatchHistoryService();
    await historyService.record(
      WatchHistoryEntry(
        bvid: video.bvid,
        title: video.title,
        ownerName: video.ownerName,
        lastPartTitle: video.parts[0].title,
        lastPartPageNumber: video.parts[0].pageNumber,
        watchedAt: DateTime(2026, 8, 13, 12),
        lastPosition: const Duration(seconds: 47),
      ),
    );
    final _FakePlaybackService playbackService = _FakePlaybackService(
      savedState: SavedPlaybackState(
        cid: video.parts[1].cid,
        pageNumber: video.parts[1].pageNumber,
        position: const Duration(seconds: 12),
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: video,
          playbackService: playbackService,
          watchHistoryService: historyService,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(playbackService.openedCid, video.parts[1].cid);
    expect(
      playbackService.openedInitialPositions.single,
      const Duration(seconds: 12),
    );
    expect(playbackService._position, const Duration(seconds: 12));
  });

  /// 验证外部链接明确指定时间但没有指定分P时，仍使用后端分P且不被观看记录改写。
  testWidgets('外部初始时间点阻止观看记录兜底覆盖分P', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final VideoPreview video = _createMultiPartVideo();
    final WatchHistoryService historyService = WatchHistoryService();
    await historyService.record(
      WatchHistoryEntry(
        bvid: video.bvid,
        title: video.title,
        ownerName: video.ownerName,
        lastPartTitle: video.parts[1].title,
        lastPartPageNumber: video.parts[1].pageNumber,
        watchedAt: DateTime(2026, 8, 13, 12),
        lastPosition: const Duration(seconds: 47),
      ),
    );
    final _FakePlaybackService playbackService = _FakePlaybackService(
      savedState: SavedPlaybackState(
        cid: video.parts[0].cid,
        pageNumber: video.parts[0].pageNumber,
        position: Duration.zero,
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: video,
          playbackService: playbackService,
          watchHistoryService: historyService,
          initialPosition: const Duration(seconds: 20),
          initialPositionSource: PlayerInitialPositionSource.externalLink,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(playbackService.openedCid, video.parts[0].cid);
    expect(
      playbackService.openedInitialPositions.single,
      const Duration(seconds: 20),
    );
    expect(playbackService.seekToRequests, 0);
    expect(playbackService._position, const Duration(seconds: 20));
  });

  /// 验证零秒观看记录不覆盖播放器最后分P，避免“刚打开就退出”的记录制造错误跳转。
  testWidgets('零秒观看记录不覆盖播放器后端分P', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final VideoPreview video = _createMultiPartVideo();
    final WatchHistoryService historyService = WatchHistoryService();
    await historyService.record(
      WatchHistoryEntry(
        bvid: video.bvid,
        title: video.title,
        ownerName: video.ownerName,
        lastPartTitle: video.parts[1].title,
        lastPartPageNumber: video.parts[1].pageNumber,
        watchedAt: DateTime(2026, 8, 13, 12),
      ),
    );
    final _FakePlaybackService playbackService = _FakePlaybackService(
      savedState: SavedPlaybackState(
        cid: video.parts[0].cid,
        pageNumber: video.parts[0].pageNumber,
        position: Duration.zero,
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: video,
          playbackService: playbackService,
          watchHistoryService: historyService,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(playbackService.openedCid, video.parts[0].cid);
    expect(playbackService.openedInitialPositions.single, Duration.zero);
    expect(playbackService._position, Duration.zero);
  });

  /// 验证完播边沿最后写入零位置，避免下一次由 Flutter 历史直接恢复到视频结尾。
  testWidgets('播放器完播时把观看历史位置归零', (WidgetTester tester) async {
    final _FakePlaybackService playbackService = _FakePlaybackService();
    final _RecordingWatchHistoryService historyService =
        _RecordingWatchHistoryService();
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: VideoPreview.placeholder(),
          playbackService: playbackService,
          watchHistoryService: historyService,
        ),
      ),
    );
    await tester.pumpAndSettle();

    playbackService.emitPosition(const Duration(seconds: 30));
    await tester.pumpAndSettle();
    playbackService.emitEnded();
    await tester.pumpAndSettle();

    expect(historyService.recordedEntries.last.lastPosition, Duration.zero);
  });

  /// 验证只有一个分P的视频不会显示无意义的选集区域。
  testWidgets('单P视频不显示选集区域', (WidgetTester tester) async {
    final _FakePlaybackService service = _FakePlaybackService(
      savedState: const SavedPlaybackState(
        cid: 137649199,
        pageNumber: 1,
        position: Duration(seconds: 12),
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: VideoPreview.placeholder(),
          playbackService: service,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('选集 · 共'), findsNothing);
    expect(find.byKey(const Key('part-selector-button')), findsNothing);
    expect(find.textContaining('已跳转到上次分P'), findsNothing);
  });

  /// 验证播放中长按画面会临时使用三倍速，松手后恢复原速度。
  testWidgets('长按播放画面临时切换三倍速', (WidgetTester tester) async {
    final _FakePlaybackService service = _FakePlaybackService();
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: VideoPreview.placeholder(),
          playbackService: service,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('play-pause-button')));
    await tester.pump();
    final Rect playerBounds = tester.getRect(
      find.byKey(const Key('player-surface')),
    );
    final TestGesture gesture = await tester.startGesture(playerBounds.center);
    await tester.pump(const Duration(milliseconds: 650));

    expect(service._speed, 3);
    expect(find.text('无极倍速·3x'), findsOneWidget);

    await gesture.up();
    await tester.pump();
    expect(service._speed, 1);
    await tester.pumpAndSettle();
    expect(find.text('无极倍速·3x'), findsNothing);
  });

  /// 验证清单最后一项完播后由用户确认完成，不会再按视频分 P 自动连播。
  testWidgets('学习清单最后一项完播后显示已完成学习', (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1080, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    // 本例验证手动完成操作，连播另由来源队列回归覆盖。
    SharedPreferences.setMockInitialValues(<String, Object>{
      'playback_preferences.mode': 'pause',
    });
    final SharedPreferences preferences = await SharedPreferences.getInstance();
    final LearningListService learningListService = LearningListService(
      preferencesLoader: () async => preferences,
    );
    final VideoPreview video = _createMultiPartVideo();
    await learningListService.addVideo(video, part: video.parts.first);
    final _FakePlaybackService service = _FakePlaybackService();
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: video,
          playbackService: service,
          learningListService: learningListService,
        ),
      ),
    );
    await tester.pumpAndSettle();

    final int opensBeforeEnded = service.openVideoRequests;
    service.emitEnded();
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const Key('playback-completion-prompt')), findsOneWidget);
    expect(find.byKey(const Key('mark-learning-complete')), findsOneWidget);
    expect(
      find.byKey(const Key('continue-learning-after-completion')),
      findsOneWidget,
    );
    expect(service.openVideoRequests, opensBeforeEnded);

    await tester.tap(find.byKey(const Key('mark-learning-complete')));
    await tester.pumpAndSettle();
    expect(find.text('已标记完成'), findsWidgets);
    await tester.tap(
      find.byKey(const Key('continue-learning-after-completion')),
    );
    await tester.pumpAndSettle();
    expect(find.text('已完成学习'), findsOneWidget);
    expect(find.byKey(const Key('playback-completion-prompt')), findsOneWidget);
    expect(service.openVideoRequests, opensBeforeEnded);
    expect(
      (await learningListService.loadEntries()).single.status,
      LearningListStatus.completed,
    );
  });

  testWidgets('下一学习任务 CID 失效时保留当前完成界面与下一项进度', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1080, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    // 本例保留完播画面，单独验证手动继续时的无效 CID 防护。
    SharedPreferences.setMockInitialValues(<String, Object>{
      'playback_preferences.mode': 'pause',
    });
    final preferences = await SharedPreferences.getInstance();
    final learning = LearningListService(
      preferencesLoader: () async => preferences,
    );
    final video = _createMultiPartVideo();
    const removedPart = VideoPart(
      pageNumber: 3,
      cid: 999999,
      title: '已删除的 P',
      duration: Duration(minutes: 5),
    );
    await learning.addVideo(video, part: video.parts.first);
    final oldVideo = VideoPreview(
      bvid: video.bvid,
      cid: video.cid,
      title: video.title,
      ownerName: video.ownerName,
      parts: [...video.parts, removedPart],
    );
    await learning.addVideo(oldVideo, part: removedPart);
    await learning.updateProgress(
      video.bvid,
      part: removedPart,
      position: const Duration(seconds: 73),
      status: LearningListStatus.learning,
    );
    expect(await learning.loadEntries(), hasLength(2));
    final playback = _FakePlaybackService();
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: video,
          playbackService: playback,
          learningListService: learning,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final opens = playback.openVideoRequests;
    final pauses = playback.pauseRequests;
    playback.emitEnded();
    await tester.pump();
    await tester.pump();
    await tester.tap(
      find.byKey(const Key('continue-learning-after-completion')),
    );
    await tester.pumpAndSettle();
    expect(find.text('已标记完成'), findsWidgets);
    expect(find.text('已完成学习'), findsNothing);
    expect(find.textContaining('原学习分 P 已失效'), findsOneWidget);
    expect(playback.openVideoRequests, opens);
    expect(playback.pauseRequests, pauses);
    expect(playback.openedCid, video.parts.first.cid);
    final entries = await learning.loadEntries();
    expect(
      entries.firstWhere((e) => e.partCid == video.parts.first.cid).status,
      LearningListStatus.completed,
    );
    final stale = entries.firstWhere((e) => e.partCid == removedPart.cid);
    expect(stale.status, LearningListStatus.learning);
    expect(stale.position, const Duration(seconds: 73));
    expect(tester.takeException(), isNull);
  });

  /// 验证继续学习复用当前播放服务打开下一项，旧页面不会销毁后误释放新播放器。
  testWidgets('继续学习会在当前播放器内打开下一条任务', (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1080, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    // 保持结束画面，验证用户主动点击继续学习的旧入口。
    SharedPreferences.setMockInitialValues(<String, Object>{
      'playback_preferences.mode': 'pause',
    });
    final SharedPreferences preferences = await SharedPreferences.getInstance();
    final LearningListService learningListService = LearningListService(
      preferencesLoader: () async => preferences,
    );
    final VideoPreview firstVideo = _createCollectionVideo();
    final VideoPreview secondVideo = _createSecondCollectionVideo();
    await learningListService.addVideo(
      firstVideo,
      part: firstVideo.initialPart,
    );
    await learningListService.addVideo(
      secondVideo,
      part: secondVideo.initialPart,
    );
    final _FakePlaybackService playbackService = _FakePlaybackService();
    final _CollectionSwitchVideoService videoService =
        _CollectionSwitchVideoService();
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: firstVideo,
          playbackService: playbackService,
          learningListService: learningListService,
          bilibiliService: videoService,
        ),
      ),
    );
    await tester.pumpAndSettle();

    final int opensBeforeEnded = playbackService.openVideoRequests;
    playbackService.emitEnded();
    await tester.pump();
    await tester.pump();
    await tester.tap(
      find.byKey(const Key('continue-learning-after-completion')),
    );
    await tester.pumpAndSettle();

    expect(find.byType(PlayerPage), findsOneWidget);
    expect(videoService.lookupRequests, 1);
    expect(playbackService.openVideoRequests, opensBeforeEnded + 1);
    expect(playbackService.openedBvid, secondVideo.bvid);
    expect(playbackService.openedCid, secondVideo.initialPart.cid);
    expect(find.text(secondVideo.title), findsOneWidget);
    final List<LearningListEntry> entries = await learningListService
        .loadEntries();
    expect(
      entries
          .firstWhere(
            (LearningListEntry entry) => entry.bvid == firstVideo.bvid,
          )
          .status,
      LearningListStatus.completed,
    );
  });

  /// 验证 720×360 横屏中的紧凑完播卡片不会再向下挤入播放控制栏。
  testWidgets('横屏完播卡片保持紧凑并避开播放栏', (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(720, 360));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final SharedPreferences preferences = await SharedPreferences.getInstance();
    final LearningListService learningListService = LearningListService(
      preferencesLoader: () async => preferences,
    );
    final VideoPreview video = VideoPreview.placeholder();
    await learningListService.addVideo(video, part: video.initialPart);
    final _FakePlaybackService service = _FakePlaybackService();
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: video,
          playbackService: service,
          learningListService: learningListService,
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    service.emitEnded();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));

    expect(tester.takeException(), isNull);
    final Rect playerBounds = tester.getRect(
      find.byKey(const Key('player-surface')),
    );
    final Rect promptBounds = tester.getRect(
      find.byKey(const Key('playback-completion-prompt')),
    );
    expect(promptBounds.height, lessThanOrEqualTo(125));
    final barBounds = tester.getRect(
      find.byKey(const Key('bottom-player-bar')),
    );
    expect(promptBounds.bottom, lessThanOrEqualTo(barBounds.top - 8));
    expect(promptBounds.top, greaterThanOrEqualTo(playerBounds.top));
  });

  /// 验证普通视频完播时不显示学习清单专属的完成或继续学习提示。
  testWidgets('非学习清单视频完播后不显示完成提示', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final _FakePlaybackService service = _FakePlaybackService();
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: VideoPreview.placeholder(),
          playbackService: service,
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    service.emitEnded();
    await tester.pump();
    await tester.pump();

    expect(find.byKey(const Key('playback-completion-prompt')), findsNothing);
  });

  /// 验证完播提示中的完成按钮仅更新已有学习任务，并让已完成状态留在卡片中。
  testWidgets('播放器完播后可以标记学习任务完成', (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1080, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final SharedPreferences preferences = await SharedPreferences.getInstance();
    final LearningListService learningListService = LearningListService(
      preferencesLoader: () async => preferences,
    );
    final VideoPreview video = VideoPreview.placeholder();
    await learningListService.addVideo(video, part: video.initialPart);
    final _FakePlaybackService service = _FakePlaybackService();
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: video,
          playbackService: service,
          learningListService: learningListService,
        ),
      ),
    );
    await tester.pumpAndSettle();

    service.emitEnded();
    await tester.pump();
    await tester.pump();
    await tester.tap(find.byKey(const Key('mark-learning-complete')));
    await tester.pumpAndSettle();

    final List<LearningListEntry> entries = await learningListService
        .loadEntries();
    expect(entries, hasLength(1));
    expect(entries.single.status, LearningListStatus.completed);
    expect(find.byKey(const Key('playback-completion-prompt')), findsOneWidget);
    expect(find.text('已标记完成'), findsWidgets);
  });

  /// 验证章节条固定在播放器内、可滚动显示标题、可跳转，并能从专用按钮打开面板。
  testWidgets('播放器显示四段视频进度并支持分段面板跳转', (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1080, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final _FakePlaybackService playbackService = _FakePlaybackService(
      duration: const Duration(seconds: 690),
    );
    final _FakePlayerEnhancementService enhancementService =
        _FakePlayerEnhancementService(
          metadata: const PlayerEnhancementMetadata(
            chapters: <VideoChapter>[
              VideoChapter(
                title: '什么是北京中轴线',
                start: Duration.zero,
                end: Duration(seconds: 68),
                imageUrl: 'https://i0.hdslb.com/bfs/vchapter/1629781561_0.jpg',
              ),
              VideoChapter(
                title: '王朝的接力',
                start: Duration(seconds: 68),
                end: Duration(seconds: 292),
              ),
              VideoChapter(
                title: '巨匠的思索',
                start: Duration(seconds: 292),
                end: Duration(seconds: 508),
              ),
              VideoChapter(
                title: '人间的烟火',
                start: Duration(seconds: 508),
                end: Duration(seconds: 690),
              ),
            ],
          ),
        );
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          interactionService: _FakePlayerInteractionService(),
          video: VideoPreview.placeholder(),
          playbackService: playbackService,
          playerEnhancementService: enhancementService,
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(find.byKey(const Key('video-chapter-strip')), findsOneWidget);
    expect(find.byKey(const Key('video-chapter-marquee-0')), findsOneWidget);
    final Rect playerBounds = tester.getRect(
      find.byKey(const Key('player-surface')),
    );
    final Rect chapterStripBounds = tester.getRect(
      find.byKey(const Key('video-chapter-strip')),
    );
    final Rect progressSliderBounds = tester.getRect(
      find.byKey(const Key('player-progress-slider')),
    );
    expect(chapterStripBounds.top, greaterThanOrEqualTo(playerBounds.top));
    expect(chapterStripBounds.bottom, lessThanOrEqualTo(playerBounds.bottom));
    expect(chapterStripBounds.height, 24);
    expect(
      chapterStripBounds.left,
      closeTo(progressSliderBounds.left + 8, 0.1),
    );
    expect(
      chapterStripBounds.right,
      closeTo(progressSliderBounds.right - 8, 0.1),
    );
    expect(find.byKey(const Key('video-chapter-button')), findsOneWidget);
    expect(find.text('王朝的接力'), findsOneWidget);

    final IconButton fullscreenButton = tester.widget<IconButton>(
      find.byWidgetPredicate(
        (Widget widget) => widget is IconButton && widget.tooltip == '进入全屏',
      ),
    );
    fullscreenButton.onPressed!();
    // 全屏轨道在横屏视口中复核，避免只验证竖屏状态标记。
    await tester.binding.setSurfaceSize(const Size(960, 540));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('video-chapter-strip')), findsOneWidget);
    final Rect fullscreenVisibleChapterBounds = tester.getRect(
      find.byKey(const Key('video-chapter-strip')),
    );
    final Rect fullscreenProgressSliderBounds = tester.getRect(
      find.byKey(const Key('player-progress-slider')),
    );
    expect(
      fullscreenVisibleChapterBounds.left,
      closeTo(fullscreenProgressSliderBounds.left + 8, 0.1),
    );
    expect(
      fullscreenVisibleChapterBounds.right,
      closeTo(fullscreenProgressSliderBounds.right - 8, 0.1),
    );
    await tester.tapAt(
      tester.getRect(find.byKey(const Key('player-surface'))).center,
    );
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const Key('video-chapter-strip')), findsOneWidget);
    final Rect hiddenControlsChapterBounds = tester.getRect(
      find.byKey(const Key('video-chapter-strip')),
    );
    final Rect miniProgressBounds = tester.getRect(
      find.byKey(const Key('mini-progress')),
    );
    expect(
      hiddenControlsChapterBounds.left,
      closeTo(miniProgressBounds.left, 0.1),
    );
    expect(
      hiddenControlsChapterBounds.right,
      closeTo(miniProgressBounds.right, 0.1),
    );
    await tester.tapAt(
      tester.getRect(find.byKey(const Key('player-surface'))).center,
    );
    await tester.pump(const Duration(milliseconds: 400));

    await tester.tap(
      find.byKey(const ValueKey<String>('video-chapter-strip-1')),
    );
    await tester.pump();
    expect(playbackService._position, const Duration(seconds: 68));

    await tester.tap(find.byKey(const Key('video-chapter-button')));
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byKey(const Key('video-chapter-panel')), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('video-chapter-preview-0')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('video-chapter-item-3')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const Key('video-chapter-progress-toggle')));
    await tester.pump(const Duration(milliseconds: 250));
    await tester.tap(
      find.descendant(
        of: find.byKey(const Key('video-chapter-panel')),
        matching: find.byTooltip('关闭'),
      ),
    );
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byKey(const Key('video-chapter-strip')), findsNothing);
  });

  /// 验证互动视频完播不会自动开分支，点击选项后才打开目标 CID 并加载下一节点。
  testWidgets('互动视频由用户选择剧情分支且不会自动连播', (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1080, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final _FakePlaybackService playbackService = _FakePlaybackService();
    final _FakePlayerEnhancementService enhancementService =
        _FakePlayerEnhancementService(
          metadata: const PlayerEnhancementMetadata(
            interaction: InteractiveVideoInfo(graphVersion: 1619916),
          ),
          initialNode: const InteractiveVideoNode(
            title: '初始界面',
            edgeId: 1,
            isLeaf: false,
            choices: <InteractiveVideoChoice>[
              InteractiveVideoChoice(
                edgeId: 46910898,
                cid: 40178418329,
                label: 'A 开始游戏',
              ),
              InteractiveVideoChoice(
                edgeId: 46910899,
                cid: 40178877072,
                label: 'B 离开游戏',
              ),
            ],
          ),
          branchNode: const InteractiveVideoNode(
            title: '起床',
            edgeId: 46910898,
            isLeaf: false,
            choices: <InteractiveVideoChoice>[
              InteractiveVideoChoice(
                edgeId: 46910900,
                cid: 40178419999,
                label: '继续寻找真相',
              ),
            ],
          ),
        );
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: VideoPreview.placeholder(),
          playbackService: playbackService,
          playerEnhancementService: enhancementService,
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    final int opensBeforeEnded = playbackService.openVideoRequests;
    playbackService.emitEnded();
    await tester.pump();
    await tester.pump();
    expect(
      find.byKey(const Key('interactive-video-choice-overlay')),
      findsOneWidget,
    );
    expect(find.byKey(const Key('playback-completion-prompt')), findsNothing);
    expect(playbackService.openVideoRequests, opensBeforeEnded);
    final Material firstChoiceCard = tester.widget<Material>(
      find.byKey(const ValueKey<String>('interactive-video-choice-0')),
    );
    expect(firstChoiceCard.color, const Color(0x70000000));

    final Rect controlsVisibleChoiceBounds = tester.getRect(
      find.byKey(const Key('interactive-video-choice-overlay')),
    );
    expect(
      tester
          .widget<AnimatedOpacity>(find.byKey(const Key('player-controls')))
          .opacity,
      1,
    );
    final surfaceBounds = tester.getRect(
      find.byKey(const Key('player-surface')),
    );
    await tester.tapAt(Offset(surfaceBounds.left + 8, surfaceBounds.center.dy));
    await tester.pump(const Duration(milliseconds: 340));
    await tester.pump(const Duration(milliseconds: 220));
    expect(
      tester
          .widget<AnimatedOpacity>(find.byKey(const Key('player-controls')))
          .opacity,
      0,
    );
    final Rect controlsHiddenChoiceBounds = tester.getRect(
      find.byKey(const Key('interactive-video-choice-overlay')),
    );
    expect(
      controlsHiddenChoiceBounds.top,
      greaterThan(controlsVisibleChoiceBounds.top + 50),
    );

    await tester.tapAt(Offset(surfaceBounds.left + 8, surfaceBounds.center.dy));
    await tester.pump(const Duration(milliseconds: 340));
    await tester.pump(const Duration(milliseconds: 220));
    final Rect liftedChoiceBounds = tester.getRect(
      find.byKey(const Key('interactive-video-choice-overlay')),
    );
    expect(liftedChoiceBounds.top, lessThan(controlsHiddenChoiceBounds.top));

    await tester.tap(
      find.byKey(const ValueKey<String>('interactive-video-choice-0')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(playbackService.openedCid, 40178418329);
    expect(enhancementService.requestedEdgeIds, <int?>[null, 46910898]);
    expect(
      find.byKey(const Key('interactive-video-choice-overlay')),
      findsNothing,
    );

    playbackService.emitEnded();
    await tester.pump();
    await tester.pump();
    expect(find.text('继续寻找真相'), findsOneWidget);
  });

  /// 验证 BV18ug66REzE 会在约八秒节点结束前 300 毫秒暂停并展示选项。
  testWidgets('互动视频在结尾前的毫秒提前量到达时显示选择', (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1080, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final _FakePlaybackService playbackService = _FakePlaybackService(
      duration: const Duration(seconds: 8),
    );
    final _FakePlayerEnhancementService enhancementService =
        _FakePlayerEnhancementService(
          metadata: const PlayerEnhancementMetadata(
            interaction: InteractiveVideoInfo(graphVersion: 1619916),
          ),
          initialNode: const InteractiveVideoNode(
            title: '初始界面',
            edgeId: 1,
            isLeaf: false,
            choicePromptLeadTime: Duration(milliseconds: 300),
            pauseVideoForChoice: true,
            choices: <InteractiveVideoChoice>[
              InteractiveVideoChoice(
                edgeId: 46910898,
                cid: 40178418329,
                label: 'A 开始游戏',
              ),
              InteractiveVideoChoice(
                edgeId: 46910899,
                cid: 40178877072,
                label: 'B 离开游戏',
              ),
            ],
          ),
        );
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: VideoPreview.placeholder(),
          playbackService: playbackService,
          playerEnhancementService: enhancementService,
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    await playbackService.play();
    playbackService.emitPosition(const Duration(seconds: 7));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 699));
    expect(
      find.byKey(const Key('interactive-video-choice-overlay')),
      findsNothing,
    );
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump();

    expect(playbackService.pauseRequests, 1);
    expect(
      find.byKey(const Key('interactive-video-choice-overlay')),
      findsOneWidget,
    );
    expect(find.byKey(const Key('playback-completion-prompt')), findsNothing);
  });

  /// 验证横向拖动不等待长按即可显示真实加载状态，只在松手时提交一次跳转。
  testWidgets('横向拖动立即提示预览正在加载并一次性跳转进度', (WidgetTester tester) async {
    final _FakePlaybackService service = _FakePlaybackService();
    final _FakeVideoShotService videoShotService = _FakeVideoShotService();
    final cache = _PendingVideoShotCache();
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: VideoPreview.placeholder(),
          playbackService: service,
          videoShotService: videoShotService,
          videoShotImageCache: cache,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final Rect playerBounds = tester.getRect(
      find.byKey(const Key('player-surface')),
    );
    final TestGesture gesture = await tester.startGesture(playerBounds.center);
    await gesture.moveBy(const Offset(300, 0));
    await tester.pump();

    expect(service.seekToRequests, 0);
    expect(service._speed, 1);
    expect(find.textContaining('跳转至'), findsOneWidget);
    expect(videoShotService.requests, 1);
    expect(find.byKey(const Key('video-shot-loading')), findsOneWidget);
    expect(find.byKey(const Key('video-shot-frame')), findsNothing);

    await gesture.up();
    await tester.pumpAndSettle();

    expect(service.seekToRequests, 1);
    expect(service._position, greaterThan(Duration.zero));
    expect(service._speed, 1);
    expect(find.byKey(const Key('video-shot-loading')), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    cache.pending.completeError(const ImageCacheCancelled());
    await tester.pump();
    cache.dispose();
  });

  /// 验证长视频横向拖动会按时长提高速度，但单次跳转仍限制在十分钟内。
  testWidgets('长视频横向拖动使用自适应速度并限制最大范围', (WidgetTester tester) async {
    final _FakePlaybackService service = _FakePlaybackService(
      duration: const Duration(hours: 4),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: VideoPreview.placeholder(),
          playbackService: service,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final Rect playerBounds = tester.getRect(
      find.byKey(const Key('player-surface')),
    );
    final TestGesture gesture = await tester.startGesture(playerBounds.center);
    await gesture.moveBy(const Offset(2000, 0));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();

    expect(service._position, const Duration(minutes: 10));
    expect(service.seekToRequests, 1);
  });

  /// 验证系统取消横向拖动时不会把预览位置写入原生播放器。
  testWidgets('取消横向拖动不会写入预览进度', (WidgetTester tester) async {
    final _FakePlaybackService service = _FakePlaybackService();
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: VideoPreview.placeholder(),
          playbackService: service,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final Rect playerBounds = tester.getRect(
      find.byKey(const Key('player-surface')),
    );
    final TestGesture gesture = await tester.startGesture(playerBounds.center);
    await gesture.moveBy(const Offset(300, 0));
    await tester.pump();
    await gesture.cancel();
    await tester.pumpAndSettle();

    expect(service.seekToRequests, 0);
    expect(service._position, Duration.zero);
    expect(find.textContaining('跳转至'), findsNothing);
  });

  /// 验证暂停时控制栏不会因旧计时器自动隐藏，继续播放后才恢复五秒自动收起。
  testWidgets('暂停时控制栏保持显示，播放时才自动隐藏', (WidgetTester tester) async {
    final _FakePlaybackService service = _FakePlaybackService();
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: VideoPreview.placeholder(),
          playbackService: service,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final Finder controls = find.byKey(const Key('player-controls'));

    await tester.pump(const Duration(seconds: 6));
    expect(tester.widget<AnimatedOpacity>(controls).opacity, 1);

    await tester.tap(find.byKey(const Key('play-pause-button')));
    await tester.pump();
    await tester.pump(const Duration(seconds: 6));
    expect(tester.widget<AnimatedOpacity>(controls).opacity, 0);
  });

  /// 验证全屏上下安全区内的竖滑不会调节亮度，而中间区域仍可正常调节。
  testWidgets('全屏竖滑会避开顶部和底部系统手势区', (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1080, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final _FakePlaybackService service = _FakePlaybackService();
    await tester.pumpWidget(
      MaterialApp(
        builder: (BuildContext context, Widget? child) {
          return MediaQuery(
            data: MediaQuery.of(context).copyWith(
              padding: const EdgeInsets.only(top: 36, bottom: 28),
              viewPadding: const EdgeInsets.only(top: 36, bottom: 28),
            ),
            child: child!,
          );
        },
        home: PlayerPage(
          video: VideoPreview.placeholder(),
          playbackService: service,
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final IconButton fullscreenButton = tester.widget<IconButton>(
      find.byWidgetPredicate(
        (Widget widget) => widget is IconButton && widget.tooltip == '进入全屏',
      ),
    );
    fullscreenButton.onPressed!();
    await tester.pumpAndSettle();
    final Rect playerBounds = tester.getRect(
      find.byKey(const Key('player-surface')),
    );

    await tester.dragFrom(
      Offset(playerBounds.left + 40, playerBounds.top + 20),
      const Offset(0, -180),
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(service.brightness, 0.5);

    await tester.dragFrom(
      Offset(playerBounds.left + 40, playerBounds.center.dy),
      const Offset(0, -180),
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(service.brightness, greaterThan(0.5));
    final double brightnessAfterMiddle = service.brightness;

    await tester.dragFrom(
      Offset(playerBounds.left + 40, playerBounds.bottom - 12),
      const Offset(0, -180),
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(service.brightness, brightnessAfterMiddle);
  });

  /// 验证超长分P标题在选集面板中使用独立两行竖向组件且不会布局溢出。
  testWidgets('分P超长标题在选集面板中保持可用', (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1080, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: _createLongPartTitleVideo(),
          playbackService: _FakePlaybackService(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.byKey(const Key('part-title-1')), findsOneWidget);
    await tester.tap(find.byKey(const Key('detail-part-selector-expand')));
    await tester.pump(const Duration(seconds: 6));
    expect(find.byKey(const Key('part-title-1')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  /// 验证全屏时系统返回键只退出全屏，不会直接关闭播放器页面。
  testWidgets('全屏返回键先退出全屏', (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1080, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: VideoPreview.placeholder(),
          playbackService: _FakePlaybackService(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final IconButton fullscreenButton = tester.widget<IconButton>(
      find.byWidgetPredicate(
        (Widget widget) => widget is IconButton && widget.tooltip == '进入全屏',
      ),
    );
    fullscreenButton.onPressed!();
    await tester.pumpAndSettle();

    expect(find.byTooltip('退出全屏'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byTooltip('进入全屏'), findsOneWidget);
    expect(find.byKey(const Key('player-surface')), findsOneWidget);
  });

  /// 验证横屏顶栏被明确固定在顶部，不会像截图中那样落到画面中央。
  testWidgets('全屏播放栏固定在画面顶部', (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(920, 2000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        builder: (BuildContext context, Widget? child) {
          return MediaQuery(
            data: MediaQuery.of(context).copyWith(
              padding: const EdgeInsets.only(top: 350),
              viewPadding: const EdgeInsets.only(top: 350),
            ),
            child: child!,
          );
        },
        home: PlayerPage(
          video: _createLongTitleVideo(),
          playbackService: _FakePlaybackService(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final IconButton fullscreenButton = tester.widget<IconButton>(
      find.byWidgetPredicate(
        (Widget widget) => widget is IconButton && widget.tooltip == '进入全屏',
      ),
    );
    fullscreenButton.onPressed!();
    await tester.binding.setSurfaceSize(const Size(2000, 920));
    await tester.pump(const Duration(milliseconds: 300));

    expect(tester.getTopLeft(find.byKey(const Key('top-player-bar'))).dy, 0);
    expect(tester.getCenter(find.byTooltip('返回')).dy, lessThan(100));
    expect(tester.takeException(), isNull);
  });

  /// 验证全屏顶部同排显示长目标、剩余时间、本地时间和电量，长目标会进入循环滚动。
  testWidgets('全屏顶部显示专注目标时间和电量', (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1080, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final FocusTimerController focusController = FocusTimerController(
      tickInterval: const Duration(days: 1),
    );
    addTearDown(focusController.dispose);
    await focusController.initialize();
    const String longGoal = '完成今天最重要的Flutter专注计时功能';
    await focusController.startFocus(
      goal: longGoal,
      duration: const Duration(minutes: 25),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: VideoPreview.placeholder(),
          playbackService: _FakePlaybackService(),
          deviceStatusService: const _FakeDeviceStatusService(73),
          appPlatform: AppPlatform.android,
          focusTimerController: focusController,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final IconButton fullscreenButton = tester.widget<IconButton>(
      find.byWidgetPredicate(
        (Widget widget) => widget is IconButton && widget.tooltip == '进入全屏',
      ),
    );
    fullscreenButton.onPressed!();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();

    expect(find.byKey(const Key('fullscreen-device-status')), findsOneWidget);
    expect(find.text('73%'), findsOneWidget);
    expect(find.text('Wi-Fi'), findsOneWidget);
    expect(find.byKey(const Key('fullscreen-focus-status')), findsOneWidget);
    expect(find.byKey(const Key('fullscreen-focus-remaining')), findsOneWidget);
    expect(
      tester.getSize(find.byKey(const Key('fullscreen-focus-goal'))).width,
      lessThanOrEqualTo(120),
    );
    final Text focusRemaining = tester.widget<Text>(
      find.byKey(const Key('fullscreen-focus-remaining')),
    );
    expect(focusRemaining.data, matches(RegExp(r'^\d{2}:\d{2}$')));
    expect(find.text(longGoal), findsNWidgets(2));
    expect(
      tester.getTopLeft(find.byKey(const Key('fullscreen-device-status'))).dy,
      lessThan(24),
    );
    final double focusY = tester
        .getCenter(find.byKey(const Key('fullscreen-focus-status')))
        .dy;
    expect(
      tester.getCenter(find.byKey(const Key('fullscreen-local-clock'))).dy,
      closeTo(focusY, 2),
    );
    expect(
      tester.getCenter(find.byKey(const Key('fullscreen-battery'))).dy,
      closeTo(focusY, 2),
    );
    expect(
      tester.getCenter(find.byKey(const Key('player-network-type'))).dx,
      lessThan(
        tester.getCenter(find.byKey(const Key('fullscreen-battery'))).dx,
      ),
    );
    await focusController.endFocusEarly();
    await tester.pump();
  });

  /// 验证 Windows 全屏播放器隐藏网络类型，但仍显示可获取的笔记本电量。
  testWidgets('Windows 全屏播放器隐藏网络类型并显示电量', (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1080, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: VideoPreview.placeholder(),
          playbackService: _FakePlaybackService(),
          deviceStatusService: const _FakeDeviceStatusService(
            81,
            networkType: DeviceNetworkType.wifi,
          ),
          appPlatform: AppPlatform.windows,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final IconButton fullscreenButton = tester.widget<IconButton>(
      find.byWidgetPredicate(
        (Widget widget) => widget is IconButton && widget.tooltip == '进入全屏',
      ),
    );
    fullscreenButton.onPressed!();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('81%'), findsOneWidget);
    expect(find.byKey(const Key('player-network-type')), findsNothing);
  });

  /// 验证 Windows 原生服务无法读取电量时，播放器不显示空电量占位内容。
  testWidgets('Windows 无法获取电量时隐藏电量', (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1080, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: VideoPreview.placeholder(),
          playbackService: _FakePlaybackService(),
          deviceStatusService: const _FakeDeviceStatusService(null),
          appPlatform: AppPlatform.windows,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final IconButton fullscreenButton = tester.widget<IconButton>(
      find.byWidgetPredicate(
        (Widget widget) => widget is IconButton && widget.tooltip == '进入全屏',
      ),
    );
    fullscreenButton.onPressed!();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byKey(const Key('fullscreen-battery')), findsNothing);
    expect(find.byKey(const Key('player-network-type')), findsNothing);
  });

  /// 验证播放器快进只改变视频进度，不改变会话的计划倒计时。
  testWidgets('播放器快进不改变专注会话剩余时间', (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1080, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final VideoPreview video = VideoPreview.placeholder();
    final _FakePlaybackService playbackService = _FakePlaybackService();
    final FocusTimerController focusController = FocusTimerController(
      tickInterval: const Duration(days: 1),
    );
    addTearDown(focusController.dispose);
    await focusController.initialize();
    await focusController.startFocus(
      goal: '看完当前分P',
      duration: const Duration(minutes: 3, seconds: 32),
      sourceBvid: video.bvid,
      sourcePartCid: video.initialPart.cid,
      sourcePartPageNumber: video.initialPart.pageNumber,
      sourcePartTitle: video.initialPart.title,
      completeOnPartEnd: true,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: video,
          playbackService: playbackService,
          deviceStatusService: const _FakeDeviceStatusService(80),
          focusTimerController: focusController,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await playbackService.seekTo(const Duration(minutes: 1));
    await tester.pump();
    final IconButton fullscreenButton = tester.widget<IconButton>(
      find.byWidgetPredicate(
        (Widget widget) => widget is IconButton && widget.tooltip == '进入全屏',
      ),
    );
    fullscreenButton.onPressed!();
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      tester
          .widget<Text>(find.byKey(const Key('fullscreen-focus-remaining')))
          .data,
      '03:32',
    );

    await playbackService.seekTo(const Duration(minutes: 2));
    await tester.pump();
    expect(
      tester
          .widget<Text>(find.byKey(const Key('fullscreen-focus-remaining')))
          .data,
      '03:32',
    );
    await focusController.endFocusEarly();
    await tester.pump();
  });

  /// 验证主界面提前终止时即使取帧为空，播放器仍会暂停并保存结束位置。
  testWidgets('播放器管理专注并在提前终止时安全暂停', (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1080, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final FocusTimerController focusController = FocusTimerController(
      tickInterval: const Duration(days: 1),
    );
    addTearDown(focusController.dispose);
    await focusController.initialize();
    final VideoPreview video = VideoPreview.placeholder();
    await focusController.startFocus(
      goal: '完成播放器专注联动',
      duration: const Duration(minutes: 25),
      sourceBvid: video.bvid,
      sourceVideoTitle: video.title,
      sourcePartCid: video.initialPart.cid,
      sourcePartPageNumber: video.initialPart.pageNumber,
      sourcePartTitle: video.initialPart.title,
    );
    final _FakePlaybackService playbackService = _FakePlaybackService(
      frameCapturePath: null,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: video,
          playbackService: playbackService,
          focusTimerController: focusController,
          appPlatform: AppPlatform.android,
        ),
      ),
    );
    await tester.pump();

    expect(find.byKey(const Key('player-focus-button')), findsOneWidget);
    final IconButton focusButton = tester.widget<IconButton>(
      find.byKey(const Key('player-focus-button')),
    );
    focusButton.onPressed!();
    await tester.pumpAndSettle();
    expect(find.text('专注时可以自动开启勿扰'), findsOneWidget);
    await tester.tap(find.text('稍后设置'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('player-focus-active')), findsOneWidget);
    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();
    final int capturesBeforeTermination = playbackService.frameCaptureRequests;

    await playbackService.play();
    await tester.pump();
    await playbackService.seekTo(const Duration(seconds: 42));
    await tester.pump();
    await focusController.endFocusEarly();
    await tester.pumpAndSettle();

    expect(playbackService.pauseRequests, 1);
    expect(playbackService.frameCaptureRequests, capturesBeforeTermination + 1);
    expect(focusController.history.single.sourceFramePath, isNull);
    expect(
      focusController.history.single.sourcePosition,
      const Duration(seconds: 42),
    );
    expect(find.text('专注已结束，视频已暂停'), findsOneWidget);
  });

  /// 在真实播放器全屏更多菜单中打开字幕入口，供字幕异步回归使用。
  Future<void> openSubtitleMenu(WidgetTester tester) async {
    if (find.byKey(const Key('more-settings-menu')).evaluate().isEmpty) {
      tester.widget<IconButton>(find.byTooltip('进入全屏')).onPressed!();
      await tester.pumpAndSettle();
    }
    await openPlayerTools(tester);
    await tapPlayerTool(tester, 'player-subtitle-menu-item');
    await tester.pumpAndSettle();
  }

  const subtitleTrack = SubtitleTrack(
    id: '101',
    language: 'zh-CN',
    label: '测试中文字幕',
    isLocked: false,
  );
  const subtitleTracks = SubtitleTrackLoadResult(
    status: SubtitleLoadStatus.available,
    message: '',
    tracks: [subtitleTrack],
  );
  const subtitleCues = SubtitleCueLoadResult(
    status: SubtitleLoadStatus.available,
    message: '',
    cues: [
      SubtitleCue(
        from: Duration.zero,
        to: Duration(minutes: 1),
        content: '第一 P 的字幕',
      ),
    ],
  );

  const englishSubtitle = SubtitleTrack(
    id: 'en',
    language: 'en',
    label: '测试英文字幕',
    isLocked: false,
  );
  const aiSubtitle = SubtitleTrack(
    id: 'ai',
    language: 'ai-zh',
    label: '测试自动字幕',
    isLocked: false,
    sourceType: 1,
  );
  const multipleSubtitleTracks = SubtitleTrackLoadResult(
    status: SubtitleLoadStatus.available,
    message: '',
    tracks: [
      englishSubtitle,
      SubtitleTrack(
        id: 'locked',
        language: 'zh-Hans',
        label: '锁定字幕',
        isLocked: true,
        sourceType: 1,
      ),
      aiSubtitle,
      subtitleTrack,
    ],
  );

  for (final (priority, failAi, expectedTracks) in [
    (SubtitlePriority.chineseCcFirst, false, ['101']),
    (SubtitlePriority.chineseAiFirst, false, ['ai']),
    (SubtitlePriority.chineseAiFirst, true, ['ai', '101']),
    (SubtitlePriority.trackOrder, false, ['en']),
  ]) {
    testWidgets('自动字幕 ${priority.name}${failAi ? ' 回退' : ''} 从恢复分 P 读取', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({
        PlaybackPreferencesService.autoEnableSubtitlesKey: true,
        PlaybackPreferencesService.subtitlePriorityKey: priority.name,
      });
      final overlays = _FakePlayerOverlayService(
        tracksResult: multipleSubtitleTracks,
        cuesResult: subtitleCues,
        cuesLoader: (_, id) async => failAi && id == 'ai'
            ? const SubtitleCueLoadResult.empty()
            : subtitleCues,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: PlayerPage(
            video: _createMultiPartVideo(),
            playbackService: _FakePlaybackService(),
            initialPartCid: 137649200,
            playerOverlayService: overlays,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(overlays.subtitleTrackRequests, [137649200]);
      expect(overlays.subtitleCueTrackIds, expectedTracks);
      expect(find.byKey(const Key('active-subtitle')), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  for (final manualTrack in [false, true]) {
    testWidgets('手动${manualTrack ? '选轨' : '关闭'}优先于迟到的自动字幕，换分 P 后恢复自动选择', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({
        PlaybackPreferencesService.autoEnableSubtitlesKey: true,
      });
      await tester.binding.setSurfaceSize(const Size(1080, 2400));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final pending = Completer<SubtitleCueLoadResult>();
      final overlays = _FakePlayerOverlayService(
        tracksResult: multipleSubtitleTracks,
        cuesResult: subtitleCues,
        cuesLoader: (cid, id) => cid == 137649199 && id == subtitleTrack.id
            ? pending.future
            : Future.value(subtitleCues),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: PlayerPage(
            video: _createMultiPartVideo(),
            playbackService: _FakePlaybackService(),
            playerOverlayService: overlays,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(overlays.subtitleCueTrackIds, ['101']);
      await openSubtitleMenu(tester);
      await tester.tap(find.text(manualTrack ? englishSubtitle.label : '关闭字幕'));
      await tester.pumpAndSettle();
      pending.complete(
        const SubtitleCueLoadResult(
          status: SubtitleLoadStatus.available,
          message: '',
          cues: [
            SubtitleCue(
              from: Duration.zero,
              to: Duration(minutes: 1),
              content: '已失效的自动字幕',
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('已失效的自动字幕'), findsNothing);
      expect(
        find.byKey(const Key('active-subtitle')),
        manualTrack ? findsOneWidget : findsNothing,
      );

      // A track refresh during the same part preserves the manual choice.
      await openSubtitleMenu(tester);
      await tester.tap(find.byTooltip('刷新字幕列表'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('active-subtitle')),
        manualTrack ? findsOneWidget : findsNothing,
      );
      await tester.tap(find.byTooltip('关闭字幕设置'));
      await tester.pumpAndSettle();
      final exitFullscreen = find.byTooltip('退出全屏');
      if (exitFullscreen.evaluate().isNotEmpty) {
        tester.widget<IconButton>(exitFullscreen).onPressed!();
        await tester.pumpAndSettle();
      }
      await tester.tap(find.byKey(const Key('part-2')));
      await tester.pumpAndSettle();
      expect(overlays.subtitleCueRequests.last, 137649200);
      expect(overlays.subtitleCueTrackIds.last, '101');
      expect(find.byKey(const Key('active-subtitle')), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('字幕会话清理撤销在途自动请求，仍可手动选择', (tester) async {
    SharedPreferences.setMockInitialValues({
      PlaybackPreferencesService.autoEnableSubtitlesKey: true,
    });
    final pending = Completer<SubtitleCueLoadResult>();
    var reads = 0;
    final overlays = _FakePlayerOverlayService(
      tracksResult: subtitleTracks,
      cuesResult: subtitleCues,
      cuesLoader: (_, _) async => ++reads == 1 ? pending.future : subtitleCues,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: _createMultiPartVideo(),
          playbackService: _FakePlaybackService(),
          playerOverlayService: overlays,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(reads, 1);
    CacheLifecycle.clearSubtitles();
    pending.complete(subtitleCues);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('active-subtitle')), findsNothing);
    expect(reads, 1);
    await openSubtitleMenu(tester);
    await tester.tap(find.text(subtitleTrack.label));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('active-subtitle')), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  Future<void> captureSubtitleLayout(WidgetTester tester, String name) async {
    if (Platform.environment['FOCUBILI_LAYOUT_CAPTURE'] != '1') return;
    await tester.runAsync(() async {
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(const Key('subtitle-layout-capture')),
      );
      final image = await boundary.toImage(pixelRatio: 1);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      final file = File('evidence/subtitle-layout/$name.png');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(bytes!.buffer.asUint8List());
      image.dispose();
    });
  }

  for (final layout in [
    (
      name: '横屏',
      size: const Size(960, 540),
      full: false,
      chapters: true,
      flags: false,
      font: 16.0,
      scale: 1.0,
      safe: 0.0,
      text: '第一 P 的字幕',
    ),
    (
      name: '竖屏',
      size: const Size(390, 844),
      full: false,
      chapters: true,
      flags: false,
      font: 16.0,
      scale: 1.0,
      safe: 0.0,
      text: '第一 P 的字幕',
    ),
    (
      name: '横屏全屏大字安全区',
      size: const Size(960, 540),
      full: true,
      chapters: true,
      flags: false,
      font: 24.0,
      scale: 1.4,
      safe: 24.0,
      text: '第一行字幕\n第二行字幕\n第三行字幕',
    ),
    (
      name: '竖屏全屏旗标安全区',
      size: const Size(540, 960),
      full: true,
      chapters: true,
      flags: true,
      font: 32.0,
      scale: 1.3,
      safe: 34.0,
      text: '第一行字幕\n第二行字幕\n第三行字幕',
    ),
    (
      name: '普通进度条',
      size: const Size(720, 440),
      full: true,
      chapters: false,
      flags: false,
      font: 22.0,
      scale: 1.2,
      safe: 20.0,
      text: '第一行字幕\n第二行字幕',
    ),
  ]) {
    testWidgets('字幕避让隐藏控制栏的分段进度条-${layout.name}', (tester) async {
      SharedPreferences.setMockInitialValues({});
      await const PlaybackPreferencesService().saveSubtitleFontSize(
        layout.font,
      );
      await tester.binding.setSurfaceSize(layout.size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      for (final font in [
        ('SubtitleLayout', 'C:/Windows/Fonts/msyh.ttc'),
        (
          'MaterialIcons',
          'C:/Users/L1XU4N/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
        ),
      ]) {
        if (File(font.$2).existsSync()) {
          final loader = FontLoader(font.$1)
            ..addFont(
              Future.value(
                ByteData.sublistView(File(font.$2).readAsBytesSync()),
              ),
            );
          await loader.load();
        }
      }
      final uiScale = AppTextScaleController();
      await uiScale.initialize();
      addTearDown(uiScale.dispose);
      final notes = VideoNoteService();
      if (layout.flags) await notes.saveNote(_flagNote('布局测试', 42));
      final playback = _FakePlaybackService();
      await tester.pumpWidget(
        RepaintBoundary(
          key: const Key('subtitle-layout-capture'),
          child: MaterialApp(
            theme: ThemeData(fontFamily: 'SubtitleLayout'),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(layout.scale),
                padding: EdgeInsets.only(bottom: layout.safe),
                viewPadding: EdgeInsets.only(bottom: layout.safe),
              ),
              child: AppTextScale(controller: uiScale, child: child!),
            ),
            home: PlayerPage(
              video: _createMultiPartVideo(),
              playbackService: playback,
              videoNoteService: notes,
              interactionService: _FakePlayerInteractionService(),
              playerOverlayService: _FakePlayerOverlayService(
                tracksResult: subtitleTracks,
                cuesResult: SubtitleCueLoadResult(
                  status: SubtitleLoadStatus.available,
                  message: '',
                  cues: [
                    SubtitleCue(
                      from: Duration.zero,
                      to: const Duration(minutes: 1),
                      content: layout.text.replaceAll(r'\n', '\n'),
                    ),
                  ],
                ),
              ),
              playerEnhancementService: _FakePlayerEnhancementService(
                metadata: PlayerEnhancementMetadata(
                  chapters: layout.chapters
                      ? const [
                          VideoChapter(
                            title: '第一段',
                            start: Duration.zero,
                            end: Duration(minutes: 1),
                          ),
                          VideoChapter(
                            title: '第二段',
                            start: Duration(minutes: 1),
                            end: Duration(minutes: 2),
                          ),
                        ]
                      : const [],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await openSubtitleMenu(tester);
      final trackOption = find.text('测试中文字幕');
      await tester.ensureVisible(trackOption);
      await tester.pumpAndSettle();
      await tester.tap(trackOption.hitTestable());
      await tester.pumpAndSettle();
      final toggle = find.byTooltip(layout.full ? '进入全屏' : '退出全屏');
      if (toggle.evaluate().isNotEmpty) {
        await tester.tap(toggle);
        await tester.pumpAndSettle();
      }
      void expectClear() {
        final viewport = tester.getRect(
          find.byKey(const Key('player-feedback-viewport')),
        );
        final subtitle = tester.getRect(
          find.byKey(const Key('active-subtitle')),
        );
        expect(subtitle.top - 5, greaterThanOrEqualTo(viewport.top - .01));
        expect(subtitle.bottom + 5, lessThanOrEqualTo(viewport.bottom + .01));
        final annotations = find.byKey(
          const Key('player-timeline-annotations'),
        );
        if (annotations.evaluate().isNotEmpty) {
          expect(
            subtitle.bottom + 5,
            lessThanOrEqualTo(tester.getRect(annotations).top - 8 + .01),
          );
        }
      }

      expectClear();
      await captureSubtitleLayout(tester, '${layout.name}-controls');
      await tester.tapAt(
        tester.getCenter(find.byKey(const Key('player-surface'))),
      );
      await tester.pump(const Duration(milliseconds: 400));
      // During the fade both control regions remain reserved.
      expectClear();
      await tester.pump(const Duration(milliseconds: 240));
      expect(
        tester
            .widget<AnimatedOpacity>(find.byKey(const Key('player-controls')))
            .opacity,
        0,
      );
      expectClear();
      expect(
        find.byKey(const Key('collapsed-timeline-overlay')),
        layout.chapters ? findsOneWidget : findsNothing,
      );
      await captureSubtitleLayout(tester, '${layout.name}-hidden');
      final captionHeight = tester
          .getSize(find.byKey(const Key('active-subtitle')))
          .height;
      uiScale.preview(2.0);
      await tester.pumpAndSettle();
      expectClear();
      expect(
        tester.getSize(find.byKey(const Key('active-subtitle'))).height,
        closeTo(captionHeight, .01),
        reason: 'UI scale must not alter playback subtitle size',
      );
      await captureSubtitleLayout(tester, '${layout.name}-ui200-hidden');

      // The collapsed chapter strip remains tappable after moving into the viewport.
      if (layout.chapters) {
        await tester.tap(
          find.byKey(const ValueKey<String>('video-chapter-strip-1')),
        );
        await tester.pump();
        expect(playback._position, const Duration(minutes: 1));
        playback.emitPosition(Duration.zero);
        await tester.pump();
      }
      if (tester
              .widget<AnimatedOpacity>(find.byKey(const Key('player-controls')))
              .opacity ==
          0) {
        await tester.tapAt(
          tester.getCenter(find.byKey(const Key('player-surface'))),
        );
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump(const Duration(milliseconds: 240));
      }
      expect(
        tester
            .widget<AnimatedOpacity>(find.byKey(const Key('player-controls')))
            .opacity,
        1,
      );
      expectClear();
      if (layout.full) {
        await tester.tap(find.byTooltip('锁定播放器'));
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump(const Duration(milliseconds: 240));
        expectClear();
        final lock = tester.getRect(find.byTooltip('解锁播放器'));
        expect(
          tester
              .getRect(find.byKey(const Key('active-subtitle')))
              .inflate(5)
              .overlaps(lock),
          false,
        );
        await captureSubtitleLayout(tester, '${layout.name}-locked');
        await tester.tap(find.byTooltip('解锁播放器'));
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump(const Duration(milliseconds: 240));
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  /// 旧分 P 暂停回包晚于换视频时，字幕参数也必须保持新视频的正确配对。
  testWidgets('跨视频切换会撤销旧分P避免字幕BV与CID串台', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.binding.setSurfaceSize(const Size(1080, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    var blockNextPause = false;
    final paused = Completer<void>();
    final releasePause = Completer<void>();
    final playback = _FakePlaybackService(
      // 只挂起旧分 P 的第一次暂停，新视频的暂停仍正常完成。
      pauseGate: () async {
        if (blockNextPause) {
          blockNextPause = false;
          paused.complete();
          await releasePause.future;
        }
      },
    );
    final overlays = _FakePlayerOverlayService(
      tracksResult: subtitleTracks,
      cuesResult: subtitleCues,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: _createCollectionVideo(),
          playbackService: playback,
          bilibiliService: _CollectionSwitchVideoService(),
          playerOverlayService: overlays,
          interactionService: _FakePlayerInteractionService(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    blockNextPause = true;
    tester
        .widget<IconButton>(find.byKey(const Key('next-part-button')))
        .onPressed!();
    await tester.pumpAndSettle();
    expect(paused.isCompleted, isTrue);
    await tester.tap(find.byKey(const Key('collection-preview-BV1Q541167Qg')));
    await tester.pumpAndSettle();
    expect(playback.openedBvid, 'BV1Q541167Qg');
    expect(playback.openedCid, 137649300);
    releasePause.complete();
    await tester.pumpAndSettle();
    await openSubtitleMenu(tester);
    expect(overlays.subtitleTrackRequests.last, 137649300);
    expect(playback.openedCid, 137649300);
  });

  /// 旧字幕正文返回时，即使切回相同 BV/CID，也只能显示当前代次选择的正文。
  for (final roundTrip in [false, true]) {
    testWidgets(roundTrip ? '字幕正文按代次隔离同分P往返切换' : '字幕正文晚到不能覆盖其他视频', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      await tester.binding.setSurfaceSize(const Size(1080, 2400));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final pendingCues = Completer<SubtitleCueLoadResult>();
      var reads = 0;
      const currentCues = SubtitleCueLoadResult(
        status: SubtitleLoadStatus.available,
        message: '',
        cues: [
          SubtitleCue(
            from: Duration.zero,
            to: Duration(minutes: 1),
            content: '当前请求的字幕',
          ),
        ],
      );
      final playback = _FakePlaybackService();
      final overlays = _FakePlayerOverlayService(
        tracksResult: subtitleTracks,
        cuesResult: currentCues,
        cuesLoader: (_, _) async =>
            ++reads == 1 ? pendingCues.future : currentCues,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: PlayerPage(
            video: _createCollectionVideo(),
            playbackService: playback,
            bilibiliService: _CollectionSwitchVideoService(),
            playerOverlayService: overlays,
            interactionService: _FakePlayerInteractionService(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await openSubtitleMenu(tester);
      await tester.tap(find.text('测试中文字幕'));
      await tester.pumpAndSettle();
      expect(overlays.subtitleCueIdentities, [('BV1GJ411x7h7', 137649199)]);
      if (roundTrip) {
        tester
            .widget<IconButton>(find.byKey(const Key('next-part-button')))
            .onPressed!();
        await tester.pumpAndSettle();
        tester
            .widget<IconButton>(find.byKey(const Key('previous-part-button')))
            .onPressed!();
        await tester.pumpAndSettle();
      } else {
        await tester.tap(
          find.byKey(const Key('collection-preview-BV1Q541167Qg')),
        );
        await tester.pumpAndSettle();
      }
      await openSubtitleMenu(tester);
      await tester.tap(find.text('测试中文字幕'));
      await tester.pumpAndSettle();
      expect(
        overlays.subtitleCueIdentities.last,
        roundTrip ? ('BV1GJ411x7h7', 137649199) : ('BV1Q541167Qg', 137649300),
      );
      expect(find.text('当前请求的字幕'), findsOneWidget);
      pendingCues.complete(subtitleCues);
      await tester.pumpAndSettle();
      expect(find.text('第一 P 的字幕'), findsNothing);
      expect(find.text('当前请求的字幕'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  /// 音频面板独立居中，字幕进出和切换提示的消失都不能推挤计时位置。
  testWidgets('听视频计时位置不受字幕和临时提示影响', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.binding.setSurfaceSize(const Size(800, 600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final service = _FakeListeningPlaybackService();
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: VideoPreview.placeholder(),
          playbackService: service,
          playerOverlayService: _FakePlayerOverlayService(
            tracksResult: subtitleTracks,
            cuesResult: subtitleCues,
          ),
          interactionService: _FakePlayerInteractionService(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await openSubtitleMenu(tester);
    await tester.tap(find.text('测试中文字幕'));
    await tester.pumpAndSettle();
    service.emitPosition(const Duration(seconds: 70));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('active-subtitle')), findsNothing);
    tester
        .widget<IconButton>(
          find.byWidgetPredicate(
            (widget) => widget is IconButton && widget.tooltip == '进入全屏',
          ),
        )
        .onPressed!();
    await tester.pumpAndSettle();
    await openPlayerTools(tester);
    await tapPlayerTool(tester, 'listening-menu-item');
    await tester.pump(const Duration(milliseconds: 300));
    final progress = find.byKey(const Key('listening-time-progress'));
    final center = tester.getCenter(progress);
    expect(find.byKey(const Key('player-floating-notice')), findsOneWidget);
    expect(
      tester.getCenter(find.byKey(const Key('audio-only-surface'))),
      tester.getCenter(find.byKey(const Key('player-surface'))),
    );
    service.emitPosition(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('active-subtitle')), findsOneWidget);
    expect(tester.getCenter(progress), center);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('player-floating-notice')), findsNothing);
    expect(tester.getCenter(progress), center);
    service.emitPosition(const Duration(seconds: 70));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('active-subtitle')), findsNothing);
    expect(tester.getCenter(progress), center);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  /// 听视频入口切换真实状态视图，并把定时与取消交给后端。
  testWidgets('听视频入口与后台定时保持一致', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.binding.setSurfaceSize(const Size(800, 600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final service = _FakeListeningPlaybackService();
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: VideoPreview.placeholder(),
          playbackService: service,
          playerOverlayService: _FakePlayerOverlayService(
            tracksResult: const SubtitleTrackLoadResult.empty(),
            cuesResult: const SubtitleCueLoadResult.empty(),
          ),
          interactionService: _FakePlayerInteractionService(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('danmaku-toggle')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('danmaku-canvas')), findsOneWidget);
    await openPlayerTools(tester);
    await tapPlayerTool(tester, 'listening-menu-item');
    await tester.pumpAndSettle();
    expect(service.audioOnly, isTrue);
    expect(find.byKey(const Key('danmaku-canvas')), findsNothing);
    expect(find.byKey(const Key('audio-only-surface')), findsOneWidget);
    expect(find.byKey(const Key('listening-sleep-timer')), findsNothing);
    expect(find.byKey(const Key('listening-return-video')), findsNothing);
    expect(find.byKey(const Key('listening-time-progress')), findsOneWidget);
    expect(find.text('00:00/03:32'), findsOneWidget);
    await openPlayerTools(tester);
    await tapPlayerTool(tester, 'sleep-timer-menu-item');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('sleep-timer-15-minutes')));
    await tester.pumpAndSettle();
    expect(service.timerDuration, const Duration(minutes: 15));
    await openPlayerTools(tester);
    await tapPlayerTool(tester, 'sleep-timer-menu-item');
    await tester.pumpAndSettle();
    expect(find.text('剩余时间：15:00 后暂停'), findsOneWidget);
    service.timerDuration = const Duration(minutes: 14, seconds: 59);
    service._emit();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('剩余时间：14:59 后暂停'), findsOneWidget);
    await tester.tap(find.byKey(const Key('sleep-timer-off')));
    await tester.pumpAndSettle();
    expect(service.timerDuration, isNull);
    await openPlayerTools(tester);
    await tapPlayerTool(tester, 'listening-menu-item');
    await tester.pumpAndSettle();
    expect(service.audioOnly, isFalse);
    expect(find.byKey(const Key('danmaku-canvas')), findsOneWidget);
    expect(find.byKey(const Key('audio-only-surface')), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  /// 自定义命中范围生效，同向跳转累计、反向重置，动画会消失且可关闭。
  testWidgets('自定义双击区域与累计动画生效', (tester) async {
    SharedPreferences.setMockInitialValues({});
    const preferences = PlaybackPreferencesService();
    await preferences.saveDoubleTapRegions(
      const DoubleTapRegions(leftWidth: 0.2, rightWidth: 0.2, height: 0.6),
    );
    final service = _FakePlaybackService();
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: VideoPreview.placeholder(),
          playbackService: service,
          playbackPreferencesService: preferences,
          playerOverlayService: _FakePlayerOverlayService(
            tracksResult: const SubtitleTrackLoadResult.empty(),
            cuesResult: const SubtitleCueLoadResult.empty(),
          ),
          interactionService: _FakePlayerInteractionService(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final surface = tester.getRect(find.byKey(const Key('player-surface')));

    /// 发出一个完整双击序列，保留短时间连续操作的间隔。
    Future<void> doubleTap(double x, double y) async {
      final point = Offset(
        surface.left + surface.width * x,
        surface.top + surface.height * y,
      );
      await tester.tapAt(point);
      await tester.pump(const Duration(milliseconds: 60));
      await tester.tapAt(point);
      await tester.pump(const Duration(milliseconds: 120));
    }

    await doubleTap(0.9, 0.5);
    await doubleTap(0.9, 0.5);
    expect(find.text('快进 10 秒'), findsOneWidget);
    expect(service._position, const Duration(seconds: 10));
    await doubleTap(0.1, 0.5);
    expect(find.text('快退 5 秒'), findsOneWidget);
    expect(service._position, const Duration(seconds: 5));
    await tester.pump(const Duration(milliseconds: 1300));
    expect(find.byType(PlayerSeekFeedback), findsNothing);
    // 自定义右区从 80% 开始，75% 仍是播放暂停；默认会把此处当作快进。
    await doubleTap(0.75, 0.5);
    expect(service._isPlaying, isTrue);
    expect(find.byType(PlayerActionFeedback), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 750));
    expect(find.byType(PlayerActionFeedback), findsNothing);
    // 右侧上方位于自定义高度之外，应暂停而非快进。
    await doubleTap(0.9, 0.15);
    expect(service._isPlaying, isFalse);
    expect(service.seekByRequests, 3);
    expect(find.byType(PlayerActionFeedback), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await preferences.savePlaybackActionAnimation(false);
    final quietService = _FakePlaybackService();
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: VideoPreview.placeholder(),
          playbackService: quietService,
          playbackPreferencesService: preferences,
          playerOverlayService: _FakePlayerOverlayService(
            tracksResult: const SubtitleTrackLoadResult.empty(),
            cuesResult: const SubtitleCueLoadResult.empty(),
          ),
          interactionService: _FakePlayerInteractionService(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await quietService.play();
    await tester.pump();
    expect(find.byType(PlayerActionFeedback), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('同视频连续刷新字幕始终请求同一BV和CID', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.binding.setSurfaceSize(const Size(1080, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final overlays = _FakePlayerOverlayService(
      tracksResult: subtitleTracks,
      cuesResult: subtitleCues,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: _createMultiPartVideo(),
          playbackService: _FakePlaybackService(),
          playerOverlayService: overlays,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await openSubtitleMenu(tester);
    for (var i = 0; i < 4; i++) {
      await tester.tap(find.byKey(const Key('refresh-subtitle-tracks')));
      await tester.pumpAndSettle();
    }
    expect(
      overlays.subtitleTrackIdentities,
      List.filled(5, ('BV1GJ411x7h7', 137649199)),
    );
    expect(overlays.subtitleCueRequests, isEmpty);
    await tester.tap(find.text('测试中文字幕'));
    await tester.pumpAndSettle();
    expect(find.text('第一 P 的字幕'), findsOneWidget);
    expect(overlays.subtitleCueIdentities, [('BV1GJ411x7h7', 137649199)]);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('字幕超出当前分P时长仅提示诊断并保留显示', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.binding.setSurfaceSize(const Size(1080, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final overlays = _FakePlayerOverlayService(
      tracksResult: subtitleTracks,
      cuesResult: const SubtitleCueLoadResult(
        status: SubtitleLoadStatus.available,
        message: '',
        cues: [
          SubtitleCue(
            from: Duration.zero,
            to: Duration(minutes: 12),
            content: '超长测试正文仍可显示',
          ),
        ],
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: _createMultiPartVideo(),
          playbackService: _FakePlaybackService(
            duration: const Duration(minutes: 2),
          ),
          playerOverlayService: overlays,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await openSubtitleMenu(tester);
    await tester.tap(find.text('测试中文字幕'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('active-subtitle')), findsOneWidget);
    expect(find.text('超长测试正文仍可显示'), findsOneWidget);
    expect(find.text('字幕时间超过当前分P时长，可能不匹配；可复制字幕诊断。'), findsOneWidget);
    final report = SubtitleDiagnosticLog.instance.report(
      bvid: 'BV1GJ411x7h7',
      cid: 137649199,
    );
    expect(report, contains('"stage":"duration-warning"'));
    expect(report, contains('"maxCueEndMs":720000'));
    expect(report, isNot(contains('超长测试正文仍可显示')));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final unknown in [false, true]) {
    testWidgets(unknown ? '字幕时长未就绪时不拦截或警告' : '字幕合法尾帧超出少量秒数仍正常显示', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      await tester.binding.setSurfaceSize(const Size(1080, 2400));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      const testBvid = 'BV17x411w7KC';
      final cid = unknown ? 279786 : 279787;
      final overlays = _FakePlayerOverlayService(
        tracksResult: subtitleTracks,
        cuesResult: SubtitleCueLoadResult(
          status: SubtitleLoadStatus.available,
          message: '',
          cues: [
            SubtitleCue(
              from: Duration.zero,
              to: unknown
                  ? const Duration(minutes: 12)
                  : const Duration(milliseconds: 124999),
              content: '合法尾帧测试字幕',
            ),
          ],
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: PlayerPage(
            video: VideoPreview(
              bvid: testBvid,
              cid: cid,
              title: '字幕时长边界',
              ownerName: 'fixture',
              duration: unknown ? Duration.zero : const Duration(minutes: 2),
              parts: [
                VideoPart(
                  pageNumber: 1,
                  cid: cid,
                  title: 'fixture',
                  duration: unknown
                      ? Duration.zero
                      : const Duration(minutes: 2),
                ),
              ],
            ),
            playbackService: _FakePlaybackService(
              duration: unknown ? Duration.zero : const Duration(minutes: 2),
            ),
            playerOverlayService: overlays,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await openSubtitleMenu(tester);
      await tester.tap(find.text('测试中文字幕'));
      await tester.pumpAndSettle();
      expect(find.text('合法尾帧测试字幕'), findsOneWidget);
      expect(
        SubtitleDiagnosticLog.instance.report(bvid: testBvid, cid: cid),
        isNot(contains('duration-warning')),
      );
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  /// 一次网络失败可以在当前面板直接重试，不必反复退出更多菜单。
  testWidgets('字幕失败后可以在面板内重试', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.binding.setSurfaceSize(const Size(1080, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    int reads = 0;
    final overlays = _FakePlayerOverlayService(
      tracksResult: subtitleTracks,
      tracksLoader: (cid) async => ++reads == 1
          ? const SubtitleTrackLoadResult.unavailable()
          : subtitleTracks,
      cuesResult: const SubtitleCueLoadResult(
        status: SubtitleLoadStatus.available,
        message: '',
        cues: [
          SubtitleCue(
            from: Duration(seconds: 2),
            to: Duration(seconds: 3),
            content: '稍后的字幕',
          ),
          SubtitleCue(
            from: Duration.zero,
            to: Duration(seconds: 1),
            content: '当前字幕',
          ),
        ],
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: _createMultiPartVideo(),
          playbackService: _FakePlaybackService(),
          playerOverlayService: overlays,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await openSubtitleMenu(tester);
    expect(find.text('测试中文字幕'), findsNothing);
    await tester.tap(find.byKey(const Key('refresh-subtitle-tracks')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('测试中文字幕'));
    await tester.pumpAndSettle();
    expect(reads, 2);
    expect(find.text('当前字幕'), findsOneWidget);
    expect(find.text('稍后的字幕'), findsNothing);
  });

  /// 初始续播晚到改变分 P 时，已打开的旧菜单或进行中的旧正文均必须失效。
  for (final bool selectBeforeRestore in [false, true]) {
    testWidgets(selectBeforeRestore ? '初始恢复分P后丢弃晚到的字幕正文' : '初始恢复分P后旧字幕菜单失效', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      await tester.binding.setSurfaceSize(const Size(1080, 2400));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final saved = Completer<SavedPlaybackState?>();
      final pendingCues = Completer<SubtitleCueLoadResult>();
      final playback = _FakePlaybackService(
        savedStateLoader: () => saved.future,
      );
      final overlays = _FakePlayerOverlayService(
        tracksResult: subtitleTracks,
        cuesResult: subtitleCues,
        cuesLoader: (_, _) => pendingCues.future,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: PlayerPage(
            video: _createMultiPartVideo(),
            playbackService: playback,
            playerOverlayService: overlays,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await openSubtitleMenu(tester);
      if (selectBeforeRestore) {
        await tester.tap(find.text('测试中文字幕'));
        await tester.pumpAndSettle();
        expect(overlays.subtitleCueRequests, [137649199]);
      }
      saved.complete(
        const SavedPlaybackState(
          cid: 137649200,
          pageNumber: 2,
          position: Duration.zero,
        ),
      );
      await tester.pumpAndSettle();
      expect(playback.openedCid, 137649200);
      if (!selectBeforeRestore) {
        await tester.tap(find.text('测试中文字幕'));
        await tester.pumpAndSettle();
        expect(overlays.subtitleCueRequests, isEmpty);
      }
      pendingCues.complete(subtitleCues);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('active-subtitle')), findsNothing);
      expect(find.text('第一 P 的字幕'), findsNothing);
    });
  }

  /// 验证字幕可选择、同分 P 列表稳定复用，字号实时更新且保存到本机。
  testWidgets('播放器可以选择并显示字幕', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final notes = VideoNoteService();
    await notes.saveNote(_flagNote('字幕预览旗标', 42));
    await const PlaybackPreferencesService().saveControlScale(2);
    await tester.binding.setSurfaceSize(const Size(1080, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    const SubtitleTrack track = SubtitleTrack(
      id: 'zh-Hans',
      language: 'zh-Hans',
      label: '中文（简体）',
      isLocked: false,
    );
    final playback = _FakePlaybackService();
    final _FakePlayerOverlayService overlayService = _FakePlayerOverlayService(
      tracksResult: const SubtitleTrackLoadResult(
        status: SubtitleLoadStatus.available,
        message: '',
        tracks: <SubtitleTrack>[track],
      ),
      cuesResult: const SubtitleCueLoadResult(
        status: SubtitleLoadStatus.available,
        message: '',
        cues: <SubtitleCue>[
          SubtitleCue(
            from: Duration.zero,
            to: Duration(minutes: 1),
            content: '真实字幕内容',
          ),
        ],
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: VideoPreview.placeholder(),
          playbackService: playback,
          playerOverlayService: overlayService,
          videoNoteService: notes,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(overlayService.subtitleTrackRequests, isEmpty);
    final IconButton fullscreenButton = tester.widget<IconButton>(
      find.byWidgetPredicate(
        (Widget widget) => widget is IconButton && widget.tooltip == '进入全屏',
      ),
    );
    fullscreenButton.onPressed!();
    await tester.pumpAndSettle();
    await openPlayerTools(tester);
    await tapPlayerTool(tester, 'player-subtitle-menu-item');
    await tester.pumpAndSettle();
    await tester.tap(find.text('中文（简体）'));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('active-subtitle')), findsOneWidget);
    expect(find.text('真实字幕内容'), findsOneWidget);
    await openSubtitleMenu(tester);
    expect(overlayService.subtitleTrackRequests, hasLength(1));
    await tester.tap(find.byTooltip('调整字幕外观'));
    await tester.pumpAndSettle();
    PlayerSubtitlePreview preview() => tester.widget<PlayerSubtitlePreview>(
      find.byType(PlayerSubtitlePreview),
    );
    final strip = tester.getSize(
      find.byKey(const Key('player-timeline-annotations')),
    );
    expect(strip.height, greaterThan(0));
    expect(preview().viewport.bottomOverlayHeight, strip.height + 4);
    await notes.deleteNote('字幕预览旗标');
    await tester.pumpAndSettle();
    expect(preview().viewport.bottomOverlayHeight, 0);
    final slider = tester.widget<Slider>(
      find.byKey(const Key('subtitle-font-size-slider')),
    );
    slider.onChanged!(28);
    await tester.pump();
    expect(
      tester
          .widget<Text>(find.byKey(const Key('active-subtitle')))
          .style
          ?.fontSize,
      28,
    );
    slider.onChangeEnd!(28);
    final position = tester.widget<Slider>(
      find.byKey(const Key('subtitle-position-slider')),
    );
    final opacity = tester.widget<Slider>(
      find.byKey(const Key('subtitle-opacity-slider')),
    );
    final activeSubtitle = find.byKey(const Key('active-subtitle'));
    final previousTop = tester.getTopLeft(activeSubtitle).dy;
    position.onChanged!(0);
    opacity.onChanged!(.55);
    await tester.pump();
    expect(tester.getTopLeft(activeSubtitle).dy, lessThan(previousTop));
    final activeCaption = tester.widget<PlayerSubtitleCaption>(
      find.byKey(const Key('active-subtitle-caption')),
    );
    final sampleCaption = tester.widget<PlayerSubtitleCaption>(
      find.byKey(const Key('subtitle-appearance-preview')),
    );
    expect(activeCaption.opacity, .55);
    expect(sampleCaption.opacity, .55);
    expect(sampleCaption.text, activeCaption.text);
    expect(sampleCaption.fontSize, activeCaption.fontSize);
    position.onChangeEnd!(0);
    opacity.onChangeEnd!(.55);
    await tester.pumpAndSettle();
    final preferences = await const PlaybackPreferencesService().load();
    expect(preferences.subtitleFontSize, 28);
    expect(preferences.subtitlePosition, 0);
    expect(preferences.subtitleOpacity, .55);
    // Resizing/rotating while the sheet is open keeps playback geometry live.
    await tester.binding.setSurfaceSize(const Size(640, 360));
    await tester.pumpAndSettle();
    final frame = tester.getRect(
      find.byKey(const Key('subtitle-preview-frame')),
    );
    final surface = tester.getRect(find.byKey(const Key('player-surface')));
    expect(
      frame.width / frame.height,
      closeTo(surface.width / surface.height, .001),
    );
    await tester.tap(find.byTooltip('关闭字幕设置'));
    await tester.pumpAndSettle();
    await tester.binding.setSurfaceSize(const Size(640, 360));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('active-subtitle')));
    await tester.pumpAndSettle();
    final subtitleBounds = tester.getRect(
      find.byKey(const Key('active-subtitle')),
    );
    final feedbackBounds = tester.getRect(
      find.byKey(const Key('player-feedback-viewport')),
    );
    expect(subtitleBounds.top, greaterThanOrEqualTo(feedbackBounds.top));
    final playerBounds = tester.getRect(
      find.byKey(const Key('player-surface')),
    );
    final rightTap = Offset(playerBounds.right - 12, playerBounds.center.dy);
    await tester.tapAt(rightTap);
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tapAt(rightTap);
    await tester.pump(const Duration(milliseconds: 200));
    expect(playback.seekByRequests, 1);
    final feedback = find.byType(PlayerSeekFeedback);
    expect(feedback, findsOneWidget);
    expect(tester.getRect(feedback).height, greaterThan(0));
    expect(tester.getRect(feedback).overlaps(subtitleBounds), isFalse);
    expect(subtitleBounds.bottom, lessThanOrEqualTo(feedbackBounds.bottom));
    expect(
      feedbackBounds.bottom,
      lessThan(tester.getRect(find.byKey(const Key('bottom-player-bar'))).top),
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  /// 验证弹幕开关会按当前时间轴请求真实六分钟片段，并创建不拦截手势的绘制画布。
  testWidgets('播放器可以加载并绘制当前片段的真实弹幕', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await tester.binding.setSurfaceSize(const Size(1080, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final _FakePlayerOverlayService overlayService = _FakePlayerOverlayService(
      tracksResult: const SubtitleTrackLoadResult.empty(),
      cuesResult: const SubtitleCueLoadResult.empty(),
      danmakuResult: const DanmakuSegmentLoadResult(
        status: DanmakuLoadStatus.available,
        message: '',
        segmentIndex: 1,
        entries: <DanmakuEntry>[
          DanmakuEntry(
            position: Duration.zero,
            content: '真实弹幕内容',
            color: 0xFFFFFF,
            mode: 1,
          ),
        ],
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: VideoPreview.placeholder(),
          playbackService: _FakePlaybackService(),
          playerOverlayService: overlayService,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final IconButton fullscreenButton = tester.widget<IconButton>(
      find.byWidgetPredicate(
        (Widget widget) => widget is IconButton && widget.tooltip == '进入全屏',
      ),
    );
    fullscreenButton.onPressed!();
    await tester.pumpAndSettle();
    final IconButton danmakuButton = tester.widget<IconButton>(
      find.byKey(const Key('danmaku-toggle')),
    );
    danmakuButton.onPressed!();
    await tester.pumpAndSettle();

    expect(overlayService.danmakuSegmentRequests, <int>[1]);
    expect(find.byKey(const Key('danmaku-canvas')), findsOneWidget);
  });

  /// 验证网络返回弹幕时播放已前进，不会把错过的条目直接补画到屏幕中间。
  testWidgets('弹幕片段晚到后只保留当前位置及未来条目', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await tester.binding.setSurfaceSize(const Size(1080, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final Completer<DanmakuSegmentLoadResult> danmakuCompleter =
        Completer<DanmakuSegmentLoadResult>();
    final _FakePlayerOverlayService overlayService = _FakePlayerOverlayService(
      tracksResult: const SubtitleTrackLoadResult.empty(),
      cuesResult: const SubtitleCueLoadResult.empty(),
      // 延迟函数模拟片段请求期间视频从三十秒继续播放到三十五秒。
      danmakuLoader: (int segmentIndex) => danmakuCompleter.future,
    );
    final _FakePlaybackService playbackService = _FakePlaybackService();
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: VideoPreview.placeholder(),
          playbackService: playbackService,
          playerOverlayService: overlayService,
        ),
      ),
    );
    await tester.pumpAndSettle();
    playbackService.emitPosition(const Duration(seconds: 30));
    await tester.pump();
    final IconButton fullscreenButton = tester.widget<IconButton>(
      find.byWidgetPredicate(
        (Widget widget) => widget is IconButton && widget.tooltip == '进入全屏',
      ),
    );
    fullscreenButton.onPressed!();
    await tester.pumpAndSettle();
    final IconButton danmakuButton = tester.widget<IconButton>(
      find.byKey(const Key('danmaku-toggle')),
    );
    danmakuButton.onPressed!();
    await tester.pump();
    expect(overlayService.danmakuSegmentRequests, <int>[1]);

    playbackService.emitPosition(const Duration(seconds: 35));
    await tester.pump();
    danmakuCompleter.complete(
      const DanmakuSegmentLoadResult(
        status: DanmakuLoadStatus.available,
        message: '',
        segmentIndex: 1,
        entries: <DanmakuEntry>[
          DanmakuEntry(
            position: Duration(seconds: 25),
            content: '已经离屏的历史弹幕',
            color: 0xFFFFFF,
            mode: 1,
          ),
          DanmakuEntry(
            position: Duration(seconds: 32),
            content: '会从中间补画的旧弹幕',
            color: 0xFFFFFF,
            mode: 1,
          ),
          DanmakuEntry(
            position: Duration(seconds: 35),
            content: '当前位置弹幕',
            color: 0xFFFFFF,
            mode: 1,
          ),
          DanmakuEntry(
            position: Duration(seconds: 36),
            content: '未来弹幕',
            color: 0xFFFFFF,
            mode: 1,
          ),
        ],
      ),
    );
    await tester.pump();
    await tester.pump();

    final CustomPaint canvas = tester.widget<CustomPaint>(
      find.byKey(const Key('danmaku-canvas')),
    );
    final dynamic painter = canvas.painter;
    final List<DanmakuEntry> renderEntries = List<DanmakuEntry>.from(
      painter.entries as List<dynamic>,
    );
    expect(renderEntries.map((DanmakuEntry entry) => entry.content), <String>[
      '当前位置弹幕',
      '未来弹幕',
    ]);
  });

  testWidgets(
    'danmaku travels continuously across segment boundary and resets on seek',
    (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      await tester.binding.setSurfaceSize(const Size(1080, 2400));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      DanmakuEntry entry(int seconds, String content) => DanmakuEntry(
        position: Duration(seconds: seconds),
        content: content,
        color: 0xFFFFFF,
        mode: 1,
      );
      final first = <DanmakuEntry>[entry(341, 'expired'), entry(359, 'tail')];
      final second = <DanmakuEntry>[entry(360, 'next'), entry(370, 'later')];
      final overlayService = _FakePlayerOverlayService(
        tracksResult: const SubtitleTrackLoadResult.empty(),
        cuesResult: const SubtitleCueLoadResult.empty(),
        danmakuLoader: (index) async => DanmakuSegmentLoadResult(
          status: DanmakuLoadStatus.available,
          message: '',
          segmentIndex: index,
          entries: index == 1 ? first : second,
        ),
      );
      final playbackService = _FakePlaybackService(
        duration: const Duration(minutes: 12, seconds: 10),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: PlayerPage(
            video: VideoPreview.placeholder(),
            playbackService: playbackService,
            playerOverlayService: overlayService,
          ),
        ),
      );
      await tester.pumpAndSettle();
      playbackService.emitPosition(const Duration(seconds: 340));
      await tester.pump();
      final fullscreenButton = tester.widget<IconButton>(
        find.byWidgetPredicate(
          (widget) => widget is IconButton && widget.tooltip == '进入全屏',
        ),
      );
      fullscreenButton.onPressed!();
      await tester.pumpAndSettle();
      tester
          .widget<IconButton>(find.byKey(const Key('danmaku-toggle')))
          .onPressed!();
      await tester.pumpAndSettle();
      expect(overlayService.danmakuSegmentRequests, [1, 2]);

      final canvas = find.byKey(const Key('danmaku-canvas'));
      List<String> renderedContents() {
        final dynamic painter = tester.widget<CustomPaint>(canvas).painter;
        return List<DanmakuEntry>.from(
          painter.entries as List<dynamic>,
        ).map((entry) => entry.content).toList();
      }

      dynamic layoutFor(String content) {
        final dynamic painter = tester.widget<CustomPaint>(canvas).painter;
        final List<dynamic> layouts =
            painter.lanePlanner.plan(
                  painter.entries,
                  tester.getSize(canvas),
                  painter.preferences,
                )
                as List<dynamic>;
        return layouts.singleWhere((item) => item.entry.content == content);
      }

      Future<void> advance(int seconds) async {
        playbackService.emitPosition(Duration(seconds: seconds));
        await tester.pump();
      }

      await playbackService.play();
      await tester.pump();
      for (var seconds = 343; seconds <= 358; seconds += 3) {
        await advance(seconds);
      }
      await advance(359);
      final dynamic tail = layoutFor('tail');
      final Duration start = tail.startsAt as Duration;
      final int lane = tail.lane as int;
      expect(renderedContents(), ['expired', 'tail']);

      await advance(360);
      expect(renderedContents(), ['tail', 'next', 'later']);
      expect(layoutFor('tail'), same(tail));
      expect(layoutFor('tail').startsAt, start);
      expect(layoutFor('tail').lane, lane);
      final dynamic later = layoutFor('later');

      for (final seconds in [362, 365, 368, 371]) {
        await advance(seconds);
      }
      expect(renderedContents(), ['next', 'later']);
      expect(layoutFor('later'), same(later));

      await advance(361); // Backwards seek: do not replay the previous tail.
      expect(renderedContents(), ['later']);
      expect(layoutFor('later'), isNot(same(later)));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  /// 验证输入法压缩搜索页面时，固定控件和空状态都不会产生黄黑溢出标记。
  testWidgets('搜索输入法出现时页面不会布局溢出', (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(420, 500));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        builder: (BuildContext context, Widget? child) {
          return MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(viewInsets: const EdgeInsets.only(bottom: 280)),
            child: child!,
          );
        },
        home: const SearchPage(),
      ),
    );
    await tester.pump();
    await tester.tap(find.byType(TextField));
    await tester.enterText(find.byType(TextField), '星');
    await tester.pump(const Duration(milliseconds: 100));

    final Rect modeSelectorRect = tester.getRect(
      find.byKey(const Key('search-mode-selector')),
    );
    final Rect resultRect = tester.getRect(
      find.byKey(const Key('search-result-overlay')),
    );
    expect(resultRect.top - modeSelectorRect.bottom, lessThanOrEqualTo(1));
    expect(tester.takeException(), isNull);
  });

  /// 验证全屏右上角画中画按钮会调用播放器服务的 Android 能力。
  testWidgets('全屏画中画按钮调用原生能力', (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1080, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final _FakePlaybackService service = _FakePlaybackService();
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: VideoPreview.placeholder(),
          playbackService: service,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final IconButton fullscreenButton = tester.widget<IconButton>(
      find.byWidgetPredicate(
        (Widget widget) => widget is IconButton && widget.tooltip == '进入全屏',
      ),
    );
    fullscreenButton.onPressed!();
    await tester.pumpAndSettle();

    final IconButton pictureInPictureButton = tester.widget<IconButton>(
      find.byKey(const Key('picture-in-picture')),
    );
    pictureInPictureButton.onPressed!();
    await tester.pump();

    expect(service.pictureInPictureRequests, 1);
  });

  /// 验证播放器“更多设置”可打开弹幕面板，开关变化会立即持久化到当前用户配置。
  testWidgets('弹幕设置入口立即应用并持久化开关', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final DanmakuPreferencesService preferencesService =
        DanmakuPreferencesService();
    await tester.binding.setSurfaceSize(const Size(1080, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: VideoPreview.placeholder(),
          playbackService: _FakePlaybackService(),
          danmakuPreferencesService: preferencesService,
          playerOverlayService: _FakePlayerOverlayService(
            tracksResult: const SubtitleTrackLoadResult.empty(),
            cuesResult: const SubtitleCueLoadResult.empty(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await openPlayerTools(tester);
    await tapPlayerTool(tester, 'danmaku-settings-menu-item');
    await tester.pumpAndSettle();
    expect(find.text('屏蔽关键词'), findsOneWidget);

    await tester.tap(find.byKey(const Key('danmaku-settings-enabled')));
    await tester.pumpAndSettle();
    expect(find.byTooltip('关闭弹幕'), findsOneWidget);
    expect((await preferencesService.load()).enabled, isTrue);

    await tester.tap(find.text('完成'));
    await tester.pump();
    expect(tester.takeException(), isNull);
    await tester.pumpAndSettle();
    expect(find.text('弹幕设置'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  /// 验证小屏弹幕面板从滑杆区域竖向滚动时不改数值，明确横向拖动仍能调节并持久化。
  testWidgets('弹幕设置竖滑不误触滑杆且横拖仍可调节', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final DanmakuPreferencesService preferencesService =
        DanmakuPreferencesService();
    await tester.binding.setSurfaceSize(const Size(390, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: VideoPreview.placeholder(),
          playbackService: _FakePlaybackService(),
          danmakuPreferencesService: preferencesService,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await openPlayerTools(tester);
    await tapPlayerTool(tester, 'danmaku-settings-menu-item');
    await tester.pumpAndSettle();

    final Finder opacitySlider = find.byKey(
      const Key('danmaku-opacity-slider'),
    );
    final double initialOpacity = (await preferencesService.load()).opacity;
    final Finder scrollable = find.descendant(
      of: find.byType(BottomSheet),
      matching: find.byType(Scrollable),
    );
    final ScrollableState scrollableState = tester.state<ScrollableState>(
      scrollable.first,
    );
    final double initialScrollOffset = scrollableState.position.pixels;

    await tester.drag(opacitySlider, const Offset(6, -180));
    await tester.pumpAndSettle();
    expect(scrollableState.position.pixels, greaterThan(initialScrollOffset));
    expect(
      (await preferencesService.load()).opacity,
      closeTo(initialOpacity, 0.000001),
    );

    await tester.ensureVisible(opacitySlider);
    await tester.pumpAndSettle();
    final Rect sliderRect = tester.getRect(opacitySlider);
    await tester.tapAt(Offset(sliderRect.left + 8, sliderRect.center.dy));
    await tester.pumpAndSettle();
    expect(
      (await preferencesService.load()).opacity,
      closeTo(initialOpacity, 0.000001),
    );

    await tester.drag(opacitySlider, const Offset(-80, 0));
    await tester.pumpAndSettle();
    expect((await preferencesService.load()).opacity, lessThan(initialOpacity));
    expect(tester.takeException(), isNull);
  });

  /// 验证开启循环后，普通视频完播会回到零点并重新开始播放。
  testWidgets('播放器循环播放在完播后从头重启', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final _FakePlaybackService service = _FakePlaybackService();
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: VideoPreview.placeholder(),
          playbackService: service,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await openPlayerTools(tester);
    expect(find.byKey(const Key('listening-menu-item')), findsNothing);
    await tapPlayerTool(tester, 'playback-loop-menu-item');
    await tester.pump();

    service.emitEnded();
    await tester.pumpAndSettle();

    expect(service.seekToRequests, 1);
    expect(service._position, Duration.zero);
    expect(service.playRequests, 1);
  });

  /// 验证“播放两次后关闭”会只重播一次，并在第二次完播时明确请求暂停。
  testWidgets('播放器播放指定次数后暂停', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final _FakePlaybackService service = _FakePlaybackService();
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: VideoPreview.placeholder(),
          playbackService: service,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await openPlayerTools(tester);
    await tapPlayerTool(tester, 'sleep-timer-menu-item');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('sleep-timer-2-plays')));
    await tester.pumpAndSettle();

    service.emitEnded();
    await tester.pumpAndSettle();
    expect(service.seekToRequests, 1);
    expect(service.playRequests, 1);

    await openPlayerTools(tester);
    await tapPlayerTool(tester, 'sleep-timer-menu-item');
    await tester.pumpAndSettle();
    expect(find.text('剩余次数：1 次后暂停'), findsOneWidget);
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pumpAndSettle();

    service.emitEnded();
    await tester.pumpAndSettle();
    expect(service.seekToRequests, 1);
    expect(service.playRequests, 1);
    expect(service.pauseRequests, 1);
    expect(find.textContaining('已播放 2 次'), findsOneWidget);
  });

  /// 验证用户可输入快捷列表以外的具体播放次数，并在达到该次数时暂停。
  testWidgets('播放器支持自定义具体播放次数', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final _FakePlaybackService service = _FakePlaybackService();
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: VideoPreview.placeholder(),
          playbackService: service,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await openPlayerTools(tester);
    await tapPlayerTool(tester, 'sleep-timer-menu-item');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('sleep-timer-custom-play-count')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('sleep-timer-custom-play-count-input')),
      '4',
    );
    await tester.tap(find.byKey(const Key('sleep-timer-custom-confirm')));
    await tester.pumpAndSettle();

    for (int completed = 1; completed <= 3; completed += 1) {
      service.emitEnded();
      await tester.pumpAndSettle();
    }
    expect(service.seekToRequests, 3);
    expect(service.playRequests, 3);
    expect(service.pauseRequests, 0);

    service.emitEnded();
    await tester.pumpAndSettle();
    expect(service.seekToRequests, 3);
    expect(service.playRequests, 3);
    expect(service.pauseRequests, 1);
    expect(find.textContaining('已播放 4 次'), findsOneWidget);
  });

  /// 验证自定义时长只接受范围内的正整数，合法时长会显示在菜单摘要中。
  testWidgets('播放器校验并应用自定义定时时长', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: VideoPreview.placeholder(),
          playbackService: _FakePlaybackService(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await openPlayerTools(tester);
    await tapPlayerTool(tester, 'sleep-timer-menu-item');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('sleep-timer-custom-duration')));
    await tester.pumpAndSettle();
    final Finder input = find.byKey(
      const Key('sleep-timer-custom-duration-input'),
    );
    await tester.enterText(input, '0');
    await tester.tap(find.byKey(const Key('sleep-timer-custom-confirm')));
    await tester.pump();
    expect(find.text('请输入 1～10080 之间的整数'), findsOneWidget);

    await tester.enterText(input, '25');
    await tester.tap(find.byKey(const Key('sleep-timer-custom-confirm')));
    await tester.pumpAndSettle();
    await openPlayerTools(tester);
    final timer = find.byKey(const Key('sleep-timer-menu-item'));
    await tester.ensureVisible(timer);
    expect(
      find.descendant(of: timer, matching: find.text('约 25 分钟后暂停')),
      findsOneWidget,
    );
  });

  /// 验证全屏锁定后只有解锁按钮可操作，其他控制层完全隐藏且不接收触摸。
  testWidgets('全屏锁定隐藏其他播放器按钮', (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1080, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: VideoPreview.placeholder(),
          playbackService: _FakePlaybackService(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    tester
        .widget<IconButton>(
          find.byWidgetPredicate(
            (Widget widget) => widget is IconButton && widget.tooltip == '进入全屏',
          ),
        )
        .onPressed!();
    await tester.pumpAndSettle();

    final Finder lockButton = find.byKey(const Key('fullscreen-controls-lock'));
    tester
        .widget<IconButton>(
          find.descendant(of: lockButton, matching: find.byType(IconButton)),
        )
        .onPressed!();
    await tester.pump();

    final AnimatedOpacity controls = tester.widget<AnimatedOpacity>(
      find.byKey(const Key('player-controls')),
    );
    expect(controls.opacity, 0);
    expect((controls.child! as IgnorePointer).ignoring, isTrue);
    expect(find.byTooltip('解锁播放器'), findsOneWidget);
  });

  /// 验证全屏边缘的横向拖动属于系统导航安全区，不会提交视频回退。
  testWidgets('全屏横滑避开左右系统导航安全区', (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1080, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final _FakePlaybackService service = _FakePlaybackService();
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: VideoPreview.placeholder(),
          playbackService: service,
        ),
      ),
    );
    await tester.pumpAndSettle();
    tester
        .widget<IconButton>(
          find.byWidgetPredicate(
            (Widget widget) => widget is IconButton && widget.tooltip == '进入全屏',
          ),
        )
        .onPressed!();
    await tester.pumpAndSettle();
    final Rect surface = tester.getRect(
      find.byKey(const Key('player-surface')),
    );

    await tester.dragFrom(
      Offset(surface.left + 8, surface.center.dy),
      const Offset(180, 0),
    );
    await tester.pump(const Duration(milliseconds: 500));

    expect(service.seekToRequests, 0);
    expect(service._position, Duration.zero);
  });

  /// 验证关闭双击快进后，右侧双击也只会切换播放而不快进。
  testWidgets('关闭双击快进后双击任意位置切换播放', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    const PlaybackPreferencesService preferencesService =
        PlaybackPreferencesService();
    await preferencesService.saveDoubleTapSeekEnabled(false);
    final _FakePlaybackService service = _FakePlaybackService();
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: VideoPreview.placeholder(),
          playbackService: service,
          playbackPreferencesService: preferencesService,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final Rect surface = tester.getRect(
      find.byKey(const Key('player-surface')),
    );
    final Offset rightSide = Offset(surface.right - 24, surface.center.dy);

    await tester.tapAt(rightSide);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tapAt(rightSide);
    await tester.pump(const Duration(milliseconds: 400));

    expect(service._isPlaying, isTrue);
    expect(service.seekByRequests, 0);
    expect(service._position, Duration.zero);
  });

  /// 验证平板横屏保留详情侧栏、顶部状态，并允许画面竖滑调节亮度和音量。
  testWidgets('平板横屏播放器使用双栏状态栏和竖滑调节', (WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 800);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final FocusTimerController focusController = FocusTimerController(
      tickInterval: const Duration(days: 1),
    );
    addTearDown(focusController.dispose);
    await focusController.initialize();
    await focusController.startFocus(
      goal: '平板专注',
      duration: const Duration(minutes: 25),
    );
    final _FakePlaybackService playbackService = _FakePlaybackService();
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: _createCollectionVideo(),
          playbackService: playbackService,
          deviceStatusService: const _FakeDeviceStatusService(66),
          appPlatform: AppPlatform.android,
          focusTimerController: focusController,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('player-workspace-layout')), findsOneWidget);
    final Scaffold playerScaffold = tester.widget<Scaffold>(
      find.byType(Scaffold).first,
    );
    expect((playerScaffold.body! as SafeArea).top, isFalse);
    expect(find.byKey(const Key('player-workspace-video')), findsOneWidget);
    expect(find.byKey(const Key('player-workspace-side-pane')), findsOneWidget);
    final Rect videoPane = tester.getRect(
      find.byKey(const Key('player-workspace-video')),
    );
    final Rect playerSurface = tester.getRect(
      find.byKey(const Key('player-surface')),
    );
    expect(playerSurface, videoPane);
    expect(videoPane.width, greaterThan(1280 * 0.7));
    expect(find.byKey(const Key('fullscreen-device-status')), findsOneWidget);
    expect(find.byKey(const Key('fullscreen-focus-status')), findsOneWidget);
    expect(find.text('66%'), findsOneWidget);
    expect(find.text('Wi-Fi'), findsOneWidget);
    await tester.tapAt(playerSurface.center);
    await tester.pump(const Duration(milliseconds: 250));
    await tester.dragFrom(
      Offset(playerSurface.left + 120, playerSurface.center.dy),
      const Offset(0, -160),
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(playbackService.brightness, greaterThan(0.5));
    await tester.dragFrom(
      Offset(playerSurface.right - 120, playerSurface.center.dy),
      const Offset(0, -160),
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(playbackService.volume, greaterThan(0.5));
    expect(find.byKey(const Key('collapsing-player-scroll')), findsNothing);
    expect(find.byKey(const Key('video-description')), findsOneWidget);
    expect(tester.takeException(), isNull);
    await focusController.endFocusEarly();
    await tester.pump();
  });

  /// 验证平板播放器的填充和拉伸选项确实改变 Texture 的 BoxFit，而不是被外层画幅抵消。
  testWidgets('平板播放器画幅选项实际切换缩放模式', (WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 800);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: _createCollectionVideo(),
          playbackService: _FakePlaybackService(textureId: 42),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byKey(const Key('video-fit-contain')), findsOneWidget);
    await openPlayerTools(tester);
    final Finder coverItem = find.byKey(const Key('video-fit-mode-cover'));
    await tester.ensureVisible(coverItem);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(coverItem);
    await tester.pumpAndSettle();
    expect(
      tester.widget<FittedBox>(find.byKey(const Key('video-fit-cover'))).fit,
      BoxFit.cover,
    );

    await openPlayerTools(tester);
    final Finder stretchItem = find.byKey(const Key('video-fit-mode-stretch'));
    await tester.ensureVisible(stretchItem);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(stretchItem);
    await tester.pumpAndSettle();
    expect(
      tester.widget<FittedBox>(find.byKey(const Key('video-fit-stretch'))).fit,
      BoxFit.fill,
    );
    expect(tester.takeException(), isNull);
  });

  /// 验证搜索记录保存在本地，并将重复内容移动到最前面。
  test('搜索记录可以保存并去重', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final SearchHistoryService service = SearchHistoryService();

    await service.addHistory('BV1GJ411x7h7');
    await service.addHistory('BV1GJ411x7h8');
    final List<String> history = await service.addHistory('BV1GJ411x7h7');

    expect(history, <String>['BV1GJ411x7h7', 'BV1GJ411x7h8']);
  });
}
