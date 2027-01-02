import 'package:flutter/material.dart';

import 'focus_design.dart';

/// 随明暗模式切换的语义色组。
///
/// 页面里需要「画布底 / 卡片底 / 描边 / 主次文字 / 强调色」时用它，
/// 不要用 `Theme.of(context).colorScheme.surface` 去猜语义。
///
/// 强调色现在带一整套交互态：`accent`（常态）、`accentHover`、`accentPressed`、
/// `accentSoft`（胶囊底）、`accentRow`（列表当前行底）、`accentBorder`（当前行描边）。
/// 它们都由 [resolve] 从同一个种子色现算，换成任意用户强调色时这套状态仍然自洽。
class FocusPalette extends ThemeExtension<FocusPalette> {
  const FocusPalette({
    required this.canvas,
    required this.rail,
    required this.surface,
    required this.surface2,
    required this.surface3,
    required this.input,
    required this.border,
    required this.borderStrong,
    required this.ink1,
    required this.ink2,
    required this.ink3,
    required this.accent,
    required this.accentHover,
    required this.accentPressed,
    required this.accentSoft,
    required this.accentRow,
    required this.accentBorder,
    required this.pink,
    required this.pinkSoft,
  });

  /// 页面画布底。
  final Color canvas;

  /// 左侧导航 Rail / 右侧固定抽屉底色。
  ///
  /// 深色下它比卡片更低一档（`#1F2023`），比画布高一档，三者才分得清。
  final Color rail;

  final Color surface;
  final Color surface2;
  final Color surface3;

  /// 内嵌输入框底色（比卡片再低一档）。
  final Color input;

  final Color border;
  final Color borderStrong;
  final Color ink1;
  final Color ink2;
  final Color ink3;

  /// 强调色常态。
  final Color accent;

  /// 强调色 hover。
  final Color accentHover;

  /// 强调色 pressed。
  final Color accentPressed;

  /// 强调色浅底，用于状态胶囊、选中标签。
  final Color accentSoft;

  /// 列表当前行底。
  final Color accentRow;

  /// 列表当前行描边。
  final Color accentBorder;

  final Color pink;
  final Color pinkSoft;

  /// 标准配色（靛蓝 + 冷灰）的浅色骨架，强调色由 [resolve] 覆盖。
  static const FocusPalette light = FocusPalette(
    canvas: FocusColors.canvas,
    rail: FocusColors.surface,
    surface: FocusColors.surface,
    surface2: FocusColors.surface2,
    surface3: FocusColors.surface3,
    input: FocusColors.surface2,
    border: FocusColors.border,
    borderStrong: FocusColors.borderStrong,
    ink1: FocusColors.ink1,
    ink2: FocusColors.ink2,
    ink3: FocusColors.ink3,
    accent: FocusColors.accent,
    accentHover: Color(0xFF3E50C4),
    accentPressed: Color(0xFF3546AE),
    accentSoft: FocusColors.primarySoft,
    accentRow: Color(0xFFEEF1FA),
    accentBorder: Color(0xFFC7CFEC),
    pink: FocusColors.pink,
    pinkSoft: FocusColors.pinkSoft,
  );

  /// 标准配色的深色骨架。粉色在深底上提亮一档，保证可读。
  static const FocusPalette dark = FocusPalette(
    canvas: FocusColors.darkCanvas,
    rail: Color(0xFF171C26),
    surface: FocusColors.darkSurface,
    surface2: Color(0xFF1F2632),
    surface3: Color(0xFF252D3B),
    input: Color(0xFF141922),
    border: FocusColors.darkBorder,
    borderStrong: Color(0xFF3A4356),
    ink1: FocusColors.darkInk1,
    ink2: FocusColors.darkInk2,
    ink3: Color(0xFF7F8A9E),
    accent: Color(0xFF8E9CF2),
    accentHover: Color(0xFF7D8BE0),
    accentPressed: Color(0xFF6C79C6),
    accentSoft: Color(0xFF232B3F),
    accentRow: Color(0xFF1E2436),
    accentBorder: Color(0xFF3B4667),
    pink: Color(0xFFFF7EA3),
    pinkSoft: Color(0xFF33212C),
  );

  /// 按「配色方案 + 明暗 + 强调色」组装最终语义色。
  ///
  /// 骨架（画布/卡片/描边/文字）来自方案，强调色与它的浅底、当前行底色
  /// 由用户选择的色值现算，保证同一个强调色在浅底和深底上都够清晰。
  static FocusPalette resolve({
    required FocusScheme scheme,
    required Brightness brightness,
    required Color accent,
  }) {
    final FocusPalette base = scheme.paletteFor(brightness);
    final bool isLight = brightness == Brightness.light;
    final Color readable = _readableAccent(accent, base.surface, brightness);
    // hover / pressed 统一往黑推一档：不依赖具体品牌色，换任何强调色都成立。
    final Color hover = Color.lerp(
      readable,
      Colors.black,
      isLight ? 0.12 : 0.08,
    )!;
    final Color pressed = Color.lerp(
      readable,
      Colors.black,
      isLight ? 0.24 : 0.18,
    )!;
    final double softAlpha = isLight ? 0.12 : 0.16;
    final double rowAlpha = isLight ? 0.08 : 0.12;
    final double borderAlpha = isLight ? 0.28 : 0.35;
    return base.copyWith(
      accent: readable,
      accentHover: hover,
      accentPressed: pressed,
      accentSoft: Color.alphaBlend(
        readable.withValues(alpha: softAlpha),
        base.surface,
      ),
      accentRow: Color.alphaBlend(
        readable.withValues(alpha: rowAlpha),
        base.surface,
      ),
      accentBorder: readable.withValues(alpha: borderAlpha),
    );
  }

