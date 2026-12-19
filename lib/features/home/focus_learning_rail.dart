import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../core/theme/focus_design.dart';
import '../../core/widgets/focus_hover.dart';
import '../../models/learning_list_entry.dart';
import '../common/app_network_image.dart';
import '../common/workspace_layout_controller.dart';

/// 右侧「学习清单」固定栏。
///
/// 参考图只有一条平铺列表，条目一多就找不到东西，所以这里补了三样：
/// 计数分栏、与「继续学习」同源的高亮、条目内的进度与剩余量。
/// 栏宽、封面大小和条目间距都由「设置 → 界面布局」控制，
/// 便于在 1080p 与 4K 屏之间自己找一档合适的密度。
class FocusLearningRail extends StatefulWidget {
  const FocusLearningRail({
    super.key,
    required this.entries,
    required this.loading,
    required this.onOpen,
    required this.onOpenList,
    this.currentStableId,
  });

  /// 清单全部条目。
  final List<LearningListEntry> entries;

  /// 是否仍在读取。
  final bool loading;

  /// 点击条目，直接恢复该分 P 的学习位置。
  final ValueChanged<LearningListEntry> onOpen;

  /// 打开完整清单页。
  final VoidCallback onOpenList;

  /// 首页「继续学习」卡当前对应的条目，用于高亮同源行。
  final String? currentStableId;

  @override
  State<FocusLearningRail> createState() => _FocusLearningRailState();
}

/// 右栏筛选档位。
enum _RailFilter { all, active, notStarted, completed }

class _FocusLearningRailState extends State<FocusLearningRail> {
  _RailFilter _filter = _RailFilter.all;

  /// 按当前筛选档位取条目，顺序沿用清单自身的排序。
  List<LearningListEntry> get _visible {
    return switch (_filter) {
      _RailFilter.all => widget.entries,
      _RailFilter.active =>
        widget.entries
            .where(
              (LearningListEntry e) => e.status == LearningListStatus.learning,
            )
            .toList(),
      _RailFilter.notStarted =>
        widget.entries
            .where(
              (LearningListEntry e) =>
                  e.status == LearningListStatus.notStarted,
            )
            .toList(),
      _RailFilter.completed =>
        widget.entries
            .where(
              (LearningListEntry e) => e.status == LearningListStatus.completed,
            )
            .toList(),
    };
  }

  /// 统计某个档位的条目数。
  int _count(_RailFilter filter) {
    return switch (filter) {
      _RailFilter.all => widget.entries.length,
      _RailFilter.active =>
        widget.entries
            .where(
              (LearningListEntry e) => e.status == LearningListStatus.learning,
            )
            .length,
      _RailFilter.notStarted =>
        widget.entries
            .where(
              (LearningListEntry e) =>
                  e.status == LearningListStatus.notStarted,
            )
            .length,
      _RailFilter.completed =>
        widget.entries
            .where(
              (LearningListEntry e) => e.status == LearningListStatus.completed,
            )
            .length,
    };
  }

  @override
  Widget build(BuildContext context) {
    final FocusPalette palette = FocusPalette.of(context);
    final WorkspaceLayoutPreferences layout =
        WorkspaceLayoutScope.preferencesOf(context);
    return Container(
      key: const Key('home-learning-rail'),
      width: layout.railWidth,
      decoration: BoxDecoration(
        // 右侧固定抽屉与左侧 Rail 同一档底色。
        color: palette.rail,
        border: Border(left: BorderSide(color: palette.border)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          _buildHeader(palette),
          _buildTabs(palette),
          Expanded(
            child: widget.loading
                ? Center(
                    child: SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: palette.ink3,
                      ),
                    ),
                  )
                : (_visible.isEmpty
                      ? _buildEmpty(palette)
                      : ListView.separated(
                          padding: EdgeInsets.fromLTRB(
                            FocusSpace.md,
                            FocusSpace.xs,
                            FocusSpace.md,
                            FocusSpace.md,
                          ),
                          itemCount: _visible.length,
                          separatorBuilder: (BuildContext context, int index) =>
                              SizedBox(height: layout.railRowGap),
                          itemBuilder: (BuildContext context, int index) {
                            final LearningListEntry entry = _visible[index];
                            return _RailTile(
                              entry: entry,
                              coverWidth: layout.railCoverWidth,
                              highlighted:
                                  entry.stableId == widget.currentStableId,
                              onTap: () => widget.onOpen(entry),
                            );
                          },
                        )),
          ),
          Divider(color: palette.border, height: 1),
          Padding(
            padding: const EdgeInsets.all(FocusSpace.sm),
            child: TextButton.icon(
              onPressed: widget.onOpenList,
              icon: const Icon(Icons.tune_rounded, size: 16),
              label: const Text('管理学习清单'),
            ),
          ),
        ],
      ),
    );
  }

  /// 栏目标题与计数。
  Widget _buildHeader(FocusPalette palette) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        FocusSpace.lg,
        FocusSpace.md,
        FocusSpace.md,
        FocusSpace.sm,
      ),
      child: Row(
        children: <Widget>[
          Text(
            '学习清单',
            style: FocusText.sectionTitle.copyWith(color: palette.ink1),
          ),
          const SizedBox(width: FocusSpace.sm),
          Text(
            '${widget.entries.length}',
            style: FocusText.meta.copyWith(
              color: palette.ink3,
              fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }

  /// 计数分栏。用文字 + 数字，不做图标 tab，桌面端更省空间。
  Widget _buildTabs(FocusPalette palette) {
    const List<(_RailFilter, String)> tabs = <(_RailFilter, String)>[
      (_RailFilter.all, '全部'),
      (_RailFilter.active, '学习中'),
      (_RailFilter.notStarted, '未开始'),
      (_RailFilter.completed, '已完成'),
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        FocusSpace.md,
        0,
        FocusSpace.md,
        FocusSpace.sm,
      ),
      child: Row(
        children: <Widget>[
          for (final tab in tabs)
            Expanded(
              child: _TabButton(
                label: tab.$2,
                count: _count(tab.$1),
                selected: _filter == tab.$1,
                onTap: () => setState(() => _filter = tab.$1),
              ),
            ),
        ],
      ),
    );
  }

  /// 当前档位无条目时的提示。
  Widget _buildEmpty(FocusPalette palette) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(FocusSpace.xl),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            Icon(Icons.inbox_outlined, size: 28, color: palette.ink3),
            const SizedBox(height: FocusSpace.sm),
            Text(
              _filter == _RailFilter.all ? '清单还是空的' : '这个分组暂时没有内容',
              textAlign: TextAlign.center,
              style: FocusText.caption.copyWith(color: palette.ink3),
            ),
          ],
        ),
      ),
    );
  }
}

