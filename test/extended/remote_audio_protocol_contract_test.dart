import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:black_hydra/services/host_system_audio_capture.dart';
import 'package:black_hydra/services/host_microphone_playback.dart';
import 'package:black_hydra/services/remote_control_client.dart';
import 'package:black_hydra/services/remote_audio_playback.dart';
import 'package:black_hydra/services/remote_audio_capture.dart';

class _AudioProtocolNetworkBinding extends AutomatedTestWidgetsFlutterBinding {
  @override
  bool get overrideHttpClient => false;
}

void main() {
  _AudioProtocolNetworkBinding();

  group('BLACK HYDRA first audio transport contract', () {
    test('PipeWire PCM packets are 20 ms at 48 kHz stereo s16', () {
      expect(HydraLinuxSystemAudioCapture.sampleRate, 48000);
      expect(HydraLinuxSystemAudioCapture.channels, 2);
      expect(HydraLinuxSystemAudioCapture.bytesPerSample, 2);
      expect(HydraLinuxSystemAudioCapture.frameDurationMs, 20);
      expect(HydraLinuxSystemAudioCapture.frameBytes, 3840);
    });

    test('Android microphone uplink uses 20 ms at 48 kHz mono s16', () {
      expect(HydraAndroidMicrophoneCapture.sampleRate, 48000);
      expect(HydraAndroidMicrophoneCapture.channels, 1);
      expect(HydraAndroidMicrophoneCapture.bytesPerSample, 2);
      expect(HydraAndroidMicrophoneCapture.frameDurationMs, 20);
      expect(HydraAndroidMicrophoneCapture.frameBytes, 1920);
      expect(HydraLinuxMicrophonePlayback.frameBytes, 1920);
    });

    test('non-Android client cannot start native microphone capture', () async {
      final capture = HydraAndroidMicrophoneCapture(isAndroid: false);
      await expectLater(
        capture.start(onFrame: (_) {}, onError: (_) {}),
        throwsUnsupportedError,
      );
    });

    test(
      'authenticated WebSocket client receives binary audio as PCM events',
      () async {
        const token = 'black-hydra-audio-loopback-token-0123456789';
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        WebSocket? acceptedSocket;
        final socketReady = Completer<void>();
        final serverSubscription = server.listen((request) async {
          if (request.uri.path != '/ws' ||
              request.headers.value(HttpHeaders.authorizationHeader) !=
                  'Bearer $token') {
            request.response.statusCode = HttpStatus.forbidden;
            await request.response.close();
            return;
          }
          acceptedSocket = await WebSocketTransformer.upgrade(request);
          if (!socketReady.isCompleted) socketReady.complete();
        });
        final client = HydraRemoteClient();
        final received = Completer<Map<String, dynamic>>();
        final microphoneReceived = Completer<Uint8List>();
        StreamSubscription<Map<String, dynamic>>? eventSubscription;
        StreamSubscription<dynamic>? microphoneSubscription;
        try {
          await client.connect(
            serverUrl: 'http://127.0.0.1:${server.port}',
            token: token,
          );
          eventSubscription = client.events.listen((event) {
            if (event['type'] == 'audio_pcm' && !received.isCompleted) {
              received.complete(event);
            }
          });
          await socketReady.future.timeout(const Duration(seconds: 3));
          final expected = Uint8List.fromList(
            List<int>.generate(3840, (index) => index % 256),
          );
          acceptedSocket!.add(expected);
          final event = await received.future.timeout(
            const Duration(seconds: 3),
          );
          expect(event['bytes'], isA<Uint8List>());
          expect(event['bytes'], expected);

          microphoneSubscription = acceptedSocket!.listen((dynamic raw) {
            if (raw is List<int> && !microphoneReceived.isCompleted) {
              microphoneReceived.complete(Uint8List.fromList(raw));
            }
          });
          final microphoneFrame = Uint8List.fromList(
            List<int>.generate(
              HydraAndroidMicrophoneCapture.frameBytes,
              (index) => (255 - index) % 256,
            ),
          );
          await client.sendAudioFrame(microphoneFrame);
          final sentFrame = await microphoneReceived.future.timeout(
            const Duration(seconds: 3),
          );
          expect(sentFrame, microphoneFrame);
        } finally {
          await microphoneSubscription?.cancel();
          await eventSubscription?.cancel();
          await client.dispose();
          try {
            await acceptedSocket?.close();
          } on Object {
            // The client may already have closed the loopback socket.
          }
          await serverSubscription.cancel();
          await server.close(force: true);
        }
      },
    );

    test(
      'Android playback sends start, PCM, volume and stop in order',
      () async {
        const channel = MethodChannel('black_hydra/audio_playback');
        final calls = <MethodCall>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              calls.add(call);
              return true;
            });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(channel, null);
        });

        final player = HydraAndroidAudioPlayback(isAndroid: true);
        await player.start(volume: 0.75);
        await player.write(Uint8List(3840));
        await player.setVolume(0.35);
        await player.stop();

        expect(calls.map((call) => call.method).toList(), <String>[
          'start',
          'write',
          'setVolume',
          'stop',
        ]);
        expect(calls[0].arguments['sampleRate'], 48000);
        expect(calls[0].arguments['channels'], 2);
        expect(calls[1].arguments['bytes'], isA<Uint8List>());
        expect((calls[1].arguments['bytes'] as Uint8List).length, 3840);
        expect(calls[2].arguments['volume'], 0.35);
      },
    );

    test('native Android playback rejects invalid volume', () async {
      final player = HydraAndroidAudioPlayback(isAndroid: true);
      await expectLater(player.start(volume: 1.1), throwsRangeError);
      expect(player.isStarted, isFalse);
    });

    test(
      'non-Android client cannot start the native Android playback sink',
      () async {
        final player = HydraAndroidAudioPlayback(isAndroid: false);
        await expectLater(player.start(), throwsUnsupportedError);
      },
    );
  });
}
