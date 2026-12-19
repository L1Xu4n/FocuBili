import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

/// 当前平台是否需要平滑滚轮。
///
/// 只有桌面端（Windows / macOS / Linux）需要：手机是手指拖动，
/// Web 交给浏览器自己处理。
bool get usesSmoothDesktopScroll =>
    !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);

/// 桌面端平滑滚轮控制器。
///
/// Flutter Desktop 的默认行为是「一个 `PointerScrollEvent` = 一次 `jumpTo`」，
/// 每格滚轮直接把列表瞬移几十像素，连续滚动时看起来是一跳一跳的。
/// 这里把瞬移换成带缓动的逼近：把事件累加成目标位置，再每帧向目标靠 22%。
///
/// 实现放在 [ScrollPosition.pointerScroll] 而不是包一层 `Listener`：
/// 指针信号的事件解析器由**最内层**的 `Scrollable` 先注册，外层 `Listener`
/// 永远抢不到；而 `pointerScroll` 正是 `Scrollable` 处理滚轮的唯一入口，
/// 在这里接管既不会漏掉，也不会和别的滚动组件打架。
class SmoothDesktopScrollController extends ScrollController {
  /// 创建平滑滚轮控制器。
  SmoothDesktopScrollController({
    super.initialScrollOffset,
    super.keepScrollOffset,
    super.debugLabel,
  });

  @override
  ScrollPosition createScrollPosition(
    ScrollPhysics physics,
    ScrollContext context,
    ScrollPosition? oldPosition,
  ) {
    return _SmoothScrollPosition(
      physics: physics,
      context: context,
      initialPixels: initialScrollOffset,
      keepScrollOffset: keepScrollOffset,
      oldPosition: oldPosition,
      debugLabel: debugLabel,
    );
  }
}

/// 带缓动逼近的滚动位置。
class _SmoothScrollPosition extends ScrollPositionWithSingleContext {
  _SmoothScrollPosition({
    required super.physics,
    required super.context,
    super.initialPixels,
    super.keepScrollOffset,
    super.oldPosition,
    super.debugLabel,
  });

  /// 每格滚轮放大的倍数：只比原生多 15%，再多就会「点一下冲出去很远」。
  static const double _wheelScale = 1.15;

  /// 60Hz 下每帧向目标靠近的比例。
  static const double _follow = 0.22;

  /// 上一帧时间戳（微秒），用于把缓动按真实帧间隔归一化：
  /// 120Hz 屏一帧只有 8ms，若仍按 22%/帧追击会比 60Hz 快一倍。
  int? _lastFrameUs;

  /// 目标位置；为 null 表示当前没有进行中的平滑滚动。
  double? _target;
  bool _ticking = false;

  @override
  void pointerScroll(double delta) {
    if (!hasPixels || delta == 0) {
      super.pointerScroll(delta);
      return;
    }
    // 触控板/精密滚轮一次只有几像素，直接跟随才不会出现「一格一格」的尾迹。
    if (delta.abs() < 8) {
      _target = null;
      jumpTo(
        (pixels + delta).clamp(
          minScrollExtent,
          maxScrollExtent < minScrollExtent ? minScrollExtent : maxScrollExtent,
        ),
      );
      return;
    }
    final double base = _target ?? pixels;
    final double limit = maxScrollExtent;
    final double next = (base + delta * _wheelScale).clamp(
      minScrollExtent,
      limit < minScrollExtent ? minScrollExtent : limit,
    );
    if (next == base) {
      return;
    }
    _target = next;
    _startTicker();
  }

  void _startTicker() {
    if (_ticking) {
      return;
    }
    _ticking = true;
    SchedulerBinding.instance.scheduleFrameCallback(_tick);
  }

  void _tick(Duration elapsed) {
    final double? target = _target;
    if (!hasPixels || target == null) {
      _target = null;
      _ticking = false;
      _lastFrameUs = null;
      return;
    }
    final int now = elapsed.inMicroseconds;
    final int? last = _lastFrameUs;
    _lastFrameUs = now;
    // 把「22% / 60Hz 帧」折算成「每秒衰减 1.35 倍」，高刷屏手感一致。
    final double dtMs = last == null
        ? 16.6667
        : ((now - last) / 1000).clamp(4.0, 34.0);
    final double follow = 1 - math.pow(1 - _follow, dtMs / 16.6667).toDouble();
    final double current = pixels;
    final double remaining = target - current;
    if (remaining.abs() < 0.6) {
      forcePixels(target);
      _target = null;
      _ticking = false;
      _lastFrameUs = null;
      return;
    }
    forcePixels(current + remaining * follow);
    SchedulerBinding.instance.scheduleFrameCallback(_tick);
  }

  @override
  void jumpTo(double value) {
    // 主动跳转（回到顶部、定位当前项）要立刻生效，不能残留缓动目标。
    _target = null;
    _lastFrameUs = null;
    super.jumpTo(value);
  }

  @override
  void dispose() {
    _target = null;
    super.dispose();
  }
}

/// 把一个滚动视图包成「桌面平滑滚轮」版本。
///
/// 用法：直接包住 `ListView` / `SingleChildScrollView` / `CustomScrollView`。
/// 内部通过 [PrimaryScrollController] 注入平滑控制器，
/// 因为滚动视图默认会使用最近的主滚动控制器；已经自带 `controller` 的列表
/// 请改用 [SmoothDesktopScrollController] 并显式传入。
class SmoothDesktopScroll extends StatefulWidget {
  /// 创建平滑滚动容器。
  const SmoothDesktopScroll({super.key, required this.child});

  /// 可滚动组件。
  final Widget child;

  @override
  State<SmoothDesktopScroll> createState() => _SmoothDesktopScrollState();
}

class _SmoothDesktopScrollState extends State<SmoothDesktopScroll> {
  late final SmoothDesktopScrollController _controller =
      SmoothDesktopScrollController(debugLabel: 'smooth-desktop-scroll');

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!usesSmoothDesktopScroll) {
      return widget.child;
    }
    return PrimaryScrollController(
      controller: _controller,
      child: widget.child,
    );
  }
}
