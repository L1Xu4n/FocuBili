/// 界面字体选项。
///
/// 只提供「系统默认」和随应用打包的 MiSans 两档：
/// 桌面端真正缺的是「有没有一套统一的中文字形」，而不是无穷多的字体列表；
/// 多出来的选项只会让用户反复试错，反而破坏界面一致性。
enum AppFontFamily {
  /// 沿用系统字体（Windows 上是 Segoe UI + 微软雅黑），不随应用打包。
  system(
    label: '系统默认',
    description: 'Segoe UI + 微软雅黑，和系统里其他软件保持一致',
    family: null,
  ),

  /// 小米开源的 MiSans，字重齐全，中英文混排更紧凑。
  misans(
    label: 'MiSans',
    description: '随应用内置，字形统一、数字更规整，适合长时间阅读',
    family: 'MiSans',
  );

  const AppFontFamily({
    required this.label,
    required this.description,
    required this.family,
  });

  /// 设置页显示的名称。
  final String label;

  /// 设置页显示的一句话说明。
  final String description;

  /// 传给 [ThemeData.fontFamily] 的家族名；为空表示使用系统字体。
  final String? family;

  /// 把本地字符串还原为枚举，未知值回到系统字体。
  static AppFontFamily fromName(String? value) {
    for (final AppFontFamily option in AppFontFamily.values) {
      if (option.name == value) {
        return option;
      }
    }
    return AppFontFamily.system;
  }
}
