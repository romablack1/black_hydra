import 'dart:async';
import 'dart:io';

/// The result of one independently measured network layer.
enum HydraProbeStatus { passed, failed, skipped }

class HydraProbeResult {
  const HydraProbeResult({
    required this.name,
    required this.status,
    required this.message,
    this.elapsed = Duration.zero,
  });

  final String name;
  final HydraProbeStatus status;
  final String message;
  final Duration elapsed;

  bool get passed => status == HydraProbeStatus.passed;
}

class HydraNetworkDiagnosticsReport {
  const HydraNetworkDiagnosticsReport({
    required this.origin,
    required this.results,
  });

  final Uri origin;
  final List<HydraProbeResult> results;

  int get passedCount =>
      results.where((item) => item.status == HydraProbeStatus.passed).length;
  int get failedCount =>
      results.where((item) => item.status == HydraProbeStatus.failed).length;
}

/// Performs bounded DNS, TCP, TLS, HTTPS and authenticated WebSocket probes.
///
/// This class only observes the configured endpoint. It does not scan ports,
/// modify routes, change DNS settings, use hidden transports or infer the
/// reason a network policy rejected a connection.
class HydraNetworkDiagnostics {
  const HydraNetworkDiagnostics({this.timeout = const Duration(seconds: 5)});

  final Duration timeout;

  Future<HydraNetworkDiagnosticsReport> run({
    required String serverUrl,
    required String token,
  }) async {
    final parsed = _parseOrigin(serverUrl);
    if (parsed == null) {
      return HydraNetworkDiagnosticsReport(
        origin: Uri(),
        results: const <HydraProbeResult>[
          HydraProbeResult(
            name: 'URL',
            status: HydraProbeStatus.failed,
            message: 'Нужен корректный http:// или https:// URL без логина, пароля, query и fragment.',
          ),
        ],
      );
    }

    final results = <HydraProbeResult>[];
    final host = parsed.host;
    final port = parsed.hasPort
        ? parsed.port
        : (parsed.scheme == 'https' ? 443 : 80);

    final addresses = await _measure<List<InternetAddress>>(
      name: 'DNS',
      action: () async {
        final literal = InternetAddress.tryParse(host);
        if (literal != null) return <InternetAddress>[literal];
        return InternetAddress.lookup(host).timeout(timeout);
      },
      describe: (value) =>
          'Найдено адресов: ${value.length} (${value.map((e) => e.address).join(', ')})',
    );
    results.add(addresses.result);
    if (addresses.value == null || addresses.value!.isEmpty) {
      results.addAll(_skipAfterDns());
      return HydraNetworkDiagnosticsReport(origin: parsed, results: results);
    }

    final tcp = await _measure<Socket>(
      name: 'TCP $port',
      action: () => Socket.connect(host, port, timeout: timeout),
      describe: (_) => 'TCP-соединение установлено с $host:$port',
      cleanup: (socket) async {
        socket.destroy();
      },
    );
    results.add(tcp.result);
    if (tcp.value == null) {
      results.addAll(_skipAfterTcp(parsed.scheme));
      return HydraNetworkDiagnosticsReport(origin: parsed, results: results);
    }

    if (parsed.scheme == 'https') {
      final tls = await _measure<SecureSocket>(
        name: 'TLS',
        action: () => SecureSocket.connect(
          host,
          port,
          timeout: timeout,
          onBadCertificate: (_) => false,
        ),
        describe: (socket) =>
            'TLS установлен; протокол ${socket.selectedProtocol ?? 'не объявлен ALPN'}',
        cleanup: (socket) async {
          await socket.close();
        },
      );
      results.add(tls.result);
      if (tls.value == null) {
        results.add(
          const HydraProbeResult(
            name: 'HTTPS',
            status: HydraProbeStatus.skipped,
            message: 'Пропущено: TLS не установлен.',
          ),
        );
        results.add(
          const HydraProbeResult(
            name: 'WSS',
            status: HydraProbeStatus.skipped,
            message: 'Пропущено: TLS не установлен.',
          ),
        );
        return HydraNetworkDiagnosticsReport(origin: parsed, results: results);
      }
    } else {
      results.add(
        const HydraProbeResult(
          name: 'TLS',
          status: HydraProbeStatus.skipped,
          message: 'Пропущено: адрес использует HTTP, TLS не запрошен.',
        ),
      );
    }

    final httpResult = await _measure<HttpStatusResult>(
      name: 'HTTPS/HTTP + авторизация',
      action: () async {
        final client = HttpClient()..connectionTimeout = timeout;
        client.badCertificateCallback = (_, __, ___) => false;
        try {
          final request = await client.getUrl(parsed).timeout(timeout);
          request.followRedirects = false;
          if (token.trim().isNotEmpty) {
            request.headers.set(
              HttpHeaders.authorizationHeader,
              'Bearer ${token.trim()}',
            );
          }
          final response = await request.close().timeout(timeout);
          await response.drain<void>();
          return HttpStatusResult(response.statusCode);
        } finally {
          client.close(force: true);
        }
      },
      describe: (value) => _httpDescription(value.statusCode),
      isSuccess: (value) => value.statusCode >= 200 && value.statusCode < 400,
    );
    results.add(httpResult.result);

    final wsScheme = parsed.scheme == 'https' ? 'wss' : 'ws';
    final wsUri = parsed.replace(
      scheme: wsScheme,
      path: '/ws',
      query: null,
      fragment: null,
    );
    final ws = await _measure<WebSocket>(
      name: wsScheme.toUpperCase(),
      action: () => WebSocket.connect(
        wsUri.toString(),
        headers: token.trim().isEmpty
            ? const <String, dynamic>{}
            : <String, dynamic>{
                HttpHeaders.authorizationHeader: 'Bearer ${token.trim()}',
              },
      ).timeout(timeout),
      describe: (_) => 'WebSocket Upgrade принят на ${wsUri.path}',
      cleanup: (socket) async {
        await socket.close(
          WebSocketStatus.normalClosure,
          'Diagnostics complete',
        );
      },
    );
    results.add(ws.result);

    return HydraNetworkDiagnosticsReport(origin: parsed, results: results);
  }

