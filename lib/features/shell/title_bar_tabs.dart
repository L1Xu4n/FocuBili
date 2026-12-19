import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../core/theme/focus_design.dart';
import '../../core/theme/focus_palette.dart';
import '../../core/widgets/focus_hover.dart';

/// 标题栏状态筛选的一项：稳定 key + 文案 + 当前计数。
@immutable
class TitleBarTab {
  const TitleBarTab({
    required this.tabKey,
    required this.label,
    required this.count,
  });

  /// 稳定标识（订阅页用筛选枚举名，清单页用状态枚举名）。
  final String tabKey;

  /// Tab 上显示的名称。
  final String label;

  /// 当前维度下的条目数；0 时不画角标。
  final int count;

  @override
  bool operator ==(Object other) =>
      other is TitleBarTab &&
      other.tabKey == tabKey &&
      other.label == label &&
      other.count == count;

  @override
  int get hashCode => Object.hash(tabKey, label, count);
}

/// 页面交给标题栏渲染的状态。
///
/// 标题栏画在 Navigator 之外，拿不到页面 State，所以页面把「当前选中 +
/// 各维度计数 + 切换回调」发布到这里；页面销毁时清空，标题栏自动收回 Tab。
@immutable
class TitleBarTabsState {
  const TitleBarTabsState({
    required this.owner,
    required this.pageIndex,
    required this.selectedKey,
    required this.tabs,
    required this.onSelect,
  });

  /// 发布者身份，避免 A 页面销毁时清掉 B 页面刚发布的状态。
  final Object owner;

  /// 发布者对应的一级页面索引；标题栏只在当前页面就是它时才显示这组 Tab。
  final int pageIndex;

  /// 当前选中的 tabKey。
  final String selectedKey;

  final List<TitleBarTab> tabs;

  /// 切换回调，参数是 [TitleBarTab.tabKey]。
  final ValueChanged<String> onSelect;

  @override
  bool operator ==(Object other) =>
      other is TitleBarTabsState &&
      identical(other.owner, owner) &&
      other.pageIndex == pageIndex &&
      other.selectedKey == selectedKey &&
      listEquals(other.tabs, tabs) &&
      other.onSelect == onSelect;

  @override
  int get hashCode => Object.hash(
    owner,
    pageIndex,
    selectedKey,
    Object.hashAll(tabs),
    onSelect,
  );
}

/// 各个一级页面最近一次发布的筛选状态，按页面索引缓存。
///
/// 不能只存「最后一次发布」：页面切走后不会重建，切回来时若没有重新发布，
/// Tab 就会一直消失（订阅 ↔ 清单来回切几次必现）。按索引缓存后，
/// 标题栏只要按当前 index 取值，切页天然恢复。
final ValueNotifier<Map<int, TitleBarTabsState>> titleBarTabsByPage =
    ValueNotifier<Map<int, TitleBarTabsState>>(
      const <int, TitleBarTabsState>{},
    );

/// 发布某个页面的筛选状态。
void publishTitleBarTabs(TitleBarTabsState state) {
  final Map<int, TitleBarTabsState> next = Map<int, TitleBarTabsState>.of(
    titleBarTabsByPage.value,
  );
  next[state.pageIndex] = state;
  titleBarTabsByPage.value = next;
}

/// 页面销毁时清掉自己的那一条，避免留下指向已卸载页面的回调。
void clearTitleBarTabs(Object owner) {
  final Map<int, TitleBarTabsState> current = titleBarTabsByPage.value;
  final Map<int, TitleBarTabsState> next = <int, TitleBarTabsState>{
    for (final MapEntry<int, TitleBarTabsState> entry in current.entries)
      if (!identical(entry.value.owner, owner)) entry.key: entry.value,
  };
  if (next.length != current.length) {
    titleBarTabsByPage.value = next;
  }
}

/// 取某个一级页面的筛选状态。
TitleBarTabsState? titleBarTabsFor(int pageIndex) =>
    titleBarTabsByPage.value[pageIndex];

/// 标题栏里的页面状态筛选 Tab。
///
/// 文字 + 计数角标 + 短下划线，放在 `FocuBili` 字标右侧、搜索框左侧的留白里。
/// 空间不足时自动折叠成一个筛选按钮，点开是同一组选项。
class DesktopTitleBarTabs extends StatelessWidget {
  const DesktopTitleBarTabs({
    super.key,
    required this.state,
    this.compactBreakpoint = 380,
  });

  final TitleBarTabsState state;

