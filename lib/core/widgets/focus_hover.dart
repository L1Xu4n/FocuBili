import 'package:flutter/material.dart';

import '../theme/focus_design.dart';

/// 统一的「悬停反馈」底座：只有一层底色动画，且与页面其它部分互不牵连。
///
/// 之前每个可触控块各自写 `MouseRegion + AnimatedContainer`，带来两个问题：
///
/// 1. **两次闪动**：底色块本身在做 [BoxDecoration] 补间，而它外层的卡片带
///    `boxShadow`。悬停时逐帧重绘会把整块卡片的阴影一起重画，浅色模式下就能
///    看见「闪两下」；深色模式阴影不可见，所以看不到。
/// 2. **布局抖动**：有的行在悬停时改字重、改内边距，文本重新排版会挤动相邻
///    元素，鼠标边缘来回进出又被触发一次。
///
/// 这里把底色拆成独立的一层：静止底色（选中态）不参与动画，悬停底色只是一层
/// [FadeTransition] 包住的纯色块，并被 [RepaintBoundary] 隔离；悬停状态只通过
/// `builder(hovered)` 改变颜色，不改字号字重与内边距。任何一层祖先都不会因为
/// 悬停而重绘，视觉上就只剩一次干净的淡入。
class FocusHoverSurface extends StatefulWidget {
  /// 创建悬停底座；[builder] 会拿到当前悬停状态，用于换文字/图标颜色。
  const FocusHoverSurface({
    super.key,
    required this.builder,
    required this.hoverColor,
    this.baseColor = Colors.transparent,
    this.borderRadius,
    this.border,
    this.padding = EdgeInsets.zero,
    this.cursor = SystemMouseCursors.click,
    this.onTap,
    this.onLongPress,
    this.onSecondaryTap,
    this.duration = FocusMotion.fast,
    this.enabled = true,
  });

  /// 内容构建函数；`hovered` 变化时重建一次（不是每帧）。
  final Widget Function(BuildContext context, bool hovered) builder;

  /// 悬停时叠加的底色。
  final Color hoverColor;

  /// 静止底色（选中态、被强调的行），不参与动画。
  final Color baseColor;

  /// 底色圆角。
  final BorderRadius? borderRadius;

  /// 静止状态的描边。
  final BoxBorder? border;

  /// 内容内边距；悬停不会改变它，因此不会引起布局变化。
  final EdgeInsetsGeometry padding;

  /// 鼠标指针形状。
  final MouseCursor cursor;

  final GestureTapCallback? onTap;
  final GestureLongPressCallback? onLongPress;
  final GestureTapCallback? onSecondaryTap;

  /// 淡入淡出时长。
  final Duration duration;

  /// 关闭后既不响应悬停也不响应点击（用于禁用态）。
  final bool enabled;

  @override
  State<FocusHoverSurface> createState() => _FocusHoverSurfaceState();
}

class _FocusHoverSurfaceState extends State<FocusHoverSurface>
    with SingleTickerProviderStateMixin {
  late final AnimationController _fade = AnimationController(
    vsync: this,
    duration: widget.duration,
  );

  bool _hovered = false;

  @override
  void didUpdateWidget(FocusHoverSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.duration != widget.duration) {
      _fade.duration = widget.duration;
    }
    if (!widget.enabled && _hovered) {
      _hovered = false;
      _fade.value = 0;
    }
  }

  @override
  void dispose() {
    _fade.dispose();
    super.dispose();
  }

  void _setHovered(bool value) {
    if (!widget.enabled || _hovered == value) {
      return;
    }
    setState(() => _hovered = value);
    if (value) {
      _fade.forward();
    } else {
      _fade.reverse();
    }
  }

  @override
  Widget build(BuildContext context) {
    final BorderRadius? radius = widget.borderRadius;
    final Widget background = Stack(
      fit: StackFit.expand,
      children: <Widget>[
        if (widget.baseColor.a > 0 || widget.border != null)
          DecoratedBox(
            decoration: BoxDecoration(
              color: widget.baseColor,
              borderRadius: radius,
              border: widget.border,
            ),
          ),
        // 唯一的动画层：纯色淡入，独立重绘边界，祖先的阴影/描边不跟着重绘。
        RepaintBoundary(
          child: IgnorePointer(
            child: FadeTransition(
              opacity: _fade,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: widget.hoverColor,
                  borderRadius: radius,
                ),
              ),
            ),
          ),
        ),
      ],
    );

    // 整个可触控块自己成一层：悬停时的底色淡入与文字变色都只脏这一层，
    // 外层卡片（带 boxShadow）不会被牵连重绘。
    return RepaintBoundary(
      child: MouseRegion(
        cursor: widget.enabled ? widget.cursor : MouseCursor.defer,
        onEnter: (_) => _setHovered(true),
        onExit: (_) => _setHovered(false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.enabled ? widget.onTap : null,
          onLongPress: widget.enabled ? widget.onLongPress : null,
          onSecondaryTap: widget.enabled ? widget.onSecondaryTap : null,
          child: Stack(
            fit: StackFit.passthrough,
            children: <Widget>[
              Positioned.fill(child: background),
              Padding(
                padding: widget.padding,
                child: widget.builder(context, _hovered),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
