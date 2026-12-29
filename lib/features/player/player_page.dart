import '../../services/course_cache_access.dart';
import '../../services/course_cache_library.dart';
import '../../services/cache_lifecycle.dart';
import '../learning/learning_add_sheet.dart';
import '../learning/learning_video_lookup.dart';
import 'dart:async';
import 'dart:ui' as ui;
import '../../models/ab_repeat_range.dart';
import '../../models/playback_queue.dart';
import 'widgets/player_ab_repeat_sheet.dart';
import 'widgets/player_ab_repeat_dock.dart';

import 'package:focubili/features/common/app_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderProxyBox, ScrollCacheExtent;
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import 'package:window_manager/window_manager.dart';
import 'widgets/player_tap_gesture.dart';
import 'widgets/player_video_tags.dart';

import '../../core/widgets/drag_checkbox_options.dart';
import '../../core/theme/v7_palette.dart';
import '../../core/widgets/settings_icon_slot.dart';
import '../../core/widgets/v7_surface.dart';
import '../../core/layout/adaptive_layout.dart';
import '../../core/layout/app_scroll_behavior.dart';
import '../../core/layout/device_orientation_policy.dart';
import '../../core/widgets/drag_selection_region.dart';
import '../../features/common/watch_history_badge.dart';
import '../common/video_batch_actions.dart';
import '../../features/focus/focus_timer_controller.dart';
import '../../features/focus/focus_timer_scope.dart';
import '../../features/focus/player_focus_sheet.dart';
import '../../features/focus/player_focus_onboarding.dart';
import '../../features/notes/video_note_composer.dart';
import '../../features/profile/user_profile_page.dart';
import '../../features/profile/content_blocklist_page.dart';
import '../../features/search/content_block_actions.dart';
import '../../models/video_note.dart';
import '../../platform/app_platform.dart';
import '../../models/video_preview.dart';
import '../../models/public_profile.dart';
import '../../models/offline_download_task.dart';
import '../../models/offline_video_download.dart';
import '../../models/app_favorite.dart';
import '../../models/player_enhancement.dart';
import '../../models/video_shot_preview.dart';
import '../../models/watch_history_entry.dart';
import '../../models/learning_list_entry.dart';
import '../../services/device_status_service.dart';
import '../../services/external_link_service.dart';
import '../../services/native_playback_service.dart';
import '../../services/live_video_frame_playback_service.dart';
import '../../services/playback_service_factory.dart';
import '../../services/playback_video_surface.dart';
import '../../services/player_overlay_service.dart';
import '../../services/subtitle_diagnostic_log.dart';
import '../../services/player_overlay_service_factory.dart';
import '../../services/problem_diagnostics_service.dart';
import '../../services/bilibili_public_content_service.dart';
import '../../services/bilibili_interaction_service.dart';
import '../../services/bilibili_image_url_policy.dart';
import '../../services/bilibili_service.dart';
import '../../services/watch_history_service.dart';
import '../../services/learning_list_service.dart';
import '../../services/offline_video_service.dart';
import '../../services/offline_download_queue.dart';
import '../../services/download_notification_service.dart';
import '../../services/playback_source_resolver.dart';
import '../../services/local_file_playback_service.dart';
import '../../services/listening_playback_service.dart';
import '../../services/windows_experience_service.dart';
import '../../services/player_route_session.dart';
import '../profile/offline_videos_page.dart';
import '../../services/app_favorites_service.dart';
import '../../services/video_shot_service.dart';
import '../../services/image_resource_cache.dart';
import '../../services/video_note_service.dart';
import '../../models/player_overlay_data.dart';
import '../../models/danmaku_preferences.dart';
import '../../models/danmaku_launch_scheduler.dart';
import '../../models/danmaku_presentation_window.dart';
import '../../models/danmaku_timeline_index.dart';
import '../../models/focus_session.dart';
import '../../models/playback_preferences.dart';
import '../../services/danmaku_preferences_service.dart';
import '../../services/playback_preferences_service.dart';
import '../../services/visual_preferences_service.dart';
import '../../services/bilibili_player_enhancement_service.dart';
import 'enhancements/interactive_video_overlay.dart';
import 'enhancements/playback_completion_overlay.dart';
import 'enhancements/player_enhancement_controller.dart';
import 'enhancements/video_chapter_widgets.dart';
import 'playback_resume_plan.dart';
import 'widgets/player_control_widgets.dart';
import 'widgets/player_hover_menu.dart';
import 'widgets/player_control_layout.dart';
import 'widgets/player_library_action.dart';
import 'widgets/player_note_tile.dart';
import 'widgets/fullscreen_video_transform.dart';
import 'widgets/player_timeline.dart';
import 'widgets/player_subtitle_sheet.dart';
import 'widgets/player_subtitle_preview.dart';
import 'widgets/player_subtitle_caption.dart';
import 'widgets/player_action_feedback.dart';
import 'widgets/player_feedback_layout.dart';
import 'widgets/player_notice_controller.dart';