/// 计数 tab。
class _TabButton extends StatelessWidget {
  const _TabButton({
    required this.label,
    required this.count,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final FocusPalette palette = FocusPalette.of(context);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 2),
          padding: const EdgeInsets.symmetric(vertical: 5),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? palette.accentSoft : Colors.transparent,
            borderRadius: FocusRadius.allSm,
          ),
          child: Text(
            '$label $count',
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.ellipsis,
            style: FocusText.meta.copyWith(
              color: selected ? palette.accent : palette.ink3,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              fontSize: 11.5,
            ),
          ),
        ),
      ),
    );
  }
}

/// 单条清单。悬停、高亮、进度三者叠加，不用分隔线切碎列表。
class _RailTile extends StatefulWidget {
  const _RailTile({
    required this.entry,
    required this.coverWidth,
    required this.highlighted,
    required this.onTap,
  });

  final LearningListEntry entry;
  final double coverWidth;
  final bool highlighted;
  final VoidCallback onTap;

  @override
  State<_RailTile> createState() => _RailTileState();
}

class _RailTileState extends State<_RailTile> {
  /// 紧凑时长：`12:34`。
  static String _format(Duration value) {
    final int seconds = value.inSeconds.clamp(0, 24 * 60 * 60);
    final int hours = seconds ~/ 3600;
    final int minutes = (seconds % 3600) ~/ 60;
    final int rest = seconds % 60;
    return hours > 0
        ? '$hours:${minutes.toString().padLeft(2, '0')}:${rest.toString().padLeft(2, '0')}'
        : '$minutes:${rest.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final FocusPalette palette = FocusPalette.of(context);
    final LearningListEntry entry = widget.entry;
    final double progress = entry.duration > Duration.zero
        ? (entry.position.inMilliseconds / entry.duration.inMilliseconds).clamp(
            0.0,
            1.0,
          )
        : 0.0;
    // 封面按用户设定的宽度等比放大，行高由封面推导，避免标题被压成一行半。
    final double coverWidth = widget.coverWidth;
    final double coverHeight = coverWidth * 9 / 16;

    return FocusHoverSurface(
      baseColor: widget.highlighted ? palette.accentSoft : Colors.transparent,
      hoverColor: widget.highlighted ? Colors.transparent : palette.surface3,
      borderRadius: FocusRadius.allMd,
      padding: const EdgeInsets.all(FocusSpace.sm),
      onTap: widget.onTap,
      builder: (BuildContext context, bool _) => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          ClipRRect(
            borderRadius: BorderRadius.circular(FocusRadius.sm),
            child: SizedBox(
              width: coverWidth,
              height: coverHeight,
              child: Stack(
                fit: StackFit.expand,
                children: <Widget>[
                  if (entry.thumbnailUrl.isEmpty)
                    ColoredBox(color: palette.surface3)
                  else
                    AppNetworkImage(
                      imageUrl: entry.thumbnailUrl,
                      fit: BoxFit.cover,
                      memCacheWidth: (coverWidth * 2).round(),
                      errorWidget:
                          (BuildContext context, String url, Object error) =>
                              ColoredBox(color: palette.surface3),
                    ),
                  Align(
                    alignment: Alignment.bottomCenter,
                    child: LinearProgressIndicator(
                      value: progress,
                      minHeight: 2.5,
                      backgroundColor: Colors.transparent,
                      valueColor: AlwaysStoppedAnimation<Color>(palette.accent),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: FocusSpace.md),
          Expanded(
            child: SizedBox(
              // 标题两行 + 一行元信息的固定节奏，封面变大时行高同步变大。
              height: coverHeight > 48 ? coverHeight : 48,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
                  Text(
                    entry.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: FocusText.caption.copyWith(
                      color: palette.ink1,
                      fontWeight: FontWeight.w600,
                      height: 1.45,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    <String>[
                      if (entry.partPageNumber > 0) 'P${entry.partPageNumber}',
                      _format(entry.position),
                      entry.status.label,
                    ].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: FocusText.meta.copyWith(
                      color: widget.highlighted ? palette.accent : palette.ink3,
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
