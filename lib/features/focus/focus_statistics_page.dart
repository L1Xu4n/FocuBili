import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/layout/adaptive_layout.dart';
import '../../core/layout/adaptive_page_frame.dart';
import '../../core/theme/v7_palette.dart';
import '../../core/widgets/v7_surface.dart';
import '../../models/focus_session.dart';
import '../../models/focus_statistics.dart';
import 'focus_storage_notice.dart';
import 'focus_timer_controller.dart';
import 'focus_timer_scope.dart';
import 'focus_share_preview.dart';
import 'focus_video_launcher.dart';

/// 定义记录列表可以使用的完成状态筛选条件。
enum _FocusRecordStatusFilter { all, completed, endedEarly }

/// 定义记录列表支持的三种本机排序方式。
enum _FocusRecordOrder { newest, oldest, longest }

/// 展示专注指标、趋势和全部本机记录的统一统计管理页。
class FocusStatisticsPage extends StatefulWidget {
  /// 创建统计页；独立组件测试可以直接注入专注控制器。
  const FocusStatisticsPage({super.key, this.controller});

  final FocusTimerController? controller;

  /// 创建保存范围、筛选、排序和搜索文字的页面状态。
  @override
  State<FocusStatisticsPage> createState() => _FocusStatisticsPageState();
}

/// 管理统计看板的本机筛选条件和记录删除确认。
class _FocusStatisticsPageState extends State<FocusStatisticsPage> {
  final TextEditingController _searchController = TextEditingController();
  FocusStatisticsRange _range = FocusStatisticsRange.sevenDays;
  _FocusRecordStatusFilter _statusFilter = _FocusRecordStatusFilter.all;
  _FocusRecordOrder _order = _FocusRecordOrder.newest;

  /// 返回页面实际使用的应用级专注控制器。
  FocusTimerController _controller(BuildContext context) {
    return widget.controller ?? FocusTimerScope.of(context);
  }

  /// 在搜索文字变化时刷新本机记录列表。
  @override
  void initState() {
    super.initState();
    _searchController.addListener(_handleSearchChanged);
  }

  /// 搜索框变化只刷新列表，不修改原始历史记录。
  void _handleSearchChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  /// 根据时间、状态、关键词和排序生成当前可见记录的副本。
  List<FocusSession> _visibleHistory(List<FocusSession> history, DateTime now) {
    final String keyword = _searchController.text.trim().toLowerCase();
    final DateTime today = DateTime(now.year, now.month, now.day);
    final DateTime? rangeStart = switch (_range) {
      FocusStatisticsRange.sevenDays => today.subtract(const Duration(days: 6)),
      FocusStatisticsRange.thirtyDays => today.subtract(
        const Duration(days: 29),
      ),
      FocusStatisticsRange.all => null,
    };
    final List<FocusSession> visible = history
        .where((FocusSession session) {
          final DateTime? finishedAt = session.finishedAt?.toLocal();
          if (finishedAt == null ||
              (rangeStart != null && finishedAt.isBefore(rangeStart))) {
            return false;
          }
          final bool statusMatches = switch (_statusFilter) {
            _FocusRecordStatusFilter.all => true,
            _FocusRecordStatusFilter.completed =>
              session.status == FocusSessionStatus.completed,
            _FocusRecordStatusFilter.endedEarly =>
              session.status == FocusSessionStatus.endedEarly,
          };
          if (!statusMatches) {
            return false;
          }
          if (keyword.isEmpty) {
            return true;
          }
          return session.goal.toLowerCase().contains(keyword) ||
              (session.sourceVideoTitle?.toLowerCase().contains(keyword) ??
                  false) ||
              (session.sourcePartTitle?.toLowerCase().contains(keyword) ??
                  false) ||
              (session.sourceBvid?.toLowerCase().contains(keyword) ?? false);
        })
        .toList(growable: true);
    switch (_order) {
      case _FocusRecordOrder.newest:
        visible.sort(_compareNewest);
        break;
      case _FocusRecordOrder.oldest:
        visible.sort(_compareOldest);
        break;
      case _FocusRecordOrder.longest:
        visible.sort(
          (FocusSession left, FocusSession right) => right
              .accumulatedFocusDuration
              .compareTo(left.accumulatedFocusDuration),
        );
        break;
    }
    return visible;
  }

  /// 按结束时间从新到旧比较两条记录。
  int _compareNewest(FocusSession left, FocusSession right) {
    return (right.finishedAt ?? right.startedAt).compareTo(
      left.finishedAt ?? left.startedAt,
    );
  }

