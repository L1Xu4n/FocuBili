import 'package:flutter/material.dart';

/// 播放页专用转场：0.97 → 1.0 微缩放 + 淡入。
///
/// 不用 `Hero` 跨路由飞行：封面与播放器不在同一坐标系，飞跃过程会丢位置、
/// 并且浅色主页跳深色播放页时中间帧容易闪黑/闪白。
/// 这里统一用缩放淡入：进入 220ms `easeOutCubic`，退出 180ms `easeInCubic`。
class PlayerPageRoute<T> extends PageRouteBuilder<T> {
  PlayerPageRoute({required WidgetBuilder builder})
    : super(
        transitionDuration: const Duration(milliseconds: 220),
        reverseTransitionDuration: const Duration(milliseconds: 180),
        pageBuilder:
            (
              BuildContext context,
              Animation<double> animation,
              Animation<double> secondaryAnimation,
            ) => builder(context),
        transitionsBuilder:
            (
              BuildContext context,
              Animation<double> animation,
              Animation<double> secondaryAnimation,
              Widget child,
            ) {
              final Animation<double> enter = CurvedAnimation(
                parent: animation,
                curve: Curves.easeOutCubic,
                reverseCurve: Curves.easeInCubic,
              );
              return FadeTransition(
                opacity: enter,
                child: ScaleTransition(
                  scale: Tween<double>(begin: 0.97, end: 1).animate(enter),
                  child: child,
                ),
              );
            },
      );
}
