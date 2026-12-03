import 'dart:convert';
import 'dart:io';

import 'app_http_client.dart';

import 'app_behavior_preferences_service.dart';
import 'bilibili_auth_service.dart';
import 'cache_lifecycle.dart';

/// 保存一次 B 站互动接口的 HTTP 状态和 JSON 正文，测试时可替换真实网络。
class BilibiliInteractionResponse {
  /// 创建一条不携带 Cookie 的可测试响应对象。
  const BilibiliInteractionResponse({
    required this.statusCode,
    required this.body,
  });

  final int statusCode;
  final String body;
}

/// 定义互动服务使用的 GET/POST 请求函数，避免单元测试访问真实账号接口。
typedef BilibiliInteractionRequest =
    Future<BilibiliInteractionResponse> Function(
      Uri endpoint, {
      required String cookieHeader,
      String? body,
    });

/// 生成与 B站网页写操作一致的请求头，供正式请求和单元测试共用同一套约束。
Map<String, String> buildBilibiliInteractionRequestHeaders({
  required String cookieHeader,
  required bool hasBody,
}) {
  return <String, String>{
    HttpHeaders.acceptHeader: 'application/json',
    HttpHeaders.cookieHeader: cookieHeader,
    HttpHeaders.userAgentHeader:
        'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
        'AppleWebKit/537.36 (KHTML, like Gecko) '
        'Chrome/126.0.0.0 Safari/537.36',
    HttpHeaders.refererHeader: 'https://www.bilibili.com/',
    'Origin': 'https://www.bilibili.com',
    if (hasBody)
      HttpHeaders.contentTypeHeader:
          'application/x-www-form-urlencoded; charset=utf-8',
  };
}

/// 保存视频和作者的当前互动状态，页面据此显示可重复点击的操作按钮。
class BilibiliInteractionState {
  /// 创建关注、点赞、投币和收藏状态快照。
  const BilibiliInteractionState({
    this.isFollowing = false,
    this.isLiked = false,
    this.coinCount = 0,
    this.isFavorited = false,
    this.favoriteMediaId,
    this.favoriteMediaIds = const <int>{},
    this.isComplete = true,
  });

  final bool isFollowing;
  final bool isLiked;
  final int coinCount;
  final bool isFavorited;
  final int? favoriteMediaId;
  final Set<int> favoriteMediaIds;

  /// 当前视频所有适用的互动状态是否均已确认。
  final bool isComplete;

  /// 判断当前账号是否已经给这支视频投过至少一枚硬币。
  bool get isCoined => coinCount > 0;

  /// 返回只替换指定字段的新快照，保留收藏夹编号和状态完整性。
  BilibiliInteractionState copyWith({
    bool? isFollowing,
    bool? isLiked,
    int? coinCount,
    bool? isFavorited,
    int? favoriteMediaId,
    Set<int>? favoriteMediaIds,
    bool? isComplete,
    bool clearFavoriteMediaId = false,
    bool clearFavoriteMediaIds = false,
  }) {
    return BilibiliInteractionState(
      isFollowing: isFollowing ?? this.isFollowing,
      isLiked: isLiked ?? this.isLiked,
      coinCount: coinCount ?? this.coinCount,
      isFavorited: isFavorited ?? this.isFavorited,
      favoriteMediaId: clearFavoriteMediaId
          ? null
          : favoriteMediaId ?? this.favoriteMediaId,
      favoriteMediaIds: clearFavoriteMediaIds
          ? const <int>{}
          : favoriteMediaIds ?? this.favoriteMediaIds,
      isComplete: isComplete ?? this.isComplete,
    );
  }
}

/// 保存收藏夹选择面板需要的编号、名称、数量和当前视频收藏状态。
class BilibiliFavoriteFolder {
  /// 创建一条来自当前登录账号的收藏夹摘要。
  const BilibiliFavoriteFolder({
    required this.mediaId,
    required this.title,
    this.mediaCount = 0,
    this.containsVideo = false,
  });

  final int mediaId;
  final String title;
  final int mediaCount;
  final bool containsVideo;
}

/// Only metadata that this editor is allowed to change.
typedef FavoriteFolderEditable = ({
  String title,
  bool isPrivate,
  bool canRename,
});

typedef _FavoriteFolderEditSnapshot = ({
  FavoriteFolderEditable editable,
  String intro,
  String cover,
});

/// 表示互动请求失败；消息不包含 Cookie、账号或请求正文。
class BilibiliInteractionException implements Exception {
  /// 创建一条可以直接显示给普通用户的互动错误。
  const BilibiliInteractionException(this.message);

  final String message;

  /// 返回稳定错误文字，避免把底层响应正文泄露到界面。
  @override
  String toString() => message;
}

/// 接入 B 站关注、点赞、投币和收藏接口，并严格复用已验证登录会话。
class BilibiliInteractionService {
  /// 创建互动服务；测试可以注入会话服务和固定请求函数。
  BilibiliInteractionService({
    BilibiliAuthService? authService,
    BilibiliInteractionRequest? request,
    AppBehaviorPreferencesService? behaviorPreferencesService,
  }) : _authService = authService ?? BilibiliAuthService(),
       _request = request ?? _requestDefault,
       _behaviorPreferencesService =
           behaviorPreferencesService ?? AppBehaviorPreferencesService();

