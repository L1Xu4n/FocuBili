part of 'player_page.dart';

/// 封装播放器控制层、播放命令、选集状态、桌面快捷键和设备状态栏刷新。
mixin _PlayerControlsCoordinator
    on
        State<PlayerPage>,
        _PlayerPlaybackSession,
        _PlayerAbRepeatCoordinator,
        _PlayerFocusCoordinator,
        _PlayerGestureCoordinator,
        _PlayerNotesWorkspace,
        _PlayerViewportCoordinator,
        _PlayerListeningCoordinator,
        _PlayerSleepTimerCoordinator,
        _PlayerOverlayCoordinator {
  static const Duration _controlsAutoHideDelay = Duration(seconds: 5);
  static const Duration _desktopControlsAutoHideDelay = Duration(seconds: 3);
  static const Duration _transientHintDuration = Duration(seconds: 3);
  static const AnimationStyle _playerPopupMenuAnimationStyle = AnimationStyle(
    duration: Duration(milliseconds: 100),
    reverseDuration: Duration(milliseconds: 80),
    curve: Curves.easeOut,
    reverseCurve: Curves.easeIn,
  );
  static const double _expandedPartItemHeight = 76;
  bool _desktopWindowActive = true;
  bool _videoMirrored = false;
  bool get _playerToolsOpen;

  /// 说明控制层已经安排自动隐藏，供播放快照协调器避免重复创建计时器。
  @override
  bool get _controlsAutoHideScheduled => _controlsTimer != null;

  /// 根据当前真实播放状态向原生播放器发送播放或暂停命令。
  @override
  void _togglePlayback({bool showControls = true}) {
    if (showControls) {
      _desktopTapRecognizer?.cancelPendingTap();
      _showPlayerControls();
    }
    unawaited(
      _setPlaybackActive(!_playing, preserveControlsOnPause: !showControls),
    );
  }

  /// Mouse and keyboard transport reveal the controls, but never replace a
  /// source/seek transition or interfere with a playback prompt.
  bool _toggleDesktopPlayback({bool? play}) {
    final snapshot = _playbackSnapshot;
    final hasMedia = switch (snapshot.phase) {
      PlaybackPhase.ready || PlaybackPhase.ended => true,
      PlaybackPhase.loading => snapshot.duration > Duration.zero,
      _ => false,
    };
    if (!hasMedia ||
        _controlsLocked ||
        _externalNavigationSuspended ||
        _changingPlaybackSource ||
        _pendingQualitySelection != null ||
        snapshot.isInPictureInPicture ||
        snapshot.isRestoringPosition ||
        _partSelectorExpanded ||
        _abRepeatEditorVisible ||
        _interactivePromptVisible ||
        _completionPromptVisible ||
        _isDraggingProgress ||
        _horizontalScrubbing) {
      return false;
    }
    _desktopTapRecognizer?.cancelPendingTap();
    _desktopSuppressedEdge = null;
    _desktopControlsHover = _desktopPointerEdge != null;
    _showPlayerControls();
    // A buffering video can report isPlaying=false even though it will resume
    // by itself. Space/click should pause that intent, not issue another play.
    final playing = snapshot.playRequested ?? snapshot.isPlaying;
    final ended = snapshot.phase == PlaybackPhase.ended;
    final shouldPlay = play ?? (ended || !playing);
    if (play != null && shouldPlay == (!ended && playing)) return true;
    unawaited(_setPlaybackActive(shouldPlay));
    return true;
  }

  /// 执行原生播放或暂停命令，并把平台异常转换为页面可读的错误。
  @override
  Future<void> _setPlaybackActive(
    bool shouldPlay, {
    bool preserveControlsOnPause = false,
  }) async {
    _hiddenGesturePauseSource =
        !shouldPlay && preserveControlsOnPause && !_showControls
        ? _sourceGeneration
        : null;
    if (!shouldPlay) {
      _cancelTemporaryLongPress();
      _stopPendingPlaybackNavigation();
    }
    _markAbRepeatManualFeedback(shouldPlay);
    _abRepeatPlaybackIntent(shouldPlay);
    _finishFocusSeekTransition(syncCurrentSnapshot: false);
    try {
      if (shouldPlay) {
        await _playbackService.play();
      } else {
        await _playbackService.pause();
      }
    } on PlatformException catch (error) {
      _showPlaybackError('无法控制播放：${error.message ?? error.code}');
    } catch (error) {
      _showPlaybackError('无法控制播放：$error');
    }
  }

  /// 响应画面单击：只显示或隐藏控制层，不直接改变播放状态。
  void _toggleControls() {
    if (_controlsLocked) {
      return;
    }
    if (_showControls) {
      // An explicit hide wins over slight motion in the current desktop
      // hotspot; crossing its edge arms pointer reveal again.
      _desktopSuppressedEdge = _desktopPointerEdge;
      _desktopControlsHover = false;
      _hideControls();
    } else {
      _desktopSuppressedEdge = null;
      _desktopControlsHover = _desktopPointerEdge != null;
      _showPlayerControls();
    }
  }

  /// 显示控制层并在播放状态下重新开始自动收起倒计时。
  @override
  void _showPlayerControls() {
    if (_controlsLocked) {
      return;
    }
    if (!_showControls) {
      setState(() => _showControls = true);
    }
    _restartControlsAutoHideTimer();
  }

  /// 隐藏控制层并停止自动收起倒计时。
  void _hideControls() {
    _setDesktopTimelineHover(null);
    _cancelProgressDrag();
    _stopControlsAutoHideTimer();
    if (_showControls) {
      setState(() => _showControls = false);
    }
  }

  /// 桌面空闲三秒、触屏空闲五秒后自动收起播放中的控制层。
  @override
  void _restartControlsAutoHideTimer() {
    _stopControlsAutoHideTimer();
    if (!_showControls ||
        _playerToolsOpen ||
        _abRepeatEditorVisible ||
        !_playing ||
        _playbackSnapshot.isInPictureInPicture ||
        _isDraggingProgress ||
        _desktopControlsHover ||
        _temporarySpeedActive ||
        _horizontalScrubbing) {
      return;
    }
    final delay = _appPlatform.isDesktop
        ? _desktopControlsAutoHideDelay
        : _controlsAutoHideDelay;
    _controlsTimer = Timer(delay, () {
      if (mounted &&
          _showControls &&
          !_playerToolsOpen &&
          !_abRepeatEditorVisible &&
          _playing &&
          !_playbackSnapshot.isInPictureInPicture &&
          !_isDraggingProgress &&
          !_desktopControlsHover &&
          !_temporarySpeedActive &&
          !_horizontalScrubbing) {
        setState(() {
          _showControls = false;
          _controlsTimer = null;
        });
      } else {
        _controlsTimer = null;
      }
    });
  }

  /// 取消已有控制层倒计时，避免多个计时器同时修改页面状态。
  @override
  void _stopControlsAutoHideTimer() {
    _controlsTimer?.cancel();
    _controlsTimer = null;
  }

  /// 请求原生播放器按相对时长跳转；成功后从目标位置重新生成弹幕，历史内容不会从中间补画。
  @override
  Future<void> _seekNativeBy(Duration offset) async {
    final int targetMilliseconds = (_playbackSnapshot.position + offset)
        .inMilliseconds
        .clamp(0, _displayDuration.inMilliseconds);
    try {
      if (_abRepeatActive ||
          _abRepeatSeek != null ||
          _abRepeatCaptureDepth > 0) {
        await _seekNativeTo(Duration(milliseconds: targetMilliseconds));
      } else {
        _beginFocusSeekTransition();
        await _playbackService.seekBy(offset);
        _restartDanmakuPresentationFrom(
          Duration(milliseconds: targetMilliseconds),
        );
      }
    } on PlatformException catch (error) {
      _showPlaybackError('无法跳转进度：${error.message ?? error.code}');
    } catch (error) {
      _showPlaybackError('无法跳转进度：$error');
    }
  }

  /// 执行绝对跳转并从目标时间重新生成弹幕，确保跳转前的历史弹幕不会出现在屏幕中段。
  @override
  Future<void> _seekNativeTo(
    Duration position, {
    bool temporaryCapture = false,
  }) async {
    final bvid = _activeVideo.bvid;
    final cid = _currentPart.cid;
    final generation = _sourceGeneration;
    final navigationGeneration = _partSwitchGeneration;
    final captureSerial = temporaryCapture ? _abRepeatCaptureSerial : null;
    if (temporaryCapture) {
      await _drainAbRepeatSeek();
    } else {
      await _prepareAbRepeatManualSeek(position);
    }
    if (!mounted ||
        bvid != _activeVideo.bvid ||
        cid != _currentPart.cid ||
        generation != _sourceGeneration ||
        navigationGeneration != _partSwitchGeneration ||
        (captureSerial != null && captureSerial != _abRepeatCaptureSerial) ||
        _externalNavigationSuspended) {
      return;
    }
    _beginFocusSeekTransition();
    if (temporaryCapture) {
      await _runTemporaryCaptureSeek(() => _playbackService.seekTo(position));
    } else {
      await _playbackService.seekTo(position);
    }
    if (!mounted ||
        bvid != _activeVideo.bvid ||
        cid != _currentPart.cid ||
        generation != _sourceGeneration ||
        navigationGeneration != _partSwitchGeneration ||
        (captureSerial != null && captureSerial != _abRepeatCaptureSerial)) {
      return;
    }
    _restartDanmakuPresentationFrom(position);
  }

  /// 把进度条比例换算为真实毫秒位置，再请求原生播放器跳转。
  @override
  Future<void> _seekToProgress(double progress) async {
    final Duration target = _positionForProgress(progress);
    try {
      await _seekNativeTo(target);
    } on PlatformException catch (error) {
      _showPlaybackError('无法跳转进度：${error.message ?? error.code}');
    } catch (error) {
      _showPlaybackError('无法跳转进度：$error');
    }
  }

  /// 请求原生播放器切换倍速，并让控制层继续显示以便用户确认选择。
  Future<void> _changePlaybackSpeed(double speed) {
    _clearDesktopRightPress();
    if (_temporarySpeedActive) {
      _temporarySpeedSource = null;
      setState(() => _temporarySpeedActive = false);
    }
    _showPlayerControls();
    return _queuePlaybackSpeed(speed, temporary: false);
  }

  /// 请求原生播放器保留当前进度并切换到所选清晰度。
  @override
  Future<void> _changeQuality(int quality) async {
    if (_changingPlaybackSource) return;
    if (quality == _PlayerPlaybackSession._localCacheQuality ||
        _playingOffline) {
      final useLocal = quality == _PlayerPlaybackSession._localCacheQuality;
      if (useLocal && _playingOffline) return;
      await _switchPlaybackSource(quality, useLocal: useLocal);
      return;
    }
    if (quality == _currentQuality || _pendingQualitySelection == quality) {
      return;
    }
    _clearPlayerPointerForTransition();
    _showPlayerControls();
    setState(() {
      _pendingQualitySelection = quality;
      _qualitySelectionSawLoading = false;
    });
    try {
      await _suspendAbRepeatForSource();
      if (!mounted) return;
      await _playbackService.selectQuality(quality);
    } on PlatformException catch (error) {
      if (mounted) {
        setState(() => _pendingQualitySelection = null);
      }
      _showMembershipQualityNotice(error.message);
    } catch (error) {
      if (mounted) {
        setState(() => _pendingQualitySelection = null);
      }
      _showMembershipQualityNotice(error.toString());
    } finally {
      if (mounted) _resumeAbRepeatAfterSource();
    }
  }

  /// Switches media in place, preserving online metadata, position, speed and pause state.
  Future<void> _switchPlaybackSource(
    int quality, {
    required bool useLocal,
  }) async {
    final position = _playbackSnapshot.position;
    final speed = _normalPlaybackSpeed;
    final wasPlaying = _playing;
    _changingPlaybackSource = true;
    _openingResumePlan = PlaybackResumePlan.direct(
      part: _currentPart,
      position: position,
      positionSource: PlaybackResumePositionSource.internalRecovery,
    );
    _showPlayerControls();
    try {
      await _openPlaybackSource(
        _activeVideo,
        part: _currentPart,
        quality: useLocal ? _currentQuality : quality,
        initialPosition: position,
        useLocal: useLocal,
      );
      if (!mounted || _externalNavigationSuspended) return;
      await _playbackService.setPlaybackSpeed(speed);
      if (!wasPlaying) await _playbackService.pause();
      if (mounted) setState(() {});
    } catch (error) {
      if (mounted) {
        _showPlayerNotice(
          '播放来源切换失败：${error is OfflineVideoException ? error.message : '请检查网络或缓存文件。'}',
        );
      }
    } finally {
      _changingPlaybackSource = false;
    }
  }

  /// 用播放器内提示区分可能原因，不把登录失效、网络错误一律归为会员权限。
  @override
  void _showMembershipQualityNotice([String? details]) {
    if (!mounted) {
      return;
    }
    final String suffix = details == null || details.trim().isEmpty
        ? ''
        : '（${details.trim()}）';
    final String diagnosis = _playbackService is NativePlaybackService
        ? '；可在“问题诊断”查看请求记录'
        : '';
    _showPlayerNotice('画质切换未达到所选档位，请检查登录状态、该视频支持的画质或网络$diagnosis$suffix');
  }

  /// 显示独立到期的三秒提示，多条结果按出现顺序排列。
  @override
  void _showPlayerNotice(String message) {
    if (mounted) _playerNotices.show(message, duration: _transientHintDuration);
  }

  /// 根据当前进度生成“当前时间 / 总时长”的播放器文字。
  String _formatProgress() {
    final int current = (_progress * _displayDuration.inSeconds).round();
    return '${_formatSeconds(current)} / ${_formatSeconds(_displayDuration.inSeconds)}';
  }

  /// 把秒数转换成分秒格式；超过一小时后自动显示“时:分:秒”。
  @override
  String _formatSeconds(int totalSeconds) {
    final int safeSeconds = totalSeconds < 0 ? 0 : totalSeconds;
    final int hours = safeSeconds ~/ 3600;
    final int minutes = (safeSeconds % 3600) ~/ 60;
    final int seconds = safeSeconds % 60;
    if (hours > 0) {
      return '${hours.toString().padLeft(2, '0')}:'
          '${minutes.toString().padLeft(2, '0')}:'
          '${seconds.toString().padLeft(2, '0')}';
    }
    return '$minutes:${seconds.toString().padLeft(2, '0')}';
  }

  /// 把倍速数字格式化为播放器按钮使用的简短文字。
  String _formatSpeed(double speed) {
    return PlaybackPreferences.speedLabel(speed);
  }

  /// 返回当前清晰度的用户可读名称，未知编号时显示原始质量编号。
  String _currentQualityLabel() {
    if (_playingOffline) return '本地';
    for (final PlaybackQuality quality in _availableQualities) {
      if (quality.id == _currentQuality) {
        return quality.label;
      }
    }
    return 'Q$_currentQuality';
  }

  /// 按当前正序或倒序设置返回用于界面的分P列表副本。
  List<VideoPart> _orderedParts() {
    final List<VideoPart> parts = List<VideoPart>.of(_activeVideo.parts)
      ..sort(
        (VideoPart left, VideoPart right) =>
            left.pageNumber.compareTo(right.pageNumber),
      );
    return _partsAscending ? parts : parts.reversed.toList(growable: false);
  }

  /// 打开铺满播放器下方空间的双列选集面板并定位当前分P。
  void _openPartSelector() {
    _stopControlsAutoHideTimer();
    setState(() {
      _partSelectorExpanded = true;
      _showControls = true;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _locateCurrentPart());
  }

  /// 关闭展开选集面板，恢复视频信息和单行横向选集。
  void _closePartSelector() {
    setState(() => _partSelectorExpanded = false);
    _restartControlsAutoHideTimer();
  }

  /// 切换选集正序或倒序，并保持当前分P仍在可见区域。
  void _setPartOrdering(bool ascending) {
    setState(() => _partsAscending = ascending);
    WidgetsBinding.instance.addPostFrameCallback((_) => _locateCurrentPart());
  }

  /// 按当前排序计算目标行，将双列列表滚动到正在播放的分P。
  void _locateCurrentPart() {
    if (!_partScrollController.hasClients) {
      return;
    }
    final List<VideoPart> parts = _orderedParts();
    final int index = parts.indexWhere(
      (VideoPart part) => part.cid == _currentPart.cid,
    );
    if (index < 0) {
      return;
    }
    final double target = (index ~/ 2) * (_expandedPartItemHeight + 8);
    _partScrollController.animateTo(
      target.clamp(0, _partScrollController.position.maxScrollExtent),
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOut,
    );
  }

  static const _desktopPlaybackKeys = [
    LogicalKeyboardKey.space,
    LogicalKeyboardKey.arrowLeft,
    LogicalKeyboardKey.arrowRight,
    LogicalKeyboardKey.arrowUp,
    LogicalKeyboardKey.arrowDown,
    LogicalKeyboardKey.keyF,
    LogicalKeyboardKey.mediaPlayPause,
    LogicalKeyboardKey.mediaPlay,
    LogicalKeyboardKey.mediaPause,
  ];

  bool _desktopShortcutRouteIsCurrent() {
    if (!mounted || !_desktopWindowActive || _externalNavigationSuspended) {
      return false;
    }
    final route = ModalRoute.of(context);
    if (route?.isCurrent != true) return false;
    final focusContext = FocusManager.instance.primaryFocus?.context;
    final focusRoute = focusContext == null
        ? null
        : ModalRoute.of(focusContext);
    return focusRoute == null || identical(focusRoute, route);
  }

  bool _desktopCanHandlePlaybackKeys() =>
      _desktopShortcutRouteIsCurrent() &&
      !_controlsLocked &&
      !_playbackSnapshot.isInPictureInPicture &&
      !_playerToolsOpen &&
      !_partSelectorExpanded &&
      !_abRepeatEditorVisible &&
      !_interactivePromptVisible &&
      !_completionPromptVisible &&
      !_isTextEditingFocused();

  void _handleDesktopPlayerFocusChanged() {
    if (mounted &&
        _desktopRightKey != null &&
        !_desktopCanHandlePlaybackKeys()) {
      _cancelDesktopRightShortcut();
    }
  }

  /// Route-owned transport beats the default Flutter shortcuts for focused
  /// toolbar controls. The same controls remain reachable with Tab and Enter;
  /// actual dialogs and editors keep their local keys.
  KeyEventResult _handleDesktopPlayerKeys(KeyEvent event) {
    final key = event.logicalKey;
    if (!_desktopPlaybackKeys.contains(key)) return KeyEventResult.ignored;
    final keyboard = HardwareKeyboard.instance;
    if (!_desktopCanHandlePlaybackKeys() ||
        keyboard.isAltPressed ||
        keyboard.isControlPressed ||
        keyboard.isMetaPressed ||
        keyboard.isShiftPressed) {
      if (key == LogicalKeyboardKey.arrowRight) _cancelDesktopRightShortcut();
      return KeyEventResult.ignored;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      _handleDesktopRight(event, _desktopCanHandlePlaybackKeys);
    } else if (event is KeyDownEvent && !event.synthesized) {
      switch (key) {
        case LogicalKeyboardKey.mediaPlay:
          _toggleDesktopPlayback(play: true);
        case LogicalKeyboardKey.mediaPause:
          _toggleDesktopPlayback(play: false);
        case LogicalKeyboardKey.mediaPlayPause:
          _toggleDesktopPlayback();
        default:
          _handlePlayerShortcut(event);
      }
    }
    return KeyEventResult.handled;
  }

  /// The notebook or A/B editor can explicitly handle Escape while editing
  /// text, without letting the playback shortcut exit fullscreen.
  KeyEventResult _handleDesktopEditorEscape(KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.escape) {
      return KeyEventResult.ignored;
    }
    final noteCanClose =
        _notesOpen &&
        !_notesParked &&
        (_usesFloatingVideoNotes ||
            _playerNotesLayout == _PlayerNotesLayout.workspace);
    if ((!noteCanClose && !_abRepeatEditorVisible) ||
        !_desktopShortcutRouteIsCurrent()) {
      return KeyEventResult.ignored;
    }
    return _handlePlayerShortcut(event);
  }

  /// Escape keeps the focused widget's first chance to dismiss its own UI.
  KeyEventResult _handleDesktopPlayerEscape(KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.escape ||
        !_desktopShortcutRouteIsCurrent()) {
      return KeyEventResult.ignored;
    }
    return _handlePlayerShortcut(event);
  }

  /// 保留触屏焦点快捷键，桌面快捷键只由当前路由入口处理。
  KeyEventResult _handlePlayerKeyEvent(FocusNode _, KeyEvent event) =>
      _appPlatform.isDesktop &&
          (_desktopPlaybackKeys.contains(event.logicalKey) ||
              event.logicalKey == LogicalKeyboardKey.escape)
      ? KeyEventResult.ignored
      : _handlePlayerShortcut(event);

  KeyEventResult _handlePlayerShortcut(KeyEvent event) {
    if (event is! KeyDownEvent || event.synthesized) {
      return KeyEventResult.ignored;
    }
    final LogicalKeyboardKey key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape && _notesOpen && !_notesParked) {
      if (_usesFloatingVideoNotes) {
        _parkVideoNotes(focusHandle: true);
        return KeyEventResult.handled;
      }
      if (_playerNotesLayout == _PlayerNotesLayout.workspace) {
        _closeVideoNotes();
        return KeyEventResult.handled;
      }
    }
    if (!_appPlatform.isDesktop &&
        _notePeekHandleFocus.hasFocus &&
        key == LogicalKeyboardKey.space) {
      // Run the focused button action instead of the player's Space shortcut.
      return KeyEventResult.ignored;
    }
    if (key == LogicalKeyboardKey.escape && _abRepeatEditorVisible) {
      _closeAbRepeatEditor();
      return KeyEventResult.handled;
    }
    if (_isTextEditingFocused()) return KeyEventResult.ignored;
    if (key == LogicalKeyboardKey.space) {
      if (_appPlatform.isDesktop) {
        return _toggleDesktopPlayback()
            ? KeyEventResult.handled
            : KeyEventResult.ignored;
      }
      _togglePlayback();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      _seekBy(-5, showFeedback: true);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      _seekBy(5, showFeedback: true);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      _adjustDesktopVolume(0.05);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      _adjustDesktopVolume(-0.05);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyF) {
      unawaited(_toggleFullscreen());
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape) {
      if (_controlsLocked) {
        _toggleControlsLock();
      } else if (_notesOpen) {
        _closeVideoNotes();
      } else if (_partSelectorExpanded) {
        setState(() => _partSelectorExpanded = false);
      } else if (_fullscreen) {
        unawaited(_toggleFullscreen());
      } else {
        return KeyEventResult.ignored;
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// 判断当前主焦点是否位于文本编辑器内部，避免空格和方向键破坏笔记输入。
  bool _isTextEditingFocused() {
    final BuildContext? focusContext =
        FocusManager.instance.primaryFocus?.context;
    return focusContext?.widget is EditableText ||
        focusContext?.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  /// 按五个百分点调整桌面音量，并复用播放器中央反馈提示。
  void _adjustDesktopVolume(double delta) {
    _volume = (_volume + delta).clamp(0, 1).toDouble();
    unawaited(_playbackService.setMediaVolume(_volume));
    _showAdjustmentFeedback('音量 ${(_volume * 100).round()}%');
    _scheduleSeekFeedbackClear();
  }

  /// 锁定或解锁全屏控制层；锁定后仅保留左侧解锁按钮并停用画面手势。
  void _toggleControlsLock() {
    if (!_fullscreen) {
      return;
    }
    _cancelTemporaryLongPress();
    _clearPlayerPointerForTransition();
    _stopControlsAutoHideTimer();
    setState(() {
      _controlsLocked = !_controlsLocked;
      _showControls = !_controlsLocked;
      if (_controlsLocked) {
        _partSelectorExpanded = false;
      }
    });
    if (!_controlsLocked) {
      _restartControlsAutoHideTimer();
    }
  }

  /// 在本帧布局确定后按顶部栏真实可见性启停状态刷新，避免用平台尺寸猜测布局。
  void _schedulePlayerStatusVisibility(bool visible) {
    _pendingPlayerStatusVisible = visible;
    if (!visible) {
      _stopPlayerStatusUpdates();
      return;
    }
    if (_playerStatusSyncScheduled) {
      return;
    }
    _playerStatusSyncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _playerStatusSyncScheduled = false;
      if (!mounted) {
        return;
      }
      if (_pendingPlayerStatusVisible && _playerStatusTimer == null) {
        _startPlayerStatusUpdates();
      }
    });
  }

  /// 播放器顶部可见期间每分钟刷新时间和电量，横屏工作台与全屏直接复用结果。
  void _startPlayerStatusUpdates() {
    _stopPlayerStatusUpdates();
    _playerClock = DateTime.now();
    unawaited(_refreshPlayerDeviceStatus());
    _playerStatusTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      _refreshPlayerStatus();
    });
  }

  /// 停止播放器设备状态定时器，避免退出页面后仍保留回调。
  void _stopPlayerStatusUpdates() {
    _playerStatusTimer?.cancel();
    _playerStatusTimer = null;
  }

  /// 立即刷新显示时间，并异步读取 Android 提供的当前电量百分比。
  void _refreshPlayerStatus() {
    if (!mounted) {
      return;
    }
    setState(() => _playerClock = DateTime.now());
    unawaited(_refreshPlayerDeviceStatus());
  }

  /// 读取电量和网络类型后确认页面仍存在，再更新顶部小型状态栏。
  Future<void> _refreshPlayerDeviceStatus() async {
    final int? batteryPercent = await _loadBatteryPercentSafely();
    final DeviceNetworkType networkType = await _loadNetworkTypeSafely();
    if (!mounted) {
      return;
    }
    setState(() {
      _batteryPercent = batteryPercent;
      _networkType = networkType;
    });
  }

  /// 处理顶部返回按钮：先关闭笔记，再退出全屏或返回上一支合集视频。
  void _handleBackPressed() {
    if (_controlsLocked) {
      _toggleControlsLock();
    } else if (_abRepeatEditorVisible) {
      _closeAbRepeatEditor();
    } else if (_notesOpen) {
      _closeVideoNotes();
    } else if (_fullscreen) {
      unawaited(_toggleFullscreen());
    } else if (_collectionVideoBackStack.isNotEmpty) {
      unawaited(_restorePreviousCollectionVideo());
    } else {
      unawaited(_requestLeavePlayer());
    }
  }

  /// 接收系统返回结果：依次关闭笔记、全屏和合集内部页面，再允许离开播放页。
  void _handlePopInvoked(bool didPop, Object? result) {
    if (didPop) {
      return;
    }
    if (_controlsLocked) {
      _toggleControlsLock();
    } else if (_abRepeatEditorVisible) {
      _closeAbRepeatEditor();
    } else if (_notesOpen) {
      _closeVideoNotes();
    } else if (_fullscreen) {
      unawaited(_toggleFullscreen());
    } else if (_collectionVideoBackStack.isNotEmpty) {
      unawaited(_restorePreviousCollectionVideo());
    } else {
      unawaited(_requestLeavePlayer());
    }
  }

  /// 根据菜单操作打开字幕或弹幕设置，或切换播放器画面比例。
  void _handleMoreSettingsSelection(_PlayerMoreMenuAction action) {
    switch (action) {
      case _PlayerMoreMenuAction.blockVideo:
        unawaited(
          ContentBlockActions.video(
            context,
            bvid: _activeVideo.bvid,
            title: _activeVideo.title,
          ),
        );
        return;
      case _PlayerMoreMenuAction.blockCreator:
        unawaited(
          ContentBlockActions.creator(
            context,
            mid: _activeVideo.ownerMid,
            name: _activeVideo.ownerName,
          ),
        );
        return;
      case _PlayerMoreMenuAction.manageBlocklist:
        unawaited(_openContentBlocklist());
        return;
      case _PlayerMoreMenuAction.listening:
        unawaited(_toggleAudioOnly());
        return;
      case _PlayerMoreMenuAction.subtitles:
        unawaited(_showSubtitleSelector());
        return;
      case _PlayerMoreMenuAction.danmakuSettings:
        unawaited(_showDanmakuSettings());
        return;
      case _PlayerMoreMenuAction.playbackLoop:
        unawaited(_togglePlaybackLoop());
        return;
      case _PlayerMoreMenuAction.playlist:
        unawaited(_showPlaylist());
        return;
      case _PlayerMoreMenuAction.abRepeat:
        unawaited(_showAbRepeatSheet());
        return;
      case _PlayerMoreMenuAction.sleepTimer:
        unawaited(_showSleepTimerDialog());
        return;
      case _PlayerMoreMenuAction.mirror:
        setState(() => _videoMirrored = !_videoMirrored);
        _showAdjustmentFeedback(_videoMirrored ? '镜像翻转已开启' : '镜像翻转已关闭');
        _scheduleSeekFeedbackClear();
        _showPlayerControls();
        return;
      case _PlayerMoreMenuAction.fitContain:
        _changeVideoFitMode(_VideoFitMode.contain);
        return;
      case _PlayerMoreMenuAction.fitCover:
        _changeVideoFitMode(_VideoFitMode.cover);
        return;
      case _PlayerMoreMenuAction.fitStretch:
        _changeVideoFitMode(_VideoFitMode.stretch);
        return;
    }
  }

  Future<void> _openContentBlocklist() async {
    final shouldResume = _playing;
    _cancelNoteCaptureForExternalNavigation();
    _clearAbRepeatForNavigation();
    await _drainAbRepeatSeek();
    if (!mounted) return;
    await _playbackService.pause();
    if (!mounted) return;
    await _showStandardSystemUiForNestedRoute();
    if (!mounted) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => const ContentBlocklistPage()),
    );
    if (!mounted) return;
    _resumePlayerSystemUiAfterNestedRoute();
    await _restorePlaybackAfterNestedPlayer(shouldResume: shouldResume);
    if (mounted && shouldResume && !_playing) {
      await _playbackService.play();
    }
  }

  /// 由列表协调器提供模式与来源面板。
  Future<void> _showPlaylist();

  /// 持久保存模式后应用到当前播放会话。
  Future<void> _selectPlaybackMode(PlaybackMode mode);

  bool _savingPlayerToolsLoop = false;

  /// 旧循环快捷入口映射到单项循环，保存期间不提交第二次切换。
  Future<void> _togglePlaybackLoop() async {
    if (_savingPlayerToolsLoop) return;
    setState(() => _savingPlayerToolsLoop = true);
    try {
      await _selectPlaybackMode(
        _playbackLoopEnabled ? PlaybackMode.order : PlaybackMode.single,
      );
    } finally {
      if (mounted) setState(() => _savingPlayerToolsLoop = false);
    }
  }

  /// 保存用户选择的画面比例，并用三秒提示确认该设置只作用于渲染层。
  void _changeVideoFitMode(_VideoFitMode mode) {
    if (_videoFitMode != mode) {
      setState(() => _videoFitMode = mode);
    }
    _showAdjustmentFeedback('画面比例：${_videoFitModeLabel(mode)}');
    _scheduleSeekFeedbackClear();
    _showPlayerControls();
  }

  /// 将内部画面比例枚举转换为菜单和提示中使用的中文名称。
  String _videoFitModeLabel(_VideoFitMode mode) {
    switch (mode) {
      case _VideoFitMode.contain:
        return '适应画面';
      case _VideoFitMode.cover:
        return '填充画面';
      case _VideoFitMode.stretch:
        return '拉伸铺满';
    }
  }

  // Legacy mute records do not know their previous gain. Come back quietly.
  static const _unknownUnmuteAppVolume = 0.1;
  double? _lastAudibleAppVolume;

  /// macOS 使用应用增益，外接显示器不支持系统音量时也可调整。
  Future<void> _showAppVolume() async {
    final levels = await _playbackService.getSystemPlaybackLevels();
    if (!mounted) return;
    var value = levels.volume;
    if (value > 0) {
      _lastAudibleAppVolume = value;
    } else if (_lastAudibleAppVolume == null) {
      try {
        _lastAudibleAppVolume = await _playbackPreferencesService
            .loadLastAudibleAppVolume();
      } catch (_) {
        // A bad preference read must not block the manual volume controls.
      }
      if (!mounted) return;
    }
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => StatefulBuilder(
        builder: (context, refresh) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                IconButton(
                  tooltip: value == 0 ? '取消静音' : '静音',
                  icon: Icon(value == 0 ? Icons.volume_off : Icons.volume_up),
                  // 静音也持久化，重开播放器不会突然发声。
                  onPressed: () async {
                    final next = value == 0
                        ? _lastAudibleAppVolume ?? _unknownUnmuteAppVolume
                        : 0.0;
                    if (await _applyAppVolume(next, save: true) &&
                        context.mounted) {
                      refresh(() => value = next);
                    }
                  },
                ),
                Expanded(
                  child: Slider(
                    value: value,
                    divisions: 100,
                    label: '${(value * 100).round()}%',
                    onChanged: (next) {
                      refresh(() => value = next);
                      unawaited(_applyAppVolume(next));
                    },
                    onChangeEnd: (next) =>
                        unawaited(_applyAppVolume(next, save: true)),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 应用增益并在松手时保存；异常明确反馈而不显示伪成功。
  Future<bool> _applyAppVolume(double value, {bool save = false}) async {
    try {
      await _playbackService.setMediaVolume(value);
      if (value > 0) _lastAudibleAppVolume = value;
      if (save) {
        await _playbackPreferencesService.saveAppVolume(
          value,
          lastAudibleVolume: _lastAudibleAppVolume,
        );
      }
      if (mounted) setState(() => _volume = value);
      return true;
    } catch (_) {
      if (mounted) _showTransientSnackBar('音量调整或保存失败，请重试');
      return false;
    }
  }

  /// 请求 Android 原生画中画；失败时用三秒提示说明系统或播放状态限制。
  Future<void> _enterPictureInPicture() async {
    final double aspectRatio = _playbackSnapshot.videoAspectRatio > 0
        ? _playbackSnapshot.videoAspectRatio
        : 16 / 9;
    try {
      final bool entered = await _playbackService.enterPictureInPicture(
        aspectRatio,
      );
      if (!mounted) {
        return;
      }
      if (entered) {
        _hideControls();
      } else {
        _showTransientSnackBar('无法进入画中画，请检查系统是否允许画中画。');
      }
    } on PlatformException catch (error) {
      _showTransientSnackBar(error.message ?? '当前设备暂不支持画中画。');
    } catch (_) {
      _showTransientSnackBar('无法进入画中画，请稍后重试。');
    }
  }

  /// 全屏和工作台使用内部提示区，竖屏详情操作沿用页面底部提示。
  @override
  void _showTransientSnackBar(String message) {
    if (!mounted) return;
    if (_fullscreen ||
        AdaptiveLayout.usesWorkspace(MediaQuery.sizeOf(context))) {
      _showPlayerNotice(message);
      return;
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(message), duration: _transientHintDuration),
      );
  }

  /// 由页面状态类提供控制层自动隐藏计时器。
  Timer? get _controlsTimer;
  set _controlsTimer(Timer? value);

  /// 由页面状态类提供独立管理各条消息的控制器。
  PlayerNoticeController get _playerNotices;

  /// 由页面状态类提供播放器顶部状态刷新计时器。
  Timer? get _playerStatusTimer;
  set _playerStatusTimer(Timer? value);

  /// 由播放会话提供循环播放开关。
  @override
  bool get _playbackLoopEnabled;
  @override
  set _playbackLoopEnabled(bool value);

  /// 由播放会话提供播放次数暂停目标。
  @override
  int? get _pauseAfterPlayCount;
  @override
  set _pauseAfterPlayCount(int? value);

  /// 由播放会话提供已经完整播放的次数。
  @override
  int get _completedPlayCount;
  @override
  set _completedPlayCount(int value);

  /// 由页面状态类提供展开选集面板状态。
  bool get _partSelectorExpanded;
  set _partSelectorExpanded(bool value);

  /// 由页面状态类提供分 P 排序方向。
  bool get _partsAscending;
  set _partsAscending(bool value);

  /// 由页面状态类提供当前画面比例模式。
  set _videoFitMode(_VideoFitMode value);

  /// 由页面状态类提供展开选集的滚动控制器。
  ScrollController get _partScrollController;

  /// 由页面状态类提供播放器顶部显示的当前时间。
  set _playerClock(DateTime value);

  /// 由页面状态类提供播放器顶部显示的电量。
  set _batteryPercent(int? value);

  /// 由页面状态类提供播放器顶部显示的网络类型。
  @override
  set _networkType(DeviceNetworkType value);

  /// 由页面状态类标记状态栏同步回调是否已经排队。
  bool get _playerStatusSyncScheduled;
  set _playerStatusSyncScheduled(bool value);

  /// 由页面状态类提供下一帧要求的顶部状态栏可见性。
  bool get _pendingPlayerStatusVisible;
  set _pendingPlayerStatusVisible(bool value);

  /// 由页面状态类提供安全读取设备电量的入口。
  Future<int?> _loadBatteryPercentSafely();

  /// 由视频协调器切换到用户选择的分 P。
  @override
  Future<void> _changePart(VideoPart part);

  /// 由视频协调器恢复合集返回栈中的上一支视频。
  Future<void> _restorePreviousCollectionVideo();

  /// 由视频协调器提供当前合集内部的视频返回栈。
  List<VideoPreview> get _collectionVideoBackStack;

  /// 取消控制层计时器并释放选集滚动控制器。
  void _disposePlayerControlsCoordinator() {
    _controlsTimer?.cancel();
    _playerNotices.dispose();
    _playerStatusTimer?.cancel();
    _sleepTimer?.cancel();
    _partScrollController.dispose();
  }
}
