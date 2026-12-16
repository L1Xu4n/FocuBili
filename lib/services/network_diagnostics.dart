import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Only fixed labels and numeric status codes may enter the network log.
enum NetworkIssue {
  certificate('证书验证失败，请检查系统时间和证书链'),
  tls('TLS 握手失败'),
  dns('域名解析失败'),
  refused('连接被拒绝'),
  denied('网络访问被阻止'),
  timeout('请求超时'),
  socket('无法建立或保持连接'),
  http('HTTP 响应异常'),
  other('请求处理异常');

  const NetworkIssue(this.label);
  final String label;

  static NetworkIssue classify(Object error) {
    if (error is CertificateException ||
        (error is HandshakeException &&
            error.toString().contains('CERTIFICATE_VERIFY_FAILED'))) {
      return certificate;
    }
    if (error is TlsException) return tls;
    if (error is TimeoutException) return timeout;
    if (error is HttpException) return http;
    if (error is SocketException) {
      if (error.message.toLowerCase().contains('host lookup')) return dns;
      return switch (error.osError?.errorCode) {
        11001 || 11002 || 11004 => dns,
        10061 || 111 || 61 => refused,
        10013 || 13 => denied,
        10060 || 110 || 60 => timeout,
        _ => socket,
      };
    }
    return other;
  }
}

enum DiagnosticEndpoint {
  api('api.bilibili.com', '/x/web-interface/nav', '视频接口'),
  passport(
    'passport.bilibili.com',
    '/x/passport-login/web/qrcode/generate',
    '扫码登录',
  );

  const DiagnosticEndpoint(this.host, this.path, this.label);
  final String host;
  final String path;
  final String label;
  Uri get uri => Uri.https(host, path);

  static DiagnosticEndpoint? match(Uri uri) {
    if (uri.scheme != 'https' || uri.port != 443 || uri.userInfo.isNotEmpty) {
      return null;
    }
    for (final endpoint in values) {
      if (uri.host == endpoint.host) return endpoint;
    }
    return null;
  }
}

/// Bounded in-memory trace. Never retain URIs, exception strings, headers or payloads.
class NetworkTrace {
  static final _events = <Map<String, Object>>[];
  static List<Map<String, Object>> get events => List.unmodifiable(_events);
  static void clear() => _events.clear();

  static void record(
    Uri uri, {
    required int elapsedMs,
    int? status,
    Object? error,
    bool? systemCheck,
  }) {
    final endpoint = DiagnosticEndpoint.match(uri);
    final operation = switch ((endpoint, uri.path)) {
      (DiagnosticEndpoint.api, '/x/web-interface/wbi/search/type') =>
        'search_video',
      (DiagnosticEndpoint.api, '/x/web-interface/nav') => 'account_status',
      (DiagnosticEndpoint.passport, '/x/passport-login/web/qrcode/generate') =>
        'qr_generate',
      (DiagnosticEndpoint.passport, '/x/passport-login/web/qrcode/poll') =>
        'qr_poll',
      _ => endpoint?.name ?? 'other',
    };
    _events.add(
      Map.unmodifiable(<String, Object>{
        'utc': DateTime.now().toUtc().toIso8601String(),
        'operation': operation,
        'ms': elapsedMs,
        'http': ?status,
        'windows_tls_check': ?systemCheck,
        if (error != null) 'issue': NetworkIssue.classify(error).name,
        if (error is SocketException && error.osError != null)
          'os_code': error.osError!.errorCode,
      }),
    );
    if (_events.length > 300) _events.removeAt(0);
  }
}

/// Only retry opening a GET connection before headers or body have been sent.
/// A native check can prompt Schannel to retrieve missing certificates, but
/// never substitutes for successfully validating the connection in Dart.
class CertificateRecovery {
  CertificateRecovery({
    bool? windows,
    Future<bool> Function(DiagnosticEndpoint)? systemCheck,
  }) : _windows = windows ?? Platform.isWindows,
       _systemCheck = systemCheck ?? _checkWithWindows;

  static final shared = CertificateRecovery();
  final bool _windows;
  final Future<bool> Function(DiagnosticEndpoint) _systemCheck;
  final _running = <DiagnosticEndpoint, Future<bool>>{};
  final _recent = <DiagnosticEndpoint, Stopwatch>{};
  SecurityContext? _context;
  SecurityContext? get context => _context;

  HttpClient createClient() => HttpClient(context: _context);

  Future<T> open<T>(
    Uri uri,
    Future<T> Function() connect, {
    bool Function()? cancelled,
    void Function()? onRetry,
  }) async {
    final before = _context;
    try {
      return await connect();
    } on TlsException catch (error) {
      final endpoint = DiagnosticEndpoint.match(uri);
      if (!_windows ||
          endpoint == null ||
          NetworkIssue.classify(error) != NetworkIssue.certificate ||
          cancelled?.call() == true) {
        rethrow;
      }
      NetworkTrace.record(uri, elapsedMs: 0, error: error);
      if (identical(before, _context) && !await _recover(endpoint)) rethrow;
      if (cancelled?.call() == true) rethrow;
      onRetry?.call();
      return connect();
    }
  }