  static const String _apiHost = 'api.bilibili.com';
  static final RegExp _csrfPattern = RegExp(
    r'(^|;\s*)bili_jct=([^;]+)',
    caseSensitive: false,
  );

  final BilibiliAuthService _authService;
  final BilibiliInteractionRequest _request;
  final AppBehaviorPreferencesService _behaviorPreferencesService;
  final _videoStates =
      <
        (int, int, int, String, int, int),
        (DateTime, BilibiliInteractionState)
      >{};
  final _favoriteFolders =
      <(int, int, int, int), (DateTime, List<BilibiliFavoriteFolder>)>{};
  static const _stateTtl = Duration(seconds: 20);
  int _readEpoch = 0;

  /// 读取视频和作者当前状态，保留已确认的字段并标记部分失败。
  Future<BilibiliInteractionState> loadVideoState({
    required String bvid,
    required int aid,
    required int ownerMid,
  }) async {
    if (aid <= 0) return const BilibiliInteractionState(isComplete: false);
    final _InteractionSession session = await _openSession();
    final normalizedBvid = bvid.trim();
    final key = (
      session.generation,
      session.revision,
      session.accountMid,
      normalizedBvid,
      aid,
      ownerMid,
    );
    final cached = _videoStates[key];
    if (cached != null && DateTime.now().isBefore(cached.$1)) return cached.$2;
    final epoch = _readEpoch;
    final (relation, likeData, coinData, folderData) = await (
      ownerMid <= 0
          ? Future<Map<Object?, Object?>?>.value()
          : _tryGetData(
              Uri.https(_apiHost, '/x/relation', <String, String>{
                'fid': ownerMid.toString(),
              }),
              session,
            ),
      normalizedBvid.isEmpty
          ? Future<Object?>.value()
          : _tryGetRawData(
              Uri.https(
                _apiHost,
                '/x/web-interface/archive/has/like',
                <String, String>{'bvid': normalizedBvid},
              ),
              session,
            ),
      normalizedBvid.isEmpty
          ? Future<Map<Object?, Object?>?>.value()
          : _tryGetData(
              Uri.https(
                _apiHost,
                '/x/web-interface/archive/coins',
                <String, String>{'bvid': normalizedBvid},
              ),
              session,
            ),
      _tryGetData(_favoriteFolderEndpoint(session: session, aid: aid), session),
    ).wait;
    final list = folderData?['list'];
    final completeFolders = _hasCompleteFolderState(folderData, list);
    final favoriteMediaIds = <int>{..._findFavoriteMediaIds(list)};
    int? favoriteMediaId = favoriteMediaIds.firstOrNull;
    Map<Object?, Object?>? favoriteData;
    if (!completeFolders) {
      favoriteData = await _tryGetData(
        Uri.https(_apiHost, '/x/v3/fav/resource/has', <String, String>{
          'rid': aid.toString(),
          'type': '2',
        }),
        session,
      );
      if (favoriteData != null) {
        final int responseMediaId = _readPositiveInteger(
          favoriteData['media_id'] ?? favoriteData['mediaId'],
        );
        if (responseMediaId > 0) {
          favoriteMediaId ??= responseMediaId;
          favoriteMediaIds.add(responseMediaId);
        }
      }
    }
    if (!_matchesCurrentScope(session)) throw _staleSession;
    final relationValue = relation?['attribute'];
    final likeValue = likeData is Map
        ? likeData['data'] ?? likeData['like']
        : likeData;
    final coinValue = coinData?['multiply'] ?? coinData?['number'];
    final complete =
        (ownerMid <= 0 || _hasNonNegativeInteger(relationValue)) &&
        _hasBooleanState(likeValue) &&
        _hasNonNegativeInteger(coinValue) &&
        (completeFolders ||
            _hasNonNegativeInteger(favoriteData?['count']) ||
            _hasBooleanState(
              favoriteData?['favoured'] ?? favoriteData?['favorited'],
            ));
    final result = BilibiliInteractionState(
      isFollowing: _isFollowingAttribute(relationValue),
      isLiked: _readBool(likeValue),
      coinCount: _readInteger(coinValue).clamp(0, 2),
      isFavorited:
          favoriteMediaIds.isNotEmpty ||
          (favoriteData != null && _readFavoriteState(favoriteData)),
      favoriteMediaId: favoriteMediaId,
      favoriteMediaIds: Set<int>.unmodifiable(favoriteMediaIds),
      isComplete: complete,
    );
    if (epoch == _readEpoch) {
      if (completeFolders) _rememberFolders(session, aid, list);
      if (complete) {
        _videoStates.remove(key);
        _videoStates[key] = (DateTime.now().add(_stateTtl), result);
        if (_videoStates.length > 32) {
          _videoStates.remove(_videoStates.keys.first);
        }
      }
    }
    return result;
  }

  /// 缺少状态字段、条目或可用编号时，需要独立收藏状态接口补全。
  bool _hasCompleteFolderState(Map<Object?, Object?>? data, Object? list) {
    if (list is! List ||
        _readBool(data?['has_more']) ||
        _readInteger(data?['count']) > list.length) {
      return false;
    }
    return list.every((item) {
      if (item is! Map || _readPositiveInteger(item['id']) <= 0) return false;
      final state = item['fav_state'] ?? item['favState'];
      return state is bool ||
          state == 0 ||
          state == 1 ||
          state == '0' ||
          state == '1';
    });
  }

