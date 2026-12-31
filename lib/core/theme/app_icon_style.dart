import 'package:flutter/widgets.dart';

/// 应用内可切换的图标样式。
///
/// 只有**白底线条**一套外观：白色圆角磁贴 + 品牌线条小电视（墨镜 + 摊开的书），
/// 造型来自品牌手稿 `assets/icon/source/brand_icons_sheet.png`，由
/// `tool/extract_icon_glyph.py` 拆成线条蒙版后只换线条颜色；
/// 线条色只用 bilibili 官方粉 `#FB7299` / 官方蓝 `#00A1D6`。
/// 图标本体由 `tool/generate_app_icon.py` 生成；
/// 可执行文件的图标（.ico）在打包时固定，切换只影响应用内的展示位置
/// （导航栏、关于页、「我的」页与分享图里的应用标识）。
enum AppIconStyle {
  /// 白底 + 官方粉线条，默认样式。
  paper,

  /// 白底 + 官方蓝线条。
  sky;

  /// 应用内展示用的 512px 资源。
  String get assetPath => 'assets/icon/styles/app_icon_$name.png';

  /// 选项标题。
  String get label => switch (this) {
    AppIconStyle.paper => '白底粉线',
    AppIconStyle.sky => '白底蓝线',
  };

  /// 选项下方的颜表情说明。
  String get kaomoji => switch (this) {
    AppIconStyle.paper => '(⌐■_■)📖',
    AppIconStyle.sky => '(⌐■_■)📖',
  };

  /// 默认样式：白底粉线。
  static const AppIconStyle fallback = AppIconStyle.paper;

  /// 把本地字符串还原为枚举，未知值回到默认样式。
  static AppIconStyle fromName(String? value) {
    for (final AppIconStyle style in AppIconStyle.values) {
      if (style.name == value) {
        return style;
      }
    }
    return fallback;
  }
}

/// 读取当前选中的图标样式；缺少作用域时（组件测试）回退默认样式。
AppIconStyle appIconStyleOf(BuildContext context) {
  final AppIconStyle? style = AppIconStyleScope.maybeOf(context);
  return style ?? AppIconStyle.fallback;
}

/// 只承载「当前图标样式」的轻量作用域，避免各页面直接依赖主题控制器。
class AppIconStyleScope extends InheritedWidget {
  /// 创建图标样式作用域。
  const AppIconStyleScope({
    super.key,
    required this.style,
    required super.child,
  });

  /// 当前选中的样式。
  final AppIconStyle style;

  /// 尝试读取样式；没有作用域时返回 null。
  static AppIconStyle? maybeOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<AppIconStyleScope>()
        ?.style;
  }

  @override
  bool updateShouldNotify(AppIconStyleScope oldWidget) =>
      oldWidget.style != style;
}
