import 'package:flutter_test/flutter_test.dart';
import 'package:black_hydra/services/remote_webrtc_session.dart';

void main() {
  group('HydraWebRtcSession lifecycle', () {
    test(
      'concurrent resets and closes are serialized and idempotent',
      () async {
        final session = HydraWebRtcSession();

        await Future.wait<void>(<Future<void>>[
          session.reset(),
          session.reset(),
          session.close(),
          session.close(),
        ]);

        expect(session.isStarted, isFalse);
        expect(session.rendererReady, isFalse);
        expect(session.connectionState, 'Остановлено');
      },
    );

    test('reset remains reusable until close is requested', () async {
      final session = HydraWebRtcSession();

      await session.reset();
      await session.reset();

      expect(session.isStarted, isFalse);
      expect(session.rendererReady, isFalse);

      await session.close();
    });

    test('closed session rejects later renderer initialization', () async {
      final session = HydraWebRtcSession();
      await session.close();

      await expectLater(session.initializeRenderer(), throwsStateError);
      await session.close();
    });

    test('reset after close reuses the idempotent close future', () async {
      final session = HydraWebRtcSession();
      await session.close();

      await expectLater(session.reset(), completes);
      expect(session.rendererReady, isFalse);
    });
  });
}
