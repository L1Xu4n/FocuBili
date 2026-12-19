import 'package:flutter/material.dart';

import '../../services/workspace_layout_service.dart';

export '../../services/workspace_layout_service.dart';

/// 管理桌面工作台的尺寸偏好，并在用户拖动滑杆后立即重排界面。
class WorkspaceLayoutController extends ChangeNotifier {
  /// 创建布局控制器；测试可注入只使用内存的存储服务。
  WorkspaceLayoutController({WorkspaceLayoutService? service})
    : _service = service ?? const WorkspaceLayoutService();

  final WorkspaceLayoutService _service;
  WorkspaceLayoutPreferences _value = const WorkspaceLayoutPreferences();
  bool _loaded = false;
  bool _saving = false;
  bool _disposed = false;
  Future<void>? _loadingFuture;

  /// 当前尺寸偏好。
  WorkspaceLayoutPreferences get preferences => _value;

  /// 是否已经从本机读取过一次。
  bool get loaded => _loaded;

  /// 是否正在保存。
  bool get saving => _saving;

  /// 只读取一次偏好；多个页面同时请求时共用同一个异步任务。
  Future<void> initialize() async {
    if (_loaded) {
      return;
    }
    _loadingFuture ??= _load();
    await _loadingFuture;
    _loadingFuture = null;
  }

  /// 立即应用新的尺寸并持久化；写入失败时恢复旧值。
  Future<bool> update(WorkspaceLayoutPreferences next) async {
    if (!_loaded) {
      await initialize();
    }
    if (_saving || next == _value) {
      return !_saving;
    }
    final WorkspaceLayoutPreferences previous = _value;
    _value = next;
    _saving = true;
    _notify();
    try {
      await _service.save(next);
      return true;
    } on Object {
      _value = previous;
      return false;
    } finally {
      _saving = false;
      _notify();
    }
  }

  /// 恢复默认尺寸，供设置页的「恢复默认」按钮调用。
  Future<bool> reset() => update(const WorkspaceLayoutPreferences());

  /// 读取本机偏好；读取异常时保持默认值，保证应用可启动。
  Future<void> _load() async {
    try {
      _value = await _service.load();
    } on Object {
      _value = const WorkspaceLayoutPreferences();
    }
    _loaded = true;
    _notify();
  }

  /// 控制器未释放时才通知界面。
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

/// 把全应用唯一的布局控制器提供给首页与设置页。
class WorkspaceLayoutScope
    extends InheritedNotifier<WorkspaceLayoutController> {
  /// 创建布局作用域。
  const WorkspaceLayoutScope({
    super.key,
    required WorkspaceLayoutController controller,
    required super.child,
  }) : super(notifier: controller);

  /// 读取布局控制器；缺少作用域时返回 null，组件使用默认尺寸。
  static WorkspaceLayoutController? maybeOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<WorkspaceLayoutScope>()
        ?.notifier;
  }

  /// 读取布局控制器或默认尺寸快照。
  static WorkspaceLayoutPreferences preferencesOf(BuildContext context) {
    return maybeOf(context)?.preferences ?? const WorkspaceLayoutPreferences();
  }
}
