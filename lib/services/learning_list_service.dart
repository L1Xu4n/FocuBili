import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/learning_course_summary.dart';
import '../models/learning_list_entry.dart';
import '../models/learning_subject_folder.dart';
import '../models/video_preview.dart';
import '../models/watch_history_entry.dart';
import 'app_behavior_preferences_service.dart';
import 'settings_transfer_service.dart';
import 'watch_history_service.dart';

/// 定义读取学习清单偏好设置的可替换入口，方便单元测试使用内存存储。
typedef LearningListPreferencesLoader = Future<SharedPreferences> Function();

/// 在当前设备保存以“视频 + 分 P”为单位的学习任务，并与观看记录自动衔接。
class LearningListService {
  /// 创建学习清单服务，默认行为偏好服务与清单共用同一个偏好读取器。
  LearningListService({
    LearningListPreferencesLoader? preferencesLoader,
    WatchHistoryService? watchHistoryService,
    AppBehaviorPreferencesService? behaviorPreferencesService,
    DateTime Function()? clock,
  }) : _preferencesLoader = preferencesLoader ?? SharedPreferences.getInstance,
       _watchHistoryService = watchHistoryService ?? WatchHistoryService(),
       _behaviorPreferencesService =
           behaviorPreferencesService ??
           AppBehaviorPreferencesService(
             preferencesLoader:
                 preferencesLoader ?? SharedPreferences.getInstance,
           ),
       _clock = clock ?? DateTime.now;

  static const String _storageKey = 'focubili_learning_list_v2';
  static const String _newestFirstKey = 'focubili_learning_list_newest_first';
  static const String _legacyStorageKey = 'focubili_learning_list_v1';
  static const String _todaySeededKey = 'learning_list.today_seeded_v2';

  /// 各清单服务实例共享已成功保存的版本号。
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  /// 将时间换成本地自然日键。
  static String dayKeyFor(DateTime date) {
    final local = date.toLocal();
    return '${local.year.toString().padLeft(4, '0')}-'
        '${local.month.toString().padLeft(2, '0')}-'
        '${local.day.toString().padLeft(2, '0')}';
  }

  /// 本机学习清单允许同时保存的未完成任务数。
  static const int maximumEntries = 500;

  /// 统计计入容量的未完成任务，供服务和选择界面共用。
  static int activeEntryCount(Iterable<LearningListEntry> entries) => entries
      .where((entry) => entry.status != LearningListStatus.completed)
      .length;

  final LearningListPreferencesLoader _preferencesLoader;
  final WatchHistoryService _watchHistoryService;
  final AppBehaviorPreferencesService _behaviorPreferencesService;
  final DateTime Function() _clock;

  /// 同一偏好设置实例上的所有清单服务共用写入队列。
  static final Expando<Future<void>> _writeQueues = Expando('learning writes');
  bool readFailed = false;

  Future<T> _serialized<T>(Future<T> Function() action) async {
    final preferences = await _preferencesLoader();
    final previous = _writeQueues[preferences];
    final release = Completer<void>();
    _writeQueues[preferences] = release.future;
    if (previous != null) await previous;
    try {
      return await action();
    } finally {
      release.complete();
      if (identical(_writeQueues[preferences], release.future)) {
        _writeQueues[preferences] = null;
      }
    }
  }

  /// 排序偏好独立于任务数据，不覆盖用户手动排列。
  Future<bool> loadNewestFirst() async =>
      (await _preferencesLoader()).getBool(_newestFirstKey) ?? false;

  /// 保存排序偏好并通知各视图，写入失败时重新载入存储缓存。
  Future<void> saveNewestFirst(bool value) => _serialized(() async {
    final preferences = await _preferencesLoader();
    try {
      if (!await preferences.setBool(_newestFirstKey, value)) {
        throw const LearningListStorageException();
      }
    } catch (_) {
      await AppBehaviorPreferencesService.runSerializedPreferencesReload(
        preferences.reload,
      );
      rethrow;
    }
    revision.value++;
  });

  /// 读取分组与条目，按当前保留策略迁移快照并清理到期任务。
  Future<LearningListState> loadState() async {
    var loaded = false;
    try {
      return await _serialized(() async {
        final (:days, :policyRevision) = await _loadCleanupRetentionDays();
        final canClean = days != null && days > 0;
        final state = await _loadStateStrict(
          migrate: days != null,
          expectedRetentionPolicyRevision: policyRevision,
        );
        loaded = true;
        final cleaned = canClean
            ? await _pruneExpiredCompletedEntries(
                state,
                days,
                expectedRetentionPolicyRevision: policyRevision,
              )
            : state;
        readFailed = false;
        return cleaned;
      });
    } catch (_) {
      readFailed = true;
      if (loaded) rethrow;
      return const LearningListState();
    }
  }

  /// 在启动或更改保留设置后清理已到期任务，失败时允许稍后重试。
  Future<int> cleanupExpiredCompletedEntries() async {
    try {
      return await _serialized(() async {
        final (:days, :policyRevision) = await _loadCleanupRetentionDays();
        if (days == null || days <= 0) return 0;
        final state = await _loadStateStrict(migrate: false);
        final cleaned = await _pruneExpiredCompletedEntries(
          state,
          days,
          expectedRetentionPolicyRevision: policyRevision,
          migrateBeforeWrite: true,
        );
        return state.entries.length - cleaned.entries.length;
      });
    } catch (_) {
      return 0;
    }
  }

