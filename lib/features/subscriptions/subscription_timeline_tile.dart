import 'package:flutter/material.dart';

import '../../core/theme/v7_palette.dart';
import '../../core/widgets/v7_surface.dart';
import '../../models/subscription.dart';
import '../../services/image_resource_cache.dart';
import '../common/app_network_image.dart';
import 'subscription_feed_tile.dart';

/// Chronological inbox row. Playback, opening the menu and selecting a row
/// deliberately never mark the video's independent read state.
class SubscriptionTimelineTile extends StatelessWidget {
  /// Connects a ceramic update row to playback, read and learning actions.
  const SubscriptionTimelineTile({
    super.key,
    required this.item,
    this.selected,
    this.onTap,
    this.onLongPress,
    this.onRead,
    this.onAdd,
    this.enabled = true,
    this.coverCache,
    this.selectionHandleKey,
  });
  final SubscriptionFeedItem item;
  final bool? selected;
  final bool enabled;
  final ImageResourceCache? coverCache;
  final Key? selectionHandleKey;
  final VoidCallback? onTap, onLongPress, onRead, onAdd;

  /// Keeps the cover and title aligned, with an independent menu and sweep handle.
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = V7ThemeTokens.of(context);
    final radius = BorderRadius.circular(16);
    final unread = item.readAt == null;
    final published = item.publishedAt?.toLocal();
    final metadata = [
      if (item.collectionAdded) '合集新增',
      item.sources.values.join(' · '),
    ].where((s) => s.isNotEmpty).join(' · ');
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: radius,
          boxShadow: tokens.cardShadows,
        ),
        child: Material(
          color: selected == true
              ? Color.alphaBlend(tokens.accentSoft, tokens.surface)
              : tokens.surface,
          borderRadius: radius,
          child: InkWell(
            borderRadius: radius,
            onTap: onTap,
            onLongPress: onLongPress,
            child: LayoutBuilder(
              builder: (context, bounds) {
                final coverWidth = (bounds.maxWidth * .27).clamp(60.0, 144.0);
                return Padding(
                  padding: const EdgeInsets.fromLTRB(5, 10, 4, 10),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: selected == null ? 14 : 26,
                        height: coverWidth * 9 / 16,
                        child: Center(
                          child: selected != null
                              ? SubscriptionSelectionHandle(
                                  handleKey: selectionHandleKey,
                                  checked: selected!,
                                  iconSize: 21,
                                )
                              : Icon(
                                  Icons.circle,
                                  size: 7,
                                  color: unread
                                      ? tokens.coralNote
                                      : Colors.transparent,
                                  semanticLabel: unread ? '未读' : '已读',
                                ),
                        ),
                      ),
                      const SizedBox(width: 5),
                      ExcludeSemantics(
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: SizedBox(
                            width: coverWidth,
                            height: coverWidth * 9 / 16,
                            key: ValueKey('subscription-cover-${item.bvid}'),
                            child: ColoredBox(
                              color: tokens.surfaceSubtle,
                              child: item.coverUrl.isEmpty
                                  ? const Icon(Icons.video_library_outlined)
                                  : AppNetworkImage(
                                      imageUrl: item.coverUrl,
                                      cache: coverCache,
                                      fit: BoxFit.cover,
                                      memCacheWidth:
                                          (coverWidth *
                                                  MediaQuery.devicePixelRatioOf(
                                                    context,
                                                  ))
                                              .ceil(),
                                      httpHeaders: const {
                                        'Referer': 'https://www.bilibili.com/',
                                      },
                                      errorWidget: (_, _, _) => const Icon(
                                        Icons.video_library_outlined,
                                      ),
                                    ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              item.title,
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleMedium?.copyWith(
                                color: tokens.text,
                                fontWeight: unread
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                height: 1.25,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              [
                                metadata,
                                if (published != null)
                                  SubscriptionFeedTile.date(published),
                              ].where((value) => value.isNotEmpty).join(' · '),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: v7TabularFiguresStyle(
                                theme.textTheme.bodySmall,
                              ).copyWith(color: tokens.textSecondary),
                            ),
                          ],
                        ),
                      ),
                      if (selected == null)
                        PopupMenuButton<String>(
                          enabled: enabled,
                          tooltip: '${item.title}的更多操作',
                          icon: const Icon(Icons.more_vert_rounded, size: 19),
                          onSelected: (action) =>
                              action == 'read' ? onRead?.call() : onAdd?.call(),
                          itemBuilder: (_) => [
                            if (published != null)
                              PopupMenuItem(
                                enabled: false,
                                child: Text(
                                  '发布于 ${published.year}年${published.month}月${published.day}日',
                                ),
                              ),
                            if (unread)
                              const PopupMenuItem(
                                value: 'read',
                                child: Text('标为已读'),
                              ),
                            const PopupMenuItem(
                              value: 'add',
                              child: Text('加入学习清单'),
                            ),
                          ],
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

/// Registers a 48dp sweep anchor without widening the original icon slot.
/// Taps are still handled by the row, so the glyph does not add a second action.
class SubscriptionSelectionHandle extends StatelessWidget {
  const SubscriptionSelectionHandle({
    super.key,
    required this.handleKey,
    required this.checked,
    this.iconSize,
  });

  final Key? handleKey;
  final bool checked;
  final double? iconSize;

  @override
  Widget build(BuildContext context) {
    final glyphSize = iconSize ?? IconTheme.of(context).size ?? 24.0;
    return SizedBox.square(
      dimension: glyphSize,
      child: OverflowBox(
        minWidth: 48,
        maxWidth: 48,
        minHeight: 48,
        maxHeight: 48,
        child: SizedBox.square(
          key: handleKey,
          dimension: 48,
          child: Center(
            child: Semantics(
              checked: checked,
              child: Icon(
                checked ? Icons.check_circle : Icons.radio_button_unchecked,
                size: glyphSize,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
