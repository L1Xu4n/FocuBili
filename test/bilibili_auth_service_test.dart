import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:focubili/features/profile/login_page.dart';
import 'package:focubili/platform/app_platform.dart';
import 'package:focubili/platform/platform_services.dart';
import 'package:focubili/services/bilibili_auth_service.dart';
import 'package:focubili/services/cache_lifecycle.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 用于测试的 Cookie 容器，会记录读取、替换和仅清理 B 站 Cookie 的调用。
class _RecordingCookieStore implements BilibiliCookieStore {
  /// 创建带指定初始 Cookie 的内存 Cookie 容器。
  _RecordingCookieStore({this.cookies = ''});

  String cookies;
  String? replacedCookie;
  int replaceCalls = 0;
  int clearCalls = 0;

  /// 返回测试预设的当前 Cookie 请求头。
  @override
  Future<String> readCookies() async => cookies;

  /// 记录新 Cookie 替换请求，并把它作为后续读取的唯一会话。
  @override
  Future<void> replaceCookies(String cookieHeader) async {
    replaceCalls += 1;
    replacedCookie = cookieHeader;
    cookies = cookieHeader;
  }

  /// 记录仅清理 B 站 Cookie 的请求，并清空测试内存容器。
  @override
  Future<void> clearBilibiliCookies() async {
    clearCalls += 1;
    cookies = '';
  }
}

/// 以回调形式提供可控账号状态响应的测试网络客户端。
class _CallbackAuthApi implements BilibiliAuthApi {
  /// 创建调用指定回调的测试账号状态客户端。
  _CallbackAuthApi(this._handler);

  final Future<BilibiliNavResponse> Function(String cookieHeader) _handler;
  final List<String> requestedCookies = <String>[];

  /// 记录请求 Cookie 后交给测试回调返回固定响应或抛出网络错误。
  @override
  Future<BilibiliNavResponse> requestNavigation(String cookieHeader) {
    requestedCookies.add(cookieHeader);
    return _handler(cookieHeader);
  }
}

/// 延迟一次导出快照读取，模拟退出登录发生在文件生成之前。
class _DelayedExportCookieStore extends _RecordingCookieStore {
  final response = Completer<String>();

  /// 等待测试放行合成 Cookie，不读取真实安全存储。
  @override
  Future<String> readCookies() => response.future;
}

/// 创建一份最小的、已确认登录成功的 `/nav` 响应。
BilibiliNavResponse _activeResponse() {
  return const BilibiliNavResponse(
    statusCode: HttpStatus.ok,
    body: '''
      {
        "code": 0,
        "data": {
          "isLogin": true,
          "mid": 42,
          "uname": "测试账号",
          "face": "//i0.hdslb.com/avatar.jpg"
        }
      }
    ''',
  );
}

