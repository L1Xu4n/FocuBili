import 'package:shared_preferences/shared_preferences.dart';

import '../core/theme/app_font.dart';

/// 允许测试用内存版 SharedPreferences 替代真实设备存储。
typedef FontPreferencesLoader = Future<SharedPreferences> Function();

/// 保存全应用的界面字体选择，不上传、不联网。
class AppFontService {
  /// 创建字体偏好服务；生产环境默认使用 SharedPreferences。
  const AppFontService({FontPreferencesLoader? preferencesLoader})
    : _preferencesLoader = preferencesLoader;

  static const String _fontKey = 'appearance.font_family';
  final FontPreferencesLoader? _preferencesLoader;

  /// 读取上次选择的字体；未设置或异常值使用系统字体。
  Future<AppFontFamily> load() async {
    final SharedPreferences preferences = await _loadPreferences();
    return AppFontFamily.fromName(preferences.getString(_fontKey));
  }

  /// 保存字体选择；底层拒绝写入时抛错供界面恢复旧值。
  Future<void> save(AppFontFamily font) async {
    final SharedPreferences preferences = await _loadPreferences();
    final bool saved = await preferences.setString(_fontKey, font.name);
    if (!saved) {
      throw StateError('无法保存界面字体');
    }
  }

  /// 获取可用的本地偏好实例，测试注入优先于真实设备插件。
  Future<SharedPreferences> _loadPreferences() {
    return _preferencesLoader?.call() ?? SharedPreferences.getInstance();
  }
}
