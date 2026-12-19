import 'dart:io';

import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';

import '../../core/theme/app_theme.dart';
import '../../core/theme/focus_design.dart';
import '../../core/widgets/focus_hover.dart';
import '../../platform/app_platform.dart';
import 'focus_navigation_rail.dart';
import 'title_bar_tabs.dart';
import 'title_bar_tabs_switcher.dart';
import 'desktop_motion.dart';
import 'desktop_search_overlay.dart';
import 'workspace_navigation.dart';

/// 应用字标资源：标题栏与关于页共用同一张图。
const String kAppWordmarkAsset = 'assets/brand/focubili_wordmark.png';

/// 标题栏的两种形态：跟随应用主题，或跟随播放器的固定深色。
enum DesktopTitleBarTone {
  /// 浅色/深色跟随应用主题，显示品牌、搜索与窗口按钮。
  app,

  /// 播放器专用的深色标题栏：左边「回到主界面」，右边窗口按钮，
  /// 和官方客户端的播放窗口一致。
  player,
}

/// 当前标题栏形态；播放器页面在挂载时切到 player，退出时切回 app。
final ValueNotifier<DesktopTitleBarTone> desktopTitleBarTone =
    ValueNotifier<DesktopTitleBarTone>(DesktopTitleBarTone.app);

/// 播放器标题栏的内容与动作。
///
/// 官方客户端的播放窗口把「回到主界面 / 上一页 / 下一页 / 标题 /
/// 固定最前 / 画中画 / 菜单」放在常驻的深色窗口标题栏里，而不是画在视频上。
/// 本项目把「固定最前」换成自己的专注按钮，其余沿用项目已有能力。
class DesktopPlayerChrome {
  const DesktopPlayerChrome({
    required this.title,
    this.canGoBack = false,
    this.canGoForward = false,
    this.onHome,
    this.onBack,
    this.onForward,
    this.onFocus,
    this.onPictureInPicture,
    this.onMenu,
    this.onListening,
    this.audioOnly = false,
  });

  final String title;
  final bool canGoBack;
  final bool canGoForward;
  final VoidCallback? onHome;
  final VoidCallback? onBack;
  final VoidCallback? onForward;
  final VoidCallback? onFocus;
  final VoidCallback? onPictureInPicture;
  final VoidCallback? onMenu;

  /// 切换「听视频（省流）」；null 表示当前播放器不支持。
  final VoidCallback? onListening;

  /// 当前是否处于只听音频的状态（用于图标状态）。
  final bool audioOnly;
}

/// 当前播放器标题栏内容；播放页挂载时填充，退出时清空。
final ValueNotifier<DesktopPlayerChrome?> desktopPlayerChrome =
    ValueNotifier<DesktopPlayerChrome?>(null);

/// 根导航器路由栈变化序号。
///
/// 标题栏不在 Navigator 内部，无法通过 `ModalRoute.of` 判断能否返回；
/// 由 [DesktopRouteObserver] 在 push/pop 后通知返回键刷新禁用态。
final ValueNotifier<int> desktopRouteRevision = ValueNotifier<int>(0);

/// 让标题栏的返回键随根导航器路由栈变化刷新。
///
/// 通知必须推到帧末：Navigator 在构建过程中就会回调 `didPush`（首帧的首页路由），
/// 此时直接自增会让已经构建完的返回键被标记重建，触发
/// 「markNeedsBuild called during build」。同一帧内的多次变化合并成一次。
class DesktopRouteObserver extends NavigatorObserver {
  bool _scheduled = false;

  void _scheduleUpdate() {
    if (_scheduled) {
      return;
    }
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      desktopRouteRevision.value++;
    });
  }

  /// 路由压栈后刷新返回键。
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _scheduleUpdate();

  /// 路由出栈后刷新返回键。
  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _scheduleUpdate();

  /// 连续 pop 到首页后刷新返回键。
  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _scheduleUpdate();

  /// 路由被替换后刷新返回键。
  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) =>
      _scheduleUpdate();
}

/// 全窗浮层（侧边抽屉等）的遮罩颜色，与 `showGeneralDialog` 的 barrier 一致。
const Color desktopWindowScrimColor = Color(0x66000000);

/// 全窗浮层的遮罩层数。
///
/// 标题栏与导航栏画在 Navigator 之外，对话框的 barrier 盖不到它们；
/// 打开抽屉时对这个计数 +1，两处各叠一层同色遮罩，视觉上就是一整块。
final ValueNotifier<int> desktopWindowScrimDepth = ValueNotifier<int>(0);

/// 点击标题栏/导航栏遮罩时的关闭动作，由打开浮层的一方注册。
VoidCallback? desktopWindowScrimDismiss;