part 'player_collection_sheet.dart';
part 'player_layout_widgets.dart';
part 'player_danmaku_rendering.dart';
part 'player_playback_session.dart';
part 'player_ab_repeat_coordinator.dart';
part 'player_learning_coordinator.dart';
part 'player_focus_coordinator.dart';
part 'player_gesture_coordinator.dart';
part 'player_notes_workspace.dart';
part 'player_note_flags_coordinator.dart';
part 'player_timeline_view.dart';
part 'player_viewport_coordinator.dart';
part 'player_overlay_coordinator.dart';
part 'player_controls_coordinator.dart';
part 'player_listening_coordinator.dart';
part 'player_sleep_timer_coordinator.dart';
part 'player_video_coordinator.dart';
part 'player_playlist_coordinator.dart';
part 'player_controls_view.dart';
part 'player_tools_panel.dart';
part 'player_feedback_view.dart';
part 'player_details_view.dart';
part 'player_local_library.dart';
part 'player_multi_part_cache.dart';
part 'player_collection_view.dart';
part 'player_page_view.dart';
part 'player_desktop_pointer.dart';

/// 标识播放器画面应保留比例、裁切填充，还是按容器比例拉伸。
enum _VideoFitMode { contain, cover, stretch }

/// 标识合集展开列表的四种本地排序方式，不改变服务端原始合集顺序。
enum _CollectionEntryOrder { original, newest, oldest, mostPlayed }

/// 标识播放器首次跳转来自笔记还是专注记录，以显示准确提示文案。
enum PlayerInitialPositionSource { note, focus, learning, externalLink }

/// 新架构的原生播放器页面，提供简洁的 App 风格控制层。
class PlayerPage extends StatefulWidget {
  /// 创建播放器页面，并允许测试替换原生播放和本地观看记录服务。
  const PlayerPage({
    super.key,
    required this.video,
    this.playbackService,
    this.watchHistoryService,
    this.learningListService,
    this.learningContinuationScope,
    this.deviceStatusService,
    this.playerOverlayService,
    this.bilibiliService,
    this.publicContentService,
    this.interactionService,
    this.videoShotService,
    this.videoShotImageCache,
    this.videoNoteService,
    this.danmakuPreferencesService,
    this.playbackPreferencesService,
    this.playerEnhancementService,
    this.offlineVideoService,
    this.downloadQueue,
    this.forceOffline = false,
    this.appFavoritesService,
    this.focusTimerController,
    this.externalLinkLauncher,
    this.appPlatform,
    this.initialPartCid,
    this.playbackQueue,
    this.initialPosition,
    this.initialPositionSource = PlayerInitialPositionSource.note,
  });

  final VideoPreview video;
  final PlaybackQueue? playbackQueue;
  final PlaybackService? playbackService;
  final WatchHistoryService? watchHistoryService;
  final LearningListService? learningListService;