  /// 等待共享策略队列空闲，再读取保留天数并核对策略修订号。
  Future<({int? days, int policyRevision})> _loadCleanupRetentionDays() async {
    while (SettingsTransferService.hasActiveTransaction ||
        AppBehaviorPreferencesService.hasActiveRetentionPolicyWrite) {
      await SettingsTransferService.waitForPendingTransactions();
    }
    final policyRevision =
        AppBehaviorPreferencesService.learningRetentionPolicyRevision;
    final days = await _behaviorPreferencesService
        .tryLoadLearningCompletedRetentionDays();
    return (
      days: _canWriteForRetentionPolicy(policyRevision) ? days : null,
      policyRevision: policyRevision,
    );
  }

  /// 自动清理写入要求事务均已结束、缓存可信且策略修订号一致。
  static bool _canWriteForRetentionPolicy(int? expectedRevision) =>
      expectedRevision == null ||
      (!SettingsTransferService.hasActiveTransaction &&
          !AppBehaviorPreferencesService.hasActiveRetentionPolicyWrite &&
          !AppBehaviorPreferencesService.isRetentionCacheDirty &&
          AppBehaviorPreferencesService.learningRetentionPolicyRevision ==
              expectedRevision);

  /// 仅在移除到期记录且策略仍有效时提交新快照。
  Future<LearningListState> _pruneExpiredCompletedEntries(
    LearningListState state,
    int retentionDays, {
    required int expectedRetentionPolicyRevision,
    bool migrateBeforeWrite = false,
  }) async {
    final now = _clock();
    final retention = Duration(days: retentionDays);
    final kept = state.entries.where((entry) {
      final completedAt = entry.effectiveCompletedAt;
      return completedAt == null || now.isBefore(completedAt.add(retention));
    }).toList();
    if (kept.length == state.entries.length) return state;
    if (!_canWriteForRetentionPolicy(expectedRetentionPolicyRevision)) {
      return state;
    }
    if (migrateBeforeWrite) {
      await _loadStateStrict(
        expectedRetentionPolicyRevision: expectedRetentionPolicyRevision,
      );
      if (!_canWriteForRetentionPolicy(expectedRetentionPolicyRevision)) {
        return state;
      }
    }
    final cleaned = LearningListState(entries: kept, folders: state.folders);
    final saved = await _writeState(
      cleaned,
      expectedRetentionPolicyRevision: expectedRetentionPolicyRevision,
    );
    return saved ? cleaned : state;
  }

  /// 为只需要条目的入口读取清单；清理失败时保留原有任务供这些入口使用。
  Future<List<LearningListEntry>> loadEntries() async {
    try {
      return (await loadState()).entries;
    } catch (_) {
      return _serialized(
        loadEntriesAfterFailure,
      ).catchError((Object _) => const <LearningListEntry>[]);
    }
  }

  Future<List<LearningListEntry>> _loadStrict() async =>
      (await _loadStateStrict()).entries;

  /// 读取有效快照，在允许迁移且清理策略仍有效时保存新格式。
  Future<LearningListState> _loadStateStrict({
    bool migrate = true,
    int? expectedRetentionPolicyRevision,
  }) async {
    final preferences = await _preferencesLoader();
    final current = preferences.getString(_storageKey);
    final legacy = current == null
        ? preferences.getString(_legacyStorageKey)
        : null;
    final state = _decodeState(current ?? legacy);
    final raw = current ?? legacy;
    final needsMigration =
        legacy != null || (raw != null && jsonDecode(raw) is List);
    final entries = legacy != null
        ? _rebuildLegacySortOrders(state.entries)
        : state.entries;
    final loaded = LearningListState(entries: entries, folders: state.folders);
    if (migrate &&
        needsMigration &&
        _canWriteForRetentionPolicy(expectedRetentionPolicyRevision)) {
      final originalKey = legacy != null ? _legacyStorageKey : _storageKey;
      final migrationBackup = '${originalKey}_migration_backup';
      if (preferences.getString(migrationBackup) == null &&
          !await preferences.setString(migrationBackup, raw!)) {
        throw const LearningListStorageException();
      }
      if (!_canWriteForRetentionPolicy(expectedRetentionPolicyRevision)) {
        return loaded;
      }
      if (!await preferences.setString('${originalKey}_backup', raw!)) {
        throw const LearningListStorageException();
      }
      final saved = await _writeState(
        loaded,
        preferences: preferences,
        expectedRetentionPolicyRevision: expectedRetentionPolicyRevision,
      );
      if (saved && legacy != null) await preferences.remove(_legacyStorageKey);
    }
    return loaded;
  }

  static const int maximumFolders = 30;

