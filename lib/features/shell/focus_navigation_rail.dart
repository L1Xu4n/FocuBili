import 'package:flutter/foundation.dart';
import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../core/theme/focus_design.dart';
import '../../core/theme/theme_reveal.dart';
import '../../core/widgets/focus_hover.dart';
import '../subscriptions/subscription_badge.dart';
import 'app_nav_icon.dart';
import '../profile/app_theme_mode_controller.dart';

/// 取当前组件（[context] 所在元素）的全局中心点，作为扩散动画的圆心。
Offset _globalCenter(BuildContext context) {
  final RenderObject? box = context.findRenderObject();
  if (box is RenderBox && box.hasSize) {
    return box.localToGlobal(box.size.center(Offset.zero));
  }
  return Offset.zero;
}

/// 在按钮位置发起一次圆形扩散的明暗切换。
Future<void> _toggleThemeWithReveal(
  BuildContext context,
  AppThemeModeController controller,
  Offset origin,
) async {
  final bool isDark = Theme.of(context).brightness == Brightness.dark;
  final ThemeMode target = isDark ? ThemeMode.light : ThemeMode.dark;
  await revealThemeSwitch(
    context,
    // 扩散圆用目标主题的页面底色，铺满后再真正换主题。
    // 上游 2.0.0 的 AppTheme 没有 canvasFor（V7 令牌结构）；
    // 这里直接按 FocusPalette 取目标主题的页面底色。
    targetCanvas: FocusPalette.resolve(
      scheme: FocusScheme.fallback,
      brightness: isDark ? Brightness.light : Brightness.dark,
      accent: controller.seedColor,
    ).canvas,
    origin: origin,
    apply: () async {
      await controller.setMode(target);
    },
  );
}

/// 桌面端左侧一级导航。
///
/// 形态对齐 B 站官方桌面客户端：一条固定 76px 的窄栏，图标在上（22px）、
/// 文字在下（11px），选中项只把图标和文字染成品牌粉，不加底色块；
/// 悬停给一层浅底作为「可点」的确认。旧版是 200px 宽的「图标 + 文字」横排
/// 并在顶部放品牌块，那是网页侧边栏的形态，不是桌面客户端的形态。
class FocusNavigationRail extends StatelessWidget {
  const FocusNavigationRail({
    super.key,
    required this.currentIndex,
    required this.onSelect,
    required this.onOpenSettings,
    this.header,
  });

  /// 顶部一体化区域（返回键 + 窗口拖拽）。
  ///
  /// 桌面根布局里导航栏从窗口 y=0 贯穿到底，顶部 56dp 留给返回键，
  /// 与右侧标题栏同一水平线；独立页面（没有窗口外壳）不传这个参数。
  final Widget? header;

  /// 当前一级页面索引：0 首页、1 搜索、2 清单、3 我的、4 统计。
  ///
  /// 这五项是同级页面，切换时共用 [DesktopPageMotion] 的同一组参数；
  /// 早前清单与统计走独立路由，导致「首页→搜索」和「首页→清单」是两种动效。
  final int currentIndex;

  /// 切换一级页面。
  final ValueChanged<int> onSelect;

