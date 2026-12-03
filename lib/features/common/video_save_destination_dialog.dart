import 'package:flutter/material.dart';

enum VideoSaveDestination { learning, favorites, offlineCache }

/// 选择一个保存目标，交由下一步确认。
Future<VideoSaveDestination?> chooseVideoSaveDestination(
  BuildContext context, {
  required int count,
}) => showDialog<VideoSaveDestination>(
  context: context,
  builder: (context) => _DestinationDialog(count: count),
);

class _DestinationDialog extends StatelessWidget {
  /// 显示当前选中的视频数量。
  const _DestinationDialog({required this.count});
  final int count;

  /// 宽屏显示三张卡片，窄屏或大字号改为可滚动的整行按钮。
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      constraints: const BoxConstraints(maxWidth: 460),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Semantics(
                    header: true,
                    namesRoute: true,
                    child: Text('添加到', style: theme.textTheme.titleLarge),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close_rounded),
                  tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
            Text(
              '已选 $count 支视频',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 16),
            LayoutBuilder(
              builder: (context, size) {
                final side = (size.maxWidth - 24) / 3;
                final labelWidth =
                    MediaQuery.textScalerOf(context).scale(16) * 5;
                final stack = side < labelWidth + 24 || side < 110;

                // 每个目标共享焦点样式与导航行为，布局随可用宽度切换。
                Widget tile(
                  VideoSaveDestination target,
                  String label,
                  IconData icon,
                  Color fill,
                  Color ink,
                ) => SizedBox(
                  width: stack ? size.maxWidth : side,
                  height: stack ? null : side,
                  child: OutlinedButton(
                    key: ValueKey('save-destination-${target.name}'),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.all(12),
                      foregroundColor: ink,
                      backgroundColor: fill,
                      side: BorderSide(color: colors.outlineVariant),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(18),
                      ),
                    ),
                    onPressed: () {
                      if (ModalRoute.of(context)?.isCurrent == true) {
                        Navigator.pop(context, target);
                      }
                    },
                    child: Flex(
                      direction: stack ? Axis.horizontal : Axis.vertical,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(icon, size: 32),
                        const SizedBox(width: 10, height: 10),
                        Flexible(
                          child: Text(
                            label,
                            textAlign: stack
                                ? TextAlign.start
                                : TextAlign.center,
                            style: theme.textTheme.titleMedium?.copyWith(
                              color: ink,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
                final a = tile(
                  VideoSaveDestination.learning,
                  '学习清单',
                  Icons.playlist_add_check_rounded,
                  colors.primaryContainer,
                  colors.onPrimaryContainer,
                );
                final b = tile(
                  VideoSaveDestination.favorites,
                  '软件收藏夹',
                  Icons.bookmark_added_rounded,
                  colors.secondaryContainer,
                  colors.onSecondaryContainer,
                );
                final c = tile(
                  VideoSaveDestination.offlineCache,
                  '批量缓存',
                  Icons.download_for_offline_rounded,
                  colors.tertiaryContainer,
                  colors.onTertiaryContainer,
                );
                return Flex(
                  direction: stack ? Axis.vertical : Axis.horizontal,
                  mainAxisSize: MainAxisSize.min,
                  spacing: 12,
                  children: [a, b, c],
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}
