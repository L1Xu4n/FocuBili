import 'package:focubili/features/common/app_network_image.dart';
import '../../services/subscription_service.dart';
import '../subscriptions/subscription_updates_page.dart';
import '../subscriptions/subscription_home_card.dart';
import '../subscriptions/subscription_introduction.dart';
import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show SliverConstraints;

import '../../core/layout/adaptive_layout.dart';
import '../../core/router/app_router.dart';
import '../../core/theme/v7_palette.dart';
import '../../core/widgets/editable_card_board.dart';
import '../../core/widgets/v7_surface.dart';
import '../../services/dashboard_layout_service.dart';
import '../../services/visual_preferences_service.dart';
import '../../models/dashboard_layout.dart';
import '../shell/shell_destination.dart';
import 'home_collection_card.dart';
import '../../models/focus_session.dart';
import 'custom_focus_duration_dialog.dart';
import 'focus_do_not_disturb.dart';
import 'focus_interruption_dialog.dart';
import 'focus_storage_notice.dart';
import 'focus_timer_controller.dart';
import 'home_drawer_scroll_physics.dart';
import 'home_drawer_hero_depth.dart';

part 'focus_dashboard_home_layout.dart';
part 'focus_dashboard_home_cards.dart';

enum _HomeLayoutStatus { loading, ready, failed }

/// 首页专注台，提供目标、计时控制、今日汇总和最近本机记录。
class FocusDashboard extends StatefulWidget {
  /// 创建专注台，并接收打开视频、个人中心和统计页面的回调。
  const FocusDashboard({
    super.key,
    required this.controller,
    required this.onOpenVideo,
    required this.onOpenStatistics,
    this.onOpenProfile,
    this.onOpenNavigation,
    this.profileAvatarUrl,
    this.onOpenLinkedVideo,
    this.continueLearningCard,
    this.showContinueInWorkspaceHero = false,
    this.todayPendingCount,
    this.betaLabel,
    this.onOpenLearningList,
    this.layoutService,
    this.subscriptionService,
    this.workspace,
  });

  final FocusTimerController controller;
  final VoidCallback onOpenVideo;
  final VoidCallback onOpenStatistics;
  final VoidCallback? onOpenProfile;
  final VoidCallback? onOpenNavigation;

  /// 已确认登录账号的头像地址；为空时显示主题色人物图标。
  final String? profileAvatarUrl;
  final ValueChanged<FocusSession>? onOpenLinkedVideo;

  /// 首页传入的单条继续学习卡片；为空时保持原有专注首页布局。
  final Widget? continueLearningCard;
  final bool showContinueInWorkspaceHero;
  final int? todayPendingCount;
  final String? betaLabel;

  /// 打开完整学习清单的回调，由外层首页决定页面和本机服务实例。
  final VoidCallback? onOpenLearningList;

  /// 可注入的首页布局存储，业务服务和专注计时不受布局编辑影响。
  final DashboardLayoutService? layoutService;
  final SubscriptionService? subscriptionService;

  /// 主框架根据安全区域内的窗口判断工作台，确保首页与侧栏同步。
  final bool? workspace;

  /// 创建保存目标输入和预设时长选择的页面状态。
  @override
  State<FocusDashboard> createState() => _FocusDashboardState();
}

/// 管理专注台表单输入、确认弹窗和计时操作反馈。
class _FocusDashboardState extends State<FocusDashboard> {
  static const List<int> _presetMinutes = <int>[25, 45, 60];
  static const double _homeCardTopPadding = 12;
  static const double _homeCardBottomPadding = 32;

  final TextEditingController _goalController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  GlobalKey _homeBoardKey = GlobalKey(debugLabel: 'home-card-board');
  late final DashboardLayoutService _homeLayouts =
      widget.layoutService ?? DashboardLayoutService();
  late final SubscriptionService _subscriptions =
      widget.subscriptionService ?? SubscriptionService.instance;

  /// 刷新订阅入口和抽屉里的订阅卡片。
  void _subscriptionChanged() {
    if (mounted) setState(() {});
  }

