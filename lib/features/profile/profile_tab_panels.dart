import 'package:flutter/material.dart';

import '../../core/theme/focus_design.dart';
import '../../core/theme/focus_palette.dart';
import '../../core/widgets/focus_hover.dart';
import '../../models/account_collection.dart';
import '../../models/offline_video_download.dart';
import '../../models/video_note.dart';
import '../common/app_network_image.dart';
import 'profile_media_sections.dart';

/// 「我的」页四个内容型标签的统一外壳：标题 + 计数 + 右侧管理入口 + 内容。
///
/// 之前这四个标签只有一句说明和一个按钮，PC 上整页是空的；现在直接铺
/// 真实数据（前若干条），看全部再跳转到对应管理页。
class ProfileTabPanel extends StatelessWidget {
  const ProfileTabPanel({
    super.key,
    required this.title,
    required this.countLabel,
    required this.actionLabel,
    required this.onAction,
    required this.child,
  });

  final String title;
  final String countLabel;
  final String actionLabel;
  final VoidCallback onAction;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final FocusPalette palette = FocusPalette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          children: <Widget>[
            Text(
              title,
              style: FocusText.sectionTitle.copyWith(
                fontSize: 14.5,
                color: palette.ink1,
              ),
            ),
            const SizedBox(width: 8),
            Text(
              countLabel,
              style: FocusText.meta.copyWith(color: palette.ink3),
            ),
            const Spacer(),
            FocusHoverSurface(
              hoverColor: palette.accentRow,
              baseColor: palette.surface,
              border: Border.all(color: palette.border),
              borderRadius: FocusRadius.allPill,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
              onTap: onAction,
              builder: (BuildContext context, bool _) => Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(
                    actionLabel,
                    style: FocusText.meta.copyWith(
                      fontSize: 12,
                      color: palette.ink2,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 14,
                    color: palette.ink3,
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        child,
      ],
    );
  }
}

/// 离线缓存：16:9 封面网格，按清晰度与文件大小做副标题。
class OfflineTabPanel extends StatelessWidget {
  const OfflineTabPanel({
    super.key,
    required this.items,
    required this.onOpenAll,
    required this.onOpenItem,
  });

  final List<OfflineVideoDownload> items;
  final VoidCallback onOpenAll;
  final ValueChanged<OfflineVideoDownload> onOpenItem;

  /// 每张卡的副信息：清晰度 + 大小。
  String _subtitle(OfflineVideoDownload item) {
    final double mb = item.sizeBytes / (1024 * 1024);
    final String size = mb >= 1024
        ? '${(mb / 1024).toStringAsFixed(1)} GB'
        : '${mb.toStringAsFixed(mb >= 100 ? 0 : 1)} MB';
    return item.qualityLabel.isEmpty ? size : '${item.qualityLabel} · $size';
  }

  String _duration(Duration value) {
    final int total = value.inSeconds;
    final int hours = total ~/ 3600;
    final String minutes = ((total % 3600) ~/ 60).toString().padLeft(2, '0');
    final String seconds = (total % 60).toString().padLeft(2, '0');
    return hours > 0 ? '$hours:$minutes:$seconds' : '$minutes:$seconds';
  }

