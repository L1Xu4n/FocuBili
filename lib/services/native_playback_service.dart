import 'live_video_frame_playback_service.dart';
import 'dart:async';

import '../platform/app_platform.dart';
import 'bilibili_http_user_agent.dart';
import 'http_user_agent_preferences.dart';
import 'course_cache_validity.dart';
import 'bilibili_course_link.dart';

import 'app_behavior_preferences_service.dart';
import 'playback_preferences_service.dart';
import 'problem_diagnostics_service.dart';
import '../models/playback_request_diagnostic.dart';

import 'package:flutter/services.dart';

import '../models/video_preview.dart';
import '../models/playback_buffer_range.dart';
import '../models/playback_preferences.dart';
export '../models/playback_buffer_range.dart';
export '../models/playback_preferences.dart' show PlaybackCodecPreference;
import 'local_file_playback_service.dart';
import 'listening_playback_service.dart';

/// 表示 Android 原生播放器当前所处的阶段，供页面决定显示加载、播放或错误提示。
enum PlaybackPhase { idle, loading, ready, ended, error }

/// 表示原生播放接口返回的一档清晰度编号和用户可读名称。
class PlaybackQuality {
  /// 创建一档稳定的清晰度选项。
  const PlaybackQuality({required this.id, required this.label});

  final int id;
  final String label;

  /// 从 Android 传回的字典读取清晰度，并在名称缺失时使用编号兜底。
  factory PlaybackQuality.fromPlatformMap(Map<Object?, Object?> values) {
    final int id = (values['id'] as num?)?.toInt() ?? 0;
    final String label = values['label'] as String? ?? '';
    return PlaybackQuality(
      id: id,
      label: label.trim().isEmpty ? '$id' : label.trim(),
    );
  }
}

/// 保存一支视频最后观看的分P，以及平台后端按真实媒体时长校验后的可恢复位置。
class SavedPlaybackState {
  /// 创建一条稳定的本地播放记忆；position 应由提供它的平台后端先完成有效性校验。
  const SavedPlaybackState({
    required this.cid,
    required this.pageNumber,
    required this.position,
    this.savedAt,
  });

  final int cid;
  final int pageNumber;
  final Duration position;
  final DateTime? savedAt;

  /// 从 Android 本地存储结果读取分P和进度，非法编号会返回空值。
  factory SavedPlaybackState.fromPlatformMap(Map<Object?, Object?> values) {
    return SavedPlaybackState(
      cid: (values['cid'] as num?)?.toInt() ?? 0,
      pageNumber: (values['pageNumber'] as num?)?.toInt() ?? 0,
      position: Duration(
        milliseconds: (values['positionMs'] as num?)?.toInt() ?? 0,
      ),
      savedAt: (values['savedAtMs'] as num? ?? 0) > 0
          ? DateTime.fromMillisecondsSinceEpoch(
              (values['savedAtMs'] as num).toInt(),
            )
          : null,
    );
  }
}

/// 保存竖向手势开始时的屏幕亮度和媒体音量比例。
class SystemPlaybackLevels {
  /// 创建限制在 0 到 1 范围内的亮度和音量状态。
  const SystemPlaybackLevels({required this.brightness, required this.volume});

  final double brightness;
  final double volume;

  /// 从 Android 返回值读取亮度和音量，并限制异常数值。
  factory SystemPlaybackLevels.fromPlatformMap(Map<Object?, Object?> values) {
    return SystemPlaybackLevels(
      brightness: ((values['brightness'] as num?)?.toDouble() ?? 0.5)
          .clamp(0.01, 1)
          .toDouble(),
      volume: ((values['volume'] as num?)?.toDouble() ?? 0.5)
          .clamp(0, 1)
          .toDouble(),
    );
  }
}

