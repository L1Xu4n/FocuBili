import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:focubili/features/common/video_favorites_batch_dialog.dart';
import 'package:focubili/features/player/player_page.dart';
import 'package:focubili/features/player/widgets/player_library_action.dart';
import 'package:focubili/models/app_favorite.dart';
import 'package:focubili/models/learning_list_entry.dart';
import 'package:focubili/models/playback_preferences.dart';
import 'package:focubili/models/playback_queue.dart';
import 'package:focubili/models/video_preview.dart';
import 'package:focubili/services/app_behavior_preferences_service.dart';
import 'package:focubili/services/app_favorites_service.dart';
import 'package:focubili/services/bilibili_auth_service.dart';
import 'package:focubili/services/bilibili_interaction_service.dart';
import 'package:focubili/services/bilibili_service.dart';
import 'package:focubili/services/cache_lifecycle.dart';
import 'package:focubili/services/learning_list_service.dart';
import 'package:focubili/services/native_playback_service.dart';
import 'package:focubili/services/offline_download_queue.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'offline_download_queue_test.dart' show QueueLibrary;
import 'player_ab_repeat_test.dart' show AbOverlay, AbPlayback, unmountAb;
import 'review_pr24_regression_test.dart' show ReviewOfflineLibrary;

final _videos = List.generate(7, _video);
const _storeKey = 'focubili_learning_list_v2';
const _cardSubscriptionKey = Key('player-collection-bilibili-subscribe-button');
const _sheetSubscriptionKey = Key('collection-sheet-bilibili-subscribe-button');
const _collectionSubscriptionsPath = '/x/v3/fav/folder/collected/list';
const _subscribedResponse = BilibiliInteractionResponse(
  statusCode: 200,
  body: '{"code":0,"data":{"list":[{"type":21,"id":1}]}}',
);
const _unknownSubscriptionResponse = BilibiliInteractionResponse(
  statusCode: 200,
  body: '{"code":0,"data":{}}',
);

/// 核对读取合集订阅列表的 GET 路径、账号和分页参数。
Matcher _collectionSubscriptionsRead(int mid) => isA<(Uri, String?)>()
    .having((request) => request.$2, '请求体', isNull)
    .having((request) => request.$1.path, '路径', _collectionSubscriptionsPath)
    .having((request) => request.$1.queryParameters, '查询参数', {
      'up_mid': '$mid',
      'pn': '1',
      'ps': '20',
      'platform': 'web',
    });

/// 创建包含两个分 P 的合集视频。
VideoPreview _video(int index, {VideoCollection? collection}) => VideoPreview(
  bvid: 'BV1GJ411x7h$index',
  cid: 101 + index * 10,
  title: '合集视频 $index',
  ownerName: '课程作者',
  collection: collection,
  parts: [
    for (var p = 1; p <= 2; p++)
      VideoPart(
        pageNumber: p,
        cid: 100 + index * 10 + p,
        title: '练习 $p',
        duration: const Duration(minutes: 2),
      ),
  ],
);

/// 创建合集 A 的独立详情对象，模拟不同视频分别返回的合集资料。
VideoCollection _collectionA() => VideoCollection(
  id: 1,
  title: '六支练习视频',
  entries: [
    for (final video in _videos.take(6))
      VideoCollectionEntry(
        bvid: video.bvid,
        cid: video.cid,
        title: video.title,
        thumbnailUrl: '',
        duration: video.duration,
        publishedAt: DateTime(2025, 1, video.cid),
      ),
  ],
  totalCount: 6,
);

class _VideoDetails extends BilibiliVideoInfoService {
  final lookedUp = <String>[];
  final pending = <String, Completer<VideoPreview>>{};
  final autoplayVideos = <String, VideoPreview>{};

  /// 返回测试详情并记录查询顺序。
  @override
  Future<VideoPreview> lookupVideo(String input) async {
    lookedUp.add(input);
    return pending[input]?.future ??
        autoplayVideos[input] ??
        _videos.firstWhere((video) => video.bvid == input);
  }
}

class _CollectionQueueLibrary extends QueueLibrary {
  /// 让缓存确认在测试中可实际入队，避免依赖网络清晰度查询。
  @override
  Future<List<PreferredPlaybackQuality>> availableQualities(
    VideoPreview video,
    VideoPart part,
  ) async => [PreferredPlaybackQuality.p480];
}