/// 进入全窗浮层：注册关闭回调并压一层遮罩。
void pushDesktopWindowScrim(VoidCallback dismiss) {
  desktopWindowScrimDismiss = dismiss;
  desktopWindowScrimDepth.value += 1;
}

/// 退出全窗浮层：撤掉遮罩并清空关闭回调。
void popDesktopWindowScrim() {
  if (desktopWindowScrimDepth.value > 0) {
    desktopWindowScrimDepth.value -= 1;
  }
  if (desktopWindowScrimDepth.value == 0) {
    desktopWindowScrimDismiss = null;
  }
}

/// 自绘标题栏是否可见。播放器进入全屏时置为 false，退出全屏后恢复。
///
/// 用全局单例而不是 InheritedWidget：播放器可能被压在任何路由上，
/// 而标题栏画在导航器之上，两者没有共同的组件祖先。
final ValueNotifier<bool> desktopTitleBarVisible = ValueNotifier<bool>(true);

/// 仅用于截图与布局调试：强制走「自绘标题栏 + 一体式导航栏」骨架。
@visibleForTesting
bool debugForceCustomWindowTitleBar = false;

/// 是否使用自绘标题栏（仅 Windows 桌面，且不在自动化测试里）。
///
/// Windows 上已通过 `TitleBarStyle.hidden` 去掉原生标题栏，如果这里不画，
/// 用户就没有最小化/最大化/关闭按钮，所以判断条件必须保守。
bool get usesCustomWindowTitleBar {
  if (debugForceCustomWindowTitleBar) {
    return true;
  }
  if (!AppPlatformDetector.current.isDesktop) {
    return false;
  }
  if (AppPlatformDetector.current != AppPlatform.windows) {
    return false;
  }
  return !Platform.environment.containsKey('FLUTTER_TEST');
}

/// 给整个应用套上「自绘标题栏 + 页面内容」的窗口外壳。
class DesktopWindowChrome extends StatefulWidget {
  /// 创建窗口外壳，[child] 通常是导航器渲染出来的页面内容。
  const DesktopWindowChrome({
    super.key,
    required this.child,
    this.navigatorKey,
  });

  final Widget child;

  /// 标题栏画在导航器之上，拿不到 `Navigator.of(context)`；
  /// 需要「先回主界面」时改用应用根导航器的 key。
  final GlobalKey<NavigatorState>? navigatorKey;

  @override
  State<DesktopWindowChrome> createState() => _DesktopWindowChromeState();
}

class _DesktopWindowChromeState extends State<DesktopWindowChrome> {
  /// 应用级 Overlay 的唯一 entry。
  ///
  /// 标题栏在 Navigator 之外，而标题栏里的快捷搜索浮层要用 OverlayPortal 画在
  /// 内容之上，所以必须有一个 Overlay 祖先。entry 用长生命周期对象，`child`
  /// 变更时手动 `markNeedsBuild`，避免 `initialEntries` 只取第一次构建的闭包
  /// （那样主题/导航器变化后标题栏会读到旧 widget）。
  late final OverlayEntry _entry = OverlayEntry(builder: _buildContent);