/// 创建一份官方明确表示未登录的 `/nav` 响应。
BilibiliNavResponse _expiredResponse() {
  return const BilibiliNavResponse(
    statusCode: HttpStatus.ok,
    body: '{"code": -101, "message": "账号未登录"}',
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  /// 同一 Cookie 的并发展示共用一次 nav，强制复核和快照变化立即绕过缓存。
  test('展示缓存合并同快照请求并拒绝复用旧 Cookie', () async {
    final store = _RecordingCookieStore(
      cookies: 'SESSDATA=fixture; buvid3=one',
    );
    final reply = Completer<BilibiliNavResponse>();
    final api = _CallbackAuthApi((_) => reply.future);
    final service = BilibiliAuthService(cookieStore: store, api: api);
    final pending = Future.wait([
      service.loadCurrentSession(),
      service.loadCurrentSession(),
    ]);
    await Future<void>.delayed(Duration.zero);
    expect(api.requestedCookies, hasLength(1));
    reply.complete(_activeResponse());
    expect((await pending).every((session) => session.isActive), isTrue);
    expect((await service.loadCurrentSession()).isActive, isTrue);
    expect(api.requestedCookies, hasLength(1));

    store.cookies = 'SESSDATA=fixture; buvid3=two';
    expect((await service.loadCurrentSession()).isActive, isTrue);
    expect(api.requestedCookies.last, store.cookies);
    expect(api.requestedCookies, hasLength(2));
    await service.loadCurrentSession(forceRefresh: true);
    expect(api.requestedCookies, hasLength(3));
  });

  // 账号在快照读取期间退出时，旧快照不能进入导出文件。
  test('导出登录快照拒绝账号切换竞态与空会话', () async {
    final store = _DelayedExportCookieStore();
    final service = BilibiliAuthService(cookieStore: store);
    final pending = service.readCookieForExport();
    final rejected = expectLater(
      pending,
      throwsA(isA<BilibiliAuthException>()),
    );
    await Future<void>.delayed(Duration.zero);
    await service.clearBilibiliSession();
    store.response.complete('SESSDATA=synthetic-export');
    await rejected;
    await expectLater(
      BilibiliAuthService(
        cookieStore: _RecordingCookieStore(),
      ).readCookieForExport(),
      throwsA(isA<BilibiliAuthException>()),
    );
  });
  test('older verification cannot overwrite a newer login or logout', () async {
    for (final logout in [false, true]) {
      final oldResponse = Completer<BilibiliNavResponse>();
      final store = _RecordingCookieStore();
      final older = BilibiliAuthService(
        cookieStore: store,
        api: _CallbackAuthApi((_) => oldResponse.future),
      );
      final newer = BilibiliAuthService(
        cookieStore: store,
        api: _CallbackAuthApi(
          (_) async => BilibiliNavResponse(
            statusCode: 200,
            body: _activeResponse().body.replaceFirst('42', '43'),
          ),
        ),
      );
      final old = older.loginWithCookie('SESSDATA=old-fixture');
      final rejected = expectLater(old, throwsA(isA<BilibiliAuthException>()));
      if (logout) {
        await newer.logout();
      } else {
        await newer.loginWithCookie('SESSDATA=new-fixture');
      }
      oldResponse.complete(_activeResponse());
      await rejected;
      expect(store.cookies, logout ? '' : 'SESSDATA=new-fixture');
      expect(CacheLifecycle.accountScope, logout ? 'guest' : 'mid:43');
    }
  });

  /// 登录页复用未变化的过期会话，Cookie 改变或手动检测时重新验证。
  test('网页登录轮询只验证变化的会话，手动检测强制刷新', () async {
    final store = _RecordingCookieStore(cookies: 'SESSDATA=expired');
    final api = _CallbackAuthApi((_) async => _expiredResponse());
    final service = BilibiliAuthService(cookieStore: store, api: api);
    await service.loadCurrentSessionForWebLogin();
    await service.loadCurrentSessionForWebLogin();
    expect(api.requestedCookies, hasLength(1));
    store.cookies = 'SESSDATA=new-session';
    await service.loadCurrentSessionForWebLogin();
    await service.loadCurrentSession();
    expect(api.requestedCookies, hasLength(3));
    expect(store.clearCalls, 0);
  });

  /// 暂时断网不能被缓存成已确认的未登录状态，下一次轮询可恢复成功。
  test('网页登录轮询网络失败后会重新验证', () async {
    final store = _RecordingCookieStore(cookies: 'SESSDATA=valid');
    int calls = 0;
    final api = _CallbackAuthApi((_) async {
      if (++calls == 1) throw const SocketException('offline');
      return _activeResponse();
    });
    final service = BilibiliAuthService(cookieStore: store, api: api);
    expect(
      (await service.loadCurrentSessionForWebLogin()).status,
      BilibiliSessionStatus.networkError,
    );
    expect((await service.loadCurrentSessionForWebLogin()).isActive, isTrue);
    expect(calls, 2);
    expect(store.clearCalls, 0);
  });

  /// 验证本机没有会话 Cookie 时会显示“未登录”，且不会发起网络请求。
  test('没有 Cookie 时返回未登录且不请求账号接口', () async {
    final _RecordingCookieStore store = _RecordingCookieStore();
    final _CallbackAuthApi api = _CallbackAuthApi((String _) async {
      fail('未登录状态不应请求账号接口');
    });
    final BilibiliAuthService service = BilibiliAuthService(
      cookieStore: store,
      api: api,
    );

    final BilibiliSessionState session = await service.loadCurrentSession();

    expect(session.status, BilibiliSessionStatus.signedOut);
    expect(api.requestedCookies, isEmpty);
  });

  /// 验证存在 Cookie 且官方拒绝登录时会显示“已过期”，而不是未登录。
  test('官方返回未登录时将现有 Cookie 标记为已过期', () async {
    final _RecordingCookieStore store = _RecordingCookieStore(
      cookies: 'SESSDATA=expired; bili_jct=csrf',
    );
    final BilibiliAuthService service = BilibiliAuthService(
      cookieStore: store,
      api: _CallbackAuthApi((String _) async => _expiredResponse()),
    );

    final BilibiliSessionState session = await service.loadCurrentSession();

    expect(session.status, BilibiliSessionStatus.expired);
    expect(store.cookies, contains('SESSDATA=expired'));
  });

  /// 验证断网只显示网络错误，绝不会自动删除原有 Cookie。
  test('网络错误不清除当前 Cookie', () async {
    final _RecordingCookieStore store = _RecordingCookieStore(
      cookies: 'SESSDATA=still-valid',
    );
    final BilibiliAuthService service = BilibiliAuthService(
      cookieStore: store,
      api: _CallbackAuthApi((String _) async {
        throw const SocketException('offline');
      }),
    );

    final BilibiliSessionState session = await service.loadCurrentSession();

    expect(session.status, BilibiliSessionStatus.networkError);
    expect(store.cookies, 'SESSDATA=still-valid');
    expect(store.clearCalls, 0);
  });

  /// 验证粘贴 Cookie 会先请求官方接口，通过后才替换本机会话。
  test('有效 Cookie 通过官方验证后才写入本机 Cookie 容器', () async {
    final _RecordingCookieStore store = _RecordingCookieStore(
      cookies: 'SESSDATA=old-account',
    );
    final _CallbackAuthApi api = _CallbackAuthApi(
      (String _) async => _activeResponse(),
    );
    final BilibiliAuthService service = BilibiliAuthService(
      cookieStore: store,
      api: api,
    );
    const String newCookie = 'SESSDATA=verified-account; bili_jct=new-csrf';

    final BilibiliAccount account = await service.loginWithCookie(newCookie);

    expect(account.mid, 42);
    expect(api.requestedCookies, <String>[newCookie]);
    expect(store.replaceCalls, 1);
    expect(store.replacedCookie, newCookie);
  });

  /// 验证登录页只给符合 SESSDATA 三段结构的单个值补键名，其他输入原样交给服务判断。
  test('手动粘贴的 SESSDATA 值按三段结构补全键名', () {
    const Map<String, String> cases = <String, String>{
      '  4b1a%2C1811202529%2C481cd%2Ab2Cj  ':
          'SESSDATA=4b1a%2C1811202529%2C481cd%2Ab2Cj',
      '4b1a,1811202529,481cd*b2Cj': 'SESSDATA=4b1a%2C1811202529%2C481cd%2Ab2Cj',
      '"4b1a%2C1811202529%2Cab";': 'SESSDATA=4b1a%2C1811202529%2Cab',
      "'4b1a%2c1811202529%2cab'": 'SESSDATA=4b1a%2c1811202529%2cab',
      'SESSDATA=abc; bili_jct=csrf;': 'SESSDATA=abc; bili_jct=csrf',
      'my-password-123': 'my-password-123',
      'my,password': 'my,password',
      'pass,1811202529,word': 'pass,1811202529,word',
      '4b1a,18112025,ab': '4b1a,18112025,ab',
      '4b1a,1811202529': '4b1a,1811202529',
      '4b1a,1811202529,': '4b1a,1811202529,',
      '4b1a,1811202529,ab,cd': '4b1a,1811202529,ab,cd',
      '4b1a,1811202529,a b': '4b1a,1811202529,a b',
      '4b1a,1811202529,中文': '4b1a,1811202529,中文',
      '4b1a,1811202529,a\u0007b': '4b1a,1811202529,a\u0007b',
      '': '',
    };
    cases.forEach((String input, String expected) {
      expect(normalizePastedCookie(input), expected, reason: input);
    });
    expect(
      () => normalizePastedCookie(' sessdata; '),
      throwsA(isA<BilibiliAuthException>()),
    );
  });

  /// 验证服务入口不补全裸值，备份导入等调用方仍在本地拒绝缺少 SESSDATA 的输入。
  test('缺少 SESSDATA 键名时不发请求也不替换会话', () async {
    final _RecordingCookieStore store = _RecordingCookieStore(
      cookies: 'SESSDATA=old-account',
    );
    final _CallbackAuthApi api = _CallbackAuthApi(
      (String _) async => _activeResponse(),
    );
    final BilibiliAuthService service = BilibiliAuthService(
      cookieStore: store,
      api: api,
    );

    for (final String input in <String>[
      '4b1a%2C1811202529%2Cab',
      'bili_jct=csrf',
    ]) {
      await expectLater(
        service.loginWithCookie(input),
        throwsA(isA<BilibiliAuthException>()),
      );
    }
    expect(api.requestedCookies, isEmpty);
    expect(store.replaceCalls, 0);
    expect(store.cookies, 'SESSDATA=old-account');
  });

  /// 验证从登录页提交时，不符合三段结构的误粘内容留在本地，合规输入才会验证并保存。
  testWidgets('登录页提交误粘内容不发请求，裸值和完整 Cookie 可登录', (WidgetTester tester) async {
    const Map<String, String?> cases = <String, String?>{
      'my,password': null,
      'token%2Cfrom%2Cother-site': null,
      '4b1a,18112025,ab': null,
      '4b1a%2C1811202529%2Cab%2Acd': 'SESSDATA=4b1a%2C1811202529%2Cab%2Acd',
      'SESSDATA=abc; bili_jct=csrf': 'SESSDATA=abc; bili_jct=csrf',
    };
    for (final MapEntry<String, String?> entry in cases.entries) {
      final _RecordingCookieStore store = _RecordingCookieStore(
        cookies: 'SESSDATA=old-account',
      );
      final _CallbackAuthApi api = _CallbackAuthApi(
        (String _) async => _activeResponse(),
      );
      await tester.pumpWidget(
        MaterialApp(
          key: UniqueKey(),
          home: LoginPage(
            platformServices: PlatformServices.forPlatform(AppPlatform.macos),
            authService: BilibiliAuthService(cookieStore: store, api: api),
          ),
        ),
      );
      await tester.tap(find.text('Cookie'));
      await tester.pumpAndSettle();
      expect(find.textContaining('会替换当前登录会话'), findsOneWidget);
      await tester.enterText(find.byType(TextField), entry.key);
      await tester.ensureVisible(find.text('使用 Cookie 登录'));
      final String? sent = entry.value;
      // 保存会话会进入跨测试共用的写入队列，需在真实异步环境中提交并等它完成。
      await tester.runAsync(() async {
        await tester.tap(find.text('使用 Cookie 登录'));
        for (
          int i = 0;
          i < 100 && sent != null && store.replaceCalls == 0;
          i++
        ) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      });
      await tester.pumpAndSettle();

      expect(
        api.requestedCookies,
        sent == null ? isEmpty : <String>[sent],
        reason: entry.key,
      );
      expect(store.cookies, sent ?? 'SESSDATA=old-account', reason: entry.key);
      expect(
        find.textContaining('没有找到有效的 SESSDATA'),
        sent == null ? findsOneWidget : findsNothing,
        reason: entry.key,
      );
    }
  });

  /// 验证 Windows 官方网页快照无需预判 Cookie 名，只以官方接口的已登录结果为准。
  test('网页 Cookie 快照由官方接口确认后保存', () async {
    final _RecordingCookieStore store = _RecordingCookieStore();
    final _CallbackAuthApi api = _CallbackAuthApi(
      (String _) async => _activeResponse(),
    );
    final BilibiliAuthService service = BilibiliAuthService(
      cookieStore: store,
      api: api,
    );
    const String webCookieSnapshot = 'DedeUserID=42; bili_jct=csrf';

    final BilibiliSessionState session = await service
        .verifyAndSaveWebCookieSnapshot(webCookieSnapshot);

    expect(session.account?.mid, 42);
    expect(api.requestedCookies, <String>[webCookieSnapshot]);
    expect(store.replacedCookie, webCookieSnapshot);
  });

  /// 验证浏览器内部取得的 nav 成功响应可以保存包含 SESSDATA 的完整会话。
  test('浏览器内部确认登录后保存完整 Cookie', () async {
    final _RecordingCookieStore store = _RecordingCookieStore();
    final BilibiliAuthService service = BilibiliAuthService(cookieStore: store);

    final BilibiliSessionState session = await service
        .saveBrowserVerifiedSession(
          responseText: _activeResponse().body,
          rawCookie: 'SESSDATA=browser-session; bili_jct=csrf',
        );

    expect(session.account?.mid, 42);
    expect(store.replacedCookie, contains('SESSDATA=browser-session'));
  });

  /// 验证浏览器虽确认登录但未导出 SESSDATA 时不会保存不可恢复的半会话。
  test('浏览器确认登录但缺少 SESSDATA 时拒绝保存', () async {
    final _RecordingCookieStore store = _RecordingCookieStore();
    final BilibiliAuthService service = BilibiliAuthService(cookieStore: store);

    final BilibiliSessionState session = await service
        .saveBrowserVerifiedSession(
          responseText: _activeResponse().body,
          rawCookie: 'DedeUserID=42; bili_jct=csrf',
        );

    expect(session.status, BilibiliSessionStatus.networkError);
    expect(store.replaceCalls, 0);
  });

  /// 验证官方接口尚未确认登录时只继续等待，不会保存半成品 Cookie 快照。
  test('未登录的网页 Cookie 快照不会覆盖本机会话', () async {
    final _RecordingCookieStore store = _RecordingCookieStore(
      cookies: 'SESSDATA=old-account',
    );
    final BilibiliAuthService service = BilibiliAuthService(
      cookieStore: store,
      api: _CallbackAuthApi((String _) async => _expiredResponse()),
    );

    final BilibiliSessionState session = await service
        .verifyAndSaveWebCookieSnapshot('bili_jct=not-yet-logged-in');

    expect(session.status, BilibiliSessionStatus.expired);
    expect(store.replaceCalls, 0);
    expect(store.cookies, 'SESSDATA=old-account');
  });

  /// 验证失效 Cookie 不会覆盖当前登录状态，即使它本身包含 SESSDATA 字段。
  test('失效 Cookie 验证失败时不写入本机容器', () async {
    final _RecordingCookieStore store = _RecordingCookieStore(
      cookies: 'SESSDATA=old-account',
    );
    final BilibiliAuthService service = BilibiliAuthService(
      cookieStore: store,
      api: _CallbackAuthApi((String _) async => _expiredResponse()),
    );

    await expectLater(
      () => service.loginWithCookie('SESSDATA=expired-account'),
      throwsA(isA<BilibiliAuthException>()),
    );

    expect(store.replaceCalls, 0);
    expect(store.cookies, 'SESSDATA=old-account');
  });

  /// 验证验证 Cookie 时断网不会替换或清除当前本机会话。
  test('Cookie 验证网络错误时不写入也不清除当前会话', () async {
    final _RecordingCookieStore store = _RecordingCookieStore(
      cookies: 'SESSDATA=old-account',
    );
    final BilibiliAuthService service = BilibiliAuthService(
      cookieStore: store,
      api: _CallbackAuthApi((String _) async {
        throw const SocketException('offline');
      }),
    );

    await expectLater(
      () => service.loginWithCookie('SESSDATA=unverified-account'),
      throwsA(isA<BilibiliAuthException>()),
    );

    expect(store.replaceCalls, 0);
    expect(store.clearCalls, 0);
    expect(store.cookies, 'SESSDATA=old-account');
  });

  /// 验证官方账号接口永久不返回时会按上限结束，登录轮询不会永远卡在同一次请求。
  test('网页 Cookie 官方验证超时后返回网络错误', () async {
    final _RecordingCookieStore store = _RecordingCookieStore();
    final Completer<BilibiliNavResponse> pendingResponse =
        Completer<BilibiliNavResponse>();
    final BilibiliAuthService service = BilibiliAuthService(
      cookieStore: store,
      api: _CallbackAuthApi((String _) => pendingResponse.future),
      requestTimeout: const Duration(milliseconds: 10),
    );

    final BilibiliSessionState session = await service
        .verifyAndSaveWebCookieSnapshot('SESSDATA=pending-account');

    expect(session.status, BilibiliSessionStatus.networkError);
    expect(store.replaceCalls, 0);
  });
}
