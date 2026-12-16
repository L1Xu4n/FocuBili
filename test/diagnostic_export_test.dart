import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:focubili/features/profile/problem_diagnostics_page.dart';
import 'package:focubili/platform/app_platform.dart';
import 'package:focubili/services/diagnostic_export_service.dart';
import 'package:focubili/services/local_export_service.dart';
import 'package:focubili/services/network_diagnostics.dart';
import 'package:focubili/services/problem_diagnostics_service.dart';
import 'package:focubili/services/subtitle_diagnostic_log.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Check extends NetworkSelfCheck {
  int calls = 0;
  @override
  Future<List<NetworkCheckResult>> run() async {
    calls++;
    return const [
      NetworkCheckResult(
        DiagnosticEndpoint.api,
        {'dns': '5 ms', 'tls': 'certificate'},
        '证书验证失败',
        false,
      ),
    ];
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const origin = Rect.fromLTWH(1, 1, 300, 300);
  late ProblemDiagnosticsService service;
  setUp(() {
    SharedPreferences.setMockInitialValues({'session': 'private'});
    NetworkTrace.clear();
    SubtitleDiagnosticLog.instance.clear();
    service = ProblemDiagnosticsService(
      appVersionLoader: () async => '2.0.0',
      deviceInfoLoader: () async => const DiagnosticDeviceInfo(
        platformName: 'Windows',
        systemVersion: '11',
        model: 'PC',
        apiLevel: null,
      ),
      reminderDiagnosticsLoader: () async =>
          ReminderDiagnosticsSnapshot.unavailable(),
      reminderDiagnosticsClearer: () async {},
    );
  });

  test(
    'short copy is bounded, desktop ZIP includes older logs and omits secrets',
    () async {
      for (var i = 0; i < 25; i++) {
        await service.recordTransportFailure(
          'search_video',
          const HandshakeException('CERTIFICATE_VERIFY_FAILED private'),
        );
      }
      NetworkTrace.record(
        Uri.parse(
          'https://api.bilibili.com/x/web-interface/wbi/search/type?keyword=private',
        ),
        elapsedMs: 10,
        status: 412,
      );
      SubtitleDiagnosticLog.instance.record(
        bvid: 'BV1234567890',
        cid: 123456,
        stage: 'present',
        source: 'player-ui',
        facts: {'cueCount': 10, 'text': 'private'},
      );
      final snapshot = await service.loadSnapshot();
      expect(snapshot.recentErrors, hasLength(20));
      expect(service.formatSummary(snapshot).split('\n'), hasLength(7));
      late Uint8List bytes;
      final exporter = DiagnosticExportService(
        platform: AppPlatform.windows,
        local: LocalExportService(
          platform: AppPlatform.windows,
          saveDialog: (req) async {
            expect(req.extension, 'zip');
            bytes = req.bytes;
            return 'selected.zip';
          },
          verifyFile: (path, length) async {
            expect(path, 'selected.zip');
            expect(length, bytes.length);
          },
        ),
      );
      expect(await exporter.export(service, origin), isTrue);
      final zip = ZipDecoder().decodeBytes(bytes, verify: true);
      final files = {
        for (final file in zip) file.name: utf8.decode(file.content),
      };
      expect(files['diagnostics.txt'], contains('证书验证失败'));
      expect(jsonDecode(files['events.json']!) as List, hasLength(25));
      expect(files['network.json'], contains('search_video'));
      expect(files['subtitles.json'], contains('cueCount'));
      expect(files.values.join(), isNot(contains('private')));
      expect(files.values.join(), isNot(contains('BV1234567890')));
      await service.clearRecentErrors();
      expect(NetworkTrace.events, isEmpty);
      expect(SubtitleDiagnosticLog.instance.exportEvents, isEmpty);
      expect(await service.loadRecentErrors(all: true), isEmpty);
    },
  );

  test(
    'mobile shares ZIP directly with popover origin and handles dismissal',
    () async {
      for (final platform in [AppPlatform.android, AppPlatform.ios]) {
        final exporter = DiagnosticExportService(
          platform: platform,
          share: (params) async {
            expect(params.sharePositionOrigin, origin);
            expect(params.fileNameOverrides!.single, endsWith('.zip'));
            final file = params.files!.single;
            expect(file.mimeType, 'application/zip');
            expect(
              ZipDecoder().decodeBytes(await file.readAsBytes()).length,
              4,
            );
            return const ShareResult('', ShareResultStatus.dismissed);
          },
        );
        expect(await exporter.export(service, origin), isFalse);
      }
    },
  );

  testWidgets(
    'opening diagnostics is offline and copy uses the two-option dialog',
    (tester) async {
      final check = _Check();
      String? copied;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: ProblemDiagnosticsPage(
            diagnosticsService: service,
            networkCheck: check,
            exportService: const DiagnosticExportService(
              platform: AppPlatform.windows,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(check.calls, 0);
      await tester.tap(find.text('网络自检与修复'));
      await tester.pumpAndSettle();
      expect(check.calls, 1);
      expect(find.textContaining('视频接口 · 证书验证失败'), findsOneWidget);
      await tester.tap(find.text('导出诊断信息'));
      await tester.pumpAndSettle();
      expect(copied, isNull);
      expect(find.text('另存完整日志 ZIP'), findsOneWidget);
      await tester.tap(find.text('复制简短诊断'));
      await tester.pumpAndSettle();
      expect(copied, contains('证书验证失败'));
      expect(copied, isNot(contains('详细运行环境')));
    },
  );
}
