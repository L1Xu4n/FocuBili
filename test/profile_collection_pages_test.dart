import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:focubili/features/profile/subscribed_collections_page.dart';
import 'package:focubili/features/profile/collection_detail_page.dart';
import 'package:focubili/features/profile/user_profile_page.dart';
import 'package:focubili/models/account_collection.dart';
import 'package:focubili/models/public_profile.dart';
import 'package:focubili/services/subscription_service.dart';
import 'package:focubili/models/video_preview.dart';
import 'package:focubili/models/watch_history_entry.dart';
import 'package:focubili/services/app_behavior_preferences_service.dart';
import 'package:focubili/services/bilibili_account_data_service.dart';
import 'package:focubili/services/bilibili_auth_service.dart';
import 'package:focubili/services/bilibili_interaction_service.dart';
import 'package:focubili/services/bilibili_public_content_service.dart';
import 'package:focubili/services/bilibili_service.dart';
import 'package:focubili/services/cache_lifecycle.dart';
import 'package:focubili/services/learning_list_service.dart';
import 'package:focubili/services/watch_history_service.dart';

/// 为主页和合集组件测试提供固定公开内容，不访问网络。
class _FakePublicContentService implements BilibiliPublicContentService {
  int videoRequests = 0;
  int articleRequests = 0;
  int collectionRequests = 0;

  /// 返回固定 UP 主资料。
  @override
  Future<CreatorProfile> loadProfile(int mid) async {
    return CreatorProfile(
      mid: mid,
      name: '测试UP主',
      avatarUrl: '',
      sign:
          '这是一段用于验证展开行为的超长主页简介，包含课程方向、更新计划、资料说明和更多不能被静默隐藏的文字。'
          '这里继续补充课程适合人群、每周更新时间、配套练习获取方式、常见问题和联系说明，保证简介在手机宽度下真实超过两行。',
      officialDescription: '官方认证',
      followingCount: 12,
      followerCount: 34567,
      likeCount: 89000,
    );
  }

  /// 返回一篇固定专栏。
  @override
  Future<CreatorContentPage<CreatorArticle>> loadArticles(
    int mid, {
    int page = 1,
  }) async {
    articleRequests++;
    return CreatorContentPage<CreatorArticle>(
      items: const <CreatorArticle>[
        CreatorArticle(id: 88, title: '测试专栏', summary: '专栏摘要', coverUrl: ''),
      ],
      page: page,
      hasMore: false,
    );
  }

  /// 返回一个固定 UGC 合集。
  @override
  Future<CreatorContentPage<CreatorCollection>> loadCollections(
    int mid, {
    int page = 1,
  }) async {
    collectionRequests++;
    return CreatorContentPage<CreatorCollection>(
      items: <CreatorCollection>[
        CreatorCollection(
          id: 900,
          ownerMid: mid,
          title: '测试合集',
          coverUrl: '',
          description: '多支独立视频',
          totalCount: 2,
          previewVideos: const <CreatorVideo>[],
        ),
      ],
      page: page,
      hasMore: false,
    );
  }

  /// 返回合集中的两支固定独立视频，供平板双列详情测试使用。
  @override
  Future<CreatorContentPage<CreatorVideo>> loadCollectionVideos(
    int ownerMid,
    int collectionId, {
    int page = 1,
  }) async {
    return CreatorContentPage<CreatorVideo>(
      items: const <CreatorVideo>[
        CreatorVideo(
          bvid: 'BV1GJ411x7h7',
          title: '合集中的独立视频',
          coverUrl: '',
          duration: Duration(minutes: 2),
        ),
        CreatorVideo(
          bvid: 'BV1Q541167Qg',
          title: '合集中的第二支视频',
          coverUrl: '',
          duration: Duration(minutes: 3),
        ),
      ],
      page: page,
      hasMore: false,
      totalCount: 2,
    );
  }

  /// 返回多支固定公开投稿，让组件测试可以验证长列表和折叠资料头。
  @override
  Future<CreatorContentPage<CreatorVideo>> loadVideos(
    int mid, {
    int page = 1,
    String keyword = '',
    CreatorVideoOrder order = CreatorVideoOrder.latest,
  }) async {
    videoRequests++;
    return CreatorContentPage<CreatorVideo>(
      items: List<CreatorVideo>.generate(
        8,
        (int index) => CreatorVideo(
          bvid: index == 0 ? 'BV1GJ411x7h7' : 'BV1GJ411x7${index + 1}',
          title: index == 0 ? '测试投稿' : '测试投稿 ${index + 1}',
          coverUrl: '',
          duration: Duration(minutes: index + 2),
          partCount: index == 0 ? 748 : 1,
          stats: VideoStats(
            viewCount: (index + 1) * 1000,
            danmakuCount: index * 10,
          ),
        ),
      ),
      page: page,
      hasMore: false,
      totalCount: 8,
    );
  }
}

class _LocateUploadService extends _FakePublicContentService {
  static const currentBvid = 'BV1GJ411x7h7';
  final calls = <(int, String)>[];
  final Completer<void>? waitForPageTwo;
  final bool includeCurrent;
  final int lastPage;

  _LocateUploadService({
    this.waitForPageTwo,
    this.includeCurrent = true,
    this.lastPage = 3,
  });

