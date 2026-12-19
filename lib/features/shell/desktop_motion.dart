import 'package:flutter/material.dart';

/// 桌面端唯一的「换页」动效参数。
///
/// 一级导航（首页 / 搜索 / 我的）在 [MainShell] 的页面堆栈里做短距离横移 +
/// 淡入淡出；二级页面（学习清单 / 统计 / 设置）走路由。两处必须用同一组数值，
/// 否则同一个导航栏点出来的页面会出现两种不同手感——这正是之前「首页到搜索
/// 是一个动画、点清单又是另一个动画」的原因。
abstract final class DesktopPageMotion {
  /// 进入时长。
  static const Duration enterDuration = Duration(milliseconds: 240);

  /// 退出时长（比进入更快，避免返回时拖沓）。
  static const Duration exitDuration = Duration(milliseconds: 180);

  /// 统一的缓动。
  static const Curve curve = Curves.easeOutCubic;

  /// 桌面端位移距离：只做「一小步」，不是手机式整屏横扫。
  static const double distance = 32;

  /// 旧页面在过渡中的反向位移比例。
  static const double outgoingFactor = 0.35;
}

/// 让路由里的页面正文拥有和一级导航完全一致的进入动效。
///
/// 只动画正文，不动画外层导航栏：路由把页面包在 `WorkspaceNavigationFrame` 里，
/// 如果对整个路由做转场，左侧导航栏也会跟着滑动、淡出，和一级导航的手感就对不上。
class DesktopPageEnter extends StatelessWidget {
  /// 创建正文进入动效；[animation] 直接来自路由的 pageBuilder。
  const DesktopPageEnter({
    super.key,
    required this.animation,
    required this.child,
  });

  final Animation<double> animation;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: animation,
      child: child,
      builder: (BuildContext context, Widget? child) {
        final double t = DesktopPageMotion.curve.transform(
          animation.value.clamp(0.0, 1.0),
        );
        return Opacity(
          opacity: t,
          child: Transform.translate(
            offset: Offset((1 - t) * DesktopPageMotion.distance, 0),
            child: child,
          ),
        );
      },
    );
  }
}
