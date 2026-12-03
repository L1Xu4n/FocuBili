import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:shared_preferences_platform_interface/types.dart';

import 'package:focubili/models/learning_list_entry.dart';
import 'package:focubili/models/video_preview.dart';
import 'package:focubili/models/watch_history_entry.dart';
import 'package:focubili/services/app_behavior_preferences_service.dart';
import 'package:focubili/services/learning_list_service.dart';
import 'package:focubili/services/settings_runtime_adapter.dart';
import 'package:focubili/services/settings_transfer_service.dart';
import 'package:focubili/services/watch_history_service.dart';

/// 创建包含两个分P的测试视频，用来验证进度继承和播放器写回。
VideoPreview _video() {
  return const VideoPreview(
    bvid: 'BV1Learning1',
    cid: 1001,
    title: '学习清单测试视频',
    ownerName: '测试 UP 主',
    thumbnailUrl: 'https://example.com/cover.jpg',
    parts: <VideoPart>[
      VideoPart(
        pageNumber: 1,
        cid: 1001,
        title: '第一节',
        duration: Duration(minutes: 3),
      ),
      VideoPart(
        pageNumber: 2,
        cid: 1002,
        title: '第二节',
        duration: Duration(minutes: 5),
      ),
    ],
  );
}

/// 创建使用同一内存偏好设置的学习清单服务，方便检查真实序列化结果。
LearningListService _service(SharedPreferences preferences) {
  final WatchHistoryService history = WatchHistoryService(
    preferencesLoader: () async => preferences,
  );
  return LearningListService(
    preferencesLoader: () async => preferences,
    watchHistoryService: history,
  );
}

/// 在当前 widget 测试的 Zone 中写入清单并保存保留策略，再核对读回结果。
Future<void> _writeLearningListAndRetentionPolicy() async {
  final learning = LearningListService();
  final behavior = AppBehaviorPreferencesService();
  final video = _video();
  await learning.addVideo(video, part: video.initialPart);
  await behavior.saveLearningCompletedRetentionDays(7);

  expect((await learning.loadEntries()).single.bvid, video.bvid);
  expect(await behavior.loadLearningCompletedRetentionDays(), 7);
}

/// 将导入停在普通偏好已写入、运行时设置尚未完成的阶段。
class _FailingRuntimeSettings implements SettingsRuntimeAdapter {
  final writing = Completer<void>();
  final failWrite = Completer<void>();

  /// 提供运行时开关的原值供事务回滚。
  @override
  Future<Map<String, Object>> readSettings() async => {
    DeviceSettingsRuntimeAdapter.enabledKey: true,
  };

  /// 阻塞并拒绝导入的新值，允许随后恢复旧值。
  @override
  Future<void> writeSettings(Map<String, Object?> values) async {
    if (values[DeviceSettingsRuntimeAdapter.enabledKey] == false) {
      writing.complete();
      await failWrite.future;
      throw StateError('测试运行时写入失败');
    }
  }
}

/// 将清理暂停在覆盖清单之前的备份写入阶段。
class _PausedCleanupBackupStore extends InMemorySharedPreferencesStore {
  /// 使用空的内存存储，等待测试创建初始清单。
  _PausedCleanupBackupStore() : super.withData({});

  final backupStarted = Completer<void>();
  final continueBackup = Completer<void>();

  /// 只暂停清单备份，期间仍可正常写入保留设置。
  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    if (key == 'flutter.focubili_learning_list_v2_backup' &&
        !backupStarted.isCompleted) {
      backupStarted.complete();
      await continueBackup.future;
    }
    return super.setValue(valueType, key, value);
  }
}

/// 阻塞保留策略的落盘，让真实的 SharedPreferences 先更新内存缓存。
class _FailingRetentionPolicyStore extends InMemorySharedPreferencesStore {
  /// 将持久化的初始策略设为不清理。
  _FailingRetentionPolicyStore()
    : super.withData({'flutter.$_retentionKey': 0});

  static const _retentionKey =
      AppBehaviorPreferencesService.learningCompletedRetentionDaysKey;
  final writeStarted = Completer<void>();
  final failWrite = Completer<void>();
  var persistedWrites = 0;
  var rejectRetentionWrite = true;
  var rejectReload = false;

  /// 直接检查底层数据，即使模拟的 SharedPreferences 重读仍在失败。
  Future<Map<String, Object>> readPersistedValues() =>
      super.getAllWithParameters(
        GetAllParameters(filter: PreferencesFilter(prefix: 'flutter.')),
      );

  /// 按需模拟平台无法重新读取偏好，保留 SharedPreferences 中的脏缓存。
  @override
  Future<Map<String, Object>> getAllWithParameters(
    GetAllParameters parameters,
  ) async {
    if (rejectReload) throw StateError('测试重新读取失败');
    return super.getAllWithParameters(parameters);
  }

