import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/layout/adaptive_layout.dart';
import '../../core/theme/focus_design.dart';
import '../../core/theme/focus_palette.dart';
import '../../core/widgets/focus_hover.dart';
import '../../models/public_profile.dart';
import '../../models/subscription.dart';
import '../../services/focus_notification_service.dart';
import '../../services/subscription_service.dart';
import '../profile/collection_detail_page.dart';
import '../shell/desktop_window_chrome.dart';
import '../profile/user_profile_page.dart';
import 'subscription_badge.dart';
import 'subscription_history_page.dart';
import 'subscription_updates_page.dart'
    show SubscriptionAddSourceDialog, SubscriptionSourceImage;

/// 从右侧滑出「焦点订阅设置 / 管理来源」抽屉（480–520px）。
///
/// 之前是全屏 push 一个页面：左侧一级导航被整页盖住，返回后还要重新找位置。
/// 抽屉只在右侧占一条，背后的订阅列表保持可见，关闭时什么都不用刷新——
/// 服务是同一个实例，增删停用来源会通过 `ListenableBuilder` 立刻反映到列表。
Future<void> showSubscriptionSettingsDrawer(
  BuildContext context, {
  required SubscriptionService service,
  FocusNotificationService notificationService =
      const FocusNotificationService(),
}) {
  // 抽屉是路由级浮层，barrier 只覆盖 Navigator；标题栏与导航栏在它外面，
  // 这里补一层同色遮罩，整窗才是一块完整的暗色。
  final NavigatorState navigator = Navigator.of(context, rootNavigator: true);
  pushDesktopWindowScrim(() {
    if (navigator.canPop()) navigator.pop();
  });
  return _showDrawer(
    context,
    service: service,
    notificationService: notificationService,
  ).whenComplete(popDesktopWindowScrim);
}

Future<void> _showDrawer(
  BuildContext context, {
  required SubscriptionService service,
  required FocusNotificationService notificationService,
}) {
  // 桌面端是居中的浮动卡片（四个圆角），窄窗口才用贴边抽屉：
  // 后者在 1280 宽窗口里像第二个页面，和「设置」这种轻量操作不匹配。
  final bool floating =
      MediaQuery.sizeOf(context).width >= AdaptiveLayout.workspaceBreakpoint;
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: '关闭焦点订阅设置',
    barrierColor: desktopWindowScrimColor,
    transitionDuration: Duration(milliseconds: floating ? 180 : 220),
    pageBuilder: (BuildContext context, _, _) => floating
        ? Center(
            child: _SettingsDrawerPanel(
              service: service,
              notificationService: notificationService,
              floating: true,
            ),
          )
        : Align(
            alignment: Alignment.centerRight,
            child: _SettingsDrawerPanel(
              service: service,
              notificationService: notificationService,
            ),
          ),
    transitionBuilder:
        (
          BuildContext context,
          Animation<double> animation,
          Animation<double> secondaryAnimation,
          Widget child,
        ) {
          final Animation<double> curved = CurvedAnimation(
            parent: animation,
            curve: Curves.easeOutCubic,
            reverseCurve: Curves.easeInCubic,
          );
          if (floating) {
            // 浮卡：轻微放大 + 淡入，与遮罩同时结束，不会「先暗后弹」。
            return FadeTransition(
              opacity: curved,
              child: ScaleTransition(
                scale: Tween<double>(begin: 0.97, end: 1).animate(curved),
                child: child,
              ),
            );
          }
          return SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(1, 0),
              end: Offset.zero,
            ).animate(curved),
            child: child,
          );
        },
  );
}

/// 设置抽屉本体。
class _SettingsDrawerPanel extends StatefulWidget {
  const _SettingsDrawerPanel({
    required this.service,
    required this.notificationService,
    this.floating = false,
  });

  final SubscriptionService service;
  final FocusNotificationService notificationService;

  /// 桌面端居中浮动卡片（四角圆角、固定最大高度）；false 时是右侧贴边抽屉。
  final bool floating;

  @override
  State<_SettingsDrawerPanel> createState() => _SettingsDrawerPanelState();
}

class _SettingsDrawerPanelState extends State<_SettingsDrawerPanel> {
  SubscriptionService get _service => widget.service;
  bool _busy = false;
  final Set<String> _selected = {};
  bool get _selecting => _selected.isNotEmpty;

