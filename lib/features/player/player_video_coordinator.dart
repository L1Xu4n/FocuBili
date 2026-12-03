part of 'player_page.dart';

/// 封装分 P、互动剧情、章节、合集视频和嵌套播放器之间的导航。
mixin _PlayerVideoCoordinator
    on
        State<PlayerPage>,
        _PlayerPlaybackSession,
        _PlayerLearningCoordinator,
        _PlayerFocusCoordinator,
        _PlayerGestureCoordinator,
        _PlayerNotesWorkspace,
        _PlayerNoteFlagsCoordinator,
        _PlayerViewportCoordinator,
        _PlayerOverlayCoordinator,
        _PlayerControlsCoordinator {
  @override
  int _partSwitchGeneration = 0;
  int _navigationStopRevision = 0;

  /// 所有切视频、切分 P 与剧情跳转共用代次，新操作撤销仍在等待的旧操作。
  int _beginVideoNavigation() {
    _navigationStopRevision = _playbackStopRevision;
    _clearPlayerPointerForTransition();
    _cancelHorizontalScrub();
    _cancelTemporaryLongPress();
    _cancelLiveNoteFrame();
    _cancelPlaylistAdvance();
    _clearAbRepeatForNavigation();
    final generation = ++_partSwitchGeneration;
    if (mounted && _interactiveChoiceOpening) {
      setState(() => _interactiveChoiceOpening = false);
    }
    return generation;
  }

  /// 在每个异步边界后同时核对操作代次和原视频，拒绝将旧 CID 写入新 BV。
  bool _isCurrentVideoNavigation(int generation, {String? bvid}) =>
      mounted &&
      generation == _partSwitchGeneration &&
      _navigationStopRevision == _playbackStopRevision &&
      (bvid == null || bvid == _activeVideo.bvid);

  /// 更新当前正在展示的视频资料。
  set _activeVideo(VideoPreview value);

  /// 更新当前正在播放的分 P。
  set _currentPart(VideoPart value);

  /// 在更换稿件时清除互动和本机操作状态。
  void _resetVideoInteractionState();

  /// Reloads local offline membership after changing the current CID.
  @override
  void _refreshOfflinePartState();

  /// 响应独立增强控制器变化，刷新章节界面，并处理已完播或即将到结尾的互动选择。
  void _handlePlayerEnhancementChanged() {
    if (!mounted) {
      return;
    }
    final branch = _pendingInteractiveBranch;
    if (branch != null &&
        _onlineMetadataPart == (branch.bvid, _activeVideo.aid, branch.cid) &&
        _playerEnhancementController.graphVersion == branch.graphVersion &&
        _playerEnhancementController.loadedBranchEdgeId == branch.edgeId) {
      _pendingInteractiveBranch = null;
    }
    final PlaybackSnapshot snapshot = _playbackSnapshot;
    setState(() {
      if (snapshot.phase == PlaybackPhase.ended &&
          !_abRepeatActive &&
          !_interactiveChoiceOpening &&
          _playerEnhancementController.handlesPlaybackCompletion) {
        _interactivePromptVisible = true;
        _completionPromptVisible = false;
        _showControls = true;
      }
    });
    _scheduleInteractiveChoicePrompt(snapshot);
  }

  /// 根据真实总时长安排选项计时器，让结尾前的毫秒提前量不会被半秒状态刷新跳过。
  @override
  void _scheduleInteractiveChoicePrompt(PlaybackSnapshot snapshot) {
    _interactivePromptTimer?.cancel();
    _interactivePromptTimer = null;
    if (_abRepeatActive ||
        !mounted ||
        snapshot.phase != PlaybackPhase.ready ||
        !snapshot.isPlaying ||
        snapshot.isInPictureInPicture ||
        _interactivePromptVisible ||
        _interactiveChoiceOpening) {
      return;
    }
    final Duration? delay = _playerEnhancementController.interactiveChoiceDelay(
      position: snapshot.position,
      duration: snapshot.duration,
    );
    if (delay == null) {
      return;
    }
    if (delay <= Duration.zero) {
      unawaited(_presentInteractiveChoice(snapshot));
      return;
    }
    _interactivePromptTimer = Timer(delay, () {
      _interactivePromptTimer = null;
      unawaited(_presentInteractiveChoice(_playbackSnapshot));
    });
  }

  /// 显示已经到时的互动选项，并按接口要求暂停当前节点而不替用户选择分支。
  Future<void> _presentInteractiveChoice(PlaybackSnapshot snapshot) async {
    if (_abRepeatActive ||
        !mounted ||
        snapshot.phase != PlaybackPhase.ready ||
        !snapshot.isPlaying ||
        _interactivePromptVisible ||
        _interactiveChoiceOpening ||
        !_playerEnhancementController.canPresentInteractiveChoice) {
      return;
    }
    _interactivePromptTimer?.cancel();
    _interactivePromptTimer = null;
    _playerEnhancementController.markInteractiveChoicePresented();
    setState(() {
      _interactivePromptVisible = true;
      _completionPromptVisible = false;
      _showControls = true;
    });
    if (!_playerEnhancementController.interactiveNode!.pauseVideoForChoice ||
        !snapshot.isPlaying) {
      return;
    }
    try {
      await _playbackService.pause();
    } catch (_) {
      if (mounted) {
        _showPlayerNotice('已到达剧情选择点，请选择下一步。');
      }
    }
  }

  /// 优先读取当前 CID 等待中的剧情分支，普通分 P 仍从章节和剧情入口开始。
  @override
  Future<void> _loadPlayerEnhancements() {
    final branch = _pendingInteractiveBranch;
    if (branch != null &&
        branch.bvid == _activeVideo.bvid &&
        branch.cid == _currentPart.cid) {
      return _playerEnhancementController.loadBranch(
        bvid: branch.bvid,
        graphVersion: branch.graphVersion,
        edgeId: branch.edgeId,
      );
    }
    return _playerEnhancementController.load(
      bvid: _activeVideo.bvid,
      cid: _currentPart.cid,
    );
  }

  /// 保存旧分P后打开新分P，由播放后端按目标 CID 恢复该分P自己的进度。
  @override
  Future<void> _changePart(VideoPart part) async {
    final video = _activeVideo;
    if (!video.parts.any((candidate) => candidate.cid == part.cid) &&
        !(video.parts.isEmpty && video.cid == part.cid)) {
      _showPlayerNotice('视频已变化，请重新选择当前视频的分 P。');
      return;
    }
    if (part.cid == _currentPart.cid && _pendingInteractiveBranch == null) {
      if (_partSelectorExpanded) {
        _closePartSelector();
      }
      return;
    }
    final generation = _beginVideoNavigation();
    try {
      await _checkPlaybackPart(video, part);
    } catch (_) {
      if (_isCurrentVideoNavigation(generation, bvid: video.bvid)) {
        _showPlayerNotice('该分 P 没有可用的本地缓存，仍保留当前分 P。');
      }
      return;
    }
    if (!_isCurrentVideoNavigation(generation, bvid: video.bvid)) return;
    await _drainAbRepeatSeek();
    if (!_isCurrentVideoNavigation(generation, bvid: video.bvid)) return;
    await _deactivateFocusPlaybackForCurrentPart();
    if (!_isCurrentVideoNavigation(generation, bvid: video.bvid)) return;
    await _playbackService.pause();
    if (!_isCurrentVideoNavigation(generation, bvid: video.bvid)) return;
    _flushCurrentWatchHistoryProgress();
    _flushCurrentLearningListProgress();
    _clearSubtitlesForPart();
    _clearDanmakuForPart();
    _resetVideoShotPreview();
    setState(() {
      _invalidateOnlineMetadata();
      _resetOnlineInteractionState(keepVideoState: true);
      _pendingInteractiveBranch = null;
      _currentPart = part;
      _progress = 0;
      _showControls = true;
      _resumeNotice = null;
      _partSelectorExpanded = false;
      _resetPlaybackProgressTracking();
      _interactivePromptVisible = false;
    });
    _clearPlayerEnhancements();
    _refreshPlayerNoteIdentity();
    _shownRestoredCid = null;
    _openingResumePlan = PlaybackResumePlan.direct(part: part);
    _refreshOfflinePartState();
    _resumeNoticeTimer?.cancel();
    _resetFocusPlaybackIdentity();
    unawaited(_loadCurrentLearningListEntry());
    try {
      await _openPlaybackSource(video, part: part, quality: _currentQuality);
      if (generation == _partSwitchGeneration &&
          _navigationStopRevision != _playbackStopRevision) {
        await _playbackService.pause();
      }
    } on PlatformException catch (error) {
      if (_isCurrentVideoNavigation(generation, bvid: video.bvid)) {
        _showPlaybackError('无法切换分P：${error.message ?? error.code}');
      }
    } catch (error) {
      if (_isCurrentVideoNavigation(generation, bvid: video.bvid)) {
        _showPlaybackError('无法切换分P：$error');
      }
    }
  }

  /// 打开用户明确选择的互动剧情 CID，并提前读取这个节点的下一批选择。
  Future<void> _playInteractiveChoice(InteractiveVideoChoice choice) async {
    final graphVersion = _playerEnhancementController.graphVersion;
    final choices = _playerEnhancementController.interactiveNode?.choices;
    if (_interactiveChoiceOpening ||
        graphVersion == null ||
        choices?.contains(choice) != true) {
      return;
    }
    final video = _activeVideo;
    final generation = _beginVideoNavigation();
    setState(() {
      _interactiveChoiceOpening = true;
      _interactivePromptVisible = false;
      _completionPromptVisible = false;
    });
    await _drainAbRepeatSeek();
    if (!_isCurrentVideoNavigation(generation, bvid: video.bvid)) return;
    await _deactivateFocusPlaybackForCurrentPart();
    if (!_isCurrentVideoNavigation(generation, bvid: video.bvid)) return;
    _flushCurrentWatchHistoryProgress();
    _flushCurrentLearningListProgress();
    _clearSubtitlesForPart();
    _clearDanmakuForPart();
    _resetVideoShotPreview();
    final VideoPart branchPart = VideoPart(
      pageNumber: _currentPart.pageNumber,
      cid: choice.cid,
      title: choice.label,
      duration: Duration.zero,
    );
    setState(() {
      _invalidateOnlineMetadata();
      _resetOnlineInteractionState(keepVideoState: true);
      _pendingInteractiveBranch = (
        bvid: video.bvid,
        cid: branchPart.cid,
        graphVersion: graphVersion,
        edgeId: choice.edgeId,
      );
      _currentPart = branchPart;
      _progress = 0;
      _showControls = true;
      _resumeNotice = null;
      _resetPlaybackProgressTracking();
    });
    _refreshPlayerNoteIdentity();
    _shownRestoredCid = null;
    _openingResumePlan = PlaybackResumePlan.direct(part: branchPart);
    _refreshOfflinePartState();
    unawaited(_loadCurrentLearningListEntry());
    try {
      await _openPlaybackSource(
        video,
        part: branchPart,
        quality: _currentQuality,
        initialPosition: Duration.zero,
      );
    } on PlatformException catch (error) {
      if (_isCurrentVideoNavigation(generation, bvid: video.bvid)) {
        _showPlaybackError('无法打开互动剧情：${error.message ?? error.code}');
      }
    } catch (error) {
      if (_isCurrentVideoNavigation(generation, bvid: video.bvid)) {
        _showPlaybackError('无法打开互动剧情：$error');
      }
    } finally {
      if (_isCurrentVideoNavigation(generation, bvid: video.bvid)) {
        setState(() => _interactiveChoiceOpening = false);
      }
    }
  }

  /// 跳到章节开始时间，并保持用户原来的播放或暂停状态。
  Future<void> _seekToChapter(Duration position) async {
    try {
      await _seekNativeTo(position);
      if (mounted && _displayDuration > Duration.zero) {
        setState(() {
          _progress =
              (position.inMilliseconds / _displayDuration.inMilliseconds)
                  .clamp(0, 1)
                  .toDouble();
        });
      }
      _showPlayerControls();
    } catch (error) {
      if (mounted) {
        _showPlayerNotice('暂时无法跳转到这个视频分段。');
      }
    }
  }

  /// 打开独立的分段信息面板；竖屏从底部出现，横屏从右侧出现。
  Future<void> _showVideoChapterPanel() async {
    final List<VideoChapter> chapters = _playerEnhancementController.chapters;
    if (chapters.isEmpty) {
      _showPlayerNotice('当前视频没有分段信息。');
      return;
    }
    await showVideoChapterPanel(
      context: context,
      chapters: chapters,
      position: _playbackSnapshot.position,
      chapterProgressVisible:
          _playerEnhancementController.chapterProgressVisible,
      // 分段面板跳转函数把用户选择的开始时间交给原生播放器。
      onSeek: (Duration position) => unawaited(_seekToChapter(position)),
      onToggleChapterProgress:
          _playerEnhancementController.toggleChapterProgress,
    );
  }

  /// 返回当前分P在视频分P列表中的位置。
  int get _currentPartIndex => _activeVideo.parts.indexWhere(
    (VideoPart part) => part.cid == _currentPart.cid,
  );

  /// 切换到当前分P的上一集；已是第一集时保持禁用。
  void _playPreviousPart() {
    unawaited(_moveInPlaylist(forward: false, automatic: false));
  }

  /// 切换到当前分P的下一集；已是最后一集时保持禁用。
  void _playNextPart() {
    unawaited(_moveInPlaylist(forward: true, automatic: false));
  }

  /// 由播放列表协调器处理来源与分页。
  Future<void> _moveInPlaylist({
    required bool forward,
    required bool automatic,
  });

  /// 当下层播放器夺走唯一原生通道时，重新创建纹理并打开当前视频，恢复原页面的播放所有权。
  @override
  Future<void> _restorePlaybackAfterNestedPlayer({
    required bool shouldResume,
  }) async {
    final PlaybackService service = _playbackService;
    if (service is! NativePlaybackService || service.ownsPlatformChannel) {
      return;
    }
    // 初始化会推送空状态，必须先保存原视频位置、清晰度和倍速。
    final position = _playbackSnapshot.position;
    final quality = _currentQuality;
    final speed = _normalPlaybackSpeed;
    try {
      final int? textureId = await service.initialize();
      if (!mounted) {
        return;
      }
      setState(() {
        _textureId = textureId;
        _playbackSnapshot = _playbackSnapshot.copyWith(
          phase: PlaybackPhase.loading,
          isPlaying: false,
          message: '正在恢复原视频…',
        );
      });
      _openingResumePlan = PlaybackResumePlan.direct(
        part: _currentPart,
        position: position,
        positionSource: PlaybackResumePositionSource.internalRecovery,
      );
      await _openPlaybackSource(
        _activeVideo,
        part: _currentPart,
        quality: quality,
        initialPosition: _openingResumePlan!.position,
        allowStartupFallback: shouldResume,
      );
      await service.setPlaybackSpeed(speed);
      if (!shouldResume) {
        await service.pause();
      }
    } catch (error) {
      if (mounted) {
        _showPlaybackError('返回原视频时恢复播放失败：$error');
      }
    }
  }

  /// 暂停当前视频后打开指定作者主页，返回时重建被下层播放器占用的原生会话。
  Future<void> _openOwnerProfile([VideoAuthor? selectedAuthor]) async {
    final VideoPreview video = _activeVideo;
    final VideoAuthor author =
        selectedAuthor ??
        VideoAuthor(
          mid: video.ownerMid,
          name: video.ownerName,
          avatarUrl: video.ownerAvatarUrl,
        );
    if (author.mid <= 0) {
      _showPlayerNotice('暂时没有这个 UP 主的主页编号');
      return;
    }
    final bool shouldResume = _playing;
    // Opening the profile supersedes any unfinished video/part switch.
    _beginVideoNavigation();
    final accountRevision = CacheLifecycle.account.value;
    final currentPlayback =
        author.mid == video.ownerMid && !video.isCourse && video.bvid.isNotEmpty
        ? (
            ownerMid: video.ownerMid,
            bvid: video.bvid,
            accountRevision: accountRevision,
          )
        : null;
    _cancelNoteCaptureForExternalNavigation();
    await _drainAbRepeatSeek();
    if (!mounted) return;
    if (shouldResume) {
      await _playbackService.pause();
    }
    if (!mounted) {
      return;
    }
    await _showStandardSystemUiForNestedRoute();
    if (!mounted) {
      return;
    }
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        // 用户主页构建函数传入已有昵称头像，并复用公开内容服务。
        builder: (BuildContext context) => UserProfilePage(
          mid: author.mid,
          initialName: author.name,
          initialAvatarUrl: author.avatarUrl,
          currentPlayback: currentPlayback,
          publicContentService: _publicContentService,
          videoService: _bilibiliService,
          learningListService: _learningListService,
          watchHistoryService: _watchHistoryService,
        ),
      ),
    );
    if (!mounted) {
      return;
    }
    _resumePlayerSystemUiAfterNestedRoute();
    await _restorePlaybackAfterNestedPlayer(shouldResume: shouldResume);
    if (mounted && shouldResume && !_playing) {
      await _playbackService.play();
    }
  }

  /// 查询合集条目的完整详情，再在当前原生播放器中切换，避免旧页面销毁新播放器。
  Future<void> _openCollectionVideo(VideoCollectionEntry entry) async {
    if (_openingCollectionBvid != null || entry.bvid == _activeVideo.bvid) {
      return;
    }
    final generation = _beginVideoNavigation();
    setState(() => _openingCollectionBvid = entry.bvid);
    try {
      final VideoPreview video = await _bilibiliService.lookupVideo(entry.bvid);
      if (!_isCurrentVideoNavigation(generation)) return;
      final VideoPreview previousVideo = _activeVideo;
      await _switchActiveVideo(video, fromBeginning: false);
      if (mounted && _activeVideo.bvid == video.bvid) {
        _collectionVideoBackStack.add(previousVideo);
      }
    } catch (error) {
      if (mounted) {
        _showPlayerNotice('无法打开合集视频：$error');
      }
    } finally {
      if (mounted) {
        setState(() => _openingCollectionBvid = null);
      }
    }
  }

  /// 复用现有纹理打开另一支视频；学习任务可精确指定分 P 与进度，避免替换页面释放新播放器。
  @override
  Future<void> _switchActiveVideo(
    VideoPreview video, {
    LearningListEntry? learningEntry,
    required bool fromBeginning,
  }) async {
    final generation = _beginVideoNavigation();
    final LearningListEntry? requestedLearningEntry =
        learningEntry != null && learningEntry.bvid == video.bvid
        ? learningEntry
        : null;
    int? requestedPartCid;
    if (requestedLearningEntry != null) {
      for (final VideoPart part in video.parts) {
        if (part.cid == requestedLearningEntry.partCid) {
          requestedPartCid = part.cid;
          break;
        }
      }
    }
    if (requestedLearningEntry != null && requestedPartCid == null) {
      _showPlayerNotice('原学习分 P 已失效，请重新选择；旧进度保留。');
      return;
    }
    // Reject a known invalid target before pausing or changing the current UI.
    await _drainAbRepeatSeek();
    if (!_isCurrentVideoNavigation(generation)) return;
    await _deactivateFocusPlaybackForCurrentPart();
    if (!_isCurrentVideoNavigation(generation)) return;
    _notesPanelAnimationTimer?.cancel();
    _flushVideoNoteAutoSave();
    await _noteSaveCompletion?.future;
    if (!_isCurrentVideoNavigation(generation)) return;
    _flushCurrentWatchHistoryProgress();
    _flushCurrentLearningListProgress();
    await _playbackService.pause();
    if (!_isCurrentVideoNavigation(generation)) return;
    final SavedPlaybackState? savedState = await _playbackService
        .loadSavedPlaybackState(video.bvid);
    if (!_isCurrentVideoNavigation(generation)) return;
    final WatchHistoryEntry? historyEntry = requestedLearningEntry == null
        ? await _loadWatchHistoryResumeEntry(video.bvid)
        : null;
    if (!_isCurrentVideoNavigation(generation)) return;
    final PlaybackResumePlan resolvedPlan = PlaybackResumePlan.resolve(
      video: video,
      requestedPartCid:
          requestedPartCid ?? (fromBeginning ? video.parts.first.cid : null),
      requestedPosition:
          requestedLearningEntry?.position ??
          (fromBeginning ? Duration.zero : null),
      savedState: savedState,
      historyEntry: historyEntry,
    );
    final PlaybackResumePlan resumePlan = requestedLearningEntry == null
        ? resolvedPlan
        : PlaybackResumePlan.direct(
            part: resolvedPlan.part,
            position: resolvedPlan.position,
            positionSource: PlaybackResumePositionSource.requested,
          );
    final VideoPart targetPart = resumePlan.part;
    _clearSubtitlesForPart();
    _clearDanmakuForPart();
    _resetVideoShotPreview();
    if (!mounted) {
      return;
    }
    // A final edit may have arrived while the first write or resume lookup
    // was in flight. Snapshot it under the old video before clearing the UI.
    _flushVideoNoteAutoSave(updateUi: false);
    setState(() {
      _invalidateOnlineMetadata();
      _pendingInteractiveBranch = null;
      _activeVideo = video;
      _currentPart = targetPart;
      _playbackSnapshot = _playbackSnapshot.copyWith(
        phase: PlaybackPhase.loading,
        isPlaying: false,
        position: Duration.zero,
        duration: Duration.zero,
        restoredPosition: Duration.zero,
        clearMessage: true,
      );
      _progress = 0;
      _showControls = true;
      _partSelectorExpanded = false;
      _descriptionExpanded = false;
      _resumeNotice = null;
      _notesOpen = false;
      _notesParked = false;
      _notesLoading = false;
      _noteSaving = false;
      _noteAutoSaving = false;
      _noteAutoSavePending = false;
      _currentVideoNotes = const <VideoNote>[];
      _editingVideoNote = null;
      _noteDraftIdentity = null;
      _noteDraftAccountRevision = CacheLifecycle.account.value;
      _noteDraftAccountScope = CacheLifecycle.accountScope;
      _noteDraftRevision++;
      _noteTitleController.clear();
      _noteBodyController.clear();
      _notePartCid = targetPart.cid;
      _includeCurrentFrame = false;
      _noteFrames = const <VideoNoteFrame>[];
      _fullscreenNoteListCollapsed = false;
      _notesOverlayMounted = false;
      _locatedCollectionPreviewBvid = null;
      _resetPlaybackProgressTracking(learningEntry: requestedLearningEntry);
      _interactivePromptVisible = false;
      _interactiveChoiceOpening = false;
      _resetVideoInteractionState();
    });
    _clearPlayerEnhancements();
    _refreshPlayerNoteIdentity();
    _shownRestoredCid = null;
    _openingResumePlan = resumePlan;
    _refreshOfflinePartState();
    _resumeNoticeTimer?.cancel();
    _resetFocusPlaybackIdentity();
    unawaited(_loadCurrentLearningListEntry());
    _loadLocalVideoActions();
    await _openPlaybackSource(
      video,
      part: targetPart,
      quality: _currentQuality,
      initialPosition: resumePlan.position,
    );
    if (generation == _partSwitchGeneration &&
        _navigationStopRevision != _playbackStopRevision) {
      await _playbackService.pause();
    }
    if (!_isCurrentVideoNavigation(generation, bvid: video.bvid)) return;
    if (resumePlan.shouldShowPartNotice && video.parts.length > 1) {
      _showPartRestoreSnackBar(targetPart.pageNumber);
    }
  }

  /// 从合集内部返回栈取出上一支视频，使返回键符合“回到切换前视频”的预期。
  @override
  Future<void> _restorePreviousCollectionVideo() async {
    if (_openingCollectionBvid != null || _collectionVideoBackStack.isEmpty) {
      return;
    }
    final VideoPreview previousVideo = _collectionVideoBackStack.removeLast();
    setState(() => _openingCollectionBvid = previousVideo.bvid);
    try {
      await _switchActiveVideo(previousVideo, fromBeginning: false);
    } catch (error) {
      _collectionVideoBackStack.add(previousVideo);
      if (mounted) {
        _showPlayerNotice('无法返回上一支合集视频：$error');
      }
    } finally {
      if (mounted) {
        setState(() => _openingCollectionBvid = null);
      }
    }
  }

  /// 由页面状态类提供公开 UP 主页面使用的只读内容服务。
  BilibiliPublicContentService get _publicContentService;

  /// 由页面状态类提供互动选项提示计时器。
  @override
  Timer? get _interactivePromptTimer;
  set _interactivePromptTimer(Timer? value);

  /// 由页面状态类标记互动分支是否正在打开。
  bool get _interactiveChoiceOpening;
  set _interactiveChoiceOpening(bool value);

  /// 由页面状态类标记当前正在查询的合集视频。
  String? get _openingCollectionBvid;
  set _openingCollectionBvid(String? value);

  /// 由页面状态类提供合集预览的滚动控制器。
  ScrollController get _collectionPreviewScrollController;

  /// 由页面状态类记录合集预览已经定位的视频。
  set _locatedCollectionPreviewBvid(String? value);

  /// 由页面状态类提供详情简介的展开状态。
  set _descriptionExpanded(bool value);

  /// 取消互动提示并释放合集预览和增强控制器。
  void _disposePlayerVideoCoordinator() {
    _interactivePromptTimer?.cancel();
    _collectionPreviewScrollController.dispose();
    _playerEnhancementController.removeListener(
      _handlePlayerEnhancementChanged,
    );
    _playerEnhancementController.dispose();
  }
}