  @override
  void didUpdateWidget(DesktopWindowChrome oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.child, widget.child)) {
      _entry.markNeedsBuild();
    }
  }

  /// 桌面根布局：左侧一体式导航栏（从 y=0 贯穿到底）+ 右侧
  /// 「标题栏 + 页面内容」两行。
  ///
  /// 透明 Material 是必需的：没有 Material 祖先时 Flutter 会给文字退回
  /// 「黄色双下划线」的错误文本样式（播放器标题栏的底部黄线就是这个）。
  Widget _buildContent(BuildContext context) {
    final WorkspaceNavigationController? navigation =
        WorkspaceNavigationScope.maybeOf(context);
    return ValueListenableBuilder<DesktopTitleBarTone>(
      valueListenable: desktopTitleBarTone,
      builder: (BuildContext context, DesktopTitleBarTone tone, Widget? _) {
        final bool playerTone = tone == DesktopTitleBarTone.player;
        // 不用 `attached` 作为条件：首帧的构建顺序是「外壳 → 页面」，
        // 此时主框架还没在 initState 里 attach，导航栏会晚一帧才出现——
        // 表现为启动时 Logo 压在导航栏上、点一下导航图标整体位移。
        // 未 attach 时 select / openSettings 内部都是空实现，提前画是安全的。
        final bool showRail = !playerTone && navigation != null;
        return DesktopRailScope(
          present: showRail,
          child: Material(
            type: MaterialType.transparency,
            child: ValueListenableBuilder<int>(
              valueListenable: desktopWindowScrimDepth,
              builder: (BuildContext context, int depth, Widget? _) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    if (showRail)
                      Stack(
                        children: <Widget>[
                          FocusNavigationRail(
                            key: const Key('workspace-navigation-rail'),
                            currentIndex: navigation.index,
                            onSelect: _selectRailPage,
                            onOpenSettings: () => navigation.openSettings(),
                            header: _RailHeader(
                              navigatorKey: widget.navigatorKey,
                              onToggleMaximize: _toggleMaximizeFromRail,
                            ),
                          ),
                          const Positioned.fill(child: _Scrim()),
                        ],
                      ),
                    Expanded(
                      child: Column(
                        children: <Widget>[
                          Stack(
                            children: <Widget>[
                              DesktopTitleBar(
                                navigatorKey: widget.navigatorKey,
                              ),
                              const Positioned.fill(child: _Scrim()),
                            ],
                          ),
                          Expanded(
                            child: TitleBarSafeArea(child: widget.child),
                          ),
                        ],
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        );
      },
    );
  }

  /// 点导航项：先把二级页面弹回主界面，再切换一级页面。
  void _selectRailPage(int index) {
    final NavigatorState? navigator = widget.navigatorKey?.currentState;
    if (navigator != null && navigator.canPop()) {
      navigator.popUntil((Route<dynamic> route) => route.isFirst);
    }
    WorkspaceNavigationScope.maybeOf(context)?.select(index);
  }

  /// 导航栏顶部区域的双击最大化（窗口拖拽由 [_RailHeader] 处理）。
  Future<void> _toggleMaximizeFromRail() async {
    try {
      if (await windowManager.isMaximized()) {
        await windowManager.unmaximize();
      } else {
        await windowManager.maximize();
      }
    } catch (_) {
      // 插件不可用时忽略，返回键与拖拽仍然可用。
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!usesCustomWindowTitleBar) {
      return widget.child;
    }
    return ValueListenableBuilder<bool>(
      valueListenable: desktopTitleBarVisible,
      builder: (BuildContext context, bool visible, Widget? _) {
        if (!visible) {
          return widget.child;
        }
        return Overlay(initialEntries: <OverlayEntry>[_entry]);
      },
    );
  }
}

/// 在没有系统标题栏的窗口里，手动去掉顶部安全区重复的一截空白。
class TitleBarSafeArea extends StatelessWidget {
  /// 创建安全区裁剪容器。
  const TitleBarSafeArea({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    // 自绘标题栏已经占掉了系统标题栏的位置，页面内部不再需要顶部内边距。
    final EdgeInsets padding = MediaQuery.paddingOf(context);
    return MediaQuery.removePadding(
      context: context,
      removeTop: padding.top > 0,
      child: child,
    );
  }
}

/// Windows 自绘标题栏：品牌标识 + 可拖动区域 + 搜索入口 + 窗口按钮。
class DesktopTitleBar extends StatefulWidget {
  /// 创建标题栏。
  const DesktopTitleBar({super.key, this.navigatorKey});

  /// 应用根导航器；标题栏在导航器之上，只能用 key 访问它。
  final GlobalKey<NavigatorState>? navigatorKey;

  @override
  State<DesktopTitleBar> createState() => _DesktopTitleBarState();
}

class _DesktopTitleBarState extends State<DesktopTitleBar> with WindowListener {
  static const double _height = FocusLayout.titleBarHeight;

  /// 搜索框（官方 250×34、圆角 8）；点开后展宽到 420 并居中。
  static const double _searchIdleWidth = 250;
  static const double _searchExpandedWidth = 420;

  /// 搜索框右边缘到窗口按钮的距离：3×46 按钮 + 8 + 1px 分隔线 + 14。
  static const double _searchIdleRight = 161;

  /// 标题栏内的 Tab 左起点：Logo 左边距 20 + 字标宽（24px 高，原图 265×78）
  /// + 32px 间距。标题栏现在从导航栏右侧开始，x=0 就是内容区左边界。
  static const double _tabsLeft = 20 + 82 + 32;

  /// 留白窄于这个值时连折叠按钮都放不下，直接不渲染（不做半截裁切）。
  static const double _minTabsWidth = 108;

  bool _maximized = false;
  bool _searchExpanded = false;

  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
    desktopTitleBarTone.addListener(_handleToneChanged);
    _syncMaximizedState();
  }

  @override
  void dispose() {
    desktopTitleBarTone.removeListener(_handleToneChanged);
    windowManager.removeListener(this);
    super.dispose();
  }

  /// 切到播放器标题栏时（搜索框会被拆掉）把展开态收回去，
  /// 否则回到主界面会看到一条没有焦点却处于展开宽度的搜索框。
  void _handleToneChanged() {
    if (desktopTitleBarTone.value == DesktopTitleBarTone.player &&
        _searchExpanded &&
        mounted) {
      setState(() => _searchExpanded = false);
    }
  }

  @override
  void onWindowMaximize() => _setMaximized(true);

  @override
  void onWindowUnmaximize() => _setMaximized(false);

  @override
  void onWindowRestore() => _setMaximized(false);

  /// 只在状态真的变化时重建，避免拖动窗口时频繁刷新标题栏。
  void _setMaximized(bool value) {
    if (!mounted || _maximized == value) {
      return;
    }
    setState(() => _maximized = value);
  }

  /// 读取真实最大化状态；窗口插件不可用（例如测试环境）时保持默认值。
  Future<void> _syncMaximizedState() async {
    try {
      _setMaximized(await windowManager.isMaximized());
    } catch (_) {
      // 插件缺失或平台不支持时忽略，标题栏仍可正常拖动和关闭。
    }
  }

  /// 双击标题栏在最大化与还原之间切换，和系统窗口行为保持一致。
  Future<void> _toggleMaximize() async {
    try {
      if (await windowManager.isMaximized()) {
        await windowManager.unmaximize();
      } else {
        await windowManager.maximize();
      }
    } catch (_) {
      // 忽略插件异常，避免一次失败让后续点击全部失效。
    }
  }

  Future<void> _minimize() async {
    try {
      await windowManager.minimize();
    } catch (_) {}
  }

  Future<void> _close() async {
    try {
      await windowManager.close();
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final FocusPalette palette = FocusPalette.of(context);
    final WorkspaceNavigationController? navigation =
        WorkspaceNavigationScope.maybeOf(context);
    return ValueListenableBuilder<DesktopTitleBarTone>(
      valueListenable: desktopTitleBarTone,
      builder: (BuildContext context, DesktopTitleBarTone tone, Widget? _) {
        final bool playerTone = tone == DesktopTitleBarTone.player;
        final bool showSearch =
            !playerTone && navigation != null && navigation.attached;
        final Widget content = playerTone
            ? ValueListenableBuilder<DesktopPlayerChrome?>(
                valueListenable: desktopPlayerChrome,
                builder:
                    (
                      BuildContext context,
                      DesktopPlayerChrome? chrome,
                      Widget? _,
                    ) => _buildPlayerRow(
                      chrome ?? const DesktopPlayerChrome(title: ''),
                    ),
              )
            : _buildRow(
                context,
                palette,
                navigation: navigation,
                playerTone: false,
                showSearch: showSearch,
              );
        return SizedBox(
          height: _height,
          // 标题栏底色跟随切页动效一起渐变：进出播放器时它是「跟着一起变暗」，
          // 而不是在同一帧里由白直接跳成黑（那一下就是最刺眼的白闪）。
          child: TweenAnimationBuilder<Color?>(
            tween: ColorTween(
              // 深色标题栏与主画布同色（#17181A），浅色下用白卡片色。
              end: playerTone
                  ? _playerBarColor
                  : (Theme.of(context).brightness == Brightness.dark
                        ? palette.canvas
                        : palette.surface),
            ),
            duration: DesktopPageMotion.enterDuration,
            curve: DesktopPageMotion.curve,
            builder: (BuildContext context, Color? color, Widget? child) {
              return DecoratedBox(
                decoration: BoxDecoration(
                  color: color,
                  // 普通标题栏的底边只画在导航栏右侧（见 _buildRow）；
                  // 整条横线会横穿导航列，形成「首页」上方那条多余分隔线。
                  border: playerTone
                      ? const Border(
                          bottom: BorderSide(color: _playerBarBorder),
                        )
                      : null,
                ),
                child: child,
              );
            },
            child: content,
          ),
        );
      },
    );
  }

  /// 播放器形态：回到主界面 + 居中标题 + 外观菜单 + 窗口按钮。
  ///
  /// 按产品要求精简：去掉 ‹ ›（与选集 ⏮/⏭ 混淆）、专注（画面内已有 ● 开始专注）、
  /// 画中画（暂不提供小窗）。`☰` 保留在标题栏，作为播放页外观切换入口。
  Widget _buildPlayerRow(DesktopPlayerChrome chrome) {
    const Color foreground = Color(0xE6FFFFFF);
    return Row(
      children: <Widget>[
        _PlayerHomePill(
          navigatorKey: widget.navigatorKey,
          navigation: WorkspaceNavigationScope.maybeOf(context),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onDoubleTap: _toggleMaximize,
            child: DragToMoveArea(
              child: Center(
                child: Text(
                  chrome.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13, color: foreground),
                ),
              ),
            ),
          ),
        ),
        _PlayerChromeIcon(
          key: const Key('player-chrome-menu'),
          icon: Icons.menu_rounded,
          tooltip: '播放页外观',
          color: foreground,
          onTap: chrome.onMenu,
        ),
        _WindowControls(
          maximized: _maximized,
          dark: true,
          onMinimize: _minimize,
          onToggleMaximize: _toggleMaximize,
          onClose: _close,
        ),
      ],
    );
  }

  static const Color _playerBarColor = Color(0xFF17181A);
  static const Color _playerBarBorder = Color(0xFF2A3140);

  /// 普通标题栏：左侧返回 + 字标，中间浮动搜索，右侧窗口按钮。
  /// 用 Stack 明确固定三块区域，避免拖拽区的 Expanded 把按钮挤出窗口。
  Widget _buildRow(
    BuildContext context,
    FocusPalette palette, {
    required WorkspaceNavigationController? navigation,
    required bool playerTone,
    required bool showSearch,
  }) {
    return SizedBox.expand(
      // 标题栏 Tab 来自页面发布的状态；直接读 `.value` 不会订阅变化，
      // 发布后标题栏不重建、Tab 就永远不出现。
      child: ValueListenableBuilder<Map<int, TitleBarTabsState>>(
        valueListenable: titleBarTabsByPage,
        builder:
            (
              BuildContext context,
              Map<int, TitleBarTabsState> tabsByPage,
              Widget? _,
            ) {
              return LayoutBuilder(
                builder: (BuildContext context, BoxConstraints constraints) {
                  // 官方客户端：搜索框平时贴在窗口按钮左侧，点开后在标题栏正中展开。
                  // 用 left + width 一起做动画，位移和展宽同步完成，不会先跳再变宽。
                  const double idleWidth = _searchIdleWidth;
                  const double expandedWidth = _searchExpandedWidth;
                  // 订阅页（一级索引 1）把状态筛选放进标题栏留白里。
                  // 每个一级页面各自缓存一份筛选；按当前 index 取，切页后天然恢复。
                  final TitleBarTabsState? tabsState =
                      tabsByPage[navigation?.index ?? -1];
                  final bool showSubscriptionTabs =
                      !playerTone && tabsState != null;
                  final double idleLeft =
                      (constraints.maxWidth - _searchIdleRight - idleWidth)
                          .clamp(
                            FocusLayout.railWidth + FocusSpace.sm,
                            double.infinity,
                          );
                  final double expandedLeft =
                      (constraints.maxWidth - expandedWidth) / 2;
                  // Tab 只在「搜索框当前所处位置」左侧的留白里排版：
                  // 贴着右边时留白最长，居中展开时让位给搜索框。
                  final double searchLeft = _searchExpanded
                      ? expandedLeft
                      : idleLeft;
                  final double tabsWidth = searchLeft - 16 - _tabsLeft;
                  return Stack(
                    fit: StackFit.expand,
                    children: <Widget>[
                      Positioned.fill(
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onDoubleTap: _toggleMaximize,
                          child: const DragToMoveArea(
                            child: SizedBox.expand(
                              key: Key('desktop-title-bar-drag-area'),
                            ),
                          ),
                        ),
                      ),
                      // 标题栏从 Logo 开始：返回键已经移到左侧一体化导航栏顶部。
                      Positioned(
                        left: 0,
                        top: 0,
                        bottom: 0,
                        child: _TitleBarBrand(
                          navigatorKey: widget.navigatorKey,
                        ),
                      ),
                      // 订阅状态 Tab 独立定位在「字标右侧 ~ 搜索框左侧」这段留白里。
                      // 不放进上面的 Row：搜索框展开时留白会缩短，Row 里的 Expanded
                      // 无法收缩到负宽，会直接触发 RenderFlex 溢出。
                      // 搜索框展开时让出整段留白：此时用户的意图是搜索，
                      // Tab 留在这里既挤又会被压成折叠态，不如直接收起。
                      //
                      // 用常驻的 AnimatedSwitcher 而不是条件渲染：
                      // 切换页面时旧的 Tab 会向上淡出、新的从下方 6dp 滑入，
                      // 条件渲染会让它直接消失/出现，没有过渡。
                      Positioned(
                        left: _tabsLeft,
                        top: 0,
                        bottom: 0,
                        width: tabsWidth < 0 ? 0 : tabsWidth,
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: TitleBarTabsSwitcher(
                            // 拨轮只在「当前页面有筛选」时显示；首页没有筛选，
                            // 切换过去时旧层会向下收起（由 switcher 自己判断）。
                            state:
                                showSubscriptionTabs &&
                                    !_searchExpanded &&
                                    tabsWidth >= _minTabsWidth
                                ? tabsState
                                : null,
                          ),
                        ),
                      ),
                      // 搜索框与窗口按钮之间的一条细竖线（官方客户端同款分隔）。
                      Positioned(
                        right: 146,
                        top: (_height - 20) / 2,
                        height: 20,
                        width: 1,
                        // 6% 的常规描边在白底上几乎看不见，分隔线用更实一档。
                        child: ColoredBox(color: palette.borderStrong),
                      ),
                      if (showSearch)
                        AnimatedPositioned(
                          duration: FocusMotion.fast,
                          curve: FocusMotion.curve,
                          left: _searchExpanded ? expandedLeft : idleLeft,
                          width: _searchExpanded ? expandedWidth : idleWidth,
                          top: (_height - 34) / 2,
                          height: 34,
                          child: DesktopTitleBarSearch(
                            onExpandedChanged: (bool expanded) {
                              if (_searchExpanded != expanded && mounted) {
                                setState(() => _searchExpanded = expanded);
                              }
                            },
                            onSubmit: () {
                              widget.navigatorKey?.currentState?.popUntil(
                                (Route<dynamic> route) => route.isFirst,
                              );
                              // 搜索已不是一级页面，改由主框架压栈打开 /search。
                              navigation?.openSearch();
                            },
                          ),
                        ),
                      Positioned(
                        right: 0,
                        top: 0,
                        bottom: 0,
                        child: _WindowControls(
                          maximized: _maximized,
                          dark: playerTone,
                          onMinimize: _minimize,
                          onToggleMaximize: _toggleMaximize,
                          onClose: _close,
                        ),
                      ),
                    ],
                  );
                },
              );
            },
      ),
    );
  }
}