  /// 低于这个宽度就折叠成图标按钮；四个 Tab 的完整宽度约 400。
  final double compactBreakpoint;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        if (constraints.maxWidth < compactBreakpoint) {
          return _CompactFilterButton(state: state);
        }
        return SingleChildScrollView(
          key: const Key('desktop-title-bar-tabs'),
          scrollDirection: Axis.horizontal,
          physics: const ClampingScrollPhysics(),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              for (final TitleBarTab tab in state.tabs)
                _Tab(
                  key: Key('desktop-title-bar-tab-${tab.tabKey}'),
                  tab: tab,
                  selected: tab.tabKey == state.selectedKey,
                  onTap: () => state.onSelect(tab.tabKey),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// 单个 Tab：文字 + 角标 + 选中时的短下划线。
class _Tab extends StatelessWidget {
  const _Tab({
    super.key,
    required this.tab,
    required this.selected,
    required this.onTap,
  });

  final TitleBarTab tab;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final FocusPalette palette = FocusPalette.of(context);
    final Color foreground = selected ? palette.ink1 : palette.ink2;
    return FocusHoverSurface(
      hoverColor: palette.surface2,
      // 选中态不铺底色块：官方 PC 顶栏只用「文字加深 + 计数变主色 + 底部指示条」
      // 表达选中，整块胶囊底色会显得比真实客户端重一档。
      baseColor: Colors.transparent,
      borderRadius: FocusRadius.allSm,
      // 相邻 Tab 间距 32 = 左右各 16 的内边距（官方顶栏的疏朗感）。
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      onTap: onTap,
      builder: (BuildContext context, bool hovered) {
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: <Widget>[
            Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                // 文字颜色与字重在选中切换时过渡，而不是瞬间跳变。
                AnimatedDefaultTextStyle(
                  duration: FocusMotion.fast,
                  curve: FocusMotion.curve,
                  style: FocusText.caption.copyWith(
                    fontSize: 14.5,
                    color: hovered && !selected ? palette.ink1 : foreground,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  ),
                  child: Text(tab.label),
                ),
                if (tab.count > 0) ...<Widget>[
                  const SizedBox(width: 5),
                  Container(
                    constraints: const BoxConstraints(minWidth: 17),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 1,
                    ),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: selected ? palette.accent : palette.surface3,
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      tab.count > 99 ? '99+' : '${tab.count}',
                      style: FocusText.meta.copyWith(
                        fontSize: 10.5,
                        height: 1.4,
                        fontWeight: FontWeight.w700,
                        color: selected
                            ? const Color(0xFFFFFFFF)
                            : palette.ink2,
                      ),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 6),
            // 官方顶栏的选中标记是一段短下划线：20×3、两端全圆。
            AnimatedContainer(
              duration: FocusMotion.fast,
              curve: FocusMotion.curve,
              width: 20,
              height: 3,
              decoration: BoxDecoration(
                color: selected ? palette.accent : Colors.transparent,
                borderRadius: BorderRadius.circular(99),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// 标题栏过窄时的折叠形态：一个筛选按钮 + 同语义的菜单。
class _CompactFilterButton extends StatelessWidget {
  const _CompactFilterButton({required this.state});

  final TitleBarTabsState state;

  /// 当前选中项的文案，找不到时回落到第一项。
  String get _selectedLabel {
    for (final TitleBarTab tab in state.tabs) {
      if (tab.tabKey == state.selectedKey) return tab.label;
    }
    return state.tabs.isEmpty ? '筛选' : state.tabs.first.label;
  }

  @override
  Widget build(BuildContext context) {
    final FocusPalette palette = FocusPalette.of(context);
    return PopupMenuButton<String>(
      key: const Key('desktop-title-bar-tabs-compact'),
      tooltip: '筛选',
      position: PopupMenuPosition.under,
      onSelected: state.onSelect,
      itemBuilder: (BuildContext context) => <PopupMenuEntry<String>>[
        for (final TitleBarTab tab in state.tabs)
          PopupMenuItem<String>(
            value: tab.tabKey,
            child: Row(
              children: <Widget>[
                Icon(
                  tab.tabKey == state.selectedKey
                      ? Icons.radio_button_checked
                      : Icons.radio_button_unchecked,
                  size: 16,
                  color: tab.tabKey == state.selectedKey
                      ? palette.accent
                      : palette.ink3,
                ),
                const SizedBox(width: 10),
                Text(tab.label),
                const Spacer(),
                if (tab.count > 0)
                  Text(
                    '${tab.count}',
                    style: FocusText.meta.copyWith(color: palette.ink3),
                  ),
              ],
            ),
          ),
      ],
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: palette.surface3,
          borderRadius: FocusRadius.allPill,
          border: Border.all(color: palette.border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(Icons.filter_list_rounded, size: 16, color: palette.ink2),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                _selectedLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: FocusText.caption.copyWith(
                  fontSize: 12.5,
                  color: palette.ink2,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