  /// 新建一级分组，拒绝空名称、重复名称和超出容量的分组。
  Future<LearningListState> createFolder(
    String name, {
    String iconId = LearningSubjectFolder.defaultIconId,
    String colorId = LearningSubjectFolder.defaultColorId,
  }) => _serialized(() async {
    final state = await _loadStateStrict();
    final normalized = _validateFolderName(name, state.folders);
    if (state.folders.length >= maximumFolders) {
      throw ArgumentError('最多创建 $maximumFolders 个学科分组');
    }
    final ids = state.folders.map((folder) => folder.id).toSet();
    var id = DateTime.now().microsecondsSinceEpoch.toString();
    while (ids.contains(id)) {
      id = '${id}_';
    }
    final updated = LearningListState(
      entries: state.entries,
      folders: [
        ...state.folders,
        LearningSubjectFolder(
          id: id,
          name: normalized,
          iconId: iconId,
          colorId: colorId,
        ),
      ],
    );
    await _writeState(updated);
    return updated;
  });

  /// 重命名仅修改分组显示名称，条目的 BV/CID、状态、进度和顺序不变。
  Future<LearningListState> renameFolder(
    String id,
    String name, {
    String? iconId,
    String? colorId,
  }) => _serialized(() async {
    final state = await _loadStateStrict();
    if (!state.folders.any((folder) => folder.id == id)) {
      throw ArgumentError('学科分组已不存在，请刷新后重试');
    }
    final normalized = _validateFolderName(
      name,
      state.folders,
      excludingId: id,
    );
    final updated = LearningListState(
      entries: state.entries,
      folders: [
        for (final folder in state.folders)
          folder.id == id
              ? folder.rename(normalized, iconId: iconId, colorId: colorId)
              : folder,
      ],
    );
    await _writeState(updated);
    return updated;
  });

  /// 删除分组与条目退回未分组使用同一写入；学习记录不受影响。
  Future<LearningListState> deleteFolder(String id) => _serialized(() async {
    final state = await _loadStateStrict();
    final updated = LearningListState(
      folders: state.folders.where((folder) => folder.id != id).toList(),
      entries: [
        for (final entry in state.entries)
          entry.folderId == id ? entry.copyWith(clearFolder: true) : entry,
      ],
    );
    await _writeState(updated);
    return updated;
  });

  /// 单项与多选共用移动操作；移动不重建任务，也不覆盖播放器刚写入的进度。
  Future<LearningListState> moveEntries(Set<String> ids, String? folderId) =>
      _serialized(() async {
        final state = await _loadStateStrict();
        if (folderId != null &&
            !state.folders.any((folder) => folder.id == folderId)) {
          throw ArgumentError('学科分组已不存在，请刷新后重试');
        }
        final updated = LearningListState(
          folders: state.folders,
          entries: [
            for (final entry in state.entries)
              ids.contains(entry.stableId)
                  ? entry.copyWith(
                      folderId: folderId,
                      clearFolder: folderId == null,
                    )
                  : entry,
          ],
        );
        await _writeState(updated);
        return updated;
      });

  String _validateFolderName(
    String value,
    List<LearningSubjectFolder> folders, {
    String? excludingId,
  }) {
    final name = value.trim();
    if (name.isEmpty ||
        name.runes.length > LearningSubjectFolder.maximumNameCharacters) {
      throw ArgumentError('分组名称需为 1 到 30 个字');
    }
    if (folders.any(
      (folder) =>
          folder.id != excludingId &&
          folder.name.toLowerCase() == name.toLowerCase(),
    )) {
      throw ArgumentError('已存在同名学科分组');
    }
    return name;
  }

  /// 读取首页应突出的一条未完成任务，严格遵循用户当前的手动学习顺序。
  Future<LearningListEntry?> loadCurrentTask() async {
    return currentTask(await loadEntries());
  }

  /// 从已经读取的任务中挑选第一条未完成任务，避免首页重复读取本机存储。
  LearningListEntry? currentTask(List<LearningListEntry> entries) {
    for (final LearningListEntry entry in entries) {
      if (entry.status != LearningListStatus.completed) {
        return entry;
      }
    }
    return null;
  }

  /// 安排或移出指定分 P，保留课程、进度和分组。
  Future<LearningListState> setPlannedForDay(String stableId, String? dayKey) =>
      _serialized(() async {
        if (dayKey != null && !LearningListEntry.isValidPlannedDayKey(dayKey)) {
          throw ArgumentError.value(dayKey, 'dayKey', '需要有效的 YYYY-MM-DD');
        }
        return _setPlannedForDay(await _loadStateStrict(), stableId, dayKey);
      });

  /// 显式设置一条分 P 的学习状态，重复调用或条目已被移除时不写入。
  Future<LearningListState> setEntryStatus(
    String stableId,
    LearningListStatus status,
  ) => _serialized(() async {
    final state = await _loadStateStrict();
    return _updateEntry(state, stableId, (entry) {
      if (entry.status == status) return entry;
      if (entry.status == LearningListStatus.completed &&
          status != LearningListStatus.completed &&
          activeEntryCount(state.entries) >= maximumEntries) {
        throw const LearningListCapacityException();
      }
      return _withStatus(entry, status, _clock());
    });
  });