  @override
  Future<CreatorContentPage<CreatorVideo>> loadVideos(
    int mid, {
    int page = 1,
    String keyword = '',
    CreatorVideoOrder order = CreatorVideoOrder.latest,
  }) async {
    calls.add((page, keyword));
    if (page == 2) await waitForPageTwo?.future;
    return CreatorContentPage<CreatorVideo>(
      items: [
        for (var i = 0; i < 20; i++)
          CreatorVideo(
            bvid: includeCurrent && page == 3 && i == 14 && keyword.isEmpty
                ? currentBvid
                : 'BVfake${page}index$i',
            title: i.isEven
                ? '第$page页的简短投稿 $i'
                : '用于测试不同行高的两行投稿标题。用于测试不同行高的两行投稿标题。$i',
            coverUrl: '',
            duration: const Duration(minutes: 3),
            ownerMid: mid,
            partCount: 2,
          ),
      ],
      page: page,
      hasMore: page < lastPage,
    );
  }
}

/// 为订阅页面返回固定 UGC 合集，不读取真实 Cookie。
class _FakeSubscribedAccountService extends BilibiliAccountDataService {
  bool hasSubscription = true;
  final requestedPages = <int>[];

  /// 记录页码，并按测试指定的订阅状态返回合集。
  @override
  Future<AccountDataPage<SubscribedCollection>> loadSubscribedCollections({
    int page = 1,
  }) async {
    requestedPages.add(page);
    return AccountDataPage<SubscribedCollection>.success(
      items: <SubscribedCollection>[
        if (hasSubscription)
          const SubscribedCollection(
            id: 900,
            title: '我的测试订阅',
            coverUrl: '',
            description: '合集简介',
            ownerMid: 7,
            ownerName: '测试UP主',
            ownerAvatarUrl: '',
            videoCount: 2,
            viewCount: 100,
          ),
      ],
      page: page,
      hasMore: false,
      totalCount: hasSubscription ? 1 : 0,
    );
  }
}

/// 记录每次请求的账号和页码，让测试决定每次请求的完成顺序。
class _PendingSubscribedAccountService extends BilibiliAccountDataService {
  final requests = <(String, int)>[];
  final responses = <Completer<AccountDataPage<SubscribedCollection>>>[];

  /// 挂起页面读取，直到测试提供结果或异常。
  @override
  Future<AccountDataPage<SubscribedCollection>> loadSubscribedCollections({
    int page = 1,
  }) {
    requests.add((CacheLifecycle.accountScope, page));
    final response = Completer<AccountDataPage<SubscribedCollection>>();
    responses.add(response);
    return response.future;
  }
}

/// 提供视频详情服务接口的无网络测试替身。
class _FakeVideoService implements BilibiliService {
  /// 返回默认视频详情。
  @override
  Future<VideoPreview> lookupVideo(String input) async {
    return VideoPreview.placeholder();
  }

  /// 组件测试不使用搜索，因此返回空页。
  @override
  Future<VideoSearchPage> searchVideos(
    String keyword, {
    int page = 1,
    VideoSearchFilter filter = const VideoSearchFilter(),
  }) async {
    return VideoSearchPage(
      results: const <VideoSearchResult>[],
      page: page,
      totalPages: page,
    );
  }

  /// 组件测试不使用候选词，因此返回空列表。
  @override
  Future<List<String>> suggestKeywords(String input) async {
    return const <String>[];
  }
}

/// 返回缺少列表集数的投稿，用于验证页面会继续查询真实视频详情。
class _MissingPartCountPublicContentService extends _FakePublicContentService {
  /// 返回一支标题中也没有集数文字的多P投稿卡片。
  @override
  Future<CreatorContentPage<CreatorVideo>> loadVideos(
    int mid, {
    int page = 1,
    String keyword = '',
    CreatorVideoOrder order = CreatorVideoOrder.latest,
  }) async {
    return const CreatorContentPage<CreatorVideo>(
      items: <CreatorVideo>[
        CreatorVideo(
          bvid: 'BV1GJ411x7h7',
          title: '标题没有写集数的教程',
          coverUrl: '',
          duration: Duration(minutes: 10),
        ),
      ],
      page: 1,
      hasMore: false,
      totalCount: 1,
    );
  }
}

/// 为缺失集数的投稿返回三个真实分P，并记录详情查询次数。
class _PartCountFallbackVideoService extends _FakeVideoService {
  int lookupRequests = 0;

  /// 返回三P视频详情，让投稿页面可以补出“3集”角标。
  @override
  Future<VideoPreview> lookupVideo(String input) async {
    lookupRequests += 1;
    return const VideoPreview(
      bvid: 'BV1GJ411x7h7',
      cid: 1,
      title: '标题没有写集数的教程',
      ownerName: '测试UP主',
      parts: <VideoPart>[
        VideoPart(
          pageNumber: 1,
          cid: 1,
          title: '第一P',
          duration: Duration(minutes: 3),
        ),
        VideoPart(
          pageNumber: 2,
          cid: 2,
          title: '第二P',
          duration: Duration(minutes: 3),
        ),
        VideoPart(
          pageNumber: 3,
          cid: 3,
          title: '第三P',
          duration: Duration(minutes: 4),
        ),
      ],
    );
  }
}

/// 提供可切换的关注状态，让主页按钮测试不访问真实账号接口。
class _FakeInteractionService extends BilibiliInteractionService {
  bool following = false;
  int writeRequests = 0;

  /// 返回测试内存中的当前关注状态。
  @override
  Future<bool> loadFollowingState(int mid) async => following;

  /// 记录关注写操作并同步测试内存状态。
  @override
  Future<void> setFollowing({required int mid, required bool following}) async {
    writeRequests += 1;
    this.following = following;
  }
}