  /// Stable IDs visible in the source learning list (folder, search or filter).
  /// A null scope keeps the ordinary "continue through my learning list".
  final Set<String>? learningContinuationScope;
  final DeviceStatusService? deviceStatusService;
  final PlayerOverlayService? playerOverlayService;
  final BilibiliService? bilibiliService;
  final BilibiliPublicContentService? publicContentService;
  final BilibiliInteractionService? interactionService;
  final VideoShotService? videoShotService;
  final ImageResourceCache? videoShotImageCache;
  final VideoNoteService? videoNoteService;
  final DanmakuPreferencesService? danmakuPreferencesService;
  final PlaybackPreferencesService? playbackPreferencesService;
  final BilibiliPlayerEnhancementService? playerEnhancementService;
  final OfflineVideoService? offlineVideoService;
  final OfflineDownloadQueue? downloadQueue;
  final bool forceOffline;
  final AppFavoritesService? appFavoritesService;
  final FocusTimerController? focusTimerController;
  final ExternalLinkLauncher? externalLinkLauncher;
  final AppPlatform? appPlatform;
  final int? initialPartCid;
  final Duration? initialPosition;
  final PlayerInitialPositionSource initialPositionSource;

  /// 创建播放器状态，保存播放、进度、控制层和全屏状态。
  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

/// 管理原生视频纹理、播放状态、手势、控制层和系统全屏状态。
class _PlayerPageState extends State<PlayerPage>
    with
        SingleTickerProviderStateMixin,
        WidgetsBindingObserver,
        _PlayerPlaybackSession,
        _PlayerLearningCoordinator,
        _PlayerFocusCoordinator,
        _PlayerGestureCoordinator,
        _PlayerNotesWorkspace,
        _PlayerAbRepeatCoordinator,
        _PlayerNoteFlagsCoordinator,
        _PlayerViewportCoordinator,
        _PlayerOverlayCoordinator,
        _PlayerListeningCoordinator,
        _PlayerSleepTimerCoordinator,
        _PlayerControlsCoordinator,
        _PlayerVideoCoordinator,
        _PlayerPlaylistCoordinator {
  @override
  late final PlaybackService _playbackService;
  @override
  late final WatchHistoryService _watchHistoryService;
  @override
  late final LearningListService _learningListService;
  final _collectionLearningMembership = ValueNotifier<Set<String>>({});
  bool _collectionLearningAddBusy = false;
  @override
  late final DeviceStatusService _deviceStatusService;
  @override
  late final AppPlatform _appPlatform;
  @override
  late final BilibiliService _bilibiliService;
  @override
  late final BilibiliPublicContentService _publicContentService;
  late final BilibiliInteractionService _interactionService;
  @override
  late final VideoShotService _videoShotService;
  @override
  late final VideoNoteService _videoNoteService;
  @override
  late final ProblemDiagnosticsService _problemDiagnosticsService;
  VideoPreview? _displayedVideo;
  int _collectionSessionGeneration = 0;
  final _tagSession = PlayerTagSession();

  /// 用稳定身份识别同一合集，两个空来源也视为相同。
  bool _sameCollection(VideoCollection? first, VideoCollection? second) =>
      first?.id == second?.id &&
      first?.ownerMid == second?.ownerMid &&
      first?.title == second?.title;

  /// 读取由初始化或切播流程绑定的视频。
  @override
  VideoPreview get _activeVideo => _displayedVideo!;

  /// 切离合集时使旧保存入口失效，播放源确认前暂停标签联网。
  @override
  set _activeVideo(VideoPreview video) {
    if (!_sameCollection(_displayedVideo?.collection, video.collection)) {
      _collectionSessionGeneration += 1;
    }
    _displayedVideo = video;
    _tagSession.bind(video, online: false);
  }

  /// 将实际播放源的在线状态同步给详情标签会话。
  @override
  void _setOnlineVideoTags(bool online) => _tagSession.setOnline(online);

  @override
  late VideoPart _currentPart;
  BilibiliInteractionState _interactionState = const BilibiliInteractionState();
  bool _readingInteractionState = false;
  bool _interactionNeedsOnlineRefresh = false;

  /// 供详情与作者卡锁定互动，新稿件和离线清空的状态需先完整读取。
  bool get _interactionLoading =>
      _playingOffline ||
      _interactionNeedsOnlineRefresh ||
      _readingInteractionState;

  /// 判断当前分 P 是否已打开在线源，可以读取该稿件的互动状态。
  bool get _hasCurrentOnlineMetadata =>
      !_playingOffline &&
      _onlineMetadataPart ==
          (_activeVideo.bvid, _activeVideo.aid, _currentPart.cid);

  /// 当前分 P 已打开在线源、互动仍被锁定且没有在途读取时才可重试。
  bool get _canRetryVideoInteractionState =>
      _hasCurrentOnlineMetadata &&
      _interactionNeedsOnlineRefresh &&
      !_readingInteractionState;

  /// 重新核对入口条件，防止连续点击或旧回调重复发起读取。
  void _retryVideoInteractionState() {
    if (mounted && _canRetryVideoInteractionState) {
      _startVideoInteractionStateLoad();
    }
  }

  int _interactionLoadRevision = 0;
  final Map<int, String> _videoInteractionActions = <int, String>{};

  /// 只显示当前稿件的写操作，其余稿件的锁由各自请求释放。
  String? get _interactionAction => _videoInteractionActions[_activeVideo.aid];
  final _collectionSubscription = ValueNotifier<_CollectionSubscription>((
    seasonId: null,
    subscribed: false,
    known: false,
    loading: false,
    busy: false,
    notice: null,
  ));
  int _collectionSubscriptionGeneration = 0;

  final Map<int, bool> _authorFollowingStates = <int, bool>{};
  final Set<int> _authorFollowActions = <int>{};
  int _likeCountDelta = 0;
  int _coinCountDelta = 0;
  int _favoriteCountDelta = 0;
  @override
  final List<VideoPreview> _collectionVideoBackStack = <VideoPreview>[];
  @override
  final ScrollController _partScrollController = ScrollController();
  @override
  final ScrollController _collectionPreviewScrollController =
      ScrollController();
  final Map<String, TapGestureRecognizer> _descriptionMentionRecognizers =
      <String, TapGestureRecognizer>{};
  final Map<String, TapGestureRecognizer> _descriptionLinkRecognizers =
      <String, TapGestureRecognizer>{};
  @override
  bool _showControls = true;
  final FocusNode _playerToolsTriggerFocus = FocusNode(
    debugLabel: 'Player tools trigger',
  );
  _PlayerToolsSession? _playerToolsSession;
  @override
  bool get _playerToolsOpen => _playerToolsSession != null;

  /// 清理上一支视频的互动和本机操作状态。
  @override
  void _resetVideoInteractionState() {
    _resetOnlineInteractionState();
    _currentVideoDownloaded = false;
    _appFavoriteFolderIds = const <String>{};
  }

  /// 清除读取状态，同稿切分 P 时保留已知互动，写操作自行释放各目标的锁。
  @override
  void _resetOnlineInteractionState({bool keepVideoState = false}) {
    _readingInteractionState = false;
    if (keepVideoState) return;
    _interactionNeedsOnlineRefresh =
        !_activeVideo.isCourse && _activeVideo.aid > 0;
    _interactionState = const BilibiliInteractionState();
    _authorFollowingStates.clear();
    _likeCountDelta = 0;
    _coinCountDelta = 0;
    _favoriteCountDelta = 0;
  }

  /// 仅在线播放源打开后读取 B 站互动状态。
  @override
  void _startVideoInteractionStateLoad() {
    unawaited(_loadVideoInteractionState());
  }

  /// 在线和本地播放都提供本机下载与收藏入口。
  @override
  void _loadLocalVideoActions() {
    unawaited(_loadCollectionSubscription());
    unawaited(_loadOfflineState());
    unawaited(_loadAppFavoriteState());
  }

  /// 账号变化后立即清除旧账号的显示，再读取当前合集。
  void _refreshCollectionSubscriptionForAccount() {
    unawaited(_loadCollectionSubscription(reset: true));
  }

  /// 为播放器各个视图扩展提供统一的状态更新入口，避免扩展直接访问 State 的保护成员。
  /// Refreshes local per-part membership without requesting online interaction data.
  @override
  void _refreshOfflinePartState() {
    _updatePlayerState(() => _currentVideoDownloaded = false);
    unawaited(_loadOfflineState());
  }

  /// Applies view-owned state changes only while mounted.
  void _updatePlayerState(VoidCallback update) {
    if (mounted) {
      setState(update);
    }
  }

  @override
  double _progress = 0;
  @override
  Timer? _controlsTimer;
  @override
  Timer? _interactivePromptTimer;
  @override
  final PlayerNoticeController _playerNotices = PlayerNoticeController();
  @override
  Timer? _playerStatusTimer;
  @override
  Timer? _sleepTimer;
  @override
  double _playbackSpeed = 1;
  @override
  bool _playbackLoopEnabled = false;
  @override
  DateTime? _sleepTimerDeadline;
  @override
  int? _pauseAfterPlayCount;
  @override
  int _completedPlayCount = 0;
  @override
  bool _loopRestartInFlight = false;
  @override
  bool _partSelectorExpanded = false;
  @override
  bool _partsAscending = true;
  @override
  _VideoFitMode _videoFitMode = _VideoFitMode.contain;
  @override
  bool _descriptionExpanded = false;
  @override
  String? _openingCollectionBvid;
  @override
  bool _interactiveChoiceOpening = false;
  @override
  DateTime _playerClock = DateTime.now();
  @override
  int? _batteryPercent;
  @override
  DeviceNetworkType _networkType = DeviceNetworkType.other;
  @override
  bool _playerStatusSyncScheduled = false;
  @override
  bool _pendingPlayerStatusVisible = false;
  @override
  String? _locatedCollectionPreviewBvid;
  @override
  late final PlaybackPreferencesService _playbackPreferencesService;
  @override
  late final PlayerEnhancementController _playerEnhancementController;
  @override
  late final OfflineVideoService _offlineVideoService;
  late final OfflineDownloadQueue _downloadQueue;
  StreamSubscription<dynamic>? _downloadCompletionSubscription;
  late final PlayerRouteSession _routeSession;
  bool _offlineDownloading = false;
  bool _currentVideoDownloaded = false;
  int _offlineStateGeneration = 0;
  late final AppFavoritesService _appFavoritesService;
  Set<String> _appFavoriteFolderIds = const <String>{};
  bool _appFavoriteLoading = false;
  bool _appFavoriteBusy = false;
  @override
  PlaybackPreferences _playbackPreferences = const PlaybackPreferences();

  /// 判断原生播放器是否真的在播放，避免 Flutter 页面自己伪造播放状态。
  @override
  bool get _playing => _playbackSnapshot.isPlaying;

  /// 优先使用原生播放器返回的真实总时长，加载前暂以视频卡片时长保持界面稳定。
  @override
  Duration get _displayDuration {
    return _playbackSnapshot.duration > Duration.zero
        ? _playbackSnapshot.duration
        : _currentPart.duration;
  }

  /// 切换简介的展开状态，供详情视图扩展通过合法的 State 成员刷新界面。
  void _toggleDescriptionExpanded() {
    setState(() {
      _descriptionExpanded = !_descriptionExpanded;
    });
  }

  /// 应用初始续播配置；恢复到其他分 P 时同时撤销旧字幕和弹幕请求。
  @override
  void _applyInitialPlaybackConfiguration({
    required VideoPart part,
    required SystemPlaybackLevels levels,
    required DeviceNetworkType networkType,
    required int preferredQuality,
  }) {
    final partChanged = _currentPart.cid != part.cid;
    if (partChanged) {
      _cancelHorizontalScrub();
      _resetVideoShotPreview();
      _clearSubtitlesForPart();
      _clearDanmakuForPart();
    }
    setState(() {
      _currentPart = part;
      _brightness = levels.brightness;
      _volume = levels.volume;
      _networkType = networkType;
      _currentQuality = preferredQuality;
      _preferredOpeningQuality = preferredQuality;
      _defaultQualityPending = true;
    });
    if (partChanged) _refreshPlayerNoteIdentity();
  }

  /// 创建播放服务、订阅原生状态，并启动视频纹理和播放数据请求。
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initializePlayerOverlayCoordinator(vsync: this);
    CacheLifecycle.subtitles.addListener(_invalidateSubtitleSession);
    _activeVideo = widget.video;
    _currentPart = _activeVideo.initialPart;
    _resetOnlineInteractionState();
    _notePartCid = _currentPart.cid;
    _playbackService = widget.playbackService ?? createDefaultPlaybackService();
    _watchHistoryService = widget.watchHistoryService ?? WatchHistoryService();
    _learningListService = widget.learningListService ?? LearningListService();
    _deviceStatusService =
        widget.deviceStatusService ?? const NativeDeviceStatusService();
    _bilibiliService = widget.bilibiliService ?? BilibiliVideoInfoService();
    _tagSession.initialize(_bilibiliService);
    _publicContentService =
        widget.publicContentService ?? BilibiliHttpPublicContentService();
    _interactionService =
        widget.interactionService ?? BilibiliInteractionService();
    _videoShotService =
        widget.videoShotService ??
        (widget.playbackService == null
            ? BilibiliVideoShotService.shared
            : const EmptyVideoShotService());
    _videoNoteService = widget.videoNoteService ?? VideoNoteService();
    _initializePlayerNoteFlags();
    _appPlatform = widget.appPlatform ?? AppPlatformDetector.current;
    if (_appPlatform.isDesktop) {
      FocusManager.instance
        ..addListener(_handleDesktopPlayerFocusChanged)
        ..addEarlyKeyEventHandler(_handleDesktopEditorEscape)
        ..addEarlyKeyEventHandler(_handleDesktopPlayerKeys)
        ..addLateKeyEventHandler(_handleDesktopPlayerEscape);
    }
    _problemDiagnosticsService = ProblemDiagnosticsService();
    _playbackPreferencesService =
        widget.playbackPreferencesService ?? const PlaybackPreferencesService();
    _offlineVideoService = widget.offlineVideoService ?? OfflineVideoService();
    _downloadQueue = widget.downloadQueue ?? OfflineDownloadQueue.instance;
    OfflineVideoService.revision.addListener(_refreshOfflinePartState);
    CacheLifecycle.account.addListener(_refreshOfflinePartState);
    CacheLifecycle.account.addListener(
      _refreshCollectionSubscriptionForAccount,
    );
    _downloadCompletionSubscription = _downloadQueue.completions.listen((_) {
      if (mounted) unawaited(_loadOfflineState());
    });
    _routeSession = PlayerRouteSession(
      pause: _pauseForExternalNavigation,
      restore: _restoreFromExternalNavigation,
    )..attach();
    _appFavoritesService = widget.appFavoritesService ?? AppFavoritesService();
    _playerEnhancementController = PlayerEnhancementController(
      service: _PlayerSourceEnhancementService(
        widget.playerEnhancementService ??
            (widget.playbackService == null
                ? BilibiliPublicPlayerEnhancementService()
                : const EmptyPlayerEnhancementService()),
      ),
    )..addListener(_handlePlayerEnhancementChanged);
    _initializePlaylist();
    _startPlayerPlaybackSession(widget.initialPosition);
    unawaited(_loadWatchHistoryBadges());
    unawaited(_loadCurrentLearningListEntry());
    _loadLocalVideoActions();
    unawaited(_loadCollectionLearningMembership());
    unawaited(_loadDanmakuPreferences());
    if (widget.playbackService == null) {
      unawaited(_allowPlayerOrientations());
    }
  }