  /// 把强调色往黑/白推，直到与卡片底色对比度达到 3.2。
  ///
  /// 官方品牌色（如 `#FB7299`）本身就落在 2.6 左右，按 4.5 硬调会把它压成
  /// 一杯脏玫瑰，认不出是 B 站粉；3.2 是 WCAG 对图标/大字的门槛，
  /// 既保留官方观感，又不至于让标签和进度条糊在底色里。
  static Color _readableAccent(
    Color seed,
    Color surface,
    Brightness brightness,
  ) {
    final Color target = brightness == Brightness.dark
        ? Colors.white
        : Colors.black;
    final double background = surface.computeLuminance();
    for (int step = 0; step <= 20; step++) {
      final Color candidate = Color.lerp(seed, target, step / 20)!;
      final double luminance = candidate.computeLuminance();
      final double contrast = luminance > background
          ? (luminance + 0.05) / (background + 0.05)
          : (background + 0.05) / (luminance + 0.05);
      if (contrast >= 3.2) {
        return candidate;
      }
    }
    return target;
  }

  /// 读取当前主题语义色；缺失时回退浅色，避免测试环境缺扩展时报错。
  static FocusPalette of(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return theme.extension<FocusPalette>() ??
        (theme.brightness == Brightness.light ? light : dark);
  }

  @override
  FocusPalette copyWith({
    Color? canvas,
    Color? rail,
    Color? surface,
    Color? surface2,
    Color? surface3,
    Color? input,
    Color? border,
    Color? borderStrong,
    Color? ink1,
    Color? ink2,
    Color? ink3,
    Color? accent,
    Color? accentHover,
    Color? accentPressed,
    Color? accentSoft,
    Color? accentRow,
    Color? accentBorder,
    Color? pink,
    Color? pinkSoft,
  }) {
    return FocusPalette(
      canvas: canvas ?? this.canvas,
      rail: rail ?? this.rail,
      surface: surface ?? this.surface,
      surface2: surface2 ?? this.surface2,
      surface3: surface3 ?? this.surface3,
      input: input ?? this.input,
      border: border ?? this.border,
      borderStrong: borderStrong ?? this.borderStrong,
      ink1: ink1 ?? this.ink1,
      ink2: ink2 ?? this.ink2,
      ink3: ink3 ?? this.ink3,
      accent: accent ?? this.accent,
      accentHover: accentHover ?? this.accentHover,
      accentPressed: accentPressed ?? this.accentPressed,
      accentSoft: accentSoft ?? this.accentSoft,
      accentRow: accentRow ?? this.accentRow,
      accentBorder: accentBorder ?? this.accentBorder,
      pink: pink ?? this.pink,
      pinkSoft: pinkSoft ?? this.pinkSoft,
    );
  }