  /// 接回已有订阅引导及启用后的布局同步。
  Widget _buildSubscriptionIntroduction() => SubscriptionIntroduction(
    service: _subscriptions,
    layoutService: _homeLayouts,
    onVisibilityChanged: (visible) {
      if (mounted && _showSubscriptionIntroduction != visible) {
        setState(() {
          _showSubscriptionIntroduction = visible;
          // 提示改变首屏高度，旧手势的起点不再对应当前抽屉范围。
          _homeScrollStartOffset = null;
        });
      }
    },
    onEnabled: () {
      if (mounted) {
        // 新容器从非编辑状态读取置顶布局，父页也必须同步退出旧编辑状态。
        // 原容器销毁不会回调 onEditingChanged；先停止它留下的滚动惯性。
        if (_scrollController.hasClients) {
          _scrollController.jumpTo(_scrollController.offset);
        }
        setState(() {
          _editingHomeCards = false;
          _homeScrollStartOffset = null;
          _homeBoardKey = GlobalKey(debugLabel: 'home-card-board');
        });
      }
    },
  );
  bool _showSubscriptionIntroduction = false;
  bool _editingHomeCards = false;
  bool _drawerEnabled = true;
  DashboardLayout? _homeLayout;
  _HomeLayoutStatus _homeLayoutStatus = _HomeLayoutStatus.loading;
  bool get _homeLayoutLoaded => _homeLayoutStatus == _HomeLayoutStatus.ready;

  bool _allAvailableCardsHidden(DashboardLayout? layout) {
    if (layout == null) return false;
    final available = _homeCardDefinitions(
      widget.controller.activeSession,
      widget.controller.lastFinishedSession,
    ).where((card) => card.available).toList();
    return available.isNotEmpty &&
        available.every((card) => layout.hidden.contains(card.id));
  }

  /// 编辑空抽屉时仍保留“添加卡片”；加载/暂不可用不代表用户全部隐藏。
  bool get _hasHomeDrawer =>
      _editingHomeCards ||
      (_drawerEnabled &&
          (!_homeLayoutLoaded || !_allAvailableCardsHidden(_homeLayout)));
  bool _restoringDrawer = false;
  bool _closingDrawer = false;
  bool get _canRestoreDrawer =>
      _homeLayoutLoaded && !_restoringDrawer && !_closingDrawer;

  bool get _usesHomeWorkspace =>
      widget.workspace ??
      AdaptiveLayout.usesWorkspace(MediaQuery.sizeOf(context));

  // 工作台默认展开今日学习，收起只是临时操作，不改变已保存的卡片。
  bool _desktopDockOpen = true;
  bool _desktopDockVisited = true;

