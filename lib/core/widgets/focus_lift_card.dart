import 'package:flutter/material.dart';

/// 视频卡片的悬停放大效果。
///
/// 官方客户端的浮态是「轻微放大 1.02 倍」，不铺投影、不做位移。
/// 放大倍数控制在 1.02，配合网格间距不会被 viewport 裁边。
class FocusLiftCard extends StatelessWidget {
  const FocusLiftCard({
    super.key,
    required this.hovered,
    required this.child,
    this.radius = 12,
    this.lift = 3,
  });

  /// 是否处于悬停态。
  final bool hovered;

  /// 卡片内容。
  final Widget child;

  /// 投影的圆角，跟卡片自身圆角保持一致。
  final double radius;

  /// 上移的距离（dp）。
  final double lift;

  @override
  Widget build(BuildContext context) {
    // 官方客户端的浮态就是「封面/卡片轻微放大」，没有投影也没有位移。
    // 之前加上浮 + 阴影反而显得重，这里退回纯缩放。
    return AnimatedScale(
      scale: hovered ? 1.02 : 1,
      alignment: Alignment.center,
      duration: const Duration(milliseconds: 160),
      curve: Curves.easeOutCubic,
      child: child,
    );
  }
}
