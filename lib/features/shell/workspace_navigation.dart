import 'package:flutter/material.dart';

/// 把一级导航的状态和「回到主界面」的能力暴露给被压栈的页面。
///
/// 主框架负责注册真正的页面切换函数；播放器、学习清单等被压栈的页面
/// 只需在左侧画同一条导航栏，点一下就先把栈弹回主界面，再切换一级页面。
/// 这样「除了设置页，其他界面都保留导航栏」不需要每个页面各自实现一套。
class WorkspaceNavigationController extends ChangeNotifier {
  int _index = 0;
  void Function(int index)? _select;
  bool Function()? _goBack;
  VoidCallback? _openSearch;
  VoidCallback? _openLearningList;
  VoidCallback? _openStatistics;
  VoidCallback? _openSettings;

  /// 主框架当前的一级页面索引。
  int get index => _index;

  /// 主框架是否已经挂载；未挂载时被压栈页面不画导航栏。
  bool get attached => _select != null;

  /// 由主框架注册四个导航动作；重复挂载时覆盖旧回调。
  void attach({
    required void Function(int index) select,
    required bool Function() goBack,
    required VoidCallback openSearch,
    required VoidCallback openLearningList,
    required VoidCallback openStatistics,
    required VoidCallback openSettings,
  }) {
    _select = select;
    _goBack = goBack;
    _openSearch = openSearch;
    _openLearningList = openLearningList;
    _openStatistics = openStatistics;
    _openSettings = openSettings;
  }

  /// 主框架销毁时解除注册，避免被压栈页面调用到已失效的回调。
  void detach() {
    _select = null;
    _goBack = null;
    _openSearch = null;
    _openLearningList = null;
    _openStatistics = null;
    _openSettings = null;
  }

  /// 主框架同步自己的一级页面索引，使被压栈页面的导航栏选中态保持一致。
  void syncIndex(int index) {
    if (_index == index) {
      return;
    }
    _index = index;
    notifyListeners();
  }

  /// 切换一级页面。
  void select(int index) => _select?.call(index);

  /// 回到上一个访问过的一级页面；没有历史时回到首页。
  ///
  /// 返回 `false` 表示已经无处可回（首页且没有历史），调用方应交给系统处理。
  bool goBack() => _goBack?.call() ?? false;

  /// 打开搜索页。搜索不再占用一级索引，由标题栏与首页搜索框走这个入口。
  void openSearch() => _openSearch?.call();

  /// 打开学习清单。
  void openLearningList() => _openLearningList?.call();

  /// 打开专注统计。
  void openStatistics() => _openStatistics?.call();

  /// 打开设置。
  void openSettings() => _openSettings?.call();
}

/// 标记「外层窗口外壳已经画了左侧一体化导航栏」。
///
/// 桌面根布局把导航栏提到窗口级（从 y=0 贯穿到底），页面里的
/// [WorkspaceNavigationFrame] 再画一条就会出现两条 64px 的竖栏。
/// 独立页面（测试、非 Windows 平台）没有这层作用域，仍由 Frame 自己画。
class DesktopRailScope extends InheritedWidget {
  /// 创建标记作用域。
  const DesktopRailScope({
    super.key,
    required this.present,
    required super.child,
  });

  /// 外层是否已经在画导航栏。
  final bool present;

  /// 读取外层是否已画导航栏；缺少作用域时返回 false。
  static bool presentOf(BuildContext context) {
    return context
            .dependOnInheritedWidgetOfExactType<DesktopRailScope>()
            ?.present ??
        false;
  }

  @override
  bool updateShouldNotify(DesktopRailScope oldWidget) =>
      oldWidget.present != present;
}

/// 把一级导航控制器放到导航器之上，让被压栈的页面也能读取。
class WorkspaceNavigationScope
    extends InheritedNotifier<WorkspaceNavigationController> {
  /// 创建导航作用域。
  const WorkspaceNavigationScope({
    super.key,
    required WorkspaceNavigationController controller,
    required super.child,
  }) : super(notifier: controller);

  /// 读取导航控制器；缺少作用域（例如独立页面测试）时返回 null。
  static WorkspaceNavigationController? maybeOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<WorkspaceNavigationScope>()
        ?.notifier;
  }
}