  @override
  Widget build(BuildContext context) {
    return ProfileTabPanel(
      key: const Key('profile-panel-offline'),
      title: '离线缓存',
      countLabel: '${items.length} 个视频',
      actionLabel: '管理缓存',
      onAction: onOpenAll,
      child: LayoutBuilder(
        builder: (BuildContext context, BoxConstraints constraints) {
          final int columns = (constraints.maxWidth / 240).floor().clamp(2, 4);
          const double gap = 16;
          final double width =
              (constraints.maxWidth - gap * (columns - 1)) / columns;
          return Wrap(
            spacing: gap,
            runSpacing: gap,
            children: <Widget>[
              for (final OfflineVideoDownload item in items)
                SizedBox(
                  width: width,
                  child: ProfileVideoCard(
                    coverUrl: item.coverUrl,
                    title: item.title,
                    subtitle: _subtitle(item),
                    durationLabel: _duration(item.duration),
                    onTap: () => onOpenItem(item),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

/// B 站收藏：收藏夹网格（封面 + 名称 + 内容数）。
class BiliFavoritesTabPanel extends StatelessWidget {
  const BiliFavoritesTabPanel({
    super.key,
    required this.folders,
    required this.onOpenAll,
    required this.onOpenFolder,
  });

  final List<FavoriteFolder> folders;
  final VoidCallback onOpenAll;
  final ValueChanged<FavoriteFolder> onOpenFolder;

  @override
  Widget build(BuildContext context) {
    return ProfileTabPanel(
      key: const Key('profile-panel-bili-favorites'),
      title: 'B 站收藏',
      countLabel: '${folders.length} 个收藏夹',
      actionLabel: '打开收藏夹',
      onAction: onOpenAll,
      child: LayoutBuilder(
        builder: (BuildContext context, BoxConstraints constraints) {
          final int columns = (constraints.maxWidth / 240).floor().clamp(2, 4);
          const double gap = 16;
          final double width =
              (constraints.maxWidth - gap * (columns - 1)) / columns;
          return Wrap(
            spacing: gap,
            runSpacing: gap,
            children: <Widget>[
              for (final FavoriteFolder folder in folders)
                SizedBox(
                  width: width,
                  child: ProfileFolderCard(
                    coverUrl: folder.coverUrl,
                    title: folder.title,
                    subtitle: '${folder.mediaCount} 个内容',
                    onTap: () => onOpenFolder(folder),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

/// 关注：两列 UP 主行卡（头像 + 昵称 + 签名）。
class FollowedTabPanel extends StatelessWidget {
  const FollowedTabPanel({
    super.key,
    required this.creators,
    required this.onOpenAll,
    required this.onOpenCreator,
  });

  final List<FollowedCreator> creators;
  final VoidCallback onOpenAll;
  final ValueChanged<FollowedCreator> onOpenCreator;

  @override
  Widget build(BuildContext context) {
    final FocusPalette palette = FocusPalette.of(context);
    return ProfileTabPanel(
      key: const Key('profile-panel-followed'),
      title: '关注',
      countLabel: '${creators.length} 位 UP 主',
      actionLabel: '管理关注',
      onAction: onOpenAll,
      child: LayoutBuilder(
        builder: (BuildContext context, BoxConstraints constraints) {
          final int columns = constraints.maxWidth >= 760 ? 2 : 1;
          const double gap = 12;
          final double width =
              (constraints.maxWidth - gap * (columns - 1)) / columns;
          return Wrap(
            spacing: gap,
            runSpacing: gap,
            children: <Widget>[
              for (final FollowedCreator creator in creators)
                SizedBox(
                  width: width,
                  child: FocusHoverSurface(
                    hoverColor: palette.surface3,
                    baseColor: palette.surface,
                    border: Border.all(color: palette.border),
                    borderRadius: FocusRadius.allMd,
                    padding: const EdgeInsets.all(10),
                    onTap: () => onOpenCreator(creator),
                    builder: (BuildContext context, bool _) => Row(
                      children: <Widget>[
                        ClipOval(
                          child: SizedBox(
                            width: 40,
                            height: 40,
                            child: creator.avatarUrl.isEmpty
                                ? ColoredBox(
                                    color: palette.surface3,
                                    child: Icon(
                                      Icons.person_outline,
                                      size: 20,
                                      color: palette.ink3,
                                    ),
                                  )
                                : AppNetworkImage(
                                    imageUrl: creator.avatarUrl,
                                    httpHeaders: const {
                                      'Referer': 'https://www.bilibili.com/',
                                    },
                                    fit: BoxFit.cover,
                                    errorWidget: (_, _, _) => ColoredBox(
                                      color: palette.surface3,
                                      child: Icon(
                                        Icons.person_outline,
                                        size: 20,
                                        color: palette.ink3,
                                      ),
                                    ),
                                  ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              Text(
                                creator.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: FocusText.caption.copyWith(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: palette.ink1,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                creator.sign.isEmpty ? '暂无签名' : creator.sign,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: FocusText.meta.copyWith(
                                  color: palette.ink3,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

/// 时间点笔记：两列笔记行（时间点 + 标题 + 所在视频）。
class NotesTabPanel extends StatelessWidget {
  const NotesTabPanel({
    super.key,
    required this.notes,
    required this.onOpenAll,
    required this.onOpenNote,
  });

  final List<VideoNote> notes;
  final VoidCallback onOpenAll;
  final ValueChanged<VideoNote> onOpenNote;

  String _position(Duration value) {
    final int total = value.inSeconds;
    final int hours = total ~/ 3600;
    final String minutes = ((total % 3600) ~/ 60).toString().padLeft(2, '0');
    final String seconds = (total % 60).toString().padLeft(2, '0');
    return hours > 0 ? '$hours:$minutes:$seconds' : '$minutes:$seconds';
  }

  @override
  Widget build(BuildContext context) {
    final FocusPalette palette = FocusPalette.of(context);
    return ProfileTabPanel(
      key: const Key('profile-panel-notes'),
      title: '时间点笔记',
      countLabel: '${notes.length} 条笔记',
      actionLabel: '全部笔记',
      onAction: onOpenAll,
      child: LayoutBuilder(
        builder: (BuildContext context, BoxConstraints constraints) {
          final int columns = constraints.maxWidth >= 760 ? 2 : 1;
          const double gap = 12;
          final double width =
              (constraints.maxWidth - gap * (columns - 1)) / columns;
          return Wrap(
            spacing: gap,
            runSpacing: gap,
            children: <Widget>[
              for (final VideoNote note in notes)
                SizedBox(
                  width: width,
                  child: FocusHoverSurface(
                    hoverColor: palette.surface3,
                    baseColor: palette.surface,
                    border: Border.all(color: palette.border),
                    borderRadius: FocusRadius.allMd,
                    padding: const EdgeInsets.all(12),
                    onTap: () => onOpenNote(note),
                    builder: (BuildContext context, bool _) => Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: palette.accentSoft,
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            _position(note.position),
                            style: FocusText.meta.copyWith(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: palette.accent,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              Text(
                                note.title.isEmpty ? '时间点笔记' : note.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: FocusText.caption.copyWith(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: palette.ink1,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '${note.videoTitle} · P${note.partPageNumber}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: FocusText.meta.copyWith(
                                  color: palette.ink3,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
