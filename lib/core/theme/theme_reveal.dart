import 'dart:math' as math;

import 'package:flutter/material.dart';

/// 一次主题切换的圆形扩散请求。
class ThemeRevealRequest {
  /// 记录扩散圆心（全局坐标）、覆盖色和"铺满屏幕后"要执行的动作。
  const ThemeRevealRequest({
    required this.origin,
    required this.coverColor,
    required this.onCovered,
  });

  final Offset origin;
  final Color coverColor;

  /// 圆圈铺满窗口时切换主题，此时整屏已被新底色覆盖，切换过程不可见。
  final VoidCallback onCovered;
}

/// 驱动"圆圈扩散"式主题切换。
///
/// 官方客户端的明暗切换是从点击位置扩散一个圆形，铺满后再整体换成新主题。
/// 这里用同样思路：先画新主题底色的圆，圆覆盖整屏时再真正切换主题，
/// 所以切换瞬间不会被看到，视觉上就是一整片新颜色扫过屏幕。
class ThemeRevealController extends ChangeNotifier {
  ThemeRevealRequest? _request;

  /// 尚未被动画消费的请求；为空表示当前没有正在进行的切换。
  ThemeRevealRequest? get request => _request;

  /// 发起一次扩散；正在扩散时忽略新的请求，避免两段动画打架。
  void start(ThemeRevealRequest value) {
    if (_request != null) {
      return;
    }
    _request = value;
    notifyListeners();
  }

  /// 动画消费完请求后调用，恢复空闲状态。
  void complete() {
    if (_request == null) {
      return;
    }
    _request = null;
    notifyListeners();
  }
}

/// 把扩散控制器放到整棵界面之上，任意页面都能发起主题切换。
class ThemeRevealScope extends InheritedNotifier<ThemeRevealController> {
  /// 创建作用域。
  const ThemeRevealScope({
    super.key,
    required ThemeRevealController controller,
    required super.child,
  }) : super(notifier: controller);

  /// 读取控制器；独立组件测试没有作用域时返回 null。
  static ThemeRevealController? maybeOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<ThemeRevealScope>()
        ?.notifier;
  }
}

/// 在页面上叠一层圆形扩散动画，覆盖窗口标题栏与页面内容。
class ThemeRevealOverlay extends StatefulWidget {
  /// 创建覆盖层；[child] 是完整应用界面。
  const ThemeRevealOverlay({
    super.key,
    required this.controller,
    required this.child,
  });

  final ThemeRevealController controller;
  final Widget child;

  @override
  State<ThemeRevealOverlay> createState() => _ThemeRevealOverlayState();
}

class _ThemeRevealOverlayState extends State<ThemeRevealOverlay>
    with SingleTickerProviderStateMixin {
  static const Duration _duration = Duration(milliseconds: 420);

  late final AnimationController _animation;
  ThemeRevealRequest? _active;

  @override
  void initState() {
    super.initState();
    _animation = AnimationController(vsync: this, duration: _duration)
      ..addStatusListener(_handleStatus);
    widget.controller.addListener(_handleRequest);
    _handleRequest();
  }

  @override
  void didUpdateWidget(covariant ThemeRevealOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_handleRequest);
      widget.controller.addListener(_handleRequest);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_handleRequest);
    _animation.dispose();
    super.dispose();
  }

  /// 收到请求后开始扩散；正在动画时忽略。
  void _handleRequest() {
    final ThemeRevealRequest? request = widget.controller.request;
    if (request == null || _active != null) {
      return;
    }
    _active = request;
    _animation.forward(from: 0);
  }

  /// 动画结束时先应用新主题，再撤掉覆盖圆。
  void _handleStatus(AnimationStatus status) {
    if (status != AnimationStatus.completed) {
      return;
    }
    final ThemeRevealRequest? request = _active;
    _active = null;
    request?.onCovered();
    widget.controller.complete();
    if (mounted) {
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final ThemeRevealRequest? request = _active;
    if (request == null) {
      return widget.child;
    }
    return Stack(
      children: <Widget>[
        widget.child,
        Positioned.fill(
          child: IgnorePointer(
            child: AnimatedBuilder(
              animation: _animation,
              builder: (BuildContext context, Widget? _) {
                return CustomPaint(
                  painter: _CircleRevealPainter(
                    origin: request.origin,
                    color: request.coverColor,
                    progress: Curves.easeOutCubic.transform(_animation.value),
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}

/// 从圆心向外画一个足够覆盖整个窗口的实心圆。
class _CircleRevealPainter extends CustomPainter {
  const _CircleRevealPainter({
    required this.origin,
    required this.color,
    required this.progress,
  });

  final Offset origin;
  final Color color;
  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    if (progress <= 0) {
      return;
    }
    // 半径取"到最远角的距离"，保证任何窗口比例下都能铺满。
    final double radius = math.sqrt(
      math.pow(math.max(origin.dx, size.width - origin.dx), 2) +
          math.pow(math.max(origin.dy, size.height - origin.dy), 2),
    );
    canvas.drawCircle(origin, radius * progress, Paint()..color = color);
  }

  @override
  bool shouldRepaint(covariant _CircleRevealPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.origin != origin ||
        oldDelegate.color != color;
  }
}

/// 发起一次带圆形扩散的主题切换。
///
/// [targetCanvas] 是目标主题的页面底色：扩散圆先用它铺满，再切主题。
/// 没有扩散作用域（例如组件测试）时退回即时切换。
Future<void> revealThemeSwitch(
  BuildContext context, {
  required Color targetCanvas,
  required Offset origin,
  required Future<void> Function() apply,
}) async {
  final ThemeRevealController? controller = ThemeRevealScope.maybeOf(context);
  if (controller == null) {
    await apply();
    return;
  }
  controller.start(
    ThemeRevealRequest(
      origin: origin,
      coverColor: targetCanvas,
      onCovered: () => apply(),
    ),
  );
}