  /// 拒绝落盘新策略，并记录成功写入底层存储的次数。
  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    if (rejectRetentionWrite && key == 'flutter.$_retentionKey' && value == 3) {
      writeStarted.complete();
      await failWrite.future;
      return false;
    }
    final saved = await super.setValue(valueType, key, value);
    if (saved) persistedWrites++;
    return saved;
  }
}

/// 让清单写入失败，并暂停在已取得旧偏好快照的恢复重读中。
class _PausedLearningListReloadStore extends InMemorySharedPreferencesStore {
  /// 从已落盘的三天保留策略开始。
  _PausedLearningListReloadStore()
    : super.withData({'flutter.$_retentionKey': 3});

  static const _retentionKey =
      AppBehaviorPreferencesService.learningCompletedRetentionDaysKey;
  final reloadStarted = Completer<void>();
  final continueReload = Completer<void>();
  var _rejectedListWrite = false;

  /// 拒绝清单快照写入，放行其他设置的写入。
  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    if (key == 'flutter.focubili_learning_list_v2') {
      _rejectedListWrite = true;
      return false;
    }
    return super.setValue(valueType, key, value);
  }

  /// 将失败后的首次重读停在拿到旧值之后、更新缓存之前。
  @override
  Future<Map<String, Object>> getAllWithParameters(
    GetAllParameters parameters,
  ) async {
    final snapshot = await super.getAllWithParameters(parameters);
    if (_rejectedListWrite && !reloadStarted.isCompleted) {
      reloadStarted.complete();
      await continueReload.future;
    }
    return snapshot;
  }
}

/// 允许先创建清单，再拒绝覆盖主快照，供服务和首页测试模拟清理落盘失败。
class RejectingLearningListStore extends InMemorySharedPreferencesStore {
  /// 从空的内存偏好开始，允许正常写入测试数据。
  RejectingLearningListStore() : super.withData({});

  static const storageKey = 'focubili_learning_list_v2';
  bool rejectSnapshotWrites = false;
  int rejectedSnapshotWrites = 0;

  /// 拒绝主快照写入，保留备份和其他设置写入行为。
  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    if (rejectSnapshotWrites && key == 'flutter.$storageKey') {
      rejectedSnapshotWrites++;
      return false;
    }
    return super.setValue(valueType, key, value);
  }
}

