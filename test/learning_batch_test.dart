import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:focubili/models/video_preview.dart';
import 'package:focubili/models/learning_list_entry.dart';
import 'package:focubili/services/learning_list_service.dart';

VideoPreview video(int id) => VideoPreview(
  bvid: 'BV$id',
  cid: id,
  title: '课程$id',
  ownerName: '作者',
  parts: [
    VideoPart(
      pageNumber: 1,
      cid: id,
      title: '第一节',
      duration: const Duration(minutes: 3),
    ),
  ],
);

class RejectingPreferences implements SharedPreferences {
  RejectingPreferences(this.base, this.key);
  final SharedPreferences base;
  final String key;

  /// Reads the stored value from the underlying preferences.
  @override
  Object? get(String key) => base.get(key);

  /// Reads an integer from the underlying preferences.
  @override
  int? getInt(String key) => base.getInt(key);

  @override
  String? getString(String key) => base.getString(key);
  @override
  Future<bool> setString(String key, String value) =>
      key == this.key ? Future.value(false) : base.setString(key, value);
  @override
  Future<void> reload() => base.reload();
  @override
  Future<bool> remove(String key) => base.remove(key);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('仅未完成任务占容量，批量新增与重开按同一规则校验', () async {
    const limit = LearningListService.maximumEntries;
    const firstCompleted = limit + 1;
    const lastCompleted = limit + 20;
    const newId = lastCompleted + 1;
    final service = LearningListService();
    final result = await service.addBatch([
      for (var id = 1; id <= lastCompleted; id++)
        LearningPartSelection(
          video(id),
          video(id).initialPart,
          status: id <= limit
              ? LearningListStatus.learning
              : LearningListStatus.completed,
        ),
    ]);
    expect(result.addedIds, hasLength(lastCompleted));
    expect(LearningListService.activeEntryCount(result.entries), limit);
    expect(result.entries.last.completedAt, isNotNull);

    await expectLater(
      service.addVideo(video(newId)),
      throwsA(isA<LearningListCapacityException>()),
    );
    final rejected = await service.addBatch(
      [LearningPartSelection(video(newId), video(newId).initialPart)],
      removeIds: {'BV$lastCompleted:$lastCompleted'},
    );
    expect(rejected.capacityExceeded, isTrue);
    expect(rejected.removedIds, isEmpty);

    await expectLater(
      service.updateStatus('BV$firstCompleted', LearningListStatus.notStarted),
      throwsA(isA<LearningListCapacityException>()),
    );
    await expectLater(
      service.updateStatuses({
        'BV$firstCompleted:$firstCompleted',
        'BV$lastCompleted:$lastCompleted',
      }, LearningListStatus.learning),
      throwsA(isA<LearningListCapacityException>()),
    );
    expect(await service.loadEntries(), result.entries);

    await service.updateStatuses({'BV1:1'}, LearningListStatus.completed);
    final updated = await service.addVideo(video(newId));
    expect(updated, hasLength(newId));
    expect(LearningListService.activeEntryCount(updated), limit);
  });

  test(
    'invalid part rejects the entire pending batch before writing',
    () async {
      final service = LearningListService();
      final existing = video(1);
      final pending = video(2);
      await service.addVideo(existing, position: const Duration(seconds: 26));
      final before = await service.loadEntries();
      const stalePart = VideoPart(
        pageNumber: 3,
        cid: 999,
        title: '旧 P',
        duration: Duration(minutes: 3),
      );
      final result = await service.addBatch(
        [
          LearningPartSelection(existing, existing.initialPart),
          LearningPartSelection(pending, pending.initialPart),
          LearningPartSelection(pending, stalePart),
        ],
        removeIds: {'BV1:1'},
      );
      expect(result.removedIds, isEmpty);
      expect(result.failedItems, ['BV2:999']);
      expect(result.existingIds, ['BV1:1']);
      expect(result.addedIds, isEmpty);
      expect(await service.loadEntries(), before);
    },
  );

