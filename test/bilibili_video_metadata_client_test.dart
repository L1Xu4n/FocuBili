import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:focubili/services/bilibili_auth_service.dart';
import 'package:focubili/services/bilibili_lookup_exception.dart';
import 'package:focubili/services/bilibili_video_metadata_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _AnonymousCookies extends Fake implements BilibiliCookieStore {
  /// Supplies an anonymous session without platform cookie storage.
  @override
  Future<String> readCookies() async => '';
}

class _RealHttp extends HttpOverrides {}

class _LoopbackHttpClient extends Fake implements HttpClient {
  _LoopbackHttpClient(this.client, this.port);

  final HttpClient client;
  final int port;

  /// Sets the actual client's connection timeout.
  @override
  set connectionTimeout(Duration? value) => client.connectionTimeout = value;

  /// Routes the official metadata request to the local gzip fixture.
  @override
  Future<HttpClientRequest> getUrl(Uri uri) {
    expect(uri.host, 'api.bilibili.com');
    expect(uri.path, BilibiliVideoMetadataClient.partsPath);
    return client.getUrl(Uri.http('127.0.0.1:$port', uri.path));
  }

  /// Closes the real client when the transport finishes reading or aborts.
  @override
  void close({bool force = false}) => client.close(force: force);
}

/// Exercises metadata through its public load API and real default transport.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('default transport rejects gzip above the decompressed limit', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    const limit = BilibiliVideoMetadataClient.defaultMaxResponseBytes;
    final body = utf8.encode(jsonEncode({'code': 0, 'data': 'x' * limit}));
    final compressed = gzip.encode(body);
    expect(compressed.length, lessThan(limit));
    server.listen((request) async {
      request.response.headers.set(HttpHeaders.contentEncodingHeader, 'gzip');
      request.response.contentLength = compressed.length;
      request.response.add(compressed);
      await request.response.close();
    });

    final auth = BilibiliAuthService(cookieStore: _AnonymousCookies());
    await HttpOverrides.runZoned(
      () async {
        final client = BilibiliVideoMetadataClient(authService: auth);
        await expectLater(
          client.load(
            bvid: 'large',
            details: false,
            parse: (text) => text.length,
          ),
          throwsA(isA<BilibiliLookupException>()),
        );

        final permissive = BilibiliVideoMetadataClient(
          authService: auth,
          maxResponseBytes: body.length,
        );
        expect(
          await permissive.load(
            bvid: 'large',
            details: false,
            parse: (text) => text.length,
          ),
          body.length,
        );
      },
      createHttpClient: (context) => _LoopbackHttpClient(
        _RealHttp().createHttpClient(context),
        server.port,
      ),
    );
  });

  test(
    'cache uses UTF-8 byte budget and evicts the least recent body',
    () async {
      final body = jsonEncode({'code': 0, 'data': '影片'});
      final oversized = jsonEncode({'code': 0, 'data': '影' * 25});
      final calls = <String>[];
      final client = BilibiliVideoMetadataClient(
        authService: BilibiliAuthService(cookieStore: _AnonymousCookies()),
        cache: BilibiliVideoMetadataCache(
          maxBytes: utf8.encode(body).length * 2,
        ),
        transport: (uri, _) async {
          final id = uri.queryParameters['bvid']!;
          calls.add(id);
          return VideoMetadataResponse(
            200,
            id == 'oversized' ? oversized : body,
          );
        },
      );

      /// Reads the requested metadata through the same cache as normal callers.
      Future<String> load(String id) =>
          client.load(bvid: id, details: false, parse: (text) => text);

      for (final id in [
        'A',
        'B',
        'A',
        'C',
        'oversized',
        'oversized',
        'A',
        'B',
      ]) {
        expect(await load(id), id == 'oversized' ? oversized : body);
      }
      expect(calls, ['A', 'B', 'C', 'oversized', 'oversized', 'B']);
    },
  );
}