  /// 首次尝试只安排当前续学任务，此后尊重用户清空今日队列的决定。
  Future<LearningListState> ensureInitialTodaySeed({DateTime? now}) =>
      _serialized(() async {
        final prefs = await _preferencesLoader();
        final state = await _loadStateStrict();
        if (prefs.get(_todaySeededKey) == true) return state;
        final today = dayKeyFor(now ?? DateTime.now());
        final task = currentTask(state.entries);
        final updated =
            task != null && !state.entries.any((e) => e.plannedDayKey == today)
            ? await _setPlannedForDay(state, task.stableId, today)
            : state;
        try {
          if (!await prefs.setBool(_todaySeededKey, true)) {
            throw const LearningListStorageException();
          }
        } catch (_) {
          await AppBehaviorPreferencesService.runSerializedPreferencesReload(
            prefs.reload,
          );
          rethrow;
        }
        return updated;
      });

  /// 按本地自然日筛选并沿用清单排序，包括当天已完成的分 P。
  List<LearningListEntry> projectTodayEntries(
    List<LearningListEntry> entries, {
    DateTime? now,
  }) {
    final today = dayKeyFor(now ?? DateTime.now());
    final projected = entries.where((e) => e.plannedDayKey == today).toList();
    _sortEntries(projected);
    return List.unmodifiable(projected);
  }

  /// 按 BV 聚合传入分 P；调用方可以先按学科筛选。
  List<LearningCourseSummary> groupByCourse(
    List<LearningListEntry> entries, {
    DateTime? now,
  }) {
    final sorted = List<LearningListEntry>.of(entries);
    _sortEntries(sorted);
    final groups = <String, List<LearningListEntry>>{};
    for (final entry in sorted) {
      (groups[entry.bvid] ??= []).add(entry);
    }
    final today = dayKeyFor(now ?? DateTime.now());
    return List.unmodifiable([
      for (final group in groups.values)
        LearningCourseSummary(entries: group, dayKey: today),
    ]);
  }

  /// 在同一个写入队列内修改日期，跳过相同日期。
  Future<LearningListState> _setPlannedForDay(
    LearningListState state,
    String stableId,
    String? dayKey,
  ) => _updateEntry(state, stableId, (entry) {
    return entry.plannedDayKey == dayKey
        ? entry
        : entry.copyWith(
            plannedDayKey: dayKey,
            clearPlannedDayKey: dayKey == null,
          );
  });

  /// 只保存确实变更的一条任务，并重新应用现有排序。
  Future<LearningListState> _updateEntry(
    LearningListState state,
    String stableId,
    LearningListEntry Function(LearningListEntry) update,
  ) async {
    final index = state.entries.indexWhere(
      (entry) => entry.stableId == stableId,
    );
    if (index < 0) return state;
    final previous = state.entries[index];
    final entry = update(previous);
    if (identical(entry, previous)) return state;
    final entries = List<LearningListEntry>.of(state.entries)..[index] = entry;
    _sortEntries(entries);
    final updated = LearningListState(
      entries: List.unmodifiable(entries),
      folders: state.folders,
    );
    await _writeState(updated);
    return updated;
  }

  /// 在已读取列表中查找指定视频与 CID 的独立学习任务。
  LearningListEntry? findEntryForPart(
    List<LearningListEntry> entries,
    String bvid,
    int partCid,
  ) {
    for (final LearningListEntry entry in entries) {
      if (entry.matchesPart(bvid, partCid)) {
        return entry;
      }
    }
    return null;
  }

  /// 按保存的手动顺序返回当前任务之后的下一条未完成任务，不循环播放。
  LearningListEntry? nextIncompleteAfter(
    List<LearningListEntry> entries,
    LearningListEntry current,
  ) {
    final List<LearningListEntry> manualOrder = List<LearningListEntry>.of(
      entries,
    )..sort(_compareManualOrder);
    final int currentIndex = manualOrder.indexWhere(
      (LearningListEntry entry) => entry.stableId == current.stableId,
    );
    if (currentIndex < 0) {
      return null;
    }
    for (int index = currentIndex + 1; index < manualOrder.length; index += 1) {
      final LearningListEntry candidate = manualOrder[index];
      if (candidate.status != LearningListStatus.completed) {
        return candidate;
      }
    }
    return null;
  }

  /// 加入一个指定分 P，并自动继承该视频最近观看记录的分 P 和时间点。
  Future<List<LearningListEntry>> addVideo(
    VideoPreview video, {
    VideoPart? part,
    Duration? position,
    LearningListStatus? status,
  }) async {
    final history = part == null ? await _findWatchHistory(video.bvid) : null;
    final resolved =
        part ?? _findPart(video, pageNumber: history?.lastPartPageNumber);
    final result = await addBatch([
      LearningPartSelection(
        video,
        resolved,
        position: position ?? history?.lastPosition ?? Duration.zero,
        status: status,
      ),
    ]);
    if (!result.persisted) throw const LearningListStorageException();
    if (result.capacityExceeded) throw const LearningListCapacityException();
    if (result.failedItems.isNotEmpty) throw ArgumentError('分 P 已失效');
    return result.entries;
  }

