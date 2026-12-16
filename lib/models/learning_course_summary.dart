import 'learning_list_entry.dart';

/// 汇总同一个 BV 已加入清单的分 P。
class LearningCourseSummary {
  /// 根据非空的同课程条目生成只读汇总，保留已有的分 P 顺序。
  LearningCourseSummary({
    required List<LearningListEntry> entries,
    required String dayKey,
  }) : entries = List.unmodifiable(entries) {
    var latest = this.entries.first;
    final firstFolder = latest.folderId;
    var singleFolder = true;
    for (final entry in this.entries) {
      if (entry.updatedAt.isAfter(latest.updatedAt)) latest = entry;
      if (entry.folderId != firstFolder) singleFolder = false;
      if (entry.status == LearningListStatus.completed) _completedCount++;
      if (entry.status == LearningListStatus.learning) _inProgressCount++;
      if (entry.plannedDayKey == dayKey) _todayCount++;
      if (entry.duration <= Duration.zero) continue;
      _totalDuration += entry.duration;
      _watchedDuration += Duration(
        microseconds: entry.position.inMicroseconds.clamp(
          0,
          entry.duration.inMicroseconds,
        ),
      );
    }
    bvid = latest.bvid;
    title = latest.title;
    ownerName = latest.ownerName;
    coverUrl = latest.thumbnailUrl;
    folderId = singleFolder ? firstFolder : null;
    latestUpdatedAt = latest.updatedAt;
  }

  late final String bvid;
  late final String title;
  late final String ownerName;
  late final String coverUrl;
  late final String? folderId;
  late final DateTime latestUpdatedAt;
  final List<LearningListEntry> entries;

  int _completedCount = 0;
  int _inProgressCount = 0;
  int _todayCount = 0;
  Duration _totalDuration = Duration.zero;
  Duration _watchedDuration = Duration.zero;

  /// 返回已加入清单的分 P 数。
  int get totalCount => entries.length;

  /// 返回已明确完成的分 P 数。
  int get completedCount => _completedCount;

  /// 返回处于学习中的分 P 数。
  int get inProgressCount => _inProgressCount;

  /// 返回安排在所选日期的分 P 数。
  int get todayCount => _todayCount;

  /// 返回已加入且时长已知的分 P 总时长。
  Duration get totalDuration => _totalDuration;

  /// 返回已知时长内的实际播放进度总和。
  Duration get watchedDuration => _watchedDuration;

  /// 返回按时长汇总的播放进度；全部时长未知时使用完成节数比例。
  double get progress => totalDuration == Duration.zero
      ? completedCount / totalCount
      : watchedDuration.inMicroseconds / totalDuration.inMicroseconds;
}
