import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:black_hydra/services/host_server.dart';

class _HydraProtocolSecurityBinding extends AutomatedTestWidgetsFlutterBinding {
  @override
  bool get overrideHttpClient => false;
}

class _WsPeer {
  _WsPeer(this.socket) {
    _subscription = socket.listen(
      (dynamic event) {
        if (event is! String) return;
        try {
          final decoded = jsonDecode(event);
          if (decoded is Map) {
            _events.add(Map<String, dynamic>.from(decoded));
          }
        } on Object {
          // Ignore non-JSON server events in this protocol test helper.
        }
      },
      onDone: () {
        if (!_events.isClosed) unawaited(_events.close());
      },
    );
  }

  final WebSocket socket;
  final StreamController<Map<String, dynamic>> _events =
      StreamController<Map<String, dynamic>>.broadcast();

  late final StreamSubscription<dynamic> _subscription;

  Future<Map<String, dynamic>> nextWhere(
    bool Function(Map<String, dynamic>) predicate,
  ) {
    return _events.stream
        .firstWhere(predicate)
        .timeout(const Duration(seconds: 5));
  }

  Future<Map<String, dynamic>> sendAndWait(Map<String, Object?> payload) {
    final requestId = payload['requestId'];
    if (requestId == null) {
      throw ArgumentError.value(requestId, 'requestId');
    }

    final response = nextWhere((message) => message['replyTo'] == requestId);
    socket.add(jsonEncode(payload));
    return response;
  }

  Future<Map<String, dynamic>> sendRawAndWait(String raw) {
    final response = nextWhere((message) => message['type'] == 'error');
    socket.add(raw);
    return response;
  }

  void sendBinary(List<int> bytes) => socket.add(bytes);

  Future<void> dispose() async {
    await _subscription.cancel();
    if (!_events.isClosed) await _events.close();
  }
}

