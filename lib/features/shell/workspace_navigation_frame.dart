import 'package:flutter/material.dart';

import '../../core/layout/adaptive_layout.dart';
import 'focus_navigation_rail.dart';
import 'workspace_navigation.dart';

/// 给任何页面（包括被压栈的学习清单、设置、统计页）套上左侧一级导航。
///
/// 主框架和二级页面共用同一个组件，保证「导航栏常驻」这件事只有一份实现；
/// 页面自己在栈里时，点导航项会先回到主界面再切换，不会出现
/// 「导航栏选中项变了、下面还是旧页面」的错乱状态。
class WorkspaceNavigationFrame extends StatelessWidget {
  /// 创建导航外壳；[child] 是页面正文。
  const WorkspaceNavigationFrame({
    super.key,
    required this.child,
    this.railKey = const Key('workspace-navigation-rail'),
    this.currentIndex,
    this.onSelect,
    this.onOpenSettings,
  });

  final Widget child;

  /// 没有 [WorkspaceNavigationScope] 时使用的兜底回调。
  ///
  /// 主框架自己渲染导航栏时直接传自己的回调，避免依赖外层作用域是否挂载
  /// （独立页面和组件测试里没有作用域）。
  final int? currentIndex;
  final ValueChanged<int>? onSelect;
  final VoidCallback? onOpenSettings;

  /// 导航栏的 widget key，主框架沿用既有 key 以便回归测试定位。
  final Key railKey;

  @override
  Widget build(BuildContext context) {
    // 桌面窗口外壳已经画了一体式导航栏，这里只保留正文。
    if (DesktopRailScope.presentOf(context)) {
      return child;
    }
    final WorkspaceNavigationController? navigation =
        WorkspaceNavigationScope.maybeOf(context);
    final Size size = MediaQuery.sizeOf(context);
    if (!AdaptiveLayout.usesWorkspace(size)) {
      return child;
    }
    final int? resolvedIndex = navigation?.index ?? currentIndex;
    final ValueChanged<int>? select = navigation != null
        ? navigation.select
        : onSelect;
    final VoidCallback? openSettings = navigation != null
        ? navigation.openSettings
        : onOpenSettings;
    if (resolvedIndex == null || select == null) {
      return child;
    }
    final int index = resolvedIndex;
    final bool pushedRoute = ModalRoute.of(context)?.isFirst == false;
    // 页面在栈里时先回到主界面，再执行导航动作，避免留下多余的中间页。
    void runAfterReturningToShell(VoidCallback action) {
      if (pushedRoute) {
        Navigator.of(context).popUntil((Route<dynamic> route) => route.isFirst);
      }
      action();
    }

    // 外层补一个透明 Material：二级页面（设置、学习清单）的 Scaffold 在
    // 导航栏**下面**，导航栏本身拿不到 Material 提供的文字样式，
    // 换字体后会退回系统默认字体。
    return Material(
      type: MaterialType.transparency,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          FocusNavigationRail(
            key: railKey,
            currentIndex: index,
            onSelect: (int next) =>
                runAfterReturningToShell(() => select(next)),
            onOpenSettings: openSettings ?? () {},
          ),
          const VerticalDivider(width: 1),
          Expanded(child: child),
        ],
      ),
    );
  }
}