  /// 为收藏面板保留同一账号和视频已加载的完整收藏夹。
  void _rememberFolders(_InteractionSession session, int aid, Object? list) {
    final key = (session.generation, session.revision, session.accountMid, aid);
    _favoriteFolders.remove(key);
    _favoriteFolders[key] = (
      DateTime.now().add(_stateTtl),
      _parseFavoriteFolders(list),
    );
    if (_favoriteFolders.length > 32) {
      _favoriteFolders.remove(_favoriteFolders.keys.first);
    }
  }

  /// 读取指定 UP 主的关注状态，未登录或接口失败时抛出可展示的互动异常。
  Future<bool> loadFollowingState(int mid) async {
    if (mid <= 0) {
      return false;
    }
    final _InteractionSession session = await _openSession();
    final Map<Object?, Object?> data = await _getData(
      Uri.https(_apiHost, '/x/relation', <String, String>{
        'fid': mid.toString(),
      }),
      session,
    );
    final attribute = data['attribute'];
    if (!_hasNonNegativeInteger(attribute)) {
      throw const BilibiliInteractionException('暂时无法确认关注状态，请稍后重试。');
    }
    return _isFollowingAttribute(attribute);
  }

  /// 关注或取消关注指定 UP 主，并在官方接口成功后返回。
  Future<void> setFollowing({required int mid, required bool following}) async {
    if (mid <= 0) {
      throw const BilibiliInteractionException('UP 主编号无效，无法修改关注状态。');
    }
    final _InteractionSession session = await _openSession();
    await _postData(
      Uri.https(_apiHost, '/x/relation/modify'),
      session,
      <String, String>{
        'fid': mid.toString(),
        'act': following ? '1' : '2',
        're_src': '11',
      },
    );
  }

  /// 在同一账号会话内逐页查找 UGC 合集，只有读完整份列表才确认未订阅。
  Future<bool> loadCollectionSubscribedState(int seasonId) async {
    if (seasonId <= 0) return false;
    final session = await _openSession(requireCsrf: false);
    const unknown = BilibiliInteractionException('无法确认合集订阅状态，请稍后重试。');
    const pageSize = 20;
    const maxPages = 100;
    final seen = <(int, int)>{};
    for (var page = 1; page <= maxPages; page++) {
      final response = await _request(
        Uri.https(_apiHost, '/x/v3/fav/folder/collected/list', {
          'up_mid': session.accountMid.toString(),
          'pn': page.toString(),
          'ps': pageSize.toString(),
          'platform': 'web',
        }),
        cookieHeader: session.cookieHeader,
      );
      if (!_matchesCurrentScope(session)) throw _staleSession;
      final data = _parseData(response, strictIntCode: true);
      if (data is! Map || !data.containsKey('list')) throw unknown;
      final list = data['list'];
      final count = data['count'];
      final more = data['has_more'];
      if (count != null && (count is! int || count < 0)) throw unknown;
      if (more != null && more is! bool) throw unknown;
      if (list == null && page == 1 && count == 0 && more != true) return false;
      if (list is! List) throw unknown;
      for (final item in list) {
        if (item is! Map) throw unknown;
        final type = item['type'];
        final id = item['id'];
        if (type is! int || id is! int || id <= 0) throw unknown;
        if (type == 21 && id == seasonId) return true;
        if (!seen.add((type, id))) throw unknown;
      }
      final hasMore =
          more == true ||
          (count is int && seen.length < count) ||
          (more == null && count == null && list.length == pageSize);
      if (!hasMore) return false;
      if (list.isEmpty) throw unknown;
    }
    throw unknown;
  }

  /// 校验当前账号的写入权限，只在 B 站明确确认后完成合集订阅变更。
  Future<void> setCollectionSubscribed({
    required int seasonId,
    required bool subscribe,
  }) async {
    if (seasonId <= 0) {
      throw const BilibiliInteractionException('合集编号无效，无法修改订阅状态。');
    }
    final revision = CacheLifecycle.account.value;
    final scope = CacheLifecycle.accountScope;
    // 会话验证本身会请求 /nav，只读时先在本地终止。
    await ensureAccountWritable();
    if (revision != CacheLifecycle.account.value) throw _staleSession;
    final session = await _openSession();
    if (scope != 'guest' && scope != 'mid:${session.accountMid}') {
      throw _staleSession;
    }
    await _postData(
      Uri.https(
        _apiHost,
        subscribe ? '/x/v3/fav/season/fav' : '/x/v3/fav/season/unfav',
      ),
      session,
      <String, String>{'season_id': seasonId.toString(), 'platform': 'web'},
      requireExplicitCode: true,
      strictIntCode: true,
      missingCodeMessage: 'B 站未返回明确结果，请刷新合集页面查看。',
    );
  }

  /// 点赞或取消点赞指定视频，并在官方接口成功后返回。
  Future<void> setLiked({required int aid, required bool liked}) async {
    if (aid <= 0) {
      throw const BilibiliInteractionException('视频编号无效，无法修改点赞状态。');
    }
    final _InteractionSession session = await _openSession();
    await _postData(
      Uri.https(_apiHost, '/x/web-interface/archive/like'),
      session,
      <String, String>{'aid': aid.toString(), 'like': liked ? '1' : '2'},
    );
  }

