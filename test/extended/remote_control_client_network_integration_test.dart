import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:black_hydra/services/remote_control_client.dart';

class _Wave6RealNetworkBinding extends AutomatedTestWidgetsFlutterBinding {
  @override
  bool get overrideHttpClient => false;
}

void main() {
  _Wave6RealNetworkBinding();

  group('HydraRemoteClient real loopback integration', () {
    test(
      'connects with Bearer authentication and lists files over HTTP',
      () async {
        const token = 'wave-six-integration-token-0123456789-abcdef';
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        final requests = <String>[];
        final sockets = <WebSocket>[];
        final subscription = server.listen((request) async {
          final authorization = request.headers.value(
            HttpHeaders.authorizationHeader,
          );
          final authState = authorization == 'Bearer $token'
              ? 'match'
              : 'mismatch';
          requests.add('${request.method} ${request.uri.path} auth=$authState');

          if (request.uri.path == '/ws') {
            if (authorization != 'Bearer $token') {
              request.response.statusCode = HttpStatus.forbidden;
              await request.response.close();
              return;
            }
            final socket = await WebSocketTransformer.upgrade(request);
            sockets.add(socket);
            socket.listen((dynamic raw) {
              if (raw is! String) return;
              final decoded = jsonDecode(raw);
              if (decoded is Map && decoded['requestId'] != null) {
                socket.add(
                  jsonEncode(<String, Object?>{
                    'type': 'ack',
                    'replyTo': decoded['requestId'],
                    'ok': true,
                  }),
                );
              }
            });
            return;
          }

          if (request.uri.path == '/api/files' && request.method == 'GET') {
            if (authorization != 'Bearer $token') {
              request.response.statusCode = HttpStatus.forbidden;
            } else {
              request.response
                ..statusCode = HttpStatus.ok
                ..headers.contentType = ContentType.json
                ..headers.set(HttpHeaders.cacheControlHeader, 'no-store')
                ..write(
                  jsonEncode(<String, Object?>{
                    'ok': true,
                    'directory': '/integration/BlackHydra_Drop',
                    'files': <Map<String, Object?>>[
                      <String, Object?>{
                        'name': 'integration-report.txt',
                        'size': 19,
                        'modified': '2026-12-02T00:00:00.000Z',
                      },
                    ],
                  }),
                );
            }
            await request.response.close();
            return;
          }

          request.response.statusCode = HttpStatus.notFound;
          await request.response.close();
        });
        final client = HydraRemoteClient();
        try {
          final decoratedUrl =
              'http://127.0.0.1:${server.port}/ignored/path?discard=1#fragment';
          await client
              .connect(serverUrl: decoratedUrl, token: token)
              .timeout(const Duration(seconds: 15));

          expect(client.isConnected, isTrue);
          final files = await client.listFiles().timeout(
            const Duration(seconds: 10),
          );

          expect(files, hasLength(1));
          expect(files.single['name'], 'integration-report.txt');
          expect(files.single['size'], 19);
          expect(requests, contains('GET /ws auth=match'));
          expect(requests, contains('GET /api/files auth=match'));
          expect(requests, hasLength(2));
        } finally {
          await client.dispose().timeout(const Duration(seconds: 5));
          for (final socket in sockets) {
            try {
              await socket.close().timeout(const Duration(seconds: 2));
            } on Object {
              // Best-effort cleanup of the local test peer.
            }
          }
          await subscription.cancel().timeout(const Duration(seconds: 3));
          await server.close(force: true).timeout(const Duration(seconds: 3));
        }
      },
      timeout: const Timeout(Duration(seconds: 35)),
    );

    test(
      'rejects a WebSocket handshake when the Bearer token is wrong',
      () async {
        const expectedToken = 'wave-six-expected-token-0123456789-abcdef';
        const suppliedToken = 'wave-six-different-token-0123456789-abcdef';
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        final rejected = Completer<void>();
        final subscription = server.listen((request) async {
          final supplied = request.headers.value(
            HttpHeaders.authorizationHeader,
          );
          if (request.uri.path == '/ws' &&
              supplied != 'Bearer $expectedToken') {
            request.response.statusCode = HttpStatus.forbidden;
            await request.response.close();
            if (!rejected.isCompleted) rejected.complete();
            return;
          }
          request.response.statusCode = HttpStatus.notFound;
          await request.response.close();
        });
        final client = HydraRemoteClient();
        try {
          await expectLater(
            client.connect(
              serverUrl: 'http://127.0.0.1:${server.port}',
              token: suppliedToken,
            ),
            throwsA(isA<WebSocketException>()),
          );
          await rejected.future.timeout(const Duration(seconds: 5));
          expect(client.isConnected, isFalse);
        } finally {
          await client.dispose();
          await subscription.cancel();
          await server.close(force: true);
        }
      },
      timeout: const Timeout(Duration(seconds: 20)),
    );
  });
}
