import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:focubili/services/app_behavior_preferences_service.dart';
import 'package:focubili/services/bilibili_auth_service.dart';
import 'package:focubili/services/bilibili_interaction_service.dart';
import 'package:focubili/services/cache_lifecycle.dart';

/// 为互动服务测试提供可控的账号只读状态。
class _InteractionBehaviorPreferences extends AppBehaviorPreferencesService {
  /// 创建指定只读状态的测试偏好服务。
  _InteractionBehaviorPreferences({required this.readOnly});

  final bool readOnly;

  /// 返回当前测试指定的账号只读状态。
  @override
  Future<bool> loadAccountReadOnly() async => readOnly;
}

class _DelayedWritePreference extends AppBehaviorPreferencesService {
  /// 允许指定进入暂停前可完成的偏好读取次数。
  _DelayedWritePreference({this.readsBeforeDelay = 0});

  final int readsBeforeDelay;
  int _reads = 0;
  final started = Completer<void>(), release = Completer<void>();

  /// 暂停偏好读取，让测试可以在写入门禁内切换账号。
  @override
  Future<bool> loadAccountReadOnly() async {
    if (_reads++ < readsBeforeDelay) return false;
    started.complete();
    await release.future;
    return false;
  }
}

/// 提供内存 Cookie 容器，让互动服务测试可以模拟已登录和未登录状态。
class _InteractionCookieStore implements BilibiliCookieStore {
  /// 创建带指定 Cookie 的测试容器。
  _InteractionCookieStore({this.cookies = ''});

  String cookies;

  /// 返回当前测试 Cookie 请求头。
  @override
  Future<String> readCookies() async => cookies;

  /// 保存登录服务验证过的 Cookie 请求头。
  @override
  Future<void> replaceCookies(String cookieHeader) async {
    cookies = cookieHeader;
  }

  /// 清空测试容器中的 B 站 Cookie。
  @override
  Future<void> clearBilibiliCookies() async {
    cookies = '';
  }
}

/// 返回固定的官方账号状态，让互动服务只测试自己的会话门禁逻辑。
class _InteractionAuthApi implements BilibiliAuthApi {
  /// 创建一个记录调用次数的账号状态测试客户端。
  _InteractionAuthApi();

  int navigationCalls = 0;
  final List<String> verifiedHeaders = [];

  /// 返回一份最小的已登录 `/nav` 响应。
  @override
  Future<BilibiliNavResponse> requestNavigation(String cookieHeader) async {
    navigationCalls += 1;
    verifiedHeaders.add(cookieHeader);
    return const BilibiliNavResponse(
      statusCode: 200,
      body: '{"code":0,"data":{"isLogin":true,"mid":42,"uname":"测试账号"}}',
    );
  }
}

class _HeldInteractionNavigation implements BilibiliAuthApi {
  final seen = Completer<String>(), release = Completer<void>();
  int calls = 0;

  @override
  Future<BilibiliNavResponse> requestNavigation(String cookieHeader) async {
    calls++;
    seen.complete(cookieHeader);
    await release.future;
    return const BilibiliNavResponse(
      statusCode: 200,
      body: '{"code":0,"data":{"isLogin":true,"mid":42,"uname":"测试账号"}}',
    );
  }
}

/// 记录互动请求并按接口路径返回可控的业务响应。
class _RecordedInteractionRequest {
  /// 创建一个使用指定接口响应映射的请求记录器。
  _RecordedInteractionRequest({Map<String, String>? responses})
    : _responses = responses ?? <String, String>{};

  final Map<String, String> _responses;
  final List<Uri> endpoints = <Uri>[];
  final List<String> cookieHeaders = <String>[];
  final List<String?> bodies = <String?>[];

  /// 记录请求，优先采用含查询参数的分页样本，再按路径匹配响应。
  Future<BilibiliInteractionResponse> call(
    Uri endpoint, {
    required String cookieHeader,
    String? body,
  }) async {
    endpoints.add(endpoint);
    cookieHeaders.add(cookieHeader);
    bodies.add(body);
    return BilibiliInteractionResponse(
      statusCode: 200,
      body:
          _responses[endpoint.toString()] ??
          _responses[endpoint.path] ??
          '{"code":0,"data":{}}',
    );
  }
}

/// 把表单正文解析成易于断言的键值对象。
Map<String, String> _formFields(String? body) {
  if (body == null) {
    return <String, String>{};
  }
  return Uri.splitQueryString(body);
}

/// 创建一份使用内存 Cookie 和固定账号状态的互动服务。
BilibiliInteractionService _createInteractionService({
  required _RecordedInteractionRequest request,
  String cookies = 'SESSDATA=session; bili_jct=csrf-token',
  bool readOnly = false,
}) {
  return BilibiliInteractionService(
    authService: BilibiliAuthService(
      cookieStore: _InteractionCookieStore(cookies: cookies),
      api: _InteractionAuthApi(),
    ),
    request: request.call,
    behaviorPreferencesService: _InteractionBehaviorPreferences(
      readOnly: readOnly,
    ),
  );
}

