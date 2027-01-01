import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/layout/adaptive_layout.dart';
import '../../core/router/app_router.dart';
import '../../core/theme/v7_palette.dart';
import '../../core/widgets/v7_surface.dart';
import '../../services/bilibili_auth_service.dart';
import '../../services/subscription_service.dart';
import '../../services/visual_preferences_service.dart';
import '../focus/focus_timer_scope.dart';
import '../home/home_page.dart';
import '../learning/learning_list_page.dart';
import '../profile/profile_page.dart';
import '../search/search_page.dart';
import '../subscriptions/subscription_updates_page.dart';
import 'global_navigation_drawer.dart';
import 'shell_destination.dart';

export 'shell_destination.dart' show MainShellScope, ShellDestination;

/// 持有五个一级页面、宽屏侧栏和手机全局导航。
class MainShell extends StatefulWidget {
  /// 测试可注入订阅服务，应用使用现有的共享实例。
  const MainShell({super.key, this.subscriptionService});

  final SubscriptionService? subscriptionService;

  /// 创建主框架的导航与页面状态。
  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell>
    with SingleTickerProviderStateMixin {
  late final AnimationController _navigationController;
  final _scaffoldKey = GlobalKey<ScaffoldState>();
  late final SubscriptionService _subscriptions =
      widget.subscriptionService ?? SubscriptionService.instance;
  final Set<ShellDestination> _mountedDestinations = {
    ShellDestination.home,
    ShellDestination.search,
    ShellDestination.profile,
  };
  ShellDestination _current = ShellDestination.home;
  ShellDestination? _transitionFrom;
  ShellDestination? _transitionTo;
  LocalHistoryEntry? _destinationHistory;
  int _homeRefreshGeneration = 0;
  BilibiliSessionState _session = const BilibiliSessionState.signedOut();

  /// 过渡开始时即公布导航选中项。
  ShellDestination get _selected => _transitionTo ?? _current;

  /// 初始化原有的手机一级切页动画。
  @override
  void initState() {
    super.initState();
    _navigationController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 360),
    )..addStatusListener(_handleNavigationStatus);
  }

  /// 按实际横向窗口判断工作台，键盘弹出时维持同一个框架。
  bool _usesWorkspace(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final padding = MediaQuery.viewPaddingOf(context);
    return AdaptiveLayout.usesWorkspace(size) &&
        AdaptiveLayout.usesWorkspace(
          Size(size.width - padding.horizontal, size.height - padding.top),
        );
  }

  /// 窗口切换为工作台时取消页内返回箭头，保留系统返回。
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final history = _destinationHistory;
    if (history != null &&
        history.impliesAppBarDismissal == _usesWorkspace(context)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _updateDestinationHistory(_selected);
      });
    }
  }

  /// 将非首页作为一条本地返回记录，和抽屉共用当前路由的返回栈。
  void _updateDestinationHistory(ShellDestination destination) {
    final history = _destinationHistory;
    if (destination == ShellDestination.home) {
      _destinationHistory = null;
      history?.remove();
      return;
    }
    final showBackButton = !_usesWorkspace(context);
    if (history?.impliesAppBarDismissal == showBackButton) return;
    final route = ModalRoute.of(context);
    if (route == null) return;
    _destinationHistory = null;
    history?.remove();
    final nextHistory = LocalHistoryEntry(
      impliesAppBarDismissal: showBackButton,
      onRemove: _onDestinationBack,
    );
    _destinationHistory = nextHistory;
    route.addLocalHistoryEntry(nextHistory);
  }

  /// 系统消费一级页返回记录时切回首页。
  void _onDestinationBack() {
    if (_destinationHistory == null) return;
    _destinationHistory = null;
    if (mounted) _selectDestination(ShellDestination.home);
  }

  /// 首次选择时挂载页面，之后保留页面、滚动和表单状态。
  void _selectDestination(ShellDestination destination) {
    _closeNavigationDrawer();
    final previous = _selected;
    if (destination == previous) return;
    FocusManager.instance.primaryFocus?.unfocus();
    _updateDestinationHistory(destination);
    final animate =
        !_usesWorkspace(context) && !MediaQuery.disableAnimationsOf(context);
    _navigationController.stop();
    setState(() {
      _mountedDestinations.add(destination);
      if (destination == ShellDestination.home) _homeRefreshGeneration++;
      _current = animate ? previous : destination;
      _transitionFrom = animate ? previous : null;
      _transitionTo = animate ? destination : null;
    });
    if (animate) unawaited(_navigationController.forward(from: 0));
  }

  /// 提交动画目标页，让原页面恢复到离屏状态。
  void _handleNavigationStatus(AnimationStatus status) {
    final target = _transitionTo;
    if (status != AnimationStatus.completed || !mounted || target == null) {
      return;
    }
    setState(() {
      _current = target;
      _transitionFrom = null;
      _transitionTo = null;
    });
  }

  /// 从首页搜索按钮直接切换到搜索。
  void _openSearch() => _selectDestination(ShellDestination.search);

  /// 一级页面的显式返回按钮回到首页。
  void _openHome() => _selectDestination(ShellDestination.home);

  /// 关闭键盘并打开手机右侧导航抽屉。
  void _openNavigationDrawer() {
    if (_usesWorkspace(context)) return;
    FocusManager.instance.primaryFocus?.unfocus();
    _scaffoldKey.currentState?.openEndDrawer();
  }

  /// 关闭右侧导航抽屉，留在当前一级页。
  void _closeNavigationDrawer() => _scaffoldKey.currentState?.closeEndDrawer();

  /// 关闭抽屉后打开应用设置，返回时仍在原来的一级页。
  void _openSettings() {
    _closeNavigationDrawer();
    unawaited(
      Navigator.of(context).pushNamed<void>(AppRoutes.personalizationSettings),
    );
  }

  /// 复用首页已经读取的账号信息，避免打开导航时重复查询。
  void _updateAccount(BilibiliSessionState session) {
    if (_session != session) setState(() => _session = session);
  }

  /// 只为已访问的目的地构造对应页面。
  Widget _buildPage(ShellDestination destination, bool workspace) =>
      switch (destination) {
        ShellDestination.home => HomePage(
          workspace: workspace,
          onSearchRequested: _openSearch,
          onOpenNavigation: _openNavigationDrawer,
          onSessionChanged: _updateAccount,
          refreshGeneration: _homeRefreshGeneration,
          subscriptionService: _subscriptions,
        ),
        ShellDestination.search => SearchPage(
          onBackRequested: workspace ? null : _openHome,
        ),
        ShellDestination.learning => LearningListPage(
          initialViewMode: LearningListViewMode.today,
          embeddedInShell: workspace,
          onOpenNavigation: workspace ? null : _openNavigationDrawer,
        ),
        ShellDestination.subscriptions => SubscriptionUpdatesPage(
          service: _subscriptions,
          embeddedInShell: workspace,
        ),
        ShellDestination.profile => ProfilePage(
          onBackRequested: workspace ? null : _openHome,
        ),
      };

  /// 仅绘制起点和终点，其余页面保留状态并暂停键盘输入与动画。
  Widget _buildPageLayer(
    ShellDestination destination,
    Widget page, {
    required double width,
    required bool animate,
  }) {
    final from = _transitionFrom;
    final to = _transitionTo;
    final transitioning = animate && from != null && to != null;
    final visible =
        destination == _selected || (transitioning && destination == from);
    double offset = 0;
    if (transitioning) {
      final progress = Curves.easeOutCubic.transform(
        _navigationController.value,
      );
      final direction = to.index > from.index ? 1 : -1;
      offset =
          (destination == to ? 1 - progress : -progress) * direction * width;
    }
    return Positioned.fill(
      key: ValueKey(destination),
      child: Offstage(
        offstage: !visible,
        child: ExcludeFocus(
          excluding: destination != _selected,
          child: TickerMode(
            enabled: visible,
            child: Transform.translate(offset: Offset(offset, 0), child: page),
          ),
        ),
      ),
    );
  }

  /// 创建五个常用目的地与始终可达的底部设置入口。
  Widget _buildWorkspaceRail(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = V7ThemeTokens.of(context);
    final focus = FocusTimerScope.of(context);
    final desktop = AdaptiveLayout.isDesktopPlatform(theme.platform);
    const subscriptionKey = Key('workspace-navigation-open-subscription');
    return ListenableBuilder(
      listenable: Listenable.merge([_subscriptions, focus]),
      builder: (context, _) {
        final unread = visibleSubscriptionUnread(
          context,
          _subscriptions,
          focusActive: focus.hasActiveSession,
        );
        final tabular =
            VisualPreferencesScope.maybeOf(context)?.preferences.tabularTime ??
            true;
        return SizedBox(
          key: const Key('workspace-navigation-rail'),
          width: AdaptiveLayout.workspaceNavigationWidth(theme.platform),
          child: Material(
            color: tokens.railBg,
            child: SafeArea(
              top: false,
              left: false,
              right: false,
              minimum: const EdgeInsets.fromLTRB(6, 8, 6, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: SingleChildScrollView(
                      primary: false,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Center(child: _buildWorkspaceLogo(context)),
                          const SizedBox(height: 8),
                          for (final destination in ShellDestination.values)
                            _buildRailAction(
                              context,
                              key: destination == ShellDestination.subscriptions
                                  ? subscriptionKey
                                  : Key(
                                      'workspace-navigation-${destination.name}',
                                    ),
                              icon: destination.icon,
                              label: destination.label,
                              selected: destination == _selected,
                              unread:
                                  destination == ShellDestination.subscriptions
                                  ? unread
                                  : 0,
                              minHeight: desktop ? 44 : 50,
                              onTap: () => _selectDestination(destination),
                            ),
                        ],
                      ),
                    ),
                  ),
                  if (focus.hasActiveSession)
                    Center(
                      child: Tooltip(
                        message: focus.isInPauseGrace ? '思考缓冲' : '专注护航中',
                        child: DecoratedBox(
                          key: const Key('workspace-focus-timer'),
                          decoration: BoxDecoration(
                            color: tokens.accentSoft,
                            borderRadius: BorderRadius.circular(99),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 4,
                            ),
                            child: Text(
                              focusNavigationTime(focus),
                              style: v7TabularFiguresStyle(
                                theme.textTheme.labelSmall?.copyWith(
                                  color: tokens.accentText,
                                ),
                                enabled: tabular,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  _buildRailAction(
                    context,
                    key: const Key('workspace-navigation-open-settings'),
                    icon: Icons.settings_outlined,
                    label: '设置',
                    minHeight: desktop ? 44 : 48,
                    onTap: _openSettings,
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  /// 保留品牌图标通往关于页面的入口。
  Widget _buildWorkspaceLogo(BuildContext context) => IconButton(
    key: const Key('workspace-navigation-open-about'),
    tooltip: '关于焦点哔哩',
    onPressed: () => Navigator.of(context).pushNamed(AppRoutes.about),
    icon: ClipRRect(
      borderRadius: BorderRadius.circular(9),
      child: Image.asset(
        'assets/icon/focubili_icon.png',
        width: 34,
        height: 34,
      ),
    ),
  );

  /// 创建支持鼠标、键盘和读屏的侧栏按钮。
  Widget _buildRailAction(
    BuildContext context, {
    required Key key,
    required IconData icon,
    required String label,
    required double minHeight,
    required VoidCallback onTap,
    bool selected = false,
    int unread = 0,
  }) {
    final tokens = V7ThemeTokens.of(context);
    final foreground = selected ? tokens.accentText : tokens.textSecondary;
    final radius = BorderRadius.circular(11);
    final glyph = Icon(icon, size: 20, color: foreground);
    return Padding(
      padding: const EdgeInsets.only(bottom: 3),
      child: Semantics(
        selected: selected,
        child: Ink(
          decoration: BoxDecoration(
            color: selected ? tokens.accentSoft : Colors.transparent,
            borderRadius: radius,
          ),
          child: InkWell(
            key: key,
            borderRadius: radius,
            onTap: onTap,
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: minHeight),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ExcludeSemantics(
                      child: unread > 0
                          ? Badge.count(count: unread, child: glyph)
                          : glyph,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      label,
                      textAlign: TextAlign.center,
                      semanticsLabel: unread > 0 ? '$label，$unread 条未读' : null,
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: foreground,
                        fontWeight: selected
                            ? FontWeight.w600
                            : FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 手机底部始终露出五个一级目的地，抽屉继续承担设置和账号入口。
  Widget _buildMobileBottomNav(BuildContext context) {
    final focus = FocusTimerScope.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([_subscriptions, focus]),
      builder: (context, _) {
        final unread = visibleSubscriptionUnread(
          context,
          _subscriptions,
          focusActive: focus.hasActiveSession,
        );
        return NavigationBar(
          key: const Key('mobile-bottom-nav'),
          selectedIndex: _selected.index,
          onDestinationSelected: (index) =>
              _selectDestination(ShellDestination.values[index]),
          destinations: [
            for (final destination in ShellDestination.values)
              NavigationDestination(
                key: Key('mobile-bottom-nav-${destination.name}'),
                icon: _mobileNavIcon(destination, unread),
                selectedIcon: _mobileNavIcon(destination, unread),
                label: destination == ShellDestination.subscriptions
                    ? '订阅'
                    : destination.label,
                tooltip: destination.label,
              ),
          ],
        );
      },
    );
  }

  /// 订阅未读只出现在底部导航图标上，避免和抽屉徽标抢同一条文案。
  Widget _mobileNavIcon(ShellDestination destination, int unread) {
    final icon = Icon(
      destination.icon,
      semanticLabel: destination == ShellDestination.subscriptions && unread > 0
          ? '${destination.label}，$unread 条未读'
          : destination.label,
    );
    if (destination != ShellDestination.subscriptions || unread <= 0) {
      return icon;
    }
    return Badge.count(count: unread, child: icon);
  }

  /// 始终使用同一页面堆栈，旋转和切换输入方式时也保留页面状态。
  @override
  Widget build(BuildContext context) {
    final workspace = _usesWorkspace(context);
    final tokens = V7ThemeTokens.of(context);
    final pages = {
      for (final destination in _mountedDestinations)
        destination: _buildPage(destination, workspace),
    };
    return MainShellScope(
      openNavigationDrawer: _openNavigationDrawer,
      selectDestination: _selectDestination,
      openSettings: _openSettings,
      child: Scaffold(
        key: _scaffoldKey,
        backgroundColor: tokens.bg,
        endDrawer: workspace
            ? null
            : GlobalNavigationDrawer(
                key: const Key('mobile-nav-drawer'),
                selected: _selected,
                session: _session,
                subscription: _subscriptions,
                onSelect: _selectDestination,
                onClose: _closeNavigationDrawer,
                onSettings: _openSettings,
              ),
        bottomNavigationBar: workspace ? null : _buildMobileBottomNav(context),
        body: SafeArea(
          bottom: false,
          child: LayoutBuilder(
            builder: (context, constraints) => Row(
              children: [
                if (workspace) ...[
                  _buildWorkspaceRail(context),
                  VerticalDivider(width: 1, color: tokens.border),
                ],
                Expanded(
                  key: const ValueKey('shell-content'),
                  child: ClipRect(
                    child: AnimatedBuilder(
                      animation: _navigationController,
                      builder: (context, _) => Stack(
                        fit: StackFit.expand,
                        children: [
                          for (final entry in pages.entries)
                            _buildPageLayer(
                              entry.key,
                              entry.value,
                              width: constraints.maxWidth,
                              animate: !workspace,
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 释放动画和属于主框架的返回记录。
  @override
  void dispose() {
    final history = _destinationHistory;
    _destinationHistory = null;
    history?.remove();
    _navigationController.dispose();
    super.dispose();
  }
}