  @override
  FocusPalette lerp(covariant FocusPalette? other, double t) {
    if (other == null) return this;
    return FocusPalette(
      canvas: Color.lerp(canvas, other.canvas, t)!,
      rail: Color.lerp(rail, other.rail, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      surface2: Color.lerp(surface2, other.surface2, t)!,
      surface3: Color.lerp(surface3, other.surface3, t)!,
      input: Color.lerp(input, other.input, t)!,
      border: Color.lerp(border, other.border, t)!,
      borderStrong: Color.lerp(borderStrong, other.borderStrong, t)!,
      ink1: Color.lerp(ink1, other.ink1, t)!,
      ink2: Color.lerp(ink2, other.ink2, t)!,
      ink3: Color.lerp(ink3, other.ink3, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      accentHover: Color.lerp(accentHover, other.accentHover, t)!,
      accentPressed: Color.lerp(accentPressed, other.accentPressed, t)!,
      accentSoft: Color.lerp(accentSoft, other.accentSoft, t)!,
      accentRow: Color.lerp(accentRow, other.accentRow, t)!,
      accentBorder: Color.lerp(accentBorder, other.accentBorder, t)!,
      pink: Color.lerp(pink, other.pink, t)!,
      pinkSoft: Color.lerp(pinkSoft, other.pinkSoft, t)!,
    );
  }
}

/// 整套界面配色方案：决定画布、卡片、描边与文字的中性骨架。
///
/// 默认是 [FocusScheme.focusBlue]（`RGB(0,174,236)` 焦点蓝 + 官方中性灰骨架）；
/// 官方粉、官网蓝与项目早期的靛蓝冷灰都保留为可选项。
enum FocusScheme {
  /// 焦点蓝：PC 端主品牌色（`RGB(0,174,236)`），默认方案。
  focusBlue('焦点蓝', 'Cyan-Blue 主蓝 + 官方中性灰，桌面端默认', Color(0xFF00AEEC)),

  /// B 站官方粉：白底、官方灰分隔线、官方粉强调。
  bilibili('B 站官方', '官方粉 + 官方灰，贴近网页与客户端', Color(0xFFFB7299)),

  /// B 站官网蓝：同一套官方中性色，强调换成官网蓝。
  bilibiliBlue('B 站官网蓝', '官方蓝 + 官方灰，偏工具感', Color(0xFF00AEEC)),

  /// 本项目早期的靛蓝冷灰方案（非官方观感），保留为可选项。
  standard('标准', '靛蓝 + 冷灰，桌面工具感', Color(0xFF1677FF));

  const FocusScheme(this.label, this.description, this.defaultAccent);

  /// 方案名称。
  final String label;

  /// 方案一句话说明。
  final String description;

  /// 切换到该方案时使用的默认强调色。
  final Color defaultAccent;

  /// 取该方案在当前明暗下的中性骨架（强调色随后由 [FocusPalette.resolve] 覆盖）。
  FocusPalette paletteFor(Brightness brightness) {
    final bool isLight = brightness == Brightness.light;
    return switch (this) {
      FocusScheme.standard => isLight ? FocusPalette.light : FocusPalette.dark,
      FocusScheme.focusBlue ||
      FocusScheme.bilibili ||
      FocusScheme.bilibiliBlue => isLight ? biliLight : biliDark,
    };
  }

  /// 把本地字符串还原为枚举，未知值回到默认方案。
  static FocusScheme fromName(String? value) {
    for (final FocusScheme scheme in FocusScheme.values) {
      if (scheme.name == value) {
        return scheme;
      }
    }
    return FocusScheme.fallback;
  }

  /// 应用默认方案：焦点蓝 + 官方中性灰。
  static const FocusScheme fallback = FocusScheme.focusBlue;

  /// 官方浅色中性色：画布纯白、导航 `#F6F7F8`、功能卡片 `#F7F8FA`，
  /// 卡片描边 `rgba(0,0,0,0.06)`；嵌套小块与输入框回到纯白。
  ///
  /// 卡片比画布略暗一档（而不是更亮），这样纯白画布上仍能看出卡片边界，
  /// 首页 Bento 与订阅源条也不会糊成一片白。
  static const FocusPalette biliLight = FocusPalette(
    canvas: FocusColors.shellCanvasLight,
    rail: FocusColors.shellRailLight,
    surface: FocusColors.shellCardLight,
    surface2: FocusColors.shellNestedLight,
    surface3: FocusColors.shellHoverLight,
    input: FocusColors.shellInputLight,
    border: FocusColors.shellBorderLight,
    borderStrong: FocusColors.shellBorderStrongLight,
    ink1: Color(0xFF18191C),
    ink2: Color(0xFF61666D),
    ink3: Color(0xFF9499A0),
    accent: Color(0xFFFB7299),
    accentHover: Color(0xFFF25C86),
    accentPressed: Color(0xFFE04E77),
    accentSoft: Color(0xFFFFF1F5),
    accentRow: Color(0xFFFFF4F7),
    accentBorder: Color(0xFFFBD0DE),
    pink: Color(0xFFFB7299),
    pinkSoft: Color(0xFFFFE6EE),
  );

  /// 官方深色骨架：画布 `#17181A`、Rail `#1F2023`、卡片 `#222429`、
  /// 嵌套小块 `#1C1E22`、hover `#2A2D34`、搜索框 `#26282C`，
  /// 描边 `rgba(255,255,255,0.08)`。
  static const FocusPalette biliDark = FocusPalette(
    canvas: FocusColors.shellCanvasDark,
    rail: FocusColors.shellRailDark,
    surface: FocusColors.shellCardDark,
    surface2: FocusColors.shellNestedDark,
    surface3: FocusColors.shellHoverDark,
    input: FocusColors.shellInputDark,
    border: FocusColors.shellBorderDark,
    borderStrong: FocusColors.shellBorderStrongDark,
    ink1: FocusColors.deepInk1,
    ink2: FocusColors.deepInk2,
    ink3: FocusColors.deepInk3,
    accent: Color(0xFFFF6699),
    accentHover: Color(0xFFE85C8A),
    accentPressed: Color(0xFFD14E7A),
    accentSoft: Color(0xFF33212A),
    accentRow: Color(0xFF2E2027),
    accentBorder: Color(0xFF5A3346),
    pink: Color(0xFFFF6699),
    pinkSoft: Color(0xFF33212A),
  );
}
