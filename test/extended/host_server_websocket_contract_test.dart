import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter_test/flutter_test.dart';
import 'package:black_hydra/services/host_server.dart';
import 'package:black_hydra/services/host_system_audio_capture.dart';
import 'package:black_hydra/services/host_microphone_playback.dart';

class _HydraRealWebSocketBinding extends AutomatedTestWidgetsFlutterBinding {
  @override
  bool get overrideHttpClient => false;
}

class _FakeHydraRemoteMicrophoneSink implements HydraRemoteMicrophoneSink {
  bool _running = false;
  final List<Uint8List> frames = <Uint8List>[];

  @override
  bool get isRunning => _running;

  @override
  Future<void> start({required void Function(String message) onError}) async {
    _running = true;
  }

  @override
  Future<bool> writeFrame(Uint8List frame) async {
    if (!_running || frame.length != HydraLinuxMicrophonePlayback.frameBytes) {
      return false;
    }
    frames.add(Uint8List.fromList(frame));
    return true;
  }

  @override
  Future<void> stop() async {
    _running = false;
  }
}

class _FakeHydraSystemAudioCapture extends HydraLinuxSystemAudioCapture {
  bool _running = false;
  void Function(Uint8List frame)? _onFrame;

  @override
  bool get isRunning => _running;

  @override
  Future<void> start({
    required void Function(Uint8List frame) onFrame,
    required void Function(String message) onError,
  }) async {
    _onFrame = onFrame;
    _running = true;
  }

  @override
  Future<void> stop() async {
    _running = false;
    _onFrame = null;
  }

  void emitFrame() {
    if (!_running) return;
    _onFrame?.call(Uint8List(3840));
  }
}