  Uri? _parseOrigin(String input) {
    final uri = Uri.tryParse(input.trim());
    if (uri == null ||
        !const <String>{'http', 'https'}.contains(uri.scheme.toLowerCase()) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        (uri.path.isNotEmpty && uri.path != '/')) {
      return null;
    }
    return uri.replace(
      scheme: uri.scheme.toLowerCase(),
      path: '',
      query: null,
      fragment: null,
    );
  }

  List<HydraProbeResult> _skipAfterDns() => <HydraProbeResult>[
    const HydraProbeResult(
      name: 'TCP',
      status: HydraProbeStatus.skipped,
      message: 'Пропущено: DNS не разрешился.',
    ),
    const HydraProbeResult(
      name: 'TLS',
      status: HydraProbeStatus.skipped,
      message: 'Пропущено: нет TCP-соединения.',
    ),
    const HydraProbeResult(
      name: 'HTTPS/HTTP + авторизация',
      status: HydraProbeStatus.skipped,
      message: 'Пропущено: DNS/TCP недоступны.',
    ),
    const HydraProbeResult(
      name: 'WSS',
      status: HydraProbeStatus.skipped,
      message: 'Пропущено: DNS/TCP недоступны.',
    ),
  ];

  List<HydraProbeResult> _skipAfterTcp(String scheme) => <HydraProbeResult>[
    HydraProbeResult(
      name: 'TLS',
      status: HydraProbeStatus.skipped,
      message: 'Пропущено: TCP недоступен.',
    ),
    const HydraProbeResult(
      name: 'HTTPS/HTTP + авторизация',
      status: HydraProbeStatus.skipped,
      message: 'Пропущено: TCP недоступен.',
    ),
    HydraProbeResult(
      name: scheme == 'https' ? 'WSS' : 'WS',
      status: HydraProbeStatus.skipped,
      message: 'Пропущено: TCP недоступен.',
    ),
  ];

  String _httpDescription(int status) {
    if (status >= 200 && status < 300)
      return 'HTTP $status — endpoint ответил успешно.';
    if (status == HttpStatus.forbidden)
      return 'HTTP 403 — узел доступен, но отказал в авторизации.';
    if (status >= 300 && status < 400)
      return 'HTTP $status — получен redirect; автоматический переход отключён.';
    if (status >= 400 && status < 500)
      return 'HTTP $status — endpoint доступен, но запрос отклонён.';
    return 'HTTP $status — сервер вернул ошибку.';
  }

  Future<_Measured<T>> _measure<T>({
    required String name,
    required Future<T> Function() action,
    required String Function(T value) describe,
    Future<void> Function(T value)? cleanup,
    bool Function(T value)? isSuccess,
  }) async {
    final watch = Stopwatch()..start();
    try {
      final measuredValue = await action().timeout(timeout);
      watch.stop();
      try {
        final result = HydraProbeResult(
          name: name,
          status: (isSuccess?.call(measuredValue) ?? true)
              ? HydraProbeStatus.passed
              : HydraProbeStatus.failed,
          message: describe(measuredValue),
          elapsed: watch.elapsed,
        );
        return _Measured<T>(measuredValue, result);
      } finally {
        if (measuredValue != null && cleanup != null) {
          try {
            await cleanup(measuredValue);
          } on Object {
            // Cleanup failure does not invalidate the completed connectivity probe.
          }
        }
      }
    } on Object catch (error) {
      watch.stop();
      return _Measured<T>(
        null,
        HydraProbeResult(
          name: name,
          status: HydraProbeStatus.failed,
          message: _safeError(error),
          elapsed: watch.elapsed,
        ),
      );
    }
  }

  String _safeError(Object error) {
    if (error is TimeoutException) return 'Тайм-аут (${timeout.inSeconds} с).';
    if (error is SocketException) return error.message;
    if (error is HandshakeException)
      return 'TLS handshake завершился ошибкой: ${error.message}';
    if (error is WebSocketException)
      return 'WebSocket handshake отклонён: ${error.message}';
    return error.runtimeType.toString();
  }
}

class HttpStatusResult {
  const HttpStatusResult(this.statusCode);
  final int statusCode;
}

class _Measured<T> {
  const _Measured(this.value, this.result);
  final T? value;
  final HydraProbeResult result;
}