  Future<LearningBatchResult> addParts(
    VideoPreview video,
    List<VideoPart> parts,
  ) => addBatch([for (final part in parts) LearningPartSelection(video, part)]);

  /// Validate all changes and capacity before committing one updated list.
  /// [removeIds] contains exact saved tasks, not video IDs. Duplicates never
  /// replace progress, status or order, even when also requested for removal.
  Future<LearningBatchResult> addBatch(
    List<LearningPartSelection> selections, {
    String? folderId,
    Set<String> removeIds = const {},
  }) => _serialized(() async {
    List<LearningListEntry> entries;
    try {
      final state = await _loadStateStrict();
      if (folderId != null &&
          !state.folders.any((folder) => folder.id == folderId)) {
        return const LearningBatchResult(persisted: false);
      }
      entries = List.of(state.entries);
    } catch (_) {
      return const LearningBatchResult(persisted: false);
    }
    final existing = entries.map((e) => e.stableId).toSet();
    final removed = existing.intersection(removeIds);
    final added = <String>[];
    final duplicates = <String>[];
    final failed = <String>[];
    final now = _clock();
    var order = _nextSortOrder(entries);
    final pending = <LearningListEntry>[];
    for (final selection in selections) {
      final video = selection.video;
      final part = selection.part;
      final status =
          selection.status ??
          (selection.position > Duration.zero
              ? LearningListStatus.learning
              : LearningListStatus.notStarted);
      final entry = LearningListEntry(
        bvid: video.bvid.trim(),
        title: video.title,
        ownerName: video.ownerName,
        thumbnailUrl: video.thumbnailUrl,
        partCid: part.cid,
        partPageNumber: part.pageNumber,
        partTitle: part.title,
        position: _clampPosition(selection.position, part.duration),
        duration: part.duration,
        status: status,
        addedAt: now,
        updatedAt: now,
        completedAt: status == LearningListStatus.completed ? now : null,
        sortOrder: order,
        folderId: folderId,
      );
      if (LearningListEntry.tryParse(entry.toJson()) == null ||
          !video.parts.any((p) => p.cid == part.cid)) {
        failed.add('${video.bvid}:${part.cid}');
      } else if (!existing.add(entry.stableId)) {
        duplicates.add(entry.stableId);
        removed.remove(entry.stableId);
      } else {
        pending.add(entry);
        added.add(entry.stableId);
        order++;
      }
    }
    // A rejected confirmation must not save a subset behind the form.
    final remainingActive = activeEntryCount(
      entries.where((entry) => !removed.contains(entry.stableId)),
    );
    final pendingActive = activeEntryCount(pending);
    final capacityExceeded = remainingActive + pendingActive > maximumEntries;
    if (failed.isNotEmpty || capacityExceeded) {
      return LearningBatchResult(
        entries: entries,
        existingIds: duplicates,
        failedItems: failed,
        capacityExceeded: capacityExceeded,
        persisted: true,
      );
    }
    try {
      if (pending.isNotEmpty || removed.isNotEmpty) {
        entries = await _saveEntries([
          for (final entry in entries)
            if (!removed.contains(entry.stableId)) entry,
          ...pending,
        ]);
      }
      return LearningBatchResult(
        entries: entries,
        addedIds: added,
        removedIds: removed.toList(),
        existingIds: duplicates,
        failedItems: failed,
        persisted: true,
      );
    } catch (_) {
      return LearningBatchResult(
        entries: await loadEntriesAfterFailure(),
        existingIds: duplicates,
        failedItems: failed,
        persisted: false,
      );
    }
  }).catchError((Object _) => const LearningBatchResult(persisted: false));

  Future<List<LearningListEntry>> loadEntriesAfterFailure() async {
    try {
      return await _loadStrict();
    } catch (_) {
      return const [];
    }
  }

  /// 在一次写入内更新所选任务的状态和完成时间。
  Future<List<LearningListEntry>> updateStatuses(
    Set<String> ids,
    LearningListStatus status,
  ) => _serialized(() async {
    final entries = await _loadStrict();
    final now = _clock();
    return _saveEntries([
      for (final entry in entries)
        ids.contains(entry.stableId) ? _withStatus(entry, status, now) : entry,
    ]);
  });

  Future<List<LearningListEntry>> removeBatch(Set<String> ids) =>
      _serialized(() async {
        final entries = await _loadStrict();
        return _saveEntries(
          entries.where((e) => !ids.contains(e.stableId)).toList(),
        );
      });