/// 播放器标题栏里的 38×38 图标按钮，禁用时直接置灰。
class _PlayerChromeIcon extends StatelessWidget {
  const _PlayerChromeIcon({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.color,
    this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final Color color;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: IconButton(
        onPressed: onTap,
        iconSize: 21,
        visualDensity: VisualDensity.compact,
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints.tightFor(width: 38, height: 38),
        icon: Icon(icon, color: color),
      ),
    );
  }
}

/// 播放器标题栏左侧：一个「回到主界面」胶囊 + 返回箭头，和官方客户端一致。
class _PlayerHomePill extends StatelessWidget {
  const _PlayerHomePill({this.navigatorKey, this.navigation});

  final GlobalKey<NavigatorState>? navigatorKey;
  final WorkspaceNavigationController? navigation;

  void _returnHome(BuildContext context) {
    navigatorKey?.currentState?.popUntil(
      (Route<dynamic> route) => route.isFirst,
    );
    navigation?.select(0);
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: FocusSpace.md),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              key: const Key('desktop-title-bar-home'),
              behavior: HitTestBehavior.opaque,
              onTap: () => _returnHome(context),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 7,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xFF2A2D31),
                  borderRadius: FocusRadius.allSm,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    const Icon(
                      Icons.home_filled,
                      size: 13,
                      color: Colors.white70,
                    ),
                    const SizedBox(width: 5),
                    Text(
                      '回到主界面',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: Colors.white.withValues(alpha: 0.9),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 左侧一体化导航栏的顶部区域：返回键居中 + 整条区域可拖动窗口。
///
/// 返回键从标题栏挪到这里以后，导航栏能从窗口 y=0 一直贯穿到底，
/// 顶部那条横线也不会再把它和下方导航项割成两段。
class _RailHeader extends StatelessWidget {
  const _RailHeader({this.navigatorKey, required this.onToggleMaximize});

  final GlobalKey<NavigatorState>? navigatorKey;
  final VoidCallback onToggleMaximize;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: FocusLayout.titleBarHeight,
      child: Stack(
        children: <Widget>[
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onDoubleTap: onToggleMaximize,
              child: const DragToMoveArea(
                child: SizedBox.expand(key: Key('desktop-rail-drag-area')),
              ),
            ),
          ),
          Center(child: _RailBackButton(navigatorKey: navigatorKey)),
        ],
      ),
    );
  }
}