  /// 按结束时间从旧到新比较两条记录。
  int _compareOldest(FocusSession left, FocusSession right) {
    return (left.finishedAt ?? left.startedAt).compareTo(
      right.finishedAt ?? right.startedAt,
    );
  }

  /// 删除前显示确认弹窗，防止统计记录被误操作移除。
  Future<void> _confirmDelete(
    FocusTimerController controller,
    FocusSession session,
  ) async {
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) => AlertDialog(
        title: const Text('删除这条专注记录？'),
        content: Text('“${session.goal}”删除后无法恢复。'),
        actions: <Widget>[
          TextButton(
            // 取消删除函数只关闭弹窗，保留原始记录。
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton.tonal(
            // 确认删除函数把肯定结果交回页面统一处理。
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await controller.deleteHistoryEntry(session.id);
    }
  }

  /// 清空前显示二次确认，活动专注不会随历史记录一起删除。
  Future<void> _confirmClearHistory(FocusTimerController controller) async {
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) => AlertDialog(
        title: const Text('清空全部专注历史？'),
        content: const Text('已结束记录和统计会被清空，当前正在进行的专注会保留。'),
        actions: <Widget>[
          TextButton(
            // 取消清空函数关闭弹窗，不修改本机数据。
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton.tonal(
            // 确认清空函数只返回结果，实际存储操作由控制器完成。
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('全部清空'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await controller.clearHistory();
    }
  }

  /// 按当前时间范围生成冻结快照，并打开不会上传数据的分享预览。
  void _shareStatistics(FocusTimerController controller) {
    final FocusStatisticsSnapshot snapshot = FocusStatisticsCalculator.build(
      history: controller.history,
      range: _range,
      now: DateTime.now(),
      activeSession: controller.activeSession,
    );
    unawaited(showFocusStatisticsSharePreview(context, snapshot));
  }

  /// 将时长转换为适合指标卡和记录卡使用的紧凑文字。
  String _formatDuration(Duration duration) {
    final int totalMinutes = duration.inMinutes;
    if (totalMinutes < 60) {
      return '$totalMinutes 分钟';
    }
    final int hours = totalMinutes ~/ 60;
    final int minutes = totalMinutes % 60;
    return minutes == 0 ? '$hours 小时' : '$hours 小时 $minutes 分';
  }

  /// 将记录结束时间转换为本地年月日和时分。
  String _formatDateTime(DateTime? value) {
    if (value == null) {
      return '--';
    }
    final DateTime local = value.toLocal();
    return '${local.year}-${local.month.toString().padLeft(2, '0')}-'
        '${local.day.toString().padLeft(2, '0')} '
        '${local.hour.toString().padLeft(2, '0')}:'
        '${local.minute.toString().padLeft(2, '0')}';
  }

  /// 返回当前排序方式对应的中文名称。
  String _orderLabel(_FocusRecordOrder order) {
    return switch (order) {
      _FocusRecordOrder.newest => '最新',
      _FocusRecordOrder.oldest => '最早',
      _FocusRecordOrder.longest => '时长最多',
    };
  }

  /// 创建顶部四项核心指标组成的自适应看板网格。
  Widget _buildMetricBoard(
    FocusStatisticsSnapshot snapshot, {
    required bool wide,
  }) {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final columns = wide ? 4 : 2;
        final double width =
            (constraints.maxWidth - 12 * (columns - 1)) / columns;
        return Wrap(
          spacing: 12,
          runSpacing: 12,
          children: <Widget>[
            _FocusMetricCard(
              key: const Key('focus-total-duration'),
              width: width,
              icon: Icons.timer_outlined,
              label: '专注总时长',
              value: _formatDuration(snapshot.totalFocusedDuration),
            ),
            _FocusMetricCard(
              key: const Key('focus-session-count'),
              width: width,
              icon: Icons.check_circle_outline_rounded,
              label: '专注记录',
              value: '${snapshot.sessionCount} 次',
            ),
            _FocusMetricCard(
              key: const Key('focus-completion-rate'),
              width: width,
              icon: Icons.track_changes_rounded,
              label: '按时完成率',
              value: '${(snapshot.completionRate * 100).round()}%',
            ),
            _FocusMetricCard(
              key: const Key('focus-day-count'),
              width: width,
              icon: Icons.calendar_today_outlined,
              label: '投入天数',
              value: '${snapshot.focusDayCount} 天',
            ),
          ],
        );
      },
    );
  }

  /// 创建完成率、平均时长、最长时长和连续天数的详细分析卡片。
  Widget _buildInsightCard(FocusStatisticsSnapshot snapshot) {
    final tokens = V7ThemeTokens.of(context);
    final plannedCompleted =
        snapshot.completedCount - snapshot.freeCompletedCount;
    final plannedEndedEarly =
        snapshot.endedEarlyCount - snapshot.freeEndedEarlyCount;
    final freeCount =
        snapshot.freeCompletedCount + snapshot.freeEndedEarlyCount;
    final insights = [
      ('平均时长', _formatDuration(snapshot.averageFocusedDuration)),
      ('单次最长', _formatDuration(snapshot.longestFocusedDuration)),
      ('连续专注', '${snapshot.currentStreakDays} 天'),
      ('关联课程', '${snapshot.linkedVideoCount} 条记录'),
    ];
    return V7CeramicCard(
      key: const Key('focus-insight-card'),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          V7SectionHeader(
            title: '完成情况分析',
            icon: Icons.track_changes_rounded,
            trailing: Text(
              '${(snapshot.completionRate * 100).round()}%',
              style: v7TabularFiguresStyle(
                TextStyle(
                  color: tokens.accentText,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          LinearProgressIndicator(
            value: snapshot.completionRate,
            color: tokens.accentFill,
            backgroundColor: tokens.surfaceSubtle,
            minHeight: 6,
            borderRadius: BorderRadius.circular(999),
          ),
          const SizedBox(height: 8),
          Text(
            '按时完成 $plannedCompleted 次 · 提前结束 $plannedEndedEarly 次 · '
            '打断 ${snapshot.interruptionCount} 次'
            '${freeCount == 0 ? '' : ' · 自由正计时 $freeCount 次'}',
            style: TextStyle(color: tokens.textSecondary, fontSize: 12),
          ),
          const SizedBox(height: 10),
          for (var index = 0; index < insights.length; index += 2) ...[
            if (index > 0) const SizedBox(height: 8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: _buildInsightMetric(insights[index])),
                const SizedBox(width: 8),
                Expanded(child: _buildInsightMetric(insights[index + 1])),
              ],
            ),
          ],
        ],
      ),
    );
  }

  /// 将一项分析数值放入弱表面，长文字可以换行。
  Widget _buildInsightMetric((String, String) item) {
    final (label, value) = item;
    final tokens = V7ThemeTokens.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: tokens.surfaceSubtle,
        borderRadius: BorderRadius.circular(9),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: TextStyle(color: tokens.textSecondary, fontSize: 12),
            ),
            Text(
              value,
              style: v7TabularFiguresStyle(
                const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 创建关键词、状态和排序组成的记录管理工具栏。
  Widget _buildRecordFilters({required bool wide}) {
    final tokens = V7ThemeTokens.of(context);
    final search = TextField(
      key: const Key('focus-history-search'),
      controller: _searchController,
      decoration: InputDecoration(
        filled: true,
        fillColor: tokens.surfaceSubtle,
        isDense: true,
        hintText: '搜索目标、视频标题、分P或 BV 号',
        prefixIcon: const Icon(Icons.search_rounded),
        suffixIcon: _searchController.text.isEmpty
            ? null
            : IconButton(
                // 清除搜索函数恢复当前时间范围内的全部记录。
                onPressed: _searchController.clear,
                icon: const Icon(Icons.close_rounded),
                tooltip: '清除搜索',
              ),
      ),
    );
    final filters = Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      runSpacing: 8,
      children: <Widget>[
        for (final filter in _FocusRecordStatusFilter.values)
          V7PillChip(
            key: Key('focus-history-filter-${filter.name}'),
            label: switch (filter) {
              _FocusRecordStatusFilter.all => '全部',
              _FocusRecordStatusFilter.completed => '按时完成',
              _FocusRecordStatusFilter.endedEarly => '提前结束',
            },
            selected: _statusFilter == filter,
            compact: true,
            onTap: () => setState(() => _statusFilter = filter),
          ),
        PopupMenuButton<_FocusRecordOrder>(
          key: const Key('focus-history-order'),
          initialValue: _order,
          tooltip: '记录排序',
          // 排序选择函数只重排当前副本，不改变存储顺序。
          onSelected: (_FocusRecordOrder value) =>
              setState(() => _order = value),
          itemBuilder: (BuildContext context) => _FocusRecordOrder.values
              .map(
                (_FocusRecordOrder order) => PopupMenuItem<_FocusRecordOrder>(
                  value: order,
                  child: Text(_orderLabel(order)),
                ),
              )
              .toList(growable: false),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                const Icon(Icons.sort_rounded),
                const SizedBox(width: 4),
                Text(_orderLabel(_order)),
              ],
            ),
          ),
        ),
      ],
    );
    return LayoutBuilder(
      builder: (context, constraints) =>
          wide &&
              constraints.maxWidth >= 760 &&
              MediaQuery.textScalerOf(context).scale(14) <= 18
          ? Row(
              children: [
                Expanded(child: search),
                const SizedBox(width: 16),
                filters,
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 8,
              children: [search, filters],
            ),
    );
  }

  /// 创建单条记录卡片，包括来源视频、实际时长、状态和删除入口。
  Widget _buildHistoryCard(
    FocusTimerController controller,
    FocusSession session, {
    required bool wide,
  }) {
    final tokens = V7ThemeTokens.of(context);
    final bool completed = session.status == FocusSessionStatus.completed;
    final free = session.mode == FocusSessionMode.free;
    final sourceTitle = session.sourceVideoTitle ?? session.sourceBvid;
    final detailStyle = v7TabularFiguresStyle(
      TextStyle(color: tokens.textSecondary, fontSize: 12),
    );
    // 视频入口和旧版整行入口共用同一书签回看行为。
    void openVideo() => unawaited(FocusVideoLauncher.open(context, session));
    final course = sourceTitle == null
        ? null
        : Text(
            '视频：$sourceTitle'
            '${session.sourcePartPageNumber == null ? '' : ' · P${session.sourcePartPageNumber}'}'
            '${session.sourcePartTitle == null ? '' : ' ${session.sourcePartTitle}'}',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: detailStyle.copyWith(
              color: session.hasBrowsableVideo ? tokens.accentText : null,
            ),
          );
    final courseLink = course == null
        ? null
        : session.hasBrowsableVideo
        ? TextButton.icon(
            key: Key('open-focus-history-video-${session.id}'),
            onPressed: openVideo,
            icon: const Icon(Icons.play_circle_outline_rounded, size: 16),
            label: course,
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 8),
            ),
          )
        : course;
    final metrics = Wrap(
      spacing: 6,
      runSpacing: 4,
      children: [
        V7PillChip(
          compact: true,
          label: switch (session.mode) {
            FocusSessionMode.legacy => '连续计时',
            FocusSessionMode.part => '按本 P',
            FocusSessionMode.pomodoro => '番茄',
            FocusSessionMode.free => '自由正计时',
          },
        ),
        V7PillChip(
          compact: true,
          selected: true,
          label: _formatDuration(session.accumulatedFocusDuration),
        ),
      ],
    );
    return Card(
      key: Key('focus-history-${session.id}'),
      margin: EdgeInsets.zero,
      elevation: 0,
      color: wide ? tokens.surface : tokens.surfaceSubtle,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: session.hasBrowsableVideo ? openVideo : null,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 2, 8),
          child: Row(
            crossAxisAlignment: wide
                ? CrossAxisAlignment.center
                : CrossAxisAlignment.start,
            children: <Widget>[
              Icon(
                completed
                    ? Icons.check_circle_outline_rounded
                    : Icons.schedule_rounded,
                color: completed ? tokens.success : tokens.accentText,
                size: 18,
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 4,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      session.goal,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${_formatDateTime(session.finishedAt)} · '
                      '${free
                          ? '已结束'
                          : completed
                          ? '按时完成'
                          : '提前结束'}'
                      '${free ? '' : ' · 计划 ${_formatDuration(session.plannedDuration)}'}',
                      style: detailStyle,
                    ),
                    if (session.interruptions.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 6),
                      Text(
                        '打断 ${session.interruptions.length} 次 · '
                        '最近原因：${session.latestInterruptionReason}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: detailStyle,
                      ),
                    ],
                    if (session.terminationReason != null) ...<Widget>[
                      const SizedBox(height: 4),
                      Text(
                        '终止原因：${session.terminationReason}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: detailStyle,
                      ),
                    ],
                    if (!wide) ...[
                      ?courseLink,
                      const SizedBox(height: 4),
                      metrics,
                    ],
                  ],
                ),
              ),
              if (wide) ...[
                const SizedBox(width: 12),
                Expanded(flex: 3, child: courseLink ?? const SizedBox.shrink()),
                const SizedBox(width: 12),
                Expanded(flex: 3, child: metrics),
              ],
              IconButton(
                key: Key('delete-focus-history-${session.id}'),
                // 删除按钮函数先要求确认，再从本机统计中移除该记录。
                onPressed: () => unawaited(_confirmDelete(controller, session)),
                icon: const Icon(Icons.delete_outline_rounded),
                tooltip: '删除记录',
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 创建统计范围切换器，手机单列和平板左侧概览共同复用同一份状态。
  Widget _buildRangeSelector() {
    return Wrap(
      key: const Key('focus-statistics-range'),
      spacing: 8,
      children: [
        for (final range in FocusStatisticsRange.values)
          V7PillChip(
            label: switch (range) {
              FocusStatisticsRange.sevenDays => '近 7 天',
              FocusStatisticsRange.thirtyDays => '近 30 天',
              FocusStatisticsRange.all => '全部',
            },
            selected: _range == range,
            onTap: () => setState(() => _range = range),
          ),
      ],
    );
  }

  /// 创建当前专注提示；没有活动任务时不占用看板空间。
  Widget? _buildActiveSessionCard(FocusTimerController controller) {
    final FocusSession? activeSession = controller.activeSession;
    if (activeSession == null) {
      return null;
    }
    return Card(
      color: Theme.of(context).colorScheme.primaryContainer,
      child: ListTile(
        leading: const Icon(Icons.adjust_rounded),
        title: const Text('当前专注已计入今日趋势'),
        subtitle: Text(activeSession.goal),
      ),
    );
  }

  /// 将核心指标与趋势放在历史之前，宽屏同时提供完成情况分析。
  List<Widget> _buildOverviewChildren(
    FocusTimerController controller,
    FocusStatisticsSnapshot snapshot, {
    required bool wide,
  }) {
    final Widget? activeSessionCard = _buildActiveSessionCard(controller);
    final trend = _FocusTrendCard(snapshot: snapshot, compact: !wide);
    return <Widget>[
      _buildRangeSelector(),
      if (activeSessionCard != null) ...<Widget>[
        const SizedBox(height: 12),
        activeSessionCard,
      ],
      const SizedBox(height: 12),
      _buildMetricBoard(snapshot, wide: wide),
      const SizedBox(height: 12),
      if (wide)
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(flex: 7, child: trend),
              const SizedBox(width: 12),
              Expanded(flex: 5, child: _buildInsightCard(snapshot)),
            ],
          ),
        )
      else
        trend,
    ];
  }

  /// 把搜索、筛选和全部历史记录放进概览下方的全宽陶瓷卡。
  Widget _buildHistoryPane(
    FocusTimerController controller,
    List<FocusSession> visibleHistory, {
    required bool wide,
  }) {
    final tokens = V7ThemeTokens.of(context);
    return V7CeramicCard(
      key: const Key('focus-statistics-history-pane'),
      padding: EdgeInsets.all(wide ? 16 : 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          V7SectionHeader(
            title: '本机专注历史记录',
            icon: Icons.history_rounded,
            trailing: Text(
              '${visibleHistory.length} 条',
              style: v7TabularFiguresStyle(
                TextStyle(color: tokens.textSecondary),
              ),
            ),
          ),
          const SizedBox(height: 10),
          _buildRecordFilters(wide: wide),
          const SizedBox(height: 10),
          if (visibleHistory.isEmpty)
            const Padding(
              key: Key('empty-focus-history'),
              padding: EdgeInsets.symmetric(vertical: 22),
              child: Center(child: Text('当前条件下没有专注记录')),
            )
          else
            for (var index = 0; index < visibleHistory.length; index++) ...[
              if (index > 0)
                if (wide)
                  Divider(height: 1, color: tokens.border)
                else
                  const SizedBox(height: 8),
              _buildHistoryCard(controller, visibleHistory[index], wide: wide),
            ],
        ],
      ),
    );
  }

  /// 两种宽度都按概览、历史的顺序在同一滚动区展示。
  Widget _buildResponsiveContent(
    FocusTimerController controller,
    FocusStatisticsSnapshot snapshot,
    List<FocusSession> visibleHistory,
  ) {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final wide = constraints.maxWidth >= AdaptiveLayout.workspaceBreakpoint;
        return ListView(
          key: wide
              ? const Key('focus-statistics-wide-layout')
              : const Key('focus-statistics-list'),
          padding: EdgeInsets.fromLTRB(wide ? 24 : 16, 8, wide ? 24 : 16, 24),
          children: [
            Column(
              key: const Key('focus-statistics-overview-pane'),
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: _buildOverviewChildren(
                controller,
                snapshot,
                wide: wide,
              ),
            ),
            const SizedBox(height: 16),
            _buildHistoryPane(controller, visibleHistory, wide: wide),
          ],
        );
      },
    );
  }

  /// 创建统计页，并在控制器变化时同时刷新概览和历史记录区域。
  @override
  Widget build(BuildContext context) {
    final FocusTimerController controller = _controller(context);
    final tokens = V7ThemeTokens.of(context);
    final wide =
        MediaQuery.sizeOf(context).width >= AdaptiveLayout.workspaceBreakpoint;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) => Scaffold(
        backgroundColor: tokens.bg,
        appBar: AppBar(
          backgroundColor: tokens.bg,
          title: const Text('专注数据'),
          actions: <Widget>[
            if (wide)
              Tooltip(
                message: '分享专注统计',
                child: TextButton.icon(
                  key: const Key('share-focus-statistics'),
                  onPressed: controller.isReady
                      ? () => _shareStatistics(controller)
                      : null,
                  icon: const Icon(Icons.ios_share_rounded, size: 18),
                  label: const Text('分享冻结卡片'),
                ),
              )
            else
              IconButton(
                key: const Key('share-focus-statistics'),
                // 统计分享按钮函数按当前范围生成高清分享图预览。
                onPressed: controller.isReady
                    ? () => _shareStatistics(controller)
                    : null,
                icon: const Icon(Icons.ios_share_rounded),
                tooltip: '分享专注统计',
              ),
            IconButton(
              key: const Key('clear-focus-history'),
              // 清空按钮函数弹出统一管理确认框，活动计时始终保留。
              onPressed: controller.history.isEmpty
                  ? null
                  : () => unawaited(_confirmClearHistory(controller)),
              icon: const Icon(Icons.delete_sweep_outlined),
              tooltip: '清空专注历史',
            ),
          ],
        ),
        body: AdaptivePageFrame(
          maxWidth: 1180,
          child: controller.loadFailed
              ? SingleChildScrollView(
                  child: FocusStorageNotice(onRetry: controller.initialize),
                )
              : controller.isReady
              ? _buildStatisticsBody(controller)
              : const Center(child: CircularProgressIndicator()),
        ),
      ),
    );
  }

  /// 用同一个当前时间生成统计快照与当前范围的历史记录。
  Widget _buildStatisticsBody(FocusTimerController controller) {
    final DateTime now = DateTime.now();
    final FocusStatisticsSnapshot snapshot = FocusStatisticsCalculator.build(
      history: controller.history,
      range: _range,
      now: now,
      activeSession: controller.activeSession,
    );
    final List<FocusSession> visibleHistory = _visibleHistory(
      controller.history,
      now,
    );
    return _buildResponsiveContent(controller, snapshot, visibleHistory);
  }

  /// 释放历史搜索字段使用的控制器与监听器。
  @override
  void dispose() {
    _searchController
      ..removeListener(_handleSearchChanged)
      ..dispose();
    super.dispose();
  }
}

