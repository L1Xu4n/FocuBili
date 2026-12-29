import 'package:flutter/material.dart';

import '../theme/focus_palette.dart';

/// 「UP」线框小角标：只用来标识这一行是 UP 主名字，不抢强调色。
///
/// 官方 PC 的视频卡在 UP 名前放一个 1px 描边的小方块，比纯文字更好认，
/// 在浅色与深色下都能保持轻量。
class UpBadge extends StatelessWidget {
  /// 创建角标；[color] 缺省用当前主题的弱化文字色。
  const UpBadge({super.key, this.color});

  /// 描边与文字颜色。
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final Color foreground = color ?? FocusPalette.of(context).ink3;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 1),
      decoration: BoxDecoration(
        border: Border.all(
          color: foreground.withValues(alpha: 0.7),
          width: 0.8,
        ),
        borderRadius: BorderRadius.circular(3),
      ),
      child: Text(
        'UP',
        style: TextStyle(
          fontSize: 8.5,
          height: 1.2,
          letterSpacing: 0,
          fontWeight: FontWeight.w600,
          color: foreground,
        ),
      ),
    );
  }
}

/// 视频卡封面底部的轻暗色渐变：只压住下半部分，托住时长又不糊掉封面字。
const LinearGradient kVideoCoverGradient = LinearGradient(
  begin: Alignment.bottomCenter,
  end: Alignment.topCenter,
  colors: <Color>[Color(0x94000000), Color(0x00000000)],
  stops: <double>[0, 0.55],
);

/// 封面右下角的时长文字（11.5sp 纯白，不加黑色胶囊）。
TextStyle videoDurationStyle() => const TextStyle(
  fontSize: 11.5,
  height: 1.2,
  fontWeight: FontWeight.w600,
  color: Color(0xFFFFFFFF),
  shadows: <Shadow>[Shadow(color: Color(0x66000000), blurRadius: 2)],
);

/// 封面右上角的状态/分 P 角标（半透明黑底）。
BoxDecoration videoCornerBadgeDecoration({Color? background}) => BoxDecoration(
  color: background ?? const Color(0xA6000000),
  borderRadius: BorderRadius.circular(4),
);

/// 卡片标题：14sp / 1.35 / 最多两行。
TextStyle videoCardTitleStyle(Color color) => TextStyle(
  fontSize: 14,
  height: 1.35,
  fontWeight: FontWeight.w600,
  color: color,
);

/// 卡片元信息行（UP 名 · 时间）：12sp。
TextStyle videoCardMetaStyle(Color color) =>
    TextStyle(fontSize: 12, height: 1.5, color: color);
