import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/layout/adaptive_page_frame.dart';
import '../../core/theme/v7_palette.dart';
import '../../core/widgets/drag_selection_region.dart';
import '../../core/widgets/v7_surface.dart';
import '../../models/learning_course_summary.dart';
import '../../models/learning_list_entry.dart';
import '../../models/learning_subject_folder.dart';
import '../../services/bilibili_service.dart';
import '../../services/learning_list_service.dart';
import '../../services/visual_preferences_service.dart';
import '../profile/app_favorite_folders_page.dart';
import '../profile/offline_videos_page.dart';
import 'course_group_card.dart';
import 'learning_folder_appearance.dart';
import 'learning_video_launcher.dart';
import 'today_learning_view.dart';

/// 学习清单支持按自然日查看计划，或按课程管理已加入的分 P。
enum LearningListViewMode { today, courses }

/// 展示并管理保存在当前设备上的学习任务，不包含账号或云端同步功能。
class LearningListPage extends StatefulWidget {
  /// 创建学习清单页面；测试可注入内存服务和固定视频详情服务。
  const LearningListPage({
    super.key,
    this.learningListService,
    this.videoService,
    this.initialViewMode = LearningListViewMode.courses,
    this.embeddedInShell = false,
    this.onOpenNavigation,
    this.onStartFocusForEntry,
  });

  final LearningListService? learningListService;
  final BilibiliService? videoService;
  final LearningListViewMode initialViewMode;
  final bool embeddedInShell;
  final VoidCallback? onOpenNavigation;
  final Future<void> Function(LearningListEntry entry)? onStartFocusForEntry;

  /// 创建保存任务列表、搜索、排序和异步操作反馈的页面状态。
  @override
  State<LearningListPage> createState() => _LearningListPageState();
}

/// 管理学习清单的本机读取、搜索、手动排序、状态变更和继续学习操作。
class _LearningListPageState extends State<LearningListPage> {
  late final LearningListService _learningListService;
  late final BilibiliService _videoService;
  late final TextEditingController _searchController;
  final ScrollController _listController = ScrollController();
  late LearningListViewMode _viewMode;
  final Set<String> _collapsedCourses = {};
  bool _editingPartOrder = false;
  bool _todaySeeded = false;
  Future<void>? _seedingToday;
  Timer? _nextDayTimer;
  int _loadGeneration = 0;
  VisualPreferencesController? _localVisualPreferences;
  bool _hasVisualPreferencesScope = false;
  List<LearningListEntry> _entries = const <LearningListEntry>[];
  List<LearningSubjectFolder> _folders = const [];
  bool _allFolders = true;
  bool _newestFirst = false;
  bool _sortSaving = false;
  String? _folderId;
  bool _folderBusy = false;
  String _query = '';
  LearningListStatus? _statusFilter;
  bool _selecting = false;
  final Set<String> _selected = {};
  String? _selectionAnchorId;
  final GlobalKey _selectionStartRow = GlobalKey();
  String? _selectionStartId;

  bool get _supportsShiftSelection =>
      !kIsWeb &&
      switch (defaultTargetPlatform) {
        TargetPlatform.windows ||
        TargetPlatform.macOS ||
        TargetPlatform.linux => true,
        _ => false,
      };

  bool get _canReorder =>
      !_newestFirst &&
      !_sortSaving &&
      _query.isEmpty &&
      _statusFilter == null &&
      !_selecting &&
      !_folderBusy;
  bool _searching = false;
  bool _loading = true;
  bool _reordering = false;
  String? _openingStableId;
  String? _updatingStableId;
  bool get _canSelectTasks =>
      !_loading &&
      !_folderBusy &&
      !_sortSaving &&
      !_reordering &&
      _openingStableId == null &&
      _updatingStableId == null;

  /// 初始化服务、搜索控制器并读取设备上已有的学习任务。
  @override
  void initState() {
    super.initState();
    _learningListService = widget.learningListService ?? LearningListService();
    _videoService = widget.videoService ?? BilibiliVideoInfoService();
    _searchController = TextEditingController();
    _viewMode = widget.initialViewMode;
    LearningListService.revision.addListener(_onRevision);
    _scheduleDayChange();
    unawaited(
      _reloadEntries(seedToday: _viewMode == LearningListViewMode.today),
    );
  }

