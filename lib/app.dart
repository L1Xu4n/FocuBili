import 'services/subscription_service.dart';
import 'services/subscription_notification_service.dart';
import 'features/subscriptions/subscription_updates_page.dart';
import 'dart:async';
import 'services/player_route_session.dart';
import 'services/offline_download_queue.dart';
import 'models/offline_download_task.dart';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter/services.dart';

import 'core/router/app_router.dart';
import 'core/theme/app_theme.dart';
import 'features/focus/focus_timer_controller.dart';
import 'features/focus/focus_timer_scope.dart';
import 'features/focus/focus_completion_dialog.dart';
import 'features/onboarding/first_launch_gate.dart';
import 'features/onboarding/preview_startup_notice_dialog.dart';
import 'features/player/player_page.dart';
import 'features/profile/app_theme_mode_controller.dart';
import 'features/profile/app_text_scale_controller.dart';
import 'core/theme/app_text_scale.dart';
import 'features/shell/main_shell.dart';
import 'models/focus_session.dart';
import 'models/learning_list_entry.dart';
import 'models/video_preview.dart';
import 'platform/app_platform.dart';
import 'services/app_update_service.dart';
import 'services/bilibili_deep_link_service.dart';
import 'services/bilibili_service.dart';
import 'services/learning_list_service.dart';
import 'services/visual_preferences_service.dart';
import 'services/windows_clipboard_link_service.dart';

/// 焦点哔哩的根组件，统一配置主题、路由和调试标记。
class FocuBiliApp extends StatefulWidget {
  /// 创建应用根组件；测试可以传入可控时钟的专注控制器。
  const FocuBiliApp({
    super.key,
    this.focusTimerController,
    this.appUpdateController,
    this.appThemeModeController,
    this.appTextScaleController,
    this.visualPreferencesController,
    this.deepLinkService,
    this.incomingLinkResolver,
    this.clipboardLinkMonitor,
    this.videoService,
    this.subscriptionService,
    this.subscriptionNotificationService,
    this.checkForUpdatesOnStart = false,
  });

  final FocusTimerController? focusTimerController;
  final AppUpdateController? appUpdateController;
  final AppThemeModeController? appThemeModeController;
  final AppTextScaleController? appTextScaleController;
  final VisualPreferencesController? visualPreferencesController;
  final IncomingDeepLinkService? deepLinkService;
  final BilibiliIncomingLinkResolver? incomingLinkResolver;
  final ClipboardLinkMonitor? clipboardLinkMonitor;
  final BilibiliService? videoService;
  final SubscriptionService? subscriptionService;
  final SubscriptionNotificationService? subscriptionNotificationService;
  final bool checkForUpdatesOnStart;

  /// 创建持有全应用专注状态的根组件状态。
  @override
  State<FocuBiliApp> createState() => _FocuBiliAppState();
}

/// 初始化并释放全应用唯一的专注计时控制器。
class _FocuBiliAppState extends State<FocuBiliApp> with WidgetsBindingObserver {
  late final FocusTimerController _focusTimerController;
  late final bool _ownsFocusTimerController;
  late final AppUpdateController _appUpdateController;
  late final bool _ownsAppUpdateController;
  late final AppThemeModeController _appThemeModeController;
  late final bool _ownsAppThemeModeController;
  late final AppTextScaleController _appTextScaleController;
  late final bool _ownsAppTextScaleController;
  late final VisualPreferencesController _visualPreferencesController;
  late final bool _ownsVisualPreferencesController;
  late final IncomingDeepLinkService _deepLinkService;
  late final BilibiliIncomingLinkResolver _incomingLinkResolver;
  late final ClipboardLinkMonitor _clipboardLinkMonitor;
  late final BilibiliService _videoService;
  final LearningListService _learningListService = LearningListService();
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();
  final GlobalKey<ScaffoldMessengerState> _scaffoldMessengerKey =
      GlobalKey<ScaffoldMessengerState>();
  late final _subscriptions =
      widget.subscriptionService ?? SubscriptionService.instance;
  late final _subscriptionNotifications =
      widget.subscriptionNotificationService ??
      SubscriptionNotificationService();
  bool _pendingSubscriptionTap = false;
  String? _handledCompletionId;
  bool _completionDialogOpen = false;
  bool _previewNoticeDialogOpen = false;
  bool _previewNoticeShownThisSession = false;
  String? _previewNoticeShownStableVersion;
  bool _firstLaunchReady = false;
  bool _deepLinkOpening = false;
  bool _clipboardLinkDialogOpen = false;
  BilibiliVideoDeepLinkTarget? _pendingDeepLink;
  StreamSubscription<OfflineDownloadTask>? _downloadCompletionSubscription;