/// 定位完整合集中的视频行。
Finder _row(int index) =>
    find.byKey(ValueKey('collection-sheet-${_videos[index].bvid}'));

/// 定位视频行多选时的复选框。
Finder _checkbox(int index) =>
    find.descendant(of: _row(index), matching: find.byType(Checkbox));

/// 定位完整合集中的单条学习清单入口。
Finder _addLearning(int index) =>
    find.byKey(Key('add-learning-collection-sheet-${_videos[index].bvid}'));

/// 定位多选的确认入口。
Finder get _save => find.byKey(const Key('player-collection-batch-save'));

/// 定位用于退出多选的按钮。
Finder get _cancel => find.byKey(const Key('cancel-collection-selection'));

/// 读取当前行的勾选状态。
bool? _checked(WidgetTester tester, int index) =>
    tester.widget<Checkbox>(_checkbox(index)).value;

/// 模拟长按复选框后滑动到另一行。
Future<void> _sweep(WidgetTester tester, int start, int end) async {
  final gesture = await tester.startGesture(tester.getCenter(_checkbox(start)));
  await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
  await gesture.moveTo(tester.getCenter(_checkbox(end)));
  await tester.pump();
  await gesture.up();
  await tester.pumpAndSettle();
}

class _Fixture {
  /// 用可注入的收藏服务搭建真实播放器入口。
  _Fixture({AppFavoritesService? favorites})
    : favorites = favorites ?? AppFavoritesService();

  final learning = LearningListService();
  final AppFavoritesService favorites;
  final details = _VideoDetails();
  final playback = AbPlayback();

  /// 打开真实播放器，允许在订阅查询挂起时停留在合集卡片。
  Future<void> open(
    WidgetTester tester, {
    BilibiliInteractionService? interactionService,
    OfflineDownloadQueue? downloadQueue,
    List<VideoPreview> autoplayNext = const [],
    bool openSheet = true,
    bool settle = true,
  }) async {
    await tester.binding.setSurfaceSize(const Size(430, 960));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final first = _video(0, collection: _collectionA());
    details.autoplayVideos.addEntries(
      autoplayNext.map((video) => MapEntry(video.bvid, video)),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(
          video: first,
          playbackService: playback,
          initialPartCid: autoplayNext.isEmpty ? null : first.parts.last.cid,
          playbackQueue: autoplayNext.isEmpty
              ? null
              : PlaybackQueue(
                  title: '测试连播',
                  items: [
                    for (final video in [first, ...autoplayNext])
                      PlaybackQueueItem(bvid: video.bvid, title: video.title),
                  ],
                ),
          learningListService: learning,
          appFavoritesService: favorites,
          bilibiliService: details,
          interactionService: interactionService,
          offlineVideoService: ReviewOfflineLibrary(),
          downloadQueue: downloadQueue,
          playerOverlayService: AbOverlay(),
        ),
      ),
    );
    if (settle) await tester.pumpAndSettle();
    final card = find.byKey(const Key('video-collection-card'));
    await tester.ensureVisible(card);
    if (settle) {
      await tester.pumpAndSettle();
    } else {
      await tester.pump();
    }
    if (openSheet) {
      await tester.tap(card);
      await tester.pumpAndSettle();
    }
  }

  /// 读取持久化原文，便于确认取消后没有写入。
  Future<String?> rawList() async =>
      (await SharedPreferences.getInstance()).getString(_storeKey);
}

/// 模拟指定收藏夹写入失败，其余收藏夹使用真实本地存储。
class _FailingFolderFavorites extends AppFavoritesService {
  String? unavailableFolderId;

  /// 让指定收藏夹返回写入失败，其他写入沿用收藏服务。
  @override
  Future<int?> addItems(String folderId, List<AppFavoriteItem> incoming) async {
    if (folderId == unavailableFolderId) return null;
    return super.addItems(folderId, incoming);
  }
}

/// 使用内存账号会话验证真实互动服务的请求和只读门禁。
class _CollectionAuth extends BilibiliAuthService {
  static const _cookie = 'SESSDATA=session; bili_jct=csrf-token';
  int mid = 42;
  int verifiedSessionCalls = 0;

