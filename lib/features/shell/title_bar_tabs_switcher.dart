import 'package:flutter/material.dart';

import 'title_bar_tabs.dart';

/// 标题栏筛选条的「拨轮」式切换。
///
/// 旧的一层沿一个方向转出去，新的一层从另一侧顶进来——两者**同向**移动，
/// 像用手指拨了一下滚轮；而不是两层相向淡入淡出（那种更像"交叉替换"）。
///
/// 只保留「上一组 / 当前组」两层，所以从首页直接点到清单页也只播一次，
/// 不会把中间页面也串起来转。
class TitleBarTabsSwitcher extends StatefulWidget {
  const TitleBarTabsSwitcher({
    super.key,
    required this.state,
    this.duration = const Duration(milliseconds: 260),
  });

  /// 当前要显示的筛选组；null 表示这一页没有筛选（例如首页）。
  final TitleBarTabsState? state;

  final Duration duration;

  @override
  State<TitleBarTabsSwitcher> createState() => _TitleBarTabsSwitcherState();
}

class _TitleBarTabsSwitcherState extends State<TitleBarTabsSwitcher>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: widget.duration,
    // 首帧直接落在终点，避免进场时先播一次动画。
    value: 1,
  );

  TitleBarTabsState? _current;
  TitleBarTabsState? _previous;

  /// 1：整体向上拨（旧层向上出、新层自下而上入）；-1：反向。
  int _direction = 1;

  @override
  void initState() {
    super.initState();
    _current = widget.state;
  }

  @override
  void didUpdateWidget(TitleBarTabsSwitcher oldWidget) {
    super.didUpdateWidget(oldWidget);
    final int? oldIndex = oldWidget.state?.pageIndex;
    final int? newIndex = widget.state?.pageIndex;
    if (oldIndex == newIndex) {
      // 同一页面内只是计数/选中变化：直接替换，不播拨轮动画。
      _current = widget.state;
      return;
    }
    _previous = _current;
    _current = widget.state;
    if (newIndex == null) {
      // 回到首页（没有筛选）：旧层向下收起。
      _direction = -1;
    } else if (_previous == null) {
      // 从首页进来：筛选自下而上转上来。
      _direction = 1;
    } else {
      _direction = newIndex >= oldIndex! ? 1 : -1;
    }
    _controller.forward(from: 0);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Widget _view(TitleBarTabsState state) {
    return Align(
      alignment: Alignment.centerLeft,
      child: DesktopTitleBarTabs(state: state),
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        // 位移距离取标题栏高度：整层从可视区外"拨"进来。
        final double travel = constraints.maxHeight.isFinite
            ? constraints.maxHeight
            : 52;
        return ClipRect(
          child: AnimatedBuilder(
            animation: _controller,
            builder: (BuildContext context, Widget? _) {
              final double t = Curves.easeOutCubic.transform(_controller.value);
              final bool animating = _controller.value < 1;
              return Stack(
                clipBehavior: Clip.hardEdge,
                children: <Widget>[
                  if (_previous != null && animating)
                    Transform.translate(
                      offset: Offset(0, -_direction * travel * t),
                      child: Opacity(
                        opacity: (1 - t).clamp(0.0, 1.0),
                        child: _view(_previous!),
                      ),
                    ),
                  if (_current != null)
                    Transform.translate(
                      offset: Offset(0, _direction * travel * (1 - t)),
                      child: Opacity(
                        opacity: t.clamp(0.0, 1.0),
                        child: _view(_current!),
                      ),
                    ),
                ],
              );
            },
          ),
        );
      },
    );
  }
}