/// 导航栏顶部的返回键：40×32 圆角矩形浅灰底（官方样式），不可返回时只留灰箭头。
class _RailBackButton extends StatelessWidget {
  const _RailBackButton({this.navigatorKey});

  final GlobalKey<NavigatorState>? navigatorKey;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: desktopRouteRevision,
      builder: (BuildContext context, int _, Widget? _) {
        final NavigatorState? navigator = navigatorKey?.currentState;
        final bool canPop = navigator?.canPop() ?? false;
        final WorkspaceNavigationController? navigation =
            WorkspaceNavigationScope.maybeOf(context);
        // 一级页面之间也有「上一步」：非首页时返回键回上一个访问过的一级页面，
        // 二级页面优先弹路由栈。
        final bool canGoBack = canPop || (navigation?.index ?? 0) != 0;
        final FocusPalette palette = FocusPalette.of(context);
        return Tooltip(
          message: canGoBack ? '返回' : '没有可返回的页面',
          waitDuration: const Duration(milliseconds: 450),
          child: MouseRegion(
            cursor: canGoBack
                ? SystemMouseCursors.click
                : SystemMouseCursors.basic,
            child: FocusHoverSurface(
              key: const Key('desktop-title-bar-back'),
              hoverColor: palette.accentRow,
              baseColor: canGoBack ? palette.surface3 : Colors.transparent,
              borderRadius: BorderRadius.circular(10),
              onTap: canGoBack
                  ? () {
                      if (canPop) {
                        navigator!.maybePop();
                      } else {
                        navigation!.goBack();
                      }
                    }
                  : null,
              enabled: canGoBack,
              builder: (BuildContext context, bool _) => SizedBox(
                width: 40,
                height: 32,
                child: Center(
                  child: Icon(
                    Icons.chevron_left_rounded,
                    size: 20,
                    color: canGoBack ? palette.ink1 : palette.ink3,
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// 侧边抽屉/全窗浮层打开时，给标题栏与导航栏叠的一层遮罩。
///
/// 抽屉本身走 `showGeneralDialog`，它的 barrier 只覆盖 Navigator 区域；
/// 不补这两块，窗口顶部会留一条没被压暗的亮色标题栏。
class _Scrim extends StatelessWidget {
  const _Scrim();

  @override
  Widget build(BuildContext context) {
    // 常驻 + 淡入淡出：对话框 barrier 有 220ms 的过渡，遮罩如果立刻出现，
    // 就会出现「导航栏先暗、标题栏后暗」的半截效果。
    return ValueListenableBuilder<int>(
      valueListenable: desktopWindowScrimDepth,
      builder: (BuildContext context, int depth, Widget? _) {
        final bool visible = depth > 0;
        return IgnorePointer(
          ignoring: !visible,
          child: AnimatedOpacity(
            opacity: visible ? 1 : 0,
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOut,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => desktopWindowScrimDismiss?.call(),
              child: const ColoredBox(color: desktopWindowScrimColor),
            ),
          ),
        );
      },
    );
  }
}

/// 标题栏左侧的品牌标识，点击回到首页。
class _TitleBarBrand extends StatelessWidget {
  const _TitleBarBrand({this.navigatorKey});

  final GlobalKey<NavigatorState>? navigatorKey;

  @override
  Widget build(BuildContext context) {
    final WorkspaceNavigationController? navigation =
        WorkspaceNavigationScope.maybeOf(context);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        key: const Key('desktop-title-bar-brand'),
        behavior: HitTestBehavior.opaque,
        onTap: navigation == null
            ? null
            : () {
                navigatorKey?.currentState?.popUntil(
                  (Route<dynamic> route) => route.isFirst,
                );
                navigation.select(0);
              },
        // 高度撑满标题栏、内容居左垂直居中。
        // 不能让 Image 直接吃 Positioned 的紧高度约束：那会把 24dp 的字标
        // 按比例放大到 56dp，宽度一路顶到 Tab 上。
        child: SizedBox(
          height: FocusLayout.titleBarHeight,
          child: Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              // 官方标题栏 Logo 左边距 20dp（标题栏已从导航栏右侧开始）。
              padding: const EdgeInsets.only(left: 20),
              // 标题栏只放 FocuBili 字标：应用图标在自绘标题栏里会和字标抢视线，
              // 官方客户端同样只保留 wordmark。
              child: Image.asset(
                kAppWordmarkAsset,
                height: 24,
                filterQuality: FilterQuality.high,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 自绘窗口图标类别。
enum _WindowGlyphKind { minimize, maximize, restore, close }

/// 右侧最小化 / 最大化 / 关闭按钮组。
class _WindowControls extends StatelessWidget {
  const _WindowControls({
    required this.maximized,
    required this.dark,
    required this.onMinimize,
    required this.onToggleMaximize,
    required this.onClose,
  });

  final bool maximized;

  /// 播放器形态使用深色底，按钮需要反白。
  final bool dark;
  final VoidCallback onMinimize;
  final VoidCallback onToggleMaximize;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        _WindowButton(
          key: const Key('desktop-window-minimize'),
          glyph: _WindowGlyphKind.minimize,
          tooltip: '最小化',
          dark: dark,
          onPressed: onMinimize,
        ),
        _WindowButton(
          key: const Key('desktop-window-maximize'),
          glyph: maximized
              ? _WindowGlyphKind.restore
              : _WindowGlyphKind.maximize,
          tooltip: maximized ? '向下还原' : '最大化',
          dark: dark,
          onPressed: onToggleMaximize,
        ),
        _WindowButton(
          key: const Key('desktop-window-close'),
          glyph: _WindowGlyphKind.close,
          tooltip: '关闭',
          dark: dark,
          danger: true,
          onPressed: onClose,
        ),
      ],
    );
  }
}

/// 单个窗口按钮：悬停时给出明确底色，关闭按钮用系统红。
class _WindowButton extends StatefulWidget {
  const _WindowButton({
    super.key,
    required this.glyph,
    required this.tooltip,
    required this.onPressed,
    required this.dark,
    this.danger = false,
  });

  final _WindowGlyphKind glyph;
  final String tooltip;
  final VoidCallback onPressed;

  /// 深色标题栏下使用浅色图标与悬停底色。
  final bool dark;
  final bool danger;

  @override
  State<_WindowButton> createState() => _WindowButtonState();
}

class _WindowButtonState extends State<_WindowButton> {
  @override
  Widget build(BuildContext context) {
    final FocusPalette palette = FocusPalette.of(context);
    final Color hoverColor = widget.danger
        ? const Color(0xFFE81123)
        : (widget.dark ? const Color(0xFF2A2D31) : palette.surface3);
    return Tooltip(
      message: widget.tooltip,
      waitDuration: const Duration(milliseconds: 600),
      child: FocusHoverSurface(
        hoverColor: Colors.transparent,
        cursor: SystemMouseCursors.basic,
        onTap: widget.onPressed,
        builder: (BuildContext context, bool hovered) {
          // 悬停只换颜色、不改尺寸：标题栏不会因为鼠标经过而重新排版。
          final Color foreground = hovered && widget.danger
              ? Colors.white
              : (widget.dark ? Colors.white70 : palette.ink2);
          return SizedBox(
            width: 46,
            height: FocusLayout.titleBarHeight,
            child: Center(
              // 悬停底色是一块 34×26 的圆角小矩形（官方样式），
              // 不是把整格铺满——铺满时三个按钮会连成一条灰带。
              child: FocusHoverSurface(
                hoverColor: hoverColor,
                borderRadius: BorderRadius.circular(5),
                builder: (BuildContext context, bool _) => SizedBox(
                  width: 34,
                  height: 26,
                  child: Center(
                    child: _WindowGlyph(kind: widget.glyph, color: foreground),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// 自绘 Windows 窗口线条：比 Material 图标更粗、更均匀，
/// 最小化横线固定 16px 宽，解决旧图标看起来过窄的问题。
class _WindowGlyph extends StatelessWidget {
  const _WindowGlyph({required this.kind, required this.color});

  final _WindowGlyphKind kind;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: const Size.square(18),
      painter: _WindowGlyphPainter(kind: kind, color: color),
    );
  }
}

class _WindowGlyphPainter extends CustomPainter {
  const _WindowGlyphPainter({required this.kind, required this.color});

  final _WindowGlyphKind kind;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final Paint paint = Paint()
      ..color = color
      ..strokeWidth = 1.7
      ..strokeCap = StrokeCap.square
      ..style = PaintingStyle.stroke;
    final Offset center = size.center(Offset.zero);
    switch (kind) {
      case _WindowGlyphKind.minimize:
        canvas.drawLine(
          Offset(center.dx - 8, center.dy + 3),
          Offset(center.dx + 8, center.dy + 3),
          paint,
        );
      case _WindowGlyphKind.maximize:
        canvas.drawRect(
          Rect.fromCenter(center: center, width: 14, height: 13),
          paint,
        );
      case _WindowGlyphKind.restore:
        canvas.drawRect(
          Rect.fromCenter(
            center: center + const Offset(2, -2),
            width: 12,
            height: 11,
          ),
          paint,
        );
        canvas.drawRect(
          Rect.fromCenter(
            center: center + const Offset(-2, 2),
            width: 12,
            height: 11,
          ),
          paint..color = color,
        );
      case _WindowGlyphKind.close:
        canvas.drawLine(
          center + const Offset(-6, -6),
          center + const Offset(6, 6),
          paint,
        );
        canvas.drawLine(
          center + const Offset(6, -6),
          center + const Offset(-6, 6),
          paint,
        );
    }
  }

  @override
  bool shouldRepaint(covariant _WindowGlyphPainter oldDelegate) =>
      oldDelegate.kind != kind || oldDelegate.color != color;
}
