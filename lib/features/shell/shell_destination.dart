import 'package:flutter/material.dart';

import '../../models/focus_session.dart';
import '../../services/subscription_service.dart';
import '../../services/visual_preferences_service.dart';
import '../focus/focus_timer_controller.dart';

/// 固定的一级目的地。设置独立使用现有路由。
enum ShellDestination {
  home('首页', Icons.home_outlined),
  search('搜索', Icons.search_rounded),
  learning('学习', Icons.menu_book_outlined),
  subscriptions('焦点订阅', Icons.rss_feed),
  profile('我的', Icons.person_outline_rounded);

  /// 将目的地的标签和图标提供给侧栏与抽屉。
  const ShellDestination(this.label, this.icon);

  final String label;
  final IconData icon;
}

/// 子页面通过此作用域复用同一个导航与设置入口。
class MainShellScope extends InheritedWidget {
  /// 提供当前主框架的导航操作。
  const MainShellScope({
    super.key,
    required this.openNavigationDrawer,
    required this.selectDestination,
    required this.openSettings,
    required super.child,
  });

  final VoidCallback openNavigationDrawer;
  final ValueChanged<ShellDestination> selectDestination;
  final VoidCallback openSettings;

  /// 独立页面没有主框架时返回空值，由调用方使用原本的路由。
  static MainShellScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<MainShellScope>();

  /// 读取主框架内必需的导航作用域。
  static MainShellScope of(BuildContext context) {
    final scope = maybeOf(context);
    assert(scope != null, '当前页面缺少 MainShellScope。');
    return scope!;
  }

  /// 当导航回调所属的主框架变化时更新依赖页面。
  @override
  bool updateShouldNotify(MainShellScope oldWidget) =>
      openNavigationDrawer != oldWidget.openNavigationDrawer ||
      selectDestination != oldWidget.selectDestination ||
      openSettings != oldWidget.openSettings;
}

/// 给导航图标与读屏文案提供同一份受护航和外观偏好控制的未读数。
int visibleSubscriptionUnread(
  BuildContext context,
  SubscriptionService subscription, {
  required bool focusActive,
}) {
  final preferences = VisualPreferencesScope.maybeOf(context)?.preferences;
  return subscription.enabled &&
          !focusActive &&
          (preferences?.showUnreadBadge ?? true)
      ? subscription.unreadCount
      : 0;
}

/// 按会话模式显示缓冲倒计时、自由正计时或计划剩余时间。
String focusNavigationTime(FocusTimerController controller) {
  final grace = controller.isInPauseGrace;
  final elapsed =
      controller.activeSession?.mode == FocusSessionMode.free && !grace;
  final duration = grace
      ? controller.pauseGraceRemaining
      : elapsed
      ? controller.elapsedDuration
      : controller.remainingDuration;
  final seconds = elapsed
      ? duration.inSeconds
      : (duration.inMilliseconds + 999) ~/ 1000;
  final hours = seconds ~/ 3600;
  final minutes = (seconds ~/ 60 % 60).toString().padLeft(2, '0');
  final rest = (seconds % 60).toString().padLeft(2, '0');
  return hours > 0 ? '$hours:$minutes:$rest' : '$minutes:$rest';
}