/// 保存一次从 Android 原生播放器传回来的最小播放状态。
class PlaybackSnapshot {
  /// 创建一个可安全用于页面初始渲染的播放状态。
  const PlaybackSnapshot({
    this.phase = PlaybackPhase.idle,
    this.canContinueAsGuest = false,
    this.isPlaying = false,
    this.playRequested,
    this.audioOnly = false,
    this.sleepTimerRemaining = Duration.zero,
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.bufferedRanges = const [],
    this.speed = 1,
    this.currentQuality = 64,
    this.availableQualities = const <PlaybackQuality>[],
    this.videoAspectRatio = 16 / 9,
    this.restoredPosition = Duration.zero,
    this.isRestoringPosition = false,
    this.isInPictureInPicture = false,
    this.sourceIdentity,
    this.message,
  });

  final PlaybackPhase phase;
  final bool canContinueAsGuest;
  final bool isPlaying;

  /// Actual backend intent; null keeps older backend snapshots compatible.
  final bool? playRequested;
  final bool audioOnly;
  final Duration sleepTimerRemaining;
  final Duration position;
  final Duration duration;
  final List<PlaybackBufferRange> bufferedRanges;
  final double speed;
  final int currentQuality;
  final List<PlaybackQuality> availableQualities;
  final double videoAspectRatio;
  final Duration restoredPosition;
  final bool isRestoringPosition;
  final bool isInPictureInPicture;
  // Identifies asynchronous Android startup results without using display text.
  final ({String bvid, int cid, bool local})? sourceIdentity;
  final String? message;

  /// 根据方法通道传回的字典创建播放状态，避免平台数据直接进入页面。
  factory PlaybackSnapshot.fromPlatformMap(Map<Object?, Object?> values) {
    final String phaseName = values['phase'] as String? ?? 'idle';
    final Object? rawQualities = values['qualities'];
    final List<PlaybackQuality> qualities = rawQualities is List
        ? rawQualities
              .whereType<Map>()
              .map(
                // 清晰度转换函数把平台 Map 隔离为稳定的 Dart 类型。
                (Map<Object?, Object?> item) => PlaybackQuality.fromPlatformMap(
                  Map<Object?, Object?>.from(item),
                ),
              )
              .where((PlaybackQuality quality) => quality.id > 0)
              .toList(growable: false)
        : const <PlaybackQuality>[];
    return PlaybackSnapshot(
      phase: PlaybackPhase.values.firstWhere(
        (PlaybackPhase phase) => phase.name == phaseName,
        // 未知阶段名时回退到空闲状态，兼容未来 Android 端的新增状态。
        orElse: () => PlaybackPhase.idle,
      ),
      canContinueAsGuest: values['canContinueAsGuest'] == true,
      isPlaying: values['isPlaying'] as bool? ?? false,
      playRequested: values['playRequested'] is bool
          ? values['playRequested'] as bool
          : null,
      audioOnly: values['audioOnly'] == true,
      sleepTimerRemaining: Duration(
        milliseconds: (values['sleepTimerRemainingMs'] as num?)?.toInt() ?? 0,
      ),
      position: Duration(
        milliseconds: (values['positionMs'] as num?)?.toInt() ?? 0,
      ),
      duration: Duration(
        milliseconds: (values['durationMs'] as num?)?.toInt() ?? 0,
      ),
      bufferedRanges: normalizePlaybackBufferRanges(
        [
          if (values['bufferedRanges'] case final List ranges)
            for (final raw in ranges)
              if (raw is Map &&
                  raw['startMs'] is num &&
                  raw['endMs'] is num &&
                  (raw['startMs'] as num).isFinite &&
                  (raw['endMs'] as num).isFinite)
                PlaybackBufferRange(
                  start: Duration(
                    milliseconds: (raw['startMs'] as num).toInt(),
                  ),
                  end: Duration(milliseconds: (raw['endMs'] as num).toInt()),
                ),
        ],
        duration: Duration(
          milliseconds: (values['durationMs'] as num?)?.toInt() ?? 0,
        ),
      ),
      speed: (values['speed'] as num?)?.toDouble() ?? 1,
      currentQuality: (values['quality'] as num?)?.toInt() ?? 64,
      availableQualities: qualities,
      videoAspectRatio: (values['aspectRatio'] as num?)?.toDouble() ?? 16 / 9,
      restoredPosition: Duration(
        milliseconds: (values['restoredPositionMs'] as num?)?.toInt() ?? 0,
      ),
      isRestoringPosition: values['isRestoringPosition'] == true,
      isInPictureInPicture: values['isInPictureInPicture'] == true,
      sourceIdentity: switch ((
        values['sourceBvid'],
        values['sourceCid'],
        values['sourceLocal'],
      )) {
        (final String bvid, final int cid, final bool local)
            when bvid.isNotEmpty && cid > 0 =>
          (bvid: bvid, cid: cid, local: local),
        _ => null,
      },
      message: values['message'] as String?,
    );
  }

