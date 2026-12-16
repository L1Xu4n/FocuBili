import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/router/app_router.dart';
import '../../core/theme/v7_palette.dart';
import '../../core/widgets/home_theme_background.dart';
import '../../core/widgets/v7_surface.dart';
import '../../models/focus_session.dart';
import '../../models/learning_list_entry.dart';
import '../../services/app_update_service.dart';
import '../../services/bilibili_auth_service.dart';
import '../../services/bilibili_service.dart';
import '../../services/dashboard_layout_service.dart';
import '../../services/learning_list_service.dart';
import '../../services/subscription_service.dart';
import '../../services/visual_preferences_service.dart';
import '../common/app_network_image.dart';
import '../focus/focus_dashboard.dart';
import '../focus/focus_timer_scope.dart';
import '../focus/focus_video_launcher.dart';
import '../learning/learning_list_page.dart';
import '../learning/learning_video_launcher.dart';
import '../shell/shell_destination.dart';

/// 专注导向的首页，把目标计时作为主动观看前的第一入口。
class HomePage extends StatefulWidget {
  /// 创建首页，并接收搜索、个人中心入口和可替换的本机服务。
  const HomePage({
    super.key,
    required this.onSearchRequested,
    this.onProfileRequested,
    this.onOpenNavigation,
    this.onSessionChanged,
    this.learningListService,
    this.videoService,
    this.authService,
    this.layoutService,
    this.subscriptionService,
    this.refreshGeneration = 0,
    this.workspace,
  });

  final VoidCallback onSearchRequested;
  final VoidCallback? onProfileRequested;
  final VoidCallback? onOpenNavigation;
  final ValueChanged<BilibiliSessionState>? onSessionChanged;
  final LearningListService? learningListService;
  final BilibiliService? videoService;
  final BilibiliAuthService? authService;
  final int refreshGeneration;
  final bool? workspace;

  /// 首页卡片布局存储，与学习清单和计时业务分开维护。
  final DashboardLayoutService? layoutService;

  final SubscriptionService? subscriptionService;

  /// 创建首页状态，用于读取并刷新唯一突出显示的继续学习任务。
  @override
  State<HomePage> createState() => _HomePageState();
}

/// 管理首页的继续学习任务读取、打开清单和恢复播放操作。
class _HomePageState extends State<HomePage> with WidgetsBindingObserver {
  late final LearningListService _learningListService;
  late final BilibiliService _videoService;
  late final BilibiliAuthService _authService;
  LearningListEntry? _continueLearningEntry;
  int? _todayPendingCount;
  String? _betaLabel;
  BilibiliSessionState _homeSession = const BilibiliSessionState.signedOut();
  bool _learningListLoading = true;
  int _reloadGeneration = 0;
  int _accountReloadGeneration = 0;

  /// 初始化学习清单服务，并异步读取当前唯一需要突出的学习任务。
  @override
  void initState() {
    super.initState();
    _learningListService = widget.learningListService ?? LearningListService();
    _videoService = widget.videoService ?? BilibiliVideoInfoService();
    _authService = widget.authService ?? BilibiliAuthService();
    WidgetsBinding.instance.addObserver(this);
    LearningListService.revision.addListener(_onLearningListChanged);
    unawaited(_reloadContinueLearning(seedToday: true));
    unawaited(_reloadHomeSession());
    unawaited(_loadBetaLabel());
  }