  /// 为指定视频投一枚或两枚硬币，数量以用户在弹窗中的选择为准。
  Future<void> addCoin({required int aid, int multiply = 1}) async {
    if (aid <= 0) {
      throw const BilibiliInteractionException('视频编号无效，无法投币。');
    }
    if (multiply != 1 && multiply != 2) {
      throw const BilibiliInteractionException('每次只能投 1 枚或 2 枚硬币。');
    }
    final _InteractionSession session = await _openSession();
    await _postData(
      Uri.https(_apiHost, '/x/web-interface/coin/add'),
      session,
      <String, String>{
        'aid': aid.toString(),
        'multiply': multiply.toString(),
        'select_like': '0',
      },
    );
  }

  /// 读取当前账号的收藏夹，并标记哪些收藏夹已经包含这支视频。
  Future<List<BilibiliFavoriteFolder>> loadFavoriteFolders({
    required int aid,
  }) async {
    if (aid <= 0) {
      throw const BilibiliInteractionException('视频编号无效，无法读取收藏夹。');
    }
    final _InteractionSession session = await _openSession();
    final key = (session.generation, session.revision, session.accountMid, aid);
    final cached = _favoriteFolders[key];
    if (cached != null && DateTime.now().isBefore(cached.$1)) return cached.$2;
    final epoch = _readEpoch;
    final Map<Object?, Object?> data = await _getData(
      _favoriteFolderEndpoint(session: session, aid: aid),
      session,
    );
    if (!_matchesCurrentScope(session)) throw _staleSession;
    if (epoch == _readEpoch && _hasCompleteFolderState(data, data['list'])) {
      _rememberFolders(session, aid, data['list']);
    }
    return _parseFavoriteFolders(data['list']);
  }

  /// 按用户确认的可见性创建一个收藏夹，并返回可立即用于收藏当前视频的目录摘要。
  Future<BilibiliFavoriteFolder> createFavoriteFolder({
    required String title,
    bool isPrivate = false,
  }) async {
    final String normalizedTitle = title.trim();
    if (normalizedTitle.isEmpty) {
      throw const BilibiliInteractionException('收藏夹名称不能为空。');
    }
    final _InteractionSession session = await _openSession();
    final Map<Object?, Object?> data = await _postData(
      Uri.https(_apiHost, '/x/v3/fav/folder/add'),
      session,
      <String, String>{
        'title': normalizedTitle,
        'intro': '',
        'privacy': isPrivate ? '1' : '0',
        'cover': '',
      },
    );
    final int mediaId = _readPositiveInteger(data['id'] ?? data['fid']);
    if (mediaId <= 0) {
      throw const BilibiliInteractionException('收藏夹已创建，但没有返回可用编号，请重新打开列表。');
    }
    return BilibiliFavoriteFolder(mediaId: mediaId, title: normalizedTitle);
  }

  /// Reads authoritative owner, flags and fields before offering the editor.
  Future<FavoriteFolderEditable> loadFavoriteFolderForEdit({
    required int mediaId,
    required int expectedMid,
    required bool Function() isCurrent,
  }) async {
    final session = await _openFolderEditorSession(
      mediaId,
      expectedMid,
      isCurrent,
    );
    return (await _readFolderForEdit(mediaId, session, isCurrent)).editable;
  }

  /// Applies only a user's explicit edit. Re-read server metadata to avoid
  /// overwriting changed descriptions/covers or editing a stale visibility.
  Future<FavoriteFolderEditable> editFavoriteFolder({
    required int mediaId,
    required int expectedMid,
    required FavoriteFolderEditable original,
    required String title,
    required bool isPrivate,
    required bool Function() isCurrent,
  }) async {
    final normalizedTitle = title.trim();
    if (normalizedTitle.isEmpty ||
        (title != original.title && normalizedTitle.runes.length > 20)) {
      throw const BilibiliInteractionException('收藏夹名称须为 1 至 20 个字符。');
    }
    final session = await _openFolderEditorSession(
      mediaId,
      expectedMid,
      isCurrent,
    );
    final latest = await _readFolderForEdit(mediaId, session, isCurrent);
    if (latest.editable != original) {
      throw const BilibiliInteractionException('收藏夹已在别处更改，请关闭后重新打开。');
    }
    if (!latest.editable.canRename && title != original.title) {
      throw const BilibiliInteractionException('B 站默认收藏夹不支持改名。');
    }
    final updated = (
      canRename: latest.editable.canRename,
      title: title == original.title ? original.title : normalizedTitle,
      isPrivate: isPrivate,
    );
    if (updated == original) return original;
    await _postData(
      Uri.https(_apiHost, '/x/v3/fav/folder/edit'),
      session,
      {
        'media_id': '$mediaId',
        'title': updated.title,
        'privacy': isPrivate ? '1' : '0',
        'intro': latest.intro,
        'cover': latest.cover,
      },
      isCurrent: isCurrent,
      requireExplicitCode: true,
    );
    if (!isCurrent() || !_matchesCurrentScope(session)) {
      throw const BilibiliInteractionException('账号已变化，无法确认当前显示状态。');
    }
    return updated;
  }

  Future<_InteractionSession> _openFolderEditorSession(
    int mediaId,
    int expectedMid,
    bool Function() isCurrent,
  ) async {
    if (mediaId <= 0 || expectedMid <= 0 || !isCurrent()) throw _staleSession;
    if (await _behaviorPreferencesService.loadAccountReadOnly()) {
      throw const BilibiliInteractionException(
        '账号只读已开启，请先在“设置 - 账号与隐私”中关闭后再操作。',
      );
    }
    if (!isCurrent()) throw _staleSession;
    final session = await _openSession();
    if (!isCurrent() || session.accountMid != expectedMid) throw _staleSession;
    return session;
  }