  /// 更新指定分 P 的进度；未加入的其他分 P 不会被播放器悄悄创建或覆盖。
  Future<List<LearningListEntry>> updateProgress(
    String bvid, {
    required VideoPart part,
    required Duration position,
    LearningListStatus? status,
  }) => _serialized(() async {
    final String normalizedBvid = bvid.trim();
    if (normalizedBvid.isEmpty || part.cid <= 0 || part.pageNumber <= 0) {
      return _loadStrict();
    }
    final List<LearningListEntry> entries = List<LearningListEntry>.of(
      await _loadStrict(),
    );
    final int index = entries.indexWhere(
      (LearningListEntry entry) => entry.matchesPart(normalizedBvid, part.cid),
    );
    if (index < 0) {
      return List<LearningListEntry>.unmodifiable(entries);
    }
    final entry = entries[index];
    // 播放器的旧快照不能把已完成的任务改回学习中。
    final nextStatus =
        status == LearningListStatus.learning &&
            entry.status == LearningListStatus.completed
        ? entry.status
        : status ?? entry.status;
    entries[index] = _withStatus(entry, nextStatus, _clock()).copyWith(
      partPageNumber: part.pageNumber,
      partTitle: part.title.trim(),
      position: _clampPosition(position, part.duration),
      duration: part.duration,
    );
    return _saveEntries(entries);
  });

  /// 修改一个视频或指定分 P 的状态；省略 CID 时保留旧版“同 BV 全部修改”行为。
  Future<List<LearningListEntry>> updateStatus(
    String bvid,
    LearningListStatus status, {
    int? partCid,
  }) => _serialized(() async {
    final String normalizedBvid = bvid.trim();
    if (normalizedBvid.isEmpty) {
      return _loadStrict();
    }
    final List<LearningListEntry> entries = List<LearningListEntry>.of(
      await _loadStrict(),
    );
    bool changed = false;
    final DateTime now = _clock();
    for (int index = 0; index < entries.length; index += 1) {
      final LearningListEntry entry = entries[index];
      if (entry.bvid != normalizedBvid ||
          (partCid != null && entry.partCid != partCid)) {
        continue;
      }
      entries[index] = _withStatus(entry, status, now);
      changed = true;
    }
    return changed
        ? _saveEntries(entries)
        : List<LearningListEntry>.unmodifiable(entries);
  });

  /// 记录首次完成时间，重复保存完成态沿用原时间，重开任务时清除它。
  LearningListEntry _withStatus(
    LearningListEntry entry,
    LearningListStatus status,
    DateTime now,
  ) => entry.copyWith(
    status: status,
    updatedAt: now,
    completedAt: status == LearningListStatus.completed
        ? entry.effectiveCompletedAt ?? now
        : null,
    clearCompletedAt: status != LearningListStatus.completed,
  );

  /// 按拖拽得到的稳定标识重新排列未完成任务，已完成任务始终保持在末尾分区。
  Future<List<LearningListEntry>> reorderIncomplete(
    List<String> orderedStableIds, {
    String? folderId,
    bool withinFolder = false,
  }) => _serialized(() async {
    final List<LearningListEntry> entries = List<LearningListEntry>.of(
      await _loadStrict(),
    );
    final List<LearningListEntry> activeEntries = entries
        .where(
          (LearningListEntry entry) =>
              entry.status != LearningListStatus.completed &&
              (!withinFolder || entry.folderId == folderId),
        )
        .toList(growable: false);
    final Map<String, LearningListEntry> activeById =
        <String, LearningListEntry>{
          for (final LearningListEntry entry in activeEntries)
            entry.stableId: entry,
        };
    final Set<String> usedIds = <String>{};
    final List<LearningListEntry> reordered = <LearningListEntry>[];
    for (final String stableId in orderedStableIds) {
      final LearningListEntry? entry = activeById[stableId];
      if (entry != null && usedIds.add(stableId)) {
        reordered.add(entry);
      }
    }
    for (final LearningListEntry entry in activeEntries) {
      if (usedIds.add(entry.stableId)) {
        reordered.add(entry);
      }
    }
    final DateTime now = DateTime.now();
    int folderIndex = 0;
    final fullOrder = withinFolder
        ? [
            for (final entry in entries)
              if (entry.status != LearningListStatus.completed)
                entry.folderId == folderId ? reordered[folderIndex++] : entry,
          ]
        : reordered;
    final List<LearningListEntry> ranked = <LearningListEntry>[
      for (int index = 0; index < fullOrder.length; index += 1)
        fullOrder[index].copyWith(
          // 全局位置槽重新编号，旧数据排序号重复时组内拖动也能生效。
          sortOrder: index,
          updatedAt: !withinFolder || fullOrder[index].folderId == folderId
              ? now
              : fullOrder[index].updatedAt,
        ),
      ...entries.where(
        (LearningListEntry entry) =>
            entry.status == LearningListStatus.completed,
      ),
    ];
    return _saveEntries(ranked);
  });

  /// 移除指定 BV 的全部任务，或在传入 CID 时只移除当前视频分 P。
  Future<List<LearningListEntry>> remove(String bvid, {int? partCid}) =>
      _serialized(() async {
        final String normalizedBvid = bvid.trim();
        if (normalizedBvid.isEmpty) {
          return _loadStrict();
        }
        final List<LearningListEntry> entries = await _loadStrict();
        final List<LearningListEntry> updated = entries
            .where(
              (LearningListEntry entry) =>
                  entry.bvid != normalizedBvid ||
                  (partCid != null && entry.partCid != partCid),
            )
            .toList(growable: false);
        if (updated.length == entries.length) {
          return List<LearningListEntry>.unmodifiable(entries);
        }
        return _saveEntries(updated);
      });