/// 模拟 B 站合集订阅服务并记录详情页提交的操作。
class _FakeCollectionInteractionService extends BilibiliInteractionService {
  /// 设定 B 站订阅状态，也可按测试需要延迟查询返回。
  _FakeCollectionInteractionService({
    required this.subscribed,
    this.pendingRead,
  });

  bool subscribed;
  Future<bool>? pendingRead;
  final reads = <int>[];
  final writes = <(int, bool)>[];

  /// 记录查询的合集编号，并按测试指定的时机返回订阅状态。
  @override
  Future<bool> loadCollectionSubscribedState(int seasonId) {
    reads.add(seasonId);
    return pendingRead ?? Future.value(subscribed);
  }

  /// 记录同步请求并更新测试账号的订阅状态。
  @override
  Future<void> setCollectionSubscribed({
    required int seasonId,
    required bool subscribe,
  }) async {
    writes.add((seasonId, subscribe));
    subscribed = subscribe;
  }
}

/// 为真实互动服务提供内存会话，避免只读门禁测试访问真实账号。
class _CollectionTestAuthService extends BilibiliAuthService {
  /// 返回与账号作用域匹配的测试会话。
  @override
  Future<T?> withVerifiedInteractionSession<T>(
    T Function(int mid, String cookieHeader, int generation, int revision)
    create,
  ) async {
    await CacheLifecycle.setAccount(42);
    return create(
      42,
      'SESSDATA=session; bili_jct=csrf-token',
      accountMutationGeneration,
      CacheLifecycle.account.value,
    );
  }
}

/// 创建使用 Material 主题的测试宿主。
Widget _host(Widget child) {
  return MaterialApp(home: child);
}