  Future<_FavoriteFolderEditSnapshot> _readFolderForEdit(
    int mediaId,
    _InteractionSession session,
    bool Function() isCurrent,
  ) async {
    int? integer(Object? value) => switch (value) {
      int number => number,
      String text => int.tryParse(text.trim(), radix: 10),
      _ => null,
    };
    final data = await _getData(
      Uri.https(_apiHost, '/x/v3/fav/folder/info', {'media_id': '$mediaId'}),
      session,
      requireExplicitCode: true,
    );
    if (!isCurrent() || !_matchesCurrentScope(session)) throw _staleSession;
    final upper = data['upper'];
    final owners = [
      if (integer(data['mid']) case final mid? when mid > 0) mid,
      if (upper is Map)
        if (integer(upper['mid']) case final mid? when mid > 0) mid,
    ];
    if (integer(data['id']) != mediaId ||
        owners.isEmpty ||
        owners.any((mid) => mid != session.accountMid)) {
      throw const BilibiliInteractionException('只能编辑当前账号自己创建的收藏夹。');
    }
    final attr = integer(data['attr']);
    if (attr == null || attr < 0) {
      throw const BilibiliInteractionException('未能确认收藏夹可见性，暂不能编辑。');
    }
    final title = data['title'], intro = data['intro'], cover = data['cover'];
    if (title is! String ||
        title.trim().isEmpty ||
        !data.containsKey('intro') ||
        (intro != null && intro is! String) ||
        cover is! String) {
      throw const BilibiliInteractionException('收藏夹资料不完整，未修改原有设置。');
    }
    return (
      editable: (
        title: title,
        isPrivate: (attr & 1) != 0,
        canRename: (attr & 2) != 0,
      ),
      intro: intro as String? ?? '',
      cover: cover,
    );
  }

  /// 把视频加入或移出用户明确选择的单个收藏夹。
  Future<void> setFavoriteFolder({
    required int aid,
    required int mediaId,
    required bool favorited,
  }) async {
    if (aid <= 0 || mediaId <= 0) {
      throw const BilibiliInteractionException('视频或收藏夹编号无效，无法修改收藏状态。');
    }
    await setFavoriteFolders(
      aid: aid,
      addMediaIds: favorited ? <int>[mediaId] : const <int>[],
      deleteMediaIds: favorited ? const <int>[] : <int>[mediaId],
    );
  }

  /// 在一次官方请求中把视频加入多个收藏夹并从多个收藏夹移除。
  Future<void> setFavoriteFolders({
    required int aid,
    Iterable<int> addMediaIds = const <int>[],
    Iterable<int> deleteMediaIds = const <int>[],
  }) async {
    if (aid <= 0) {
      throw const BilibiliInteractionException('视频编号无效，无法修改收藏状态。');
    }
    final Set<int> additions = addMediaIds.where((int id) => id > 0).toSet();
    final Set<int> deletions = deleteMediaIds.where((int id) => id > 0).toSet()
      ..removeAll(additions);
    if (additions.isEmpty && deletions.isEmpty) {
      return;
    }
    final _InteractionSession session = await _openSession();
    await _setFavoriteFolders(
      session,
      aid: aid,
      addMediaIds: additions,
      deleteMediaIds: deletions,
    );
  }

  /// 只向用户指定账号的一个夹追加。单个请求复用匹配的会话，不移除其他收藏。
  /// 已在目标夹返回 false；无法核实归属、已切号或失效时不发写请求。
  Future<bool> addToVerifiedFavoriteFolder({
    required int aid,
    required int mediaId,
    required int expectedMid,
    required bool Function() isCurrent,
  }) async {
    if (aid <= 0 || mediaId <= 0 || expectedMid <= 0 || !isCurrent()) {
      throw const BilibiliInteractionException('当前视频、账号或收藏夹不可用。');
    }
    final session = await _openSession();
    if (session.accountMid != expectedMid || !isCurrent()) {
      throw const BilibiliInteractionException('账号已变化，未继续收藏。');
    }
    final data = await _getData(
      _favoriteFolderEndpoint(session: session, aid: aid),
      session,
    );
    final target = _parseFavoriteFolders(
      data['list'],
    ).where((f) => f.mediaId == mediaId).firstOrNull;
    if (!isCurrent() || target == null) {
      throw const BilibiliInteractionException('账号或收藏夹已不可用。');
    }
    if (target.containsVideo) return false;
    final current = await _openSession();
    if (!isCurrent() ||
        current.accountMid != expectedMid ||
        current.generation != session.generation ||
        current.revision != session.revision ||
        current.cookieHeader != session.cookieHeader) {
      throw const BilibiliInteractionException('账号已变化，未继续收藏。');
    }
    await _setFavoriteFolders(
      current,
      aid: aid,
      addMediaIds: [mediaId],
      deleteMediaIds: const [],
      isCurrent: isCurrent,
    );
    return true;
  }