  /// 清空设备中的全部学习任务；观看记录和笔记不会受到影响。
  Future<List<LearningListEntry>> clear() => _serialized(() async {
    await _loadStrict();
    return _saveEntries([]);
  });

  /// 从观看记录中查找同一 BV 的最近进度，读取失败时安全回退为空。
  Future<WatchHistoryEntry?> _findWatchHistory(String bvid) async {
    try {
      final List<WatchHistoryEntry> history = await _watchHistoryService
          .loadHistory();
      for (final WatchHistoryEntry entry in history) {
        if (entry.bvid == bvid) {
          return entry;
        }
      }
    } catch (_) {
      // 观看记录不可用时仍可正常从视频默认分 P 创建学习任务。
    }
    return null;
  }

  /// 按页码在最新视频详情中找回保存分 P，旧数据失效时回退默认分 P。
  VideoPart _findPart(VideoPreview video, {int? cid, int? pageNumber}) {
    if (cid != null && cid > 0) {
      for (final VideoPart part in video.parts) {
        if (part.cid == cid) {
          return part;
        }
      }
    }
    if (pageNumber != null && pageNumber > 0) {
      for (final VideoPart part in video.parts) {
        if (part.pageNumber == pageNumber) {
          return part;
        }
      }
    }
    return video.initialPart;
  }

  /// 把进度限制在当前分 P 时长内；接口缺失时只限制为一天以内的安全值。
  Duration _clampPosition(Duration position, Duration duration) {
    final int maximum = duration > Duration.zero
        ? duration.inMilliseconds
        : 24 * 60 * 60 * 1000;
    return Duration(
      milliseconds: position.inMilliseconds.clamp(0, maximum).toInt(),
    );
  }

  /// 为新任务分配现有手动顺序之后的编号，保证它默认出现在未完成列表底部。
  int _nextSortOrder(List<LearningListEntry> entries) {
    int maximumOrder = -1;
    for (final LearningListEntry entry in entries) {
      if (entry.sortOrder > maximumOrder) {
        maximumOrder = entry.sortOrder;
      }
    }
    return maximumOrder + 1;
  }

  /// 写入任务前校验并排序，超出容量时拒绝整次写入，再返回不可变列表。
  Future<List<LearningListEntry>> _saveEntries(
    List<LearningListEntry> entries,
  ) async {
    final List<LearningListEntry> normalized = <LearningListEntry>[];
    final Set<String> seenStableIds = <String>{};
    for (final LearningListEntry entry in entries) {
      final LearningListEntry? safeEntry = LearningListEntry.tryParse(
        entry.toJson(),
      );
      if (safeEntry != null && seenStableIds.add(safeEntry.stableId)) {
        normalized.add(safeEntry);
      }
    }
    _sortEntries(normalized);
    if (activeEntryCount(normalized) > maximumEntries) {
      throw const LearningListCapacityException();
    }
    final List<LearningListEntry> limited = normalized;
    await _writeEntries(limited);
    return List<LearningListEntry>.unmodifiable(limited);
  }

  /// 为 v1 数据生成连续排序编号，保留旧任务的显示顺序并迁移到 v2 存储键。
  List<LearningListEntry> _rebuildLegacySortOrders(
    List<LearningListEntry> entries,
  ) {
    final List<LearningListEntry> migrated = <LearningListEntry>[];
    for (int index = 0; index < entries.length; index += 1) {
      migrated.add(entries[index].copyWith(sortOrder: index));
    }
    _sortEntries(migrated);
    return migrated;
  }

  /// 按未完成分区、用户手动顺序和稳定兜底字段排序，确保页面与继续学习使用同一顺序。
  void _sortEntries(List<LearningListEntry> entries) {
    entries.sort((LearningListEntry left, LearningListEntry right) {
      final int leftGroup = left.status == LearningListStatus.completed ? 1 : 0;
      final int rightGroup = right.status == LearningListStatus.completed
          ? 1
          : 0;
      final int groupComparison = leftGroup.compareTo(rightGroup);
      return groupComparison != 0
          ? groupComparison
          : _compareManualOrder(left, right);
    });
  }

  /// 比较两个任务的手动学习顺序；排序号相同时使用加入时间和稳定标识避免列表跳动。
  int _compareManualOrder(LearningListEntry left, LearningListEntry right) {
    final int orderComparison = left.sortOrder.compareTo(right.sortOrder);
    if (orderComparison != 0) {
      return orderComparison;
    }
    final int addedComparison = left.addedAt.compareTo(right.addedAt);
    return addedComparison != 0
        ? addedComparison
        : left.stableId.compareTo(right.stableId);
  }

  /// 所有修改均保留同一快照内的分组，避免播放器更新进度时丢失分组。
  Future<void> _writeEntries(List<LearningListEntry> entries) async {
    final target = await _preferencesLoader();
    await _writeState(
      LearningListState(
        entries: entries,
        folders: _decodeState(target.getString(_storageKey)).folders,
      ),
      preferences: target,
    );
  }