  /// 返回与当前测试账号匹配的已验证会话。
  @override
  Future<T?> withVerifiedInteractionSession<T>(
    T Function(int mid, String cookieHeader, int generation, int revision)
    create,
  ) async {
    verifiedSessionCalls++;
    return create(
      mid,
      _cookie,
      accountMutationGeneration,
      CacheLifecycle.account.value,
    );
  }

  /// 写请求提交前使用同一份内存 Cookie 复核会话。
  @override
  Future<String> readCookieHeader() async => _cookie;
}

/// 检查合集入口正在同步、有进度指示且无法点击。
void _expectSubscriptionLoading(WidgetTester tester, Finder button) {
  expect(tester.widget<TextButton>(button).onPressed, isNull);
  expect(
    find.descendant(of: button, matching: find.text('同步中…')),
    findsOneWidget,
  );
  final spinner = find.descendant(
    of: button,
    matching: find.byType(CircularProgressIndicator),
  );
  expect(tester.widget<CircularProgressIndicator>(spinner).strokeWidth, 2);
}

/// 检查统一「添加到」弹窗的三个目标，再打开所选操作。
Future<void> _openDestination(
  WidgetTester tester,
  String target,
  int count,
) async {
  await tester.tap(_save);
  await tester.pumpAndSettle();
  final dialog = find.widgetWithText(Dialog, '添加到');
  expect(dialog, findsOneWidget);
  expect(
    find.descendant(of: dialog, matching: find.text('已选 $count 支视频')),
    findsOneWidget,
  );
  const destinations = {
    'save-destination-learning': '学习清单',
    'save-destination-favorites': '软件收藏夹',
    'save-destination-offlineCache': '批量缓存',
  };
  for (final destination in destinations.entries) {
    final button = find.descendant(
      of: dialog,
      matching: find.byKey(ValueKey(destination.key)),
    );
    expect(button, findsOneWidget);
    expect(
      find.descendant(of: button, matching: find.text(destination.value)),
      findsOneWidget,
    );
  }
  await tester.tap(find.byKey(ValueKey('save-destination-$target')));
  await tester.pumpAndSettle();
}

/// 在统一分 P 弹层选择新增任务的学科分组。
Future<void> _chooseLearningFolder(WidgetTester tester, String name) async {
  await tester.tap(find.byKey(const Key('add-learning-folder')));
  await tester.pumpAndSettle();
  await tester.tap(find.text(name).last);
  await tester.pumpAndSettle();
}

/// 定位统一收藏弹窗的确认按钮，兼容共享流程的收藏来源。
Finder get _confirmFavorite => find.descendant(
  of: find.byType(VideoFavoritesBatchDialog),
  matching: find.byType(FilledButton),
);