  /// 把视频加入或移出当前账号的第一个可用收藏夹。
  Future<void> setFavorited({
    required int aid,
    required bool favorited,
    int? mediaId,
  }) async {
    if (aid <= 0) {
      throw const BilibiliInteractionException('视频编号无效，无法修改收藏状态。');
    }
    final _InteractionSession session = await _openSession();
    final int folderId =
        mediaId ??
        await _loadFavoriteMediaId(
          session,
          aid: aid,
          requireContainingVideo: !favorited,
        );
    await _setFavoriteFolders(
      session,
      aid: aid,
      addMediaIds: favorited ? <int>[folderId] : const <int>[],
      deleteMediaIds: favorited ? const <int>[] : <int>[folderId],
    );
  }

  /// 使用已打开会话提交多个收藏夹变更，避免兼容入口重复读取账号状态。
  Future<void> _setFavoriteFolders(
    _InteractionSession session, {
    required int aid,
    required Iterable<int> addMediaIds,
    required Iterable<int> deleteMediaIds,
    bool Function()? isCurrent,
  }) async {
    await _postData(
      Uri.https(_apiHost, '/x/v3/fav/resource/deal'),
      session,
      <String, String>{
        'rid': aid.toString(),
        'type': '2',
        'add_media_ids': addMediaIds.join(','),
        'del_media_ids': deleteMediaIds.join(','),
        'platform': 'web',
      },
      isCurrent: isCurrent,
    );
  }

  /// 打开已验证的账号会话，写入前还需从 Cookie 中取得 CSRF。
  Future<_InteractionSession> _openSession({bool requireCsrf = true}) async {
    final session = await _authService.withVerifiedInteractionSession((
      mid,
      cookieHeader,
      generation,
      revision,
    ) {
      final match = _csrfPattern.firstMatch(cookieHeader);
      final csrf = match == null
          ? ''
          : Uri.decodeComponent(match.group(2)!.trim());
      if (requireCsrf && csrf.isEmpty) {
        throw const BilibiliInteractionException('当前登录会话缺少安全校验信息，请重新登录。');
      }
      return _InteractionSession(
        cookieHeader: cookieHeader,
        csrf: csrf,
        accountMid: mid,
        generation: generation,
        revision: revision,
      );
    });
    if (session == null) {
      throw const BilibiliInteractionException('请先登录 B 站后再执行此操作。');
    }
    if (!_matchesCurrentScope(session)) throw _staleSession;
    return session;
  }

  bool _matchesCurrentScope(_InteractionSession session) =>
      session.generation == _authService.accountMutationGeneration &&
      session.revision == CacheLifecycle.account.value &&
      CacheLifecycle.accountScope == 'mid:${session.accountMid}';

  /// 读取可用收藏夹编号；取消收藏时优先选择当前确实包含该视频的目录。
  Future<int> _loadFavoriteMediaId(
    _InteractionSession session, {
    required int aid,
    required bool requireContainingVideo,
  }) async {
    final Map<Object?, Object?> data = await _getData(
      _favoriteFolderEndpoint(session: session, aid: aid),
      session,
    );
    final int? mediaId = _findFavoriteMediaId(
      data['list'],
      requireContainingVideo: requireContainingVideo,
    );
    if (mediaId != null) {
      return mediaId;
    }
    throw BilibiliInteractionException(
      requireContainingVideo ? '没有找到包含该视频的收藏夹，无法取消收藏。' : '当前账号没有可用收藏夹，无法收藏视频。',
    );
  }

  /// 生成收藏夹查询地址，并携带当前账号、视频和资源类型以返回准确的收藏状态。
  Uri _favoriteFolderEndpoint({
    required _InteractionSession session,
    required int aid,
  }) {
    return Uri.https(
      _apiHost,
      '/x/v3/fav/folder/created/list-all',
      <String, String>{
        'up_mid': session.accountMid.toString(),
        'type': '2',
        'rid': aid.toString(),
      },
    );
  }

  /// 从收藏夹列表中选择目录；需要取消收藏时只接受 `fav_state` 为真的目录。
  int? _findFavoriteMediaId(
    Object? rawList, {
    required bool requireContainingVideo,
  }) {
    if (rawList is! List) {
      return null;
    }
    int? firstAvailable;
    for (final Object? rawItem in rawList) {
      if (rawItem is! Map) {
        continue;
      }
      final int mediaId = _readPositiveInteger(rawItem['id']);
      if (mediaId <= 0) {
        continue;
      }
      firstAvailable ??= mediaId;
      if (_readBool(rawItem['fav_state'] ?? rawItem['favState'])) {
        return mediaId;
      }
    }
    return requireContainingVideo ? null : firstAvailable;
  }

  /// 收集所有实际包含当前视频的收藏夹编号，供多选面板预先勾选。
  Set<int> _findFavoriteMediaIds(Object? rawList) {
    if (rawList is! List) {
      return const <int>{};
    }
    final Set<int> mediaIds = <int>{};
    for (final Object? rawItem in rawList) {
      if (rawItem is! Map ||
          !_readBool(rawItem['fav_state'] ?? rawItem['favState'])) {
        continue;
      }
      final int mediaId = _readPositiveInteger(rawItem['id']);
      if (mediaId > 0) {
        mediaIds.add(mediaId);
      }
    }
    return Set<int>.unmodifiable(mediaIds);
  }

