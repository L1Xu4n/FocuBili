import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../core/theme/focus_design.dart';

/// 颜表情字库。
///
/// B 站小电视的原型本身就是一张「(・ω・)」脸，播放动作沿用这个隐喻：
/// 一张会随状态变表情的脸，比通用播放三角更贴产品身份。
/// 面部分只使用 CJK 全角标点与希腊字母，Windows 的 Segoe UI / 微软雅黑
/// 都能直接渲染，不依赖任何图标字体或 emoji 字体。
abstract final class FocusKaomoji {
  /// 静止：待播放。
  static const String idle = '(・ω・)';

  /// 悬停：情绪上扬。
  static const String hover = '(＞ω＜)';

  /// 播放中：专注。
  static const String playing = '(⌐■_■)';

  /// 已完成。
  static const String done = '(￣▽￣)';

  /// 继续学习：写字状态。
  static const String writing = '(｀・ω・´)✎';

  /// 阅读 / 学习清单。
  static const String reading = '(⌐■_■)📖';

  /// 颜表情依赖的字体回退链。顺序按 Windows → macOS → 通用排列。
  static const List<String> fontFallback = <String>[
    'Segoe UI',
    'Microsoft YaHei',
    'PingFang SC',
    'Noto Sans CJK SC',
    'sans-serif',
  ];

  /// 生成指定字号的表情文本样式。
  static TextStyle style({
    required double fontSize,
    required Color color,
    FontWeight fontWeight = FontWeight.w600,
  }) {
    return TextStyle(
      fontSize: fontSize,
      height: 1,
      color: color,
      fontWeight: fontWeight,
      letterSpacing: 0,
      fontFamilyFallback: fontFallback,
    );
  }
}

/// 以颜表情充当播放键的按钮。
///
/// 尺寸由 [height] 驱动：字号按高度等比换算，保证 40 到 96 像素都能放得下。
/// [showAntenna] 为真时补上小电视的两根兔耳天线，只在大尺寸下使用，
/// 小于 56 像素时天线会糊成一团，因此外部应传 false。
class FocusKaomojiPlay extends StatefulWidget {
  /// 创建颜表情播放键。
  const FocusKaomojiPlay({
    super.key,
    this.height = 54,
    this.playing = false,
    this.done = false,
    this.showAntenna = false,
    this.onTap,
    this.background,
    this.foreground,
    this.tooltip,
  });

  /// 控件高度；宽度按 1:1（圆形）或 1.36:1（电视形）推导。
  final double height;

  /// 是否处于播放状态，决定脸部表情。
  final bool playing;

  /// 是否已完成，优先级低于播放状态。
  final bool done;

  /// 是否绘制兔耳天线。
  final bool showAntenna;

  /// 点击回调；为空时按钮不可交互。
  final VoidCallback? onTap;

  /// 屏幕底色，默认白色（贴近设计稿封面上的白圆键）。
  final Color? background;

  /// 表情与描边颜色。
  final Color? foreground;

  /// 悬停提示。
  final String? tooltip;

  @override
  State<FocusKaomojiPlay> createState() => _FocusKaomojiPlayState();
}

class _FocusKaomojiPlayState extends State<FocusKaomojiPlay> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final FocusPalette palette = FocusPalette.of(context);
    final Color background = widget.background ?? palette.surface;
    final Color foreground = widget.foreground ?? palette.ink1;

    final String face = widget.playing
        ? FocusKaomoji.playing
        : (widget.done
              ? FocusKaomoji.done
              : (_hovered ? FocusKaomoji.hover : FocusKaomoji.idle));

    // 颜表情约 3.3 个 em 宽，字号取高度的 0.19 能留出安全内边距。
    final double fontSize = widget.height * 0.19;
    final double screenHeight = widget.showAntenna
        ? widget.height * 0.82
        : widget.height;
    final double width = widget.showAntenna
        ? widget.height * 1.36
        : widget.height;

    final Widget screen = AnimatedContainer(
      duration: FocusMotion.fast,
      curve: FocusMotion.curve,
      width: width,
      height: screenHeight,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(
          screenHeight * (widget.showAntenna ? 0.26 : 0.5),
        ),
        border: Border.all(
          color: _hovered
              ? foreground.withValues(alpha: 0.34)
              : foreground.withValues(alpha: 0.16),
        ),
        boxShadow: FocusShadow.level1,
      ),
      child: Text(
        face,
        maxLines: 1,
        softWrap: false,
        style: FocusKaomoji.style(fontSize: fontSize, color: foreground),
      ),
    );

    Widget content = widget.showAntenna
        ? SizedBox(
            width: width,
            height: widget.height,
            child: Stack(
              alignment: Alignment.bottomCenter,
              children: <Widget>[
                Positioned(
                  top: 0,
                  child: _Antenna(
                    spread: width * 0.13,
                    length: widget.height * 0.22,
                    color: foreground.withValues(alpha: 0.55),
                  ),
                ),
                screen,
              ],
            ),
          )
        : screen;

    // 悬停换表情与点击是两件事：封面整块已经绑了点击，
    // 这里仍要保留 hover 才看得到表情变化。
    content = MouseRegion(
      cursor: widget.onTap != null
          ? SystemMouseCursors.click
          : MouseCursor.defer,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: widget.onTap != null
          ? GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: widget.onTap,
              child: content,
            )
          : content,
    );

    if (widget.tooltip != null) {
      content = Tooltip(message: widget.tooltip!, child: content);
    }
    return content;
  }
}

/// 小电视的两根兔耳天线，向外张开。
class _Antenna extends StatelessWidget {
  const _Antenna({
    required this.spread,
    required this.length,
    required this.color,
  });

  final double spread;
  final double length;
  final Color color;

  @override
  Widget build(BuildContext context) {
    Widget leg(double degrees) {
      return Transform.rotate(
        angle: degrees * 3.1415926535897932 / 180,
        child: Container(
          width: 2,
          height: length,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(1),
          ),
        ),
      );
    }

    return SizedBox(
      width: spread * 2 + 2,
      height: length,
      child: Stack(
        children: <Widget>[
          Positioned(left: 0, top: 0, child: leg(-22)),
          Positioned(right: 0, top: 0, child: leg(22)),
        ],
      ),
    );
  }
}
