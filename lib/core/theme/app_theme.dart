import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'focus_palette.dart';
import 'v7_palette.dart';

export 'focus_palette.dart';

/// 集中保存应用主题，避免每个页面重复定义颜色和控件样式。
abstract final class AppTheme {
  static const Color _brandColor = Color(0xFF1677FF);

  /// 国庆红的持久化色值，与设置页色块使用同一个常量。
  static const int nationalDayRedValue = 0xFFCE2D35;

  /// 国庆红的原始主题色，同时用于识别首页的节日装饰。
  static const Color nationalDayRed = Color(nationalDayRedValue);

  /// 根据页面明暗背景返回可读的 Android 状态栏与导航栏图标颜色。
  static SystemUiOverlayStyle systemOverlayStyle(Brightness brightness) {
    final bool isLight = brightness == Brightness.light;
    return SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: isLight ? Brightness.dark : Brightness.light,
      statusBarBrightness: isLight ? Brightness.light : Brightness.dark,
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarDividerColor: Colors.transparent,
      systemNavigationBarIconBrightness: isLight
          ? Brightness.dark
          : Brightness.light,
    );
  }

  /// 创建跟随品牌蓝色的浅色 Material 3 主题。
  static ThemeData light({Color seedColor = _brandColor}) {
    return _buildTheme(Brightness.light, seedColor);
  }

  /// 创建适合夜间观看的深色 Material 3 主题。
  static ThemeData dark({Color seedColor = _brandColor}) {
    return _buildTheme(Brightness.dark, seedColor);
  }

  /// 将 V7 的颜色角色应用到原有 Material 3 控件。
  static ThemeData _buildTheme(Brightness brightness, Color seedColor) {
    final tokens = V7ThemeTokens.resolve(
      brightness: brightness,
      seedColor: seedColor,
    );
    final subtle = Color.alphaBlend(tokens.surfaceSubtle, tokens.surface);
    final hover = Color.alphaBlend(tokens.surfaceHover, tokens.surface);
    final accentContainer = Color.alphaBlend(tokens.accentSoft, tokens.surface);
    final dark = brightness == Brightness.dark;
    final colors =
        ColorScheme.fromSeed(
          seedColor: seedColor,
          brightness: brightness,
          dynamicSchemeVariant: seedColor == _brandColor
              ? DynamicSchemeVariant.tonalSpot
              : DynamicSchemeVariant.fidelity,
        ).copyWith(
          primary: tokens.accentText,
          onPrimary: tokens.accentText.computeLuminance() > 0.179
              ? Colors.black
              : Colors.white,
          primaryContainer: accentContainer,
          onPrimaryContainer: tokens.accentText,
          secondaryContainer: accentContainer,
          onSecondaryContainer: tokens.accentText,
          surface: tokens.surface,
          onSurface: tokens.text,
          onSurfaceVariant: tokens.textSecondary,
          surfaceDim: tokens.railBg,
          surfaceBright: dark ? hover : tokens.surface,
          surfaceContainerLowest: dark ? tokens.railBg : tokens.surface,
          surfaceContainerLow: dark ? tokens.bg : tokens.railBg,
          surfaceContainer: dark ? tokens.surface : subtle,
          surfaceContainerHigh: dark ? subtle : hover,
          surfaceContainerHighest: hover,
          outline: tokens.borderStrong,
          outlineVariant: tokens.border,
          surfaceTint: tokens.accent,
          error: tokens.danger,
          onError: dark ? Colors.black : Colors.white,
          errorContainer: Color.alphaBlend(tokens.dangerSoft, tokens.surface),
          onErrorContainer: tokens.danger,
        );
    final cardRadius = BorderRadius.circular(16);
    final inputRadius = BorderRadius.circular(12);
    final inputBorder = OutlineInputBorder(
      borderRadius: inputRadius,
      borderSide: BorderSide.none,
    );
    final navigationIndicator = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(12),
    );
    return ThemeData(
      useMaterial3: true,
      colorScheme: colors,
      extensions: [
        AppThemeAccent(seedColor: seedColor),
        tokens,
        // 桌面端调色板扩展（浅深两套），供 FocusKit 等桌面组件取色。
        brightness == Brightness.dark ? FocusPalette.dark : FocusPalette.light,
      ],
      scaffoldBackgroundColor: tokens.bg,
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith<Color>((states) {
          if (states.contains(WidgetState.disabled)) {
            return tokens.text.withValues(alpha: 0.38);
          }
          return states.contains(WidgetState.selected)
              ? const Color(0xFFFFF8F2)
              : tokens.textSecondary;
        }),
        trackColor: WidgetStateProperty.resolveWith<Color?>((states) {
          if (states.contains(WidgetState.disabled)) return null;
          return states.contains(WidgetState.selected)
              ? tokens.buttonFill
              : hover;
        }),
        trackOutlineColor: WidgetStateProperty.resolveWith<Color?>((states) {
          if (states.contains(WidgetState.disabled)) return null;
          return states.contains(WidgetState.selected)
              ? Colors.transparent
              : tokens.borderStrong;
        }),
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        color: tokens.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: cardRadius,
          side: BorderSide(color: tokens.border),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: subtle,
        hintStyle: TextStyle(color: tokens.textSecondary),
        border: inputBorder,
        focusedBorder: inputBorder.copyWith(
          borderSide: BorderSide(color: tokens.accentText, width: 1.5),
        ),
      ),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: tokens.accentText,
        selectionColor: tokens.accentBorder,
        selectionHandleColor: tokens.accentText,
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: tokens.bg,
        surfaceTintColor: Colors.transparent,
        systemOverlayStyle: systemOverlayStyle(brightness),
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: tokens.railBg,
        indicatorColor: tokens.accentSoft,
        indicatorShape: navigationIndicator,
        selectedIconTheme: IconThemeData(color: tokens.accentText),
        unselectedIconTheme: IconThemeData(color: tokens.textSecondary),
        selectedLabelTextStyle: TextStyle(color: tokens.accentText),
        unselectedLabelTextStyle: TextStyle(color: tokens.textSecondary),
      ),
      navigationBarTheme: NavigationBarThemeData(
        height: 72,
        backgroundColor: tokens.railBg,
        surfaceTintColor: Colors.transparent,
        indicatorColor: tokens.accentSoft,
        indicatorShape: navigationIndicator,
        iconTheme: WidgetStateProperty.resolveWith<IconThemeData>((states) {
          return IconThemeData(
            color: states.contains(WidgetState.selected)
                ? tokens.accentText
                : tokens.textSecondary,
          );
        }),
        labelTextStyle: WidgetStateProperty.resolveWith<TextStyle>((states) {
          return TextStyle(
            color: states.contains(WidgetState.selected)
                ? tokens.accentText
                : tokens.textSecondary,
          );
        }),
      ),
      filledButtonTheme: const FilledButtonThemeData(
        style: ButtonStyle(
          elevation: WidgetStatePropertyAll(0),
          shape: WidgetStatePropertyAll(StadiumBorder()),
          surfaceTintColor: WidgetStatePropertyAll(Colors.transparent),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: subtle,
        selectedColor: accentContainer,
        side: BorderSide(color: tokens.border),
        shape: const StadiumBorder(),
      ),
      dividerTheme: DividerThemeData(color: tokens.border, thickness: 1),
      dialogTheme: DialogThemeData(
        backgroundColor: tokens.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: cardRadius),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: tokens.surface,
        surfaceTintColor: Colors.transparent,
        dragHandleColor: tokens.borderStrong,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: cardRadius.topLeft),
        ),
      ),
    );
  }
}

/// 保留未经明暗模式调整的主题色，让背景装饰准确跟随用户选择。
class AppThemeAccent extends ThemeExtension<AppThemeAccent> {
  /// 保存本次主题的原始强调色。
  const AppThemeAccent({required this.seedColor});

  final Color seedColor;

  /// 判断用户是否选中了国庆红，避免深色主题调亮后的颜色影响识别。
  bool get isNationalDay => seedColor == AppTheme.nationalDayRed;

  /// 创建更新强调色的主题扩展副本。
  @override
  AppThemeAccent copyWith({Color? seedColor}) =>
      AppThemeAccent(seedColor: seedColor ?? this.seedColor);

  /// 在主题切换动画中平滑过渡原始强调色。
  @override
  AppThemeAccent lerp(covariant AppThemeAccent? other, double t) {
    if (other == null) return this;
    return AppThemeAccent(
      seedColor: Color.lerp(seedColor, other.seedColor, t)!,
    );
  }
}