/// 把播放器的本机收藏和账号状态接入合集面板。
extension _PlayerCollectionNavigation on _PlayerPageState {
  /// 同步合集预览与完整面板的学习清单标记。
  Future<void> _loadCollectionLearningMembership() async {
    final entries = await _learningListService.loadEntries();
    if (mounted && !_learningListService.readFailed) {
      _collectionLearningMembership.value = {
        for (final entry in entries) entry.bvid,
      };
    }
  }

  /// 仅匹配打开入口时的合集会话，同合集内切播仍可使用原入口。
  bool _isCollectionSourceCurrent(
    VideoCollection source,
    int sessionGeneration,
  ) =>
      _collectionSessionGeneration == sessionGeneration &&
      _sameCollection(_activeVideo.collection, source);

  /// 两个合集入口共用一个详情查询和分 P 选择流程，直到弹层关闭。
  Future<void> _showCollectionLearningAdd(
    BuildContext context,
    String bvid,
    VideoCollection collection,
  ) async {
    final int sessionGeneration = _collectionSessionGeneration;
    if (_collectionLearningAddBusy ||
        !mounted ||
        !_isCollectionSourceCurrent(collection, sessionGeneration)) {
      return;
    }
    _collectionLearningAddBusy = true;
    try {
      final details = bvid == _activeVideo.bvid
          ? _activeVideo
          : await _bilibiliService.lookupVideo(bvid);
      if (!mounted ||
          !_isCollectionSourceCurrent(collection, sessionGeneration) ||
          !context.mounted ||
          ModalRoute.isCurrentOf(context) != true) {
        return;
      }
      final currentVideo = bvid == _activeVideo.bvid;
      final video = currentVideo ? _activeVideo : details;
      final hasLivePlayback =
          currentVideo && _playbackSnapshot.phase == PlaybackPhase.ready;
      final history = currentVideo ? null : _watchHistoryByBvid[bvid];
      VideoPart? recentPart;
      if (history != null) {
        for (final part in video.parts) {
          if (part.pageNumber == history.lastPartPageNumber) {
            recentPart = part;
            break;
          }
        }
      }
      final result = await LearningAddSheet.show(
        context,
        video: video,
        currentPart: currentVideo ? _currentPart : null,
        recentPart: recentPart,
        position: hasLivePlayback
            ? _playbackSnapshot.position
            : recentPart != null
            ? history!.lastPosition
            : Duration.zero,
        canConfirm: () =>
            mounted &&
            context.mounted &&
            _isCollectionSourceCurrent(collection, sessionGeneration),
        service: _learningListService,
      );
      if (result == null || !mounted) return;
      await Future.wait([
        _loadCollectionLearningMembership(),
        _loadCurrentLearningListEntry(),
      ]);
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('已加入所选分 P，已有进度已保留。')));
      }
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('详情读取或保存失败，请重试。')));
      }
    } finally {
      _collectionLearningAddBusy = false;
    }
  }

  /// 保存流程返回时重读本地状态，覆盖其中已有成功写入的情况。
  Future<void> _refreshCollectionBatchState() async {
    if (!mounted) return;
    await Future.wait([
      _loadCollectionLearningMembership(),
      _loadCurrentLearningListEntry(),
      _loadAppFavoriteState(),
      _loadOfflineState(),
    ]);
  }

  /// 打开完整合集，并在保存流程中核对打开时的合集与当前播放来源。
  Future<void> _showCollectionSheet(VideoCollection collection) async {
    final video = _activeVideo;
    final int sessionGeneration = _collectionSessionGeneration;
    unawaited(_loadCollectionLearningMembership());
    final selected = await showModalBottomSheet<VideoCollectionEntry>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) => _CollectionPickerSheet(
        collection: collection,
        currentBvid: video.bvid,
        ownerName: video.ownerName,
        watchHistoryByBvid: _watchHistoryByBvid,
        learningMembership: _collectionLearningMembership,
        onAddLearning: (context, bvid) =>
            _showCollectionLearningAdd(context, bvid, collection),
        sourceIsCurrent: () =>
            mounted &&
            _isCollectionSourceCurrent(collection, sessionGeneration),
        batchActions: VideoBatchActions(
          learningService: _learningListService,
          videoService: _bilibiliService,
          appFavoritesService: _appFavoritesService,
          interactionService: _interactionService,
          downloadQueue: _downloadQueue,
          playbackPreferencesService: _playbackPreferencesService,
        ),
        onBatchFinished: _refreshCollectionBatchState,
        bilibiliSubscription: _collectionSubscription,
        onToggleBilibiliSubscription: () =>
            _toggleActiveCollectionSubscription(collection),
      ),
    );
    if (selected != null && mounted && selected.bvid != _activeVideo.bvid) {
      await _openCollectionVideo(selected);
    }
  }
}