  /// 把收藏夹接口数组转换为可展示列表，并过滤缺少有效编号的异常条目。
  List<BilibiliFavoriteFolder> _parseFavoriteFolders(Object? rawList) {
    if (rawList is! List) {
      return const <BilibiliFavoriteFolder>[];
    }
    final List<BilibiliFavoriteFolder> folders = <BilibiliFavoriteFolder>[];
    for (final Object? rawItem in rawList) {
      if (rawItem is! Map) {
        continue;
      }
      final int mediaId = _readPositiveInteger(rawItem['id']);
      if (mediaId <= 0) {
        continue;
      }
      final String title = rawItem['title']?.toString().trim() ?? '';
      folders.add(
        BilibiliFavoriteFolder(
          mediaId: mediaId,
          title: title.isEmpty ? '未命名收藏夹' : title,
          mediaCount: _readInteger(
            rawItem['media_count'] ?? rawItem['mediaCount'],
          ).clamp(0, 1 << 31),
          containsVideo: _readBool(rawItem['fav_state'] ?? rawItem['favState']),
        ),
      );
    }
    return List<BilibiliFavoriteFolder>.unmodifiable(folders);
  }

  /// 请求 GET 接口并返回成功 data 对象，统一处理 B 站业务错误码。
  Future<Map<Object?, Object?>> _getData(
    Uri endpoint,
    _InteractionSession session, {
    bool requireExplicitCode = false,
  }) async {
    final Object? rawData = await _getRawData(
      endpoint,
      session,
      requireExplicitCode: requireExplicitCode,
    );
    return rawData is Map
        ? Map<Object?, Object?>.from(rawData)
        : const <Object?, Object?>{};
  }

  /// 请求 GET 接口并保留 data 的原始类型，兼容布尔型状态响应。
  Future<Object?> _getRawData(
    Uri endpoint,
    _InteractionSession session, {
    bool requireExplicitCode = false,
  }) async {
    final BilibiliInteractionResponse response = await _request(
      endpoint,
      cookieHeader: session.cookieHeader,
    );
    return _parseData(response, requireExplicitCode: requireExplicitCode);
  }

  /// 尝试读取可选 GET 状态；单个接口失败时返回空值，让其他状态继续加载。
  Future<Object?> _tryGetRawData(
    Uri endpoint,
    _InteractionSession session,
  ) async {
    try {
      return await _getRawData(endpoint, session);
    } on BilibiliInteractionException {
      return null;
    }
  }

  /// 尝试读取可选 GET 对象；响应缺失或失败时返回空值而不是中断整个状态快照。
  Future<Map<Object?, Object?>?> _tryGetData(
    Uri endpoint,
    _InteractionSession session,
  ) async {
    final Object? rawData = await _tryGetRawData(endpoint, session);
    return rawData is Map ? Map<Object?, Object?>.from(rawData) : null;
  }

  static const _staleSession = BilibiliInteractionException(
    '账号已切换，此次操作未提交。请重新打开后再试。',
  );

  /// 读取本机账号只读设置，并在开启时抛出可展示的错误。
  Future<void> ensureAccountWritable() async {
    if (await _behaviorPreferencesService.loadAccountReadOnly()) {
      throw const BilibiliInteractionException(
        '账号只读已开启，请先在“设置 - 账号与隐私”中关闭后再操作。',
      );
    }
  }

  /// 附加 CSRF 字段发送 POST，并按调用方要求校验业务响应。
  Future<Map<Object?, Object?>> _postData(
    Uri endpoint,
    _InteractionSession session,
    Map<String, String> fields, {
    bool Function()? isCurrent,
    bool requireExplicitCode = false,
    bool strictIntCode = false,
    String? missingCodeMessage,
  }) async {
    await ensureAccountWritable();
    // Recheck after the asynchronous read-only preference. Even a logout and
    // login into the same account invalidates a previously confirmed write.
    if (!_matchesCurrentScope(session)) throw _staleSession;
    final currentCookie = (await _authService.readCookieHeader()).trim();
    if (!_matchesCurrentScope(session) ||
        currentCookie != session.cookieHeader) {
      throw _staleSession;
    }
    if (isCurrent != null && !isCurrent()) {
      throw BilibiliInteractionException(
        requireExplicitCode ? '操作已停止，未提交修改。' : '操作已停止，未继续收藏。',
      );
    }
    final Map<String, String> payload = <String, String>{
      ...fields,
      'csrf': session.csrf,
      'csrf_token': session.csrf,
    };
    final BilibiliInteractionResponse response = await _request(
      endpoint,
      cookieHeader: session.cookieHeader,
      body: Uri(queryParameters: payload).query,
    );
    final Object? rawData = _parseData(
      response,
      requireExplicitCode: requireExplicitCode,
      strictIntCode: strictIntCode,
      missingCodeMessage: missingCodeMessage,
    );
    _invalidateWriteState(endpoint.path, fields);
    return rawData is Map
        ? Map<Object?, Object?>.from(rawData)
        : const <Object?, Object?>{};
  }

  /// 使成功写入所影响的短时状态失效，并阻止旧读请求回填。
  void _invalidateWriteState(String path, Map<String, String> fields) {
    _readEpoch++;
    if (path == '/x/relation/modify') {
      final mid = int.tryParse(fields['fid'] ?? '');
      _videoStates.removeWhere((key, _) => key.$6 == mid);
      return;
    }
    final aid = int.tryParse(fields['aid'] ?? fields['rid'] ?? '');
    if (aid != null) {
      _videoStates.removeWhere((key, _) => key.$5 == aid);
      if (path == '/x/v3/fav/resource/deal') {
        _favoriteFolders.removeWhere((key, _) => key.$4 == aid);
      }
      return;
    }
    _videoStates.clear();
    _favoriteFolders.clear();
  }