/// 验证用户主页和订阅合集页面的核心导航与信息架构。
void main() {
  /// 用户主页的账号读取使用空内存容器，不访问 Windows 系统凭据。
  setUp(() {
    FlutterSecureStorage.setMockInitialValues(<String, String>{});
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  /// 模拟平台登录事件，让后台账号监听器在正常异步环境中读取测试凭据。
  Future<void> switchAccount(WidgetTester tester, int? mid) async {
    await tester.runAsync(() => CacheLifecycle.setAccount(mid));
  }

  const locate = Key('creator-locate-current-video');
  const playingRow = Key('creator-video-${_LocateUploadService.currentBvid}');
  final collectionSubscribe = find.byKey(
    const Key('collection-bilibili-subscribe-button'),
  );

  /// 创建使用固定合集数据且可注入互动服务与订阅初始状态的详情页。
  Widget collectionDetail(
    BilibiliInteractionService? service, {
    bool? initialSubscribed,
    int? initialSubscribedAccountRevision,
    ValueChanged<bool>? onSubscriptionChanged,
  }) => _host(
    CollectionDetailPage(
      collection: const CreatorCollection(
        id: 900,
        ownerMid: 7,
        title: '测试合集',
        coverUrl: '',
        description: '',
        totalCount: 2,
        previewVideos: [],
      ),
      publicContentService: _FakePublicContentService(),
      videoService: _FakeVideoService(),
      interactionService: service,
      initialSubscribed: initialSubscribed,
      initialSubscribedAccountRevision: initialSubscribedAccountRevision,
      onBilibiliSubscriptionChanged: onSubscriptionChanged,
    ),
  );

  Widget locatePage(
    _LocateUploadService service, {
    ({int ownerMid, String bvid, int accountRevision})? playback,
  }) => _host(
    UserProfilePage(
      mid: 7,
      currentPlayback: playback,
      publicContentService: service,
      videoService: _FakeVideoService(),
    ),
  );

  ({int ownerMid, String bvid, int accountRevision}) playback({
    int ownerMid = 7,
  }) => (
    ownerMid: ownerMid,
    bvid: _LocateUploadService.currentBvid,
    accountRevision: CacheLifecycle.account.value,
  );

  testWidgets('定位按钮只在当前播放视频所属的 UP 主页出现', (tester) async {
    final service = _LocateUploadService();
    await tester.pumpWidget(locatePage(service));
    await tester.pumpAndSettle();
    expect(find.byKey(locate), findsNothing);
    await tester.pumpWidget(
      locatePage(service, playback: playback(ownerMid: 8)),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(locate), findsNothing);
    await tester.pumpWidget(locatePage(service, playback: playback()));
    await tester.pumpAndSettle();
    expect(find.byKey(locate), findsOneWidget);
  });

  for (final size in [const Size(390, 790), const Size(1024, 800)]) {
    testWidgets('定位到第 3 页的准确投稿并短暂高亮（${size.width}）', (tester) async {
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final service = _LocateUploadService();
      await tester.pumpWidget(locatePage(service, playback: playback()));
      await tester.pumpAndSettle();

      expect(find.byKey(playingRow), findsNothing);
      await tester.tap(find.byKey(locate));
      await tester.pumpAndSettle(const Duration(milliseconds: 30));

      final row = find.byKey(playingRow);
      expect(row.hitTestable(), findsOneWidget);
      expect(service.calls, [(1, ''), (2, ''), (3, '')]);
      Color? rowColor() => tester
          .widget<Material>(
            find.ancestor(of: row, matching: find.byType(Material)).first,
          )
          .color;
      expect(rowColor(), isNot(Colors.transparent));
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(rowColor(), Colors.transparent);
    });
  }

  testWidgets('投稿搜索过滤掉当前视频时，定位可恢复全部投稿', (tester) async {
    final service = _LocateUploadService();
    await tester.pumpWidget(locatePage(service, playback: playback()));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('搜索投稿'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('creator-video-search')),
      '排除当前投稿',
    );
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(service.calls.last, (1, '排除当前投稿'));

    await tester.tap(find.byKey(locate));
    await tester.pumpAndSettle(const Duration(milliseconds: 30));
    expect(find.byKey(playingRow).hitTestable(), findsOneWidget);
    expect(service.calls.toSet(), {(1, ''), (1, '排除当前投稿'), (2, ''), (3, '')});
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
  });

  testWidgets('无法找到播放视频时不会滚到其他投稿或无限翻页', (tester) async {
    final service = _LocateUploadService(includeCurrent: false, lastPage: 30);
    await tester.pumpWidget(locatePage(service, playback: playback()));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(locate));
    await tester.pumpAndSettle();

    expect(service.calls, [for (var page = 1; page <= 11; page++) (page, '')]);
    expect(find.text('暂未找到当前视频，可继续定位'), findsOneWidget);
    expect(find.byKey(playingRow), findsNothing);
    expect(
      find.byKey(const Key('creator-video-BVfake1index0')).hitTestable(),
      findsOneWidget,
    );
  });

  testWidgets('切换账号后忽略定位中的旧分页', (tester) async {
    final pageTwo = Completer<void>();
    final service = _LocateUploadService(waitForPageTwo: pageTwo);
    await tester.pumpWidget(locatePage(service, playback: playback()));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(locate));
    await tester.pump();
    expect(service.calls.last, (2, ''));

    CacheLifecycle.accountChanged();
    await tester.pumpAndSettle();
    pageTwo.complete();
    await tester.pumpAndSettle();
    expect(find.byKey(locate), findsNothing);
    expect(service.calls, [(1, ''), (2, ''), (1, '')]);
    expect(find.byKey(playingRow), findsNothing);
  });

  /// 验证用户主页只有投稿、专栏和合集标签，不出现消息入口。
  testWidgets('用户主页显示投稿专栏合集且不显示消息', (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(450, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final content = _FakePublicContentService();
    await tester.pumpWidget(
      _host(
        UserProfilePage(
          mid: 7,
          publicContentService: content,
          videoService: _FakeVideoService(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('测试UP主'), findsWidgets);
    expect(find.text('认证：官方认证'), findsOneWidget);
    expect(find.byKey(const Key('creator-certification')), findsOneWidget);
    final Finder profileSign = find.byKey(const Key('creator-profile-sign'));
    expect(tester.widget<Text>(profileSign).maxLines, 2);
    expect(find.text('展开简介'), findsOneWidget);
    final AppBar compactAppBar = tester.widget<AppBar>(
      find.byKey(const Key('creator-profile-app-bar')),
    );
    expect(compactAppBar.title, isNull);
    expect(
      tester.getSize(find.byKey(const Key('creator-profile-header'))).height,
      lessThan(380),
    );
    await tester.tap(find.byKey(const Key('toggle-creator-profile-sign')));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(profileSign).maxLines, isNull);
    expect(find.text('收起简介'), findsOneWidget);
    await tester.tap(find.byKey(const Key('toggle-creator-profile-sign')));
    await tester.pumpAndSettle();
    expect(find.text('投稿'), findsOneWidget);
    expect(find.text('专栏'), findsOneWidget);
    expect(find.text('合集'), findsOneWidget);
    expect(find.text('发消息'), findsNothing);
    expect(find.text('测试投稿'), findsOneWidget);
    expect(find.text('748集'), findsOneWidget);

    await tester.tap(find.text('专栏'));
    await tester.pumpAndSettle();
    expect(find.text('测试专栏'), findsOneWidget);

    await tester.tap(find.text('合集'));
    await tester.pumpAndSettle();
    expect(find.text('测试合集'), findsOneWidget);
    for (final tab in ['投稿', '专栏', '合集']) {
      await tester.tap(find.text(tab));
      await tester.pumpAndSettle();
    }
    expect(
      [
        content.videoRequests,
        content.articleRequests,
        content.collectionRequests,
      ],
      [1, 1, 1],
    );
  });

  /// 验证主页关注按钮调用真实服务边界，并在成功后显示已关注。
  testWidgets('UP主页支持关注和取消关注', (WidgetTester tester) async {
    final _FakeInteractionService interactionService =
        _FakeInteractionService();
    await tester.binding.setSurfaceSize(const Size(450, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      _host(
        UserProfilePage(
          mid: 7,
          publicContentService: _FakePublicContentService(),
          interactionService: interactionService,
          videoService: _FakeVideoService(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('关注'), findsWidgets);
    await tester.tap(find.byKey(const Key('creator-follow-button')));
    await tester.pumpAndSettle();

    expect(interactionService.writeRequests, 1);
    expect(interactionService.following, isTrue);
    expect(find.text('已关注'), findsOneWidget);
  });

  /// 验证本机看过的投稿会在封面显示“上次看过”和最近进度。
  testWidgets('UP主页投稿封面显示本机观看记录', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final SharedPreferences preferences = await SharedPreferences.getInstance();
    final WatchHistoryService historyService = WatchHistoryService(
      preferencesLoader: () async => preferences,
    );
    await historyService.record(
      WatchHistoryEntry(
        bvid: 'BV1GJ411x7h7',
        title: '测试投稿',
        ownerName: '测试UP主',
        lastPartTitle: '第一P',
        lastPartPageNumber: 1,
        watchedAt: DateTime(2026, 7, 16),
        lastPosition: const Duration(minutes: 1, seconds: 23),
      ),
    );

    await tester.pumpWidget(
      _host(
        UserProfilePage(
          mid: 7,
          publicContentService: _FakePublicContentService(),
          videoService: _FakeVideoService(),
          watchHistoryService: historyService,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('上次看过 1:23'), findsOneWidget);
  });

  /// 验证投稿卡片只显示可切换图标，并能加入和确认取消学习清单。
  testWidgets('UP主页投稿明确选择P，重复加入保留任务', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final SharedPreferences preferences = await SharedPreferences.getInstance();
    final LearningListService learningListService = LearningListService(
      preferencesLoader: () async => preferences,
      watchHistoryService: WatchHistoryService(
        preferencesLoader: () async => preferences,
      ),
    );
    await tester.pumpWidget(
      _host(
        UserProfilePage(
          mid: 7,
          publicContentService: _FakePublicContentService(),
          videoService: _FakeVideoService(),
          learningListService: learningListService,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('加入学习清单'), findsNothing);
    expect(find.byTooltip('更多操作：测试投稿'), findsOneWidget);
    expect(find.byIcon(Icons.more_vert_rounded), findsNothing);
    await tester.tap(find.byKey(const Key('add-creator-video-BV1GJ411x7h7')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('加入学习清单'));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(FilledButton, '确认加入'));
    await tester.pumpAndSettle();
    expect(await learningListService.loadEntries(), hasLength(1));
    expect(find.textContaining('已加入所选分 P'), findsOneWidget);
    expect(find.byIcon(Icons.more_horiz_rounded), findsWidgets);

    await tester.tap(find.byKey(const Key('add-creator-video-BV1GJ411x7h7')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('学习清单 · 选择更多分 P'));
    await tester.pumpAndSettle();
    expect(
      find.text('新增 0 · 剩余容量 ${LearningListService.maximumEntries - 1}'),
      findsOneWidget,
    );
    expect(find.textContaining('已存在'), findsNothing);
    final part = VideoPreview.placeholder().initialPart;
    final checkbox = find.descendant(
      of: find.widgetWithText(ListTile, 'P${part.pageNumber} ${part.title}'),
      matching: find.byType(Checkbox),
    );
    expect(tester.widget<Checkbox>(checkbox).value, isTrue);
    await tester.tap(find.widgetWithText(FilledButton, '确认加入'));
    await tester.pumpAndSettle();

    expect(await learningListService.loadEntries(), hasLength(1));
    await tester.tap(find.byKey(const Key('add-creator-video-BV1GJ411x7h7')));
    await tester.pumpAndSettle();
    expect(find.text('学习清单 · 选择更多分 P'), findsOneWidget);
  });

  /// 验证合集条目右侧播放图标被学习清单图标替换，并支持再次点击取消。
  testWidgets('合集详情明确选择P，取消面板不修改任务', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final SharedPreferences preferences = await SharedPreferences.getInstance();
    final LearningListService learningListService = LearningListService(
      preferencesLoader: () async => preferences,
      watchHistoryService: WatchHistoryService(
        preferencesLoader: () async => preferences,
      ),
    );
    await tester.pumpWidget(
      _host(
        CollectionDetailPage(
          collection: const CreatorCollection(
            id: 900,
            ownerMid: 7,
            title: '测试合集',
            coverUrl: '',
            description: '多支独立视频',
            totalCount: 2,
            previewVideos: <CreatorVideo>[],
          ),
          publicContentService: _FakePublicContentService(),
          videoService: _FakeVideoService(),
          learningListService: learningListService,
        ),
      ),
    );
    await tester.pumpAndSettle();

    final Finder firstTile = find.byKey(
      const Key('collection-video-BV1GJ411x7h7'),
    );
    expect(
      find.descendant(
        of: firstTile,
        matching: find.byIcon(Icons.play_arrow_rounded),
      ),
      findsNothing,
    );
    await tester.tap(
      find.byKey(const Key('add-learning-collection-BV1GJ411x7h7')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '确认加入'));
    await tester.pumpAndSettle();
    expect(await learningListService.loadEntries(), hasLength(1));
    expect(
      find.descendant(
        of: firstTile,
        matching: find.byIcon(Icons.playlist_add_check_rounded),
      ),
      findsOneWidget,
    );

    await tester.tap(
      find.byKey(const Key('add-learning-collection-BV1GJ411x7h7')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, '取消'));
    await tester.pumpAndSettle();
    expect(await learningListService.loadEntries(), hasLength(1));
  });

  /// 验证投稿接口和标题都没有集数时，页面会从完整详情补出真实分P数。
  testWidgets('UP主页为缺失集数的投稿补查真实分P', (WidgetTester tester) async {
    final _PartCountFallbackVideoService videoService =
        _PartCountFallbackVideoService();
    await tester.pumpWidget(
      _host(
        UserProfilePage(
          mid: 7,
          publicContentService: _MissingPartCountPublicContentService(),
          videoService: videoService,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('3集'), findsOneWidget);
    expect(videoService.lookupRequests, 1);
  });

  /// 验证上滑投稿列表会带动资料头收起，并保持封面在标题左侧的横向视频布局。
  testWidgets('UP主页上滑收起资料头并使用横向视频列表', (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(450, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      _host(
        UserProfilePage(
          mid: 7,
          publicContentService: _FakePublicContentService(),
          videoService: _FakeVideoService(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final Finder header = find.byKey(const Key('creator-profile-header'));
    final Finder thumbnail = find.byKey(
      const Key('creator-video-thumbnail-BV1GJ411x7h7'),
    );
    final Finder title = find.byKey(
      const Key('creator-video-title-BV1GJ411x7h7'),
    );
    final NestedScrollViewState scrollState = tester
        .state<NestedScrollViewState>(
          find.byKey(const Key('creator-profile-scroll')),
        );
    expect(header, findsOneWidget);
    expect(scrollState.outerController.offset, 0);
    expect(
      tester.getRect(thumbnail).right,
      lessThan(tester.getRect(title).left),
    );

    await tester.drag(
      find.byKey(const Key('creator-video-list')),
      const Offset(0, -420),
    );
    await tester.pumpAndSettle();

    expect(scrollState.outerController.offset, greaterThan(0));
    expect(find.byKey(const Key('creator-profile-app-bar')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  /// 验证宽窗口资料头横向展开、投稿使用双列，合集网格增加列数。
  testWidgets('UP主页宽窗口使用横向资料头和高密度内容区', (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1200, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      _host(
        UserProfilePage(
          mid: 7,
          publicContentService: _FakePublicContentService(),
          videoService: _FakeVideoService(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final Finder firstVideo = find.byKey(
      const Key('creator-video-BV1GJ411x7h7'),
    );
    final Finder secondVideo = find.byKey(
      const Key('creator-video-BV1GJ411x72'),
    );
    expect(
      find.byKey(const Key('creator-profile-wide-header')),
      findsOneWidget,
    );
    expect(find.byKey(const Key('creator-profile-wide-stats')), findsOneWidget);
    expect(tester.getRect(firstVideo).top, tester.getRect(secondVideo).top);
    expect(
      tester.getRect(secondVideo).left,
      greaterThan(tester.getRect(firstVideo).right),
    );

    await tester.tap(find.text('合集'));
    await tester.pumpAndSettle();
    final GridView collectionGrid = tester.widget<GridView>(
      find.byKey(const Key('creator-collection-grid')),
    );
    final SliverGridDelegateWithFixedCrossAxisCount delegate =
        collectionGrid.gridDelegate
            as SliverGridDelegateWithFixedCrossAxisCount;
    expect(delegate.crossAxisCount, 4);
    expect(tester.takeException(), isNull);
  });

  /// 验证“我的订阅”可进入详情，且详情内容在平板上按两列排列。
  testWidgets('我的订阅详情在平板使用双列', (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1000, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      _host(
        SubscribedCollectionsPage(
          accountDataService: _FakeSubscribedAccountService(),
          publicContentService: _FakePublicContentService(),
          videoService: _FakeVideoService(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('我的订阅'), findsOneWidget);
    expect(find.text('我的测试订阅'), findsOneWidget);
    expect(find.textContaining('2 支视频'), findsOneWidget);

    await tester.tap(find.text('我的测试订阅'));
    await tester.pumpAndSettle();
    expect(find.text('合集中的独立视频'), findsOneWidget);
    expect(find.text('合集中的第二支视频'), findsOneWidget);
    final Rect firstVideo = tester.getRect(
      find.byKey(const Key('collection-video-BV1GJ411x7h7')),
    );
    final Rect secondVideo = tester.getRect(
      find.byKey(const Key('collection-video-BV1Q541167Qg')),
    );
    expect(firstVideo.top, secondVideo.top);
    expect(secondVideo.left, greaterThan(firstVideo.right));
  });

  /// 验证换号时列表立即清空，旧分页和刷新均无法污染新账号。
  testWidgets('我的订阅换号后重载并丢弃旧账号的分页和刷新', (tester) async {
    final previousScope = CacheLifecycle.accountScope;
    addTearDown(() => CacheLifecycle.accountScope = previousScope);
    await switchAccount(tester, 41);
    final accountData = _PendingSubscribedAccountService();

    /// 构造一条可以识别账号来源的订阅合集。
    SubscribedCollection collection(int id, String title) =>
        SubscribedCollection(
          id: id,
          title: title,
          coverUrl: '',
          description: '',
          ownerMid: 7,
          ownerName: '测试UP主',
          ownerAvatarUrl: '',
          videoCount: 2,
          viewCount: 100,
        );

    await tester.pumpWidget(
      _host(SubscribedCollectionsPage(accountDataService: accountData)),
    );
    accountData.responses.single.complete(
      AccountDataPage<SubscribedCollection>.success(
        items: [for (var id = 1; id <= 12; id++) collection(id, 'A 合集 $id')],
        page: 1,
        hasMore: true,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('A 合集 1'), findsOneWidget);

    final list = find.byKey(const Key('subscribed-collections-list'));
    await tester.drag(list, const Offset(0, -1200));
    await tester.pump();
    expect(accountData.requests, [('mid:41', 1), ('mid:41', 2)]);
    await tester.tap(find.byTooltip('刷新订阅合集'));
    await tester.pump();
    expect(accountData.requests.last, ('mid:41', 1));
    expect(find.textContaining('A 合集'), findsWidgets);

    await switchAccount(tester, 42);
    await tester.pump();
    expect(find.textContaining('A 合集'), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(accountData.requests, [
      ('mid:41', 1),
      ('mid:41', 2),
      ('mid:41', 1),
      ('mid:42', 1),
    ]);

    // 新账号请求由平台换号事件发起，在同一事件循环交付响应。
    await tester.runAsync(() async {
      accountData.responses[3].complete(
        AccountDataPage<SubscribedCollection>.success(
          items: [collection(90, 'B 合集')],
          page: 1,
          hasMore: false,
        ),
      );
      await accountData.responses[3].future;
    });
    await tester.pumpAndSettle();
    expect(find.text('B 合集'), findsOneWidget);

    accountData.responses[1].complete(
      AccountDataPage<SubscribedCollection>.success(
        items: [collection(13, 'A 合集 13')],
        page: 2,
        hasMore: false,
      ),
    );
    accountData.responses[2].completeError(StateError('A 账号刷新失败'));
    await tester.pumpAndSettle();
    expect(find.text('B 合集'), findsOneWidget);
    expect(find.textContaining('A 合集'), findsNothing);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('合集详情读取 B 站状态并同步订阅和取消订阅', (tester) async {
    final service = _FakeCollectionInteractionService(subscribed: false);
    final changes = <bool>[];
    await tester.pumpWidget(
      collectionDetail(
        service,
        initialSubscribed: true,
        initialSubscribedAccountRevision: CacheLifecycle.account.value,
        onSubscriptionChanged: changes.add,
      ),
    );
    await tester.pumpAndSettle();

    expect(service.reads, [900]);
    expect(find.text('订阅合集'), findsOneWidget);
    await tester.tap(collectionSubscribe);
    await tester.pumpAndSettle();
    expect(find.text('已订阅合集'), findsOneWidget);
    expect(find.text('已订阅合集，并同步到 B 站'), findsOneWidget);

    await tester.tap(collectionSubscribe);
    await tester.pumpAndSettle();
    expect(find.text('订阅合集'), findsOneWidget);
    expect(find.text('已取消 B 站合集订阅'), findsOneWidget);
    expect(service.writes, [(900, true), (900, false)]);
    expect(changes, [true, false]);
  });

  testWidgets('合集详情在账号切换后重新读取订阅状态', (tester) async {
    final previousScope = CacheLifecycle.accountScope;
    addTearDown(() => CacheLifecycle.accountScope = previousScope);
    await switchAccount(tester, 41);
    final service = _FakeCollectionInteractionService(subscribed: true);
    await tester.pumpWidget(collectionDetail(service));
    await tester.pumpAndSettle();
    expect(service.reads, [900]);
    expect(find.text('已订阅合集'), findsOneWidget);

    final response = Completer<bool>();
    service.pendingRead = response.future;
    await switchAccount(tester, 42);
    await tester.pump();
    expect(service.reads, [900, 900]);
    expect(find.text('同步中…'), findsOneWidget);
    expect(tester.widget<FilledButton>(collectionSubscribe).onPressed, isNull);
    await tester.tap(collectionSubscribe);
    expect(service.writes, isEmpty);

    response.complete(false);
    await tester.pumpAndSettle();
    expect(find.text('订阅合集'), findsOneWidget);
  });

  /// 验证详情页在当前账号查询返回前就忽略过期初始值。
  testWidgets('合集详情忽略旧账号的已订阅初始值', (tester) async {
    final previousScope = CacheLifecycle.accountScope;
    addTearDown(() => CacheLifecycle.accountScope = previousScope);
    await switchAccount(tester, 41);
    final oldRevision = CacheLifecycle.account.value;
    await switchAccount(tester, 42);
    final response = Completer<bool>();
    final service = _FakeCollectionInteractionService(
      subscribed: false,
      pendingRead: response.future,
    );
    await tester.pumpWidget(
      collectionDetail(
        service,
        initialSubscribed: true,
        initialSubscribedAccountRevision: oldRevision,
      ),
    );
    await tester.pump();

    expect(service.reads, [900]);
    expect(find.text('同步中…'), findsOneWidget);
    expect(tester.widget<FilledButton>(collectionSubscribe).onPressed, isNull);
    expect(find.text('已订阅合集'), findsNothing);
    await tester.tap(collectionSubscribe);
    expect(service.writes, isEmpty);

    response.complete(false);
    await tester.pumpAndSettle();
    expect(find.text('订阅合集'), findsOneWidget);
  });

  /// 访客无法确认订阅时显示重查入口，忽略没有账号修订号的初始值。
  testWidgets('合集详情忽略缺少账号修订号的已订阅初始值', (tester) async {
    final previousScope = CacheLifecycle.accountScope;
    addTearDown(() => CacheLifecycle.accountScope = previousScope);
    await switchAccount(tester, null);
    await tester.pumpWidget(collectionDetail(null, initialSubscribed: true));
    await tester.pumpAndSettle();
    expect(find.text('重查订阅状态'), findsOneWidget);
    expect(find.text('已订阅合集'), findsNothing);
  });

  /// 通过详情页按钮重试读取，在获得真实状态前不发送写请求。
  testWidgets('合集详情查询失败后第一次点击只重查订阅状态', (tester) async {
    final previousScope = CacheLifecycle.accountScope;
    addTearDown(() => CacheLifecycle.accountScope = previousScope);
    await AppBehaviorPreferencesService().saveAccountReadOnly(false);
    await switchAccount(tester, 42);
    final changes = <bool>[];
    final requests = <(String, String?)>[];
    final service = BilibiliInteractionService(
      authService: _CollectionTestAuthService(),
      request: (endpoint, {required cookieHeader, body}) async {
        requests.add((endpoint.path, body));
        return BilibiliInteractionResponse(
          statusCode: 200,
          body: requests.length == 1
              ? '{"code":0,"data":{"info":{}}}'
              : '{"code":0,"data":{"count":1,"list":[{"type":21,"id":900}]}}',
        );
      },
    );
    await tester.pumpWidget(
      collectionDetail(service, onSubscriptionChanged: changes.add),
    );
    await tester.pumpAndSettle();
    const read = ('/x/v3/fav/folder/collected/list', null);
    expect(requests, [read]);
    expect(find.text('重查订阅状态'), findsOneWidget);

    await tester.tap(collectionSubscribe);
    await tester.pumpAndSettle();
    expect(requests, [read, read]);
    expect(changes, isEmpty);
    expect(find.text('已订阅合集'), findsOneWidget);
    expect(find.text('订阅状态已同步，请再次点击操作'), findsOneWidget);
  });

  /// 已知和未知订阅状态都需要遵循账号只读设置。
  for (final stateKnown in [true, false]) {
    testWidgets('合集详情账号只读时提示且不提交写入（状态已知：$stateKnown）', (tester) async {
      final previousScope = CacheLifecycle.accountScope;
      addTearDown(() => CacheLifecycle.accountScope = previousScope);
      await AppBehaviorPreferencesService().saveAccountReadOnly(true);
      await switchAccount(tester, 42);
      final changes = <bool>[];
      final requests = <String?>[];
      final service = BilibiliInteractionService(
        authService: _CollectionTestAuthService(),
        request: (endpoint, {required cookieHeader, body}) async {
          requests.add(body);
          return BilibiliInteractionResponse(
            statusCode: 200,
            body: stateKnown
                ? '{"code":0,"data":{"count":1,"list":[{"type":21,"id":900}]}}'
                : '{"code":0,"data":{"info":{}}}',
          );
        },
      );
      await tester.pumpWidget(
        collectionDetail(service, onSubscriptionChanged: changes.add),
      );
      await tester.pumpAndSettle();
      final label = stateKnown ? '已订阅合集' : '重查订阅状态';
      expect(find.text(label), findsOneWidget);

      await tester.tap(collectionSubscribe);
      await tester.pumpAndSettle();
      expect(find.textContaining('账号只读已开启'), findsOneWidget);
      expect(find.text(label), findsOneWidget);
      expect(requests, [null]);
      expect(changes, isEmpty);
    });
  }

  testWidgets('从我的订阅取消 B 站合集订阅后返回刷新列表', (tester) async {
    final service = _FakeCollectionInteractionService(subscribed: true);
    final accountData = _FakeSubscribedAccountService();
    await tester.pumpWidget(
      _host(
        SubscribedCollectionsPage(
          accountDataService: accountData,
          publicContentService: _FakePublicContentService(),
          videoService: _FakeVideoService(),
          interactionService: service,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('我的测试订阅'));
    await tester.pumpAndSettle();
    final detail = tester.widget<CollectionDetailPage>(
      find.byType(CollectionDetailPage),
    );
    expect(detail.initialSubscribed, isTrue);
    expect(
      detail.initialSubscribedAccountRevision,
      CacheLifecycle.account.value,
    );
    expect(find.text('已订阅合集'), findsOneWidget);
    await tester.tap(collectionSubscribe);
    await tester.pumpAndSettle();
    expect(service.writes, [(900, false)]);

    accountData.hasSubscription = false;
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(accountData.requestedPages, [1, 1]);
    expect(
      find.byKey(const Key('subscribed-collections-empty')),
      findsOneWidget,
    );
    expect(find.text('我的测试订阅'), findsNothing);
  });

  testWidgets('UP 主页一键加入焦点订阅且不修改通知或关注', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final subscriptions = SubscriptionService();
    addTearDown(subscriptions.dispose);
    final interaction = _FakeInteractionService();
    await tester.pumpWidget(
      _host(
        UserProfilePage(
          mid: 7,
          publicContentService: _FakePublicContentService(),
          videoService: _FakeVideoService(),
          interactionService: interaction,
          subscriptionService: subscriptions,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('添加订阅源'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('已添加到焦点订阅'), findsOneWidget);
    expect(subscriptions.sources.single.key, 'creator:7');
    expect(subscriptions.notificationsEnabled, isFalse);
    expect(interaction.writeRequests, 0);
    expect(find.byTooltip('取消焦点订阅'), findsOneWidget);
    await tester.tap(find.byTooltip('取消焦点订阅'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消订阅'));
    await tester.pumpAndSettle();
    expect(subscriptions.sources, isEmpty);
    expect(find.byTooltip('添加订阅源'), findsOneWidget);
    expect(interaction.writeRequests, 0);
  });

  testWidgets('UGC 合集详情可直接确认焦点订阅', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final subscriptions = SubscriptionService();
    addTearDown(subscriptions.dispose);
    await tester.pumpWidget(
      _host(
        CollectionDetailPage(
          collection: const CreatorCollection(
            id: 900,
            ownerMid: 7,
            title: '测试合集',
            coverUrl: '',
            description: '',
            totalCount: 2,
            previewVideos: [],
          ),
          publicContentService: _FakePublicContentService(),
          videoService: _FakeVideoService(),
          subscriptionService: subscriptions,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('加入焦点订阅'));
    await tester.pumpAndSettle();
    expect(find.textContaining('确认来源：测试合集'), findsOneWidget);
    await tester.tap(find.text('确认订阅'));
    await tester.pumpAndSettle();
    expect(subscriptions.sources.single.key, 'collection:7:900');
    expect(find.byTooltip('取消焦点订阅'), findsOneWidget);
    await tester.tap(find.byTooltip('取消焦点订阅'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消订阅'));
    await tester.pumpAndSettle();
    expect(subscriptions.sources, isEmpty);
    expect(find.byTooltip('加入焦点订阅'), findsOneWidget);
  });
}
