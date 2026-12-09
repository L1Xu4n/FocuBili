part of 'player_page.dart';

/// 封装播放器会话初始化、状态快照同步、续播恢复、清晰度确认和失败重试。
mixin _PlayerPlaybackSession on State<PlayerPage> {
  static const Duration _sessionTransientHintDuration = Duration(seconds: 3);

  StreamSubscription<PlaybackSnapshot>? _playbackSubscription;
  PlaybackSnapshot _playbackSnapshot = const PlaybackSnapshot();
  int? _textureId;
  String? _resumeNotice;
  Timer? _resumeNoticeTimer;
  int _currentQuality = 64;
  int? _pendingQualitySelection;
  bool _qualitySelectionSawLoading = false;
  List<PlaybackQuality> _availableQualities = const <PlaybackQuality>[
    PlaybackQuality(id: 64, label: '高清 720P'),
  ];
  bool _isRetrying = false;
  int? _shownRestoredCid;
  bool _completionPromptVisible = false;
  bool _completionLearningFinished = false;
  bool _interactivePromptVisible = false;
  int _preferredOpeningQuality = PreferredPlaybackQuality.p720.id;
  bool _defaultQualityPending = true;
  PlaybackResumePlan? _openingResumePlan;
  bool _playingOffline = false;
  static const _localCacheQuality = -1;
  String? _sourceChoicePart;
  bool? _sourceChoiceLocal;
  bool _changingPlaybackSource = false;
  int? _offlineQuality;
  int _sourceGeneration = 0;
  (int, int)? _readyOnlineOverlaySource;
  (String, int, int)? _onlineMetadataPart;
  int _onlineMetadataEpoch = 0;
  ({String bvid, int cid, int graphVersion, int edgeId})?
  _pendingInteractiveBranch;
  bool _externalNavigationSuspended = false;
  bool _audioOnlyAutoApplied = false;
  void Function(PlaybackSnapshot)? _observeDefaultAudioSource;
  ({String bvid, int cid, bool local})? _autoAudioOnlySource;
  Duration _autoAudioOnlyPosition = Duration.zero;
  bool _autoAudioOnlyResume = true;
  bool _autoAudioOnlyRestoring = false;
  void Function(PlaybackSnapshot)? _observeSourceStartup;

  int get _partSwitchGeneration;

  // A touch/pen double tap can pause without changing already hidden controls.
  // Consume this exception on its confirming snapshot, only on the same source.
  int? _hiddenGesturePauseSource;

  AppPlatform get _appPlatform;
  bool get _controlsLocked;

  void _maybeAutoEnableSubtitles();
  void _cancelAutomaticSubtitlesForLocalSource();
  void _clearDanmakuForPart();
  void _resetOnlineInteractionState({bool keepVideoState = false});
  void _startVideoInteractionStateLoad();
  void _loadLocalVideoActions();

  /// 将播放源的在线状态交给页面持有的标签会话。
  void _setOnlineVideoTags(bool online);
  set _networkType(DeviceNetworkType value);

  /// 只在已打开的在线画面结束初始续播定位后请求弹幕。
  bool get _canLoadOnlineDanmaku {
    final snapshot = _playbackSnapshot;
    final source = snapshot.sourceIdentity;
    return !_playingOffline &&
        _readyOnlineOverlaySource ==
            (_sourceGeneration, _partSwitchGeneration) &&
        !_externalNavigationSuspended &&
        snapshot.phase == PlaybackPhase.ready &&
        !snapshot.audioOnly &&
        !snapshot.isRestoringPosition &&
        (source == null ||
            source ==
                (bvid: _activeVideo.bvid, cid: _currentPart.cid, local: false));
  }

  bool _observeAbRepeatSnapshot(
    PlaybackSnapshot previous,
    PlaybackSnapshot snapshot, {
    required bool positionEvent,
  });
  void _clearAbRepeatForNavigation();
  void _cancelNoteCaptureForExternalNavigation();
  Future<void> _suspendAbRepeatForSource();
  void _resumeAbRepeatAfterSource();
  Future<void> _prepareAbRepeatManualSeek(Duration target);
  Future<void> _drainAbRepeatSeek();
  bool get _abRepeatActive;

  /// 由手势协调器为真实播放暂停切换提供短暂动画。
  void _showPlaybackActionFeedback(bool playing);
  void _clearPlayerPointerForTransition();
  bool _shouldAnimatePlaybackAction(
    PlaybackSnapshot previous,
    PlaybackSnapshot snapshot,
  );

  /// Provided by the video coordinator to reclaim Android's shared native channel.
  Future<void> _restorePlaybackAfterNestedPlayer({required bool shouldResume});

  /// Invalidates pending source selection and awaits a pause before external routing.
  Future<void> _pauseForExternalNavigation() async {
    _cancelNoteCaptureForExternalNavigation();
    _clearAbRepeatForNavigation();
    _externalNavigationSuspended = true;
    _sourceGeneration++;
    _clearPlayerPointerForTransition();
    if (_appPlatform.isDesktop) await _settleTemporaryPlaybackSpeed();
    await _suspendAbRepeatForSource();
    final service = _playbackService;
    if (service is! NativePlaybackService || service.ownsPlatformChannel) {
      await service.pause();
    }
  }

  /// Reclaims a replaced native surface while leaving the old video paused.
  Future<void> _restoreFromExternalNavigation() async {
    if (!mounted) return;
    _externalNavigationSuspended = false;
    await _restorePlaybackAfterNestedPlayer(shouldResume: false);
  }

  /// Supplies verified local records for every playback entry point.
  OfflineVideoService get _offlineVideoService;

  /// Refreshes membership after resume planning changes the initially selected part.
  void _refreshOfflinePartState();

  /// An explicit quality-menu choice applies only to this exact part.
  bool? _localSourceOverride(
    VideoPreview video,
    VideoPart part, {
    bool? useLocal,
  }) {
    if (widget.forceOffline && widget.video.isCourse) return true;
    return useLocal ??
        ('${video.bvid}:${part.cid}' == _sourceChoicePart
            ? _sourceChoiceLocal
            : null) ??
        (widget.forceOffline && video.bvid == widget.video.bvid ? true : null);
  }

  /// Validates offline-only transitions before page identity or progress ownership changes.
  Future<void> _checkPlaybackPart(VideoPreview video, VideoPart part) async {
    if (_localSourceOverride(video, part) == true) {
      await PlaybackSourceResolver(
        _offlineVideoService,
      ).resolve(video.bvid, part.cid, preferLocal: true, requireLocal: true);
    }
  }

  Future<void> _settleTemporaryPlaybackSpeed();

  void _cancelDesktopRightShortcut();

  /// 在提交新视频、分 P 或本地源时立即撤销上一来源的在线回填。
  void _invalidateOnlineMetadata() {
    _onlineMetadataEpoch++;
    _onlineMetadataPart = null;
    _readyOnlineOverlaySource = null;
  }

  /// 比对稿件和分 P，避免只靠 BV 号或来源请求完成顺序识别当前内容。
  bool _matchesVideoPart(VideoPreview video, int cid) =>
      _activeVideo.bvid == video.bvid &&
      _activeVideo.aid == video.aid &&
      _currentPart.cid == cid;

  /// 复用增强控制器的请求令牌，同步撤销旧章节及剧情节点的在途响应。
  void _clearPlayerEnhancements() {
    unawaited(_playerEnhancementController.load(bvid: '', cid: 0));
  }

  /// Opens the chosen source through the existing backend and retains player controls.
  Future<void> _openPlaybackSource(
    VideoPreview video, {
    required VideoPart part,
    required int quality,
    Duration? initialPosition,
    bool? useLocal,
    bool allowStartupFallback = true,
    bool useNetworkDefault = false,
  }) async {
    final generation = ++_sourceGeneration;
    final navigation = _partSwitchGeneration;
    final stopRevision = _playbackStopRevision;
    _observeSourceStartup = null;
    _observeDefaultAudioSource = null;
    bool isCurrent() =>
        mounted &&
        generation == _sourceGeneration &&
        navigation == _partSwitchGeneration &&
        !_externalNavigationSuspended;
    _clearPlayerPointerForTransition();
    await Future.wait([
      _suspendAbRepeatForSource(),
      _settleTemporaryPlaybackSpeed(),
    ]);
    if (!isCurrent()) return;
    try {
      final identity = '${video.bvid}:${part.cid}';
      final service = _playbackService;
      final override = _localSourceOverride(video, part, useLocal: useLocal);
      final preferCache =
          !video.isCourse &&
          ((video.fromOfflineCache && video.cid == part.cid) ||
              _playbackPreferences.preferOfflineCache);
      final resolver = PlaybackSourceResolver(_offlineVideoService);
      Future<OfflineVideoDownload?> readLocal({bool requireLocal = false}) =>
          resolver.resolve(
            video.bvid,
            part.cid,
            preferLocal: true,
            requireLocal: requireLocal,
          );
      final OfflineVideoDownload? local = override == true
          ? await readLocal(requireLocal: true)
          : override == null &&
                preferCache &&
                service is LocalFilePlaybackService
          ? await readLocal()
          : null;
      if (!isCurrent()) return;
      if (_sourceChoicePart != identity) _sourceChoiceLocal = null;
      _sourceChoicePart = identity;
      if (useLocal != null) _sourceChoiceLocal = useLocal;
      if (widget.forceOffline && widget.video.isCourse) {
        _availableQualities = const [];
      }

      final defaultQualityPending = _defaultQualityPending;
      void watchDefaultAudio({required bool local}) {
        if (_audioOnlyAutoApplied || !_playbackPreferences.defaultAudioOnly) {
          return;
        }
        final source = (bvid: video.bvid, cid: part.cid, local: local);
        var sawLoading = false;
        _observeDefaultAudioSource = (snapshot) {
          if (!isCurrent()) return;
          // The shared Android channel can replay the previous route's ready
          // snapshot. Only a loading -> ready transition for our open counts.
          if (service is NativePlaybackService) {
            if (!service.ownsPlatformChannel ||
                snapshot.sourceIdentity != source) {
              return;
            }
            if (snapshot.phase == PlaybackPhase.loading) sawLoading = true;
            if (!sawLoading) return;
          }
          if (snapshot.phase != PlaybackPhase.ready ||
              snapshot.isRestoringPosition) {
            return;
          }
          _observeDefaultAudioSource = null;
          _audioOnlyAutoApplied = true;
          unawaited(_maybeAutoEnableAudioOnly());
        };
      }

      Future<void> open(OfflineVideoDownload? file) async {
        _playingOffline = file != null;
        _offlineQuality = file?.qualityId;
        if (file != null) {
          _invalidateOnlineMetadata();
          _setOnlineVideoTags(false);
          _clearDanmakuForPart();
          _cancelAutomaticSubtitlesForLocalSource();
          setState(() {
            _resetOnlineInteractionState();
            _interactivePromptVisible = false;
          });
          _clearPlayerEnhancements();
          _defaultQualityPending = false;
          watchDefaultAudio(local: true);
          await _openManagedLocalMedia(
            service,
            file,
            video,
            part,
            initialPosition,
          );
        } else {
          final network = await _loadNetworkStatusSafely();
          if (!isCurrent()) return;
          final preferences = _playbackPreferences;
          final networkQuality = _preferredQualityForNetwork(
            preferences,
            network,
          );
          _networkType = network.type;
          if (useNetworkDefault) _preferredOpeningQuality = networkQuality;
          _defaultQualityPending = defaultQualityPending;
          watchDefaultAudio(local: false);
          await service.openVideo(
            video,
            part: part,
            quality: useNetworkDefault
                ? networkQuality
                : quality > 0
                ? quality
                : _preferredOpeningQuality,
            initialPosition: initialPosition,
            codecPreference: preferences.codecPreference,
            preferDataSaving:
                network.prefersDataSaving ||
                preferences.codecPreference ==
                    PlaybackCodecPreference.dataSaver,
          );
          if (isCurrent() &&
              !_playingOffline &&
              _matchesVideoPart(video, part.cid)) {
            _readyOnlineOverlaySource = (generation, navigation);
            _setOnlineVideoTags(true);
            final metadataPart = (video.bvid, video.aid, part.cid);
            if (_onlineMetadataPart != metadataPart) {
              _onlineMetadataPart = metadataPart;
              _startVideoInteractionStateLoad();
              unawaited(_loadPlayerEnhancements());
            }
            _ensureDanmakuSegmentsForPosition(_playbackSnapshot.position);
            _maybeAutoEnableSubtitles();
          }
        }
      }

      final canFallback =
          override == null &&
          !video.isCourse &&
          service is LocalFilePlaybackService &&
          allowStartupFallback &&
          (local != null || !preferCache);
      Future<bool> fallback() async {
        if (!isCurrent() || stopRevision != _playbackStopRevision) return false;
        final OfflineVideoDownload? alternate = local == null
            ? await readLocal()
            : null;
        if (!isCurrent() ||
            stopRevision != _playbackStopRevision ||
            (local == null && alternate == null)) {
          return false;
        }
        await open(alternate);
        return true;
      }

      Future<bool>? fallbackRequest;
      Future<bool> fallbackOnce() => fallbackRequest ??= fallback();
      // Android only acknowledges the request. A decode/network failure comes
      // later in the state stream. Observe the matching source, not old states
      // from a media item that is being replaced.
      if (canFallback && service is NativePlaybackService) {
        final source = (bvid: video.bvid, cid: part.cid, local: local != null);
        var loading = false;
        _observeSourceStartup = (snapshot) {
          if (!isCurrent() || stopRevision != _playbackStopRevision) {
            _observeSourceStartup = null;
            return;
          }
          if (snapshot.sourceIdentity != source) return;
          if (snapshot.phase == PlaybackPhase.loading) {
            loading = true;
          } else if (loading && snapshot.phase == PlaybackPhase.ready) {
            _observeSourceStartup = null;
          } else if (loading && snapshot.phase == PlaybackPhase.error) {
            _observeSourceStartup = null;
            unawaited(
              fallbackOnce().then<void>(
                (_) {},
                onError: (Object error) {
                  if (isCurrent()) _showPlaybackError('无法打开视频，请检查网络或缓存文件。');
                },
              ),
            );
          }
        };
      }
      try {
        await open(local);
      } catch (_) {
        if (!isCurrent()) return;
        _observeSourceStartup = null;
        if (!canFallback || !await fallbackOnce()) rethrow;
      }
    } finally {
      if (generation == _sourceGeneration) _resumeAbRepeatAfterSource();
    }
  }

  /// Uses only validated library paths and preserves exact identity and position.
  Future<void> _openManagedLocalMedia(
    PlaybackService service,
    OfflineVideoDownload file,
    VideoPreview video,
    VideoPart part,
    Duration? initialPosition,
  ) async {
    if (service is! LocalFilePlaybackService) {
      throw const OfflineVideoException('当前平台不支持本地播放。');
    }
    final audioPath = file.audioFilePath;
    if (audioPath != null) {
      if (service is! LocalTrackPlaybackService) {
        throw const OfflineVideoException('当前平台不支持分离音视频缓存。');
      }
      await (service as LocalTrackPlaybackService).openLocalTracks(
        videoFilePath: file.filePath,
        audioFilePath: audioPath,
        title: file.title,
        initialPosition: initialPosition,
        video: video,
        part: part,
      );
    } else {
      await (service as LocalFilePlaybackService).openLocalFile(
        filePath: file.filePath,
        title: file.title,
        initialPosition: initialPosition,
        video: video,
        part: part,
      );
    }
  }

  /// 由页面状态提供循环播放开关。
  bool get _playbackLoopEnabled;

  /// 由页面状态更新循环播放开关。
  set _playbackLoopEnabled(bool value);

  /// 由页面状态提供“播放 N 次后暂停”的总次数。
  int? get _pauseAfterPlayCount;

  /// 由页面状态清除“播放 N 次后暂停”的设置。
  set _pauseAfterPlayCount(int? value);

  /// 由页面状态记录当前会话已经完整播放的次数。
  int get _completedPlayCount;

  /// 由页面状态更新已经完整播放的次数。
  set _completedPlayCount(int value);

  /// 由页面状态防止同一个 ended 边沿发起多个循环重启。
  bool get _loopRestartInFlight;

  /// 由页面状态更新循环重启保护标记。
  set _loopRestartInFlight(bool value);

  /// 由播放器状态类提供当前平台的播放服务。
  PlaybackService get _playbackService;

  /// 由播放器状态类提供本机观看记录，供后端续播记录缺失时安全兜底。
  WatchHistoryService get _watchHistoryService;

  /// 由播放器状态类提供设备网络和电量服务。
  DeviceStatusService get _deviceStatusService;

  /// 由播放器状态类提供播放偏好持久化服务。
  PlaybackPreferencesService get _playbackPreferencesService;

  /// 由播放器状态类提供脱敏问题诊断服务。
  ProblemDiagnosticsService get _problemDiagnosticsService;

  /// 由播放器状态类提供当前正在展示的视频资料。
  VideoPreview get _activeVideo;

  /// 读取当前正在播放的分 P。
  VideoPart get _currentPart;

  /// 读取播放器已加载的个性化偏好。
  PlaybackPreferences get _playbackPreferences;

  /// 更新播放器已加载的个性化偏好。
  set _playbackPreferences(PlaybackPreferences value);

  /// 说明用户当前是否正在拖动底部进度条。
  bool get _isDraggingProgress;

  /// 说明用户当前是否正在横滑预览进度。
  bool get _horizontalScrubbing;

  /// 更新播放器当前显示的进度比例。
  set _progress(double value);

  /// 更新播放器当前显示的倍速。
  set _playbackSpeed(double value);

  /// 读取播放器控制层是否可见。
  bool get _showControls;

  /// 更新播放器控制层可见状态。
  set _showControls(bool value);

  /// 说明控制层是否已有自动隐藏计时器。
  bool get _controlsAutoHideScheduled;

  /// 提供当前分 P 对应的学习清单记录。
  LearningListEntry? get _learningListEntry;

  /// 提供当前视频的章节和互动增强控制器。
  PlayerEnhancementController get _playerEnhancementController;

  /// 说明用户当前是否启用了弹幕。
  bool get _danmakuEnabled;

  /// 把恢复分 P、系统亮度音量、网络和默认清晰度写入页面共享状态。
  void _applyInitialPlaybackConfiguration({
    required VideoPart part,
    required SystemPlaybackLevels levels,
    required DeviceNetworkType networkType,
    required int preferredQuality,
  });

  /// 重新读取当前视频在学习清单中的状态。
  Future<void> _loadCurrentLearningListEntry();

  /// 加载当前分 P 的章节和互动增强信息。
  Future<void> _loadPlayerEnhancements();

  /// 请求播放器切换到指定清晰度。
  Future<void> _changeQuality(int quality);

  /// 从指定时间重新开始弹幕呈现。
  void _restartDanmakuPresentationFrom(Duration position);

  /// 按最新快照同步弹幕动画时钟。
  void _syncDanmakuAnimation(PlaybackSnapshot snapshot);

  /// 显示高画质可能受大会员权限限制的提示。
  void _showMembershipQualityNotice();

  /// 首次就绪时创建或更新观看记录。
  void _recordWatchHistoryWhenReady(PlaybackSnapshot snapshot);

  /// 在播放过程中按间隔保存观看进度。
  void _recordWatchHistoryProgressWhenNeeded(PlaybackSnapshot snapshot);

  /// 在播放过程中按间隔保存学习清单进度。
  void _recordLearningListProgressWhenNeeded(PlaybackSnapshot snapshot);

  /// 立即补存当前观看记录进度；完播时可显式写零，避免下次跳到结尾。
  void _flushCurrentWatchHistoryProgress({Duration? positionOverride});

  /// 立即补存当前学习清单进度。
  void _flushCurrentLearningListProgress();

  /// 根据最新快照安排互动剧情提示。
  void _scheduleInteractiveChoicePrompt(PlaybackSnapshot snapshot);

  /// 确保当前时间附近的弹幕片段已经开始加载。
  void _ensureDanmakuSegmentsForPosition(Duration position);

  /// 停止控制层自动隐藏计时器。
  void _stopControlsAutoHideTimer();

  /// 重新启动控制层自动隐藏计时器。
  void _restartControlsAutoHideTimer();

  /// 把真实播放状态同步给专注计时器，并显式标记是否刚进入完播状态。
  void _syncFocusPlaybackState(
    PlaybackSnapshot snapshot, {
    bool playbackJustEnded = false,
  });

  /// 请求播放器跳转到指定真实位置。
  Future<void> _seekNativeTo(Duration position);

  /// 使用页面统一的短消息提示初始化位置结果。
  void _showTransientSnackBar(String message);

  /// 把总秒数格式化为播放器使用的时间文字。
  String _formatSeconds(int totalSeconds);

  /// 监听播放状态流，并把外部位置交给统一续播计划后启动当前视频会话。
  void _startPlayerPlaybackSession(Duration? initialPosition) {
    _playbackSubscription = _playbackService.states.listen(
      _applyPlaybackSnapshot,
    );
    unawaited(_initializePlaybackSession(initialPosition));
  }

  /// 取消播放状态订阅和续播计时器，供页面销毁流程统一调用。
  void _disposePlayerPlaybackSession() {
    _observeDefaultAudioSource = null;
    _observeSourceStartup = null;
    _isRetrying = false;
    _resumeNoticeTimer?.cancel();
    unawaited(_playbackSubscription?.cancel() ?? Future<void>.value());
  }

  final _subtitleStyleOverrides = <SubtitleAppearanceSetting, double>{};
  final _savedSubtitleStyles = <SubtitleAppearanceSetting, double>{};

  /// 由来源列表协调器推进普通完播事件。
  Future<void> _advancePlaylistOnCompletion();

  /// 暂停或其他导航使在途的自动下一项失效。
  void _cancelPlaylistAdvance();
  int _playbackStopRevision = 0;

  /// 明确的暂停或定时停止同时撤销跨视频、分 P 的在途自动打开。
  void _stopPendingPlaybackNavigation() {
    _playbackStopRevision++;
    _cancelPlaylistAdvance();
  }

  /// 读取本机偏好，迟到的初始加载不能覆盖用户刚调整的字幕外观。
  Future<PlaybackPreferences> _loadPlaybackPreferences() async {
    try {
      final PlaybackPreferences preferences = await _playbackPreferencesService
          .load();
      if (mounted) {
        for (final control in SubtitleAppearanceSetting.values) {
          _savedSubtitleStyles.putIfAbsent(
            control,
            () => control.read(preferences),
          );
        }
        var current = preferences;
        for (final entry in _subtitleStyleOverrides.entries) {
          current = entry.key.apply(current, entry.value);
        }
        setState(() {
          _playbackLoopEnabled = preferences.mode == PlaybackMode.single;
          _playbackPreferences = current;
        });
      }
      return preferences;
    } catch (_) {
      // 本地配置损坏不影响视频播放，默认配置已经是可用的安全回退。
      return _playbackPreferences;
    }
  }

  /// 在线开播时读取传输类型、计量状态与系统省流开关。
  Future<DeviceNetworkStatus> _loadNetworkStatusSafely() async {
    const unknown = DeviceNetworkStatus(type: DeviceNetworkType.other);
    if (widget.playbackService != null && widget.deviceStatusService == null) {
      return unknown;
    }
    try {
      return await _deviceStatusService.loadNetworkStatus();
    } catch (_) {
      return unknown;
    }
  }

  /// 提供控制栏所需的网络类型，沿用在线播放的设备状态读取。
  Future<DeviceNetworkType> _loadNetworkTypeSafely() async =>
      (await _loadNetworkStatusSafely()).type;

  /// 根据 Wi-Fi、有线或移动网络返回本次打开视频应请求的默认清晰度。
  int _preferredQualityForNetwork(
    PlaybackPreferences preferences,
    DeviceNetworkStatus network,
  ) {
    return switch (network.type) {
      DeviceNetworkType.wifi ||
      DeviceNetworkType.ethernet => preferences.wifiDefaultQuality.id,
      DeviceNetworkType.other
          when !_appPlatform.isMobile && !network.isKnownMetered =>
        preferences.wifiDefaultQuality.id,
      DeviceNetworkType.mobile ||
      DeviceNetworkType.offline ||
      DeviceNetworkType.other => preferences.mobileDefaultQuality.id,
    };
  }

  /// 初始化当前平台播放表面，并按恢复分 P、网络偏好和初始位置打开视频。
  Future<void> _initializePlaybackSession(Duration? requestedPosition) async {
    final generation = _sourceGeneration;
    try {
      final PlaybackPreferences preferences = await _loadPlaybackPreferences();
      final int preferredQuality = _preferredQualityForNetwork(
        preferences,
        const DeviceNetworkStatus(type: DeviceNetworkType.other),
      );
      final SavedPlaybackState? savedState = await _playbackService
          .loadSavedPlaybackState(_activeVideo.bvid);
      final WatchHistoryEntry? historyEntry = requestedPosition == null
          ? await _loadWatchHistoryResumeEntry(_activeVideo.bvid)
          : null;
      final SystemPlaybackLevels levels = await _playbackService
          .getSystemPlaybackLevels();
      final PlaybackResumePlan resumePlan = PlaybackResumePlan.resolve(
        video: _activeVideo,
        requestedPartCid: widget.initialPartCid,
        requestedPosition: requestedPosition,
        savedState: savedState,
        historyEntry: historyEntry,
      );
      if (!mounted ||
          _externalNavigationSuspended ||
          generation != _sourceGeneration) {
        return;
      }
      _openingResumePlan = resumePlan;
      _applyInitialPlaybackConfiguration(
        part: resumePlan.part,
        levels: levels,
        networkType: DeviceNetworkType.other,
        preferredQuality: preferredQuality,
      );
      _refreshOfflinePartState();
      unawaited(_loadCurrentLearningListEntry());
      if (resumePlan.shouldShowPartNotice && _activeVideo.parts.length > 1) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _showPartRestoreSnackBar(resumePlan.part.pageNumber);
        });
      }
      final int? textureId = await _playbackService.initialize();
      if (!mounted ||
          _externalNavigationSuspended ||
          generation != _sourceGeneration) {
        return;
      }
      setState(() => _textureId = textureId);
      await _openPlaybackSource(
        _activeVideo,
        part: _currentPart,
        quality: preferredQuality,
        useNetworkDefault: true,
        initialPosition:
            widget.initialPartCid != null &&
                resumePlan.positionSource == PlaybackResumePositionSource.none
            ? null
            : resumePlan.position,
      );
    } on PlatformException catch (error) {
      _showPlaybackError('无法启动播放器：${error.message ?? error.code}');
    } on ArgumentError catch (error) {
      _showPlaybackError(error.message?.toString() ?? 'BV 号无效。');
    } catch (error) {
      _showPlaybackError('无法初始化播放器：$error');
    }
  }

  /// 读取当前视频的观看记录；读取失败或没有匹配 BV 时返回空值，不阻止播放器启动。
  Future<WatchHistoryEntry?> _loadWatchHistoryResumeEntry(String bvid) async {
    try {
      final String targetBvid = bvid.trim().toUpperCase();
      final List<WatchHistoryEntry> entries = await _watchHistoryService
          .loadHistory();
      for (final WatchHistoryEntry entry in entries) {
        if (entry.bvid.trim().toUpperCase() == targetBvid &&
            entry.lastPosition > Duration.zero) {
          return entry;
        }
      }
    } catch (_) {
      // 观看记录只是播放器自身进度缺失时的兜底，读取异常不能阻止正常从头播放。
    }
    return null;
  }

  /// 将上次分 P 提示加入播放器内队列，避免系统消息遮住底栏。
  void _showPartRestoreSnackBar(int pageNumber) {
    _showTransientSnackBar('已跳转到上次分P：P$pageNumber');
  }

  /// 进入播放页后按用户设置在首次就绪时静默切换听视频，失败不打断正常播放。
  Future<void> _maybeAutoEnableAudioOnly() async {
    final service = _playbackService;
    if (service is! ListeningPlaybackService ||
        !_playbackPreferences.defaultAudioOnly ||
        _playbackSnapshot.audioOnly) {
      return;
    }
    final snapshot = _playbackSnapshot;
    _autoAudioOnlySource = snapshot.sourceIdentity;
    _autoAudioOnlyPosition = snapshot.position;
    _autoAudioOnlyResume = snapshot.isPlaying || snapshot.playRequested == true;
    try {
      await (service as ListeningPlaybackService).setAudioOnly(true);
    } on Exception catch (_) {
      // Native platform errors and desktop source failures are both optional-mode failures.
      _autoAudioOnlySource = null;
    } on StateError catch (_) {
      // 桌面端音源尚未就绪或缺少独立音轨时保持视频播放。
      _autoAudioOnlySource = null;
    }
  }

  /// 观察自动听视频切换的异步结果，Android 失败时恢复视频画面与进度。
  void _observeAutoAudioOnlyResult(PlaybackSnapshot snapshot) {
    final source = _autoAudioOnlySource;
    if (source == null || snapshot.sourceIdentity != source) return;
    if (_autoAudioOnlyRestoring) {
      if (snapshot.phase == PlaybackPhase.ready) {
        _autoAudioOnlySource = null;
        _autoAudioOnlyRestoring = false;
        unawaited(_restoreAutoAudioOnlyPlaybackIntent());
      } else if (snapshot.phase == PlaybackPhase.error) {
        _autoAudioOnlySource = null;
        _autoAudioOnlyRestoring = false;
      }
      return;
    }
    if (snapshot.phase == PlaybackPhase.ready) {
      _autoAudioOnlySource = null;
    } else if (snapshot.phase == PlaybackPhase.error) {
      _autoAudioOnlyRestoring = true;
      unawaited(_restoreVideoAfterAutoAudioOnlyFailure());
    }
  }

  /// 把自动听视频切换失败恢复回视频，并保留切换前的位置与播放意图。
  Future<void> _restoreVideoAfterAutoAudioOnlyFailure() async {
    final service = _playbackService;
    if (service is! ListeningPlaybackService || !mounted) {
      _autoAudioOnlySource = null;
      _autoAudioOnlyRestoring = false;
      return;
    }
    try {
      await (service as ListeningPlaybackService).setAudioOnly(false);
    } catch (_) {
      _autoAudioOnlySource = null;
      _autoAudioOnlyRestoring = false;
    }
  }

  /// 恢复自动切换前的位置与播放意图；失败时保留当前状态，不覆盖后端错误提示。
  Future<void> _restoreAutoAudioOnlyPlaybackIntent() async {
    try {
      if (_autoAudioOnlyPosition > Duration.zero) {
        await _playbackService.seekTo(_autoAudioOnlyPosition);
      }
      if (_autoAudioOnlyResume) {
        await _playbackService.play();
      } else {
        await _playbackService.pause();
      }
    } catch (_) {
      // 恢复失败时保持当前状态。
    }
  }

  /// 把播放后端推送的快照写入页面，并协调恢复、记录、弹幕、专注和完播状态。
  void _applyPlaybackSnapshot(PlaybackSnapshot snapshot) {
    if (!mounted) {
      return;
    }
    _observeSourceStartup?.call(snapshot);
    _observeAutoAudioOnlyResult(snapshot);
    if (_externalNavigationSuspended && snapshot.isPlaying) {
      final service = _playbackService;
      if (service is! NativePlaybackService || service.ownsPlatformChannel) {
        unawaited(service.pause());
      }
      snapshot = snapshot.copyWith(isPlaying: false);
    }
    if (_playingOffline && _offlineQuality != null) {
      snapshot = snapshot.copyWith(currentQuality: _offlineQuality);
    }
    final PlaybackSnapshot previousSnapshot = _playbackSnapshot;
    if (snapshot.phase == PlaybackPhase.error ||
        snapshot.isRestoringPosition ||
        snapshot.isInPictureInPicture) {
      _clearPlayerPointerForTransition();
    }
    final sleepExpired =
        previousSnapshot.sleepTimerRemaining > Duration.zero &&
        snapshot.sleepTimerRemaining == Duration.zero &&
        !snapshot.isPlaying;
    if (sleepExpired) {
      _stopPendingPlaybackNavigation();
    }
    final bool abRepeatConsumesEnd = _observeAbRepeatSnapshot(
      previousSnapshot,
      snapshot,
      positionEvent: true,
    );
    if (_shouldAnimatePlaybackAction(previousSnapshot, snapshot)) {
      _showPlaybackActionFeedback(snapshot.isPlaying);
    }
    final bool shouldRestartDanmakuPresentation =
        _shouldRestartDanmakuPresentation(previousSnapshot, snapshot);
    final bool justEnded =
        !abRepeatConsumesEnd &&
        previousSnapshot.phase != PlaybackPhase.ended &&
        snapshot.phase == PlaybackPhase.ended;
    final bool leftEnded =
        previousSnapshot.phase == PlaybackPhase.ended &&
        snapshot.phase != PlaybackPhase.ended;
    final bool isNewPlaybackError =
        snapshot.phase == PlaybackPhase.error &&
        (previousSnapshot.phase != PlaybackPhase.error ||
            previousSnapshot.message != snapshot.message);
    final PlaybackResumePlan? resumePlan = _openingResumePlan;
    final bool shouldShowResumeNotice =
        snapshot.phase == PlaybackPhase.ready &&
        resumePlan != null &&
        resumePlan.part.cid == _currentPart.cid &&
        resumePlan.shouldShowPositionNotice &&
        _shownRestoredCid != _currentPart.cid;
    final int? pendingQuality = _pendingQualitySelection;
    final bool sawQualityLoading =
        pendingQuality != null &&
        (_qualitySelectionSawLoading ||
            snapshot.phase == PlaybackPhase.loading);
    final bool qualitySelectionFinished =
        pendingQuality != null &&
        sawQualityLoading &&
        (snapshot.phase == PlaybackPhase.ready ||
            snapshot.phase == PlaybackPhase.error);
    final bool qualitySelectionFailed =
        qualitySelectionFinished &&
        (snapshot.phase == PlaybackPhase.error ||
            snapshot.currentQuality != pendingQuality);
    final bool shouldResolveDefaultQuality =
        _defaultQualityPending &&
        snapshot.phase == PlaybackPhase.ready &&
        snapshot.availableQualities.isNotEmpty;
    final int? defaultFallbackQuality = shouldResolveDefaultQuality
        ? selectPlaybackQualityAtOrBelow(
            preferredQuality: _preferredOpeningQuality,
            actualQuality: snapshot.currentQuality,
            availableQualities: snapshot.availableQualities.map(
              (PlaybackQuality quality) => quality.id,
            ),
          )
        : null;
    if (shouldResolveDefaultQuality) {
      _defaultQualityPending = false;
    }
    final bool leftPictureInPicture =
        _playbackSnapshot.isInPictureInPicture &&
        !snapshot.isInPictureInPicture;
    final bool justPaused =
        !snapshot.isPlaying &&
        snapshot.phase == PlaybackPhase.ready &&
        !snapshot.isRestoringPosition &&
        snapshot.playRequested != true &&
        (previousSnapshot.isPlaying || previousSnapshot.playRequested == true);
    // Surface the toolbar for real desktop pauses (including sleep timer or
    // external transport), not for buffering or a touch gesture that hid it.
    final bool pausedOnDesktop =
        justPaused &&
        _appPlatform.isDesktop &&
        _hiddenGesturePauseSource != _sourceGeneration &&
        !_externalNavigationSuspended;
    if (justPaused ||
        snapshot.phase == PlaybackPhase.error ||
        snapshot.phase == PlaybackPhase.ended ||
        snapshot.isInPictureInPicture) {
      _hiddenGesturePauseSource = null;
      if (_appPlatform.isDesktop) _cancelDesktopRightShortcut();
    }
    final LearningListEntry? currentLearningEntry = _learningListEntry;
    final bool completedLearningEntry =
        justEnded &&
        currentLearningEntry != null &&
        currentLearningEntry.matchesPart(_activeVideo.bvid, _currentPart.cid) &&
        currentLearningEntry.status != LearningListStatus.completed;
    final bool interactiveCompletion =
        justEnded && _playerEnhancementController.handlesPlaybackCompletion;
    bool shouldRestartLoop = false;
    bool shouldPauseAfterPlayCount = false;
    if (justEnded && !interactiveCompletion) {
      _completedPlayCount += 1;
      final int? targetPlayCount = _pauseAfterPlayCount;
      shouldPauseAfterPlayCount =
          targetPlayCount != null && _completedPlayCount >= targetPlayCount;
      shouldRestartLoop =
          !shouldPauseAfterPlayCount &&
          !sleepExpired &&
          snapshot.playRequested != false &&
          (_playbackLoopEnabled || targetPlayCount != null);
      if (shouldPauseAfterPlayCount) {
        _pauseAfterPlayCount = null;
        _playbackLoopEnabled = false;
      }
    }
    setState(() {
      _playbackSnapshot = snapshot;
      _isRetrying = false;
      if (!_isDraggingProgress &&
          !_horizontalScrubbing &&
          snapshot.duration > Duration.zero) {
        _progress =
            (snapshot.position.inMilliseconds /
                    snapshot.duration.inMilliseconds)
                .clamp(0, 1)
                .toDouble();
      }
      _playbackSpeed = snapshot.speed;
      _currentQuality = snapshot.currentQuality;
      if (!_playingOffline && snapshot.availableQualities.isNotEmpty) {
        _availableQualities = snapshot.availableQualities;
      }
      if (qualitySelectionFinished) {
        _pendingQualitySelection = null;
        _qualitySelectionSawLoading = false;
      } else if (pendingQuality != null) {
        _qualitySelectionSawLoading = sawQualityLoading;
      }
      if (snapshot.isInPictureInPicture) {
        _showControls = false;
      } else if (leftPictureInPicture ||
          (pausedOnDesktop && !_controlsLocked)) {
        _showControls = true;
      }
      if (leftEnded) {
        _interactivePromptVisible = false;
        _completionPromptVisible = false;
        _completionLearningFinished = false;
      }
      if (justEnded) {
        // 互动视频优先显示剧情选择；普通视频仅在当前分 P 已加入学习清单时显示完成操作。
        _interactivePromptVisible = interactiveCompletion;
        _completionPromptVisible =
            !_interactivePromptVisible &&
            !shouldRestartLoop &&
            completedLearningEntry;
        _completionLearningFinished = false;
        _showControls = true;
      }
    });
    if (shouldRestartDanmakuPresentation) {
      _restartDanmakuPresentationFrom(snapshot.position);
    }
    _syncDanmakuAnimation(snapshot);
    if (isNewPlaybackError) {
      _recordPlaybackDiagnostic(snapshot, previousSnapshot.phase);
    }
    if (qualitySelectionFailed) {
      _showMembershipQualityNotice();
    }
    if (defaultFallbackQuality != null &&
        defaultFallbackQuality != snapshot.currentQuality) {
      unawaited(_changeQuality(defaultFallbackQuality));
    }
    if (shouldShowResumeNotice) {
      _shownRestoredCid = _currentPart.cid;
      if (resumePlan.positionSource == PlaybackResumePositionSource.requested) {
        _showRequestedInitialPositionNotice(resumePlan.position);
      } else {
        _showResumeNotice(resumePlan.position);
      }
    }
    _observeDefaultAudioSource?.call(snapshot);
    _recordWatchHistoryWhenReady(snapshot);
    _recordWatchHistoryProgressWhenNeeded(snapshot);
    _recordLearningListProgressWhenNeeded(snapshot);
    if (justEnded) {
      _flushCurrentWatchHistoryProgress(positionOverride: Duration.zero);
      _flushCurrentLearningListProgress();
      if (shouldPauseAfterPlayCount) {
        unawaited(_playbackService.pause());
        _showTransientSnackBar('已播放 $_completedPlayCount 次，视频已暂停');
      } else if (shouldRestartLoop) {
        unawaited(_restartPlaybackLoop());
      } else if (!interactiveCompletion &&
          !sleepExpired &&
          !_externalNavigationSuspended &&
          snapshot.playRequested != false) {
        unawaited(_advancePlaylistOnCompletion());
      }
    }
    _scheduleInteractiveChoicePrompt(snapshot);
    if (_danmakuEnabled &&
        !snapshot.audioOnly &&
        snapshot.phase == PlaybackPhase.ready) {
      _ensureDanmakuSegmentsForPosition(snapshot.position);
    }
    if (!snapshot.isPlaying || snapshot.isInPictureInPicture) {
      _stopControlsAutoHideTimer();
    } else if (_showControls && !_controlsAutoHideScheduled) {
      _restartControlsAutoHideTimer();
    }
    _syncFocusPlaybackState(snapshot, playbackJustEnded: justEnded);
  }

  /// 从零开始下一轮播放，并用保护标记避免同一完播状态重复执行。
  Future<void> _restartPlaybackLoop() async {
    if (_loopRestartInFlight || !mounted) {
      return;
    }
    _loopRestartInFlight = true;
    try {
      await _seekNativeTo(Duration.zero);
      await _playbackService.play();
    } on Object {
      _playbackLoopEnabled = false;
      _showTransientSnackBar('循环播放启动失败，已自动关闭');
    } finally {
      _loopRestartInFlight = false;
    }
  }

  /// 识别原生恢复、快进或回退造成的非连续位置，普通心跳和倍速播放不会误触发重置。
  bool _shouldRestartDanmakuPresentation(
    PlaybackSnapshot previous,
    PlaybackSnapshot current,
  ) {
    if (!_danmakuEnabled || current.phase != PlaybackPhase.ready) {
      return false;
    }
    final Duration delta = current.position - previous.position;
    if (delta < const Duration(milliseconds: -250)) {
      return true;
    }
    if (previous.phase != PlaybackPhase.ready &&
        delta > const Duration(seconds: 1)) {
      return true;
    }
    return delta > const Duration(seconds: 3);
  }

  /// 把新的播放失败写入脱敏问题诊断，不记录视频标识、地址、Cookie 或响应正文。
  void _recordPlaybackDiagnostic(
    PlaybackSnapshot snapshot,
    PlaybackPhase previousPhase,
  ) {
    final String playerState = switch (previousPhase) {
      PlaybackPhase.loading => 'preparing',
      PlaybackPhase.ready => 'playing',
      PlaybackPhase.ended => 'ended',
      PlaybackPhase.error => 'error',
      PlaybackPhase.idle => 'idle',
    };
    unawaited(
      _problemDiagnosticsService.recordPlaybackFailure(
        message: snapshot.message ?? '无法获取视频播放地址。',
        playerState: playerState,
        multiPart: _activeVideo.parts.length > 1,
      ),
    );
  }

  /// 在播放器首次就绪后显示外部入口已经由底层直接定位完成的准确来源文案。
  void _showRequestedInitialPositionNotice(Duration position) {
    final String sourceLabel = switch (widget.initialPositionSource) {
      PlayerInitialPositionSource.note => '笔记位置',
      PlayerInitialPositionSource.focus => '专注位置',
      PlayerInitialPositionSource.learning => '学习清单位置',
      PlayerInitialPositionSource.externalLink => '外部链接位置',
    };
    if (mounted) {
      _showTransientSnackBar(
        '已跳转到$sourceLabel：${formatVideoNotePosition(position)}',
      );
    }
  }

  /// 显示三秒续播提示，控制栏出现时提示会在布局中自动上移。
  void _showResumeNotice(Duration position) {
    _resumeNoticeTimer?.cancel();
    setState(() {
      _resumeNotice = '已跳转到上次进度：${_formatSeconds(position.inSeconds)}';
    });
    _resumeNoticeTimer = Timer(_sessionTransientHintDuration, () {
      if (mounted) {
        setState(() => _resumeNotice = null);
      }
    });
  }

  /// 显示可理解的播放错误并停止控制层自动收起计时器。
  void _showPlaybackError(String message) {
    if (!mounted) {
      return;
    }
    _clearPlayerPointerForTransition();
    setState(() {
      _playbackSnapshot = _playbackSnapshot.copyWith(
        phase: PlaybackPhase.error,
        isPlaying: false,
        message: message,
      );
      _showControls = true;
    });
    _stopControlsAutoHideTimer();
  }

  /// 用户主动降为本次视频游客模式；重试和重新打开仍默认使用账号会话。
  Future<void> _continuePlaybackAsGuest() async {
    final service = _playbackService;
    if (_isRetrying ||
        !mounted ||
        service is! GuestPlaybackService ||
        !_playbackSnapshot.canContinueAsGuest) {
      return;
    }
    setState(() => _isRetrying = true);
    try {
      await (service as GuestPlaybackService).continueAsGuest();
    } catch (_) {
      if (mounted) _showPlaybackError('暂时无法以游客播放，请重试。');
    } finally {
      if (mounted) setState(() => _isRetrying = false);
    }
  }

  /// 重试当前播放源，成功后由统一打开路径恢复待加载的剧情分支。
  Future<void> _retryPlayback() async {
    if (_isRetrying || !mounted) {
      return;
    }
    setState(() => _isRetrying = true);
    try {
      final PlaybackResumePlan retryPlan =
          _playbackSnapshot.position > Duration.zero
          ? PlaybackResumePlan.direct(
              part: _currentPart,
              position: _playbackSnapshot.position,
              positionSource: PlaybackResumePositionSource.internalRecovery,
            )
          : _openingResumePlan ?? PlaybackResumePlan.direct(part: _currentPart);
      _openingResumePlan = retryPlan;
      await _openPlaybackSource(
        _activeVideo,
        part: _currentPart,
        quality: _currentQuality,
        initialPosition: retryPlan.position,
      );
    } catch (_) {
      if (mounted) {
        // 重试调用本身失败时保留旧错误，方便用户继续判断并再次尝试。
        setState(() => _isRetrying = false);
      }
    }
  }
}
