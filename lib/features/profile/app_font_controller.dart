import 'package:flutter/material.dart';

import '../../core/theme/app_font.dart';
import '../../services/app_font_service.dart';

/// 管理全应用界面字体，并在切换后通知根组件立即重建主题。
///
/// 字体只改变字形，不改字号，所以不需要像文字缩放那样影响布局计算；
/// 但必须和主题一起重建，否则已经构建的 [Text] 不会跟着换字。
class AppFontController extends ChangeNotifier {
  /// 创建字体控制器；测试可注入只使用内存的存储服务。
  AppFontController({AppFontService? service})
    : _service = service ?? const AppFontService();

  final AppFontService _service;
  AppFontFamily _font = AppFontFamily.system;
  bool _loaded = false;
  bool _saving = false;
  bool _disposed = false;
  Future<void>? _loadingFuture;

  /// 当前字体选择。
  AppFontFamily get font => _font;

  /// 是否已经从本机读取过一次。
  bool get loaded => _loaded;

  /// 是否正在保存，保存期间界面禁用重复点击。
  bool get saving => _saving;

  /// 传给 [ThemeData.fontFamily] 的家族名，为空表示系统字体。
  String? get fontFamily => _font.family;

  /// 只读取一次偏好；多个页面同时请求时共用同一个异步任务。
  Future<void> initialize() async {
    if (_loaded) {
      return;
    }
    _loadingFuture ??= _load();
    await _loadingFuture;
    _loadingFuture = null;
  }

  /// 立即应用新字体并持久化；保存失败时恢复旧值并返回 false。
  Future<bool> setFont(AppFontFamily font) async {
    if (!_loaded) {
      await initialize();
    }
    if (_saving || font == _font) {
      return !_saving;
    }
    final AppFontFamily previous = _font;
    _font = font;
    _saving = true;
    _notify();
    try {
      await _service.save(font);
      return true;
    } on Object {
      _font = previous;
      return false;
    } finally {
      _saving = false;
      _notify();
    }
  }

  /// 读取本机字体偏好；读取异常时保持系统字体，保证应用可启动。
  Future<void> _load() async {
    try {
      _font = await _service.load();
    } on Object {
      _font = AppFontFamily.system;
    }
    _loaded = true;
    _notify();
  }

  /// 控制器未释放时才通知界面，避免异步读取完成后访问失效对象。
  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  /// 标记已释放，停止后续异步任务刷新界面。
  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// 把全应用唯一的字体控制器提供给设置页。
class AppFontScope extends InheritedNotifier<AppFontController> {
  /// 创建字体作用域，让依赖页面在字体变化时自动重建。
  const AppFontScope({
    super.key,
    required AppFontController controller,
    required super.child,
  }) : super(notifier: controller);

  /// 读取字体控制器；缺少作用域的独立组件测试返回 null。
  static AppFontController? maybeOf(BuildContext context) {
    return context.dependOnInheritedWidgetOfExactType<AppFontScope>()?.notifier;
  }

  /// 读取必需的字体控制器。
  static AppFontController of(BuildContext context) {
    final AppFontController? controller = maybeOf(context);
    assert(controller != null, 'No AppFontScope found in context.');
    return controller!;
  }
}
