import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:focubili/core/theme/app_theme.dart';
import 'package:focubili/features/onboarding/preview_startup_notice_dialog.dart';
import 'package:focubili/services/app_update_service.dart';

const _previewInstall = AppUpdateInstallation(
  packageName: 'com.focubili.app.preview',
  buildNumber: '2039',
  certificateSha256:
      '65ef1fb301fb1121c1803e752f5b1eb24e55846502d8b5478f0fc11f58e9a8a9',
);

class _FakeHeaders extends Fake implements HttpHeaders {
  final Map<String, String> values = <String, String>{};

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) =>
      values[name.toLowerCase()] = value.toString();

  @override
  String? value(String name) => values[name.toLowerCase()];

  @override
  void forEach(void Function(String, List<String>) action) {
    values.forEach((String k, String v) => action(k, <String>[v]));
  }
}

class _FakeResponse extends Stream<List<int>> implements HttpClientResponse {
  _FakeResponse(Object? body) : _bytes = utf8.encode(jsonEncode(body));

  final List<int> _bytes;

  @override
  int get statusCode => 200;

  @override
  int get contentLength => _bytes.length;

  @override
  final _FakeHeaders headers = _FakeHeaders();

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => Stream<List<int>>.value(_bytes).listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeRequest extends Fake implements HttpClientRequest {
  _FakeRequest(this.uri, this._respond);

  @override
  final Uri uri;
  final _FakeResponse Function(Uri) _respond;

  @override
  final _FakeHeaders headers = _FakeHeaders();

  @override
  bool followRedirects = true;

  @override
  int maxRedirects = 5;

  @override
  bool persistentConnection = true;

  @override
  Future<HttpClientResponse> close() async => _respond(uri);
}

class _FakeHttpClient extends Fake implements HttpClient {
  _FakeHttpClient(this._respond);

  final _FakeResponse Function(Uri) _respond;

  @override
  set connectionTimeout(Duration? value) {}

  @override
  bool autoUncompress = true;

  @override
  Future<HttpClientRequest> getUrl(Uri uri) async =>
      _FakeRequest(uri, _respond);