  /// 基于原状态替换指定字段，便于页面在拖动进度条时暂存显示进度。
  PlaybackSnapshot copyWith({
    PlaybackPhase? phase,
    bool? canContinueAsGuest,
    bool? isPlaying,
    bool? playRequested,
    bool? audioOnly,
    Duration? sleepTimerRemaining,
    Duration? position,
    Duration? duration,
    List<PlaybackBufferRange>? bufferedRanges,
    double? speed,
    int? currentQuality,
    List<PlaybackQuality>? availableQualities,
    double? videoAspectRatio,
    Duration? restoredPosition,
    bool? isRestoringPosition,
    bool? isInPictureInPicture,
    String? message,
    bool clearMessage = false,
  }) {
    return PlaybackSnapshot(
      phase: phase ?? this.phase,
      canContinueAsGuest: canContinueAsGuest ?? this.canContinueAsGuest,
      isPlaying: isPlaying ?? this.isPlaying,
      playRequested: playRequested ?? this.playRequested,
      audioOnly: audioOnly ?? this.audioOnly,
      sleepTimerRemaining: sleepTimerRemaining ?? this.sleepTimerRemaining,
      position: position ?? this.position,
      duration: duration ?? this.duration,
      bufferedRanges: bufferedRanges ?? this.bufferedRanges,
      speed: speed ?? this.speed,
      currentQuality: currentQuality ?? this.currentQuality,
      availableQualities: availableQualities ?? this.availableQualities,
      videoAspectRatio: videoAspectRatio ?? this.videoAspectRatio,
      restoredPosition: restoredPosition ?? this.restoredPosition,
      isRestoringPosition: isRestoringPosition ?? this.isRestoringPosition,
      isInPictureInPicture: isInPictureInPicture ?? this.isInPictureInPicture,
      sourceIdentity: sourceIdentity,
      message: clearMessage ? null : (message ?? this.message),
    );
  }
}

/// 仅在会话读取未知时，由用户主动选择本次视频的游客重试。
abstract interface class GuestPlaybackService {
  Future<void> continueAsGuest();
}

/// 约束 Flutter 播放页需要的播放器能力，测试时可替换为无网络的假实现。
abstract interface class PlaybackService {
  /// 持续提供原生播放器状态变化。
  Stream<PlaybackSnapshot> get states;

  /// 创建原生播放器并返回 Flutter 用来绘制视频画面的纹理编号。
  Future<int?> initialize();

  /// 让原生层打开指定分P，并可用调用方提供的位置覆盖后端缺失的本机进度。
  Future<void> openVideo(
    VideoPreview video, {
    VideoPart? part,
    int quality = 64,
    Duration? initialPosition,
    PlaybackCodecPreference? codecPreference,
    bool preferDataSaving = false,
  });

  /// 继续原生播放器播放。
  Future<void> play();

  /// 暂停原生播放器播放。
  Future<void> pause();

  /// 相对当前位置快进或快退指定时长。
  Future<void> seekBy(Duration offset);

