import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../theme/v7_palette.dart';

/// 为首页铺设顶部微光，国庆红主题额外点缀五颗星。
class HomeThemeBackground extends StatelessWidget {
  /// 接收首页内容，装饰层不占用布局或点击区域。
  const HomeThemeBackground({super.key, required this.child});

  final Widget child;

  /// 将主题装饰绘制在内容下方，保留内容原有的点击与读屏行为。
  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final bool decorated =
        theme.extension<AppThemeAccent>()?.isNationalDay ?? false;
    final bool dark = theme.brightness == Brightness.dark;
    final tokens = V7ThemeTokens.of(context);
    final Color starColor =
        (dark ? const Color(0xFFE2BD72) : const Color(0xFFB98727)).withValues(
          alpha: dark ? 0.48 : 0.42,
        );
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        Positioned.fill(
          child: ExcludeSemantics(
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: tokens.bg,
                  gradient: RadialGradient(
                    center: const Alignment(0, -1),
                    radius: 0.85,
                    colors: [
                      tokens.accent.withValues(alpha: dark ? 0.045 : 0.025),
                      tokens.accent.withValues(alpha: 0),
                    ],
                  ),
                ),
                child: decorated
                    ? Stack(
                        children: [
                          _buildStar(0.10, 0.18, 16, starColor),
                          _buildStar(0.86, 0.27, 22, starColor),
                          _buildStar(0.15, 0.68, 12, starColor),
                          _buildStar(0.91, 0.77, 16, starColor),
                          _buildStar(0.63, 0.91, 13, starColor),
                        ],
                      )
                    : const SizedBox.expand(),
              ),
            ),
          ),
        ),
        child,
      ],
    );
  }

  /// 按背景宽高的相对位置放置五角星，避免屏幕尺寸变化时挤到中心文字。
  Widget _buildStar(double x, double y, double size, Color color) {
    return Align(
      alignment: FractionalOffset(x, y),
      child: Icon(Icons.star_rounded, size: size, color: color),
    );
  }
}