  @override
  void initState() {
    super.initState();
    _service.addListener(_syncUnreadBadge);
    unawaited(_service.initialize());
  }

  @override
  void dispose() {
    _service.removeListener(_syncUnreadBadge);
    super.dispose();
  }

  void _syncUnreadBadge() {
    updateSubscriptionUnreadBadge(
      _service.feed.where((item) => item.readAt == null).length,
    );
  }

  void _message(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _action(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (_) {
      _message('操作未保存，请稍后重试。');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _notifications(bool value) async {
    await _action(() async {
      if (value) {
        final bool allowed = await widget.notificationService
            .requestPermission();
        if (!mounted) return;
        if (!allowed) {
          _message('通知未获授权，更新列表仍可使用。');
          return;
        }
      }
      await _service.setNotificationsEnabled(value);
    });
  }

  Future<void> _background(bool value) async {
    await _action(() async {
      await _service.setBackgroundRefreshEnabled(value);
      if (!value || !mounted || !_service.showAndroidBatteryGuidance) return;
      await showDialog<void>(
        context: context,
        builder: (BuildContext dialog) => AlertDialog(
          title: const Text('让每小时检查更可靠'),
          content: const Text(
            '建议将应用省电设置为“无限制”，在多任务界面加锁，并开启自启动。系统仍可能延后检查；强行停止后需重新打开应用。',
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('知道了'),
            ),
          ],
        ),
      );
    });
  }

  Future<void> _addSource() => _action(() async {
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => SubscriptionAddSourceDialog(service: _service),
    );
  });

  Future<void> _openSource(SubscriptionSource source) async {
    if (_selecting) {
      _toggleSource(source);
      return;
    }
    final NavigatorState navigator = Navigator.of(context);
    // 先收起抽屉再进详情：详情页是整页路由，抽屉留着会压在它上面。
    navigator.pop();
    await navigator.push<void>(
      MaterialPageRoute(
        builder: (_) => source.kind == SubscriptionKind.creator
            ? UserProfilePage(
                mid: source.mid,
                initialName: source.name,
                initialAvatarUrl: source.imageUrl,
                publicContentService: _service.content,
                subscriptionService: _service,
              )
            : CollectionDetailPage(
                collection: CreatorCollection(
                  id: source.seasonId!,
                  ownerMid: source.mid,
                  title: source.name,
                  coverUrl: source.imageUrl,
                  description: '',
                  totalCount: _service.checkpoint(source.key)?.total ?? 0,
                  previewVideos: const <CreatorVideo>[],
                ),
                publicContentService: _service.content,
                subscriptionService: _service,
              ),
      ),
    );
  }

  Future<void> _openHistory(SubscriptionSource source) async {
    final NavigatorState navigator = Navigator.of(context);
    navigator.pop();
    await navigator.push<void>(
      MaterialPageRoute(
        builder: (_) =>
            SubscriptionHistoryPage(service: _service, source: source),
      ),
    );
  }

  void _toggleSource(SubscriptionSource source) => setState(() {
    if (!_selected.remove(source.key)) _selected.add(source.key);
  });

  Future<void> _deleteSources(Set<String> keys) async {
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialog) => AlertDialog(
        title: const Text('删除订阅源'),
        content: Text('删除所选 ${keys.length} 个订阅源？已有更新历史、笔记和学习任务保留。'),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _action(() async {
      await _service.deleteSources(keys);
      if (mounted) setState(_selected.clear);
    });
  }

  /// 来源状态文案：和窄屏设置页保持同一套判断，不出现两处口径。
  String _sourceStatus(SubscriptionSource source) {
    if (source.paused) return '已暂停 · 历史保留';
    final SourceCheckpoint? checkpoint = _service.checkpoint(source.key);
    if (checkpoint?.error != null) {
      return checkpoint?.initialized == true ? '更新检查失败 · 请重试' : '获取内容失败 · 请重试';
    }
    if (checkpoint?.initialized == true) return '已订阅更新';
    return source.kind == SubscriptionKind.creator ? '正在读取最近两页' : '正在读取合集首尾';
  }

  @override
  Widget build(BuildContext context) {
    final FocusPalette palette = FocusPalette.of(context);
    final bool floating = widget.floating;
    final double width = floating
        ? 560
        : (MediaQuery.sizeOf(context).width * 0.42).clamp(480.0, 520.0);
    // 浮卡高度按窗口给一个上限，内部列表自己滚动，不做全高铺满。
    final double height = floating
        ? (MediaQuery.sizeOf(context).height * 0.78).clamp(420.0, 660.0)
        : double.infinity;
    return ListenableBuilder(
      listenable: _service,
      builder: (BuildContext context, _) {
        return SizedBox(
          width: width,
          height: height,
          child: Material(
            color: palette.surface,
            clipBehavior: Clip.antiAlias,
            elevation: floating ? 18 : 0,
            shadowColor: floating ? Colors.black.withValues(alpha: 0.4) : null,
            borderRadius: floating
                ? BorderRadius.circular(FocusRadius.lg)
                : const BorderRadius.horizontal(
                    left: Radius.circular(FocusRadius.lg),
                  ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                _header(context, palette),
                Container(height: 1, color: palette.border),
                if (_service.storageError != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
                    child: Text(
                      _service.storageError!,
                      style: FocusText.caption.copyWith(
                        color: FocusColors.warn,
                      ),
                    ),
                  ),
                if (_service.refreshing || _busy)
                  const LinearProgressIndicator(minHeight: 2),
                Expanded(
                  child: ListView(
                    key: const Key('subscription-settings-drawer'),
                    padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
                    children: <Widget>[
                      _switchCard(context, palette),
                      const SizedBox(height: 18),
                      _sourceHeader(context, palette),
                      const SizedBox(height: 10),
                      if (_service.sources.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          child: Text(
                            'UP 主和合集只读取部分内容建立基线。历史导入与更新提醒相互独立。',
                            style: FocusText.caption.copyWith(
                              color: palette.ink2,
                            ),
                          ),
                        ),
                      for (final SubscriptionSource source in _service.sources)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: _sourceRow(context, palette, source),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _header(BuildContext context, FocusPalette palette) {
    return SizedBox(
      height: 56,
      child: Row(
        children: <Widget>[
          const SizedBox(width: 20),
          Expanded(
            child: Text(
              '焦点订阅设置',
              style: FocusText.sectionTitle.copyWith(
                color: palette.ink1,
                fontSize: 15,
              ),
            ),
          ),
          _DrawerIconButton(
            buttonKey: const Key('subscription-drawer-refresh'),
            icon: Icons.refresh_rounded,
            tooltip: '检查更新',
            onTap: !_service.enabled || _service.refreshing
                ? null
                : () => _action(() => _service.refresh(manual: true)),
          ),
          _DrawerIconButton(
            buttonKey: const Key('subscription-drawer-close'),
            icon: Icons.close_rounded,
            tooltip: '关闭',
            onTap: () => Navigator.of(context).pop(),
          ),
          const SizedBox(width: 8),
        ],
      ),
    );
  }

  /// 三个开关收进一张带分割线的分组卡片。
  Widget _switchCard(BuildContext context, FocusPalette palette) {
    final List<Widget> rows = <Widget>[
      _SwitchRow(
        title: '开启焦点订阅',
        subtitle: '启动、回到前台、手动及前台每小时检查更新。',
        value: _service.enabled,
        onChanged: _busy
            ? null
            : (bool value) => _action(() => _service.setEnabled(value)),
      ),
      if (_service.enabled) ...<Widget>[
        _divider(palette),
        _SwitchRow(
          title: '系统通知（默认关闭）',
          subtitle: '明确开启时才请求权限；专注期间只更新角标。',
          value: _service.notificationsEnabled,
          onChanged: _busy ? null : _notifications,
        ),
        _divider(palette),
        _SwitchRow(
          switchKey: const Key('subscription-drawer-background-switch'),
          title: _service.backgroundCheckLabel,
          subtitle: _service.backgroundRefreshSupported
              ? _service.backgroundCheckDescription
              : '${_service.backgroundCheckDescription}\n系统暂未允许原生后台检查，当前使用前台检查。',
          value: _service.backgroundRefreshEnabled,
          onChanged:
              _busy ||
                  (!_service.backgroundRefreshSupported &&
                      !_service.backgroundRefreshEnabled)
              ? null
              : _background,
        ),
        _divider(palette),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
          child: Text(
            _service.lastBackgroundCheckAt == null
                ? '最近后台检查：尚无记录'
                : '最近后台检查：${_service.lastBackgroundCheckAt!.toLocal().toString().split('.').first}',
            style: FocusText.meta.copyWith(color: palette.ink3),
          ),
        ),
      ],
    ];
    return Container(
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: FocusRadius.allMd,
        border: Border.all(color: palette.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: rows,
      ),
    );
  }

  Widget _divider(FocusPalette palette) => Container(
    height: 1,
    margin: const EdgeInsets.symmetric(horizontal: 14),
    color: palette.border,
  );

  /// 「订阅源 (x/50)」标题与主蓝胶囊「添加」同一行右对齐。
  Widget _sourceHeader(BuildContext context, FocusPalette palette) {
    if (_selecting) {
      return Row(
        children: <Widget>[
          Text(
            '已选 ${_selected.length} 个来源',
            style: FocusText.caption.copyWith(
              color: palette.ink1,
              fontWeight: FontWeight.w700,
            ),
          ),
          const Spacer(),
          _SmallOutlinedButton(
            label: '全选',
            onTap: () => setState(() {
              if (_selected.length == _service.sources.length) {
                _selected.clear();
              } else {
                _selected
                  ..clear()
                  ..addAll(_service.sources.map((s) => s.key));
              }
            }),
          ),
          const SizedBox(width: 6),
          _SmallOutlinedButton(
            label: '暂停',
            onTap: _busy
                ? null
                : () => _action(() async {
                    await _service.pauseSources(
                      Set<String>.of(_selected),
                      true,
                    );
                    if (mounted) setState(_selected.clear);
                  }),
          ),
          const SizedBox(width: 6),
          _SmallOutlinedButton(
            label: '恢复',
            onTap: _busy
                ? null
                : () => _action(() async {
                    await _service.pauseSources(
                      Set<String>.of(_selected),
                      false,
                    );
                    if (mounted) setState(_selected.clear);
                  }),
          ),
          const SizedBox(width: 6),
          _SmallOutlinedButton(
            label: '删除',
            danger: true,
            onTap: _busy
                ? null
                : () => _deleteSources(Set<String>.of(_selected)),
          ),
          const SizedBox(width: 6),
          _SmallOutlinedButton(
            label: '取消',
            onTap: () => setState(_selected.clear),
          ),
        ],
      );
    }
    return Row(
      children: <Widget>[
        Text(
          '订阅源（${_service.sources.length}/${_service.maxSources}）',
          style: FocusText.sectionTitle.copyWith(
            color: palette.ink1,
            fontSize: 14,
          ),
        ),
        const Spacer(),
        _PrimaryPillButton(
          buttonKey: const Key('subscription-drawer-add-source'),
          label: '+ 添加 UP 主或 UGC 合集',
          onTap: _busy ? null : _addSource,
        ),
      ],
    );
  }

  Widget _sourceRow(
    BuildContext context,
    FocusPalette palette,
    SubscriptionSource source,
  ) {
    final bool selected = _selected.contains(source.key);
    final SourceCheckpoint? checkpoint = _service.checkpoint(source.key);
    return FocusHoverSurface(
      key: ValueKey('subscription-source-${source.key}'),
      hoverColor: palette.surface3,
      baseColor: selected ? palette.accentRow : palette.surface2,
      border: Border.all(
        color: selected ? palette.accentBorder : palette.border,
      ),
      borderRadius: FocusRadius.allMd,
      padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
      onTap: () => _openSource(source),
      onLongPress: () => _toggleSource(source),
      builder: (BuildContext context, bool hovered) {
        return Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: <Widget>[
            SizedBox(
              width: 38,
              height: 38,
              child: SubscriptionSourceImage(source: source),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(
                    source.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: FocusText.caption.copyWith(
                      color: palette.ink1,
                      fontWeight: FontWeight.w600,
                      fontSize: 13,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${source.kind == SubscriptionKind.creator ? 'UP主' : 'UGC合集'} '
                    '${source.kind == SubscriptionKind.creator ? source.mid : source.seasonId}'
                    ' · ${_sourceStatus(source)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: FocusText.meta.copyWith(color: palette.ink3),
                  ),
                  if (checkpoint?.error != null)
                    Text(
                      checkpoint!.error!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: FocusText.meta.copyWith(color: FocusColors.warn),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            // 右侧紧凑按钮组：历史 / 暂停 / 删除，不再把整行撑成一条长空白。
            _SmallOutlinedButton(
              label: '历史',
              onTap: () => _openHistory(source),
            ),
            const SizedBox(width: 6),
            _SmallOutlinedButton(
              label: source.paused ? '恢复' : '暂停',
              onTap: _busy
                  ? null
                  : () => _action(
                      () => _service.pauseSource(source.key, !source.paused),
                    ),
            ),
            const SizedBox(width: 6),
            _SmallOutlinedButton(
              label: '删除',
              danger: true,
              onTap: _busy ? null : () => _deleteSources({source.key}),
            ),
          ],
        );
      },
    );
  }
}

/// 设置抽屉里的开关行：标题 + 说明 + 右侧开关，比 `SwitchListTile` 更紧凑。
class _SwitchRow extends StatelessWidget {
  const _SwitchRow({
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
    this.switchKey,
  });

  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final Key? switchKey;

  @override
  Widget build(BuildContext context) {
    final FocusPalette palette = FocusPalette.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  title,
                  style: FocusText.caption.copyWith(
                    color: palette.ink1,
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: FocusText.meta.copyWith(color: palette.ink3),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Switch(
            key: switchKey,
            value: value,
            onChanged: onChanged,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
        ],
      ),
    );
  }
}

/// 抽屉左上角 / 右上角的方形图标按钮。
class _DrawerIconButton extends StatelessWidget {
  const _DrawerIconButton({
    required this.buttonKey,
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final Key buttonKey;
  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final FocusPalette palette = FocusPalette.of(context);
    return Tooltip(
      message: tooltip,
      child: FocusHoverSurface(
        key: buttonKey,
        hoverColor: palette.surface2,
        borderRadius: FocusRadius.allSm,
        padding: const EdgeInsets.all(8),
        onTap: onTap,
        enabled: onTap != null,
        builder: (BuildContext context, bool _) => Icon(
          icon,
          size: 18,
          color: onTap == null ? palette.ink3 : palette.ink2,
        ),
      ),
    );
  }
}

/// 小号描边按钮：来源条目右侧的「历史 / 暂停 / 删除」。
class _SmallOutlinedButton extends StatelessWidget {
  const _SmallOutlinedButton({
    required this.label,
    required this.onTap,
    this.danger = false,
  });

  final String label;
  final VoidCallback? onTap;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final FocusPalette palette = FocusPalette.of(context);
    final Color foreground = onTap == null
        ? palette.ink3
        : (danger ? FocusColors.danger : palette.ink2);
    return FocusHoverSurface(
      hoverColor: danger ? palette.pinkSoft : palette.surface3,
      borderRadius: FocusRadius.allPill,
      border: Border.all(color: palette.border),
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      onTap: onTap,
      enabled: onTap != null,
      builder: (BuildContext context, bool _) => Text(
        label,
        maxLines: 1,
        style: FocusText.meta.copyWith(
          fontSize: 11.5,
          color: foreground,
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }
}

/// 主蓝胶囊按钮：`+ 添加 UP 主或 UGC 合集`。
class _PrimaryPillButton extends StatelessWidget {
  const _PrimaryPillButton({
    required this.buttonKey,
    required this.label,
    required this.onTap,
  });

  final Key buttonKey;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final FocusPalette palette = FocusPalette.of(context);
    final bool enabled = onTap != null;
    return FocusHoverSurface(
      key: buttonKey,
      hoverColor: palette.accentHover,
      baseColor: enabled ? palette.accent : palette.surface3,
      borderRadius: FocusRadius.allPill,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      onTap: onTap,
      enabled: enabled,
      builder: (BuildContext context, bool hovered) => Text(
        label,
        maxLines: 1,
        style: FocusText.meta.copyWith(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: enabled ? const Color(0xFFFFFFFF) : palette.ink3,
        ),
      ),
    );
  }
}