  /// 主框架每次重新选择首页都会递增刷新代次，首页据此重新读取刚加入的学习任务。
  @override
  void didUpdateWidget(covariant HomePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshGeneration != widget.refreshGeneration) {
      unawaited(_reloadContinueLearning());
      unawaited(_reloadHomeSession());
    }
  }

  /// 应用从后台回到前台时重新读取清单，覆盖其他页面或上次进程状态产生的变化。
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_reloadContinueLearning());
      unawaited(_reloadHomeSession());
    }
  }

  /// 清单保存成功后立即重算首页的续学任务与今日待学数。
  void _onLearningListChanged() => unawaited(_reloadContinueLearning());

  /// 以同一份快照计算续学和今日队列，由最新请求结束加载状态。
  Future<void> _reloadContinueLearning({bool seedToday = false}) async {
    final int generation = ++_reloadGeneration;
    try {
      if (seedToday) {
        try {
          await _learningListService.ensureInitialTodaySeed();
        } catch (_) {
          // 首次安排失败时仍尝试读取已保存的清单。
        }
      }
      if (!mounted || generation != _reloadGeneration) return;
      final entries = (await _learningListService.loadState()).entries;
      if (!mounted || generation != _reloadGeneration) return;
      final currentTask = _learningListService.currentTask(entries);
      final today = _learningListService.projectTodayEntries(entries);
      setState(() {
        _continueLearningEntry = currentTask;
        _todayPendingCount = today
            .where((entry) => entry.status != LearningListStatus.completed)
            .length;
      });
    } catch (_) {
      // 刷新失败时保留上次成功读取的任务。
    } finally {
      if (mounted && generation == _reloadGeneration && _learningListLoading) {
        setState(() => _learningListLoading = false);
      }
    }
  }

  /// 只在安装包提供带合法编号的 Beta 版本时显示徽标。
  Future<void> _loadBetaLabel() async {
    try {
      final version = (await const PlatformAppVersionProvider().loadVersion())
          .replaceFirst(RegExp(r'^v'), '');
      if (!mounted || !AppUpdateService.validSemVer(version)) return;
      final beta = RegExp(
        r'^(\d+\.\d+)\.\d+-beta\.(?:0|[1-9]\d*)(?:\+.*)?$',
      ).firstMatch(version);
      if (beta != null) setState(() => _betaLabel = 'v${beta[1]} Beta');
    } catch (_) {
      // 独立测试和缺少安装元数据的平台仍可使用首页。
    }
  }

  /// 读取首页右上角需要的已登录头像；网络错误时保留主题色默认图标。
  Future<void> _reloadHomeSession() async {
    final int generation = ++_accountReloadGeneration;
    BilibiliSessionState session;
    try {
      session = await _authService.loadCurrentSession();
    } catch (_) {
      session = const BilibiliSessionState.networkError();
    }
    if (!mounted || generation != _accountReloadGeneration) {
      return;
    }
    setState(() => _homeSession = session);
    widget.onSessionChanged?.call(session);
  }

  /// 页面销毁时解除应用生命周期监听，避免旧首页继续响应前后台事件。
  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    LearningListService.revision.removeListener(_onLearningListChanged);
    super.dispose();
  }

  /// 打开专注统计看板，查看趋势并统一管理本机记录。
  void _openFocusStatistics(BuildContext context) {
    Navigator.of(context).pushNamed(AppRoutes.focusStatistics);
  }

  /// 从首页 Pin 查询视频详情并恢复到关联分P和上次看到的位置。
  void _openLinkedVideo(BuildContext context, FocusSession session) {
    FocusVideoLauncher.open(context, session);
  }

  /// 主框架内切换到学习页，独立调用时沿用原清单路由。
  Future<void> _openLearningList() async {
    final navigation = MainShellScope.maybeOf(context);
    if (navigation != null) {
      navigation.selectDestination(ShellDestination.learning);
      return;
    }
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        // 清单页面构建函数复用首页同一服务，保证测试和返回刷新使用同一数据源。
        builder: (BuildContext context) => LearningListPage(
          learningListService: _learningListService,
          videoService: _videoService,
        ),
      ),
    );
    if (mounted) {
      await _reloadContinueLearning();
    }
  }

  /// 恢复首页突出任务的分P和时间点，返回后刷新当前任务的最新状态。
  Future<void> _continueLearning(LearningListEntry entry) async {
    await LearningVideoLauncher.open(
      context,
      entry,
      service: _videoService,
      learningListService: _learningListService,
    );
    if (mounted) {
      await _reloadContinueLearning();
    }
  }

  /// 把秒数格式化为紧凑时间，供首页继续学习任务显示已学进度。
  String _formatPosition(Duration value) {
    final int seconds = value.inSeconds.clamp(0, 24 * 60 * 60);
    final int hours = seconds ~/ 3600;
    final int minutes = (seconds % 3600) ~/ 60;
    final int rest = seconds % 60;
    return hours > 0
        ? '$hours:${minutes.toString().padLeft(2, '0')}:${rest.toString().padLeft(2, '0')}'
        : '$minutes:${rest.toString().padLeft(2, '0')}';
  }

  /// 创建只突出一条当前学习任务的首页卡片，并保留完整清单入口。
  Widget _buildContinueLearningCard(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = V7ThemeTokens.of(context);
    final preferences = VisualPreferencesScope.maybeOf(context)?.preferences;
    if (_learningListLoading) {
      return const Card(
        key: Key('continue-learning-loading'),
        child: Padding(
          padding: EdgeInsets.all(18),
          child: Row(
            children: <Widget>[
              SizedBox.square(
                dimension: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              SizedBox(width: 12),
              Expanded(child: Text('正在读取继续学习任务…')),
            ],
          ),
        ),
      );
    }
    final LearningListEntry? entry = _continueLearningEntry;
    if (entry == null) {
      return V7CeramicCard(
        key: const Key('continue-learning-empty'),
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Row(
            children: <Widget>[
              const Icon(Icons.menu_book_outlined),
              const SizedBox(width: 10),
              const Expanded(child: Text('继续学习\n还没有未完成的学习任务。')),
              TextButton(
                key: const Key('home-open-learning-list'),
                // 查看清单函数打开统一管理页面，方便用户确认已完成任务。
                onPressed: () => unawaited(_openLearningList()),
                child: const Text('学习清单'),
              ),
            ],
          ),
        ),
      );
    }
    final double progress = entry.duration > Duration.zero
        ? (entry.position.inMicroseconds / entry.duration.inMicroseconds)
              .clamp(0, 1)
              .toDouble()
        : 0;
    return V7CeramicCard(
      key: const Key('continue-learning-card'),
      radius: 20,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          V7SectionHeader(
            title: '继续学习',
            icon: Icons.play_circle_outline_rounded,
            trailing: IconButton(
              key: const Key('home-open-learning-list'),
              tooltip: '查看学习清单',
              onPressed: () => unawaited(_openLearningList()),
              icon: const Icon(Icons.menu_book_outlined),
            ),
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              _buildCover(entry, tokens),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      entry.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall,
                    ),
                    Text(
                      'P${entry.partPageNumber} ${entry.partTitle}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: tokens.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (preferences?.showCoverProgress ?? true) ...[
            const SizedBox(height: 10),
            LinearProgressIndicator(
              value: progress,
              minHeight: 4,
              borderRadius: BorderRadius.circular(999),
            ),
          ],
          const SizedBox(height: 6),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            children: [
              Text(
                '${_formatPosition(entry.position)} / '
                '${_formatPosition(entry.duration)}',
                style: v7TabularFiguresStyle(
                  theme.textTheme.labelSmall,
                  enabled: preferences?.tabularTime ?? true,
                ),
              ),
              V7PrimaryButton(
                key: const Key('home-continue-learning'),
                onPressed: () => unawaited(_continueLearning(entry)),
                child: const Text('继续播放'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// 使用学习清单保存的封面，缺图时仍维持相同尺寸。
  Widget _buildCover(LearningListEntry entry, V7ThemeTokens tokens) {
    final placeholder = ColoredBox(
      color: tokens.surfaceSubtle,
      child: Icon(Icons.ondemand_video_outlined, color: tokens.textSecondary),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: SizedBox(
        width: 72,
        height: 44,
        child: entry.thumbnailUrl.trim().isEmpty
            ? placeholder
            : AppNetworkImage(
                imageUrl: entry.thumbnailUrl,
                imageVariant: .cover16x9,
                fit: BoxFit.cover,
                excludeFromSemantics: true,
                errorWidget: (_, _, _) => placeholder,
              ),
      ),
    );
  }

  /// 为首页添加随主题变化的背景，并复用应用级计时控制器保持专注状态。
  @override
  Widget build(BuildContext context) {
    return HomeThemeBackground(
      child: FocusDashboard(
        controller: FocusTimerScope.of(context),
        layoutService: widget.layoutService,
        workspace: widget.workspace,
        subscriptionService: widget.subscriptionService,
        onOpenVideo: widget.onSearchRequested,
        onOpenProfile: widget.onProfileRequested,
        onOpenNavigation: widget.onOpenNavigation,
        profileAvatarUrl: _homeSession.isActive
            ? _homeSession.account?.avatarUrl
            : null,
        onOpenStatistics: () => _openFocusStatistics(context),
        onOpenLinkedVideo: (FocusSession session) =>
            _openLinkedVideo(context, session),
        continueLearningCard: _buildContinueLearningCard(context),
        showContinueInWorkspaceHero: _continueLearningEntry != null,
        todayPendingCount: _todayPendingCount,
        betaLabel: _betaLabel,
        onOpenLearningList: () => unawaited(_openLearningList()),
      ),
    );
  }
}