  /// 校验 HTTP 和业务响应，严格校验时可指定缺少有效业务码的提示。
  Object? _parseData(
    BilibiliInteractionResponse response, {
    bool requireExplicitCode = false,
    bool strictIntCode = false,
    String? missingCodeMessage,
  }) {
    if (response.statusCode != HttpStatus.ok) {
      throw BilibiliInteractionException(
        'B 站互动服务暂时不可用（HTTP ${response.statusCode}）。',
      );
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(response.body);
    } on FormatException {
      throw const BilibiliInteractionException('B 站互动响应无法解析，请稍后重试。');
    }
    if (decoded is! Map) {
      throw const BilibiliInteractionException('B 站互动响应格式不正确，请稍后重试。');
    }
    final Map<Object?, Object?> root = Map<Object?, Object?>.from(decoded);
    final rawCode = root['code'];
    final validCode =
        rawCode is int ||
        (!strictIntCode &&
            rawCode is String &&
            int.tryParse(rawCode.trim(), radix: 10) != null);
    if ((requireExplicitCode || strictIntCode) && !validCode) {
      throw BilibiliInteractionException(
        missingCodeMessage ?? 'B 站未返回明确结果，请重新打开收藏夹查看。',
      );
    }
    final int code = _readInteger(rawCode);
    if (code != 0) {
      if (code == -101) {
        throw const BilibiliInteractionException('登录已过期，请重新登录后再试。');
      }
      final String message = root['message'] is String
          ? (root['message'] as String).trim()
          : '';
      throw BilibiliInteractionException(
        message.isEmpty ? 'B 站拒绝了这次操作（错误码：$code）。' : message,
      );
    }
    return root['data'];
  }

  /// 把 B 站的布尔、数字和字符串状态统一解析为布尔值。
  bool _readBool(Object? value) {
    if (value is bool) {
      return value;
    }
    if (value is num) {
      return value != 0;
    }
    return value?.toString().trim().toLowerCase() == 'true' ||
        value?.toString().trim() == '1';
  }

  /// 判断响应是否明确给出布尔状态，区分未选中与缺失字段。
  bool _hasBooleanState(Object? value) =>
      value is bool ||
      value == 0 ||
      value == 1 ||
      const {
        '0',
        '1',
        'false',
        'true',
      }.contains(value?.toString().trim().toLowerCase());

  /// 判断响应是否明确给出非负整数，区分零与缺失字段。
  bool _hasNonNegativeInteger(Object? value) {
    if (value is num) return value >= 0 && value == value.roundToDouble();
    final parsed = int.tryParse(value?.toString().trim() ?? '', radix: 10);
    return parsed != null && parsed >= 0;
  }

  /// 读取关系接口的 attribute；2 表示已关注，6 表示双方互相关注。
  bool _isFollowingAttribute(Object? value) {
    final int attribute = _readInteger(value);
    return attribute == 2 || attribute == 6;
  }

  /// 兼容收藏状态接口的 count、favoured 和 favorited 三种返回字段。
  bool _readFavoriteState(Map<Object?, Object?> data) {
    if (_readInteger(data['count']) > 0) {
      return true;
    }
    return _readBool(data['favoured'] ?? data['favorited']);
  }

  /// 把接口中的数字或数字字符串解析为整数，异常值回退为零。
  int _readInteger(Object? value) {
    if (value is num) {
      return value.toInt();
    }
    return int.tryParse(value?.toString().trim() ?? '') ?? 0;
  }

  /// 读取必须大于零的收藏夹编号，避免向写接口发送默认零值。
  int _readPositiveInteger(Object? value) {
    final int number = _readInteger(value);
    return number > 0 ? number : 0;
  }

  /// 使用共享连接发送带 Cookie 的 GET 或保留正文的表单 POST。
  static Future<BilibiliInteractionResponse> _requestDefault(
    Uri endpoint, {
    required String cookieHeader,
    String? body,
  }) async {
    try {
      final response = await AppHttpTransport.shared.send(
        uri: endpoint,
        method: body == null ? 'GET' : 'POST',
        bodyBytes: body == null ? null : utf8.encode(body),
        followRedirects: false,
        headers: buildBilibiliInteractionRequestHeaders(
          cookieHeader: cookieHeader,
          hasBody: body != null,
        ),
      );
      return BilibiliInteractionResponse(
        statusCode: response.statusCode,
        body: response.bodyUtf8,
      );
    } on SocketException {
      throw const BilibiliInteractionException('无法连接 B 站互动服务，请检查网络后重试。');
    } on HttpException {
      throw const BilibiliInteractionException('B 站互动网络响应异常，请稍后重试。');
    }
  }
}

/// 保存互动请求期间临时使用的 Cookie 和 CSRF，不向页面模型暴露具体值。
class _InteractionSession {
  /// 创建一次仅存在于当前异步调用链中的会话上下文。
  const _InteractionSession({
    required this.cookieHeader,
    required this.csrf,
    required this.accountMid,
    required this.generation,
    required this.revision,
  });

  final String cookieHeader;
  final String csrf;
  final int accountMid;
  final int generation, revision;
}
