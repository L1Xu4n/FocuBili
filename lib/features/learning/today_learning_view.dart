import 'package:flutter/material.dart';

import '../../core/theme/v7_palette.dart';
import '../../core/widgets/v7_surface.dart';
import '../../models/learning_list_entry.dart';
import '../../services/visual_preferences_service.dart';
import 'course_group_card.dart';

/// 展示当天计划的摘要和分 P 队列，数据操作由学习清单页统一处理。
class TodayLearningView extends StatelessWidget {
  /// 用当天的任务和清单回调构建视图，可以独立嵌入或刷新。
  const TodayLearningView({
    super.key,
    required this.entries,
    required this.onBrowseCourses,
    required this.onRefresh,
    required this.onStatusChanged,
    required this.onWatch,
    required this.onFocus,
    required this.onRemove,
    this.busy = false,
  });

  final List<LearningListEntry> entries;
  final VoidCallback onBrowseCourses;
  final RefreshCallback onRefresh;
  final void Function(LearningListEntry, LearningListStatus) onStatusChanged;
  final ValueChanged<LearningListEntry> onWatch;
  final ValueChanged<LearningListEntry> onFocus;
  final ValueChanged<LearningListEntry> onRemove;
  final bool busy;

  /// 按实际已知的分 P 时长汇总剩余时间，对未提供时长的任务保留提示。
  Widget _buildSummary(BuildContext context) {
    var completed = 0;
    var unknown = 0;
    var remaining = Duration.zero;
    for (final entry in entries) {
      if (entry.status == LearningListStatus.completed) {
        completed++;
      } else if (entry.duration <= Duration.zero) {
        unknown++;
      } else if (entry.position < entry.duration) {
        remaining += entry.duration - entry.position;
      }
    }
    final time = unknown == 0
        ? '剩余约 ${formatLearningPosition(remaining)}'
        : remaining == Duration.zero
        ? '$unknown 节时长未知'
        : '剩余约 ${formatLearningPosition(remaining)}，另有 $unknown 节时长未知';
    final tokens = V7ThemeTokens.of(context);
    final tabular =
        VisualPreferencesScope.maybeOf(context)?.preferences.tabularTime ??
        true;
    return V7CeramicCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '今日已规划 ${entries.length} 节 · 已完成 $completed 节',
            key: const Key('learning-today-summary'),
            style: v7TabularFiguresStyle(
              Theme.of(
                context,
              ).textTheme.titleSmall?.copyWith(color: tokens.text),
              enabled: tabular,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            time,
            style: v7TabularFiguresStyle(
              Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: tokens.textSecondary),
              enabled: tabular,
            ),
          ),
          const SizedBox(height: 10),
          LinearProgressIndicator(
            value: entries.isEmpty ? 0 : completed / entries.length,
            minHeight: 4,
            borderRadius: BorderRadius.circular(4),
            backgroundColor: tokens.surfaceSubtle,
            color: tokens.accentFill,
            semanticsLabel: '今日完成进度',
          ),
        ],
      ),
    );
  }

  /// 构建单节卡片，取消完成时按已保存的观看位置恢复学习状态。
  Widget _buildTask(BuildContext context, LearningListEntry entry) {
    final tokens = V7ThemeTokens.of(context);
    final theme = Theme.of(context).textTheme;
    final tabular =
        VisualPreferencesScope.maybeOf(context)?.preferences.tabularTime ??
        true;
    final completed = entry.status == LearningListStatus.completed;
    final part = 'P${entry.partPageNumber} ${entry.partTitle}'.trimRight();
    return V7CeramicCard(
      key: Key('learning-today-${entry.stableId}'),
      padding: const EdgeInsets.fromLTRB(4, 10, 12, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Checkbox(
                key: Key('learning-today-complete-${entry.stableId}'),
                value: completed,
                semanticLabel: '完成 $part',
                onChanged: busy
                    ? null
                    : (checked) => onStatusChanged(
                        entry,
                        checked == true
                            ? LearningListStatus.completed
                            : entry.position > Duration.zero
                            ? LearningListStatus.learning
                            : LearningListStatus.notStarted,
                      ),
              ),
              LearningCover(
                url: entry.thumbnailUrl,
                progress: learningPartProgress(entry),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      part,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.titleSmall?.copyWith(
                        color: tokens.text,
                        decoration: completed
                            ? TextDecoration.lineThrough
                            : null,
                      ),
                    ),
                    Text(
                      entry.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.bodySmall?.copyWith(
                        color: tokens.textSecondary,
                      ),
                    ),
                    Text(
                      '${formatLearningPosition(entry.position)} / ${entry.duration > Duration.zero ? formatLearningPosition(entry.duration) : '未知'}',
                      style: v7TabularFiguresStyle(
                        theme.labelSmall?.copyWith(color: tokens.textSecondary),
                        enabled: tabular,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          Wrap(
            spacing: 4,
            alignment: WrapAlignment.end,
            children: [
              TextButton(
                key: Key('learning-today-remove-${entry.stableId}'),
                onPressed: busy ? null : () => onRemove(entry),
                child: const Text('移出今日'),
              ),
              TextButton(
                key: Key('learning-today-watch-${entry.stableId}'),
                onPressed: busy ? null : () => onWatch(entry),
                child: const Text('看这节'),
              ),
              V7PrimaryButton(
                key: Key('learning-today-focus-${entry.stableId}'),
                onPressed: busy ? null : () => onFocus(entry),
                child: const Text('专注学'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// 为空队列保留直接去课程库选课的操作。
  @override
  Widget build(BuildContext context) => RefreshIndicator(
    onRefresh: onRefresh,
    child: ListView.separated(
      primary: false,
      key: const PageStorageKey('learning-today-list'),
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
      itemCount: 1 + (entries.isEmpty ? 1 : entries.length),
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (context, index) {
        if (index == 0) return _buildSummary(context);
        if (entries.isNotEmpty) return _buildTask(context, entries[index - 1]);
        return V7CeramicCard(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '今天还没有安排待学的分 P',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              V7PrimaryButton(
                key: const Key('learning-today-browse-courses'),
                onPressed: onBrowseCourses,
                child: const Text('去全部课程挑几节'),
              ),
            ],
          ),
        );
      },
    ),
  );
}
