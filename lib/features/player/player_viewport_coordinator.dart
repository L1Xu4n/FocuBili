part of 'player_page.dart';

/// 标识播放页希望 Android 系统栏采用的三种可见状态。
enum _PlayerSystemUiLayout { standard, landscapePlayer, fullscreen }

/// 封装播放器方向策略、系统栏模式、移动端自动全屏和桌面窗口全屏。
mixin _PlayerViewportCoordinator
    on State<PlayerPage>, _PlayerGestureCoordinator, _PlayerNotesWorkspace {
  /// 由播放器状态提供控制层可见性，供桌面鼠标光标和窗口布局同步使用。
  @override
  bool get _showControls;

  /// 字幕面板打开时保留 Windows 鼠标，方便持续调整字号和刷新列表。
  bool get _subtitleSelectorOpen;

  /// 更新播放器控制层可见性，供退出窗口全屏时恢复控制层。
  @override
  set _showControls(bool value);

  @override
  bool _fullscreen = false;
  @override
  bool _controlsLocked = false;
  bool _fullscreenEnteredByOrientation = false;
  bool _suppressAutoFullscreenUntilPortrait = false;
  bool _restoreOrientationChoicesOnPortrait = false;
  bool _orientationSyncScheduled = false;
  bool _systemUiSyncScheduled = false;
  bool? _windowWasMaximizedBeforePlayerFullscreen;
  final Object _windowsFullscreenToken = Object();
  bool _windowsFullscreenTransitionInProgress = false;
  _PlayerSystemUiLayout? _pendingSystemUiLayout;
  _PlayerSystemUiLayout? _appliedSystemUiLayout;

  /// 判断当前是否需要 Android 的旋转与系统栏联动，桌面窗口只响应用户主动全屏。
  bool get _usesMobileViewportPolicy => _appPlatform.isMobile;

  /// 判断是否由 Windows Runner 切换播放器所在的原生窗口。
  bool get _usesWindowsNativeFullscreen =>
      _appPlatform == AppPlatform.windows &&
      _playbackService is PlaybackVideoSurface;

  /// 在 macOS 和 Linux 进入全屏前记录最大化状态。
  Future<void> _rememberDesktopWindowState() async {
    if (!_appPlatform.isDesktop ||
        _appPlatform == AppPlatform.windows ||
        _playbackService is! PlaybackVideoSurface ||
        _windowWasMaximizedBeforePlayerFullscreen != null) {
      return;
    }
    try {
      _windowWasMaximizedBeforePlayerFullscreen = await windowManager
          .isMaximized();
    } on MissingPluginException {
      // 组件测试没有窗口插件时不记录状态，播放器内部全屏仍可继续工作。
    } on PlatformException {
      // 原生窗口状态读取失败时保留空值，退出时不会误最大化窗口。
    } on Object {
      // 测试环境可能返回空布尔值；任何异常都不应阻止播放器进入全屏。
    }
  }

  /// 仅在 Windows 全屏观看时隐藏鼠标，笔记工作区打开期间始终保留光标。
  MouseCursor get _playerMouseCursor {
    return _appPlatform.isDesktop &&
            _fullscreen &&
            !_notesOpen &&
            !_subtitleSelectorOpen &&
            (!_showControls || _controlsLocked)
        ? SystemMouseCursors.none
        : MouseCursor.defer;
  }

  /// 在 macOS 和 Linux 切换窗口全屏，退出时恢复先前的最大化状态。
  Future<void> _setDesktopWindowFullscreen(bool fullscreen) async {
    if (!_appPlatform.isDesktop ||
        _appPlatform == AppPlatform.windows ||
        _playbackService is! PlaybackVideoSurface) {
      return;
    }
    try {
      if (fullscreen && _windowWasMaximizedBeforePlayerFullscreen == true) {
        await windowManager.unmaximize();
      }
      await windowManager.setFullScreen(fullscreen);
      if (!fullscreen && _windowWasMaximizedBeforePlayerFullscreen == true) {
        await windowManager.maximize();
      }
    } on MissingPluginException {
      // 组件测试或插件暂不可用时仍保留播放器内部全屏布局。
    } on PlatformException {
      // 窗口切换失败或窗口已经销毁时，保留应用内播放器状态。
    } finally {
      if (!fullscreen) {
        _windowWasMaximizedBeforePlayerFullscreen = null;
      }
    }
  }

  /// 由播放器状态类重新锚定弹幕，使尺寸变化前后的弹幕位置保持连续。
  void _reanchorDanmakuForViewportChange();

  /// 播放页存活期间让手机可旋转全屏，并让 Android 平板继续保持横屏工作台。
  Future<void> _allowPlayerOrientations() async {
    if (!_usesMobileViewportPolicy) {
      return;
    }
    final List<FlutterView> views = WidgetsBinding
        .instance
        .platformDispatcher
        .views
        .toList();
    if (views.isEmpty) {
      return;
    }
    final List<DeviceOrientation> orientations =
        DeviceOrientationPolicy.playerOrientations(
          logicalSize: DeviceOrientationPolicy.logicalSizeForView(views.first),
          isMobile: true,
        );
    if (orientations.isNotEmpty) {
      await SystemChrome.setPreferredOrientations(orientations);
    }
  }

  /// 把多次系统尺寸变化合并到一帧处理，避免旋转动画中反复进出全屏。
  @override
  void _scheduleOrientationSync() {
    if (!_usesMobileViewportPolicy ||
        widget.playbackService != null ||
        _orientationSyncScheduled) {
      return;
    }
    _orientationSyncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _orientationSyncScheduled = false;
      _syncFullscreenWithOrientation();
    });
  }

  /// 把构建期得到的横屏状态延后到帧末同步，避免在 build 中直接修改 Android 系统栏。
  void _schedulePlayerSystemUiSync({required bool landscapeLayout}) {
    if (!_usesMobileViewportPolicy || widget.playbackService != null) {
      return;
    }
    _pendingSystemUiLayout = _fullscreen
        ? _PlayerSystemUiLayout.fullscreen
        : landscapeLayout
        ? _PlayerSystemUiLayout.landscapePlayer
        : _PlayerSystemUiLayout.standard;
    if (_systemUiSyncScheduled) {
      return;
    }
    _systemUiSyncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _systemUiSyncScheduled = false;
      final _PlayerSystemUiLayout? target = _pendingSystemUiLayout;
      if (target != null) {
        unawaited(_applyPlayerSystemUiLayout(target));
      }
    });
  }

  /// 应用播放页系统栏模式：横屏仅隐藏顶部状态栏，全屏同时隐藏顶部和底部系统栏。
  Future<void> _applyPlayerSystemUiLayout(_PlayerSystemUiLayout target) async {
    if (!mounted || _appliedSystemUiLayout == target) {
      return;
    }
    switch (target) {
      case _PlayerSystemUiLayout.standard:
        await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      case _PlayerSystemUiLayout.landscapePlayer:
        await SystemChrome.setEnabledSystemUIMode(
          SystemUiMode.manual,
          overlays: const <SystemUiOverlay>[SystemUiOverlay.bottom],
        );
      case _PlayerSystemUiLayout.fullscreen:
        await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    }
    if (mounted) {
      _appliedSystemUiLayout = target;
    }
  }

  /// 临时打开普通系统栏供下层页面使用，并让播放页返回后重新计算横屏系统栏状态。
  Future<void> _showStandardSystemUiForNestedRoute() async {
    if (!_usesMobileViewportPolicy || widget.playbackService != null) {
      return;
    }
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    _appliedSystemUiLayout = null;
  }

  /// 横屏自动进入全屏、竖屏退出自动全屏；笔记打开时不自动改变布局。
  void _syncFullscreenWithOrientation() {
    if (!mounted) {
      return;
    }
    if (AdaptiveLayout.usesWorkspace(MediaQuery.sizeOf(context))) {
      _suppressAutoFullscreenUntilPortrait = false;
      _restoreOrientationChoicesOnPortrait = false;
      if (_fullscreen && _fullscreenEnteredByOrientation) {
        unawaited(
          _setFullscreen(
            false,
            updateOrientation: false,
            enteredByOrientation: true,
          ),
        );
      }
      return;
    }
    final Orientation orientation = MediaQuery.orientationOf(context);
    if (orientation == Orientation.portrait) {
      _suppressAutoFullscreenUntilPortrait = false;
      if (_restoreOrientationChoicesOnPortrait) {
        _restoreOrientationChoicesOnPortrait = false;
        unawaited(_allowPlayerOrientations());
      }
      if (_fullscreen && _fullscreenEnteredByOrientation) {
        unawaited(
          _setFullscreen(
            false,
            updateOrientation: false,
            enteredByOrientation: true,
          ),
        );
      }
      return;
    }
    if (!_fullscreen && !_notesOpen && !_suppressAutoFullscreenUntilPortrait) {
      unawaited(
        _setFullscreen(
          true,
          updateOrientation: false,
          enteredByOrientation: true,
        ),
      );
    }
  }

  /// 响应全屏按钮；手动退出时先要求设备回到竖屏，再重新允许后续自动旋转。
  Future<void> _toggleFullscreen() async {
    final bool nextFullscreen = !_fullscreen;
    if (!nextFullscreen) {
      _suppressAutoFullscreenUntilPortrait = true;
      _restoreOrientationChoicesOnPortrait = true;
    }
    await _setFullscreen(nextFullscreen);
  }

  /// 切换全屏布局和设备方向，Windows 布局等待原生窗口切换成功。
  Future<void> _setFullscreen(
    bool nextFullscreen, {
    bool updateOrientation = true,
    bool enteredByOrientation = false,
  }) async {
    if (!mounted || _fullscreen == nextFullscreen) {
      return;
    }
    final bool useWindowsFullscreen = _usesWindowsNativeFullscreen;
    if (useWindowsFullscreen) {
      if (_windowsFullscreenTransitionInProgress) return;
      _windowsFullscreenTransitionInProgress = true;
      try {
        final coordinator = WindowsFullscreenCoordinator.instance;
        final bool applied = nextFullscreen
            ? await coordinator.acquire(_windowsFullscreenToken)
            : await coordinator.release(_windowsFullscreenToken);
        if (!mounted) {
          if (nextFullscreen && applied) {
            unawaited(
              coordinator.release(
                _windowsFullscreenToken,
                dropOwnerOnFailure: true,
              ),
            );
          }
          return;
        }
        if (!applied) return;
      } finally {
        _windowsFullscreenTransitionInProgress = false;
      }
    } else if (nextFullscreen) {
      await _rememberDesktopWindowState();
      if (!mounted) return;
    }
    // The fullscreen key remounts the gesture surface, so it may not get up.
    _clearPlayerPointerForTransition();
    _cancelTemporaryLongPress();
    _reanchorDanmakuForViewportChange();
    setState(() {
      _fullscreen = nextFullscreen;
      _restoreNotesForInlineLayout();
      _fullscreenEnteredByOrientation = nextFullscreen && enteredByOrientation;
      _controlsLocked = nextFullscreen ? _controlsLocked : false;
      _showControls = true;
    });
    _restartControlsAutoHideTimer();
    if (!useWindowsFullscreen) {
      await _setDesktopWindowFullscreen(nextFullscreen);
    }
    if (nextFullscreen) {
      if (updateOrientation) {
        await SystemChrome.setPreferredOrientations(<DeviceOrientation>[
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ]);
      }
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      _appliedSystemUiLayout = _PlayerSystemUiLayout.fullscreen;
    } else if (updateOrientation) {
      await _restoreSystemUi();
    } else {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      _appliedSystemUiLayout = _PlayerSystemUiLayout.standard;
    }
    await WidgetsBinding.instance.endOfFrame;
    if (mounted) {
      _reanchorDanmakuForViewportChange();
    }
  }

  /// 恢复原生窗口与系统栏，手机和平板同时恢复默认方向。
  Future<void> _restoreSystemUi() async {
    if (_usesWindowsNativeFullscreen) {
      // 释放请求排在在途切换之后，销毁时也能恢复窗口。
      await WindowsFullscreenCoordinator.instance.release(
        _windowsFullscreenToken,
        dropOwnerOnFailure: true,
      );
    } else if (_fullscreen ||
        _windowWasMaximizedBeforePlayerFullscreen != null) {
      await _setDesktopWindowFullscreen(false);
    }
    final List<FlutterView> views = WidgetsBinding
        .instance
        .platformDispatcher
        .views
        .toList();
    if (_usesMobileViewportPolicy && views.isNotEmpty) {
      final List<DeviceOrientation> orientations =
          DeviceOrientationPolicy.startupOrientations(
            logicalSize: DeviceOrientationPolicy.logicalSizeForView(
              views.first,
            ),
            isMobile: true,
          );
      if (orientations.isNotEmpty) {
        await SystemChrome.setPreferredOrientations(orientations);
      }
    }
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    _appliedSystemUiLayout = _PlayerSystemUiLayout.standard;
  }

  /// 返回播放页后重新隐藏横屏状态栏，并立即执行一次布局对应的系统栏同步。
  void _resumePlayerSystemUiAfterNestedRoute() {
    _appliedSystemUiLayout = null;
    final Size size = MediaQuery.sizeOf(context);
    _schedulePlayerSystemUiSync(landscapeLayout: size.width > size.height);
  }
}