  /// 打开外观设置。
  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context) {
    final FocusPalette palette = FocusPalette.of(context);
    final AppThemeModeController? themeMode = AppThemeModeScope.maybeOf(
      context,
    );
    final bool isDark = Theme.of(context).brightness == Brightness.dark;
    final Widget? header = this.header;
    return Container(
      width: FocusLayout.railWidth,
      // 一体式背景：整条导航栏与顶部返回区同色，右侧不再画分割线，
      // 与白色/深灰主画布靠色差自然分区。
      color: palette.rail,
      child: Column(
        children: <Widget>[
          if (header != null) header else const SizedBox(height: 10),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              children: <Widget>[
                _RailItem(
                  glyph: AppNavGlyph.home,
                  label: '首页',
                  selected: currentIndex == 0,
                  onTap: () => onSelect(0),
                ),
                // 一级导航的第二项是「订阅」：搜索改由标题栏与首页搜索框进入，
                // 不再占用导航位；未读数用角标叠在图标右上角。
                _RailItem(
                  glyph: AppNavGlyph.subscription,
                  label: '订阅',
                  selected: currentIndex == 1,
                  badgeListenable: subscriptionUnreadBadge,
                  onTap: () => onSelect(1),
                ),
                _RailItem(
                  glyph: AppNavGlyph.library,
                  label: '清单',
                  selected: currentIndex == 2,
                  onTap: () => onSelect(2),
                ),
                _RailItem(
                  glyph: AppNavGlyph.profile,
                  label: '我的',
                  selected: currentIndex == 3,
                  onTap: () => onSelect(3),
                ),
                // 统计属于第二分区：上方保留一条短分割线与上面四项分开。
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: FocusSpace.md,
                    vertical: FocusSpace.sm,
                  ),
                  child: Divider(height: 1, color: palette.border),
                ),
                _RailItem(
                  glyph: AppNavGlyph.statistics,
                  label: '统计',
                  selected: currentIndex == 4,
                  onTap: () => onSelect(4),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Column(
              children: <Widget>[
                // 官方客户端左下角这两项只有图标、不带文字。
                if (themeMode != null)
                  _RailIconButton(
                    glyph: isDark ? AppNavGlyph.sun : AppNavGlyph.moon,
                    tooltip: isDark ? '切换到浅色' : '切换到深色',
                    onTapOrigin: (Offset origin) => unawaited(
                      _toggleThemeWithReveal(context, themeMode, origin),
                    ),
                  ),
                const SizedBox(height: 14),
                _RailIconButton(
                  glyph: AppNavGlyph.settings,
                  tooltip: '设置',
                  onTap: onOpenSettings,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 单个导航项：图标在上、文字在下，选中只换色不换底板。
///
/// 尺寸按官方客户端放大过一档：图标 26、文字 11.5、项高 62，
/// 之前 22/11/56 在 76px 窄栏里显得又小又挤。
class _RailItem extends StatelessWidget {
  const _RailItem({
    required this.glyph,
    required this.label,
    required this.selected,
    this.onTap,
    this.badgeListenable,
  });

  final AppNavGlyph glyph;
  final String label;
  final bool selected;
  final VoidCallback? onTap;

  /// 未读角标数据源；为空表示不带角标。
  final ValueListenable<int>? badgeListenable;

  @override
  Widget build(BuildContext context) {
    final FocusPalette palette = FocusPalette.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Tooltip(
        message: label,
        waitDuration: const Duration(milliseconds: 500),
        child: FocusHoverSurface(
          hoverColor: palette.surface3,
          borderRadius: FocusRadius.allMd,
          onTap: onTap,
          builder: (BuildContext context, bool hovered) {
            // 选中态只换品牌色，不加底色块；悬停才给一层浅底。
            // 字号字重固定，避免悬停引起文本重排。
            final Color foreground = selected
                ? palette.accent
                : (hovered ? palette.ink1 : palette.ink2);
            return SizedBox(
              height: 52,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
                  _BadgedNavIcon(
                    glyph: glyph,
                    color: foreground,
                    badgeListenable: badgeListenable,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    label,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.visible,
                    style: TextStyle(
                      fontSize: 11,
                      height: 1.1,
                      letterSpacing: 0,
                      color: foreground,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

/// 左下角的纯图标按钮（深色/浅色、设置）。
///
/// 官方客户端这两项只有图标、没有文字，所以不再复用 [_RailItem]。
class _RailIconButton extends StatefulWidget {
  const _RailIconButton({
    this.glyph,
    this.icon,
    required this.tooltip,
    this.onTap,
    this.onTapOrigin,
  }) : assert(glyph != null || icon != null, '需要 glyph 或 icon 之一');

  final AppNavGlyph? glyph;
  final IconData? icon;
  final String tooltip;
  final VoidCallback? onTap;
  final ValueChanged<Offset>? onTapOrigin;

  @override
  State<_RailIconButton> createState() => _RailIconButtonState();
}

class _RailIconButtonState extends State<_RailIconButton> {
  @override
  Widget build(BuildContext context) {
    final FocusPalette palette = FocusPalette.of(context);
    return Tooltip(
      message: widget.tooltip,
      waitDuration: const Duration(milliseconds: 500),
      child: FocusHoverSurface(
        hoverColor: palette.surface3,
        borderRadius: FocusRadius.allMd,
        padding: const EdgeInsets.only(bottom: 2),
        onTap: widget.onTapOrigin == null
            ? widget.onTap
            : () => widget.onTapOrigin!(_globalCenter(context)),
        builder: (BuildContext context, bool hovered) {
          return SizedBox(
            width: 40,
            height: 40,
            child: Center(
              child: widget.icon != null
                  ? Icon(
                      widget.icon,
                      size: 18,
                      color: hovered ? palette.ink1 : palette.ink2,
                    )
                  : AppNavIcon(
                      glyph: widget.glyph!,
                      color: hovered ? palette.ink1 : palette.ink2,
                      size: 20,
                    ),
            ),
          );
        },
      ),
    );
  }
}

/// 导航图标 + 右上角未读角标。
class _BadgedNavIcon extends StatelessWidget {
  const _BadgedNavIcon({
    required this.glyph,
    required this.color,
    this.badgeListenable,
  });

  final AppNavGlyph glyph;
  final Color color;
  final ValueListenable<int>? badgeListenable;

  @override
  Widget build(BuildContext context) {
    final Widget icon = AppNavIcon(glyph: glyph, color: color, size: 20);
    final ValueListenable<int>? badge = badgeListenable;
    if (badge == null) {
      return icon;
    }
    final FocusPalette palette = FocusPalette.of(context);
    return ValueListenableBuilder<int>(
      valueListenable: badge,
      builder: (BuildContext context, int unread, Widget? child) {
        return Stack(
          clipBehavior: Clip.none,
          children: <Widget>[
            child!,
            if (unread > 0)
              Positioned(
                top: -4,
                right: -6,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  constraints: const BoxConstraints(minWidth: 14),
                  height: 14,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    // 未读角标沿用品牌粉：它标识「B 站内容有更新」。
                    color: palette.pink,
                    borderRadius: FocusRadius.allPill,
                  ),
                  child: Text(
                    unread > 99 ? '99+' : '$unread',
                    style: const TextStyle(
                      fontSize: 9,
                      height: 1,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFFFFFFFF),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
      child: icon,
    );
  }
}