Future<void> _waitFor(
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 5),
}) async {
  final deadline = DateTime.now().add(timeout);

  while (DateTime.now().isBefore(deadline)) {
    if (condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }

  expect(condition(), isTrue, reason: 'Condition was not reached in time.');
}

void main() {
  _HydraProtocolSecurityBinding();

  group('HydraHostServer protocol security and lifecycle', () {
    late Directory drop;
    late HydraHostServer host;
    late HttpClient http;

    final peers = <_WsPeer>[];

    setUp(() async {
      peers.clear();

      drop = await Directory.systemTemp.createTemp(
        'black-hydra-protocol-security-',
      );
      host = HydraHostServer(dropDirectory: drop);
      http = HttpClient();

      await host.start(port: 0, allowLan: false);
    });

    tearDown(() async {
      http.close(force: true);

      await host.stop();

      for (final peer in peers) {
        await peer.dispose();
      }

      host.dispose();

      if (await drop.exists()) {
        await drop.delete(recursive: true);
      }
    });

    Future<_WsPeer> connect() async {
      final socket = await WebSocket.connect(
        'ws://127.0.0.1:${host.port}/ws?token=${host.token}',
      );
      final peer = _WsPeer(socket);
      peers.add(peer);
      return peer;
    }

    test(
      'malformed JSON and non-object JSON receive protocol errors',
      () async {
        final peer = await connect();

        final malformed = await peer.sendRawAndWait('{');
        expect(malformed['type'], 'error');
        expect(malformed['ok'], isFalse);
        expect(malformed['message'], isA<String>());

        final nonObject = await peer.sendRawAndWait('[]');
        expect(nonObject['type'], 'error');
        expect(nonObject['ok'], isFalse);
        expect(nonObject['message'], contains('JSON-объект'));
      },
    );

    test('unapproved binary microphone frames are ignored safely', () async {
      final peer = await connect();

      // Binary WebSocket frames are now reserved for the opt-in microphone
      // uplink. An authenticated client cannot activate that channel by merely
      // sending bytes: HOST permission and an audio_mic_subscribe handshake
      // are both required. The server silently ignores unsolicited frames.
      peer.sendBinary([0, 1, 2, 255]);
      await Future<void>.delayed(const Duration(milliseconds: 80));

      expect(peer.socket.readyState, WebSocket.open);
      expect(host.clientCount, 1);

      final pong = await peer.sendAndWait({
        'type': 'ping',
        'requestId': 'binary-frame-did-not-break-control-channel',
      });
      expect(pong['type'], 'pong');
      expect(pong['ok'], isTrue);
    });

    test('WebSocket messages larger than one MiB are rejected', () async {
      final peer = await connect();
      final oversized = List<String>.filled(
        1024 * 1024 + 1,
        'x',
        growable: false,
      ).join();

      final response = await peer.sendRawAndWait(oversized);

      expect(response['type'], 'error');
      expect(response['message'], contains('1 МиБ'));
    });

    test(
      'text input above 10000 characters is rejected before injection',
      () async {
        final peer = await connect();

        final response = await peer.sendAndWait({
          'type': 'text',
          'requestId': 'text-over-limit',
          'text': List<String>.filled(10001, 'a', growable: false).join(),
        });

        expect(response['type'], 'error');
        expect(response['ok'], isFalse);
        expect(response['replyTo'], 'text-over-limit');
        expect(response['message'], contains('10 000'));
      },
    );

    test('clipboard content above 500000 characters is rejected', () async {
      final peer = await connect();

      final response = await peer.sendAndWait({
        'type': 'clipboard_set',
        'requestId': 'clipboard-over-limit',
        'text': List<String>.filled(500001, 'a', growable: false).join(),
      });

      expect(response['type'], 'error');
      expect(response['ok'], isFalse);
      expect(response['replyTo'], 'clipboard-over-limit');
      expect(response['message'], contains('500 000'));
    });

    test('absolute mouse movement without coordinates is rejected', () async {
      final peer = await connect();

      final response = await peer.sendAndWait({
        'type': 'mouse_move_absolute',
        'requestId': 'mouse-missing-coordinate',
        'y': 10,
      });

      expect(response['type'], 'error');
      expect(response['ok'], isFalse);
      expect(response['replyTo'], 'mouse-missing-coordinate');
      expect(response['message'], contains('координаты'));
    });

    test(
      'ninth WebSocket client is rejected after the eight-client limit',
      () async {
        for (var index = 0; index < 8; index++) {
          await connect();
        }

        await _waitFor(() => host.clientCount == 8);
        expect(host.clientCount, 8);

        final ninth = await connect();

        await _waitFor(() => ninth.socket.closeCode != null);

        expect(ninth.socket.closeCode, WebSocketStatus.policyViolation);
        expect(host.clientCount, 8);
      },
    );

    test(
      'stopping host closes connected clients and revokes the token',
      () async {
        final first = await connect();
        final second = await connect();

        await _waitFor(() => host.clientCount == 2);

        final oldToken = host.token;
        expect(oldToken, isNotNull);

        await host.stop();

        expect(host.isRunning, isFalse);
        expect(host.token, isNull);
        expect(host.port, 0);
        expect(host.clientCount, 0);

        await _waitFor(
          () =>
              first.socket.closeCode != null && second.socket.closeCode != null,
        );

        expect(first.socket.closeCode, isNotNull);
        expect(second.socket.closeCode, isNotNull);
      },
    );

    test(
      'invalid Bearer token takes precedence over a valid custom header',
      () async {
        final uri = Uri(
          scheme: 'http',
          host: InternetAddress.loopbackIPv4.address,
          port: host.port,
          path: '/',
        );

        final request = await http.getUrl(uri);
        request.headers
          ..set(HttpHeaders.authorizationHeader, 'Bearer ${'0' * 64}')
          ..set('X-Black-Hydra-Token', host.token!);

        final response = await request.close();

        expect(response.statusCode, HttpStatus.forbidden);
        expect(
          response.headers.value(HttpHeaders.cacheControlHeader),
          'no-store',
        );
        await response.drain<void>();
      },
    );
  });
}