  /// 绑定应用级专注控制器，使从首页或播放器发起的专注都能触发结束联动。
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_appPlatform.isDesktop && ModalRoute.isCurrentOf(context) == false) {
      _desktopTapRecognizer?.cancelPendingTap();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _handleDesktopPlayerFocusChanged();
      });
    }
    _restoreNotesForInlineLayout();
    _bindFocusController(
      widget.focusTimerController ?? FocusTimerScope.maybeOf(context),
    );
    _scheduleOrientationSync();
  }

  /// 设备尺寸或旋转发生变化时，在下一帧根据横竖屏同步播放器全屏状态。
  @override
  void didChangeMetrics() {
    _scheduleOrientationSync();
  }

  /// 返回应用时刷新本机笔记，兼容从外部笔记页面返回后的标记更新。
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _handleAbRepeatLifecycle(state);
    _desktopWindowActive = state == AppLifecycleState.resumed;
    if (state == AppLifecycleState.resumed) {
      unawaited(_loadCurrentVideoNotes());
    } else {
      _desktopTapRecognizer?.cancelPendingTap();
      _cancelTemporaryLongPress();
    }
  }

  /// 读取当前电量；替换了原生播放器却未提供设备服务时直接返回未知，避免调用不存在的平台通道。
  @override
  Future<int?> _loadBatteryPercentSafely() async {
    if (widget.playbackService != null && widget.deviceStatusService == null) {
      return null;
    }
    try {
      return await _deviceStatusService.loadBatteryPercent();
    } catch (_) {
      return null;
    }
  }

  /// 测试或父组件更换注入控制器时，解绑旧实例并监听新实例。
  @override
  void didUpdateWidget(covariant PlayerPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focusTimerController != widget.focusTimerController) {
      _bindFocusController(
        widget.focusTimerController ?? FocusTimerScope.maybeOf(context),
      );
    }
  }

  /// 离开页面前取消重试状态、订阅和计时器，释放原生资源并恢复竖屏与系统栏。
  @override
  void dispose() {
    if (_appPlatform.isDesktop) {
      FocusManager.instance
        ..removeListener(_handleDesktopPlayerFocusChanged)
        ..removeEarlyKeyEventHandler(_handleDesktopEditorEscape)
        ..removeEarlyKeyEventHandler(_handleDesktopPlayerKeys)
        ..removeLateKeyEventHandler(_handleDesktopPlayerEscape);
    }
    _tagSession.dispose();
    _playerToolsSession?.closeAfterOwnerDisposed();
    _playerToolsTriggerFocus.dispose();
    _disposePlaylist();
    final abRepeatDrain = _disposeAbRepeat();
    CacheLifecycle.subtitles.removeListener(_invalidateSubtitleSession);
    OfflineVideoService.revision.removeListener(_refreshOfflinePartState);
    CacheLifecycle.account.removeListener(_refreshOfflinePartState);
    CacheLifecycle.account.removeListener(
      _refreshCollectionSubscriptionForAccount,
    );
    _collectionSubscription.dispose();
    _collectionLearningMembership.dispose();
    unawaited(_downloadCompletionSubscription?.cancel());
    _routeSession.detach();
    WidgetsBinding.instance.removeObserver(this);
    _flushCurrentWatchHistoryProgress();
    _flushCurrentLearningListProgress();
    _disposePlayerControlsCoordinator();
    _disposePlayerVideoCoordinator();
    _disposePlayerPlaybackSession();
    _disposePlayerFocusCoordinator();
    final speedDrain = _disposePlayerGestureCoordinator();
    _disposePlayerNotesWorkspace();
    _disposePlayerOverlayCoordinator();
    _disposeDescriptionRecognizers();
    unawaited(
      Future.wait([
        abRepeatDrain,
        speedDrain,
      ]).whenComplete(_playbackService.dispose),
    );
    unawaited(_restoreSystemUi());
    super.dispose();
  }

  /// 构建播放器，并拦住处于互动锁定状态的关注按钮点击。
  @override
  Widget build(BuildContext context) {
    _refreshPlayerTools();
    final buttonStyle = TextButtonTheme.of(context).style;
    return TextButtonTheme(
      data: TextButtonThemeData(
        style: _interactionLoading
            ? (buttonStyle ?? const ButtonStyle()).copyWith(
                backgroundBuilder: _guardDisabledFollowTap,
              )
            : buttonStyle,
      ),
      child: _buildPlayerPage(context),
    );
  }
}

/// 用空视频身份清除控制器状态，同时复用其已有的在途请求失效机制。
class _PlayerSourceEnhancementService
    implements BilibiliPlayerEnhancementService {
  /// 保存当前页面选用的真实或测试增强服务。
  const _PlayerSourceEnhancementService(this.delegate);

  final BilibiliPlayerEnhancementService delegate;

  /// 清除状态用的空身份直接返回空章节和剧情。
  @override
  Future<PlayerEnhancementMetadata> loadMetadata({
    required String bvid,
    required int cid,
  }) => bvid.isEmpty
      ? Future.value(const PlayerEnhancementMetadata())
      : delegate.loadMetadata(bvid: bvid, cid: cid);

  /// 请求播放器已选定的剧情节点。
  @override
  Future<InteractiveVideoNode> loadInteractiveNode({
    required String bvid,
    required int graphVersion,
    int? edgeId,
  }) => delegate.loadInteractiveNode(
    bvid: bvid,
    graphVersion: graphVersion,
    edgeId: edgeId,
  );
}