  /// 临时展开或收起底部抽屉，保留用户的布局与滚动。
  void _toggleDesktopDock() {
    if (_desktopDockOpen) FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _desktopDockOpen = !_desktopDockOpen;
      _desktopDockVisited = true;
    });
  }

  /// 持久化关闭状态，保存失败时恢复原编辑和滚动状态。
  Future<void> _closeEmptyDrawer() async {
    if (!mounted || _closingDrawer) return;
    final wasEnabled = _drawerEnabled;
    final wasEditing = _editingHomeCards;
    final previousOffset = _scrollController.hasClients
        ? _scrollController.offset
        : 0.0;
    if (_scrollController.hasClients) _scrollController.jumpTo(0);
    setState(() {
      _closingDrawer = true;
      _drawerEnabled = false;
      _editingHomeCards = false;
      _homeScrollStartOffset = null;
    });
    try {
      await _homeLayouts.saveDrawerEnabled(false);
    } catch (_) {
      if (mounted) {
        if (!_allAvailableCardsHidden(_homeLayout)) {
          setState(() {
            _drawerEnabled = wasEnabled;
            _editingHomeCards = wasEditing;
            _homeBoardKey = GlobalKey(debugLabel: 'home-card-board');
          });
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && _scrollController.hasClients) {
              _scrollController.jumpTo(
                previousOffset.clamp(
                  0.0,
                  _scrollController.position.maxScrollExtent,
                ),
              );
            }
          });
        }
        _showMessage('抽屉设置保存失败，卡片配置未更改。');
      }
    } finally {
      if (mounted) setState(() => _closingDrawer = false);
    }
  }

  /// 恢复抽屉并进入编辑，保留已保存的卡片顺序。
  Future<void> _restoreDrawerForEditing() async {
    if (!_canRestoreDrawer) return;
    setState(() => _restoringDrawer = true);
    try {
      await _homeLayouts.saveDrawerEnabled(true);
      if (!mounted) return;
      setState(() {
        _drawerEnabled = true;
        _desktopDockOpen = true;
        _desktopDockVisited = true;
        _editingHomeCards = true;
        _homeScrollStartOffset = null;
        _homeBoardKey = GlobalKey(debugLabel: 'home-card-board');
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _scrollController.hasClients) {
          _scrollController.jumpTo(_scrollController.position.maxScrollExtent);
        }
      });
    } catch (_) {
      if (mounted) _showMessage('抽屉设置保存失败，请重试。');
    } finally {
      if (mounted) setState(() => _restoringDrawer = false);
    }
  }

  /// 手机端全隐藏后仍能用原入口恢复抽屉。
  Widget _drawerRecoveryButton() => IconButton(
    key: const Key('home-restore-drawer'),
    tooltip: '启用抽屉并编辑',
    constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
    onPressed: _restoringDrawer || _closingDrawer
        ? null
        : _restoreDrawerForEditing,
    icon: const Icon(Icons.view_agenda_outlined, size: 22),
  );

  /// 首次读取布局与抽屉开关，保留旧版默认显示。
  Future<void> _loadHomeLayout() async {
    try {
      final enabled = await _homeLayouts.loadDrawerEnabled();
      final layout = await _homeLayouts.load(
        'home',
        _homeCardDefinitions(
          widget.controller.activeSession,
          widget.controller.lastFinishedSession,
        ),
      );
      if (mounted) {
        setState(() {
          _drawerEnabled = enabled;
          _homeLayout = layout;
          _homeLayoutStatus = _HomeLayoutStatus.ready;
        });
      }
    } catch (_) {
      // 布局加载失败时仍显示原工作台，让卡片容器保留原有重试与错误反馈。
      if (mounted) {
        setState(() => _homeLayoutStatus = _HomeLayoutStatus.failed);
      }
    }
  }

  /// 成功保存最后一个可用卡片的隐藏后收起抽屉，不改隐藏集合或顺序。
  void _homeLayoutChanged(DashboardLayout layout) {
    if (!mounted) return;
    final becameEmpty =
        _homeLayoutLoaded &&
        _homeLayout != null &&
        !_allAvailableCardsHidden(_homeLayout) &&
        _allAvailableCardsHidden(layout);
    setState(() => _homeLayout = layout);
    if (becameEmpty) unawaited(_closeEmptyDrawer());
  }

  int _selectedMinutes = 25;
  double? _homeScrollStartOffset;
  double _homeDrawerExtent = 0;
  double _homeViewportHeight = 0;

  bool _fitsHomeDrawer(double viewportHeight) =>
      !_editingHomeCards && _homeDrawerExtent <= viewportHeight;

  bool get _canSnapHomeDrawer {
    // A responsive switch can briefly have both scroll views attached.
    if (_editingHomeCards || _scrollController.positions.length != 1) {
      return false;
    }
    final position = _scrollController.position;
    return position.hasViewportDimension &&
        _fitsHomeDrawer(position.viewportDimension);
  }

  /// 主框架首页保留订阅快捷入口，独立页面沿用原有显示规则。
  Widget _buildSubscriptionButton() => ListenableBuilder(
    listenable: _subscriptions,
    builder: (context, _) {
      final service = _subscriptions;
      final navigation = MainShellScope.maybeOf(context);
      if (!service.enabled && navigation == null) {
        return const SizedBox.shrink();
      }
      final unread = visibleSubscriptionUnread(
        context,
        service,
        focusActive: widget.controller.hasActiveSession,
      );
      const icon = Icon(Icons.rss_feed);
      return IconButton(
        key: const Key('home-subscription-button'),
        tooltip: unread > 0 ? '焦点订阅，$unread 条未读' : '焦点订阅',
        icon: unread > 0
            ? ExcludeSemantics(
                child: Badge.count(count: unread, child: icon),
              )
            : icon,
        onPressed: () {
          if (navigation != null) {
            navigation.selectDestination(ShellDestination.subscriptions);
          } else {
            unawaited(
              Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) => SubscriptionUpdatesPage(service: service),
                ),
              ),
            );
          }
        },
      );
    },
  );

  /// 监听目标文字变化，使开始按钮能立即更新可用状态。
  @override
  void initState() {
    super.initState();
    unawaited(_loadHomeLayout());
    _subscriptions.addListener(_subscriptionChanged);
    unawaited(_subscriptions.initialize());
    _goalController.addListener(_handleGoalChanged);
  }

  /// 目标输入变化时刷新开始按钮，不修改控制器中的活动计时。
  void _handleGoalChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  /// Only the outer scroll view participates; card lists keep their own gestures.
  bool _handleHomeScrollNotification(ScrollNotification notification) {
    if (_editingHomeCards || notification.depth != 0) return false;
    if (notification is ScrollStartNotification &&
        notification.dragDetails != null &&
        _scrollController.hasClients) {
      _homeScrollStartOffset = _scrollController.offset;
    } else if (notification is ScrollEndNotification) {
      _homeScrollStartOffset = null;
    }
    return false;
  }

  /// 编辑时停止首页吸附，并清理旧手势，防止长按拖动被自动滚动抢走。
  void _handleHomeEditingChanged(bool editing) {
    if (!mounted || editing == _editingHomeCards) return;
    _homeScrollStartOffset = null;
    if (editing && _scrollController.hasClients) {
      _scrollController.jumpTo(_scrollController.offset);
    }
    setState(() {
      _editingHomeCards = editing;
      if (editing && !_usesHomeWorkspace) {
        // 正在手机布局里编辑时旋转，不把未完成的操作藏进收起的侧边抽屉。
        _desktopDockOpen = true;
        _desktopDockVisited = true;
      }
    });
    if (!editing && _allAvailableCardsHidden(_homeLayout)) {
      unawaited(_closeEmptyDrawer());
    }
  }

  /// 使用当前目标和所选分钟数开始专注，并在失败时给出可读提示。
  Future<void> _startFocus() async {
    final bool started = await widget.controller.startFocus(
      goal: _goalController.text,
      duration: Duration(minutes: _selectedMinutes),
      startImmediately: true,
    );
    if (!mounted) {
      return;
    }
    if (!started) {
      _showMessage('请填写目标，并选择 1 到 180 分钟。');
      return;
    }
    await handleDoNotDisturbAfterFocusStart(context, widget.controller);
    if (!mounted) {
      return;
    }
    FocusScope.of(context).unfocus();
    final bool? openVideo = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) => AlertDialog(
        title: const Text('专注已开始'),
        content: const Text('换视频、换 P 不会中断计时；应用切至后台时会暂停。'),
        actions: <Widget>[
          TextButton(
            // 稍后打开函数保留正在计时的首页会话 Pin。
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('稍后'),
          ),
          FilledButton.icon(
            // 打开视频函数关闭说明并进入用户主动搜索页。
            onPressed: () => Navigator.of(dialogContext).pop(true),
            icon: const Icon(Icons.ondemand_video_rounded),
            label: const Text('打开视频'),
          ),
        ],
      ),
    );
    if (openVideo == true && mounted) {
      widget.onOpenVideo();
    }
  }

  /// 弹出自定义分钟输入框，只接受 1 到 180 的整数。
  Future<void> _selectCustomDuration() async {
    final int? result = await showCustomFocusDurationDialog(
      context,
      initialMinutes: _selectedMinutes,
    );
    if (result != null && mounted) {
      setState(() => _selectedMinutes = result);
    }
  }

  /// 询问用户是否提前结束，确认后由控制器保存实际专注时长。
  Future<void> _confirmEndFocus() async {
    final String? reason = await showFocusTerminationReasonDialog(context);
    if (reason != null) {
      await widget.controller.endFocusEarly(reason: reason);
    }
  }

  /// 手动暂停前显示鼓励，并在用户坚持时记录原因与可选提醒。
  Future<void> _pauseWithEncouragement() async {
    await showFocusInterruptionFlow(
      context,
      controller: widget.controller,
      kind: FocusInterruptionKind.manualPause,
    );
  }

  /// 恢复同一会话；最近观看书签仍可通过独立卡片打开。
  void _continueFocus(FocusSession session) {
    unawaited(widget.controller.resumeFocus());
  }

  /// 根据暂停业务原因返回首页 Pin 中的明确状态文字。
  String _activeStatusLabel(FocusSession session) {
    if (widget.controller.isInPauseGrace) return '思考缓冲';
    if (session.status == FocusSessionStatus.running) {
      return '正在专注';
    }
    return switch (session.pauseReason) {
      FocusPauseReason.awaitingVideo => '已暂停',
      FocusPauseReason.playback => '已暂停',
      FocusPauseReason.interruption => '专注被打断',
      FocusPauseReason.manual => '已暂停',
      null => '已暂停',
    };
  }

  /// 给当前专注延长五分钟，超过三小时上限时显示可读提示。
  Future<void> _extendFocus() async {
    final bool extended = await widget.controller.extendFocus(
      const Duration(minutes: 5),
    );
    if (mounted && !extended) {
      _showMessage('计划总时长最多为 180 分钟。');
    }
  }

  /// 在首页底部显示一次短提示，避免操作失败时静默无反馈。
  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  /// 把首页 Pin 保存的视频位置格式化为“视频时间点 12:34”一类的可读文字。
  String _formatVideoPosition(Duration duration) {
    final int totalSeconds = duration.inSeconds.clamp(0, 24 * 60 * 60);
    final int hours = totalSeconds ~/ 3600;
    final int minutes = (totalSeconds % 3600) ~/ 60;
    final int seconds = totalSeconds % 60;
    if (hours > 0) {
      return '$hours:${minutes.toString().padLeft(2, '0')}:'
          '${seconds.toString().padLeft(2, '0')}';
    }
    return '${minutes.toString().padLeft(2, '0')}:'
        '${seconds.toString().padLeft(2, '0')}';
  }

  /// 把历史时间转换为紧凑的月日与时分，避免列表堆叠完整时间戳。
  String _formatRecordedAt(DateTime? value) {
    if (value == null) {
      return '--';
    }
    final DateTime local = value.toLocal();
    return '${local.month}月${local.day}日 '
        '${local.hour.toString().padLeft(2, '0')}:'
        '${local.minute.toString().padLeft(2, '0')}';
  }

  /// 创建目标输入、时长快捷选项和开始按钮组成的空闲卡片。
  Widget _buildReadyCard(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final bool canStart = _goalController.text.trim().isNotEmpty;
    final bool customSelected = !_presetMinutes.contains(_selectedMinutes);
    return Card(
      key: const Key('focus-ready-card'),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text('准备专注', style: theme.textTheme.headlineSmall),
            const SizedBox(height: 6),
            Text('先写下这段时间唯一要完成的事。', style: theme.textTheme.bodyMedium),
            const SizedBox(height: 18),
            TextField(
              key: const Key('focus-goal-field'),
              controller: _goalController,
              maxLength: FocusTimerController.maximumGoalCharacters,
              textInputAction: TextInputAction.done,
              decoration: const InputDecoration(
                labelText: '专注目标',
                hintText: '例如：看完高数第三章',
                prefixIcon: Icon(Icons.flag_outlined),
              ),
            ),
            const SizedBox(height: 8),
            Text('计划时长', style: theme.textTheme.titleMedium),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                ..._presetMinutes.map(
                  (int minutes) => ChoiceChip(
                    key: Key('focus-duration-$minutes'),
                    label: Text('$minutes 分钟'),
                    selected: _selectedMinutes == minutes,
                    // 预设时长选择函数只更新表单，不会自动开始计时。
                    onSelected: (_) =>
                        setState(() => _selectedMinutes = minutes),
                  ),
                ),
                ChoiceChip(
                  key: const Key('focus-duration-custom'),
                  label: Text(customSelected ? '$_selectedMinutes 分钟' : '自定义'),
                  selected: customSelected,
                  // 自定义时长函数打开分钟输入弹窗。
                  onSelected: (_) => unawaited(_selectCustomDuration()),
                ),
              ],
            ),
            const SizedBox(height: 20),
            FilledButton.icon(
              key: const Key('start-focus-button'),
              // 开始按钮函数验证表单后创建应用级专注记录。
              onPressed: canStart ? () => unawaited(_startFocus()) : null,
              icon: const Icon(Icons.timer_rounded),
              label: const Text('开始专注'),
            ),
            const SizedBox(height: 6),
            TextButton.icon(
              key: const Key('open-video-without-focus'),
              // 直接打开函数允许用户暂时不计时，仍保持首页没有推荐流的主动入口。
              onPressed: widget.onOpenVideo,
              icon: const Icon(Icons.search_rounded),
              label: const Text('打开视频'),
            ),
          ],
        ),
      ),
    );
  }

  /// 创建进行中或暂停中的大号倒计时、进度条和控制按钮。
  Widget _buildActiveCard(BuildContext context, FocusSession session) {
    final ThemeData theme = Theme.of(context);
    final bool paused = session.status == FocusSessionStatus.paused;
    final String statusLabel = _activeStatusLabel(session);
    return Card(
      key: const Key('active-focus-card'),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(
                  paused ? Icons.pause_circle_outline : Icons.adjust_rounded,
                  color: paused ? theme.colorScheme.tertiary : Colors.green,
                ),
                const SizedBox(width: 8),
                Text(statusLabel),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              session.goal,
              key: const Key('active-focus-goal'),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 18),
            Text(
              focusNavigationTime(widget.controller),
              key: const Key('focus-countdown'),
              textAlign: TextAlign.center,
              style: v7TabularFiguresStyle(
                theme.textTheme.displayMedium?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
                enabled:
                    VisualPreferencesScope.maybeOf(
                      context,
                    )?.preferences.tabularTime ??
                    true,
              ),
            ),
            const SizedBox(height: 12),
            LinearProgressIndicator(
              key: const Key('focus-progress'),
              value: widget.controller.progress,
              minHeight: 8,
              borderRadius: BorderRadius.circular(999),
            ),
            if (session.latestInterruptionReason != null) ...<Widget>[
              const SizedBox(height: 10),
              Text(
                '上次打断：${session.latestInterruptionReason}',
                key: const Key('focus-last-interruption-reason'),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.tertiary,
                ),
              ),
            ],
            if (session.hasVideoAssociation) ...<Widget>[
              const SizedBox(height: 14),
              InkWell(
                key: const Key('focus-linked-video-pin'),
                borderRadius: BorderRadius.circular(12),
                // Pin 点击函数直接恢复关联视频与最后播放位置。
                onTap: widget.onOpenLinkedVideo == null
                    ? null
                    : () => widget.onOpenLinkedVideo!(session),
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      Text(
                        session.sourceVideoTitle ?? '关联视频',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall,
                      ),
                      Text(
                        'P${session.sourcePartPageNumber ?? 1} '
                        '${session.sourcePartTitle ?? ''}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall,
                      ),
                      const SizedBox(height: 8),
                      const Text('上次看到'),
                      Text(
                        '视频时间点 ${_formatVideoPosition(session.sourcePosition)}',
                        key: const Key('focus-last-seen-position'),
                        style: theme.textTheme.bodySmall,
                      ),
                      const SizedBox(height: 6),
                      if (session.sourceFramePath != null &&
                          File(session.sourceFramePath!).existsSync())
                        ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: AspectRatio(
                            aspectRatio: 16 / 9,
                            child: Image.file(
                              File(session.sourceFramePath!),
                              fit: BoxFit.cover,
                              errorBuilder: (_, _, _) => const ColoredBox(
                                color: Colors.black26,
                                child: Center(
                                  child: Icon(Icons.broken_image_outlined),
                                ),
                              ),
                            ),
                          ),
                        )
                      else
                        const AspectRatio(
                          aspectRatio: 16 / 9,
                          child: ColoredBox(
                            color: Colors.black26,
                            child: Center(
                              child: Icon(Icons.ondemand_video_rounded),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
            const SizedBox(height: 18),
            Row(
              children: <Widget>[
                Expanded(
                  child: FilledButton.icon(
                    key: Key(
                      paused ? 'resume-focus-button' : 'pause-focus-button',
                    ),
                    // 暂停或继续函数由当前状态选择唯一合法的控制器操作。
                    onPressed: () => paused
                        ? _continueFocus(session)
                        : unawaited(_pauseWithEncouragement()),
                    icon: Icon(
                      paused ? Icons.play_arrow_rounded : Icons.pause_rounded,
                    ),
                    label: Text(paused ? '继续' : '暂停'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    key: const Key('end-focus-button'),
                    // 结束函数先弹出确认，避免误触丢失正在进行的状态。
                    onPressed: () => unawaited(_confirmEndFocus()),
                    icon: const Icon(Icons.stop_rounded),
                    label: const Text('结束'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              key: const Key('extend-focus-button'),
              // 续时按钮函数在允许范围内给当前专注增加五分钟。
              onPressed: () => unawaited(_extendFocus()),
              icon: const Icon(Icons.more_time_rounded),
              label: const Text('+5 分钟'),
            ),
          ],
        ),
      ),
    );
  }

  /// 创建最近一次完成或提前结束的结果提示卡片。
  Widget _buildFinishedCard(BuildContext context, FocusSession session) {
    final bool completed = session.status == FocusSessionStatus.completed;
    return Card(
      key: const Key('focus-finished-card'),
      child: ListTile(
        contentPadding: const EdgeInsets.fromLTRB(18, 10, 8, 10),
        leading: CircleAvatar(
          child: Icon(completed ? Icons.check_rounded : Icons.stop_rounded),
        ),
        title: Text(completed ? '专注完成' : '已提前结束'),
        subtitle: Text(
          '${session.goal}\n实际专注 ${session.accumulatedFocusDuration.inMinutes} 分钟',
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        trailing: IconButton(
          // 关闭结果函数仅隐藏提示，历史记录仍保存在本机。
          onPressed: widget.controller.dismissLastFinishedSession,
          icon: const Icon(Icons.close_rounded),
          tooltip: '关闭',
        ),
      ),
    );
  }

  /// 创建今日专注分钟和正常完成次数的轻量汇总卡片。
  Widget _buildTodaySummary(
    BuildContext context, {
    bool allowNavigation = true,
  }) {
    final ThemeData theme = Theme.of(context);
    final metrics = Padding(
      padding: const EdgeInsets.all(18),
      child: Row(
        children: <Widget>[
          Expanded(
            child: _FocusMetric(
              label: '今日专注',
              value: '${widget.controller.todayFocusedDuration().inMinutes}',
              unit: '分钟',
            ),
          ),
          SizedBox(
            height: 46,
            child: VerticalDivider(color: theme.colorScheme.outlineVariant),
          ),
          Expanded(
            child: _FocusMetric(
              label: '按时完成',
              value: '${widget.controller.todayCompletedCount()}',
              unit: '次',
            ),
          ),
        ],
      ),
    );
    return Card(
      key: const Key('focus-today-summary'),
      clipBehavior: Clip.antiAlias,
      child: allowNavigation
          ? Tooltip(
              message: '查看专注统计',
              child: Semantics(
                button: true,
                child: InkWell(
                  key: const Key('focus-today-summary-open-statistics'),
                  onTap: widget.onOpenStatistics,
                  child: metrics,
                ),
              ),
            )
          : metrics,
    );
  }

  /// 创建最多五条最近专注记录，空历史时显示本机保存说明。
  Widget _buildRecentHistory(BuildContext context) {
    final List<FocusSession> recent = widget.controller.history
        .take(5)
        .toList(growable: false);
    return Card(
      key: const Key('focus-recent-history'),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            const Padding(
              padding: EdgeInsets.fromLTRB(18, 10, 18, 8),
              child: Text(
                '最近记录',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
              ),
            ),
            if (recent.isEmpty)
              const Padding(
                padding: EdgeInsets.fromLTRB(18, 4, 18, 14),
                child: Text('完成或结束一次专注后，记录会保存在当前设备。'),
              )
            else
              ...recent.map(
                (FocusSession session) => ListTile(
                  leading: Icon(
                    session.status == FocusSessionStatus.completed
                        ? Icons.check_circle_outline_rounded
                        : Icons.timelapse_rounded,
                  ),
                  title: Text(
                    session.goal,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    '${_formatRecordedAt(session.finishedAt)} · '
                    '${session.accumulatedFocusDuration.inMinutes} 分钟',
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// 创建专注台完整滚动页面，并随控制器每秒更新活动倒计时和统计。
  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (BuildContext context, Widget? child) {
        final FocusSession? activeSession = widget.controller.activeSession;
        final FocusSession? finishedSession =
            widget.controller.lastFinishedSession;
        final bool useHomeHero =
            widget.onOpenNavigation != null || widget.onOpenProfile != null;
        if (useHomeHero && _usesHomeWorkspace) {
          if (_homeLayoutStatus == _HomeLayoutStatus.loading) {
            // 首次读取偏好时不要闪现可能已关闭的工作台和卡片。
            return const SizedBox.expand();
          }
          return _hasHomeDrawer
              ? _buildDesktopDock(context, activeSession, finishedSession)
              : _buildMinimalWorkspaceHome(context);
        }
        return LayoutBuilder(
          builder: (context, constraints) => _buildScrollDashboard(
            context,
            constraints.biggest,
            useHomeHero,
            activeSession,
            finishedSession,
          ),
        );
      },
    );
  }

  /// 组合手机欢迎区、纵向抽屉和独立专注页的滚动内容。
  Widget _buildScrollDashboard(
    BuildContext context,
    Size viewport,
    bool useHomeHero,
    FocusSession? activeSession,
    FocusSession? finishedSession,
  ) {
    final heroHeight = useHomeHero ? _homeHeroHeight(context, viewport) : 0.0;
    final hasDrawer = useHomeHero && _hasHomeDrawer;
    final drawerExtent = heroHeight + _homeCardTopPadding;
    if (_homeDrawerExtent != drawerExtent ||
        _homeViewportHeight != viewport.height ||
        !hasDrawer) {
      _homeScrollStartOffset = null;
    }
    _homeDrawerExtent = drawerExtent;
    _homeViewportHeight = viewport.height;
    final behavior = ScrollConfiguration.of(context);
    return NotificationListener<ScrollNotification>(
      onNotification: _handleHomeScrollNotification,
      child: CustomScrollView(
        controller: _scrollController,
        dragStartBehavior: hasDrawer
            ? DragStartBehavior.down
            : DragStartBehavior.start,
        // Only this scroll view adds mouse dragging. Native wheel and
        // nested scrollables keep their existing behavior.
        scrollBehavior: hasDrawer
            ? behavior.copyWith(
                dragDevices: {...behavior.dragDevices, PointerDeviceKind.mouse},
              )
            : null,
        physics: hasDrawer
            ? HomeDrawerScrollPhysics(
                cardOffset: () => _homeDrawerExtent,
                gestureStart: () => _homeScrollStartOffset,
                enabled: () => _canSnapHomeDrawer,
              )
            : null,
        slivers: <Widget>[
          if (useHomeHero)
            _buildHomeHero(
              context,
              heroHeight,
              viewport.width,
              animateDepth: hasDrawer && _fitsHomeDrawer(viewport.height),
            ),
          if (hasDrawer)
            _buildHomeCardsSliver(context, activeSession, finishedSession)
          else if (!useHomeHero) ...<Widget>[
            SliverAppBar.large(
              title: const Text('焦点哔哩'),
              actions: <Widget>[
                _buildSubscriptionButton(),
                if (widget.onOpenLearningList != null)
                  IconButton(
                    key: const Key('open-learning-list'),
                    // 学习清单按钮函数由首页打开完整任务管理页面。
                    onPressed: widget.onOpenLearningList,
                    icon: const Icon(Icons.menu_book_rounded),
                    tooltip: '学习清单',
                  ),
                IconButton(
                  key: const Key('open-focus-statistics'),
                  // 统计按钮函数打开本机专注看板与统一记录管理页。
                  onPressed: widget.onOpenStatistics,
                  icon: const Icon(Icons.insights_rounded),
                  tooltip: '专注数据',
                ),
                IconButton(
                  // 顶部打开视频函数直接切换到搜索页。
                  onPressed: widget.onOpenVideo,
                  icon: const Icon(Icons.search_rounded),
                  tooltip: '打开视频',
                ),
              ],
            ),
            _buildCardsSliver(context, activeSession, finishedSession),
          ],
        ],
      ),
    );
  }

  /// 释放目标输入控制器，离开应用后不再保留文本监听。
  @override
  void dispose() {
    _subscriptions.removeListener(_subscriptionChanged);
    _goalController
      ..removeListener(_handleGoalChanged)
      ..dispose();
    _scrollController.dispose();
    super.dispose();
  }
}

/// 在今日汇总卡中显示一个带单位的专注指标。
class _FocusMetric extends StatelessWidget {
  /// 创建单项指标文字，数值保持突出但不引入排行榜压力。
  const _FocusMetric({
    required this.label,
    required this.value,
    required this.unit,
  });

  final String label;
  final String value;
  final String unit;

  /// 创建指标标题、数值和单位的垂直布局。
  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Column(
      children: <Widget>[
        Text(label, style: theme.textTheme.bodyMedium),
        const SizedBox(height: 4),
        Text.rich(
          TextSpan(
            children: <InlineSpan>[
              TextSpan(
                text: value,
                style: theme.textTheme.headlineMedium?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
              TextSpan(text: ' $unit'),
            ],
          ),
        ),
      ],
    );
  }
}