  Future<bool> _recover(DiagnosticEndpoint endpoint) {
    final pending = _running[endpoint];
    if (pending != null) return pending;
    final last = _recent[endpoint];
    if (last != null && last.elapsed < const Duration(minutes: 1)) {
      return Future.value(false);
    }
    final watch = _recent[endpoint] = Stopwatch()..start();
    return _running[endpoint] = Future.microtask(() async {
      var ok = false;
      try {
        if (await _systemCheck(endpoint).timeout(const Duration(seconds: 6))) {
          // defaultContext may already have cached an incomplete root store.
          _context = SecurityContext(withTrustedRoots: true);
          ok = true;
        }
      } catch (_) {
        // Preserve the original TLS failure on stripped-down Windows systems.
      } finally {
        NetworkTrace.record(
          endpoint.uri,
          elapsedMs: watch.elapsedMilliseconds,
          systemCheck: ok,
        );
        _running.remove(endpoint);
      }
      return ok;
    });
  }

  static Future<bool> _checkWithWindows(DiagnosticEndpoint endpoint) async {
    // Use only the Windows-supplied Schannel client, never a PATH lookup,
    // shell, user curl config, business URL, credential or redirect.
    final root = Platform.environment['SystemRoot'];
    if (root == null || !RegExp(r'^[a-zA-Z]:\\').hasMatch(root)) return false;
    final result = await Process.run(
      '$root\\System32\\curl.exe',
      [
        '--disable',
        '--silent',
        '--head',
        '--max-time',
        '5',
        '--output',
        'NUL',
        'https://${endpoint.host}/',
      ],
      includeParentEnvironment: false,
      environment: {'SystemRoot': root},
    );
    return result.exitCode == 0;
  }
}

class NetworkCheckResult {
  const NetworkCheckResult(this.endpoint, this.stages, this.message, this.ok);
  final DiagnosticEndpoint endpoint;
  final Map<String, String> stages;
  final String message;
  final bool ok;
}

/// Invoked explicitly by the user. Probes use fixed anonymous endpoints only.
class NetworkSelfCheck {
  static const _limit = Duration(seconds: 5);

  // Do not trust HTTP 200 or optional headers alone. Only the numeric code
  // leaves this function. In particular, the QR payload is never logged.
  static Future<int> readApiCode(Stream<List<int>> response) async {
    final bytes = <int>[];
    await for (final chunk in response) {
      if (chunk.length > 64 * 1024 - bytes.length) {
        throw const FormatException('Oversized diagnostic response');
      }
      bytes.addAll(chunk);
    }
    final body = jsonDecode(utf8.decode(bytes));
    if (body is Map && body['code'] is int) return body['code'] as int;
    throw const FormatException('Invalid diagnostic response');
  }

  static bool accepts(DiagnosticEndpoint endpoint, int code) =>
      code == 0 || (endpoint == DiagnosticEndpoint.api && code == -101);

  Future<List<NetworkCheckResult>> run() =>
      Future.wait(DiagnosticEndpoint.values.map(_probe));

  Future<NetworkCheckResult> _probe(DiagnosticEndpoint endpoint) async {
    final stages = <String, String>{};
    final watch = Stopwatch()..start();
    final recovery = CertificateRecovery.shared;
    var retried = false;
    HttpClient? client;
    var stage = 'dns';
    final uri = endpoint.uri;
    try {
      await InternetAddress.lookup(endpoint.host).timeout(_limit);
      stages[stage] = '${watch.elapsedMilliseconds} ms';
      stage = 'tcp';
      watch.reset();
      final socket = await Socket.connect(endpoint.host, 443, timeout: _limit);
      socket.destroy();
      stages[stage] = '${watch.elapsedMilliseconds} ms';
      stage = 'tls';
      watch.reset();
      final request = await recovery.open(uri, () {
        client?.close(force: true);
        final http = client = recovery.createClient()
          ..connectionTimeout = _limit;
        return http.getUrl(uri).timeout(_limit);
      }, onRetry: () => retried = true);
      stages[stage] = '${watch.elapsedMilliseconds} ms';
      if (retried) stages['windows_retry'] = 'verified';
      stage = 'http';
      request.followRedirects = false;
      watch.reset();
      final response = await request.close().timeout(_limit);
      final status = response.statusCode;
      stages[stage] = '$status (${watch.elapsedMilliseconds} ms)';
      stage = 'body';
      final code = status == HttpStatus.ok
          ? await readApiCode(response).timeout(_limit)
          : null;
      if (code != null) stages['api_code'] = '$code';
      NetworkTrace.record(
        uri,
        elapsedMs: watch.elapsedMilliseconds,
        status: status,
      );
      final ok = code != null && accepts(endpoint, code);
      return NetworkCheckResult(
        endpoint,
        stages,
        ok
            ? (retried ? '系统复检后连接正常' : '连接正常')
            : 'HTTP $status${code == null ? '' : '，接口码 $code'}',
        ok,
      );
    } catch (error) {
      final issue = NetworkIssue.classify(error);
      stages[stage] = issue.name;
      NetworkTrace.record(
        uri,
        elapsedMs: watch.elapsedMilliseconds,
        error: error,
      );
      return NetworkCheckResult(
        endpoint,
        stages,
        error is FormatException
            ? '接口响应格式异常'
            : '${stage.toUpperCase()} · ${issue.label}',
        false,
      );
    } finally {
      client?.close(force: true);
    }
  }
}
