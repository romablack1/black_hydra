import 'dart:async';
import 'dart:io';

import 'package:black_hydra/services/network_diagnostics.dart';
import 'package:flutter_test/flutter_test.dart';

class _NetworkDiagnosticsBinding extends AutomatedTestWidgetsFlutterBinding {
  @override
  bool get overrideHttpClient => false;
}

void main() {
  _NetworkDiagnosticsBinding();

  group('HydraNetworkDiagnostics', () {
    late HttpServer server;
    late StreamSubscription<HttpRequest> subscription;
    var allowWebSocket = true;

    setUp(() async {
      allowWebSocket = true;
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      subscription = server.listen((request) async {
        final token = request.headers.value(HttpHeaders.authorizationHeader);
        if (token != 'Bearer ${'a' * 64}') {
          request.response.statusCode = HttpStatus.forbidden;
          await request.response.close();
          return;
        }
        if (request.uri.path == '/ws') {
          if (!allowWebSocket) {
            request.response.statusCode = HttpStatus.forbidden;
            await request.response.close();
            return;
          }
          final socket = await WebSocketTransformer.upgrade(request);
          await socket.listen((_) {}).cancel();
          await socket.close(WebSocketStatus.normalClosure);
          return;
        }
        request.response.statusCode = HttpStatus.ok;
        request.response.headers.contentType = ContentType.text;
        request.response.write('BLACK HYDRA test endpoint');
        await request.response.close();
      });
    });

    tearDown(() async {
      await subscription.cancel();
      await server.close(force: true);
    });

    test(
      'checks loopback DNS/TCP/HTTP and authenticated WS without TLS',
      () async {
        final report = await const HydraNetworkDiagnostics(
          timeout: Duration(seconds: 2),
        ).run(serverUrl: 'http://127.0.0.1:${server.port}', token: 'a' * 64);

        expect(report.results.map((item) => item.name), <String>[
          'DNS',
          'TCP ${server.port}',
          'TLS',
          'HTTPS/HTTP + авторизация',
          'WS',
        ]);
        expect(report.results[0].status, HydraProbeStatus.passed);
        expect(report.results[1].status, HydraProbeStatus.passed);
        expect(report.results[2].status, HydraProbeStatus.skipped);
        expect(report.results[3].status, HydraProbeStatus.passed);
        expect(report.results[4].status, HydraProbeStatus.passed);
      },
    );

    test(
      'distinguishes HTTP success from an independent WebSocket refusal',
      () async {
        allowWebSocket = false;
        final report = await const HydraNetworkDiagnostics(
          timeout: Duration(seconds: 2),
        ).run(serverUrl: 'http://127.0.0.1:${server.port}', token: 'a' * 64);

        expect(report.results[3].status, HydraProbeStatus.passed);
        expect(report.results[4].status, HydraProbeStatus.failed);
        expect(report.results[4].message, contains('WebSocket'));
      },
    );

    test(
      'rejects a wrong Bearer token at both authenticated endpoints',
      () async {
        final report =
            await const HydraNetworkDiagnostics(timeout: Duration(seconds: 2))
                .run(
                  serverUrl: 'http://127.0.0.1:${server.port}',
                  token: 'wrong-token',
                );

        expect(report.results[3].status, HydraProbeStatus.failed);
        expect(report.results[3].message, contains('403'));
        expect(report.results[4].status, HydraProbeStatus.failed);
      },
    );

    test(
      'rejects credentials and unsupported URL schemes before networking',
      () async {
        final diagnostics = const HydraNetworkDiagnostics();
        final invalid = await diagnostics.run(
          serverUrl: 'ftp://user:pass@example.test/path',
          token: 'never-used',
        );

        expect(invalid.results, hasLength(1));
        expect(invalid.results.single.status, HydraProbeStatus.failed);
      },
    );
  });
}
