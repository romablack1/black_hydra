import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:black_hydra/services/host_server.dart';

class _TerminalSecurityBinding extends AutomatedTestWidgetsFlutterBinding {
  @override
  bool get overrideHttpClient => false;
}

class _TerminalPeer {
  _TerminalPeer(this.socket) {
    _subscription = socket.listen(
      (dynamic event) {
        if (event is! String) return;

        try {
          final decoded = jsonDecode(event);
          if (decoded is Map) {
            _events.add(Map<String, dynamic>.from(decoded));
          }
        } on Object {
          // Ignore non-JSON frames in this test helper.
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
    bool Function(Map<String, dynamic>) predicate, {
    Duration timeout = const Duration(seconds: 20),
  }) {
    return _events.stream.firstWhere(predicate).timeout(timeout);
  }

  Future<Map<String, dynamic>> waitForComplete(String requestId) {
    return nextWhere(
      (message) =>
          message['type'] == 'terminal_complete' &&
          message['replyTo'] == requestId,
    );
  }

  Future<Map<String, dynamic>> waitForOutput(
    String requestId,
    String fragment,
  ) {
    return nextWhere(
      (message) =>
          message['type'] == 'terminal_output' &&
          message['requestId'] == requestId &&
          (message['text'] ?? '').toString().contains(fragment),
    );
  }

  void sendTerminal({
    required String requestId,
    required String command,
    required String password,
  }) {
    socket.add(
      jsonEncode({
        'type': 'terminal_run',
        'requestId': requestId,
        'command': command,
        'masterPassword': password,
      }),
    );
  }

  Future<Map<String, dynamic>> runTerminal({
    required String requestId,
    required String command,
    required String password,
  }) {
    final response = waitForComplete(requestId);

    sendTerminal(requestId: requestId, command: command, password: password);

    return response;
  }

  Future<void> closeSocket() async {
    try {
      await socket.close();
    } on Object {
      // The server may already have closed the connection.
    }
  }

  Future<void> dispose() async {
    await closeSocket();
    await _subscription.cancel();

    if (!_events.isClosed) {
      await _events.close();
    }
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
  _TerminalSecurityBinding();

  final supportedDesktop =
      Platform.isLinux || Platform.isWindows || Platform.isMacOS;

  group('HydraHostServer remote terminal security and process lifecycle', () {
    late Directory drop;
    late HydraHostServer host;

    final peers = <_TerminalPeer>[];

    const password = 'A-long-and-unique-master-password!';

    setUp(() async {
      peers.clear();

      drop = await Directory.systemTemp.createTemp(
        'black-hydra-terminal-security-',
      );

      host = HydraHostServer(dropDirectory: drop);
      await host.start(port: 0, allowLan: false);
    });

    tearDown(() async {
      await host.stop();

      for (final peer in peers) {
        await peer.dispose();
      }

      host.dispose();

      if (await drop.exists()) {
        await drop.delete(recursive: true);
      }
    });

    Future<_TerminalPeer> connect() async {
      final socket = await WebSocket.connect(
        'ws://127.0.0.1:${host.port}/ws?token=${host.token}',
      );

      final peer = _TerminalPeer(socket);
      peers.add(peer);
      return peer;
    }

    Future<void> enableTerminal([String secret = password]) {
      return host.configureRemoteTerminal(
        enabled: true,
        masterPassword: secret,
      );
    }

    test('password length 257 is rejected and the exact 256-character boundary is accepted', () async {
      final tooLong = List<String>.filled(257, 'x').join();

      await expectLater(enableTerminal(tooLong), throwsArgumentError);

      expect(host.remoteTerminalEnabled, isFalse);

      final maximumLength = List<String>.filled(256, 'x').join();

      await enableTerminal(maximumLength);

      expect(host.remoteTerminalEnabled, isTrue);

      await host.configureRemoteTerminal(enabled: false);

      expect(host.remoteTerminalEnabled, isFalse);
    }, skip: !supportedDesktop);

    test('five incorrect passwords activate cooldown and reject the correct password', () async {
      await enableTerminal();

      final peer = await connect();

      for (var attempt = 1; attempt <= 5; attempt++) {
        final response = await peer.runTerminal(
          requestId: 'wrong-password-$attempt',
          command: 'true',
          password: 'Definitely-not-the-master-password!',
        );

        expect(response['type'], 'terminal_complete');
        expect(response['ok'], isFalse);
        expect(response['replyTo'], 'wrong-password-$attempt');
        expect(response['message'], contains('Неверный'));
      }

      final locked = await peer.runTerminal(
        requestId: 'correct-password-during-cooldown',
        command: 'true',
        password: password,
      );

      expect(locked['type'], 'terminal_complete');
      expect(locked['ok'], isFalse);
      expect(locked['message'], contains('блокировка'));
    }, skip: !supportedDesktop);

    test(
      'empty, whitespace-only, oversized and NUL commands are rejected',
      () async {
        await enableTerminal();

        final peer = await connect();

        final invalidCommands = <String>[
          '',
          '   ',
          List<String>.filled(2049, 'x').join(),
          'echo\u0000invalid',
        ];

        for (var index = 0; index < invalidCommands.length; index++) {
          final requestId = 'invalid-command-$index';

          final response = await peer.runTerminal(
            requestId: requestId,
            command: invalidCommands[index],
            password: password,
          );

          expect(response['type'], 'terminal_complete');
          expect(response['ok'], isFalse);
          expect(response['replyTo'], requestId);
          expect(response['message'], contains('1–2048'));
          expect(response.containsKey('exitCode'), isFalse);
        }
      },
      skip: !supportedDesktop,
    );

    test('a command containing exactly 2048 characters is accepted', () async {
      await enableTerminal();

      final peer = await connect();

      final trailingSpaces = List<String>.filled(2044, ' ').join();
      final command = 'true$trailingSpaces';

      expect(command.length, 2048);

      final response = await peer.runTerminal(
        requestId: 'command-exactly-2048',
        command: command,
        password: password,
      );

      expect(response['type'], 'terminal_complete');
      expect(response['ok'], isTrue);
      expect(response['exitCode'], 0);
    }, skip: !Platform.isLinux);

    test(
      'a non-zero process exit code is reported as an unsuccessful command',
      () async {
        await enableTerminal();

        final peer = await connect();
        const requestId = 'terminal-exit-seven';

        final output = peer.waitForOutput(requestId, 'failure');

        final completion = peer.runTerminal(
          requestId: requestId,
          command: 'printf failure; exit 7',
          password: password,
        );

        final firstOutput = await output;
        expect(firstOutput['stream'], 'stdout');

        final response = await completion;

        expect(response['type'], 'terminal_complete');
        expect(response['ok'], isFalse);
        expect(response['exitCode'], 7);
        expect(response['message'], contains('7'));
      },
      skip: !Platform.isLinux,
    );

    test('process output above 256 KiB is stopped and reported', () async {
      await enableTerminal();

      final peer = await connect();
      const requestId = 'terminal-output-limit';

      final limitEvent = peer.nextWhere(
        (message) =>
            message['type'] == 'terminal_output' &&
            message['requestId'] == requestId &&
            message['stream'] == 'stderr' &&
            (message['text'] ?? '').toString().contains('Лимит вывода 256 КиБ'),
      );

      final completion = peer.waitForComplete(requestId);

      peer.sendTerminal(
        requestId: requestId,
        command: 'yes x | head -c 300000',
        password: password,
      );

      final limitMessage = await limitEvent;
      expect(limitMessage['text'], contains('256 КиБ'));

      final response = await completion;

      expect(response['type'], 'terminal_complete');
      expect(response['ok'], isFalse);
      expect(response['message'], contains('лимит вывода'));
    }, skip: !Platform.isLinux);

    test('disabling remote terminal terminates its active process', () async {
      await enableTerminal();

      final peer = await connect();
      const requestId = 'disable-active-terminal';

      final marker = File('${drop.path}/disable-marker.txt');
      final started = peer.waitForOutput(requestId, 'started');
      final completion = peer.waitForComplete(requestId);

      peer.sendTerminal(
        requestId: requestId,
        command: 'printf started; sleep 0.7; printf done > ${marker.path}',
        password: password,
      );

      await started;

      await host.configureRemoteTerminal(enabled: false);

      expect(host.remoteTerminalEnabled, isFalse);

      final response = await completion.timeout(const Duration(seconds: 5));

      expect(response['ok'], isFalse);

      await Future<void>.delayed(const Duration(milliseconds: 900));

      expect(
        await marker.exists(),
        isFalse,
        reason: 'The stopped process must not continue its command.',
      );
    }, skip: !Platform.isLinux);

    test(
      'disconnecting a client terminates its active terminal process',
      () async {
        await enableTerminal();

        final peer = await connect();
        const requestId = 'disconnect-active-terminal';

        final marker = File('${drop.path}/disconnect-marker.txt');
        final started = peer.waitForOutput(requestId, 'started');

        peer.sendTerminal(
          requestId: requestId,
          command: 'printf started; sleep 0.7; printf done > ${marker.path}',
          password: password,
        );

        await started;
        await peer.closeSocket();

        await _waitFor(() => host.clientCount == 0);

        await Future<void>.delayed(const Duration(milliseconds: 900));

        expect(
          await marker.exists(),
          isFalse,
          reason: 'The disconnected client process must be terminated.',
        );
      },
      skip: !Platform.isLinux,
    );

    test('stopping the host terminates its active terminal process and revokes its token', () async {
      await enableTerminal();

      final peer = await connect();
      const requestId = 'stop-active-terminal';

      final marker = File('${drop.path}/stop-marker.txt');
      final started = peer.waitForOutput(requestId, 'started');

      peer.sendTerminal(
        requestId: requestId,
        command: 'printf started; sleep 0.7; printf done > ${marker.path}',
        password: password,
      );

      await started;

      await host.stop();

      expect(host.isRunning, isFalse);
      expect(host.token, isNull);
      expect(host.remoteTerminalEnabled, isFalse);

      await Future<void>.delayed(const Duration(milliseconds: 900));

      expect(
        await marker.exists(),
        isFalse,
        reason: 'The host must terminate its active terminal process.',
      );
    }, skip: !Platform.isLinux);
  }, skip: !supportedDesktop);
}
