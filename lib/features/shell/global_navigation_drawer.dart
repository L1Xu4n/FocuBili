import 'package:flutter/material.dart';

import '../../core/theme/v7_palette.dart';
import '../../core/widgets/v7_surface.dart';
import '../../services/bilibili_auth_service.dart';
import '../../services/subscription_service.dart';
import '../../services/visual_preferences_service.dart';
import '../common/app_network_image.dart';
import '../focus/focus_timer_controller.dart';
import '../focus/focus_timer_scope.dart';
import '../profile/app_theme_mode_controller.dart';
import 'shell_destination.dart';

/// 由主框架的 endDrawer 展示账号、护航状态和一级导航。
class GlobalNavigationDrawer extends StatelessWidget {
  /// 接收主框架的当前目的地和由首页读取的账号状态。
  const GlobalNavigationDrawer({
    super.key,
    required this.selected,
    required this.session,
    required this.subscription,
    required this.onSelect,
    required this.onClose,
    required this.onSettings,
  });

  final ShellDestination selected;
  final BilibiliSessionState session;
  final SubscriptionService subscription;
  final ValueChanged<ShellDestination> onSelect;
  final VoidCallback onClose;
  final VoidCallback onSettings;

  /// 使用共享控制器切换外观，保存失败时沿用控制器的回滚。
  Future<void> _toggleTheme(
    BuildContext context,
    AppThemeModeController controller,
    bool dark,
  ) async {
    final saved = await controller.setMode(
      dark ? ThemeMode.light : ThemeMode.dark,
    );
    if (!saved && context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('外观设置保存失败，请重试。')));
    }
  }

  /// 展示真实登录状态，头像请求失败时保留默认人物图标。
  Widget _buildAccount(BuildContext context) {
    final tokens = V7ThemeTokens.of(context);
    final account = session.isActive ? session.account : null;
    final avatarUrl = account?.avatarUrl.trim() ?? '';
    final status = switch (session.status) {
      BilibiliSessionStatus.active => '已登录',
      BilibiliSessionStatus.signedOut => '未登录',
      BilibiliSessionStatus.expired => '登录已过期',
      BilibiliSessionStatus.networkError => '暂时无法确认登录状态',
    };
    final placeholder = ColoredBox(
      color: tokens.accentSoft,
      child: Icon(Icons.person_outline_rounded, color: tokens.accentText),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 4, 0, 16),
      child: Row(
        children: [
          SizedBox.square(
            dimension: 44,
            child: ClipOval(
              child: avatarUrl.isEmpty
                  ? placeholder
                  : AppNetworkImage(
                      imageUrl: avatarUrl,
                      imageVariant: .avatar,
                      fit: BoxFit.cover,
                      excludeFromSemantics: true,
                      errorWidget: (_, _, _) => placeholder,
                    ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  account?.name ?? '账号',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                Text(status, style: TextStyle(color: tokens.textSecondary)),
              ],
            ),
          ),
          IconButton(
            key: const Key('mobile-nav-close'),
            tooltip: '关闭导航',
            onPressed: onClose,
            icon: const Icon(Icons.close_rounded),
          ),
        ],
      ),
    );
  }

  /// 显示今日专注分钟或正在进行的护航计时。
  Widget _buildFocusStatus(BuildContext context, FocusTimerController focus) {
    final tokens = V7ThemeTokens.of(context);
    final active = focus.hasActiveSession;
    final foreground = active ? tokens.accentText : tokens.textSecondary;
    final label = focus.isInPauseGrace ? '思考缓冲' : '专注护航中';
    return Container(
      key: const Key('mobile-nav-focus-status'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: active ? tokens.accentSoft : tokens.surfaceSubtle,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(
            active ? Icons.shield_outlined : Icons.timer_outlined,
            size: 18,
            color: foreground,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              active
                  ? '$label · ${focusNavigationTime(focus)}'
                  : '今日专注 ${focus.todayFocusedDuration().inMinutes} 分钟',
              style: v7TabularFiguresStyle(
                TextStyle(color: foreground),
                enabled:
                    VisualPreferencesScope.maybeOf(
                      context,
                    )?.preferences.tabularTime ??
                    true,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 从共享目的地构建可按键访问的导航行。
  Widget _buildDestination(
    BuildContext context,
    ShellDestination destination,
    int unread,
  ) {
    final tokens = V7ThemeTokens.of(context);
    final count = destination == ShellDestination.subscriptions ? unread : 0;
    return ListTile(
      key: Key('mobile-nav-item-${destination.name}'),
      minTileHeight: 48,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      leading: ExcludeSemantics(child: Icon(destination.icon, size: 20)),
      title: Text(
        destination.label,
        semanticsLabel: count > 0 ? '${destination.label}，$count 条未读' : null,
      ),
      trailing: count > 0
          ? ExcludeSemantics(child: Badge.count(count: count))
          : null,
      selected: destination == selected,
      selectedColor: tokens.accentText,
      selectedTileColor: tokens.accentSoft,
      onTap: () => onSelect(destination),
    );
  }

  /// 短屏时只滚动账号和目的地，保持设置与主题切换位于底部。
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = V7ThemeTokens.of(context);
    final themeController = AppThemeModeScope.maybeOf(context);
    final dark = theme.brightness == Brightness.dark;
    final focus = FocusTimerScope.of(context);
    return Drawer(
      width: 288,
      backgroundColor: tokens.surface,
      surfaceTintColor: Colors.transparent,
      semanticLabel: '全局导航',
      child: SafeArea(
        minimum: const EdgeInsets.fromLTRB(12, 12, 12, 10),
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                primary: false,
                child: ListenableBuilder(
                  listenable: Listenable.merge([subscription, focus]),
                  builder: (context, _) {
                    final unread = visibleSubscriptionUnread(
                      context,
                      subscription,
                      focusActive: focus.hasActiveSession,
                    );
                    return Column(
                      children: [
                        _buildAccount(context),
                        _buildFocusStatus(context, focus),
                        const SizedBox(height: 12),
                        for (final destination in ShellDestination.values)
                          _buildDestination(context, destination, unread),
                      ],
                    );
                  },
                ),
              ),
            ),
            Divider(color: tokens.border),
            Row(
              children: [
                Expanded(
                  child: ListTile(
                    key: const Key('mobile-nav-item-settings'),
                    minTileHeight: 48,
                    leading: const Icon(Icons.settings_outlined, size: 20),
                    title: const Text('设置'),
                    onTap: onSettings,
                  ),
                ),
                IconButton(
                  key: const Key('mobile-nav-toggle-theme'),
                  tooltip: dark ? '切换浅色模式' : '切换深色模式',
                  onPressed: themeController == null || themeController.saving
                      ? null
                      : () => _toggleTheme(context, themeController, dark),
                  icon: Icon(
                    dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
