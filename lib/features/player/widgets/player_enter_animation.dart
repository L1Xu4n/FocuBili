import 'package:flutter/material.dart';

import '../../../core/theme/focus_design.dart';

/// 播放页入场动画：淡入 200ms。
///
/// 规范 §2.2 的「无封面入口兜底」：从标题栏搜索、笔记、订阅列表这些
/// 没有共享封面可放大的入口进播放页时，用一层淡入代替生硬的直出。
///
/// 这里**只做透明度、不做缩放**：`ScaleTransition` 会改变渲染矩形，
/// 播放页内部所有「按像素测量」的逻辑（分段进度条、字幕安全区、控制栏换行）
/// 在动画期间都会读到 96% 的尺寸，测试与首帧定位都会因此抖动。
/// 真正的 Z 轴推近交给 Hero 共享封面：封面飞入本身就带缩放，页面本体不需要再缩。
class PlayerEnterAnimation extends StatefulWidget {
  /// 创建播放页入场动画；[child] 是整页内容。
  const PlayerEnterAnimation({super.key, required this.child});

  final Widget child;

  @override
  State<PlayerEnterAnimation> createState() => _PlayerEnterAnimationState();
}

class _PlayerEnterAnimationState extends State<PlayerEnterAnimation>
    with SingleTickerProviderStateMixin {
  static const Duration _duration = Duration(milliseconds: 200);

  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: _duration,
  )..forward();

  late final Animation<double> _curved = CurvedAnimation(
    parent: _controller,
    curve: FocusMotion.curve,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(opacity: _curved, child: widget.child);
  }
}
