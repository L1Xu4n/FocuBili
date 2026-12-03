import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:focubili/features/common/video_batch_actions.dart';
import 'package:focubili/features/common/video_save_destination_dialog.dart';
import 'package:focubili/features/profile/app_favorite_detail_page.dart';
import 'package:focubili/models/app_favorite.dart';
import 'package:focubili/models/offline_video_download.dart';
import 'package:focubili/models/playback_preferences.dart';
import 'package:focubili/models/public_profile.dart';
import 'package:focubili/models/video_preview.dart';
import 'package:focubili/services/app_favorites_service.dart';
import 'package:focubili/services/bilibili_service.dart';
import 'package:focubili/services/learning_list_service.dart';
import 'package:focubili/services/offline_download_queue.dart';
import 'package:focubili/services/playback_preferences_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'offline_download_queue_test.dart' show QueueLibrary;

const _first = 'BV1GJ411x7h7';
const _second = 'BV1xx411c7mD';
const _third = 'BV1xx411c7mE';

class _Library extends QueueLibrary {
  Completer<void>? downloadsGate;
  final qualityChecks = <int>[];
  bool noQualities = false;

  /// Lets an earlier queue command hold the serial command slot.
  @override
  Future<List<OfflineVideoDownload>> loadDownloads() async {
    await downloadsGate?.future;
    return super.loadDownloads();
  }

  /// Models ordinary parts whose account can play either 1080P or 480P.
  @override
  Future<List<PreferredPlaybackQuality>> availableQualities(
    VideoPreview video,
    VideoPart part,
  ) async {
    qualityChecks.add(part.cid);
    return [
      if (!noQualities) ...[
        if (part.cid != 201) PreferredPlaybackQuality.p1080,
        PreferredPlaybackQuality.p480,
      ],
    ];
  }
}

class _Lookup extends BilibiliVideoInfoService {
  final calls = <String>[];
  final failOnce = <String>{};
  Completer<VideoPreview>? pending;

  /// Provides real BV/cid fixtures and lets the test delay or fail a lookup.
  @override
  Future<VideoPreview> lookupVideo(String input) async {
    calls.add(input);
    if (failOnce.remove(input)) throw StateError('fixture lookup failed');
    return pending?.future ?? _video(input);
  }
}

/// Creates multi-part previews with metadata passed through to the real queue.
VideoPreview _video(String bvid) {
  final base = bvid == _first
      ? 100
      : bvid == _second
      ? 200
      : 300;
  return VideoPreview(
    bvid: bvid,
    cid: base + 1,
    title: '视频 $base',
    ownerName: '测试 UP',
    thumbnailUrl: 'https://example.com/cover.png',
    parts: [
      for (var i = 1; i <= (bvid == _first ? 4 : 1); i++)
        VideoPart(
          pageNumber: i,
          cid: base + i,
          title: '章节 ${base + i}',
          duration: const Duration(minutes: 1),
        ),
    ],
  );
}

/// Builds the compact source list record used by the shared save action.
CreatorVideo _item(String bvid) => CreatorVideo(
  bvid: bvid,
  title: _video(bvid).title,
  coverUrl: '',
  duration: Duration.zero,
);

/// Identifies a single part without relying on its title or build order.
Finder _part(String bvid, int cid) =>
    find.byKey(ValueKey('batch-cache-part-$bvid-$cid'));

/// Provides an existing cache entry for P2 of the first video.
OfflineVideoDownload _cachedSecondPart() => OfflineVideoDownload(
  bvid: _first,
  cid: 102,
  title: '已缓存章节',
  coverUrl: '',
  ownerName: '测试 UP',
  filePath: 'memory-only',
  sizeBytes: 1,
  qualityId: 32,
  qualityLabel: '480P',
  duration: Duration.zero,
  downloadedAt: DateTime(2026),
  status: OfflineDownloadStatus.ready,
);

