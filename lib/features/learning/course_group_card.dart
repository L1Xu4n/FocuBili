import 'package:flutter/material.dart';

import '../../core/theme/v7_palette.dart';
import '../../core/widgets/v7_surface.dart';
import '../../models/learning_course_summary.dart';
import '../../models/learning_list_entry.dart';
import '../../services/visual_preferences_service.dart';
import '../common/app_network_image.dart';

/// 显示同一 BV 的课程摘要和可展开的分 P 行。
class CourseGroupCard extends StatelessWidget {
  /// 行内操作由清单页面提供，课程卡只负责摘要和展开交互。
  const CourseGroupCard({
    super.key,
    required this.course,
    required this.expanded,
    required this.onToggle,
    required this.parts,
    this.onLongPress,
    this.reorderHandle,
  });

  final LearningCourseSummary course;
  final bool expanded;
  final VoidCallback onToggle;
  final List<Widget> parts;
  final VoidCallback? onLongPress;
  final Widget? reorderHandle;

  /// 同一块课程头部可通过点击或键盘展开，拖拽手柄独立处理。
  @override
  Widget build(BuildContext context) {
    final tokens = V7ThemeTokens.of(context);
    final theme = Theme.of(context).textTheme;
    final tabular =
        VisualPreferencesScope.maybeOf(context)?.preferences.tabularTime ??
        true;
    return V7CeramicCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Semantics(
                  expanded: expanded,
                  child: InkWell(
                    key: Key('course-toggle-${course.bvid}'),
                    onTap: onToggle,
                    onLongPress: onLongPress,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      child: Row(
                        children: [
                          LearningCover(url: course.coverUrl),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  course.title,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.titleSmall?.copyWith(
                                    color: tokens.text,
                                  ),
                                ),
                                if (course.ownerName.isNotEmpty)
                                  Text(
                                    course.ownerName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.bodySmall?.copyWith(
                                      color: tokens.textSecondary,
                                    ),
                                  ),
                                Text(
                                  '已学 ${course.completedCount} / ${course.totalCount} P',
                                  style: v7TabularFiguresStyle(
                                    theme.labelSmall?.copyWith(
                                      color: tokens.textSecondary,
                                    ),
                                    enabled: tabular,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                LinearProgressIndicator(
                                  value: course.progress,
                                  minHeight: 3,
                                  color: tokens.accentFill,
                                  backgroundColor: tokens.surfaceSubtle,
                                  borderRadius: BorderRadius.circular(4),
                                  semanticsLabel: '课程播放进度',
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Icon(
                            expanded ? Icons.expand_less : Icons.expand_more,
                            color: tokens.textSecondary,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              ?reorderHandle,
            ],
          ),
          if (expanded) ...[Divider(height: 1, color: tokens.border), ...parts],
        ],
      ),
    );
  }
}

/// 使用真实封面，缺图时显示占位；可在封面底边叠加播放进度。
class LearningCover extends StatelessWidget {
  /// 创建课程或今日任务共用的封面。
  const LearningCover({super.key, required this.url, this.progress});

  final String url;
  final double? progress;

  /// 根据外观偏好决定是否叠加进度条。
  @override
  Widget build(BuildContext context) {
    final tokens = V7ThemeTokens.of(context);
    final showProgress =
        VisualPreferencesScope.maybeOf(
          context,
        )?.preferences.showCoverProgress ??
        true;
    final placeholder = ColoredBox(
      color: tokens.surfaceSubtle,
      child: Center(
        child: Icon(
          Icons.menu_book_outlined,
          color: tokens.textMuted,
          size: 20,
        ),
      ),
    );
    return SizedBox(
      width: 72,
      height: 44,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (url.isEmpty)
              placeholder
            else
              AppNetworkImage(
                imageUrl: url,
                fit: BoxFit.cover,
                errorWidget: (_, _, _) => placeholder,
              ),
            if (progress != null && showProgress)
              Align(
                alignment: Alignment.bottomCenter,
                child: LinearProgressIndicator(
                  value: progress,
                  minHeight: 3,
                  color: tokens.accentFill,
                  backgroundColor: tokens.borderStrong,
                  semanticsLabel: '分 P 播放进度',
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 将已保存的播放位置换算为可安全展示的分 P 进度。
double learningPartProgress(LearningListEntry entry) =>
    entry.duration > Duration.zero
    ? (entry.position.inMicroseconds / entry.duration.inMicroseconds).clamp(
        0.0,
        1.0,
      )
    : 0;

/// 将视频时长显示为 mm:ss 或 h:mm:ss，长课程汇总也使用同一格式。
String formatLearningPosition(Duration duration) {
  final seconds = duration.isNegative ? 0 : duration.inSeconds;
  final hours = seconds ~/ 3600;
  final minutes = (seconds % 3600) ~/ 60;
  final rest = (seconds % 60).toString().padLeft(2, '0');
  return hours > 0
      ? '$hours:${minutes.toString().padLeft(2, '0')}:$rest'
      : '$minutes:$rest';
}