void main() {
  _HydraRealWebSocketBinding();

  group('HydraHostServer WebSocket protocol and command validation', () {
    late Directory drop;
    late HydraHostServer host;
    late _FakeHydraSystemAudioCapture audioCapture;
    late _FakeHydraRemoteMicrophoneSink microphonePlayback;

    setUp(() async {
      drop = await Directory.systemTemp.createTemp('black-hydra-ws-contract-');
      audioCapture = _FakeHydraSystemAudioCapture();
      microphonePlayback = _FakeHydraRemoteMicrophoneSink();
      host = HydraHostServer(
        dropDirectory: drop,
        systemAudioCapture: audioCapture,
        remoteMicrophonePlayback: microphonePlayback,
      );
      await host.start(port: 0, allowLan: false);
    });

    tearDown(() async {
      await host.stop();
      host.dispose();
      if (await drop.exists()) {
        await drop.delete(recursive: true);
      }
    });

    Future<WebSocket> connect() {
      return WebSocket.connect(
        'ws://127.0.0.1:${host.port}/ws?token=${host.token}',
      );
    }

    Future<Map<String, dynamic>> sendAndWait(
      WebSocket socket,
      Map<String, Object?> payload,
    ) async {
      final requestId = payload['requestId'];
      final response = socket
          .cast<String>()
          .map((raw) => jsonDecode(raw) as Map<String, dynamic>)
          .firstWhere((message) => message['replyTo'] == requestId)
          .timeout(const Duration(seconds: 4));
      socket.add(jsonEncode(payload));
      return response;
    }

    test(
      'system audio subscription is denied until HOST explicitly allows it',
      () async {
        final socket = await connect();
        addTearDown(socket.close);
        final statusCompleter = Completer<Map<String, dynamic>>();
        final pongCompleter = Completer<Map<String, dynamic>>();
        final subscription = socket.cast<String>().listen((raw) {
          final message = jsonDecode(raw) as Map<String, dynamic>;
          if (message['type'] == 'audio_status' &&
              !statusCompleter.isCompleted) {
            statusCompleter.complete(message);
          }
          if (message['replyTo'] == 'audio-ack-idle-ping' &&
              !pongCompleter.isCompleted) {
            pongCompleter.complete(message);
          }
        });
        addTearDown(subscription.cancel);

        socket.add(
          jsonEncode(<String, Object?>{
            'type': 'audio_subscribe',
            'enabled': true,
          }),
        );
        final status = await statusCompleter.future.timeout(
          const Duration(seconds: 4),
        );
        expect(status['enabled'], isFalse);
        expect(status['allowed'], isFalse);
        expect(status['message'], contains('не разрешена'));

        // A stale ACK from a previously stopped audio stream must not be
        // treated as a command error for a client that is not subscribed.
        socket.add(jsonEncode(<String, Object?>{'type': 'audio_ack'}));
        socket.add(
          jsonEncode(<String, Object?>{
            'type': 'ping',
            'requestId': 'audio-ack-idle-ping',
          }),
        );
        final pong = await pongCompleter.future.timeout(
          const Duration(seconds: 4),
        );
        expect(pong['type'], 'pong');
        expect(pong['ok'], isTrue);
      },
    );

    test(
      'audio ACK window bounds frames and resumes when the client acknowledges',
      () async {
        if (!Platform.isLinux) return;
        final socket = await connect();
        addTearDown(socket.close);
        final statusEnabled = Completer<void>();
        final statusDisabled = Completer<void>();
        final pong = Completer<void>();
        final eightFrames = Completer<void>();
        final ninthFrame = Completer<void>();
        var receivedFrames = 0;
        final subscription = socket.listen((dynamic raw) {
          if (raw is List<int>) {
            receivedFrames++;
            if (receivedFrames == 8 && !eightFrames.isCompleted) {
              eightFrames.complete();
            }
            if (receivedFrames == 9 && !ninthFrame.isCompleted) {
              ninthFrame.complete();
            }
            return;
          }
          if (raw is! String) return;
          final message = jsonDecode(raw) as Map<String, dynamic>;
          if (message['type'] == 'audio_status') {
            if (message['enabled'] == true && !statusEnabled.isCompleted) {
              statusEnabled.complete();
            } else if (message['enabled'] == false &&
                !statusDisabled.isCompleted) {
              statusDisabled.complete();
            }
          }
          if (message['replyTo'] == 'audio-ack-window-ping' &&
              !pong.isCompleted) {
            pong.complete();
          }
        });
        addTearDown(subscription.cancel);

        await host.setSystemAudioAllowed(true);
        socket.add(
          jsonEncode(<String, Object?>{
            'type': 'audio_subscribe',
            'enabled': true,
          }),
        );
        await statusEnabled.future.timeout(const Duration(seconds: 4));
        expect(audioCapture.isRunning, isTrue);

        for (var index = 0; index < 9; index++) {
          audioCapture.emitFrame();
        }
        await eightFrames.future.timeout(const Duration(seconds: 4));
        await Future<void>.delayed(const Duration(milliseconds: 100));
        expect(receivedFrames, 8);

        socket.add(jsonEncode(<String, Object?>{'type': 'audio_ack'}));
        socket.add(
          jsonEncode(<String, Object?>{
            'type': 'ping',
            'requestId': 'audio-ack-window-ping',
          }),
        );
        await pong.future.timeout(const Duration(seconds: 4));
        audioCapture.emitFrame();
        await ninthFrame.future.timeout(const Duration(seconds: 4));

        socket.add(
          jsonEncode(<String, Object?>{
            'type': 'audio_subscribe',
            'enabled': false,
          }),
        );
        await statusDisabled.future.timeout(const Duration(seconds: 4));
        expect(audioCapture.isRunning, isFalse);
      },
    );

    test('microphone uplink is denied by default, single-client, and revoked by HOST', () async {
      if (!Platform.isLinux) return;
      final first = await connect();
      final second = await connect();
      addTearDown(first.close);
      addTearDown(second.close);

      final firstEvents = StreamController<Map<String, dynamic>>.broadcast(
        sync: true,
      );
      final secondEvents = StreamController<Map<String, dynamic>>.broadcast(
        sync: true,
      );
      final firstSubscription = first.listen((dynamic raw) {
        if (raw is String)
          firstEvents.add(jsonDecode(raw) as Map<String, dynamic>);
      });
      final secondSubscription = second.listen((dynamic raw) {
        if (raw is String)
          secondEvents.add(jsonDecode(raw) as Map<String, dynamic>);
      });
      addTearDown(firstSubscription.cancel);
      addTearDown(secondSubscription.cancel);
      addTearDown(firstEvents.close);
      addTearDown(secondEvents.close);

      final deniedFuture = firstEvents.stream
          .firstWhere((message) => message['type'] == 'audio_mic_status')
          .timeout(const Duration(seconds: 4));
      first.add(
        jsonEncode(<String, Object?>{
          'type': 'audio_mic_subscribe',
          'enabled': true,
        }),
      );
      final denied = await deniedFuture;
      expect(denied['enabled'], isFalse);
      expect(denied['allowed'], isFalse);
      expect(microphonePlayback.isRunning, isFalse);

      await host.setRemoteMicrophoneAllowed(true);
      final activeFuture = firstEvents.stream
          .firstWhere(
            (message) =>
                message['type'] == 'audio_mic_status' &&
                message['enabled'] == true,
          )
          .timeout(const Duration(seconds: 4));
      first.add(
        jsonEncode(<String, Object?>{
          'type': 'audio_mic_subscribe',
          'enabled': true,
        }),
      );
      final active = await activeFuture;
      expect(active['format'], 'pcm_s16le');
      expect(active['sampleRate'], 48000);
      expect(active['channels'], 1);
      expect(microphonePlayback.isRunning, isTrue);

      final packet = Uint8List.fromList(
        List<int>.generate(
          HydraLinuxMicrophonePlayback.frameBytes,
          (index) => index % 251,
        ),
      );
      final ackFuture = firstEvents.stream.firstWhere(
        (message) => message['type'] == 'audio_mic_ack',
      );
      first.add(packet);
      final ack = await ackFuture.timeout(const Duration(seconds: 4));
      expect(ack['accepted'], isTrue);
      expect(microphonePlayback.frames, hasLength(1));
      expect(microphonePlayback.frames.single, packet);

      final busyFuture = secondEvents.stream
          .firstWhere((message) => message['type'] == 'audio_mic_status')
          .timeout(const Duration(seconds: 4));
      second.add(
        jsonEncode(<String, Object?>{
          'type': 'audio_mic_subscribe',
          'enabled': true,
        }),
      );
      final busy = await busyFuture;
      expect(busy['enabled'], isFalse);
      expect(busy['message'], contains('занят другим'));
      expect(microphonePlayback.isRunning, isTrue);

      final revokedFuture = firstEvents.stream
          .firstWhere(
            (message) =>
                message['type'] == 'audio_mic_permission' &&
                message['allowed'] == false,
          )
          .timeout(const Duration(seconds: 4));
      await host.setRemoteMicrophoneAllowed(false);
      final revoked = await revokedFuture;
      expect(revoked['allowed'], isFalse);
      expect(microphonePlayback.isRunning, isFalse);
      expect(host.remoteMicrophoneActive, isFalse);
    });

    test('ping receives a correlated pong reply', () async {
      final socket = await connect();
      addTearDown(socket.close);
      final reply = await sendAndWait(socket, {
        'type': 'ping',
        'requestId': 'ping-contract-1',
      });
      expect(reply['type'], 'pong');
      expect(reply['ok'], isTrue);
      expect(reply['replyTo'], 'ping-contract-1');
      expect(reply['at'], isA<String>());
    });

    test(
      'unknown protocol command is rejected with a correlated error',
      () async {
        final socket = await connect();
        addTearDown(socket.close);
        final reply = await sendAndWait(socket, {
          'type': 'not-a-real-command',
          'requestId': 'unknown-command-1',
        });
        expect(reply['type'], 'error');
        expect(reply['ok'], isFalse);
        expect(reply['replyTo'], 'unknown-command-1');
        expect(reply['message'], contains('не поддерживается'));
      },
    );

    test('keyboard input whitelist rejects an arbitrary key name', () async {
      final socket = await connect();
      addTearDown(socket.close);
      final reply = await sendAndWait(socket, {
        'type': 'key',
        'key': 'THIS_IS_NOT_A_VALID_KEY',
        'down': true,
        'requestId': 'invalid-key-1',
      });
      expect(reply['type'], 'error');
      expect(reply['ok'], isFalse);
      expect(reply['replyTo'], 'invalid-key-1');
      expect(reply['message'], contains('белом списке'));
    });

    test('mouse command rejects an unsupported button', () async {
      final socket = await connect();
      addTearDown(socket.close);
      final reply = await sendAndWait(socket, {
        'type': 'mouse_click',
        'button': 'sideways',
        'requestId': 'invalid-mouse-button-1',
      });
      expect(reply['type'], 'error');
      expect(reply['ok'], isFalse);
      expect(reply['replyTo'], 'invalid-mouse-button-1');
      expect(reply['message'], contains('кнопка мыши'));
    });

    test('global action allow-list rejects arbitrary system actions', () async {
      final socket = await connect();
      addTearDown(socket.close);
      final reply = await sendAndWait(socket, {
        'type': 'global',
        'action': 'shutdown_everything',
        'requestId': 'invalid-global-1',
      });
      expect(reply['type'], 'error');
      expect(reply['ok'], isFalse);
      expect(reply['replyTo'], 'invalid-global-1');
      expect(reply['message'], contains('not allowed'));
    });

    test('desktop host explicitly refuses Android touch injection', () async {
      if (Platform.isAndroid || Platform.isIOS) return;

      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      addTearDown(() {
        debugDefaultTargetPlatformOverride = null;
      });

      final socket = await connect();
      addTearDown(socket.close);

      final response = socket
          .cast<String>()
          .map((raw) => jsonDecode(raw) as Map<String, dynamic>)
          .firstWhere(
            (message) =>
                message['type'] == 'ack' && message['event'] == 'gesture',
          )
          .timeout(const Duration(seconds: 4));

      socket.add(
        jsonEncode({'type': 'gesture', 'action': 'tap', 'x': 0.5, 'y': 0.5}),
      );

      final reply = await response;
      expect(reply['accepted'], isFalse);
      expect(reply['note'], contains('Android Accessibility'));
    });
  });
}