/// Opens the actual destination picker from the production batch action.
Future<void> _openBatch(
  WidgetTester tester,
  OfflineDownloadQueue queue,
  _Lookup lookup,
  List<String> ids, {
  bool Function()? sourceIsCurrent,
  ValueChanged<bool>? onComplete,
}) async {
  final actions = VideoBatchActions(
    learningService: LearningListService(),
    videoService: lookup,
    downloadQueue: queue,
  );
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              final saved = await actions.run(
                context,
                videos: ids.map(_item).toList(),
                sourceIsCurrent: sourceIsCurrent,
              );
              onComplete?.call(saved);
            },
            child: const Text('打开保存目标'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('打开保存目标'));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('save-destination-offlineCache')));
}

/// Checks the destination picker, cancellation, queue writes and local entry.
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('三张保存卡片在宽屏并排，360px 与大字号下均完整可点击', (tester) async {
    addTearDown(() => tester.binding.setSurfaceSize(null));
    for (final (width, scale) in [(800.0, 1.0), (360.0, 1.5), (360.0, 2.0)]) {
      await tester.binding.setSurfaceSize(Size(width, 640));
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => chooseVideoSaveDestination(context, count: 2),
                child: const Text('打开弹窗'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开弹窗'));
      await tester.pumpAndSettle();
      final centers = <Offset>[];
      for (final (destination, label, icon) in [
        ('learning', '学习清单', Icons.playlist_add_check_rounded),
        ('favorites', '软件收藏夹', Icons.bookmark_added_rounded),
        ('offlineCache', '批量缓存', Icons.download_for_offline_rounded),
      ]) {
        final button = find.byKey(ValueKey('save-destination-$destination'));
        await tester.ensureVisible(button);
        await tester.pumpAndSettle();
        expect(button.hitTestable(), findsOneWidget);
        expect(
          find.descendant(of: button, matching: find.text(label)),
          findsOneWidget,
        );
        expect(
          find.descendant(of: button, matching: find.byIcon(icon)),
          findsOneWidget,
        );
        centers.add(tester.getCenter(button));
      }
      expect(
        centers.map((point) => width == 800 ? point.dy : point.dx).toSet(),
        hasLength(1),
      );
      expect(tester.takeException(), isNull);
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
    }
  });

  testWidgets('重试保留顺序，只将未缓存且无任务的所选分 P 持久化入队', (tester) async {
    final library = _Library()..ready.add(_cachedSecondPart());
    final queue = OfflineDownloadQueue(library: library);
    await queue.enqueue(_video(_first), part: _video(_first).parts[2]);
    await const PlaybackPreferencesService().saveWifiDefaultQuality(
      PreferredPlaybackQuality.p1080,
    );
    final lookup = _Lookup()..failOnce.add(_second);
    bool? saved;
    await _openBatch(tester, queue, lookup, [
      _first,
      _second,
      _third,
    ], onComplete: (value) => saved = value);
    await tester.pumpAndSettle();
    expect(find.text('详情读取失败'), findsOneWidget);
    await tester.tap(find.text('重试详情'));
    await tester.pumpAndSettle();
    expect(lookup.calls, [_first, _second, _third, _second]);
    expect(
      tester
          .widget<DropdownButton<PreferredPlaybackQuality>>(
            find.byType(DropdownButton<PreferredPlaybackQuality>),
          )
          .value,
      PreferredPlaybackQuality.p1080,
    );
    expect(
      tester.widget<CheckboxListTile>(_part(_first, 102)).onChanged,
      isNull,
    );
    expect(
      tester.widget<CheckboxListTile>(_part(_first, 103)).onChanged,
      isNull,
    );
    expect(find.text('已选 3 个分 P'), findsOneWidget);
    await tester.tap(find.text('全部 P'));
    await tester.pumpAndSettle();
    expect(find.text('已选 4 个分 P'), findsOneWidget);
    await tester.tap(find.text('清空选择'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, '开始缓存'))
          .onPressed,
      isNull,
    );
    await tester.tap(find.text('默认 P'));
    await tester.pumpAndSettle();
    final part = _part(_first, 104);
    await tester.ensureVisible(part);
    await tester.pumpAndSettle();
    await tester.tap(part);
    await tester.pumpAndSettle();
    await tester.tap(find.text('开始缓存'));
    await tester.pumpAndSettle();
    expect(saved, isTrue);
    expect(find.textContaining('已加入离线缓存队列 4 项'), findsOneWidget);
    expect(find.textContaining('已有缓存或任务 2 项'), findsOneWidget);
    expect(find.textContaining('1 项使用较低清晰度'), findsOneWidget);
    expect(queue.tasks.map((task) => task.part.cid), [103, 101, 104, 201, 301]);
    expect(queue.tasks.firstWhere((task) => task.part.cid == 201).quality, 32);
    expect(queue.tasks[1].video.ownerName, '测试 UP');
    expect(queue.tasks[1].video.thumbnailUrl, _video(_first).thumbnailUrl);
    final prefs = await SharedPreferences.getInstance();
    expect(
      jsonDecode(prefs.getString(OfflineDownloadQueue.storageKey)!) as List,
      hasLength(5),
    );
    await queue.close();
  });

  testWidgets('读取详情时可取消，晚到的结果不会继续查询或入队', (tester) async {
    final queue = OfflineDownloadQueue(library: _Library());
    final lookup = _Lookup()..pending = Completer<VideoPreview>();
    bool? saved;
    await _openBatch(tester, queue, lookup, [
      _first,
      _second,
    ], onComplete: (value) => saved = value);
    await tester.pumpAndSettle();
    expect(find.text('正在读取视频详情 0/2'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    lookup.pending!.complete(_video(_first));
    await tester.pumpAndSettle();
    expect(saved, isFalse);
    expect(lookup.calls, [_first]);
    expect(queue.tasks, isEmpty);
    await queue.close();
  });

  testWidgets('前序队列命令阻塞期间来源失效，晚到提交不会入队或写盘', (tester) async {
    final library = _Library();
    final prefs = await SharedPreferences.getInstance();
    var saveAttempts = 0;
    final queue = OfflineDownloadQueue(
      library: library,
      preferencesLoader: () async {
        saveAttempts++;
        return prefs;
      },
    );
    var current = true;
    bool? saved;
    await _openBatch(
      tester,
      queue,
      _Lookup(),
      [_first, _second],
      sourceIsCurrent: () => current,
      onComplete: (value) => saved = value,
    );
    await tester.pumpAndSettle();
    final baseline = prefs.getString(OfflineDownloadQueue.storageKey);
    final writesBefore = saveAttempts;
    final gate = library.downloadsGate = Completer<void>();
    final previous = queue.reconcileCompleted();
    await tester.pump();
    await tester.tap(find.text('开始缓存'));
    await tester.pump();
    expect(library.qualityChecks, [101]);
    expect(find.text('正在加入队列 0/2'), findsOneWidget);
    expect(saved, isNull);

    current = false;
    gate.complete();
    await previous;
    await tester.pumpAndSettle();
    expect(saved, isFalse);
    expect(library.qualityChecks, [101]);
    expect(queue.tasks, isEmpty);
    expect(library.started, isEmpty);
    expect(saveAttempts, writesBefore);
    expect(prefs.getString(OfflineDownloadQueue.storageKey), baseline);
    expect(find.byType(SnackBar), findsNothing);
    await queue.close();
  });

  testWidgets('全部清晰度不可用时提示失败并保留软件收藏夹多选', (tester) async {
    final library = _Library()..noQualities = true;
    final queue = OfflineDownloadQueue(library: library);
    await _openFavoriteBatch(tester, queue);
    await tester.tap(find.text('开始缓存'));
    await tester.pumpAndSettle();
    expect(find.textContaining('未能加入离线缓存队列，请重试'), findsOneWidget);
    expect(find.textContaining('2 个分 P 未加入'), findsOneWidget);
    expect(find.text('已选 2 项'), findsOneWidget);
    expect(library.qualityChecks, [101, 201]);
    expect(queue.tasks, isEmpty);
    await queue.close();
  });

  testWidgets('P2 已缓存而勾选的 P1 入队失败时返回失败并保留多选', (tester) async {
    final library = _Library()
      ..noQualities = true
      ..ready.add(_cachedSecondPart());
    final queue = OfflineDownloadQueue(library: library);

    bool? saved;
    await _openBatch(tester, queue, _Lookup(), [
      _first,
    ], onComplete: (value) => saved = value);
    await tester.pumpAndSettle();
    expect(find.text('已选 1 个分 P'), findsOneWidget);
    final cachedPart = tester.widget<CheckboxListTile>(_part(_first, 102));
    expect(cachedPart.value, isFalse);
    expect(cachedPart.onChanged, isNull);
    await tester.tap(find.text('开始缓存'));
    await tester.pumpAndSettle();

    expect(saved, isFalse);
    expect(find.textContaining('未能加入离线缓存队列，请重试'), findsOneWidget);
    expect(find.textContaining('已有缓存或任务 1 项'), findsOneWidget);
    expect(find.textContaining('1 个分 P 未加入'), findsOneWidget);
    expect(library.qualityChecks, [101]);

    await _openFavoriteBatch(tester, queue, selectSecond: false);
    await tester.tap(find.text('开始缓存'));
    await tester.pumpAndSettle();
    expect(find.textContaining('未能加入离线缓存队列，请重试'), findsOneWidget);
    expect(find.text('已选 1 项'), findsOneWidget);
    expect(queue.tasks, isEmpty);
    await queue.close();
  });

  testWidgets('从软件收藏夹多选进入批量缓存，确认后退出多选并保留收藏', (tester) async {
    final queue = OfflineDownloadQueue(library: _Library());
    final (favorites, folder) = await _openFavoriteBatch(tester, queue);
    await tester.tap(find.text('开始缓存'));
    await tester.pumpAndSettle();
    expect(find.text('已选 2 项'), findsNothing);
    expect(find.byTooltip('多选'), findsOneWidget);
    expect(find.textContaining('已加入离线缓存队列 2 项'), findsOneWidget);
    expect(queue.tasks.map((task) => task.part.cid).toSet(), {101, 201});
    expect(await favorites.loadItems(folder.id), hasLength(2));
    await queue.close();
  });
}

/// Selects videos and opens the cache picker through the real favorites page.
Future<(AppFavoritesService, AppFavoriteFolder)> _openFavoriteBatch(
  WidgetTester tester,
  OfflineDownloadQueue queue, {
  bool selectSecond = true,
}) async {
  final favorites = AppFavoritesService();
  final folder = (await favorites.createFolder('测试收藏'))!;
  await favorites.addItems(folder.id, [
    for (final id in [_first, _second])
      AppFavoriteItem(
        folderId: folder.id,
        bvid: id,
        title: _video(id).title,
        coverUrl: '',
        ownerName: '测试 UP',
        durationText: '',
        addedAt: DateTime(2026),
        partCount: _video(id).parts.length,
      ),
  ]);
  await tester.pumpWidget(
    MaterialApp(
      home: AppFavoriteDetailPage(
        folder: folder,
        favoritesService: favorites,
        bilibiliService: _Lookup(),
        downloadQueue: queue,
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.longPress(find.text('视频 100'));
  await tester.pumpAndSettle();
  if (selectSecond) {
    await tester.tap(
      find.byKey(const ValueKey('select-local-video-BV1xx411c7mD')),
    );
    await tester.pumpAndSettle();
  }
  expect(find.text(selectSecond ? '已选 2 项' : '已选 1 项'), findsOneWidget);
  await tester.tap(find.byKey(const Key('app-favorite-batch-cache')));
  await tester.pumpAndSettle();
  return (favorites, folder);
}