/// 在看板网格中展示单项核心指标。
class _FocusMetricCard extends StatelessWidget {
  /// 创建固定宽度的图标、名称和指标值卡片。
  const _FocusMetricCard({
    super.key,
    required this.width,
    required this.icon,
    required this.label,
    required this.value,
  });

  final double width;
  final IconData icon;
  final String label;
  final String value;

  /// 创建单项指标卡的视觉布局。
  @override
  Widget build(BuildContext context) {
    final tokens = V7ThemeTokens.of(context);
    return SizedBox(
      width: width,
      child: V7CeramicCard(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    label,
                    style: TextStyle(color: tokens.textSecondary, fontSize: 12),
                  ),
                ),
                const SizedBox(width: 6),
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: tokens.accentSoft,
                    borderRadius: BorderRadius.circular(7),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(5),
                    child: Icon(icon, size: 15, color: tokens.accentText),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              value,
              style: v7TabularFiguresStyle(
                TextStyle(
                  color: tokens.text,
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 宽屏绘制柱折混合图，窄屏绘制最近七日柱状图。
class _FocusTrendCard extends StatelessWidget {
  /// 创建读取统计快照的趋势卡片。
  const _FocusTrendCard({required this.snapshot, required this.compact});

  final FocusStatisticsSnapshot snapshot;
  final bool compact;

  /// 创建随卡片宽度伸缩的图表，并标明实际展示的日期范围。
  @override
  Widget build(BuildContext context) {
    final tokens = V7ThemeTokens.of(context);
    final trend = compact && snapshot.dailyTrend.length > 7
        ? snapshot.dailyTrend.sublist(snapshot.dailyTrend.length - 7)
        : snapshot.dailyTrend;
    final int maximumMilliseconds = trend.fold<int>(
      0,
      (int current, FocusDailyStatistic item) =>
          item.focusedDuration.inMilliseconds > current
          ? item.focusedDuration.inMilliseconds
          : current,
    );
    final bool sevenDay = trend.length <= 7;
    return V7CeramicCard(
      key: const Key('focus-trend-card'),
      padding: EdgeInsets.all(compact ? 12 : 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          V7SectionHeader(
            title: compact ? '近 7 天趋势' : '每日专注分布',
            icon: Icons.bar_chart_rounded,
            trailing: compact
                ? null
                : Text(
                    sevenDay ? '7 日' : '30 日',
                    style: TextStyle(color: tokens.textSecondary, fontSize: 12),
                  ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            key: const Key('focus-trend-line-chart'),
            height: compact ? 108 : 164,
            child: Semantics(
              image: true,
              label:
                  '每日专注时长，${trend.map((day) => '${day.date.month}月${day.date.day}日 ${day.focusedDuration.inMinutes} 分钟').join('，')}',
              child: CustomPaint(
                painter: _FocusTrendPainter(
                  trend: trend,
                  maximumMilliseconds: maximumMilliseconds,
                  lineColor: tokens.accentText,
                  gridColor: tokens.borderStrong,
                  labelColor: tokens.textSecondary,
                  barColor: tokens.accentFill,
                  showLine: !compact,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 按可用尺寸绘制每日柱条、可选折线、网格和日期标签。
class _FocusTrendPainter extends CustomPainter {
  /// 创建一张只依赖统计数据与主题颜色的趋势图。
  const _FocusTrendPainter({
    required this.trend,
    required this.maximumMilliseconds,
    required this.lineColor,
    required this.gridColor,
    required this.labelColor,
    required this.barColor,
    required this.showLine,
  });

  final List<FocusDailyStatistic> trend;
  final int maximumMilliseconds;
  final Color lineColor;
  final Color gridColor;
  final Color labelColor;
  final Color barColor;
  final bool showLine;

  /// 在任意宽度上等距分布数据点，并为零数据保留可见基线。
  @override
  void paint(Canvas canvas, Size size) {
    if (trend.isEmpty || size.width <= 0 || size.height <= 0) {
      return;
    }
    final int verticalStepMinutes = _trendAxisStepMinutes(maximumMilliseconds);
    final int verticalMaximumMinutes = verticalStepMinutes * 3;
    final axisLabelStyle = v7TabularFiguresStyle(
      TextStyle(color: labelColor, fontSize: 9),
    );
    final TextPainter widestVerticalLabel = TextPainter(
      text: TextSpan(
        text: _formatTrendAxisDuration(verticalMaximumMinutes),
        style: axisLabelStyle,
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final double left = widestVerticalLabel.width + 12;
    const double right = 4;
    const double top = 8;
    const double bottom = 28;
    final Rect chart = Rect.fromLTRB(
      left,
      top,
      size.width - right,
      size.height - bottom,
    );
    final Paint gridPaint = Paint()
      ..color = gridColor.withValues(alpha: 0.55)
      ..strokeWidth = 1;
    for (int row = 0; row <= 3; row += 1) {
      final double y = chart.top + chart.height * row / 3;
      canvas.drawLine(Offset(chart.left, y), Offset(chart.right, y), gridPaint);
      final int minutes = verticalMaximumMinutes - verticalStepMinutes * row;
      final TextPainter labelPainter = TextPainter(
        text: TextSpan(
          text: _formatTrendAxisDuration(minutes),
          style: axisLabelStyle,
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      labelPainter.paint(
        canvas,
        Offset(
          chart.left - labelPainter.width - 7,
          y - labelPainter.height / 2,
        ),
      );
    }
    if (chart.width < 24) return;
    final slotWidth = chart.width / trend.length;
    final barWidth = (slotWidth * 0.56).clamp(1.0, 28.0);
    final List<Offset> points = List<Offset>.generate(trend.length, (
      int index,
    ) {
      final double x = chart.left + slotWidth * (index + 0.5);
      final double ratio =
          trend[index].focusedDuration.inMilliseconds /
          Duration(minutes: verticalMaximumMinutes).inMilliseconds;
      return Offset(x, chart.bottom - chart.height * ratio.clamp(0.0, 1.0));
    }, growable: false);
    final barPaint = Paint()
      ..color = barColor.withValues(alpha: showLine ? 0.25 : 0.78);
    for (final point in points) {
      if (point.dy >= chart.bottom) continue;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTRB(
            point.dx - barWidth / 2,
            point.dy,
            point.dx + barWidth / 2,
            chart.bottom,
          ),
          const Radius.circular(3),
        ),
        barPaint,
      );
    }
    if (showLine) {
      final linePath = Path()..addPolygon(points, false);
      canvas.drawPath(
        linePath,
        Paint()
          ..color = lineColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.8
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
    }
    _paintDateLabels(canvas, chart, points);
  }

  /// 根据画布宽度抽样日期标签，始终保留起止日期且避免长范围挤在一起。
  void _paintDateLabels(Canvas canvas, Rect chart, List<Offset> points) {
    final List<int> labelIndexes = _adaptiveDateLabelIndexes(
      itemCount: trend.length,
      availableWidth: chart.width,
    );
    for (final int index in labelIndexes) {
      final DateTime date = trend[index].date;
      final TextPainter painter = TextPainter(
        text: TextSpan(
          text: '${date.month}/${date.day}',
          style: v7TabularFiguresStyle(
            TextStyle(color: labelColor, fontSize: 9),
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final double x = (points[index].dx - painter.width / 2).clamp(
        chart.left,
        (chart.right - painter.width).clamp(chart.left, chart.right),
      );
      painter.paint(canvas, Offset(x, chart.bottom + 7));
    }
  }

  /// 数据或主题颜色改变时请求 Flutter 重绘趋势图。
  @override
  bool shouldRepaint(covariant _FocusTrendPainter oldDelegate) {
    return oldDelegate.trend != trend ||
        oldDelegate.maximumMilliseconds != maximumMilliseconds ||
        oldDelegate.lineColor != lineColor ||
        oldDelegate.gridColor != gridColor ||
        oldDelegate.labelColor != labelColor ||
        oldDelegate.barColor != barColor ||
        oldDelegate.showLine != showLine;
  }
}

/// 返回趋势图三等分纵轴使用的易读分钟步长。
int _trendAxisStepMinutes(int maximumMilliseconds) {
  final int maximumMinutes = maximumMilliseconds <= 0
      ? 1
      : (maximumMilliseconds / Duration.millisecondsPerMinute).ceil();
  final int target = (maximumMinutes / 3).ceil();
  const List<int> preferred = <int>[
    1,
    2,
    5,
    10,
    15,
    20,
    30,
    60,
    120,
    180,
    240,
    360,
    480,
    720,
    1440,
  ];
  for (final int value in preferred) {
    if (value >= target) {
      return value;
    }
  }
  return ((target / 1440).ceil()) * 1440;
}

/// 把纵轴分钟值压缩成不易挤占图表空间的中文时长。
String _formatTrendAxisDuration(int minutes) {
  if (minutes == 0) {
    return '0';
  }
  if (minutes < 60) {
    return '$minutes 分';
  }
  if (minutes % 60 == 0) {
    return '${minutes ~/ 60} 时';
  }
  return '${(minutes / 60).toStringAsFixed(1)} 时';
}

/// 按可用宽度决定日期标签数量，短范围尽量全显，长范围自动稀疏。
List<int> _adaptiveDateLabelIndexes({
  required int itemCount,
  required double availableWidth,
}) {
  if (itemCount <= 0) {
    return const <int>[];
  }
  if (itemCount == 1) {
    return const <int>[0];
  }
  final int maximumLabels = (availableWidth / 42).floor().clamp(2, itemCount);
  final int step = ((itemCount - 1) / (maximumLabels - 1)).ceil();
  final List<int> indexes = <int>[
    for (int index = 0; index < itemCount; index += step) index,
  ];
  if (indexes.last != itemCount - 1) {
    indexes.add(itemCount - 1);
  }
  return indexes;
}