  /// 跳转到指定的绝对播放位置。
  Future<void> seekTo(Duration position);

  /// 将原生播放器切换到指定倍速。
  Future<void> setPlaybackSpeed(double speed);

  /// 保留当前进度并重新请求指定清晰度的播放数据。
  Future<void> selectQuality(int quality);

  /// 读取该视频最后观看的分P和已由平台后端校验的可恢复进度。
  Future<SavedPlaybackState?> loadSavedPlaybackState(String bvid);

  /// 读取播放器竖向手势所需的当前亮度和媒体音量。
  Future<SystemPlaybackLevels> getSystemPlaybackLevels();

  /// 将当前窗口亮度设置为 0 到 1 的比例。
  Future<void> setScreenBrightness(double brightness);

  /// 将媒体音量设置为 0 到 1 的比例。
  Future<void> setMediaVolume(double volume);

  /// 请求 Android 将当前播放页面切换为系统画中画窗口。
  Future<bool> enterPictureInPicture(double aspectRatio);

  /// 把原生视频 Surface 的当前画面保存到应用私有目录并返回绝对路径。
  Future<String?> captureCurrentFrame();

  /// 释放 Android 播放器、后台播放数据请求和 Flutter 订阅需要的资源。
  Future<void> dispose();
}

/// 通过 Flutter MethodChannel 调用 Android Media3 原生播放器。
class NativePlaybackService
    implements
        PlaybackService,
        LiveVideoFramePlaybackService,
        GuestPlaybackService,
        LocalTrackPlaybackService,
        ListeningPlaybackService {
  /// 注册 Android 到 Flutter 的状态回调，让此页面能接收原生播放状态。
  NativePlaybackService({
    AppBehaviorPreferencesService? behaviorPreferences,
    this.courseCacheMid,
    this.courseCacheUntil,
    this.courseCacheCheckedAt,
    this.courseCacheExpiryKind,
    ProblemDiagnosticsService? diagnosticsService,
    AppPlatform? appPlatform,
  }) : _appPlatform = appPlatform ?? AppPlatformDetector.current,
       _diagnosticsService = diagnosticsService ?? ProblemDiagnosticsService(),
       _behaviorPreferences =
           behaviorPreferences ?? AppBehaviorPreferencesService() {
    _claimPlatformChannel();
  }

  final int? courseCacheMid;
  final DateTime? courseCacheUntil, courseCacheCheckedAt;
  final CourseCacheExpiryKind? courseCacheExpiryKind;

  static const MethodChannel _channel = MethodChannel(
    'com.focubili.app/playback',
  );
  static final RegExp _bvidPattern = RegExp(
    r'^BV[0-9A-Za-z]{10}$',
    caseSensitive: false,
  );
  static NativePlaybackService? _activeService;

  final StreamController<PlaybackSnapshot> _stateController =
      StreamController<PlaybackSnapshot>.broadcast();
  bool _disposed = false;
  bool _ordinaryApiUserAgentAllowed = false;
  final AppBehaviorPreferencesService _behaviorPreferences;
  final AppPlatform _appPlatform;
  final ProblemDiagnosticsService _diagnosticsService;

  @override
  Future<void> continueAsGuest() => _invokeVoid('continueAsGuest');

  /// 让 Android 原生层替换媒体源，纯音频模式不提交视频轨道给播放器。
  @override
  Future<void> setAudioOnly(bool enabled) =>
      _channel.invokeMethod<void>('setAudioOnly', {'enabled': enabled});

  /// The native controller observes Media3 startup after the RPC returns.
  Future<void> enableDefaultAudioOnly() async {
    if (!ownsPlatformChannel) return;
    await _channel.invokeMethod<void>('setAudioOnly', {
      'enabled': true,
      'restoreVideoOnFailure': true,
    });
  }

  /// 将倒计时交给原生线程执行，锁屏后依然按时暂停。
  @override
  Future<void> setSleepTimer(Duration? duration) => _channel.invokeMethod<void>(
    'setSleepTimer',
    {'durationMs': duration?.inMilliseconds ?? 0},
  );

  /// 判断当前实例是否仍拥有唯一原生播放器的回调通道，供被下层播放器覆盖的页面决定是否重建。
  bool get ownsPlatformChannel => identical(_activeService, this);

  /// 把静态 MethodChannel 的回调重新绑定到当前页面，避免多个播放器路由互相留下失效监听器。
  void _claimPlatformChannel() {
    if (_disposed) {
      return;
    }
    _activeService = this;
    _channel.setMethodCallHandler(_handlePlatformCall);
  }

  /// 暴露播放器状态流，但不允许页面直接向流中写数据。
  @override
  Stream<PlaybackSnapshot> get states => _stateController.stream;

  /// 请求 Android 创建 Media3 与视频纹理，并返回纹理编号给 Flutter 的 Texture 控件。
  @override
  Future<int?> initialize() async {
    _claimPlatformChannel();
    final Object? result = await _channel.invokeMethod<Object?>('initialize');
    if (result is! Map) {
      return null;
    }
    final Map<Object?, Object?> values = Map<Object?, Object?>.from(result);
    return (values['textureId'] as num?)?.toInt();
  }

  /// 检查视频、分P、清晰度和可选初始位置后，让 Android 层请求本次播放需要的 DASH 数据。
  @override
  Future<void> openVideo(
    VideoPreview video, {
    VideoPart? part,
    int quality = 64,
    Duration? initialPosition,
    PlaybackCodecPreference? codecPreference,
    bool preferDataSaving = false,
  }) async {
    if (video.isCourse
        ? video.bvid != 'cheese:ss${video.courseSeasonId}' ||
              !BilibiliCourseLink.isStorageKey(video.bvid)
        : !_bvidPattern.hasMatch(video.bvid.trim())) {
      throw ArgumentError.value(video.bvid, 'video.bvid', '需要有效的 BV 号。');
    }
    final VideoPart targetPart = part ?? video.initialPart;
    if (video.isCourse &&
        ((targetPart.courseEpisodeId ?? 0) <= 0 ||
            (targetPart.courseAid ?? 0) <= 0 ||
            !video.parts.any(
              (p) =>
                  p.cid == targetPart.cid &&
                  p.courseEpisodeId == targetPart.courseEpisodeId &&
                  p.courseAid == targetPart.courseAid,
            ))) {
      throw ArgumentError('课程章节缺少播放编号，请重新打开课程。');
    }
    if (targetPart.cid <= 0) {
      throw ArgumentError.value(targetPart.cid, 'part.cid', '需要有效的分P编号。');
    }
    if (quality <= 0) {
      throw ArgumentError.value(quality, 'quality', '需要有效的清晰度编号。');
    }
    if (initialPosition?.isNegative ?? false) {
      throw ArgumentError.value(
        initialPosition,
        'initialPosition',
        '初始位置不能为负数。',
      );
    }
    final preferences = await const PlaybackPreferencesService()
        .loadRoutePreferences();
    final confirmedOrdinary =
        _appPlatform == AppPlatform.android &&
        BilibiliHttpUserAgent.isKnownOrdinaryUpload(video) &&
        video.parts.any((part) => part.cid == targetPart.cid);
    final custom =
        confirmedOrdinary &&
            BilibiliHttpUserAgent.allowsPlaybackQuality(quality)
        ? await const HttpUserAgentPreferences().forRequest()
        : null;
    _ordinaryApiUserAgentAllowed = confirmedOrdinary;
    final PlaybackCodecPreference effectiveCodecPreference =
        codecPreference ?? preferences.codecPreference;
    await _invokeVoid('open', <String, Object?>{
      'linePreference': preferences.linePreference.name,
      'preferNonPcdn': preferences.preferNonPcdn,
      'codecPreference': effectiveCodecPreference.name,
      'preferDataSaving': preferDataSaving,
      'bvid': video.bvid.trim(),
      'cid': targetPart.cid,
      if (video.isCourse) 'courseEpisodeId': targetPart.courseEpisodeId,
      if (video.isCourse) 'courseAid': targetPart.courseAid,
      'pageNumber': targetPart.pageNumber,
      'quality': quality,
      'title': video.title,
      'partTitle': targetPart.title,
      'ownerName': video.ownerName,
      'initialPositionMs': initialPosition?.inMilliseconds,
      'wbiEnabled': await _behaviorPreferences.loadWbiSigningEnabled(),
      if (confirmedOrdinary) 'ordinaryApiUserAgentAllowed': true,
      'ordinaryApiUserAgent': ?custom,
    });
  }

  /// 将完整本地音视频文件交给 Android 在同一时间轴播放。
  @override
  Future<void> openLocalTracks({
    required String videoFilePath,
    required String audioFilePath,
    String title = '',
    Duration? initialPosition,
    VideoPreview? video,
    VideoPart? part,
  }) => _openLocalMedia(
    filePath: videoFilePath,
    audioFilePath: audioFilePath,
    title: title,
    initialPosition: initialPosition,
    video: video,
    part: part,
  );

  /// 保持原有单文件接口，旧缓存及既有调用方无需新增参数。
  @override
  Future<void> openLocalFile({
    required String filePath,
    String title = '',
    Duration? initialPosition,
    VideoPreview? video,
    VideoPart? part,
  }) => _openLocalMedia(
    filePath: filePath,
    title: title,
    initialPosition: initialPosition,
    video: video,
    part: part,
  );

  /// 直接播放本机文件，可附带独立音频，不请求任何网络播放数据。
  Future<void> _openLocalMedia({
    required String filePath,
    String? audioFilePath,
    String title = '',
    Duration? initialPosition,
    VideoPreview? video,
    VideoPart? part,
  }) async {
    final String normalizedPath = filePath.trim();
    if (normalizedPath.isEmpty) {
      throw ArgumentError.value(filePath, 'filePath', '需要有效的本地文件路径。');
    }
    if (audioFilePath != null && audioFilePath.trim().isEmpty) {
      throw ArgumentError('需要有效的本地音频文件路径。');
    }
    if (initialPosition?.isNegative ?? false) {
      throw ArgumentError.value(
        initialPosition,
        'initialPosition',
        '初始位置不能为负数。',
      );
    }
    final target = part ?? video?.initialPart;
    if (video != null &&
        ((video.isCourse
                ? (courseCacheMid ?? 0) <= 0 ||
                      courseCacheExpiryKind?.usableAt(
                            DateTime.now(),
                            courseCacheCheckedAt,
                            courseCacheUntil,
                          ) !=
                          true ||
                      !BilibiliCourseLink.isStorageKey(video.bvid) ||
                      video.bvid != 'cheese:ss${video.courseSeasonId}' ||
                      (target?.courseEpisodeId ?? 0) <= 0 ||
                      (target?.courseAid ?? 0) <= 0
                : !_bvidPattern.hasMatch(video.bvid.trim())) ||
            target == null ||
            target.cid <= 0)) {
      throw ArgumentError('无效的本地视频身份。');
    }
    _ordinaryApiUserAgentAllowed = false;
    await _invokeVoid('openLocal', <String, Object?>{
      'filePath': normalizedPath,
      if (video?.isCourse == true) ...{
        'courseCacheMid': courseCacheMid,
        'courseCacheCheckedAt': courseCacheCheckedAt!.millisecondsSinceEpoch,
        'courseCacheExpiryKind': courseCacheExpiryKind!.name,
        if (courseCacheUntil != null)
          'courseCacheUntil': courseCacheUntil!.millisecondsSinceEpoch,
        'courseEpisodeId': target!.courseEpisodeId,
        'courseAid': target.courseAid,
      },
      if (audioFilePath != null) 'audioFilePath': audioFilePath.trim(),
      'title': title,
      'initialPositionMs': initialPosition?.inMilliseconds,
      'bvid': video?.bvid.trim(),
      'cid': target?.cid,
      'pageNumber': target?.pageNumber,
      'partTitle': target?.title,
      'ownerName': video?.ownerName,
    });
  }

  /// 向 Android 原生播放器发送继续播放命令。
  @override
  Future<void> play() => _invokeVoid('play');

  /// 向 Android 原生播放器发送暂停命令。
  @override
  Future<void> pause() => _invokeVoid('pause');

  /// 向 Android 原生播放器发送相对快进或快退命令，并以毫秒传递时长。
  @override
  Future<void> seekBy(Duration offset) {
    return _invokeVoid('seekBy', <String, Object?>{
      'offsetMs': offset.inMilliseconds,
    });
  }

  /// 向 Android 原生播放器发送绝对跳转命令，并以毫秒传递时长。
  @override
  Future<void> seekTo(Duration position) {
    return _invokeVoid('seekTo', <String, Object?>{
      'positionMs': position.inMilliseconds,
    });
  }

  /// 检查 0.5 到 5 倍的速度范围后，把新的播放速度发送给 Android Media3。
  @override
  Future<void> setPlaybackSpeed(double speed) {
    if (!speed.isFinite || speed < 0.5 || speed > 5) {
      throw ArgumentError.value(speed, 'speed', '倍速必须在 0.5 到 5.0 之间。');
    }
    return _invokeVoid('setSpeed', <String, Object?>{'speed': speed});
  }

  /// 检查清晰度编号后，请求 Android 在当前进度切换播放源。
  @override
  Future<void> selectQuality(int quality) async {
    if (quality <= 0) {
      throw ArgumentError.value(quality, 'quality', '需要有效的清晰度编号。');
    }
    final preferences = await const PlaybackPreferencesService()
        .loadRoutePreferences();
    final custom =
        _ordinaryApiUserAgentAllowed &&
            _appPlatform == AppPlatform.android &&
            BilibiliHttpUserAgent.allowsPlaybackQuality(quality)
        ? await const HttpUserAgentPreferences().forRequest()
        : null;
    await _invokeVoid('selectQuality', <String, Object?>{
      'linePreference': preferences.linePreference.name,
      'preferNonPcdn': preferences.preferNonPcdn,
      'quality': quality,
      'wbiEnabled': await _behaviorPreferences.loadWbiSigningEnabled(),
      'ordinaryApiUserAgent': ?custom,
    });
  }

  /// 从 Android 本地偏好设置读取最后分P，以及原生层已校验的可恢复位置。
  @override
  Future<SavedPlaybackState?> loadSavedPlaybackState(String bvid) async {
    final Object? result = await _invokeResult(
      'getSavedPlaybackState',
      <String, Object?>{'bvid': bvid.trim()},
    );
    if (result is! Map) {
      return null;
    }
    final SavedPlaybackState state = SavedPlaybackState.fromPlatformMap(
      Map<Object?, Object?>.from(result),
    );
    return state.cid > 0 && state.pageNumber > 0 ? state : null;
  }

  /// 请求 Android 返回当前窗口亮度和媒体音量比例。
  @override
  Future<SystemPlaybackLevels> getSystemPlaybackLevels() async {
    final Object? result = await _invokeResult('getSystemPlaybackLevels');
    if (result is Map) {
      return SystemPlaybackLevels.fromPlatformMap(
        Map<Object?, Object?>.from(result),
      );
    }
    return const SystemPlaybackLevels(brightness: 0.5, volume: 0.5);
  }

  /// 检查亮度比例后交给 Android 当前播放窗口。
  @override
  Future<void> setScreenBrightness(double brightness) {
    return _invokeVoid('setScreenBrightness', <String, Object?>{
      'value': brightness.clamp(0.01, 1),
    });
  }

  /// 检查音量比例后交给 Android 媒体音量通道。
  @override
  Future<void> setMediaVolume(double volume) {
    return _invokeVoid('setMediaVolume', <String, Object?>{
      'value': volume.clamp(0, 1),
    });
  }

  /// 把当前视频宽高比发送给 Android，并返回系统是否成功进入画中画。
  @override
  Future<bool> enterPictureInPicture(double aspectRatio) async {
    final Object? result = await _invokeResult(
      'enterPictureInPicture',
      <String, Object?>{'aspectRatio': aspectRatio},
    );
    return result == true;
  }

  /// 请求 Android 使用 PixelCopy 截取当前视频画面，失败时返回空值。
  @override
  Future<String?> captureCurrentFrame() async {
    final Object? result = await _invokeResult('captureCurrentFrame');
    if (result is! String || result.trim().isEmpty) {
      return null;
    }
    return result.trim();
  }

  @override
  Future<LiveVideoFrame?> captureLiveVideoFrame() async {
    if (!ownsPlatformChannel) return null;
    final result = await _invokeResult('captureLiveVideoFrame');
    if (result is! Map) return null;
    final path = result['path'];
    final bvid = result['bvid'];
    final cid = result['cid'];
    final position = result['positionMs'];
    if (path is! String ||
        path.isEmpty ||
        bvid is! String ||
        bvid.isEmpty ||
        cid is! int ||
        cid <= 0 ||
        position is! int ||
        position < 0) {
      return null;
    }
    // Navigation may have moved on while Android was saving; let the caller
    // discard the returned file instead of losing the only reference to it.
    return LiveVideoFrame(
      path: path,
      position: Duration(milliseconds: position),
      bvid: bvid,
      cid: cid,
    );
  }

  /// 调用需要返回值的 Android 方法，并在服务释放后返回空值。
  Future<Object?> _invokeResult(
    String method, [
    Map<String, Object?>? arguments,
  ]) async {
    if (_disposed) {
      return null;
    }
    return _channel.invokeMethod<Object?>(method, arguments);
  }

  /// 调用不需要返回值的方法，并在服务已经释放时安全地忽略晚到的页面操作。
  Future<void> _invokeVoid(
    String method, [
    Map<String, Object?>? arguments,
  ]) async {
    if (_disposed) {
      return;
    }
    await _channel.invokeMethod<void>(method, arguments);
  }

  /// 接收 Android 主动推送的播放状态，并转换为 Dart 中稳定的类型。
  Future<void> _handlePlatformCall(MethodCall call) async {
    if (_disposed || !ownsPlatformChannel || call.arguments is! Map) {
      return;
    }
    final Map<Object?, Object?> values = Map<Object?, Object?>.from(
      call.arguments as Map<Object?, Object?>,
    );
    if (call.method == 'playbackRequestDiagnostic') {
      final diagnostic = PlaybackRequestDiagnostic.fromPlatformMap(values);
      if (diagnostic != null) {
        await _diagnosticsService.recordPlaybackRequest(diagnostic);
      }
    } else if (call.method == 'playbackEvent') {
      _stateController.add(PlaybackSnapshot.fromPlatformMap(values));
    }
  }

  /// 只在当前服务仍拥有原生通道时释放播放器，迟到的旧页面销毁不影响新所有者。
  @override
  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    try {
      if (ownsPlatformChannel) {
        await _channel.invokeMethod<void>('dispose');
      }
    } on MissingPluginException {
      // 测试或非 Android 平台没有原生实现时，不影响页面正常销毁。
    } finally {
      if (identical(_activeService, this)) {
        _activeService = null;
        _channel.setMethodCallHandler(null);
      }
      await _stateController.close();
    }
  }
}