  /// 初始化专注控制器并异步恢复本机未结束的计时。
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _downloadCompletionSubscription = OfflineDownloadQueue.instance.completions
        .listen(_showDownloadCompleted);
    _ownsFocusTimerController = widget.focusTimerController == null;
    _focusTimerController =
        widget.focusTimerController ?? FocusTimerController();
    _subscriptions.suppressNotifications = () =>
        _focusTimerController.hasActiveSession;
    _subscriptions.notifySummary = (count) => _subscriptionNotifications
        .showSummary(count, generation: _subscriptions.notificationGeneration);
    _subscriptions.notifyItems = (items) => _subscriptionNotifications
        .showItems(items, generation: _subscriptions.notificationGeneration);
    unawaited(_subscriptionNotifications.initialize(_handleSubscriptionTap));
    _focusTimerController.addListener(_handleFocusTimerChanged);
    if (_focusTimerController.isReady) {
      _subscriptionNotifications.updateFocusState(
        _focusTimerController.hasActiveSession,
      );
    }
    unawaited(_focusTimerController.initialize());
    _ownsAppUpdateController = widget.appUpdateController == null;
    _appUpdateController = widget.appUpdateController ?? AppUpdateController();
    _ownsAppThemeModeController = widget.appThemeModeController == null;
    _appThemeModeController =
        widget.appThemeModeController ?? AppThemeModeController();
    _appThemeModeController.addListener(_handleThemeModeChanged);
    unawaited(_appThemeModeController.initialize());
    _ownsAppTextScaleController = widget.appTextScaleController == null;
    _appTextScaleController =
        widget.appTextScaleController ?? AppTextScaleController();
    unawaited(_appTextScaleController.initialize());
    _ownsVisualPreferencesController =
        widget.visualPreferencesController == null;
    _visualPreferencesController =
        widget.visualPreferencesController ?? VisualPreferencesController();
    unawaited(_visualPreferencesController.initialize());
    _deepLinkService = widget.deepLinkService ?? BilibiliDeepLinkService();
    _incomingLinkResolver =
        widget.incomingLinkResolver ?? BilibiliIncomingLinkResolver();
    _clipboardLinkMonitor =
        widget.clipboardLinkMonitor ?? WindowsClipboardLinkMonitor();
    _videoService = widget.videoService ?? BilibiliVideoInfoService();
    unawaited(_initializeDeepLinks());
    if (widget.checkForUpdatesOnStart ||
        widget.appUpdateController != null ||
        const String.fromEnvironment('FOCUBILI_RELEASE_CHANNEL') == 'beta') {
      unawaited(_appUpdateController.initialize(checkOnStart: false));
    }
  }

  /// Shows a short global toast for new downloads without replaying completed history.
  void _showDownloadCompleted(OfflineDownloadTask task) {
    if (!mounted) return;
    final title = task.video.parts.length > 1
        ? '${task.video.title} · P${task.part.pageNumber} ${task.part.title}'
        : task.video.title;
    _scaffoldMessengerKey.currentState?.showSnackBar(
      SnackBar(
        content: Text(
          '已完成缓存：$title',
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
        ),
        duration: const Duration(seconds: 4),
        persist: false,
      ),
    );
  }

  /// 仅在应用前台允许剪贴板监听器读取内容，后台和锁屏期间完全停止读取。
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _clipboardLinkMonitor.setForeground(state == AppLifecycleState.resumed);
    if (_firstLaunchReady) {
      if (state == AppLifecycleState.resumed) {
        _subscriptions.setForeground(true);
      } else if (state == AppLifecycleState.inactive &&
          AppPlatformDetector.current.isMobile) {
        // 移动端拉下通知栏或短暂系统弹窗不立即中断在途订阅同步。
        _subscriptions.scheduleBackground(delay: const Duration(seconds: 3));
      } else {
        _subscriptions.setForeground(false);
      }
    }
  }

  /// 主题控制器变化时重建 MaterialApp，让整套界面立即切换配色。
  void _handleThemeModeChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  /// 注册运行期深链监听，并读取 Android 冷启动携带的一次性视频链接。
  Future<void> _initializeDeepLinks() async {
    _deepLinkService.setLinkHandler(_handleIncomingDeepLink);
    final String? initialLink = await _deepLinkService.takeInitialLink();
    if (mounted && initialLink != null) {
      _handleIncomingDeepLink(initialLink);
    }
  }

  /// 安排解析外部链接或分享文本，避免原生运行期回调等待网络重定向。
  void _handleIncomingDeepLink(String rawLink) {
    unawaited(_resolveIncomingDeepLink(rawLink));
  }

  /// 解析外部链接并保留最后一个有效视频目标，协议未同意前不会执行导航。
  Future<void> _resolveIncomingDeepLink(String rawLink) async {
    final BilibiliVideoDeepLinkTarget? target = await _incomingLinkResolver
        .resolve(rawLink);
    if (!mounted) {
      return;
    }
    if (target == null) {
      if (_firstLaunchReady) {
        _showDeepLinkMessage('这条外部链接不是当前支持的 B站公开视频。');
      }
      return;
    }
    _pendingDeepLink = target;
    if (_firstLaunchReady) {
      unawaited(_openPendingDeepLink());
    }
  }

  /// 解析 Windows 或 Android 剪贴板文本，并在用户明确同意后复用外部视频导航流程。
  Future<void> _handleClipboardText(String rawText) async {
    if (!_firstLaunchReady || _clipboardLinkDialogOpen) {
      return;
    }
    final BilibiliVideoDeepLinkTarget? target = await _incomingLinkResolver
        .resolve(rawText);
    final BuildContext? dialogContext = _navigatorKey.currentContext;
    if (!mounted ||
        target == null ||
        dialogContext == null ||
        !dialogContext.mounted ||
        _clipboardLinkDialogOpen) {
      return;
    }
    _clipboardLinkDialogOpen = true;
    try {
      final bool? shouldOpen = await showDialog<bool>(
        context: dialogContext,
        builder: (BuildContext context) => AlertDialog(
          title: const Text('打开剪贴板中的 B站视频？'),
          content: Text('检测到视频 ${target.bvid}，是否使用焦点哔哩打开？'),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('打开'),
            ),
          ],
        ),
      );
      if (shouldOpen == true && mounted) {
        _pendingDeepLink = target;
        unawaited(_openPendingDeepLink());
      }
    } finally {
      _clipboardLinkDialogOpen = false;
    }
  }

  void _handleSubscriptionTap() {
    _pendingSubscriptionTap = true;
    if (!_firstLaunchReady || !mounted || _navigatorKey.currentState == null) {
      return;
    }
    _pendingSubscriptionTap = false;
    unawaited(
      _navigatorKey.currentState!.push<void>(
        MaterialPageRoute(builder: (_) => const SubscriptionUpdatesPage()),
      ),
    );
  }

  /// 首次使用协议通过后开放外部导航，并继续处理冷启动时暂存的视频链接。
  void _handleFirstLaunchReady() {
    _firstLaunchReady = true;
    _subscriptions.setForeground(
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed,
    );
    if (widget.checkForUpdatesOnStart) {
      unawaited(_initializeUpdateCheck());
    }
    unawaited(_maybeShowPreviewStartupNotice());
    if (_pendingSubscriptionTap) _handleSubscriptionTap();
    _clipboardLinkMonitor.start(
      (String text) => unawaited(_handleClipboardText(text)),
    );
    unawaited(_openPendingDeepLink());
  }

  /// 查询外部视频详情并打开播放器；网络失败时保留应用主页并显示明确提示。
  Future<void> _openPendingDeepLink() async {
    if (!_firstLaunchReady || _deepLinkOpening || _pendingDeepLink == null) {
      return;
    }
    final BilibiliVideoDeepLinkTarget target = _pendingDeepLink!;
    _pendingDeepLink = null;
    _deepLinkOpening = true;
    _showDeepLinkMessage('正在打开外部视频…');
    try {
      final video = await _videoService.lookupVideo(target.bvid);
      if (!mounted) {
        return;
      }
      final NavigatorState? navigator = _navigatorKey.currentState;
      if (navigator == null) {
        _pendingDeepLink = target;
        return;
      }
      final int? initialPartCid =
          target.partCid ??
          _partCidForPage(video, target.partPageNumber) ??
          (video.requestedCourseEpisodeId == null ? null : video.cid);
      final previousPlayer = await PlayerRouteSession.suspendCurrent();
      if (!mounted || !navigator.mounted) return;
      final externalRoute = MaterialPageRoute<void>(
        // 剪贴板和深链复用正常播放器，保留分 P 和外部链接指定的时间点。
        builder: (BuildContext context) => PlayerPage(
          video: video,
          initialPartCid: initialPartCid,
          initialPosition: target.initialPosition,
          initialPositionSource: PlayerInitialPositionSource.externalLink,
        ),
      );
      unawaited(
        navigator
            .push<void>(externalRoute)
            .then((_) => previousPlayer?.restoreAfterRoute(externalRoute))
            .catchError((Object _) {
              if (mounted) _showDeepLinkMessage('返回原视频时恢复失败，请重新打开该视频。');
            }),
      );
    } on BilibiliLookupException catch (error) {
      if (mounted) {
        _showDeepLinkMessage(error.message);
      }
    } catch (_) {
      if (mounted) {
        _showDeepLinkMessage('暂时无法打开外部视频，请检查网络后重试。');
      }
    } finally {
      _deepLinkOpening = false;
      if (mounted && _pendingDeepLink != null) {
        unawaited(_openPendingDeepLink());
      }
    }
  }

  /// 根据外部链接的一起始分P序号查找详情中的真实 CID。
  int? _partCidForPage(VideoPreview video, int? pageNumber) {
    if (pageNumber == null) {
      return null;
    }
    for (final part in video.parts) {
      if (part.pageNumber == pageNumber) {
        return part.cid;
      }
    }
    return null;
  }

  /// 通过应用级 Snackbar 展示深链加载进度或失败原因。
  void _showDeepLinkMessage(String message) {
    _scaffoldMessengerKey.currentState
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(message), duration: const Duration(seconds: 3)),
      );
  }

  /// 协议就绪后按冷却策略检查更新，并用未忽略的可用版本及其摘要显示提示。
  Future<void> _initializeUpdateCheck() async {
    await _appUpdateController.initialize(checkOnStart: false);
    await _appUpdateController.triggerStartupCheckIfNeeded();
    if (!mounted) {
      return;
    }
    if (_appUpdateController.isPreviewBuild &&
        _appUpdateController.hasNewStableRelease) {
      unawaited(_maybeShowPreviewStartupNotice());
    }
    final update = _appUpdateController.availableUpdate;
    final latestVersion = update?.latestVersion;
    if (!mounted ||
        !_appUpdateController.showUpdateBadge ||
        update == null ||
        latestVersion == null ||
        latestVersion.isEmpty) {
      return;
    }
    final String updateMessage = update.hasNewStableRelease
        ? '发现新的正式版 ${update.availableStableVersion}，可在“设置 - 关于”中查看。'
        : update.releaseHighlights.isEmpty
        ? '发现新版本 $latestVersion，可在“设置 - 关于”中查看。'
        : '发现新版本 $latestVersion：${update.releaseHighlights.first}';
    _scaffoldMessengerKey.currentState
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            updateMessage,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          duration: const Duration(seconds: 6),
          action: SnackBarAction(
            label: '查看',
            onPressed: () =>
                _navigatorKey.currentState?.pushNamed(AppRoutes.about),
          ),
        ),
      );
  }

  /// 所有 Preview 预览版启动后弹出强调说明；若检测到新正式版，则同步提示并支持跳转检查更新。
  Future<void> _maybeShowPreviewStartupNotice() async {
    if (!mounted || !_firstLaunchReady || _previewNoticeDialogOpen) {
      return;
    }
    if (!widget.checkForUpdatesOnStart &&
        widget.appUpdateController == null &&
        const String.fromEnvironment('FOCUBILI_RELEASE_CHANNEL') != 'beta') {
      return;
    }
    if (!_appUpdateController.loaded) {
      await _appUpdateController.initialize(checkOnStart: false);
    }
    if (!mounted ||
        !_firstLaunchReady ||
        _previewNoticeDialogOpen ||
        !_appUpdateController.isPreviewBuild) {
      return;
    }
    final String? stableVersion = _appUpdateController.availableStableVersion;
    if (_previewNoticeShownThisSession &&
        (stableVersion == null ||
            stableVersion == _previewNoticeShownStableVersion)) {
      return;
    }
    final bool shouldShow = await const PreviewStartupNoticePreferences()
        .shouldShowToday(
          now: DateTime.now(),
          availableStableVersion: stableVersion,
        );
    final BuildContext? dialogContext = _navigatorKey.currentContext;
    if (!mounted ||
        !shouldShow ||
        _previewNoticeDialogOpen ||
        dialogContext == null ||
        !dialogContext.mounted) {
      return;
    }
    _previewNoticeDialogOpen = true;
    _previewNoticeShownThisSession = true;
    _previewNoticeShownStableVersion = stableVersion;
    try {
      final PreviewStartupNoticeAction action =
          await showPreviewStartupNoticeDialog(
            dialogContext,
            updateController: _appUpdateController,
          );
      if (mounted && action == PreviewStartupNoticeAction.openUpdateCheck) {
        await _navigatorKey.currentState?.pushNamed(AppRoutes.about);
      }
    } finally {
      _previewNoticeDialogOpen = false;
    }
  }

  /// 监听正常完成记录，并在根导航器就绪后只显示一次庆祝弹窗。
  void _handleFocusTimerChanged() {
    _subscriptionNotifications.updateFocusState(
      _focusTimerController.hasActiveSession,
    );
    final FocusSession? finished = _focusTimerController.lastFinishedSession;
    if (finished == null ||
        finished.status != FocusSessionStatus.completed ||
        finished.id == _handledCompletionId ||
        _completionDialogOpen) {
      return;
    }
    _handledCompletionId = finished.id;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_showCompletionDialog(finished));
    });
  }

  /// 显示全局结算卡；支持勾选学习清单完成、继续专注五分钟或进入短暂休息。
  Future<void> _showCompletionDialog(FocusSession session) async {
    final BuildContext? navigatorContext = _navigatorKey.currentContext;
    if (!mounted || navigatorContext == null || _completionDialogOpen) {
      return;
    }
    _completionDialogOpen = true;
    LearningListEntry? linkedEntry;
    try {
      final String? bvid = session.targetBvid ?? session.sourceBvid;
      final int? partCid = session.targetPartCid ?? session.sourcePartCid;
      if (bvid != null && bvid.isNotEmpty) {
        final List<LearningListEntry> entries = await _learningListService
            .loadEntries();
        for (final LearningListEntry entry in entries) {
          if (entry.bvid == bvid &&
              (partCid == null || entry.partCid == partCid)) {
            linkedEntry = entry;
            break;
          }
        }
      }
    } catch (_) {
      linkedEntry = null;
    }
    if (!mounted || !navigatorContext.mounted) {
      _completionDialogOpen = false;
      return;
    }
    final String? linkedPartLabel = linkedEntry == null
        ? null
        : linkedEntry.partTitle.isNotEmpty
        ? 'P${linkedEntry.partPageNumber} ${linkedEntry.partTitle}'
        : linkedEntry.title;
    final FocusSettlementResult? result = await showFocusSettlementDialog(
      navigatorContext,
      session,
      hasLearningEntry: linkedEntry != null,
      linkedPartLabel: linkedPartLabel,
    );
    _completionDialogOpen = false;
    if (result == null) {
      return;
    }
    if (result.markLearningEntryCompleted && linkedEntry != null) {
      try {
        await _learningListService.setEntryStatus(
          linkedEntry.stableId,
          LearningListStatus.completed,
        );
      } catch (_) {}
    }
    if (result.action == FocusSettlementAction.extend &&
        result.extendDuration != null) {
      await _focusTimerController.extendCompletedFocus(result.extendDuration!);
    } else if (result.action == FocusSettlementAction.rest && mounted) {
      _scaffoldMessengerKey.currentState
        ?..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('休息 5 分钟，放松一下眼睛再继续学习。'),
            duration: Duration(seconds: 4),
          ),
        );
    }
  }

  /// 创建整套应用界面，并把页面导航交给统一路由处理。
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: _navigatorKey,
      scaffoldMessengerKey: _scaffoldMessengerKey,
      title: '焦点哔哩',
      debugShowCheckedModeBanner: false,
      locale: const Locale('zh', 'CN'),
      supportedLocales: const <Locale>[Locale('zh', 'CN')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: AppTheme.light(seedColor: _appThemeModeController.seedColor),
      darkTheme: AppTheme.dark(seedColor: _appThemeModeController.seedColor),
      themeMode: _appThemeModeController.mode,
      home: FirstLaunchGate(
        onReady: _handleFirstLaunchReady,
        child: const MainShell(),
      ),
      onGenerateRoute: AppRouter.onGenerateRoute,
      // 根据实际主题在整棵页面树外层设置系统栏图标颜色，覆盖无 AppBar 的页面。
      builder: (BuildContext context, Widget? child) {
        return AppTextScale(
          controller: _appTextScaleController,
          child: VisualPreferencesScope(
            controller: _visualPreferencesController,
            child: AppThemeModeScope(
              controller: _appThemeModeController,
              child: AppUpdateScope(
                controller: _appUpdateController,
                child: FocusTimerScope(
                  controller: _focusTimerController,
                  child: AnnotatedRegion<SystemUiOverlayStyle>(
                    value: AppTheme.systemOverlayStyle(
                      Theme.of(context).brightness,
                    ),
                    child: child ?? const SizedBox.shrink(),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  /// 仅释放由应用自己创建的控制器，测试注入实例仍由测试负责回收。
  @override
  void dispose() {
    unawaited(_downloadCompletionSubscription?.cancel());
    WidgetsBinding.instance.removeObserver(this);
    _subscriptions.setForeground(false);
    _subscriptions.suppressNotifications = null;
    _subscriptions.notifySummary = null;
    _subscriptions.notifyItems = null;
    _subscriptionNotifications.dispose();
    _clipboardLinkMonitor.dispose();
    _focusTimerController.removeListener(_handleFocusTimerChanged);
    if (_ownsFocusTimerController) {
      _focusTimerController.dispose();
    }
    if (_ownsAppUpdateController) {
      _appUpdateController.dispose();
    }
    _appThemeModeController.removeListener(_handleThemeModeChanged);
    if (_ownsAppThemeModeController) {
      _appThemeModeController.dispose();
    }
    _deepLinkService.dispose();
    if (_ownsAppTextScaleController) _appTextScaleController.dispose();
    if (_ownsVisualPreferencesController) {
      _visualPreferencesController.dispose();
    }
    super.dispose();
  }
}