  /// 备份并验证清单快照，清理策略失效时返回 false 并保留原快照。
  Future<bool> _writeState(
    LearningListState state, {
    SharedPreferences? preferences,
    int? expectedRetentionPolicyRevision,
  }) async {
    final target = preferences ?? await _preferencesLoader();
    if (!_canWriteForRetentionPolicy(expectedRetentionPolicyRevision)) {
      return false;
    }
    final previous = target.getString(_storageKey);
    if (previous != null &&
        !await target.setString('${_storageKey}_backup', previous)) {
      throw const LearningListStorageException();
    }
    final encoded = jsonEncode({
      'schemaVersion': 3,
      'entries': state.entries.map((entry) => entry.toJson()).toList(),
      'folders': state.folders.map((folder) => folder.toJson()).toList(),
    });
    try {
      // 备份期间策略可能已变更，提交前需再次核对。
      if (!_canWriteForRetentionPolicy(expectedRetentionPolicyRevision)) {
        return false;
      }
      if (!await target.setString(_storageKey, encoded)) {
        throw const LearningListStorageException();
      }
      await AppBehaviorPreferencesService.runSerializedPreferencesReload(
        target.reload,
      );
      if (target.getString(_storageKey) != encoded) {
        throw const LearningListStorageException();
      }
    } catch (_) {
      await AppBehaviorPreferencesService.runSerializedPreferencesReload(
        target.reload,
      );
      throw const LearningListStorageException();
    }
    revision.value++;
    return true;
  }

  LearningListState _decodeState(String? raw) {
    if (raw == null) return const LearningListState();
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return LearningListState(entries: _decodeEntries(raw));
      }
      if (decoded is! Map ||
          decoded['schemaVersion'] != 3 ||
          decoded['entries'] is! List ||
          decoded['folders'] is! List) {
        throw const LearningListStorageException();
      }
      final folders = <LearningSubjectFolder>[];
      final ids = <String>{};
      for (final item in decoded['folders'] as List) {
        if (item is! Map) continue;
        final folder = LearningSubjectFolder.tryParse(
          Map<String, dynamic>.from(item),
        );
        if (folder != null && ids.add(folder.id)) folders.add(folder);
      }
      if ((decoded['folders'] as List).isNotEmpty && folders.isEmpty) {
        throw const LearningListStorageException();
      }
      final entries = _decodeEntries(jsonEncode(decoded['entries']));
      return LearningListState(
        folders: folders,
        entries: [
          for (final entry in entries)
            entry.folderId != null && !ids.contains(entry.folderId)
                ? entry.copyWith(clearFolder: true)
                : entry,
        ],
      );
    } catch (_) {
      throw const LearningListStorageException();
    }
  }

  /// 解析本机 JSON 并按“BV + CID”去重，读取时保留所有已有合法任务。
  List<LearningListEntry> _decodeEntries(String? rawJson) {
    if (rawJson == null || rawJson.trim().isEmpty) {
      return <LearningListEntry>[];
    }
    try {
      final Object? decoded = jsonDecode(rawJson);
      if (decoded is! List<Object?>) throw const LearningListStorageException();
      final Set<String> seenStableIds = <String>{};
      final List<LearningListEntry> entries = <LearningListEntry>[];
      for (final Object? item in decoded) {
        if (item is! Map) {
          continue;
        }
        final LearningListEntry? entry = LearningListEntry.tryParse(
          Map<String, dynamic>.from(item),
        );
        if (entry != null && seenStableIds.add(entry.stableId)) {
          entries.add(entry);
        }
      }
      if (decoded.isNotEmpty && entries.isEmpty) {
        throw const LearningListStorageException();
      }
      _sortEntries(entries);
      return entries;
    } catch (_) {
      throw const LearningListStorageException();
    }
  }
}

class LearningPartSelection {
  const LearningPartSelection(
    this.video,
    this.part, {
    this.position = Duration.zero,
    this.status,
  });
  final VideoPreview video;
  final VideoPart part;
  final Duration position;
  final LearningListStatus? status;
}

class LearningBatchResult {
  const LearningBatchResult({
    this.entries = const [],
    this.addedIds = const [],
    this.removedIds = const [],
    this.existingIds = const [],
    this.failedItems = const [],
    this.capacityExceeded = false,
    required this.persisted,
  });
  final List<LearningListEntry> entries;
  final List<String> addedIds;
  final List<String> removedIds;
  final List<String> existingIds;
  final List<String> failedItems;
  final bool capacityExceeded;
  final bool persisted;
}

class LearningListStorageException implements Exception {
  const LearningListStorageException();
  @override
  String toString() => '学习清单未保存，请检查设备存储后重试';
}

class LearningListCapacityException implements Exception {
  /// 创建容量超限错误，供清单页直接显示。
  const LearningListCapacityException();

  final String message =
      '学习清单最多保存${LearningListService.maximumEntries}条未完成任务，请先完成或移除部分任务';

  /// 返回可直接展示的容量提示。
  @override
  String toString() => message;
}

/// 同一版本化存储值内的一致分组与任务快照。
class LearningListState {
  const LearningListState({this.entries = const [], this.folders = const []});
  final List<LearningListEntry> entries;
  final List<LearningSubjectFolder> folders;
}