/// 验证合集入口的学习、收藏和账号操作。
void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  testWidgets('单条入口直接选分 P 和学科分组，保留已有进度并刷新标记', (tester) async {
    final f = _Fixture();
    final folder = (await f.learning.createFolder('数学')).folders.single;
    final original = const Duration(seconds: 27);
    await f.learning.addBatch([
      LearningPartSelection(
        _videos[0],
        _videos[0].parts[1],
        position: original,
      ),
    ]);
    await f.open(tester);
    expect(
      (tester.widget<IconButton>(_addLearning(0)).icon as Icon).icon,
      Icons.playlist_add_check_rounded,
    );
    expect((await f.learning.loadEntries()).single.position, original);
    await tester.tap(_addLearning(0));
    await tester.pumpAndSettle();

    expect(find.text('加入学习清单'), findsOneWidget);
    expect(find.text('当前 P'), findsOneWidget);
    expect(find.text('全部 P'), findsOneWidget);
    expect(find.text('清空选择'), findsOneWidget);
    await _chooseLearningFolder(tester, folder.name);
    await tester.tap(find.text('全部 P'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认加入'));
    await tester.pumpAndSettle();
    expect(find.text('已加入所选分 P，已有进度已保留。'), findsOneWidget);
    expect(f.details.lookedUp, isEmpty);

    final entries = await f.learning.loadEntries();
    expect(entries, hasLength(2));
    final byCid = {for (final entry in entries) entry.partCid: entry};
    expect(byCid[_videos[0].parts[1].cid]!.position, original);
    expect(byCid[_videos[0].parts[1].cid]!.folderId, isNull);
    expect(byCid[_videos[0].cid]!.folderId, folder.id);
    final playerLearning = find.byKey(
      const Key('current-video-learning-list-button'),
    );
    expect(tester.widget<PlayerLibraryAction>(playerLearning).selected, isTrue);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    final preview = find.byKey(
      Key('add-learning-player-collection-${_videos[0].bvid}'),
    );
    await tester.ensureVisible(preview);
    expect(
      (tester.widget<IconButton>(preview).icon as Icon).icon,
      Icons.playlist_add_check_rounded,
    );
    await tester.tap(preview);
    await tester.pumpAndSettle();
    expect(find.text('当前 P'), findsOneWidget);
    expect(find.text('确认加入'), findsOneWidget);
    await unmountAb(tester);
  });

  // 挂起未播放条目的详情，再点另一行，关掉分 P 弹层后重试。
  testWidgets('合集单条学习入口跨行互斥，关闭弹层后恢复', (tester) async {
    final f = _Fixture();
    final first = _videos[1];
    final second = _videos[2];
    final lookup = Completer<VideoPreview>();
    f.details.pending[first.bvid] = lookup;
    await f.open(tester);

    await tester.tap(_addLearning(1));
    await tester.pump();
    await tester.tap(_addLearning(2));
    await tester.pump();
    expect(f.details.lookedUp, [first.bvid]);
    expect(find.text('确认加入'), findsNothing);

    lookup.complete(first);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('learning-part-options')), findsOneWidget);
    expect(find.byType(BottomSheet, skipOffstage: false), findsNWidgets(2));
    await tester.tap(find.widgetWithText(TextButton, '取消'));
    await tester.pumpAndSettle();
    expect(find.text('确认加入'), findsNothing);

    await tester.tap(_addLearning(2));
    await tester.pumpAndSettle();
    expect(f.details.lookedUp, [first.bvid, second.bvid]);
    expect(find.text('确认加入'), findsOneWidget);
    await unmountAb(tester);
  });

  // 逐个打开真实保存目标，确认前切出原合集并切回来。
  for (final (target, confirmLabel, error) in [
    ('learning', '确认加入', '来源列表的规则或状态已变化'),
    ('favorites', null, '来源或筛选已变化'),
    ('offlineCache', '开始缓存', '视频选择已变化'),
  ]) {
    testWidgets('连播经过 A → B → A 后拦截 $target 的确认和重新提交', (tester) async {
      SharedPreferences.setMockInitialValues({
        'playback_preferences.mode': 'order',
      });
      final f = _Fixture();
      final folder = (await f.favorites.createFolder('测试收藏夹'))!;
      final library = _CollectionQueueLibrary();
      final queue = OfflineDownloadQueue(library: library);
      final next = _video(
        6,
        collection: const VideoCollection(id: 2, title: '另一合集', entries: []),
      );
      final back = _video(1, collection: _collectionA());
      await f.open(tester, autoplayNext: [next, back], downloadQueue: queue);
      expect(f.playback.currentCid, _videos.first.parts.last.cid);
      await tester.longPress(_row(0));
      await tester.pumpAndSettle();
      await tester.tap(_checkbox(1));
      await tester.pumpAndSettle();
      await _openDestination(tester, target, 2);
      final confirm = confirmLabel == null
          ? _confirmFavorite
          : find.widgetWithText(FilledButton, confirmLabel);
      if (target == 'favorites') {
        await tester.tap(find.text(folder.name));
        await tester.pumpAndSettle();
      }
      expect(tester.widget<FilledButton>(confirm).onPressed, isNotNull);

      f.playback.at(120, phase: PlaybackPhase.ended, playing: false);
      await tester.pumpAndSettle();
      expect(f.playback.currentCid, next.cid);
      f.playback.at(120, phase: PlaybackPhase.ended, playing: false);
      await tester.pumpAndSettle();
      expect(f.playback.currentCid, next.parts.last.cid);
      f.playback.at(120, phase: PlaybackPhase.ended, playing: false);
      await tester.pumpAndSettle();
      expect(f.playback.currentCid, back.cid);
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(find.textContaining(error), findsOneWidget);
      expect(await f.rawList(), isNull);
      expect(await f.favorites.loadItems(folder.id), isEmpty);
      expect(queue.tasks, isEmpty);
      expect(library.started, isEmpty);

      await tester.tap(find.widgetWithText(TextButton, '取消').last);
      await tester.pumpAndSettle();
      expect(_save, findsNothing);
      await tester.longPress(_row(0));
      await tester.pumpAndSettle();
      await tester.tap(_save);
      await tester.pumpAndSettle();
      expect(find.widgetWithText(Dialog, '添加到'), findsNothing);
      expect(_save, findsNothing);
      await unmountAb(tester);
      await queue.close();
    });
  }

  testWidgets('长按和工具栏均可多选，滑动和搜索保留勾选，取消后正常播放', (tester) async {
    final f = _Fixture();
    await f.learning.addVideo(_videos[4], part: _videos[4].initialPart);
    final before = await f.rawList();
    await f.open(tester);

    await tester.longPress(_row(1));
    await tester.pumpAndSettle();
    expect(find.text('已选 1/6'), findsOneWidget);
    expect(_checked(tester, 1), isTrue);
    expect(_checked(tester, 4), isFalse);
    await tester.tap(_row(0));
    await tester.pumpAndSettle();
    await _sweep(tester, 2, 4);
    expect(find.text('已选 5/6'), findsOneWidget);
    await _sweep(tester, 2, 3);
    expect(find.text('已选 3/6'), findsOneWidget);

    final search = find.byKey(const Key('collection-search-field'));
    await tester.enterText(search, _videos[4].title);
    await tester.pumpAndSettle();
    expect(_row(1), findsNothing);
    expect(_checked(tester, 4), isTrue);
    expect(find.text('已选 3/6'), findsOneWidget);
    await tester.enterText(search, '');
    await tester.pumpAndSettle();
    expect(_checked(tester, 0), isTrue);
    expect(_checked(tester, 1), isTrue);
    expect(_checked(tester, 2), isFalse);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(_cancel, findsNothing);
    expect(_row(1), findsOneWidget);

    await tester.tap(find.byKey(const Key('select-player-collection-videos')));
    await tester.pumpAndSettle();
    expect(find.text('已选 0/6'), findsOneWidget);
    expect(tester.widget<FilledButton>(_save).onPressed, isNull);
    await tester.tap(_checkbox(1));
    await tester.pumpAndSettle();
    await tester.tap(_cancel);
    await tester.pumpAndSettle();
    expect(await f.rawList(), before);
    expect(f.details.lookedUp, isEmpty);

    await tester.tap(_row(1));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('collection-sheet-list')), findsNothing);
    expect(f.playback.currentCid, _videos[1].cid);
    await unmountAb(tester);
  });

  testWidgets('从添加到批量选择分 P 和学科分组，同合集切播后按原顺序提交', (tester) async {
    SharedPreferences.setMockInitialValues({
      'playback_preferences.mode': 'order',
    });
    final f = _Fixture();
    final folder = (await f.learning.createFolder('实验课')).folders.single;
    final next = _video(1, collection: _collectionA());
    await f.open(tester, autoplayNext: [next]);
    await tester.longPress(_row(2));
    await tester.pumpAndSettle();
    await tester.tap(_checkbox(0));
    await tester.tap(find.byKey(const Key('collection-sort-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('最新发布').last);
    await tester.pumpAndSettle();
    expect(find.text('已选 2/6'), findsOneWidget);
    expect(_checked(tester, 2), isTrue);
    expect(_checked(tester, 0), isTrue);

    await _openDestination(tester, 'learning', 2);
    expect(find.text('确认加入'), findsOneWidget);
    final popup = find.byKey(const Key('learning-part-options'));
    expect(
      find.descendant(of: popup, matching: find.text(_videos[0].title)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: popup, matching: find.text(_videos[2].title)),
      findsOneWidget,
    );
    await _chooseLearningFolder(tester, folder.name);
    await tester.tap(find.text('全部 P'));
    await tester.pumpAndSettle();
    final secondParts = find.descendant(
      of: popup,
      matching: find.text('P2 练习 2'),
    );
    await tester.ensureVisible(secondParts.first);
    await tester.tap(secondParts.first);
    await tester.pumpAndSettle();
    f.playback.at(120, phase: PlaybackPhase.ended, playing: false);
    await tester.pumpAndSettle();
    expect(f.playback.currentCid, next.cid);
    await tester.tap(find.text('确认加入'));
    await tester.pumpAndSettle();

    expect(f.details.lookedUp, [_videos[0].bvid, _videos[2].bvid, next.bvid]);
    final entries = await f.learning.loadEntries();
    expect(entries.map((entry) => (entry.bvid, entry.partCid)).toSet(), {
      (_videos[0].bvid, _videos[0].cid),
      (_videos[2].bvid, _videos[2].cid),
      (_videos[2].bvid, _videos[2].parts[1].cid),
    });
    expect(entries.map((entry) => entry.folderId).toSet(), {folder.id});
    expect(_cancel, findsNothing);
    expect(
      (tester.widget<IconButton>(_addLearning(2)).icon as Icon).icon,
      Icons.playlist_add_check_rounded,
    );
    await unmountAb(tester);
  });

  testWidgets('从添加到批量加入软件收藏夹并刷新播放器收藏状态', (tester) async {
    final f = _Fixture();
    final folder = (await f.favorites.createFolder('合集中收藏'))!;
    await f.learning.addVideo(_videos[4], part: _videos[4].initialPart);
    final before = await f.rawList();
    await f.open(tester);
    final playerFavorite = find.byKey(
      const Key('current-video-app-favorite-button'),
    );
    expect(
      tester.widget<PlayerLibraryAction>(playerFavorite).selected,
      isFalse,
    );

    await tester.longPress(_row(0));
    await tester.pumpAndSettle();
    await _sweep(tester, 1, 2);
    await _openDestination(tester, 'favorites', 3);
    expect(find.byType(VideoFavoritesBatchDialog), findsOneWidget);
    await tester.tap(find.text(folder.name));
    await tester.pumpAndSettle();
    await tester.tap(_confirmFavorite);
    await tester.pumpAndSettle();

    final items = await f.favorites.loadItems(folder.id);
    expect(
      items.map((item) => item.bvid),
      _videos.take(3).map((video) => video.bvid),
    );
    expect(items.map((item) => item.ownerName).toSet(), {'课程作者'});
    expect(tester.widget<PlayerLibraryAction>(playerFavorite).selected, isTrue);
    expect(_cancel, findsNothing);
    expect(await f.rawList(), before);
    await unmountAb(tester);
  });

  testWidgets('部分收藏写入后取消，保留多选并刷新播放器收藏状态', (tester) async {
    final favorites = _FailingFolderFavorites();
    final f = _Fixture(favorites: favorites);
    final first = (await favorites.createFolder('可写收藏夹'))!;
    final second = (await favorites.createFolder('写入失败收藏夹'))!;
    favorites.unavailableFolderId = second.id;
    await f.open(tester);
    final playerFavorite = find.byKey(
      const Key('current-video-app-favorite-button'),
    );
    expect(
      tester.widget<PlayerLibraryAction>(playerFavorite).selected,
      isFalse,
    );

    await tester.longPress(_row(0));
    await tester.pumpAndSettle();
    await _openDestination(tester, 'favorites', 1);
    await tester.tap(find.text(first.name));
    await tester.tap(find.text(second.name));
    await tester.pumpAndSettle();
    await tester.tap(_confirmFavorite);
    await tester.pumpAndSettle();
    expect(find.textContaining('未全部完成'), findsOneWidget);
    expect(
      (await favorites.loadItems(first.id)).single.bvid,
      _videos.first.bvid,
    );
    expect(await favorites.loadItems(second.id), isEmpty);

    await tester.tap(
      find.descendant(
        of: find.byType(VideoFavoritesBatchDialog),
        matching: find.widgetWithText(TextButton, '取消'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(VideoFavoritesBatchDialog), findsNothing);
    expect(tester.widget<PlayerLibraryAction>(playerFavorite).selected, isTrue);
    expect(find.text('已选 1/6'), findsOneWidget);
    await unmountAb(tester);
  });

  testWidgets('只剩一条容量且有已完成任务时仍可从合集加入一项', (tester) async {
    const limit = LearningListService.maximumEntries;
    const active = limit - 1;
    const completed = 15;
    final f = _Fixture();
    final result = await f.learning.addBatch([
      for (var i = 0; i < active + completed; i++)
        LearningPartSelection(
          VideoPreview(
            bvid: 'BV1GJ411${1000 + i}',
            cid: _videos.first.cid,
            title: '已有任务 $i',
            ownerName: _videos.first.ownerName,
            parts: _videos.first.parts,
          ),
          _videos.first.initialPart,
          status: i < active ? null : LearningListStatus.completed,
        ),
    ]);
    expect(result.addedIds, hasLength(active + completed));
    await f.open(tester);
    await tester.longPress(_row(0));
    await tester.pumpAndSettle();
    await _openDestination(tester, 'learning', 1);
    expect(find.text('新增 1 · 剩余容量 1'), findsOneWidget);
    await tester.tap(find.text('确认加入'));
    await tester.pumpAndSettle();
    expect(_cancel, findsNothing);
    final entries = await f.learning.loadEntries();
    expect(entries, hasLength(limit + completed));
    expect(LearningListService.activeEntryCount(entries), limit);
    expect(entries.any((entry) => entry.bvid == _videos[0].bvid), isTrue);
    await unmountAb(tester);
  });

  testWidgets('卡片和面板同步 B 站订阅状态，账号只读时面板提示且不发写请求', (tester) async {
    final previousScope = CacheLifecycle.accountScope;
    CacheLifecycle.accountScope = 'mid:42';
    addTearDown(() => CacheLifecycle.accountScope = previousScope);
    final preferences = AppBehaviorPreferencesService();
    await preferences.saveAccountReadOnly(false);
    final reads = <(Uri, String?)>[];
    final writes = <(String, String?)>[];
    final service = BilibiliInteractionService(
      authService: _CollectionAuth(),
      request: (endpoint, {required cookieHeader, body}) async {
        if (body == null) {
          reads.add((endpoint, body));
          return _subscribedResponse;
        }
        writes.add((endpoint.path, Uri.splitQueryString(body)['season_id']));
        return const BilibiliInteractionResponse(
          statusCode: 200,
          body: '{"code":0}',
        );
      },
    );
    await _Fixture().open(
      tester,
      interactionService: service,
      openSheet: false,
    );
    final cardButton = find.byKey(_cardSubscriptionKey);
    final sheetButton = find.byKey(_sheetSubscriptionKey);
    expect(reads, [_collectionSubscriptionsRead(42)]);
    expect(
      find.descendant(of: cardButton, matching: find.text('已订阅合集')),
      findsOneWidget,
    );
    await tester.tap(cardButton);
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: cardButton, matching: find.text('订阅合集')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('video-collection-card')));
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: sheetButton, matching: find.text('订阅合集')),
      findsOneWidget,
    );

    await tester.tap(sheetButton);
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: sheetButton, matching: find.text('已订阅合集')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: cardButton, matching: find.text('已订阅合集')),
      findsOneWidget,
    );
    expect(writes, [
      ('/x/v3/fav/season/unfav', '1'),
      ('/x/v3/fav/season/fav', '1'),
    ]);

    await preferences.saveAccountReadOnly(true);
    await tester.tap(sheetButton);
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.textContaining('账号只读已开启'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: sheetButton, matching: find.text('已订阅合集')),
      findsOneWidget,
    );
    expect(writes, hasLength(2));
    await unmountAb(tester);
  });

  // 挂起两次读请求，验证同步期间两个入口都禁用，旧账号响应不会解除禁用。
  testWidgets('初始与换号同步期间合集订阅按钮禁用', (tester) async {
    final previousScope = CacheLifecycle.accountScope;
    CacheLifecycle.accountScope = 'mid:42';
    addTearDown(() => CacheLifecycle.accountScope = previousScope);
    final auth = _CollectionAuth();
    final first = Completer<BilibiliInteractionResponse>();
    final second = Completer<BilibiliInteractionResponse>();
    final requests = <(Uri, String?)>[];
    final service = BilibiliInteractionService(
      authService: auth,
      request: (endpoint, {required cookieHeader, body}) async {
        requests.add((endpoint, body));
        if (body != null) {
          return const BilibiliInteractionResponse(
            statusCode: 200,
            body: '{"code":0}',
          );
        }
        return auth.mid == 42 ? first.future : second.future;
      },
    );
    await _Fixture().open(
      tester,
      interactionService: service,
      openSheet: false,
      settle: false,
    );
    final cardButton = find.byKey(_cardSubscriptionKey);
    final sheetButton = find.byKey(_sheetSubscriptionKey);
    _expectSubscriptionLoading(tester, cardButton);
    await tester.tap(cardButton);
    await tester.tap(find.byKey(const Key('video-collection-card')));
    await tester.pump();
    // 等面板入场动画结束，订阅指示器仍在转动。
    await tester.pump(const Duration(milliseconds: 400));
    _expectSubscriptionLoading(tester, sheetButton);
    await tester.tap(sheetButton);
    expect(requests, [_collectionSubscriptionsRead(42)]);

    auth.mid = 43;
    await CacheLifecycle.setAccount(43);
    await tester.pump();
    _expectSubscriptionLoading(tester, cardButton);
    _expectSubscriptionLoading(tester, sheetButton);
    await tester.tap(sheetButton);
    first.complete(_subscribedResponse);
    await tester.pump();
    _expectSubscriptionLoading(tester, sheetButton);
    expect(requests, [
      _collectionSubscriptionsRead(42),
      _collectionSubscriptionsRead(43),
    ]);

    second.complete(_subscribedResponse);
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: sheetButton, matching: find.text('已订阅合集')),
      findsOneWidget,
    );
    await unmountAb(tester);
  });

  // 缺少订阅列表时，第一次点击只同步真实状态并提示需要再点一次。
  testWidgets('合集订阅状态未知时点击只重查状态', (tester) async {
    final previousScope = CacheLifecycle.accountScope;
    CacheLifecycle.accountScope = 'mid:42';
    addTearDown(() => CacheLifecycle.accountScope = previousScope);
    await AppBehaviorPreferencesService().saveAccountReadOnly(false);
    final requests = <(Uri, String?)>[];
    final service = BilibiliInteractionService(
      authService: _CollectionAuth(),
      request: (endpoint, {required cookieHeader, body}) async {
        requests.add((endpoint, body));
        return requests.length == 1
            ? _unknownSubscriptionResponse
            : _subscribedResponse;
      },
    );
    await _Fixture().open(tester, interactionService: service);
    final sheetButton = find.byKey(_sheetSubscriptionKey);
    expect(
      find.descendant(of: sheetButton, matching: find.text('订阅合集')),
      findsOneWidget,
    );
    await tester.tap(sheetButton);
    await tester.pumpAndSettle();
    expect(requests, [
      _collectionSubscriptionsRead(42),
      _collectionSubscriptionsRead(42),
    ]);
    expect(
      find.descendant(of: sheetButton, matching: find.text('已订阅合集')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text('订阅状态已同步，请再次点击操作'),
      ),
      findsOneWidget,
    );
    await unmountAb(tester);
  });

  // 在初次查询失败后清空请求记录，验证点击时连读请求也不会发出。
  testWidgets('合集订阅状态未知且账号只读时点击不发 HTTP 请求', (tester) async {
    final previousScope = CacheLifecycle.accountScope;
    CacheLifecycle.accountScope = 'mid:42';
    addTearDown(() => CacheLifecycle.accountScope = previousScope);
    await AppBehaviorPreferencesService().saveAccountReadOnly(true);
    final auth = _CollectionAuth();
    final requests = <(Uri, String?)>[];
    final service = BilibiliInteractionService(
      authService: auth,
      request: (endpoint, {required cookieHeader, body}) async {
        requests.add((endpoint, body));
        return _unknownSubscriptionResponse;
      },
    );
    await _Fixture().open(tester, interactionService: service);
    expect(requests, [_collectionSubscriptionsRead(42)]);
    final sessionCallsBeforeTap = auth.verifiedSessionCalls;
    requests.clear();
    await tester.tap(find.byKey(_sheetSubscriptionKey));
    await tester.pumpAndSettle();
    expect(requests, isEmpty);
    expect(auth.verifiedSessionCalls, sessionCallsBeforeTap);
    expect(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.textContaining('账号只读已开启'),
      ),
      findsOneWidget,
    );
    await unmountAb(tester);
  });
}
