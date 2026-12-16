import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:focubili/services/network_diagnostics.dart';

void main() {
  final endpoint = DiagnosticEndpoint.api.uri;
  const certificate = HandshakeException('CERTIFICATE_VERIFY_FAILED: private');
  setUp(NetworkTrace.clear);

  test('transport labels are stable and contain no raw exception message', () {
    expect(NetworkIssue.classify(certificate), NetworkIssue.certificate);
    expect(
      NetworkIssue.classify(const HandshakeException('protocol')),
      NetworkIssue.tls,
    );
    expect(
      NetworkIssue.classify(
        const SocketException('Failed host lookup: private'),
      ),
      NetworkIssue.dns,
    );
    expect(
      NetworkIssue.classify(
        const SocketException('x', osError: OSError('private', 10013)),
      ),
      NetworkIssue.denied,
    );
    expect(
      NetworkIssue.classify(
        const SocketException('x', osError: OSError('private', 10061)),
      ),
      NetworkIssue.refused,
    );
    expect(
      NetworkIssue.classify(TimeoutException('private')),
      NetworkIssue.timeout,
    );
    expect(
      NetworkIssue.classify(const HttpException('private')),
      NetworkIssue.http,
    );
    for (var n = 0; n < 350; n++) {
      NetworkTrace.record(
        endpoint.replace(query: 'qrcode_key=private'),
        elapsedMs: n,
        error: certificate,
      );
    }
    expect(NetworkTrace.events, hasLength(300));
    expect(jsonEncode(NetworkTrace.events), isNot(contains('private')));
  });

  test(
    'Windows refresh is single flight, switches context and retries only once',
    () async {
      final check = Completer<bool>();
      var nativeCalls = 0;
      final recovery = CertificateRecovery(
        windows: true,
        systemCheck: (target) {
          expect(target, DiagnosticEndpoint.api);
          nativeCalls++;
          return check.future;
        },
      );
      var calls = 0;
      Future<int> connect() async {
        calls++;
        if (recovery.context == null) throw certificate;
        return 200;
      }

      final both = Future.wait([
        recovery.open(endpoint, connect),
        recovery.open(endpoint, connect),
      ]);
      await Future<void>.delayed(Duration.zero);
      expect(nativeCalls, 1);
      check.complete(true);
      expect(await both, [200, 200]);
      expect(calls, 4);
      await expectLater(
        recovery.open<int>(endpoint, () async => throw certificate),
        throwsA(same(certificate)),
      );
      expect(nativeCalls, 1);
    },
  );

  test(
    'untrusted retry still fails and cancellation suppresses retry',
    () async {
      for (final cancel in [true, false]) {
        var cancelled = false;
        var calls = 0;
        final recovery = CertificateRecovery(
          windows: true,
          systemCheck: (_) async {
            cancelled = cancel;
            return true;
          },
        );
        await expectLater(
          recovery.open<int>(endpoint, () async {
            calls++;
            throw certificate;
          }, cancelled: () => cancelled),
          throwsA(same(certificate)),
        );
        expect(calls, cancel ? 1 : 2);
      }
    },
  );

  test(
    'native check only runs for the allowlisted TLS certificate case',
    () async {
      var checks = 0;
      for (final (uri, windows, error) in [
        (endpoint, false, certificate),
        (endpoint, true, const HandshakeException('protocol')),
        (endpoint, true, const SocketException('failed')),
        (
          Uri.parse('https://api.bilibili.com.evil.invalid/'),
          true,
          certificate,
        ),
        (endpoint.replace(scheme: 'http'), true, certificate),
        (endpoint.replace(port: 8443), true, certificate),
        (endpoint.replace(userInfo: 'user'), true, certificate),
      ]) {
        final recovery = CertificateRecovery(
          windows: windows,
          systemCheck: (_) async {
            checks++;
            return true;
          },
        );
        await expectLater(
          recovery.open<int>(uri, () async => throw error),
          throwsA(same(error)),
        );
      }
      expect(checks, 0);
    },
  );

  test('missing system client preserves original failure', () async {
    var calls = 0;
    final recovery = CertificateRecovery(
      windows: true,
      systemCheck: (_) async => throw const ProcessException('curl', []),
    );
    await expectLater(
      recovery.open<int>(DiagnosticEndpoint.passport.uri, () async {
        calls++;
        throw certificate;
      }),
      throwsA(same(certificate)),
    );
    expect(calls, 1);
    expect(NetworkTrace.events.last['windows_tls_check'], false);
  });

  test(
    'HTTP 200 still requires a successful JSON code for the specific API',
    () async {
      final denied = await NetworkSelfCheck.readApiCode(
        Stream.fromIterable([
          utf8.encode('{"code":'),
          utf8.encode('-352,"data":{"url":"private"}}'),
        ]),
      );
      expect(
        NetworkSelfCheck.accepts(DiagnosticEndpoint.passport, denied),
        isFalse,
      );
      expect(NetworkSelfCheck.accepts(DiagnosticEndpoint.api, denied), isFalse);
      expect(NetworkSelfCheck.accepts(DiagnosticEndpoint.api, -101), isTrue);
      expect(
        NetworkSelfCheck.accepts(DiagnosticEndpoint.passport, -101),
        isFalse,
      );
      expect(NetworkSelfCheck.accepts(DiagnosticEndpoint.passport, 0), isTrue);
      for (final invalid in [
        '{}',
        '{"code":null}',
        '{"code":"0"}',
        'not JSON',
        '{"code":0}${' ' * 65536}',
      ]) {
        await expectLater(
          NetworkSelfCheck.readApiCode(Stream.value(utf8.encode(invalid))),
          throwsFormatException,
        );
      }
    },
  );

  test(
    'parallel probes only report the retry on the affected request',
    () async {
      final recovery = CertificateRecovery(
        windows: true,
        systemCheck: (_) async => true,
      );
      final slow = Completer<int>();
      final retries = <String>[];
      final first = recovery.open(
        endpoint,
        () => slow.future,
        onRetry: () => retries.add('api'),
      );
      var calls = 0;
      final second = await recovery.open(
        DiagnosticEndpoint.passport.uri,
        () async {
          if (calls++ == 0) throw certificate;
          return 200;
        },
        onRetry: () => retries.add('passport'),
      );
      slow.complete(200);
      expect(await first, 200);
      expect(second, 200);
      expect(retries, ['passport']);
    },
  );
}