  @override
  void close({bool force = false}) {}
}

Map<String, Object?> _stableRelease(String version) {
  final String tag = 'v$version';
  return <String, Object?>{
    'tag_name': tag,
    'draft': false,
    'prerelease': false,
    'html_url': 'https://github.com/L1Xu4n/FocuBili/releases/tag/$tag',
    'body':
        '${AppUpdateService.releaseSummaryStartMarker}\n'
        '- 正式版完整优化\n'
        '${AppUpdateService.releaseSummaryEndMarker}',
    'assets': <Map<String, Object?>>[
      <String, Object?>{
        'name': 'FocuBili-$tag-android.apk',
        'size': 100,
        'browser_download_url':
            'https://github.com/L1Xu4n/FocuBili/releases/download/$tag/FocuBili-$tag-android.apk',
      },
    ],
  };
}

Map<String, Object?> _betaRelease(String version) {
  final String tag = 'v$version';
  return <String, Object?>{
    'tag_name': tag,
    'draft': false,
    'prerelease': true,
    'html_url': 'https://github.com/L1Xu4n/FocuBili/releases/tag/$tag',
    'assets': const <Map<String, Object?>>[],
  };
}

class _FixedPreviewVersionProvider
    implements AppVersionProvider, AppUpdateInstallationProvider {
  const _FixedPreviewVersionProvider(this.version);

  final String version;

  @override
  Future<String> loadVersion() async => version;

  @override
  Future<AppUpdateInstallation> loadUpdateInstallation() async =>
      _previewInstall;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  group('Preview update check rules for graduated stable releases', () {
    test(
      'detects stable release equal to current preview base version',
      () async {
        final service = AppUpdateService(
          httpClient: _FakeHttpClient(
            (_) => _FakeResponse(<Object?>[
              _stableRelease('2.0.0'),
              _betaRelease('2.0.0-beta.1'),
              _stableRelease('1.9.0'),
            ]),
          ),
          targetPlatform: AppUpdateTargetPlatform.android,
          releaseChannel: 'beta',
        );

        final AppUpdateResult result = await service.check(
          currentVersion: '2.0.0-beta.1+2039',
          installation: _previewInstall,
        );

        expect(result.status, AppUpdateStatus.available);
        expect(result.hasNewStableRelease, isTrue);
        expect(result.availableStableVersion, '2.0.0');
        expect(result.latestVersion, '2.0.0');
        expect(result.downloadUrl, isNull);
        expect(
          result.availableStableReleaseUrl?.path,
          '/L1Xu4n/FocuBili/releases/tag/v2.0.0',
        );
        expect(result.message, contains('新的正式版'));
      },
    );

    test(
      'detects stable release greater than current preview base version',
      () async {
        final service = AppUpdateService(
          httpClient: _FakeHttpClient(
            (_) => _FakeResponse(<Object?>[_stableRelease('2.0.1')]),
          ),
          targetPlatform: AppUpdateTargetPlatform.windows,
          releaseChannel: 'beta',
        );

        final AppUpdateResult result = await service.check(
          currentVersion: '2.0.0-beta.1+2039',
        );

        expect(result.status, AppUpdateStatus.available);
        expect(result.hasNewStableRelease, isTrue);
        expect(result.availableStableVersion, '2.0.1');
        expect(result.releaseHighlights, contains('正式版完整优化'));
      },
    );

    test('ignores older stable release below preview base version', () async {
      final service = AppUpdateService(
        httpClient: _FakeHttpClient(
          (_) => _FakeResponse(<Object?>[
            _betaRelease('2.0.0-beta.1'),
            _stableRelease('1.9.0'),
          ]),
        ),
        targetPlatform: AppUpdateTargetPlatform.android,
        releaseChannel: 'beta',
      );

      final AppUpdateResult result = await service.check(
        currentVersion: '2.0.0-beta.1+2039',
        installation: _previewInstall,
      );

      expect(result.status, AppUpdateStatus.upToDate);
      expect(result.hasNewStableRelease, isFalse);
      expect(result.availableStableVersion, isNull);
    });

    test(
      'keeps higher preview primary while still reporting graduated stable release',
      () async {
        final service = AppUpdateService(
          httpClient: _FakeHttpClient(
            (_) => _FakeResponse(<Object?>[
              _betaRelease('2.1.0-beta.1'),
              _stableRelease('2.0.0'),
            ]),
          ),
          targetPlatform: AppUpdateTargetPlatform.windows,
          releaseChannel: 'beta',
        );

        final AppUpdateResult result = await service.check(
          currentVersion: '2.0.0-beta.1+2039',
        );

        expect(result.status, AppUpdateStatus.available);
        expect(result.latestVersion, '2.1.0-beta.1');
        expect(result.hasNewStableRelease, isTrue);
        expect(result.availableStableVersion, '2.0.0');
        expect(result.message, contains('2.0.0'));
      },
    );
  });

  group('Preview startup notice preferences and dialog', () {
    test('respects close vs dismiss-today and next-day reset', () async {
      const prefs = PreviewStartupNoticePreferences();
      final day1 = DateTime(2026, 12, 1, 10, 0);
      final day1Later = DateTime(2026, 12, 1, 22, 0);
      final day2 = DateTime(2026, 12, 2, 8, 0);

      expect(await prefs.shouldShowToday(now: day1), isTrue);

      await prefs.dismissForToday(now: day1);
      expect(await prefs.shouldShowToday(now: day1Later), isFalse);
      expect(await prefs.shouldShowToday(now: day2), isTrue);

      // Even if dismissed earlier today without a stable version, a newly
      // detected stable version surfaces the dialog again.
      expect(
        await prefs.shouldShowToday(
          now: day1Later,
          availableStableVersion: '2.0.0',
        ),
        isTrue,
      );

      await prefs.dismissForToday(
        now: day1Later,
        availableStableVersion: '2.0.0',
      );
      expect(
        await prefs.shouldShowToday(
          now: day1Later,
          availableStableVersion: '2.0.0',
        ),
        isFalse,
      );
    });

    testWidgets(
      'renders exact required preview copy with close and dismiss-today actions',
      (WidgetTester tester) async {
        final controller = AppUpdateController(
          versionProvider: const _FixedPreviewVersionProvider(
            '2.0.0-beta.1+2039',
          ),
          updateService: AppUpdateService(
            httpClient: _FakeHttpClient(
              (_) => _FakeResponse(<Object?>[_stableRelease('1.9.0')]),
            ),
            targetPlatform: AppUpdateTargetPlatform.android,
            releaseChannel: 'beta',
          ),
        );
        addTearDown(controller.dispose);
        await controller.initialize(checkOnStart: false);

        PreviewStartupNoticeAction? result;
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light(),
            home: Builder(
              builder: (BuildContext context) => Scaffold(
                body: Center(
                  child: FilledButton(
                    onPressed: () async {
                      result = await showPreviewStartupNoticeDialog(
                        context,
                        updateController: controller,
                        clock: () => DateTime(2026, 12, 1, 12),
                      );
                    },
                    child: const Text('open'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('preview-startup-notice-dialog')),
          findsOneWidget,
        );
        expect(find.text(previewStartupNoticeHeadline), findsOneWidget);
        expect(find.text(previewStartupNoticeBody), findsOneWidget);
        expect(
          find.byKey(const Key('preview-notice-dismiss-today')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('preview-notice-close')), findsOneWidget);
        expect(
          find.byKey(const Key('preview-notice-open-updates')),
          findsNothing,
        );

        await tester.tap(find.byKey(const Key('preview-notice-dismiss-today')));
        await tester.pumpAndSettle();

        expect(result, PreviewStartupNoticeAction.dismissToday);
        expect(
          await const PreviewStartupNoticePreferences().shouldShowToday(
            now: DateTime(2026, 12, 1, 18),
          ),
          isFalse,
        );
      },
    );

    testWidgets(
      'shows new stable explanation and jump-to-update button when stable >= preview',
      (WidgetTester tester) async {
        final controller = AppUpdateController(
          versionProvider: const _FixedPreviewVersionProvider(
            '2.0.0-beta.1+2039',
          ),
          updateService: AppUpdateService(
            httpClient: _FakeHttpClient(
              (_) => _FakeResponse(<Object?>[_stableRelease('2.0.0')]),
            ),
            targetPlatform: AppUpdateTargetPlatform.android,
            releaseChannel: 'beta',
          ),
        );
        addTearDown(controller.dispose);
        await controller.initialize(checkOnStart: true);

        PreviewStartupNoticeAction? result;
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light(),
            home: Builder(
              builder: (BuildContext context) => Scaffold(
                body: Center(
                  child: FilledButton(
                    onPressed: () async {
                      result = await showPreviewStartupNoticeDialog(
                        context,
                        updateController: controller,
                      );
                    },
                    child: const Text('open'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('preview-startup-stable-banner')),
          findsOneWidget,
        );
        expect(find.text('发现新的正式版 v2.0.0'), findsOneWidget);
        expect(
          find.byKey(const Key('preview-notice-open-updates')),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const Key('preview-notice-open-updates')));
        await tester.pumpAndSettle();

        expect(result, PreviewStartupNoticeAction.openUpdateCheck);
      },
    );
  });
}