class _HeldFinalCookies extends _InteractionCookieStore {
  _HeldFinalCookies() : super(cookies: 'SESSDATA=fixture; bili_jct=fixture');
  final entered = Completer<void>(), release = Completer<void>();
  bool armed = false;
  @override
  Future<String> readCookies() async {
    if (armed) {
      if (!entered.isCompleted) entered.complete();
      await release.future;
    }
    return super.readCookies();
  }
}

void main() {
  // 只读查询按当前账号分页，普通收藏夹与同编号的合集必须区分。
  test('合集订阅分页识别当前账号的 type=21，异常结果保持未知', () async {
    const path = '/x/v3/fav/folder/collected/list';
    const cookie = 'SESSDATA=session';
    const url = 'https://api.bilibili.com$path';
    const secondPage = '$url?up_mid=42&pn=2&ps=20&platform=web';
    final responses = {
      path: '{"code":0,"data":{"has_more":true,"list":[{"type":11,"id":900}]}}',
      secondPage:
          '{"code":0,"data":{"has_more":false,"list":[{"type":21,"id":900}]}}',
    };
    final request = _RecordedInteractionRequest(responses: responses);
    final service = _createInteractionService(
      request: request,
      cookies: cookie,
      readOnly: true,
    );

    expect(await service.loadCollectionSubscribedState(0), isFalse);
    expect(await service.loadCollectionSubscribedState(-1), isFalse);
    expect(request.endpoints, isEmpty);
    expect(await service.loadCollectionSubscribedState(900), isTrue);
    expect(request.endpoints.map((uri) => uri.toString()), [
      '$url?up_mid=42&pn=1&ps=20&platform=web',
      secondPage,
    ]);
    expect(request.cookieHeaders, everyElement(cookie));
    expect(request.bodies, everyElement(isNull));
    responses[secondPage] =
        '{"code":0,"data":{"list":[{"type":21,"id":901}],"count":2}}';
    expect(await service.loadCollectionSubscribedState(900), isFalse);
    responses[path] =
        '{"code":0,"data":{"count":0,"list":[],"has_more":false}}';
    expect(await service.loadCollectionSubscribedState(900), isFalse);

    const unknownStates = [
      '{"code":0,"data":{}}',
      '{"code":0,"data":{"list":null}}',
      '{"code":0,"data":{"list":[],"has_more":true}}',
      '{"code":0,"data":{"list":[{"id":900}]}}',
    ];
    for (final body in unknownStates) {
      responses[path] = body;
      await expectLater(
        service.loadCollectionSubscribedState(900),
        throwsA(
          isA<BilibiliInteractionException>().having(
            (error) => error.toString(),
            '提示',
            '无法确认合集订阅状态，请稍后重试。',
          ),
        ),
        reason: body,
      );
    }
  });

  test('合集订阅与取消订阅发送各自的 POST 表单和 CSRF', () async {
    final request = _RecordedInteractionRequest();
    final service = _createInteractionService(request: request);
    await service.setCollectionSubscribed(seasonId: 900, subscribe: true);
    await service.setCollectionSubscribed(seasonId: 900, subscribe: false);

    expect(request.endpoints.map((uri) => uri.path), [
      '/x/v3/fav/season/fav',
      '/x/v3/fav/season/unfav',
    ]);
    expect(request.bodies, everyElement(isNotNull));
    expect(
      request.bodies.map(_formFields),
      everyElement({
        'season_id': '900',
        'platform': 'web',
        'csrf': 'csrf-token',
        'csrf_token': 'csrf-token',
      }),
    );
  });

  /// 验证订阅和取消订阅都必须收到 JSON 整数业务码。
  test('合集写入收到 HTTP 200 但没有有效业务码时抛出异常', () async {
    const favPath = '/x/v3/fav/season/fav';
    const unfavPath = '/x/v3/fav/season/unfav';
    final responses = <String, String>{};
    final request = _RecordedInteractionRequest(responses: responses);
    final service = _createInteractionService(request: request);

    for (final body in [
      '{}',
      '{"message":"error"}',
      '{"code":"invalid"}',
      '{"code":"0"}',
    ]) {
      responses[favPath] = body;
      responses[unfavPath] = body;
      for (final subscribe in [true, false]) {
        await expectLater(
          service.setCollectionSubscribed(seasonId: 900, subscribe: subscribe),
          throwsA(
            isA<BilibiliInteractionException>().having(
              (error) => error.toString(),
              '提示',
              'B 站未返回明确结果，请刷新合集页面查看。',
            ),
          ),
        );
      }
    }
  });

  test('账号只读时合集同步连会话验证请求也不会发送', () async {
    final request = _RecordedInteractionRequest();
    final nav = _InteractionAuthApi();
    final service = BilibiliInteractionService(
      authService: BilibiliAuthService(
        cookieStore: _InteractionCookieStore(
          cookies: 'SESSDATA=session; bili_jct=csrf-token',
        ),
        api: nav,
      ),
      request: request.call,
      behaviorPreferencesService: _InteractionBehaviorPreferences(
        readOnly: true,
      ),
    );
    await expectLater(
      service.setCollectionSubscribed(seasonId: 900, subscribe: true),
      throwsA(
        isA<BilibiliInteractionException>().having(
          (error) => error.toString(),
          '提示',
          contains('账号只读'),
        ),
      ),
    );
    expect(nav.navigationCalls, 0);
    expect(request.endpoints, isEmpty);
  });

  test('未登录、缺少 CSRF 或编号无效时拒绝写入合集订阅', () async {
    final request = _RecordedInteractionRequest();
    for (final (cookies, seasonId, message) in [
      ('', 900, '请先登录'),
      ('SESSDATA=session', 900, '缺少安全校验信息'),
      ('SESSDATA=session; bili_jct=csrf-token', 0, '合集编号无效'),
    ]) {
      final service = _createInteractionService(
        request: request,
        cookies: cookies,
      );
      await expectLater(
        service.setCollectionSubscribed(seasonId: seasonId, subscribe: false),
        throwsA(
          isA<BilibiliInteractionException>().having(
            (error) => error.toString(),
            '提示',
            contains(message),
          ),
        ),
      );
    }
    expect(request.endpoints, isEmpty);
  });

  test('验证会话后切换账号时拒绝写入合集订阅', () async {
    final request = _RecordedInteractionRequest();
    final prefs = _DelayedWritePreference(readsBeforeDelay: 1);
    final service = BilibiliInteractionService(
      authService: BilibiliAuthService(
        cookieStore: _InteractionCookieStore(
          cookies: 'SESSDATA=session; bili_jct=csrf-token',
        ),
        api: _InteractionAuthApi(),
      ),
      request: request.call,
      behaviorPreferencesService: prefs,
    );
    final assertion = expectLater(
      service.setCollectionSubscribed(seasonId: 900, subscribe: true),
      throwsA(
        isA<BilibiliInteractionException>().having(
          (error) => error.toString(),
          '提示',
          contains('账号已切换'),
        ),
      ),
    );
    await prefs.started.future;
    CacheLifecycle.accountChanged();
    prefs.release.complete();
    await assertion;
    expect(request.endpoints, isEmpty);
  });

  const info = '/x/v3/fav/folder/info';
  const edit = '/x/v3/fav/folder/edit';
  String folderInfo({
    Object? attr = 2,
    int mid = 42,
    int id = 7,
    String title = '原标题',
    bool includeIntro = true,
    String intro = '保留简介',
  }) => jsonEncode({
    'code': 0,
    'data': {
      'id': id,
      'upper': {'mid': mid},
      'attr': attr,
      'title': title,
      'cover': 'https://i0.hdslb.com/a.jpg?x=1',
      if (includeIntro) 'intro': intro,
    },
  });

  test('收藏夹编辑仅提交确认字段并保持最新非编辑元数据', () async {
    final responses = <String, String>{info: folderInfo()};
    final requests = _RecordedInteractionRequest(responses: responses);
    final service = _createInteractionService(request: requests);
    final original = await service.loadFavoriteFolderForEdit(
      mediaId: 7,
      expectedMid: 42,
      isCurrent: () => true,
    );
    expect(original, (title: '原标题', isPrivate: false, canRename: true));
    responses[info] = folderInfo(intro: '后来从官网更新的简介');
    final updated = await service.editFavoriteFolder(
      mediaId: 7,
      expectedMid: 42,
      original: original,
      title: '新标题',
      isPrivate: true,
      isCurrent: () => true,
    );
    expect(updated, (title: '新标题', isPrivate: true, canRename: true));
    expect(requests.endpoints.map((endpoint) => endpoint.path), [
      info,
      info,
      edit,
    ]);
    expect(requests.endpoints.first.queryParameters, {'media_id': '7'});
    expect(_formFields(requests.bodies.last), {
      'media_id': '7',
      'title': '新标题',
      'privacy': '1',
      'intro': '后来从官网更新的简介',
      'cover': 'https://i0.hdslb.com/a.jpg?x=1',
      'csrf': 'csrf-token',
      'csrf_token': 'csrf-token',
    });
  });

  test('默认收藏夹只改可见性并保留名称', () async {
    final requests = _RecordedInteractionRequest(
      responses: {info: folderInfo(attr: 0)},
    );
    final service = _createInteractionService(request: requests);
    final original = await service.loadFavoriteFolderForEdit(
      mediaId: 7,
      expectedMid: 42,
      isCurrent: () => true,
    );
    expect(original.canRename, isFalse);
    await expectLater(
      service.editFavoriteFolder(
        mediaId: 7,
        expectedMid: 42,
        original: original,
        title: '不允许的名称',
        isPrivate: true,
        isCurrent: () => true,
      ),
      throwsA(isA<BilibiliInteractionException>()),
    );
    expect(requests.bodies.whereType<String>(), isEmpty);
    await service.editFavoriteFolder(
      mediaId: 7,
      expectedMid: 42,
      original: original,
      title: original.title,
      isPrivate: true,
      isCurrent: () => true,
    );
    expect(_formFields(requests.bodies.last)['title'], original.title);
    expect(_formFields(requests.bodies.last)['privacy'], '1');
  });

  test('不属于本账号、未确认可见性或资料不完整的收藏夹不写入', () async {
    for (final response in [
      folderInfo(mid: 99),
      folderInfo(id: 8),
      folderInfo(attr: null),
      folderInfo(includeIntro: false),
      folderInfo(title: '已在官网改名'),
      '{"data":{}}',
    ]) {
      final requests = _RecordedInteractionRequest(responses: {info: response});
      final service = _createInteractionService(request: requests);
      await expectLater(
        service.editFavoriteFolder(
          mediaId: 7,
          expectedMid: 42,
          original: (title: '原标题', isPrivate: false, canRename: true),
          title: '新标题',
          isPrivate: true,
          isCurrent: () => true,
        ),
        throwsA(isA<BilibiliInteractionException>()),
      );
      expect(requests.bodies.whereType<String>(), isEmpty);
    }
  });

  test('账号只读或编辑失效不发写请求；缺失响应码不报告保存成功', () async {
    final readOnly = _RecordedInteractionRequest();
    const original = (title: '原标题', isPrivate: false, canRename: true);
    Future<FavoriteFolderEditable> save(
      BilibiliInteractionService service,
      bool Function() current,
    ) => service.editFavoriteFolder(
      mediaId: 7,
      expectedMid: 42,
      original: original,
      title: '新标题',
      isPrivate: true,
      isCurrent: current,
    );
    await expectLater(
      save(
        _createInteractionService(request: readOnly, readOnly: true),
        () => true,
      ),
      throwsA(isA<BilibiliInteractionException>()),
    );
    expect(readOnly.endpoints, isEmpty);
    final stale = _RecordedInteractionRequest(responses: {info: folderInfo()});
    await expectLater(
      save(_createInteractionService(request: stale), () => false),
      throwsA(isA<BilibiliInteractionException>()),
    );
    expect(stale.endpoints, isEmpty);
    final malformed = _RecordedInteractionRequest(
      responses: {info: folderInfo(), edit: '{"data":{}}'},
    );
    await expectLater(
      save(_createInteractionService(request: malformed), () => true),
      throwsA(isA<BilibiliInteractionException>()),
    );
    expect(malformed.endpoints.map((endpoint) => endpoint.path), [info, edit]);
  });

  test('确认后读取资料期间切换账号 不会发出编辑请求', () async {
    final entered = Completer<void>(), release = Completer<void>();
    final requests = <String?>[];
    final auth = BilibiliAuthService(
      cookieStore: _InteractionCookieStore(
        cookies: 'SESSDATA=fixture; bili_jct=fixture',
      ),
      api: _InteractionAuthApi(),
    );
    final service = BilibiliInteractionService(
      authService: auth,
      behaviorPreferencesService: _InteractionBehaviorPreferences(
        readOnly: false,
      ),
      request: (endpoint, {required cookieHeader, body}) async {
        requests.add(body);
        entered.complete();
        await release.future;
        return BilibiliInteractionResponse(statusCode: 200, body: folderInfo());
      },
    );
    final operation = service.editFavoriteFolder(
      mediaId: 7,
      expectedMid: 42,
      original: (title: '原标题', isPrivate: false, canRename: true),
      title: '新标题',
      isPrivate: true,
      isCurrent: () => true,
    );
    final asserted = expectLater(
      operation,
      throwsA(isA<BilibiliInteractionException>()),
    );
    await entered.future;
    CacheLifecycle.accountChanged();
    release.complete();
    await asserted;
    expect(requests, [null]);
  });

  test(
    'native cookie rotation while verifying account cannot make a private write',
    () async {
      const verifiedCookie = 'SESSDATA=fixture-a; bili_jct=fixture-csrf-a';
      final cookies = _InteractionCookieStore(cookies: verifiedCookie);
      final nav = _HeldInteractionNavigation();
      final request = _RecordedInteractionRequest();
      final auth = BilibiliAuthService(cookieStore: cookies, api: nav);
      final service = BilibiliInteractionService(
        authService: auth,
        request: request.call,
        behaviorPreferencesService: _InteractionBehaviorPreferences(
          readOnly: false,
        ),
      );

      final generation = auth.accountMutationGeneration;
      final operation = service.createFavoriteFolder(
        title: '测试私密夹',
        isPrivate: true,
      );
      // Record the outcome rather than allowing an unhandled async exception.
      final outcome = operation.then<Object>(
        (result) => result,
        onError: (Object error) => error,
      );
      expect(await nav.seen.future, verifiedCookie);
      // The platform cookie jar can rotate without a Dart login/logout.
      cookies.cookies = 'SESSDATA=fixture-b; bili_jct=fixture-csrf-b';
      expect(auth.accountMutationGeneration, generation);
      nav.release.complete();

      final result = await outcome;
      expect(request.bodies.whereType<String>(), isEmpty);
      expect(result, isA<BilibiliInteractionException>());
      expect(nav.calls, 1);
    },
  );

  test('stable bulk writes reuse the exact verified header and CSRF', () async {
    const header = 'SESSDATA=fixture; bili_jct=fixture%2Dcsrf';
    final authApi = _InteractionAuthApi();
    final request = _RecordedInteractionRequest(
      responses: {
        '/x/v3/fav/folder/created/list-all':
            '{"code":0,"data":{"list":[{"id":17,"title":"目标","fav_state":0}]}}',
      },
    );
    final service = BilibiliInteractionService(
      authService: BilibiliAuthService(
        cookieStore: _InteractionCookieStore(cookies: header),
        api: authApi,
      ),
      request: request.call,
      behaviorPreferencesService: _InteractionBehaviorPreferences(
        readOnly: false,
      ),
    );

    expect(
      await service.addToVerifiedFavoriteFolder(
        aid: 47,
        mediaId: 17,
        expectedMid: 42,
        isCurrent: () => true,
      ),
      isTrue,
    );
    expect(authApi.verifiedHeaders, [header, header]);
    expect(request.cookieHeaders, [header, header]);
    expect(
      _formFields(request.bodies.singleWhere((body) => body != null)),
      containsPair('csrf_token', 'fixture-csrf'),
    );
  });

  test(
    'selection or rule changes during the final cookie read cancel the bulk write',
    () async {
      final prefs = _DelayedWritePreference();
      final cookies = _HeldFinalCookies();
      final request = _RecordedInteractionRequest(
        responses: {
          '/x/v3/fav/folder/created/list-all':
              '{"code":0,"data":{"list":[{"id":17,"title":"目标","fav_state":0}]}}',
        },
      );
      final api = BilibiliInteractionService(
        authService: BilibiliAuthService(
          cookieStore: cookies,
          api: _InteractionAuthApi(),
        ),
        request: request.call,
        behaviorPreferencesService: prefs,
      );
      var current = true;
      final rejected = expectLater(
        api.addToVerifiedFavoriteFolder(
          aid: 47,
          mediaId: 17,
          expectedMid: 42,
          isCurrent: () => current,
        ),
        throwsA(isA<BilibiliInteractionException>()),
      );
      await prefs.started.future;
      cookies.armed = true;
      prefs.release.complete();
      await cookies.entered.future;
      current = false;
      cookies.release.complete();
      await rejected;
      expect(request.bodies.whereType<String>(), isEmpty);
    },
  );

  for (final case_ in [
    (43, false, false), // 账号错
    (42, true, false), // 只读账号
    (42, false, true), // 已在夹内
    (42, false, false), // 追加
  ]) {
    test('批量收藏核实账号、只读与目录内去重，绝不移出其他夹：$case_', () async {
      final request = _RecordedInteractionRequest(
        responses: {
          '/x/v3/fav/folder/created/list-all':
              '{"code":0,"data":{"list":[{"id":17,"title":"目标","fav_state":${case_.$3 ? 1 : 0}},{"id":23,"title":"已有夹","fav_state":1}]}}',
        },
      );
      final api = _createInteractionService(
        request: request,
        readOnly: case_.$2,
      );
      final op = api.addToVerifiedFavoriteFolder(
        aid: 47,
        mediaId: 17,
        expectedMid: case_.$1,
        isCurrent: () => true,
      );
      if (case_.$1 != 42 || case_.$2) {
        await expectLater(op, throwsA(isA<BilibiliInteractionException>()));
        expect(request.bodies.whereType<String>(), isEmpty);
      } else {
        expect(await op, !case_.$3);
        final writes = request.bodies.whereType<String>().toList();
        if (case_.$3) {
          expect(writes, isEmpty);
        } else {
          expect(writes, hasLength(1));
          expect(
            _formFields(writes.single),
            containsPair('add_media_ids', '17'),
          );
          expect(_formFields(writes.single), containsPair('del_media_ids', ''));
        }
      }
    });
  }

  /// 验证默认只读门禁会在真正发起账号写请求前拒绝操作。
  test('账号只读开启时不发起互动写请求', () async {
    final _RecordedInteractionRequest request = _RecordedInteractionRequest();
    final BilibiliInteractionService service = _createInteractionService(
      request: request,
      readOnly: true,
    );

    await expectLater(
      service.setLiked(aid: 123, liked: true),
      throwsA(
        isA<BilibiliInteractionException>().having(
          (BilibiliInteractionException error) => error.message,
          'message',
          contains('账号只读'),
        ),
      ),
    );
    expect(request.endpoints, isEmpty);
  });

  /// 验证未登录时不会调用任何互动写接口。
  test('未登录时不发起互动请求', () async {
    final _RecordedInteractionRequest request = _RecordedInteractionRequest();
    final BilibiliInteractionService service = _createInteractionService(
      request: request,
      cookies: '',
    );

    await expectLater(
      service.setLiked(aid: 123, liked: true),
      throwsA(isA<BilibiliInteractionException>()),
    );
    expect(request.endpoints, isEmpty);
  });

  /// 验证关注、点赞、投币和收藏请求携带正确的接口路径及表单参数。
  test('互动写操作使用正确的接口和 CSRF 参数', () async {
    final _RecordedInteractionRequest request = _RecordedInteractionRequest();
    final BilibiliInteractionService service = _createInteractionService(
      request: request,
      cookies: 'SESSDATA=session; bili_jct=csrf%2Btoken',
    );

    await service.setFollowing(mid: 42, following: false);
    await service.setLiked(aid: 123, liked: true);
    await service.addCoin(aid: 123, multiply: 2);
    await service.setFavorited(aid: 123, favorited: true, mediaId: 987);

    expect(request.endpoints.map((Uri endpoint) => endpoint.path), <String>[
      '/x/relation/modify',
      '/x/web-interface/archive/like',
      '/x/web-interface/coin/add',
      '/x/v3/fav/resource/deal',
    ]);
    final List<Map<String, String>> forms = request.bodies
        .map(_formFields)
        .toList(growable: false);
    expect(forms[0], <String, String>{
      'fid': '42',
      'act': '2',
      're_src': '11',
      'csrf': 'csrf+token',
      'csrf_token': 'csrf+token',
    });
    expect(forms[1], <String, String>{
      'aid': '123',
      'like': '1',
      'csrf': 'csrf+token',
      'csrf_token': 'csrf+token',
    });
    expect(forms[2], <String, String>{
      'aid': '123',
      'multiply': '2',
      'select_like': '0',
      'csrf': 'csrf+token',
      'csrf_token': 'csrf+token',
    });
    expect(forms[3], <String, String>{
      'rid': '123',
      'type': '2',
      'add_media_ids': '987',
      'del_media_ids': '',
      'platform': 'web',
      'csrf': 'csrf+token',
      'csrf_token': 'csrf+token',
    });
    expect(request.cookieHeaders, everyElement(contains('SESSDATA=session')));
  });

  /// 验证收藏时没有传入收藏夹编号会先读取第一个可用收藏夹。
  test('收藏缺少收藏夹编号时读取默认收藏夹', () async {
    final _RecordedInteractionRequest request = _RecordedInteractionRequest(
      responses: <String, String>{
        '/x/v3/fav/folder/created/list-all':
            '{"code":0,"data":{"list":[{"id":456}]}}',
      },
    );
    final BilibiliInteractionService service = _createInteractionService(
      request: request,
    );

    await service.setFavorited(aid: 123, favorited: true);

    expect(request.endpoints.map((Uri endpoint) => endpoint.path), <String>[
      '/x/v3/fav/folder/created/list-all',
      '/x/v3/fav/resource/deal',
    ]);
    expect(request.endpoints.first.queryParameters, <String, String>{
      'up_mid': '42',
      'type': '2',
      'rid': '123',
    });
    expect(_formFields(request.bodies.last)['add_media_ids'], '456');
  });

  /// 验证关系 attribute、布尔型点赞和 count 收藏状态都能正确解析。
  test('视频状态兼容关系属性、布尔点赞和收藏数量', () async {
    final _RecordedInteractionRequest request = _RecordedInteractionRequest(
      responses: <String, String>{
        '/x/relation': '{"code":0,"data":{"attribute":6}}',
        '/x/web-interface/archive/has/like': '{"code":0,"data":true}',
        '/x/web-interface/archive/coins': '{"code":0,"data":{"multiply":1}}',
        '/x/v3/fav/resource/has': '{"code":0,"data":{"count":1}}',
        '/x/v3/fav/folder/created/list-all':
            '{"code":0,"data":{"list":[{"id":987,"fav_state":1}]}}',
      },
    );
    final BilibiliInteractionService service = _createInteractionService(
      request: request,
    );

    final BilibiliInteractionState state = await service.loadVideoState(
      bvid: 'BV1GJ411x7h7',
      aid: 123,
      ownerMid: 42,
    );

    expect(state.isFollowing, isTrue);
    expect(state.isLiked, isTrue);
    expect(state.isCoined, isTrue);
    expect(state.coinCount, 1);
    expect(state.isFavorited, isTrue);
    expect(state.favoriteMediaId, 987);
    expect(state.favoriteMediaIds, <int>{987});
    expect(request.endpoints.first.path, '/x/relation');
    expect(request.endpoints.first.queryParameters['fid'], '42');
  });

  /// 验证一个可选状态接口失败不会丢掉已经成功返回的其他互动状态。
  test('单个状态接口失败时保留其他成功状态', () async {
    final _RecordedInteractionRequest request = _RecordedInteractionRequest(
      responses: <String, String>{
        '/x/relation': '{"code":-400,"message":"关系状态暂不可用"}',
        '/x/web-interface/archive/has/like': '{"code":0,"data":1}',
        '/x/web-interface/archive/coins': '{"code":0,"data":{"multiply":1}}',
        '/x/v3/fav/resource/has': '{"code":0,"data":{"count":1}}',
        '/x/v3/fav/folder/created/list-all':
            '{"code":0,"data":{"list":[{"id":987,"fav_state":1}]}}',
      },
    );
    final BilibiliInteractionService service = _createInteractionService(
      request: request,
    );

    final BilibiliInteractionState state = await service.loadVideoState(
      bvid: 'BV1GJ411x7h7',
      aid: 123,
      ownerMid: 42,
    );

    expect(state.isFollowing, isFalse);
    expect(state.isLiked, isTrue);
    expect(state.isCoined, isTrue);
    expect(state.coinCount, 1);
    expect(state.isFavorited, isTrue);
    expect(state.favoriteMediaId, 987);
    expect(state.favoriteMediaIds, <int>{987});
  });

  /// 验证取消收藏会选择实际包含视频的收藏夹，而不是盲目使用第一个目录。
  test('取消收藏选择包含视频的收藏夹', () async {
    final _RecordedInteractionRequest request = _RecordedInteractionRequest(
      responses: <String, String>{
        '/x/v3/fav/folder/created/list-all':
            '{"code":0,"data":{"list":['
            '{"id":111,"fav_state":0},{"id":222,"fav_state":1}]}}',
      },
    );
    final BilibiliInteractionService service = _createInteractionService(
      request: request,
    );

    await service.setFavorited(aid: 123, favorited: false);

    expect(_formFields(request.bodies.last)['del_media_ids'], '222');
  });

  /// 验证互关 attribute 仍属于当前账号已关注该 UP 主。
  test('互关关系被识别为已关注', () async {
    final _RecordedInteractionRequest request = _RecordedInteractionRequest(
      responses: <String, String>{
        '/x/relation': '{"code":0,"data":{"attribute":6}}',
      },
    );
    final BilibiliInteractionService service = _createInteractionService(
      request: request,
    );

    expect(await service.loadFollowingState(42), isTrue);
  });

  /// 验证收藏夹选择面板能读取名称、数量和当前视频所在状态。
  test('收藏夹列表包含展示信息和当前收藏状态', () async {
    final _RecordedInteractionRequest request = _RecordedInteractionRequest(
      responses: <String, String>{
        '/x/v3/fav/folder/created/list-all':
            '{"code":0,"data":{"list":['
            '{"id":111,"title":"稍后学习","media_count":12,"fav_state":1},'
            '{"id":222,"title":"编程","media_count":3,"fav_state":0},'
            '{"id":0,"title":"无效"}]}}',
      },
    );
    final BilibiliInteractionService service = _createInteractionService(
      request: request,
    );

    final List<BilibiliFavoriteFolder> folders = await service
        .loadFavoriteFolders(aid: 123);

    expect(folders, hasLength(2));
    expect(folders.first.mediaId, 111);
    expect(folders.first.title, '稍后学习');
    expect(folders.first.mediaCount, 12);
    expect(folders.first.containsVideo, isTrue);
    expect(folders.last.containsVideo, isFalse);
  });

  /// 验证新建收藏夹后可把当前视频加入返回的目录编号。
  test('创建收藏夹并收藏到新目录', () async {
    final _RecordedInteractionRequest request = _RecordedInteractionRequest(
      responses: <String, String>{
        '/x/v3/fav/folder/add': '{"code":0,"data":{"id":333}}',
      },
    );
    final BilibiliInteractionService service = _createInteractionService(
      request: request,
    );

    final BilibiliFavoriteFolder folder = await service.createFavoriteFolder(
      title: ' 新收藏夹 ',
    );
    await service.setFavoriteFolder(
      aid: 123,
      mediaId: folder.mediaId,
      favorited: true,
    );

    expect(folder.mediaId, 333);
    expect(folder.title, '新收藏夹');
    expect(request.endpoints.map((Uri endpoint) => endpoint.path), <String>[
      '/x/v3/fav/folder/add',
      '/x/v3/fav/resource/deal',
    ]);
    expect(_formFields(request.bodies.first), containsPair('privacy', '0'));
    expect(
      _formFields(request.bodies.last),
      containsPair('add_media_ids', '333'),
    );
  });

  test(
    'logout while checking write permission never sends the old private form',
    () async {
      final prefs = _DelayedWritePreference();
      final req = _RecordedInteractionRequest();
      final auth = BilibiliAuthService(
        cookieStore: _InteractionCookieStore(
          cookies: 'SESSDATA=test; bili_jct=test',
        ),
        api: _InteractionAuthApi(),
      );
      final service = BilibiliInteractionService(
        authService: auth,
        request: req.call,
        behaviorPreferencesService: prefs,
      );
      final rejected = expectLater(
        service.createFavoriteFolder(title: 'A', isPrivate: true),
        throwsA(isA<BilibiliInteractionException>()),
      );
      await prefs.started.future;
      await auth.clearBilibiliSession();
      prefs.release.complete();
      await rejected;
      expect(req.endpoints, isEmpty);
    },
  );

  test(
    'private remote folder encodes privacy=1 once; errors never fall back to public',
    () async {
      for (final code in [0, -400]) {
        final request = _RecordedInteractionRequest(
          responses: {
            '/x/v3/fav/folder/add': '{"code":$code,"data":{"id":333}}',
          },
        );
        final service = _createInteractionService(request: request);
        final action = service.createFavoriteFolder(
          title: '私密 & 资料',
          isPrivate: true,
        );
        if (code == 0) {
          expect((await action).mediaId, 333);
        } else {
          await expectLater(
            action,
            throwsA(isA<BilibiliInteractionException>()),
          );
        }
        expect(request.endpoints.single.path, '/x/v3/fav/folder/add');
        expect(
          _formFields(request.bodies.single),
          containsPair('privacy', '1'),
        );
        expect(
          _formFields(request.bodies.single),
          containsPair('title', '私密 & 资料'),
        );
      }
    },
  );

  /// 验证多个新增和移除目录会被编码到同一次收藏请求中。
  test('收藏夹批量更新同时提交新增和移除编号', () async {
    final _RecordedInteractionRequest request = _RecordedInteractionRequest();
    final BilibiliInteractionService service = _createInteractionService(
      request: request,
    );

    await service.setFavoriteFolders(
      aid: 123,
      addMediaIds: const <int>[333, 222, 333],
      deleteMediaIds: const <int>[111, 444],
    );

    expect(request.endpoints, hasLength(1));
    expect(request.endpoints.single.path, '/x/v3/fav/resource/deal');
    final Map<String, String> form = _formFields(request.bodies.single);
    expect(form['add_media_ids']!.split(',').toSet(), <String>{'222', '333'});
    expect(form['del_media_ids']!.split(',').toSet(), <String>{'111', '444'});
  });

  /// 验证网页互动请求头包含 Cookie、来源页、Origin 和正确表单类型。
  test('互动写请求使用完整网页来源请求头', () {
    final Map<String, String> headers = buildBilibiliInteractionRequestHeaders(
      cookieHeader: 'SESSDATA=session; bili_jct=csrf',
      hasBody: true,
    );

    expect(headers['cookie'], contains('SESSDATA=session'));
    expect(headers['referer'], 'https://www.bilibili.com/');
    expect(headers['Origin'], 'https://www.bilibili.com');
    expect(
      headers['content-type'],
      'application/x-www-form-urlencoded; charset=utf-8',
    );
  });

  /// 验证投币数量只能是界面允许的一枚或两枚。
  test('投币拒绝一枚和两枚以外的数量', () async {
    final _RecordedInteractionRequest request = _RecordedInteractionRequest();
    final BilibiliInteractionService service = _createInteractionService(
      request: request,
    );

    await expectLater(
      service.addCoin(aid: 123, multiply: 3),
      throwsA(isA<BilibiliInteractionException>()),
    );
    expect(request.endpoints, isEmpty);
  });
}
