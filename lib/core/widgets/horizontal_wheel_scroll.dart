import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

/// 桌面横向滚动条：默认的 Material 横向 `Scrollbar` 在 Windows 上是一条
/// 又粗又常驻的灰条，夹在一行胶囊中间非常显眼。
///
/// 这里做三件事：
/// 1. 关掉该子树的自动滚动条（`scrollbars: false`）；
/// 2. 让普通竖向滚轮也能横向滚动（Flutter 桌面默认只吃 `scrollDelta.dx`，
///    触摸板横滑可以，鼠标滚轮不行）；
/// 3. 内容溢出时在两端提供轻量箭头，点击按一页宽度滚动。
///
/// 滚轮处理放在外层 [Listener]：`PointerSignalResolver` 只保留最内层
/// `Scrollable` 的回调，但 `onPointerSignal` 本身会沿命中链全部触发，
/// 所以这里能拿到事件；`dx` 明显大于 `dy` 时让给触摸板原生的横滑。
class HorizontalWheelScroll extends StatefulWidget {
  const HorizontalWheelScroll({
    super.key,
    required this.child,
    this.controller,
    this.showArrows = true,
    this.padding = EdgeInsets.zero,
  });

  final Widget child;
  final ScrollController? controller;

  /// 是否在两端显示溢出箭头。
  final bool showArrows;

  final EdgeInsetsGeometry padding;

  @override
  State<HorizontalWheelScroll> createState() => _HorizontalWheelScrollState();
}

class _HorizontalWheelScrollState extends State<HorizontalWheelScroll> {
  late final ScrollController _controller =
      widget.controller ?? ScrollController();
  bool _ownsController = false;
  bool _canBack = false;
  bool _canForward = false;

  ScrollController get _scroll => _controller;

  @override
  void initState() {
    super.initState();
    _ownsController = widget.controller == null;
    _controller.addListener(_syncArrows);
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncArrows());
  }

  @override
  void dispose() {
    _controller.removeListener(_syncArrows);
    if (_ownsController) _controller.dispose();
    super.dispose();
  }

  void _syncArrows() {
    if (!mounted || !_scroll.hasClients) return;
    final ScrollPosition position = _scroll.position;
    final bool canBack = position.pixels > position.minScrollExtent + 1;
    final bool canForward = position.pixels < position.maxScrollExtent - 1;
    if (canBack == _canBack && canForward == _canForward) return;
    setState(() {
      _canBack = canBack;
      _canForward = canForward;
    });
  }

  void _onPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    final Offset delta = event.scrollDelta;
    // 触摸板横滑（dx 为主）交给 Scrollable 自己处理，避免滚两次。
    if (delta.dy == 0 || delta.dx.abs() >= delta.dy.abs()) return;
    if (!_scroll.hasClients) return;
    final ScrollPosition position = _scroll.position;
    if (position.maxScrollExtent <= position.minScrollExtent) return;
    final double target = (position.pixels + delta.dy * 1.6).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    _scroll.animateTo(
      target,
      duration: const Duration(milliseconds: 140),
      curve: Curves.easeOutCubic,
    );
  }

  void _page(double direction) {
    if (!_scroll.hasClients) return;
    final ScrollPosition position = _scroll.position;
    final double viewport = position.viewportDimension;
    _scroll.animateTo(
      (position.pixels + direction * viewport * 0.8).clamp(
        position.minScrollExtent,
        position.maxScrollExtent,
      ),
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    final Widget scrollView = ScrollConfiguration(
      behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
      child: SingleChildScrollView(
        controller: _scroll,
        scrollDirection: Axis.horizontal,
        physics: const ClampingScrollPhysics(),
        padding: widget.padding,
        child: widget.child,
      ),
    );
    return Listener(
      onPointerSignal: _onPointerSignal,
      child: widget.showArrows
          ? Row(
              children: <Widget>[
                _OverflowArrow(
                  key: const Key('horizontal-scroll-back'),
                  icon: Icons.chevron_left_rounded,
                  visible: _canBack,
                  onTap: () => _page(-1),
                ),
                Expanded(child: scrollView),
                _OverflowArrow(
                  key: const Key('horizontal-scroll-forward'),
                  icon: Icons.chevron_right_rounded,
                  visible: _canForward,
                  onTap: () => _page(1),
                ),
              ],
            )
          : scrollView,
    );
  }
}

/// 溢出箭头：不可滚动时占位但不显示，避免布局跳动。
class _OverflowArrow extends StatelessWidget {
  const _OverflowArrow({
    super.key,
    required this.icon,
    required this.visible,
    required this.onTap,
  });

  final IconData icon;
  final bool visible;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final Color color = Theme.of(context).colorScheme.onSurfaceVariant;
    return SizedBox(
      width: 20,
      height: 30,
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 140),
        opacity: visible ? 1 : 0,
        child: IgnorePointer(
          ignoring: !visible,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(6),
            child: Icon(icon, size: 18, color: color),
          ),
        ),
      ),
    );
  }
}