/// 注册学习清单的进度继承、状态修改、存储容错和删除行为测试。
void main() {
  /// 每个测试前重置内存偏好设置，避免任务与观看记录相互污染。
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  const zoneWriteTimeout = Timeout(Duration(seconds: 10));

  // 在首个 FakeAsync Zone 中完成清单重载和保留策略写入。
  testWidgets('保留策略队列在首个 FakeAsync Zone 中完成写入', (_) async {
    await _writeLearningListAndRetentionPolicy();
  }, timeout: zoneWriteTimeout);

  // 在新的 FakeAsync Zone 中重复写入，验证前一个 Zone 结束后队列仍可使用。
  testWidgets('保留策略队列在下一个 FakeAsync Zone 中完成写入', (_) async {
    await _writeLearningListAndRetentionPolicy();
  }, timeout: zoneWriteTimeout);

  test('完成时间在重复更新时保留，重新完成时重新计时', () async {
    var now = DateTime(2026, 11, 1);
    final service = LearningListService(clock: () => now);
    final video = _video();
    final part = video.initialPart;
    final secondPart = video.parts.last;
    final initial = await service.addVideo(video, part: part);
    expect(initial.single.toJson(), isNot(contains('completedAt')));
    final completed = await service.updateStatus(
      video.bvid,
      LearningListStatus.completed,
      partCid: part.cid,
    );
    final firstCompletion = now;
    expect(completed.single.completedAt, firstCompletion);
    expect(
      completed.single.toJson()['completedAt'],
      firstCompletion.toUtc().toIso8601String(),
    );
    expect(
      LearningListEntry.tryParse({
        ...completed.single.toJson(),
        'completedAt': 'invalid',
      })!.completedAt,
      isNull,
    );

    now = now.add(const Duration(days: 1));
    final replayed = await service.updateProgress(
      video.bvid,
      part: part,
      position: const Duration(seconds: 10),
    );
    expect(replayed.single.updatedAt, now);
    expect(replayed.single.completedAt, firstCompletion);
    final repeated = await service.updateStatuses({
      completed.single.stableId,
    }, LearningListStatus.completed);
    expect(repeated.single.completedAt, firstCompletion);
    final reopened = await service.updateStatuses({
      completed.single.stableId,
    }, LearningListStatus.learning);
    expect(reopened.single.completedAt, isNull);
    expect(reopened.single.effectiveCompletedAt, isNull);

    final recompleted = await service.updateProgress(
      video.bvid,
      part: part,
      position: const Duration(minutes: 3),
      status: LearningListStatus.completed,
    );
    expect(recompleted.single.completedAt, now);
    final createdCompleted = await service.addVideo(
      video,
      part: secondPart,
      status: LearningListStatus.completed,
    );
    expect(createdCompleted.last.completedAt, now);
  });

  test('保留期按完成时间精确清理，旧记录回退到更新时间', () async {
    const storage = 'focubili_learning_list_v2';
    const retentionKey =
        AppBehaviorPreferencesService.learningCompletedRetentionDaysKey;
    final completedAt = DateTime(2026, 11, 1);
    var now = completedAt;
    final service = LearningListService(clock: () => now);
    final video = _video();
    final folder = (await service.createFolder('数学')).folders.single;
    final entries = (await service.addBatch([
      LearningPartSelection(
        video,
        video.initialPart,
        status: LearningListStatus.completed,
      ),
      LearningPartSelection(
        video,
        video.parts.last,
        status: LearningListStatus.learning,
      ),
    ], folderId: folder.id)).entries;
    final prefs = await SharedPreferences.getInstance();
    final source =
        jsonDecode(prefs.getString(storage)!) as Map<String, dynamic>;
    final completed = entries.last;
    final rawCompleted = completed.toJson()..remove('completedAt');
    final legacyEntry = LearningListEntry.tryParse(rawCompleted)!;
    expect(legacyEntry.effectiveCompletedAt, completedAt);
    final recent = completed.copyWith(
      partCid: 1003,
      updatedAt: completedAt,
      completedAt: completedAt.add(const Duration(seconds: 1)),
    );
    final original = const JsonEncoder.withIndent(' ').convert({
      ...source,
      'entries': [entries.first.toJson(), rawCompleted, recent.toJson()],
    });

    for (final days in [14, 3, 7, 30]) {
      if (days == 14) {
        await prefs.remove(retentionKey);
      } else {
        await prefs.setInt(retentionKey, days);
      }
      await prefs.setString(storage, original);
      now = completedAt.add(Duration(days: days, seconds: -1));
      expect(await service.cleanupExpiredCompletedEntries(), 0);
      expect((await service.loadState()).entries, hasLength(3));
      expect(prefs.getString(storage), original);
      now = now.add(const Duration(seconds: 1));
      expect(await service.cleanupExpiredCompletedEntries(), 1);
      final state = await service.loadState();
      expect(state.entries.map((entry) => entry.partCid), [1002, 1003]);
      expect(state.folders.map((folder) => folder.id), [folder.id]);
    }

    await prefs.setInt(retentionKey, 0);
    await prefs.setString(storage, original);
    now = completedAt.add(const Duration(days: 365));
    expect(await service.cleanupExpiredCompletedEntries(), 0);
    expect((await service.loadState()).entries, hasLength(3));
    expect(prefs.getString(storage), original);
  });

  /// 验证可选清理写入失败时，仍能读取任务和分组，并可继续学习。
  test('自动清理写盘失败仍返回已读取的清单快照', () async {
    final store = RejectingLearningListStore();
    SharedPreferencesStorePlatform.instance = store;
    var now = DateTime(2026, 11, 1);
    final service = LearningListService(clock: () => now);
    final folder = (await service.createFolder('数学')).folders.single;
    final video = _video();
    final original = (await service.addBatch([
      LearningPartSelection(
        video,
        video.initialPart,
        status: LearningListStatus.completed,
      ),
      LearningPartSelection(video, video.parts.last),
    ], folderId: folder.id)).entries;
    final prefs = await SharedPreferences.getInstance();
    const key = RejectingLearningListStore.storageKey;
    final raw = prefs.getString(key);
    now = now.add(const Duration(days: 31));
    store.rejectSnapshotWrites = true;

    final state = await service.loadState();

    expect(store.rejectedSnapshotWrites, 1);
    expect(service.readFailed, isFalse);
    expect(
      state.entries.map((entry) => entry.toJson()),
      original.map((entry) => entry.toJson()),
    );
    expect(state.folders.single.id, folder.id);
    expect(prefs.getString(key), raw);
    expect((await service.loadCurrentTask())?.partCid, video.parts.last.cid);
  });

  /// 两个清理入口都等待导入回滚，并保留原始清单快照。
  test('设置导入回滚时并发清理保留已完成任务', () async {
    const storage = 'focubili_learning_list_v2';
    const retentionKey =
        AppBehaviorPreferencesService.learningCompletedRetentionDaysKey;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(retentionKey, 0);
    final completedAt = DateTime(2026, 11, 1);
    var now = completedAt;
    final service = LearningListService(clock: () => now);
    final completed = (await service.addVideo(
      _video(),
      status: LearningListStatus.completed,
    )).single;
    final original = prefs.getString(storage);
    now = completedAt.add(const Duration(days: 20));

    final runtime = _FailingRuntimeSettings();
    final transfer = SettingsTransferService(runtimeAdapter: runtime);
    final imported = expectLater(
      transfer.importSettings({
        retentionKey: 3,
        DeviceSettingsRuntimeAdapter.enabledKey: false,
      }),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          '保存失败，已恢复原设置',
        ),
      ),
    );
    addTearDown(() async {
      if (!runtime.failWrite.isCompleted) runtime.failWrite.complete();
      await imported;
    });
    expect(SettingsTransferService.hasActiveTransaction, isTrue);
    await runtime.writing.future;
    expect(prefs.getInt(retentionKey), 3);

    var loaded = false;
    var cleaned = false;
    final load = service.loadState().whenComplete(() {
      loaded = true;
    });
    final cleanup = service.cleanupExpiredCompletedEntries().whenComplete(() {
      cleaned = true;
    });
    final results = (load, cleanup).wait;
    addTearDown(() async {
      await results;
    });
    try {
      await Future<void>.delayed(Duration.zero);
      expect(loaded, isFalse);
      expect(cleaned, isFalse);
    } finally {
      runtime.failWrite.complete();
    }

    await imported;
    expect(SettingsTransferService.hasActiveTransaction, isFalse);
    expect(prefs.getInt(retentionKey), 0);
    final (state, removed) = await results;
    expect(state.entries.single.toJson(), completed.toJson());
    expect(removed, 0);
    expect(prefs.getString(storage), original);
    expect(prefs.getString('${storage}_backup'), isNull);
  });

  /// 导入失败前排队的直接保存会在回滚之后成为最终落盘值。
  test('保留策略直接保存等待失败导入回滚后才提交', () async {
    const retentionKey =
        AppBehaviorPreferencesService.learningCompletedRetentionDaysKey;
    final behavior = AppBehaviorPreferencesService();
    await behavior.saveLearningCompletedRetentionDays(3);
    final prefs = await SharedPreferences.getInstance();
    final runtime = _FailingRuntimeSettings();
    final imported = expectLater(
      SettingsTransferService(runtimeAdapter: runtime).importSettings({
        retentionKey: 7,
        DeviceSettingsRuntimeAdapter.enabledKey: false,
      }),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          '保存失败，已恢复原设置',
        ),
      ),
    );
    addTearDown(() async {
      if (!runtime.failWrite.isCompleted) runtime.failWrite.complete();
      await imported;
    });
    await runtime.writing.future;
    expect(prefs.getInt(retentionKey), 7);

    var saveStarted = false;
    bool? transferActiveWhenSaveStarted;
    int? retentionWhenSaveStarted;
    final saved = AppBehaviorPreferencesService(
      // 直接保存开始读取偏好时，导入应已恢复旧值并退出事务。
      preferencesLoader: () async {
        saveStarted = true;
        transferActiveWhenSaveStarted =
            SettingsTransferService.hasActiveTransaction;
        retentionWhenSaveStarted = prefs.getInt(retentionKey);
        return prefs;
      },
    ).saveLearningCompletedRetentionDays(0);
    addTearDown(() async {
      await saved;
    });
    try {
      await Future<void>.delayed(Duration.zero);
      expect(saveStarted, isFalse);
      expect(prefs.getInt(retentionKey), 7);
    } finally {
      runtime.failWrite.complete();
    }

    await imported;
    await saved;
    expect(saveStarted, isTrue);
    expect(transferActiveWhenSaveStarted, isFalse);
    expect(retentionWhenSaveStarted, 3);
    await prefs.reload();
    expect(prefs.getInt(retentionKey), 0);
  });

  /// 直接保存失败时，两个清理入口都等待缓存回滚并保留已完成任务。
  test('直接保存保留策略失败时并发清理等待回滚', () async {
    const storage = 'focubili_learning_list_v2';
    const retentionKey =
        AppBehaviorPreferencesService.learningCompletedRetentionDaysKey;
    final store = _FailingRetentionPolicyStore();
    SharedPreferencesStorePlatform.instance = store;
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getInt(retentionKey), 0);
    final completedAt = DateTime(2026, 11, 1);
    var now = completedAt;
    final service = LearningListService(clock: () => now);
    final completed = (await service.addVideo(
      _video(),
      status: LearningListStatus.completed,
    )).single;
    final original = await store.getAll();
    final originalWriteCount = store.persistedWrites;
    now = completedAt.add(const Duration(days: 20));

    final saved = expectLater(
      AppBehaviorPreferencesService().saveLearningCompletedRetentionDays(3),
      throwsStateError,
    );
    addTearDown(() async {
      if (!store.failWrite.isCompleted) store.failWrite.complete();
      await saved;
    });
    expect(AppBehaviorPreferencesService.hasActiveRetentionPolicyWrite, isTrue);
    await store.writeStarted.future;
    expect(prefs.getInt(retentionKey), 3);
    expect(SettingsTransferService.hasActiveTransaction, isFalse);

    int? retentionWhenLoaded;
    int? retentionWhenCleaned;
    final load = service.loadState().whenComplete(() {
      retentionWhenLoaded = prefs.getInt(retentionKey);
    });
    final cleanup = service.cleanupExpiredCompletedEntries().whenComplete(() {
      retentionWhenCleaned = prefs.getInt(retentionKey);
    });
    final results = (load, cleanup).wait;
    addTearDown(() async {
      await results;
    });
    try {
      await Future<void>.delayed(Duration.zero);
      expect(retentionWhenLoaded, isNull);
      expect(retentionWhenCleaned, isNull);
    } finally {
      store.failWrite.complete();
    }

    await saved;
    expect(
      AppBehaviorPreferencesService.hasActiveRetentionPolicyWrite,
      isFalse,
    );
    expect(prefs.getInt(retentionKey), 0);
    final (state, removed) = await results;
    expect(retentionWhenLoaded, 0);
    expect(retentionWhenCleaned, 0);
    expect(state.entries.single.toJson(), completed.toJson());
    expect(removed, 0);
    expect(store.persistedWrites, originalWriteCount);
    expect(await store.getAll(), original);
    expect(prefs.getString('${storage}_backup'), isNull);
  });

  /// 写盘和重读同时失败时保留清单，恢复后按真实策略继续清理。
  test('保留策略写入和重读失败时暂停清理，直至缓存恢复', () async {
    const retentionKey =
        AppBehaviorPreferencesService.learningCompletedRetentionDaysKey;
    final store = _FailingRetentionPolicyStore();
    SharedPreferencesStorePlatform.instance = store;
    final prefs = await SharedPreferences.getInstance();
    final behavior = AppBehaviorPreferencesService();
    final completedAt = DateTime(2026, 11, 1);
    var now = completedAt;
    final service = LearningListService(clock: () => now);
    final completed = (await service.addVideo(
      _video(),
      status: LearningListStatus.completed,
    )).single;
    final original = await store.getAll();
    final originalWriteCount = store.persistedWrites;
    expect(prefs.getInt(retentionKey), 0);
    now = completedAt.add(const Duration(days: 20));

    store.rejectReload = true;
    final failedSave = expectLater(
      behavior.saveLearningCompletedRetentionDays(3),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          '无法保存学习清单自动清理设置',
        ),
      ),
    );
    addTearDown(() async {
      if (!store.failWrite.isCompleted) store.failWrite.complete();
      try {
        await failedSave;
      } finally {
        AppBehaviorPreferencesService.clearRetentionCacheDirty();
      }
    });
    await store.writeStarted.future;
    expect(prefs.getInt(retentionKey), 3);
    store.failWrite.complete();
    await failedSave;

    expect(AppBehaviorPreferencesService.isRetentionCacheDirty, isTrue);
    expect(await service.cleanupExpiredCompletedEntries(), 0);
    expect(
      (await service.loadState()).entries.single.toJson(),
      completed.toJson(),
    );
    expect(AppBehaviorPreferencesService.isRetentionCacheDirty, isTrue);
    expect(prefs.getInt(retentionKey), 3);
    expect(store.persistedWrites, originalWriteCount);

    store.rejectReload = false;
    final dirtyRevision =
        AppBehaviorPreferencesService.learningRetentionPolicyRevision;
    expect(await service.cleanupExpiredCompletedEntries(), 0);
    expect(
      (await service.loadState()).entries.single.toJson(),
      completed.toJson(),
    );
    expect(AppBehaviorPreferencesService.isRetentionCacheDirty, isFalse);
    expect(
      AppBehaviorPreferencesService.learningRetentionPolicyRevision,
      dirtyRevision,
    );
    expect(prefs.getInt(retentionKey), 0);
    expect(store.persistedWrites, originalWriteCount);
    expect(await store.getAll(), original);

    store.rejectRetentionWrite = false;
    await behavior.saveLearningCompletedRetentionDays(3);
    expect(await service.cleanupExpiredCompletedEntries(), 1);
    expect((await service.loadState()).entries, isEmpty);
  });

  /// 脏缓存无法重读时中止导入，恢复后失败的导入回滚到此前的磁盘值。
  test('脏缓存中的保留策略不会成为导入的回滚值', () async {
    const retentionKey =
        AppBehaviorPreferencesService.learningCompletedRetentionDaysKey;
    const markdownKey = AppBehaviorPreferencesService.noteMarkdownEnabledKey;
    final store = _FailingRetentionPolicyStore();
    SharedPreferencesStorePlatform.instance = store;
    final prefs = await SharedPreferences.getInstance();
    final original = await store.readPersistedValues();
    addTearDown(AppBehaviorPreferencesService.clearRetentionCacheDirty);

    store.rejectReload = true;
    store.failWrite.complete();
    await expectLater(
      AppBehaviorPreferencesService().saveLearningCompletedRetentionDays(3),
      throwsStateError,
    );
    expect(AppBehaviorPreferencesService.isRetentionCacheDirty, isTrue);
    expect(prefs.getInt(retentionKey), 3);
    expect(original['flutter.$retentionKey'], 0);
    expect(await store.readPersistedValues(), original);

    await expectLater(
      const SettingsTransferService().importSettings({
        retentionKey: 7,
        markdownKey: true,
      }),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          '测试重新读取失败',
        ),
      ),
    );
    expect(AppBehaviorPreferencesService.isRetentionCacheDirty, isTrue);
    expect(prefs.getInt(retentionKey), 3);
    expect(store.persistedWrites, 0);
    expect(await store.readPersistedValues(), original);

    store.rejectReload = false;
    store.rejectRetentionWrite = false;
    final runtime = _FailingRuntimeSettings();
    final imported = expectLater(
      SettingsTransferService(runtimeAdapter: runtime).importSettings({
        retentionKey: 7,
        markdownKey: true,
        DeviceSettingsRuntimeAdapter.enabledKey: false,
      }),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          '保存失败，已恢复原设置',
        ),
      ),
    );
    addTearDown(() async {
      if (!runtime.failWrite.isCompleted) runtime.failWrite.complete();
      await imported;
    });
    await runtime.writing.future;
    expect(prefs.getInt(retentionKey), 7);
    expect(AppBehaviorPreferencesService.isRetentionCacheDirty, isFalse);
    runtime.failWrite.complete();

    await imported;
    expect(prefs.getInt(retentionKey), 0);
    expect(AppBehaviorPreferencesService.isRetentionCacheDirty, isFalse);
    expect(await store.readPersistedValues(), original);
  });

  /// 清单失败后重读的旧快照先恢复，直接保存随后落盘并留在缓存中。
  test('清单写入失败后的重读与直接保存保留策略串行执行', () async {
    const retentionKey =
        AppBehaviorPreferencesService.learningCompletedRetentionDaysKey;
    final store = _PausedLearningListReloadStore();
    SharedPreferencesStorePlatform.instance = store;
    final prefs = await SharedPreferences.getInstance();
    final failedWrite = expectLater(
      _service(prefs).addVideo(_video()),
      throwsA(isA<LearningListStorageException>()),
    );
    addTearDown(() async {
      if (!store.continueReload.isCompleted) store.continueReload.complete();
      await failedWrite;
    });
    await store.reloadStarted.future;

    var saveStarted = false;
    final saved = AppBehaviorPreferencesService(
      preferencesLoader: () async {
        saveStarted = true;
        return prefs;
      },
    ).saveLearningCompletedRetentionDays(0);
    try {
      await Future<void>.delayed(Duration.zero);
      expect(saveStarted, isFalse);
      expect(prefs.getInt(retentionKey), 3);
    } finally {
      store.continueReload.complete();
      await saved;
    }

    await failedWrite;
    expect(saveStarted, isTrue);
    expect(prefs.getInt(retentionKey), 0);
    expect((await store.getAll())['flutter.$retentionKey'], 0);
  });

  /// 清理读到旧策略后暂停，直接保存的新策略生效时保留原清单。
  test('保存不清理后，暂停读取清单的清理任务返回零', () async {
    const storage = 'focubili_learning_list_v2';
    final behavior = AppBehaviorPreferencesService();
    await behavior.saveLearningCompletedRetentionDays(3);
    final prefs = await SharedPreferences.getInstance();
    final completedAt = DateTime(2026, 11, 1);
    final setupService = LearningListService(clock: () => completedAt);
    final completed = (await setupService.addVideo(
      _video(),
      status: LearningListStatus.completed,
    )).single;
    final original = prefs.getString(storage);

    final readingList = Completer<void>();
    final continueReading = Completer<void>();
    var loads = 0;
    final service = LearningListService(
      clock: () => completedAt.add(const Duration(days: 20)),
      behaviorPreferencesService: behavior,
      preferencesLoader: () async {
        // 第一次读取用于排队，第二次读取发生在保留天数已读取之后。
        if (++loads == 2) {
          readingList.complete();
          await continueReading.future;
        }
        return prefs;
      },
    );

    final cleanup = service.cleanupExpiredCompletedEntries();
    addTearDown(() async {
      if (!continueReading.isCompleted) continueReading.complete();
      await cleanup;
    });
    await readingList.future;
    expect(await behavior.loadLearningCompletedRetentionDays(), 3);
    await behavior.saveLearningCompletedRetentionDays(0);
    expect(SettingsTransferService.hasActiveTransaction, isFalse);
    expect(await behavior.loadLearningCompletedRetentionDays(), 0);
    continueReading.complete();

    expect(await cleanup, 0);
    await prefs.reload();
    expect(prefs.getString(storage), original);
    expect(prefs.getString('${storage}_backup'), isNull);
    expect(
      (await service.loadState()).entries.single.toJson(),
      completed.toJson(),
    );
  });

  /// 设置导入在备份期间完成后，读取入口保留条目和磁盘上的原快照。
  test('导入不清理后，暂停写备份的读取入口保留完整清单', () async {
    const storage = 'focubili_learning_list_v2';
    const retentionKey =
        AppBehaviorPreferencesService.learningCompletedRetentionDaysKey;
    final store = _PausedCleanupBackupStore();
    SharedPreferencesStorePlatform.instance = store;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(retentionKey, 3);
    final completedAt = DateTime(2026, 11, 1);
    final setupService = LearningListService(clock: () => completedAt);
    final completed = (await setupService.addVideo(
      _video(),
      status: LearningListStatus.completed,
    )).single;
    final original = prefs.getString(storage);
    final service = LearningListService(
      clock: () => completedAt.add(const Duration(days: 20)),
    );

    final load = service.loadState();
    addTearDown(() async {
      if (!store.continueBackup.isCompleted) store.continueBackup.complete();
      await load;
    });
    await store.backupStarted.future;
    expect(prefs.getInt(retentionKey), 3);
    await const SettingsTransferService().importSettings({retentionKey: 0});
    expect(SettingsTransferService.hasActiveTransaction, isFalse);
    expect(prefs.getInt(retentionKey), 0);
    store.continueBackup.complete();

    final state = await load;
    expect(state.entries.map((entry) => entry.toJson()), [completed.toJson()]);
    expect(state.folders, isEmpty);
    await prefs.reload();
    expect(prefs.getString(storage), original);
  });

  /// 偏好读取失败时原样读取旧格式清单，且不写备份或迁移快照。
  test('无法读取保留天数时清理入口不写盘', () async {
    const storage = 'focubili_learning_list_v2';
    const legacyStorage = 'focubili_learning_list_v1';
    final completedAt = DateTime(2026, 11, 1);
    final setupService = LearningListService(clock: () => completedAt);
    final completed = (await setupService.addVideo(
      _video(),
      status: LearningListStatus.completed,
    )).single;
    final original = jsonEncode([completed.toJson()]);
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(storage);
    await prefs.setString(legacyStorage, original);
    final service = LearningListService(
      clock: () => completedAt.add(const Duration(days: 20)),
      behaviorPreferencesService: AppBehaviorPreferencesService(
        preferencesLoader: () async => throw StateError('测试读取失败'),
      ),
    );

    expect(await service.cleanupExpiredCompletedEntries(), 0);
    final state = await service.loadState();
    expect(state.entries.single.stableId, completed.stableId);
    expect(state.entries.single.completedAt, completedAt);
    expect(state.entries.single.status, LearningListStatus.completed);
    await prefs.reload();
    expect(prefs.getKeys(), {legacyStorage});
    expect(prefs.getString(legacyStorage), original);
  });

  test('加入学习清单会自动继承已有分P和观看进度', () async {
    final SharedPreferences preferences = await SharedPreferences.getInstance();
    final WatchHistoryService history = WatchHistoryService(
      preferencesLoader: () async => preferences,
    );
    await history.record(
      WatchHistoryEntry(
        bvid: _video().bvid,
        title: _video().title,
        ownerName: _video().ownerName,
        lastPartTitle: '第二节',
        lastPartPageNumber: 2,
        watchedAt: DateTime(2026, 7, 26, 10),
        lastPosition: const Duration(minutes: 2, seconds: 15),
      ),
    );
    final LearningListService service = LearningListService(
      preferencesLoader: () async => preferences,
      watchHistoryService: history,
    );

    final List<LearningListEntry> entries = await service.addVideo(_video());

    expect(entries, hasLength(1));
    expect(entries.single.partCid, 1002);
    expect(entries.single.partPageNumber, 2);
    expect(entries.single.position, const Duration(minutes: 2, seconds: 15));
    expect(entries.single.status, LearningListStatus.learning);
    expect(service.currentTask(entries)?.bvid, _video().bvid);
  });

  test('同一视频不同P会独立保存进度和完成状态', () async {
    final SharedPreferences preferences = await SharedPreferences.getInstance();
    final LearningListService service = _service(preferences);
    await service.addVideo(_video(), part: _video().parts.first);
    await service.addVideo(_video(), part: _video().parts.last);

    await service.updateProgress(
      _video().bvid,
      part: _video().parts.last,
      position: const Duration(minutes: 4, seconds: 30),
      status: LearningListStatus.learning,
    );
    final List<LearningListEntry> completed = await service.updateStatus(
      _video().bvid,
      LearningListStatus.completed,
      partCid: _video().parts.last.cid,
    );
    final List<LearningListEntry> merged = await service.addVideo(
      _video(),
      part: _video().parts.last,
    );

    expect(completed, hasLength(2));
    expect(merged, hasLength(2));
    final LearningListEntry? firstPart = service.findEntryForPart(
      merged,
      _video().bvid,
      _video().parts.first.cid,
    );
    final LearningListEntry? secondPart = service.findEntryForPart(
      merged,
      _video().bvid,
      _video().parts.last.cid,
    );
    expect(firstPart?.status, LearningListStatus.notStarted);
    expect(secondPart?.position, const Duration(minutes: 4, seconds: 30));
    expect(secondPart?.status, LearningListStatus.completed);
    expect(merged.last.partCid, _video().parts.last.cid);
    expect(
      (await service.loadCurrentTask())?.partCid,
      _video().parts.first.cid,
    );
  });

  test('未完成任务可重排，已完成任务置底且不会成为下一条学习任务', () async {
    final SharedPreferences preferences = await SharedPreferences.getInstance();
    final LearningListService service = _service(preferences);
    final VideoPreview otherVideo = const VideoPreview(
      bvid: 'BV1Learning3',
      cid: 3001,
      title: '另一个学习任务',
      ownerName: '测试 UP 主',
      parts: <VideoPart>[
        VideoPart(
          pageNumber: 1,
          cid: 3001,
          title: '唯一一节',
          duration: Duration(minutes: 2),
        ),
      ],
    );
    await service.addVideo(_video(), part: _video().parts.first);
    await service.addVideo(_video(), part: _video().parts.last);
    await service.addVideo(otherVideo, part: otherVideo.initialPart);
    final List<LearningListEntry> beforeReorder = await service.loadEntries();
    final LearningListEntry firstPart = service.findEntryForPart(
      beforeReorder,
      _video().bvid,
      _video().parts.first.cid,
    )!;
    final LearningListEntry secondPart = service.findEntryForPart(
      beforeReorder,
      _video().bvid,
      _video().parts.last.cid,
    )!;
    final LearningListEntry otherPart = service.findEntryForPart(
      beforeReorder,
      otherVideo.bvid,
      otherVideo.initialPart.cid,
    )!;

    await service.reorderIncomplete(<String>[
      otherPart.stableId,
      firstPart.stableId,
      secondPart.stableId,
    ]);
    final List<LearningListEntry> reordered = await service.updateStatus(
      _video().bvid,
      LearningListStatus.completed,
      partCid: secondPart.partCid,
    );

    expect(reordered.map((LearningListEntry entry) => entry.stableId), <String>[
      otherPart.stableId,
      firstPart.stableId,
      secondPart.stableId,
    ]);
    expect(service.nextIncompleteAfter(reordered, firstPart), isNull);
    expect(service.currentTask(reordered)?.stableId, otherPart.stableId);
  });

  test('读取损坏数据会跳过问题条目，并可独立删除和清空学习清单', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'focubili_learning_list_v1': jsonEncode(<Object?>[
        <String, Object>{
          'bvid': 'BVvalid',
          'title': '有效任务',
          'ownerName': '测试 UP 主',
          'thumbnailUrl': '',
          'partCid': 1,
          'partPageNumber': 1,
          'partTitle': '第一节',
          'positionMs': 1000,
          'durationMs': 10000,
          'status': 'notStarted',
          'addedAt': '2026-07-26T00:00:00.000Z',
          'updatedAt': '2026-07-26T00:00:00.000Z',
        },
        <String, Object>{'bvid': 'BVbroken'},
        'not a map',
      ]),
    });
    final SharedPreferences preferences = await SharedPreferences.getInstance();
    final LearningListService service = _service(preferences);

    expect(await service.loadEntries(), hasLength(1));
    expect(await service.remove('BVvalid'), isEmpty);
    await service.addVideo(_video());
    expect(await service.clear(), isEmpty);
    expect(await service.loadEntries(), isEmpty);
    expect(preferences.containsKey('focubili_learning_list_v1'), isFalse);
  });
}