  test(
    'batch exceeding remaining capacity is atomic and duplicates keep progress',
    () async {
      const limit = LearningListService.maximumEntries;
      const initialCount = limit - 2;
      const newId = limit + 1;
      final prefs = await SharedPreferences.getInstance();
      final service = LearningListService(preferencesLoader: () async => prefs);
      final initial = [
        for (var i = 1; i <= initialCount; i++)
          LearningPartSelection(video(i), video(i).initialPart),
      ];
      expect(
        (await service.addBatch(initial)).addedIds,
        hasLength(initialCount),
      );
      final before = prefs.getString('focubili_learning_list_v2');
      final rejected = await service.addBatch(
        [
          for (var i = initialCount + 1; i <= initialCount + 5; i++)
            LearningPartSelection(video(i), video(i).initialPart),
        ],
        removeIds: {'BV2:2'},
      );
      expect(rejected.capacityExceeded, true);
      expect(rejected.removedIds, isEmpty);
      expect(rejected.addedIds, isEmpty);
      expect(prefs.getString('focubili_learning_list_v2'), before);
      await service.updateProgress(
        'BV1',
        part: video(1).initialPart,
        position: const Duration(seconds: 33),
        status: LearningListStatus.learning,
      );
      final repeat = await service.addBatch(initial);
      expect(repeat.addedIds, isEmpty);
      expect(repeat.existingIds, hasLength(initialCount));
      expect(repeat.entries.first.position.inSeconds, 33);
      expect(repeat.entries.first.status, LearningListStatus.learning);

      await service.addBatch([
        for (var i = initialCount + 1; i <= limit; i++)
          LearningPartSelection(video(i), video(i).initialPart),
      ]);
      final swap = await service.addBatch(
        [LearningPartSelection(video(newId), video(newId).initialPart)],
        removeIds: {'BV2:2'},
      );
      expect(swap.capacityExceeded, isFalse);
      expect(swap.removedIds, ['BV2:2']);
      expect(swap.addedIds, ['BV$newId:$newId']);
      expect(swap.entries, hasLength(limit));
      expect(swap.entries.first.toJson(), repeat.entries.first.toJson());
    },
  );
  test(
    'multiple instances serialize batch and progress, preserve selection order',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final a = LearningListService(preferencesLoader: () async => prefs);
      final b = LearningListService(preferencesLoader: () async => prefs);
      await a.addVideo(video(1));
      await Future.wait([
        a.updateProgress(
          'BV1',
          part: video(1).initialPart,
          position: const Duration(seconds: 44),
        ),
        b.addBatch([
          LearningPartSelection(video(3), video(3).initialPart),
          LearningPartSelection(video(2), video(2).initialPart),
        ]),
      ]);
      final entries = await a.loadEntries();
      expect(entries.map((e) => e.bvid), ['BV1', 'BV3', 'BV2']);
      expect(entries.first.position.inSeconds, 44);
    },
  );
  test('rejected v2 migration keeps original v1 and backup', () async {
    final prefs = await SharedPreferences.getInstance();
    final service = LearningListService(preferencesLoader: () async => prefs);
    await service.addVideo(video(1));
    final legacy = prefs.getString('focubili_learning_list_v2')!;
    await prefs.remove('focubili_learning_list_v2');
    await prefs.setString('focubili_learning_list_v1', legacy);
    final reject = LearningListService(
      preferencesLoader: () async =>
          RejectingPreferences(prefs, 'focubili_learning_list_v2'),
    );
    final result = await reject.addParts(video(2), video(2).parts);
    expect(result.persisted, false);
    expect(prefs.getString('focubili_learning_list_v1'), legacy);
    expect(prefs.getString('focubili_learning_list_v1_backup'), legacy);
    expect(prefs.getString('focubili_learning_list_v2'), null);
  });
  test(
    'write false and corrupt read cannot replace original tasks with empty',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final a = LearningListService(preferencesLoader: () async => prefs);
      await a.addVideo(video(1));
      final before = prefs.getString('focubili_learning_list_v2');
      final reject = LearningListService(
        preferencesLoader: () async =>
            RejectingPreferences(prefs, 'focubili_learning_list_v2'),
      );
      final failure = await reject.addBatch(
        [LearningPartSelection(video(2), video(2).initialPart)],
        removeIds: {'BV1:1'},
      );
      expect(failure.persisted, false);
      expect(failure.addedIds, isEmpty);
      expect(failure.removedIds, isEmpty);
      expect(prefs.getString('focubili_learning_list_v2'), before);

      final old = LearningListService(
        preferencesLoader: () async => prefs,
        clock: () => DateTime(2026, 11, 1),
      );
      await old.updateStatus('BV1', LearningListStatus.completed);
      final completed = prefs.getString('focubili_learning_list_v2');
      final rejectCleanup = LearningListService(
        preferencesLoader: () async =>
            RejectingPreferences(prefs, 'focubili_learning_list_v2'),
        clock: () => DateTime(2026, 11, 15),
      );
      expect(await rejectCleanup.cleanupExpiredCompletedEntries(), 0);
      // 清理失败后仍可读到完整的已完成任务，原始存储继续保留。
      final snapshot = await rejectCleanup.loadState();
      final restored = snapshot.entries.single;
      expect(restored.status, LearningListStatus.completed);
      expect(restored.completedAt, DateTime(2026, 11, 1));
      expect(rejectCleanup.readFailed, isFalse);
      expect(prefs.getString('focubili_learning_list_v2'), completed);

      await prefs.setString('focubili_learning_list_v2', '{broken');
      expect((await a.addParts(video(2), video(2).parts)).persisted, false);
      expect(prefs.getString('focubili_learning_list_v2'), '{broken');
      expect(() => jsonDecode(before!), returnsNormally);
    },
  );
}