  /// 独立路由也会读取本机外观偏好，已有全局作用域时直接共用。
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _hasVisualPreferencesScope =
        VisualPreferencesScope.maybeOf(context) != null;
    if (!_hasVisualPreferencesScope) {
      final controller = _localVisualPreferences ??=
          VisualPreferencesController();
      unawaited(controller.initialize());
    }
  }

  /// 页面销毁时释放搜索和滚动控制器。
  @override
  void dispose() {
    LearningListService.revision.removeListener(_onRevision);
    _nextDayTimer?.cancel();
    _localVisualPreferences?.dispose();
    _searchController.dispose();
    _listController.dispose();
    super.dispose();
  }

  /// 重新读取本机任务；刷新期间保留旧列表，避免界面突然跳为空白。
  Future<void> _reloadEntries({
    bool seedToday = false,
    bool background = false,
  }) async {
    if (!mounted) return;
    if (!background) {
      setState(() => _loading = true);
    }
    if (seedToday && !_todaySeeded) {
      await (_seedingToday ??= _seedToday());
      _seedingToday = null;
    }
    if (!mounted) return;
    final generation = ++_loadGeneration;
    final LearningListState state;
    try {
      state = await _learningListService.loadState();
    } catch (_) {
      if (mounted && generation == _loadGeneration) {
        setState(() => _loading = false);
        _showSaveError();
      }
      return;
    }
    final newestFirst = await _learningListService.loadNewestFirst().catchError(
      (Object _) => _newestFirst,
    );
    if (!mounted || generation != _loadGeneration) return;
    setState(() {
      _newestFirst = newestFirst;
      if (newestFirst) _editingPartOrder = false;
      if (!_learningListService.readFailed) _applyState(state);
      _loading = false;
    });
  }

  /// 在首次进入今日计划时补种一次，原有课程入口仍保持只读加载。
  Future<void> _seedToday() async {
    try {
      await _learningListService.ensureInitialTodaySeed();
      _todaySeeded = true;
    } catch (_) {
      _showSaveError();
    }
  }

  /// 接收其他页面的成功写入，静默刷新当前清单和学科分组。
  void _onRevision() => unawaited(_reloadEntries(background: true));

  /// 到本地午夜时更新两种视图的今日标记，不写入清单。
  void _scheduleDayChange() {
    final now = DateTime.now();
    final nextDay = DateTime(now.year, now.month, now.day + 1);
    _nextDayTimer = Timer(nextDay.difference(now), () {
      setState(() {});
      _scheduleDayChange();
    });
  }

  /// 切换视图，离开课程时退出多选，进入今日时加载首次计划。
  void _selectView(LearningListViewMode mode) {
    if (mode == _viewMode) return;
    setState(() {
      _viewMode = mode;
      _selecting = false;
      _clearSelection();
    });
    if (mode == LearningListViewMode.today && !_todaySeeded) {
      unawaited(_reloadEntries(seedToday: true));
    }
  }

  /// 读取当天分 P，沿用清单的手动顺序或最近加入优先设置。
  List<LearningListEntry> get _todayEntries {
    final entries = _learningListService.projectTodayEntries(_entries);
    if (!_newestFirst) return entries;
    return List.of(entries)..sort(_compareNewestWithCompletion);
  }

  /// 保存最新优先或手动顺序，失败时保留当前选项。
  Future<void> _setNewestFirst(bool value) async {
    if (_sortSaving || _reordering || value == _newestFirst) return;
    setState(() => _sortSaving = true);
    try {
      await _learningListService.saveNewestFirst(value);
      if (mounted) {
        setState(() {
          _newestFirst = value;
          if (value) _editingPartOrder = false;
        });
      }
    } catch (_) {
      _showSaveError();
    } finally {
      if (mounted) setState(() => _sortSaving = false);
    }
  }

  /// 打开 AppBar 内的搜索输入框，并让软键盘立即聚焦到学习清单关键词。
  void _openSearch() {
    setState(() => _searching = true);
  }

  /// 关闭搜索、清空关键词并恢复完整学习清单的手动排序能力。
  void _closeSearch() {
    _searchController.clear();
    setState(() {
      _query = '';
      _searching = false;
      _pruneHiddenSelection();
    });
  }

  /// 更新搜索关键词；只过滤当前已读取的本机任务，不会把关键词发送到网络。
  void _updateQuery(String value) {
    setState(() {
      _query = value.trim().toLowerCase();
      _pruneHiddenSelection();
    });
  }

  void _updateStatusFilter(LearningListStatus? status) {
    setState(() {
      _statusFilter = status;
      _pruneHiddenSelection();
    });
  }

  // Bulk actions apply only to the tasks the user can still see and review.
  void _pruneHiddenSelection() {
    if (_selected.isEmpty && _selectionAnchorId == null) return;
    final visible = _entries
        .where(_matchesQuery)
        .map((e) => e.stableId)
        .toSet();
    _selected.retainAll(visible);
    if (!visible.contains(_selectionAnchorId)) _selectionAnchorId = null;
  }

  void _clearSelection() {
    _selected.clear();
    _selectionAnchorId = null;
    _selectionStartId = null;
  }

  /// 开启分 P 多选，并在工具栏出现后让首个选中行尽量保持可见。
  void _beginSelection(LearningListEntry entry) {
    if (!_canSelectTasks || _selecting || !_matchesQuery(entry)) return;
    setState(() {
      _selecting = true;
      _selected.add(entry.stableId);
      _selectionAnchorId = entry.stableId;
      _selectionStartId = entry.stableId;
    });
    // The newly shown bulk-action toolbar may push this row below the fold.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_selecting || !_selected.contains(entry.stableId)) {
        return;
      }
      final rowContext = _selectionStartRow.currentContext;
      if (rowContext == null) return;
      unawaited(
        Scrollable.ensureVisible(
          rowContext,
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
        ),
      );
    });
  }

  void _setEntryChecked(LearningListEntry entry, bool checked) {
    // Filter state may have changed before the region's next build.
    if (checked && _matchesQuery(entry)) {
      _selected.add(entry.stableId);
    } else {
      _selected.remove(entry.stableId);
    }
  }

  void _changeEntrySelection(
    LearningListEntry entry, {
    required bool checked,
    required bool extend,
  }) {
    if (!_selecting || !_canSelectTasks || !_matchesQuery(entry)) return;
    if (!extend) {
      setState(() {
        _setEntryChecked(entry, checked);
        _selectionAnchorId = entry.stableId;
      });
      return;
    }

    // Use displayed order, not storage order or only the mounted rows.
    final visible = [..._activeEntries, ..._completedEntries];
    final target = visible.indexWhere((row) => row.stableId == entry.stableId);
    if (target == -1) return;
    final anchor = visible.indexWhere(
      (row) => row.stableId == _selectionAnchorId,
    );
    final first = anchor == -1 || target < anchor ? target : anchor;
    final last = anchor > target ? anchor : target;
    setState(() {
      if (anchor == -1) _selectionAnchorId = entry.stableId;
      for (var i = first; i <= last; i++) {
        _selected.add(visible[i].stableId);
      }
    });
  }

  void _selectRange(
    DragSelectionUpdate change,
    List<LearningListEntry> visible,
  ) {
    if (!_selecting || !_canSelectTasks) return;
    final previous = change.previous;
    final current = change.current;
    final first = previous < current ? previous : current;
    final last = previous > current ? previous : current;
    setState(() {
      if (previous == change.anchor && current == change.anchor) {
        final anchor = visible[change.anchor];
        if (_matchesQuery(anchor)) _selectionAnchorId = anchor.stableId;
      }
      for (var i = first; i <= last; i++) {
        _setEntryChecked(visible[i], change.checked);
      }
    });
  }

  /// 判断一条任务是否匹配标题、UP 主、分 P 标题或 P 序号的本机搜索词。
  bool _matchesQuery(LearningListEntry entry) {
    if (!_allFolders && entry.folderId != _folderId) return false;
    if (_statusFilter != null && entry.status != _statusFilter) return false;
    if (_query.isEmpty) {
      return true;
    }
    final String haystack = <String>[
      entry.title,
      entry.ownerName,
      entry.partTitle,
      _folderName(entry.folderId),
      'p${entry.partPageNumber}',
    ].join('\n').toLowerCase();
    return haystack.contains(_query);
  }

  // Keep completed tasks in their own section. In newest-first mode the
  // playlist follows the same visible order, without rewriting manual ranks.
  List<LearningListEntry> _visibleEntries({required bool completed}) {
    final entries = _entries
        .where(
          (entry) =>
              (entry.status == LearningListStatus.completed) == completed &&
              _matchesQuery(entry),
        )
        .toList(growable: false);
    if (_newestFirst) {
      entries.sort(_compareNewest);
    }
    return entries;
  }

  /// 最新加入优先，同一时间则沿用手动序号和稳定 ID。
  int _compareNewest(LearningListEntry a, LearningListEntry b) {
    final newest = b.addedAt.compareTo(a.addedAt);
    if (newest != 0) return newest;
    final manual = a.sortOrder.compareTo(b.sortOrder);
    return manual == 0 ? a.stableId.compareTo(b.stableId) : manual;
  }

  /// 最近加入排序时也把完成的分 P 保留在末尾。
  int _compareNewestWithCompletion(LearningListEntry a, LearningListEntry b) {
    final completion = (a.status == LearningListStatus.completed ? 1 : 0)
        .compareTo(b.status == LearningListStatus.completed ? 1 : 0);
    return completion == 0 ? _compareNewest(a, b) : completion;
  }

  List<LearningListEntry> get _activeEntries =>
      _visibleEntries(completed: false);

  List<LearningListEntry> get _completedEntries =>
      _visibleEntries(completed: true);

  /// 查询任务视频详情并打开播放器，返回后刷新可能由播放器更新的学习进度。
  Future<void> _openEntry(
    LearningListEntry entry, {
    bool startFocus = false,
  }) async {
    if (_openingStableId != null || _updatingStableId != null || _reordering) {
      return;
    }
    setState(() => _openingStableId = entry.stableId);
    try {
      final onStartFocus = widget.onStartFocusForEntry;
      if (startFocus && onStartFocus != null) {
        await onStartFocus(entry);
      } else {
        await LearningVideoLauncher.open(
          context,
          entry,
          service: _videoService,
          learningListService: _learningListService,
          playlist: _viewMode == LearningListViewMode.today
              ? _todayEntries
              : [..._activeEntries, ..._completedEntries],
          startFocusMode: startFocus,
        );
      }
      if (mounted) {
        await _reloadEntries();
      }
    } catch (_) {
      _showSaveError();
    } finally {
      if (mounted) {
        setState(() => _openingStableId = null);
      }
    }
  }

  /// 更新指定视频分 P 的状态，并用服务返回的分区顺序刷新当前页面。
  Future<void> _changeStatus(
    LearningListEntry entry,
    LearningListStatus status,
  ) async {
    if (_updatingStableId != null || entry.status == status || _reordering) {
      return;
    }
    setState(() => _updatingStableId = entry.stableId);
    try {
      final state = await _learningListService.setEntryStatus(
        entry.stableId,
        status,
      );
      if (!mounted) {
        return;
      }
      setState(() => _applyState(state));
    } on LearningListCapacityException catch (error) {
      _showSaveError(message: error.message);
    } catch (_) {
      _showSaveError();
    } finally {
      if (mounted) {
        setState(() => _updatingStableId = null);
      }
    }
  }

  /// 写入或清除当前分 P 的计划日期，保留任务本身及其学习进度。
  Future<void> _changePlan(LearningListEntry entry, String? dayKey) async {
    if (_updatingStableId != null || _openingStableId != null || _reordering) {
      return;
    }
    setState(() => _updatingStableId = entry.stableId);
    try {
      if (dayKey == null &&
          !_todaySeeded &&
          _viewMode == LearningListViewMode.courses) {
        await (_seedingToday ??= _seedToday());
        _seedingToday = null;
      }
      final state = await _learningListService.setPlannedForDay(
        entry.stableId,
        dayKey,
      );
      if (mounted) setState(() => _applyState(state));
    } catch (_) {
      _showSaveError();
    } finally {
      if (mounted) setState(() => _updatingStableId = null);
    }
  }

  /// 询问后移除单个视频分 P，避免误触清掉同一视频的其他学习计划。
  Future<void> _confirmRemove(LearningListEntry entry) async {
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) => AlertDialog(
        title: const Text('移出学习清单'),
        content: Text(
          '确定移除“${entry.title}”的 P${entry.partPageNumber} 吗？观看记录和笔记不会被删除。',
        ),
        actions: <Widget>[
          TextButton(
            // 取消函数只关闭确认框，保持学习任务不变。
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            // 确认函数把决定返回页面，再由本机服务执行只移除当前分 P 的操作。
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('移除'),
          ),
        ],
      ),
    );
    if (confirmed != true ||
        !mounted ||
        _updatingStableId != null ||
        _reordering) {
      return;
    }
    setState(() => _updatingStableId = entry.stableId);
    try {
      final List<LearningListEntry> updated = await _learningListService.remove(
        entry.bvid,
        partCid: entry.partCid,
      );
      if (mounted) {
        setState(() {
          _entries = updated;
          _pruneHiddenSelection();
        });
      }
    } catch (_) {
      _showSaveError();
    } finally {
      if (mounted) {
        setState(() => _updatingStableId = null);
      }
    }
  }

  /// 按拖拽结果持久化未完成任务顺序；搜索期间禁用拖拽，避免只排序局部结果。
  Future<void> _reorderActiveEntries(int oldIndex, int newIndex) async {
    if (!_canReorder || _reordering || _updatingStableId != null) {
      return;
    }
    final List<LearningListEntry> activeEntries = _activeEntries;
    if (oldIndex < 0 || oldIndex >= activeEntries.length) {
      return;
    }
    final int targetIndex = newIndex;
    if (targetIndex < 0 || targetIndex >= activeEntries.length) {
      return;
    }
    final List<LearningListEntry> reordered = List<LearningListEntry>.of(
      activeEntries,
    );
    final LearningListEntry moved = reordered.removeAt(oldIndex);
    reordered.insert(targetIndex, moved);
    await _savePartOrder(reordered);
  }

  /// 持久化当前学科的完整未完成顺序，沿用原有保存失败反馈。
  Future<void> _savePartOrder(List<LearningListEntry> reordered) async {
    setState(() => _reordering = true);
    try {
      final List<LearningListEntry> updated = await _learningListService
          .reorderIncomplete(
            reordered
                .map((LearningListEntry entry) => entry.stableId)
                .toList(growable: false),
            folderId: _folderId,
            withinFolder: !_allFolders,
          );
      if (mounted) {
        setState(() {
          _entries = updated;
          _pruneHiddenSelection();
        });
      }
    } catch (_) {
      _showSaveError();
    } finally {
      if (mounted) {
        setState(() => _reordering = false);
      }
    }
  }

  Future<void> _removeSelected() async {
    // Delete exactly the set shown in the confirmation, even if a sweep is
    // still releasing when a second pointer taps the bulk action.
    final selected = Set<String>.of(_selected);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('移除所选学习任务'),
        content: Text('移除 ${selected.length} 条任务？观看记录和笔记保留。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('移除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      final entries = await _learningListService.removeBatch(selected);
      if (mounted) {
        setState(() {
          _entries = entries;
          _clearSelection();
        });
      }
    } catch (_) {
      _showSaveError();
    }
  }

  /// 批量更新选中任务，容量超限时保留原状态和选择。
  Future<void> _changeSelected(LearningListStatus status) async {
    try {
      final entries = await _learningListService.updateStatuses(
        Set.of(_selected),
        status,
      );
      if (mounted) {
        setState(() {
          _entries = entries;
          _clearSelection();
        });
      }
    } on LearningListCapacityException catch (error) {
      _showSaveError(message: error.message);
    } catch (_) {
      _showSaveError();
    }
  }

  void _applyState(LearningListState state) {
    _entries = state.entries;
    _folders = state.folders;
    if (_folderId != null &&
        !_folders.any((folder) => folder.id == _folderId)) {
      _folderId = null;
      _allFolders = false;
    }
    _pruneHiddenSelection();
  }

  String _folderName(String? id) {
    for (final folder in _folders) {
      if (folder.id == id) return folder.name;
    }
    return '未分组';
  }

  Future<void> _editFolder([LearningSubjectFolder? folder]) async {
    if (_folderBusy) return;
    var name = folder?.name ?? '';
    var iconId = learningFolderIcon(folder?.iconId ?? '').id;
    var colorId = learningFolderColor(folder?.colorId ?? '').id;
    String? error;
    var saving = false;
    final result = await showModalBottomSheet<LearningListState>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheet) => StatefulBuilder(
        builder: (sheet, updateSheet) {
          Future<void> save() async {
            if (saving) return;
            updateSheet(() {
              saving = true;
              error = null;
            });
            try {
              final result = folder == null
                  ? await _learningListService.createFolder(
                      name,
                      iconId: iconId,
                      colorId: colorId,
                    )
                  : await _learningListService.renameFolder(
                      folder.id,
                      name,
                      iconId: iconId,
                      colorId: colorId,
                    );
              if (sheet.mounted) Navigator.pop(sheet, result);
            } catch (exception) {
              if (sheet.mounted) {
                updateSheet(() {
                  saving = false;
                  error = exception is ArgumentError
                      ? exception.message.toString()
                      : '未保存，请重试';
                });
              }
            }
          }

          Future<void> delete() async {
            if (saving || folder == null) return;
            updateSheet(() => saving = true);
            final deleted = await _deleteFolder(folder);
            if (!sheet.mounted) return;
            if (deleted) {
              Navigator.pop(sheet);
            } else {
              updateSheet(() => saving = false);
            }
          }

          final colors = Theme.of(sheet).colorScheme;
          final inset = MediaQuery.viewInsetsOf(sheet).bottom;
          final maxHeight = (MediaQuery.sizeOf(sheet).height * 0.92 - inset)
              .clamp(120.0, double.infinity);
          return PopScope(
            canPop: !saving,
            child: Padding(
              padding: EdgeInsets.only(bottom: inset),
              child: Center(
                heightFactor: 1,
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: 600,
                    maxHeight: maxHeight,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(24, 12, 12, 0),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                folder == null ? '新建分组' : '编辑分组',
                                style: Theme.of(sheet).textTheme.titleLarge,
                              ),
                            ),
                            IconButton(
                              tooltip: '关闭',
                              onPressed: saving
                                  ? null
                                  : () => Navigator.pop(sheet),
                              icon: const Icon(Icons.close),
                            ),
                          ],
                        ),
                      ),
                      Flexible(
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.symmetric(horizontal: 24),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  LearningFolderBadge(
                                    key: const Key('learning-folder-preview'),
                                    iconId: iconId,
                                    colorId: colorId,
                                    size: 36,
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: TextFormField(
                                      key: const Key('learning-folder-name'),
                                      initialValue: name,
                                      maxLength: LearningSubjectFolder
                                          .maximumNameCharacters,
                                      enabled: !saving,
                                      decoration: InputDecoration(
                                        labelText: '分组名称',
                                        hintText: '例如：数学、英语',
                                        counterText: '',
                                        filled: true,
                                        fillColor: colors.surfaceContainerLow,
                                        border: OutlineInputBorder(
                                          borderRadius: BorderRadius.circular(
                                            12,
                                          ),
                                          borderSide: BorderSide.none,
                                        ),
                                        errorText: error,
                                        errorMaxLines: 3,
                                      ),
                                      onChanged: (value) => name = value,
                                      onFieldSubmitted: (_) => save(),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 12),
                              Text(
                                '分组图标',
                                style: Theme.of(sheet).textTheme.titleSmall,
                              ),
                              const SizedBox(height: 8),
                              LayoutBuilder(
                                builder: (context, constraints) {
                                  final columns = (constraints.maxWidth / 48)
                                      .floor()
                                      .clamp(1, 6);
                                  return GridView.count(
                                    crossAxisCount: columns,
                                    shrinkWrap: true,
                                    physics:
                                        const NeverScrollableScrollPhysics(),
                                    children: [
                                      for (final item in learningFolderIcons)
                                        Semantics(
                                          label: item.label,
                                          button: true,
                                          selected: item.id == iconId,
                                          child: Tooltip(
                                            message: item.label,
                                            child: InkWell(
                                              key: Key(
                                                'learning-folder-icon-${item.id}',
                                              ),
                                              borderRadius:
                                                  BorderRadius.circular(10),
                                              onTap: saving
                                                  ? null
                                                  : () => updateSheet(
                                                      () => iconId = item.id,
                                                    ),
                                              child: Container(
                                                margin: const EdgeInsets.all(3),
                                                decoration: BoxDecoration(
                                                  borderRadius:
                                                      BorderRadius.circular(10),
                                                  color: item.id == iconId
                                                      ? colors.primaryContainer
                                                      : colors
                                                            .surfaceContainerLow,
                                                  border: Border.all(
                                                    color: item.id == iconId
                                                        ? Theme.of(
                                                            sheet,
                                                          ).colorScheme.primary
                                                        : Colors.transparent,
                                                    width: 2,
                                                  ),
                                                ),
                                                child: Center(
                                                  child: LearningFolderGlyph(
                                                    iconId: item.id,
                                                    size: 22,
                                                    color: item.id == iconId
                                                        ? colors
                                                              .onPrimaryContainer
                                                        : colors
                                                              .onSurfaceVariant,
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                    ],
                                  );
                                },
                              ),
                              const SizedBox(height: 16),
                              Text(
                                '颜色',
                                style: Theme.of(sheet).textTheme.titleSmall,
                              ),
                              const SizedBox(height: 8),
                              Wrap(
                                children: [
                                  for (final item in learningFolderColors)
                                    Semantics(
                                      label: item.label,
                                      button: true,
                                      selected: item.id == colorId,
                                      child: Tooltip(
                                        message: item.label,
                                        child: InkWell(
                                          key: Key(
                                            'learning-folder-color-${item.id}',
                                          ),
                                          borderRadius: BorderRadius.circular(
                                            24,
                                          ),
                                          onTap: saving
                                              ? null
                                              : () => updateSheet(
                                                  () => colorId = item.id,
                                                ),
                                          child: SizedBox.square(
                                            dimension: 48,
                                            child: Center(
                                              child: Container(
                                                width: 28,
                                                height: 28,
                                                decoration: BoxDecoration(
                                                  color: item.color,
                                                  shape: BoxShape.circle,
                                                  border: Border.all(
                                                    color: item.id == colorId
                                                        ? Theme.of(sheet)
                                                              .colorScheme
                                                              .onSurface
                                                        : Colors.transparent,
                                                    width: 2,
                                                  ),
                                                ),
                                                child: item.id == colorId
                                                    ? const Icon(
                                                        Icons.check,
                                                        size: 17,
                                                        color: Colors.black,
                                                      )
                                                    : null,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(24, 8, 24, 12),
                        child: SafeArea(
                          top: false,
                          child: LayoutBuilder(
                            builder: (context, constraints) {
                              final saveButton = FilledButton(
                                key: const Key('save-learning-folder'),
                                onPressed: saving ? null : save,
                                child: Text(
                                  saving
                                      ? '保存中'
                                      : folder == null
                                      ? '创建分组'
                                      : '保存',
                                ),
                              );
                              if (folder == null) {
                                return SizedBox(
                                  width: double.infinity,
                                  child: saveButton,
                                );
                              }
                              final deleteButton = TextButton(
                                key: const Key('delete-learning-folder'),
                                onPressed: saving ? null : delete,
                                style: TextButton.styleFrom(
                                  foregroundColor: colors.error,
                                ),
                                child: const Text('删除分组'),
                              );
                              final scale =
                                  MediaQuery.textScalerOf(context).scale(14) /
                                  14;
                              if (constraints.maxWidth < 180 * scale) {
                                return Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [deleteButton, saveButton],
                                );
                              }
                              return Row(
                                children: [
                                  deleteButton,
                                  const SizedBox(width: 12),
                                  Expanded(child: saveButton),
                                ],
                              );
                            },
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
    if (result != null && mounted) setState(() => _applyState(result));
  }

  Future<bool> _deleteFolder(LearningSubjectFolder folder) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        title: const Text('删除学科分组'),
        content: Text('删除“${folder.name}”？组内学习任务会移到“未分组”，学习进度、观看记录和笔记保留。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const Key('confirm-delete-learning-folder'),
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('删除分组'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || _folderBusy) return false;
    return _changeFolders(() => _learningListService.deleteFolder(folder.id));
  }

  Future<bool> _changeFolders(
    Future<LearningListState> Function() action,
  ) async {
    if (_folderBusy) return false;
    setState(() => _folderBusy = true);
    try {
      final state = await action();
      if (mounted) {
        setState(() {
          _applyState(state);
          _clearSelection();
        });
      }
      return true;
    } catch (_) {
      _showSaveError();
      return false;
    } finally {
      if (mounted) setState(() => _folderBusy = false);
    }
  }

  Future<void> _moveToFolder(Set<String> ids) async {
    if (_folderBusy || ids.isEmpty) return;
    final destination = await showDialog<String>(
      context: context,
      builder: (dialog) => SimpleDialog(
        title: const Text('移动到学科分组'),
        children: [
          SimpleDialogOption(
            key: const Key('move-folder-ungrouped'),
            onPressed: () => Navigator.pop(dialog, ''),
            child: const Text('未分组'),
          ),
          for (final folder in _folders)
            SimpleDialogOption(
              key: Key('move-folder-${folder.id}'),
              onPressed: () => Navigator.pop(dialog, folder.id),
              child: Text(folder.name),
            ),
          if (_folders.isEmpty)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text('可先在清单顶部新建学科分组。'),
            ),
        ],
      ),
    );
    if (destination == null || !mounted) return;
    await _changeFolders(
      () => _learningListService.moveEntries(
        ids,
        destination.isEmpty ? null : destination,
      ),
    );
  }

  /// 复用同一组学科控件，窄屏横向滚动，宽屏在侧栏纵向排列。
  Widget _buildFolderHeader({bool inSidebar = false}) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        children: [
          const Expanded(
            child: Text('学科分组', style: TextStyle(fontWeight: FontWeight.w700)),
          ),
          IconButton(
            key: const Key('create-learning-folder'),
            tooltip: '新建学科分组',
            onPressed: _folderBusy ? null : () => _editFolder(),
            icon: const Icon(Icons.create_new_folder_outlined),
          ),
        ],
      ),
      LayoutBuilder(
        builder: (context, constraints) {
          final chips = <Widget>[
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ChoiceChip(
                key: const Key('learning-folder-all'),
                label: Text('全部学科（${_entries.length}）'),
                selected: _allFolders,
                onSelected: (_) => _selectFolder(null, all: true),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ChoiceChip(
                key: const Key('learning-folder-ungrouped'),
                label: Text(
                  '未分组（${_entries.where((entry) => entry.folderId == null).length}）',
                ),
                selected: !_allFolders && _folderId == null,
                onSelected: (_) => _selectFolder(null),
              ),
            ),
            for (final folder in _folders)
              _buildFolderChip(folder, maxWidth: constraints.maxWidth),
          ];
          return inSidebar
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: chips,
                )
              : SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(children: chips),
                );
        },
      ),
      if (_folderBusy) const LinearProgressIndicator(),
      const SizedBox(height: 8),
    ],
  );

  /// 选择学科时打开该学科的课程，并清除此前的批量选择。
  void _selectFolder(String? folderId, {bool all = false}) {
    _selectView(LearningListViewMode.courses);
    setState(() {
      _allFolders = all;
      if (!all) _folderId = folderId;
      _clearSelection();
    });
  }

  /// 学科徽标和管理按钮复用已有外观和交互。
  Widget _buildFolderChip(
    LearningSubjectFolder folder, {
    required double maxWidth,
  }) {
    final selected = !_allFolders && _folderId == folder.id;
    final count = _entries.where((entry) => entry.folderId == folder.id).length;
    final suffix = '（$count）';
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: InputChip(
          key: Key('learning-folder-${folder.id}'),
          selected: selected,
          // Keep the user's folder badge visible; the native chip fill
          // indicates selection just as it does on the built-in filters.
          showCheckmark: false,
          avatar: Center(
            child: LearningFolderBadge(
              iconId: folder.iconId,
              colorId: folder.colorId,
              size: 22,
            ),
          ),
          label: Semantics(
            label: '${folder.name}$suffix',
            excludeSemantics: true,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    folder.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                Text(suffix),
              ],
            ),
          ),
          onSelected: (_) => _selectFolder(folder.id),
          // Keep the native vertical padding and trim only the menu end.
          padding: const EdgeInsetsDirectional.fromSTEB(8, 8, 4, 8),
          // InputChip's separate trailing action opens management, not deletion.
          deleteIcon: Icon(
            Icons.more_vert,
            key: Key('manage-learning-folder-${folder.id}'),
            size: 16,
          ),
          deleteIconBoxConstraints: const BoxConstraints.tightFor(
            width: 24,
            height: 16,
          ),
          deleteButtonTooltipMessage: '管理${folder.name}分组',
          onDeleted: _folderBusy ? null : () => _editFolder(folder),
        ),
      ),
    );
  }

  /// 显示存储错误或当前操作的容量提示。
  void _showSaveError({String message = '未保存，请检查设备存储后重试'}) {
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    }
  }

  /// 为三种学习状态返回稳定且有区分度的主题颜色。
  Color _statusColor(BuildContext context, LearningListStatus status) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    return switch (status) {
      LearningListStatus.notStarted => colors.outline,
      LearningListStatus.learning => colors.primary,
      LearningListStatus.completed => Colors.green.shade700,
    };
  }

  /// 保留分 P 行的键和值，供原有拖选、排序以及定位使用。
  Widget _buildSelectableEntry(
    LearningListEntry entry, {
    required int selectionIndex,
    int? reorderIndex,
  }) => DragSelectionTarget(
    key: ValueKey(entry.stableId),
    index: selectionIndex,
    builder: (context, handleKey) => KeyedSubtree(
      key: _selectionStartId == entry.stableId ? _selectionStartRow : null,
      child: _buildEntryCard(
        context,
        entry,
        handleKey: handleKey,
        reorderIndex: reorderIndex,
      ),
    ),
  );

  /// 创建一条带状态切换、继续学习、分 P 信息和移除入口的学习任务卡片。
  Widget _buildEntryCard(
    BuildContext rowContext,
    LearningListEntry entry, {
    Key? handleKey,
    int? reorderIndex,
    bool insideCourse = false,
  }) {
    final bool opening = _openingStableId == entry.stableId;
    final bool updating = _updatingStableId == entry.stableId;
    final bool completed = entry.status == LearningListStatus.completed;
    final bool checked = _selected.contains(entry.stableId);
    var shiftClick = false;
    final tokens = V7ThemeTokens.of(rowContext);
    final tabular =
        VisualPreferencesScope.maybeOf(rowContext)?.preferences.tabularTime ??
        true;
    final partTitle = 'P${entry.partPageNumber} ${entry.partTitle}'.trimRight();
    final body = Column(
      key: Key('learning-list-${entry.stableId}'),
      children: <Widget>[
        ListTile(
          contentPadding: EdgeInsets.fromLTRB(
            12,
            insideCourse ? 0 : 10,
            8,
            insideCourse ? 0 : 4,
          ),
          leading: _selecting
              ? Checkbox(
                  key: handleKey,
                  value: checked,
                  semanticLabel: entry.title,
                  onChanged: _canSelectTasks
                      ? (value) => _changeEntrySelection(
                          entry,
                          checked: value == true,
                          extend: shiftClick,
                        )
                      : null,
                )
              : insideCourse
              ? null
              : LearningCover(url: entry.thumbnailUrl),
          title: Text(
            insideCourse ? partTitle : entry.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          subtitle: insideCourse
              ? null
              : Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    '$partTitle\n${entry.ownerName}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (updating)
                const SizedBox.square(
                  dimension: 22,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else
                PopupMenuButton<Object>(
                  key: Key('learning-status-${entry.stableId}'),
                  tooltip: '管理学习任务',
                  onSelected: (action) {
                    if (action is LearningListStatus) {
                      unawaited(_changeStatus(entry, action));
                    } else if (action == 'move') {
                      unawaited(_moveToFolder({entry.stableId}));
                    } else if (action == 'remove') {
                      unawaited(_confirmRemove(entry));
                    }
                  },
                  itemBuilder: (BuildContext context) => [
                    for (final status in LearningListStatus.values)
                      PopupMenuItem<Object>(
                        value: status,
                        child: Row(
                          children: <Widget>[
                            Icon(
                              status == entry.status
                                  ? Icons.check_circle_rounded
                                  : Icons.circle_outlined,
                              color: _statusColor(context, status),
                              size: 18,
                            ),
                            const SizedBox(width: 8),
                            Text(status.label),
                          ],
                        ),
                      ),
                    const PopupMenuDivider(),
                    PopupMenuItem<Object>(
                      key: Key('move-learning-${entry.stableId}'),
                      value: 'move',
                      enabled:
                          !_folderBusy && !opening && !updating && !_reordering,
                      child: const Text('移动到学科分组'),
                    ),
                    PopupMenuItem<Object>(
                      key: Key('remove-learning-${entry.stableId}'),
                      value: 'remove',
                      enabled: !opening && !updating && !_reordering,
                      child: const Text('移出学习清单'),
                    ),
                  ],
                ),
              if (reorderIndex != null) ...<Widget>[
                const SizedBox(width: 2),
                ReorderableDragStartListener(
                  index: reorderIndex,
                  child: const Padding(
                    padding: EdgeInsets.all(8),
                    child: Icon(Icons.drag_handle_rounded),
                  ),
                ),
              ],
            ],
          ),
          onTap: _selecting
              ? _canSelectTasks
                    ? () => _changeEntrySelection(
                        entry,
                        checked: !checked,
                        extend: shiftClick,
                      )
                    : null
              : opening || updating || _reordering
              ? null
              : () => unawaited(_openEntry(entry)),
          onLongPress: !_selecting && _canSelectTasks
              ? () => _beginSelection(entry)
              : null,
        ),
        if (insideCourse)
          _buildCoursePartActions(entry, tokens, tabular: tabular)
        else ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 2, 16, 0),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final style = Theme.of(context).textTheme.labelSmall;
                final time =
                    '${formatLearningPosition(entry.position)} / ${formatLearningPosition(entry.duration)}';
                final label = Text(time, style: style);
                final bar = LinearProgressIndicator(
                  value: learningPartProgress(entry),
                  minHeight: 5,
                  borderRadius: BorderRadius.circular(999),
                );
                final fontSize = style?.fontSize ?? 11;
                final scaled = MediaQuery.textScalerOf(context).scale(fontSize);
                // Reserve room for the bar even when each time glyph is wide.
                if (constraints.maxWidth < 70 + time.length * scaled) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      bar,
                      const SizedBox(height: 4),
                      Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: label,
                      ),
                    ],
                  );
                }
                return Row(
                  children: [
                    Expanded(child: bar),
                    const SizedBox(width: 10),
                    label,
                  ],
                );
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 2, 8, 6),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final status = Row(
                  children: [
                    Icon(
                      Icons.circle,
                      size: 9,
                      color: _statusColor(context, entry.status),
                    ),
                    const SizedBox(width: 5),
                    Expanded(
                      child: Text(
                        '${entry.status.label} · ${_folderName(entry.folderId)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.labelMedium,
                      ),
                    ),
                  ],
                );
                final actions = <Widget>[
                  TextButton.icon(
                    key: Key('continue-learning-${entry.stableId}'),
                    // 继续按钮只为未完成项目打开播放器；已完成项目仍可点击卡片回看，但不参与顺序继续学习。
                    onPressed: opening || updating || _reordering || completed
                        ? null
                        : () => unawaited(_openEntry(entry)),
                    icon: opening
                        ? const SizedBox.square(
                            dimension: 15,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Icon(
                            completed
                                ? Icons.task_alt_rounded
                                : Icons.play_arrow_rounded,
                            size: 18,
                          ),
                    label: Text(completed ? '已完成' : '继续学习'),
                  ),
                ];
                // Keep the status and continue button reachable at narrow widths.
                final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
                if (constraints.maxWidth < 110 + 151 * scale) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: status,
                      ),
                      Wrap(alignment: WrapAlignment.end, children: actions),
                    ],
                  );
                }
                return Row(
                  children: [
                    Expanded(child: status),
                    ...actions,
                  ],
                );
              },
            ),
          ),
        ],
      ],
    );
    return Listener(
      onPointerUp: _selecting && _supportsShiftSelection
          ? (event) {
              if (event.kind != PointerDeviceKind.mouse ||
                  !HardwareKeyboard.instance.isShiftPressed) {
                return;
              }
              // The listener sees pointer-up before Flutter dispatches the
              // recognized tap. Keep the modifier out of touch and keyboard
              // activations, and do not select on a canceled gesture or drag.
              shiftClick = true;
              scheduleMicrotask(() => shiftClick = false);
            }
          : null,
      child: insideCourse ? body : V7CeramicCard(child: body),
    );
  }

  /// 为展开分 P 提供进度、加入今日与直接播放的快捷操作。
  Widget _buildCoursePartActions(
    LearningListEntry entry,
    V7ThemeTokens tokens, {
    required bool tabular,
  }) {
    final today = LearningListService.dayKeyFor(DateTime.now());
    final planned = entry.plannedDayKey == today;
    final busy =
        _openingStableId != null || _updatingStableId != null || _reordering;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 8, 2),
      child: Wrap(
        spacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            '${entry.status.label} · ${formatLearningPosition(entry.position)} / ${formatLearningPosition(entry.duration)}',
            style: v7TabularFiguresStyle(
              Theme.of(
                context,
              ).textTheme.labelSmall?.copyWith(color: tokens.textSecondary),
              enabled: tabular,
            ),
          ),
          V7PillChip(
            key: Key('learning-plan-${entry.stableId}'),
            label: planned ? '✓ 已在今日' : '+ 今日待学',
            selected: planned,
            compact: true,
            onTap: busy
                ? null
                : () => unawaited(_changePlan(entry, planned ? null : today)),
          ),
          TextButton(
            key: Key('continue-learning-${entry.stableId}'),
            onPressed: busy ? null : () => unawaited(_openEntry(entry)),
            child: const Text('看这节'),
          ),
        ],
      ),
    );
  }

  Widget _buildBulkActions() {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final background = Color.alphaBlend(
      Colors.black.withValues(
        alpha: theme.brightness == Brightness.dark ? 0.75 : 0.10,
      ),
      colors.surface,
    );
    final actions = <Widget>[
      TextButton(
        onPressed: () => setState(() {
          _selected.addAll(
            [..._activeEntries, ..._completedEntries].map((e) => e.stableId),
          );
        }),
        child: const Text('选择当前结果'),
      ),
      TextButton(
        onPressed: _selected.isEmpty ? null : _removeSelected,
        child: Text('移除所选（${_selected.length}）'),
      ),
      TextButton(
        key: const Key('move-selected-learning'),
        onPressed: _selected.isEmpty || _folderBusy
            ? null
            : () => _moveToFolder(Set.of(_selected)),
        child: const Text('移动所选'),
      ),
      for (final status in LearningListStatus.values)
        TextButton(
          onPressed: _selected.isEmpty ? null : () => _changeSelected(status),
          child: Text('标为${status.label}'),
        ),
    ];
    return Container(
      key: const Key('learning-bulk-actions'),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(12),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
          final columns = (constraints.maxWidth / (100 * scale)).floor().clamp(
            1,
            3,
          );
          return TextButtonTheme(
            data: TextButtonThemeData(
              style: TextButton.styleFrom(
                foregroundColor: colors.onSurface,
                disabledForegroundColor: colors.onSurface.withValues(
                  alpha: 0.55,
                ),
                minimumSize: const Size(0, 48),
                padding: const EdgeInsets.symmetric(horizontal: 8),
              ),
            ),
            child: Column(
              children: [
                for (var row = 0; row * columns < actions.length; row++)
                  Row(
                    children: [
                      for (var column = 0; column < columns; column++)
                        Expanded(
                          child: Align(
                            alignment: column == 0
                                ? Alignment.centerLeft
                                : column == columns - 1
                                ? Alignment.centerRight
                                : Alignment.center,
                            child: row * columns + column < actions.length
                                ? actions[row * columns + column]
                                : null,
                          ),
                        ),
                    ],
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  /// 创建拖拽排序前的说明，搜索时提示用户清空关键词后再调整完整顺序。
  Widget _buildListHeader({required bool inSidebar}) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          if (_learningListService.readFailed)
            const Text('学习清单读取失败，原数据保留。请重试。'),
          if (!inSidebar) _buildFolderHeader(),
          Wrap(
            spacing: 8,
            children: [
              ChoiceChip(
                label: const Text('全部'),
                selected: _statusFilter == null,
                onSelected: (_) => _updateStatusFilter(null),
              ),
              for (final status in LearningListStatus.values)
                ChoiceChip(
                  label: Text(status.label),
                  selected: _statusFilter == status,
                  onSelected: (_) => _updateStatusFilter(status),
                ),
            ],
          ),
          if (_selecting) _buildBulkActions(),
          Row(
            children: [
              Expanded(
                child: Text(
                  _query.isNotEmpty
                      ? '搜索结果'
                      : _editingPartOrder
                      ? '分 P 顺序'
                      : '',
                  style: Theme.of(
                    context,
                  ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800),
                ),
              ),
              PopupMenuButton<bool>(
                key: const Key('learning-list-sort'),
                tooltip: '学习清单排序：${_newestFirst ? '最近加入优先' : '手动顺序'}',
                enabled: !_sortSaving && !_reordering && !_loading,
                onSelected: _setNewestFirst,
                itemBuilder: (_) => [
                  CheckedPopupMenuItem(
                    value: false,
                    checked: !_newestFirst,
                    child: const Text('手动顺序'),
                  ),
                  CheckedPopupMenuItem(
                    value: true,
                    checked: _newestFirst,
                    child: const Text('最近加入优先'),
                  ),
                  if (!_newestFirst && !_selecting)
                    PopupMenuItem<bool>(
                      key: const Key('learning-list-edit-part-order'),
                      onTap: _togglePartOrder,
                      child: Text(_editingPartOrder ? '返回课程卡片' : '调整分 P 顺序'),
                    ),
                ],
                icon: Icon(_newestFirst ? Icons.schedule : Icons.sort),
              ),
            ],
          ),
          if (_selecting) ...[
            Text(
              _supportsShiftSelection
                  ? '按住 Shift 点击可选中连续任务；长按复选框滑动可勾选或取消。'
                  : '长按复选框并滑过任务可连续勾选或取消。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 4),
          ] else if (!_newestFirst && !_sortSaving) ...[
            Text(
              _canReorder
                  ? _editingPartOrder
                        ? '拖动右侧图标调整分 P 顺序。'
                        : '拖动右侧图标调整课程顺序。'
                  : '筛选时不能拖拽，恢复全部后可调整顺序。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 4),
          ],
          if (_reordering) ...<Widget>[
            const SizedBox(height: 8),
            const LinearProgressIndicator(),
          ],
        ],
      ),
    );
  }

  /// 在课程卡片和保留精确分 P 顺序的拖拽视图之间切换。
  void _togglePartOrder() =>
      setState(() => _editingPartOrder = !_editingPartOrder);

  /// 将课程拖至另一个课程之前或之后，保留其余分 P 的原有相对顺序。
  Future<void> _reorderCourses(
    List<LearningCourseSummary> courses,
    int from,
    int to,
  ) async {
    if (!_canReorder ||
        _reordering ||
        _updatingStableId != null ||
        from == to) {
      return;
    }
    final fromBvid = courses[from].bvid;
    final toBvid = courses[to].bvid;
    final active = _activeEntries;
    final moved = active.where((entry) => entry.bvid == fromBvid);
    final rest = active.where((entry) => entry.bvid != fromBvid).toList();
    final target = to < from
        ? rest.indexWhere((entry) => entry.bvid == toBvid)
        : rest.lastIndexWhere((entry) => entry.bvid == toBvid);
    if (target < 0 || moved.isEmpty) return;
    rest.insertAll(to < from ? target : target + 1, moved);
    await _savePartOrder(rest);
  }

  /// 构建课程摘要及其分 P，单节课程把拖拽手柄保留在原分 P 行。
  Widget _buildCourse(LearningCourseSummary course, {int? reorderIndex}) {
    final entries = course.entries;
    final expanded = !_collapsedCourses.contains(course.bvid);
    final count = course.completedCount;
    final singleHandle =
        reorderIndex != null && expanded && entries.length == 1;
    return CourseGroupCard(
      key: Key('course-card-${course.bvid}'),
      course: course,
      expanded: expanded,
      onToggle: () => setState(() {
        if (expanded) {
          _collapsedCourses.add(course.bvid);
        } else {
          _collapsedCourses.remove(course.bvid);
        }
      }),
      onLongPress: expanded && entries.length == 1 && _canSelectTasks
          ? () => _beginSelection(entries.first)
          : null,
      reorderHandle: reorderIndex != null && !singleHandle
          ? ReorderableDragStartListener(
              index: reorderIndex,
              child: const Padding(
                padding: EdgeInsets.all(12),
                child: Icon(Icons.drag_handle_rounded),
              ),
            )
          : null,
      parts: expanded
          ? [
              for (var i = 0; i < entries.length; i++) ...[
                if (count != 0 &&
                    count != entries.length &&
                    i == entries.length - count)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                    child: Text(
                      '已完成（$count）',
                      style: Theme.of(context).textTheme.labelLarge,
                    ),
                  )
                else if (i != 0)
                  Divider(height: 1, color: V7ThemeTokens.of(context).border),
                Builder(
                  key:
                      entries.length > 1 &&
                          entries[i].status != LearningListStatus.completed
                      ? Key('reorder-learning-list-${entries[i].stableId}')
                      : ValueKey(entries[i].stableId),
                  builder: (context) => _buildEntryCard(
                    context,
                    entries[i],
                    reorderIndex: singleHandle ? reorderIndex : null,
                    insideCourse: true,
                  ),
                ),
              ],
            ]
          : const [],
    );
  }

  /// 先按分 P 筛选和排序，再按 BV 合并，课程顺序取首个可见分 P 的位置。
  List<LearningCourseSummary> _visibleCourses(List<LearningListEntry> visible) {
    final byBvid = {
      for (final course in _learningListService.groupByCourse(visible))
        course.bvid: course,
    };
    final ordered = [
      for (final bvid in visible.map((entry) => entry.bvid).toSet())
        byBvid[bvid]!,
    ];
    if (!_newestFirst) return ordered;
    final dayKey = LearningListService.dayKeyFor(DateTime.now());
    return [
      for (final course in ordered)
        if (course.totalCount == 1)
          course
        else
          LearningCourseSummary(
            entries: List.of(course.entries)
              ..sort(_compareNewestWithCompletion),
            dayKey: dayKey,
          ),
    ];
  }

  /// 创建已完成分区和搜索无结果提示，让完成任务与待学习任务视觉分隔。
  Widget _buildListFooter(
    int activeCount,
    List<LearningListEntry> completedEntries,
  ) {
    if (activeCount == 0 && completedEntries.isEmpty) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(24, 64, 24, 32),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const Icon(Icons.search_off_rounded, size: 52),
              const SizedBox(height: 12),
              Text(_query.isEmpty ? '还没有学习任务' : '没有匹配的学习任务'),
              const SizedBox(height: 6),
              Text(
                _query.isEmpty
                    ? '在搜索、视频详情或合集条目中加入某个分 P 吧。'
                    : '试试视频标题、UP 主、分 P 标题或 P 序号。',
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      );
    }
    if (completedEntries.isEmpty) {
      return const SizedBox(height: 28);
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              const Expanded(child: Divider()),
              Flexible(
                flex: 4,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: Text(
                    '已完成（${completedEntries.length}）',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.labelLarge?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ),
              const Expanded(child: Divider()),
            ],
          ),
          const SizedBox(height: 10),
          for (var i = 0; i < completedEntries.length; i++) ...[
            _buildSelectableEntry(
              completedEntries[i],
              selectionIndex: activeCount + i,
            ),
            const SizedBox(height: 10),
          ],
        ],
      ),
    );
  }

  /// 创建可下拉刷新、可拖拽未完成任务，并把已完成任务固定在末尾的列表主体。
  Widget _buildCoursesBody({required bool inSidebar}) {
    if (_loading && _entries.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    final List<LearningListEntry> activeEntries = _activeEntries;
    final List<LearningListEntry> completedEntries = _completedEntries;
    final visible = [...activeEntries, ...completedEntries];
    final showParts = _selecting || _editingPartOrder;
    final courses = showParts
        ? const <LearningCourseSummary>[]
        : _visibleCourses(visible);
    final activeCourses = courses
        .where((course) => course.completedCount != course.totalCount)
        .toList();
    final completedCourses = courses.where(
      (course) => course.completedCount == course.totalCount,
    );
    return DragSelectionRegion(
      controller: _listController,
      itemCount: visible.length,
      itemOrderKey: visible.map((entry) => entry.stableId).join('\u0000'),
      enabled: _selecting && _canSelectTasks,
      checkedAt: (index) => _selected.contains(visible[index].stableId),
      onDragUpdate: (change) => _selectRange(change, visible),
      builder: (context, dragging) => RefreshIndicator(
        // 下拉刷新函数重新读取本机任务，不会访问网络。
        onRefresh: _reloadEntries,
        child: ReorderableListView.builder(
          scrollController: _listController,
          physics: dragging
              ? const NeverScrollableScrollPhysics()
              : const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.only(bottom: 0),
          buildDefaultDragHandles: false,
          header: _buildListHeader(inSidebar: inSidebar),
          footer: showParts || visible.isEmpty
              ? _buildListFooter(activeEntries.length, completedEntries)
              : Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (completedCourses.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Text(
                            '已完成（${completedCourses.fold(0, (total, course) => total + course.completedCount)}）',
                            style: Theme.of(context).textTheme.labelLarge,
                          ),
                        ),
                      for (final course in completedCourses)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: _buildCourse(course),
                        ),
                    ],
                  ),
                ),
          itemCount: showParts ? activeEntries.length : activeCourses.length,
          itemBuilder: (context, index) {
            final reorderIndex = _canReorder ? index : null;
            final entry = showParts ? activeEntries[index] : null;
            final course = showParts ? null : activeCourses[index];
            final single =
                entry ??
                (course?.totalCount == 1 ? course!.entries.single : null);
            return Padding(
              key: Key(
                single == null
                    ? 'reorder-learning-course-${course!.bvid}'
                    : 'reorder-learning-list-${single.stableId}',
              ),
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: entry == null
                  ? _buildCourse(course!, reorderIndex: reorderIndex)
                  : _buildSelectableEntry(
                      entry,
                      selectionIndex: index,
                      reorderIndex: reorderIndex,
                    ),
            );
          },
          onReorderItem: showParts
              ? _reorderActiveEntries
              : (from, to) => _reorderCourses(activeCourses, from, to),
        ),
      ),
    );
  }

  /// 构建今日队列，播放和写操作沿用页面统一的忙碌状态。
  Widget _buildTodayBody() {
    if (_loading && !_todaySeeded) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_learningListService.readFailed && _entries.isEmpty) {
      return const Center(child: Text('学习清单读取失败，原数据保留。请重试。'));
    }
    return TodayLearningView(
      entries: _todayEntries,
      busy:
          _openingStableId != null ||
          _updatingStableId != null ||
          _folderBusy ||
          _reordering,
      onBrowseCourses: () => _selectView(LearningListViewMode.courses),
      onRefresh: () => _reloadEntries(seedToday: true),
      onStatusChanged: _changeStatus,
      onWatch: _openEntry,
      onFocus: (entry) => unawaited(_openEntry(entry, startFocus: true)),
      onRemove: (entry) => unawaited(_changePlan(entry, null)),
    );
  }

  /// 在移动端显示顶部双分段，并给收藏和缓存保留独立路由。
  Widget _buildCompactNavigation() => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16),
    child: Row(
      children: [
        Expanded(
          child: SegmentedButton<LearningListViewMode>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(
                value: LearningListViewMode.today,
                label: Text(
                  '今日待学',
                  key: Key('learning-view-today'),
                  textAlign: TextAlign.center,
                ),
              ),
              ButtonSegment(
                value: LearningListViewMode.courses,
                label: Text(
                  '全部课程',
                  key: Key('learning-view-courses'),
                  textAlign: TextAlign.center,
                ),
              ),
            ],
            selected: {_viewMode},
            onSelectionChanged: (selection) => _selectView(selection.single),
          ),
        ),
        PopupMenuButton<bool>(
          tooltip: '资料库入口',
          onSelected: _openLibraryPage,
          itemBuilder: (_) => const [
            PopupMenuItem(value: true, child: Text('软件收藏夹')),
            PopupMenuItem(value: false, child: Text('离线缓存')),
          ],
        ),
      ],
    ),
  );

  /// 在宽屏的左栏承载视图导航、学科归档和导航项的水波纹。
  Widget _buildSidebar(V7ThemeTokens tokens) => SizedBox(
    width: 224,
    child: Material(
      color: tokens.railBg,
      child: ListView(
        key: const Key('learning-library-sidebar'),
        primary: false,
        padding: const EdgeInsets.all(12),
        children: [
          for (final (mode, label, icon) in const [
            (LearningListViewMode.today, '今日待学', Icons.today_outlined),
            (LearningListViewMode.courses, '全部课程', Icons.layers_outlined),
          ])
            ListTile(
              key: Key('learning-view-${mode.name}'),
              leading: Icon(icon),
              title: Text(label),
              selected: _viewMode == mode,
              selectedColor: tokens.accentText,
              selectedTileColor: tokens.accentSoft,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
              onTap: () => _selectView(mode),
            ),
          ListTile(
            key: const Key('learning-library-favorites'),
            leading: const Icon(Icons.bookmark_border),
            title: const Text('软件收藏夹'),
            onTap: () => _openLibraryPage(true),
          ),
          ListTile(
            key: const Key('learning-library-offline'),
            leading: const Icon(Icons.download_outlined),
            title: const Text('离线缓存'),
            onTap: () => _openLibraryPage(false),
          ),
          Divider(color: tokens.border),
          _buildFolderHeader(inSidebar: true),
        ],
      ),
    ),
  );

  /// 打开真实的软件收藏夹或离线缓存路由，返回时仍停留原清单视图。
  void _openLibraryPage(bool favorites) {
    unawaited(
      Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => favorites
              ? const AppFavoriteFoldersPage()
              : const OfflineVideosPage(),
        ),
      ),
    );
  }

  /// 按页面实际可用宽度排列双栏或手机布局。
  Widget _buildLayout(V7ThemeTokens tokens) => AdaptivePageFrame(
    maxWidth: 1180,
    child: LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 900;
        final content = _viewMode == LearningListViewMode.today
            ? _buildTodayBody()
            : _buildCoursesBody(inSidebar: wide);
        return SafeArea(
          top: false,
          child: wide
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _buildSidebar(tokens),
                    Expanded(child: content),
                  ],
                )
              : Column(
                  children: [
                    _buildCompactNavigation(),
                    Expanded(child: content),
                  ],
                ),
        );
      },
    ),
  );

  /// 创建清单页顶栏，嵌入主框架时由全局导航处理返回路径。
  @override
  Widget build(BuildContext context) {
    final tokens = V7ThemeTokens.of(context);
    final inCourses = _viewMode == LearningListViewMode.courses;
    final layout = _buildLayout(tokens);
    return Scaffold(
      backgroundColor: tokens.bg,
      appBar: AppBar(
        backgroundColor: tokens.bg,
        automaticallyImplyLeading: !widget.embeddedInShell,
        title: inCourses && _searching
            ? TextField(
                key: const Key('learning-list-search-field'),
                controller: _searchController,
                autofocus: true,
                onChanged: _updateQuery,
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  hintText: '搜索视频、UP 主或分 P',
                  filled: true,
                  fillColor: Theme.of(context).scaffoldBackgroundColor,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                ),
              )
            : Text(_selecting ? '已选 ${_selected.length}' : '学习清单'),
        actions: <Widget>[
          if (inCourses)
            IconButton(
              tooltip: _selecting ? '结束多选' : '多选管理',
              icon: Icon(_selecting ? Icons.close : Icons.checklist),
              onPressed: () => setState(() {
                _selecting = !_selecting;
                _clearSelection();
              }),
            ),
          if (inCourses)
            IconButton(
              key: const Key('search-learning-list'),
              // 搜索按钮函数在标题和本机搜索输入框之间切换，不读取网络数据。
              onPressed: _searching ? _closeSearch : _openSearch,
              icon: Icon(
                _searching ? Icons.close_rounded : Icons.search_rounded,
              ),
              tooltip: _searching ? '关闭搜索' : '搜索学习清单',
            ),
          IconButton(
            key: const Key('reload-learning-list'),
            // 刷新按钮函数重新读取本机数据，不会访问网络。
            onPressed: _loading || _reordering
                ? null
                : () => unawaited(_reloadEntries(seedToday: !inCourses)),
            icon: const Icon(Icons.refresh_rounded),
            tooltip: '刷新学习清单',
          ),
          if (widget.onOpenNavigation != null &&
              MediaQuery.sizeOf(context).width < 900)
            IconButton(
              key: const Key('mobile-library-avatar-btn'),
              tooltip: '打开导航',
              onPressed: widget.onOpenNavigation,
              icon: const Icon(Icons.account_circle_outlined),
            ),
        ],
      ),
      body: _hasVisualPreferencesScope
          ? layout
          : VisualPreferencesScope(
              controller: _localVisualPreferences!,
              child: layout,
            ),
    );
  }
}
