import 'package:flutter_test/flutter_test.dart';
import 'package:black_hydra/services/host_server_helpers.dart';

void main() {
  group('WebRTC/JPEG preview handoff', () {
    test('JPEG remains active before a real rendered frame', () {
      expect(
        shouldStopDesktopPreview(
          hasActiveWebRtcSession: false,
          firstFrameRendered: false,
        ),
        isFalse,
      );
      expect(
        shouldStopDesktopPreview(
          hasActiveWebRtcSession: true,
          firstFrameRendered: false,
        ),
        isFalse,
        reason: 'A created peer, ICE connected state or attached track is not a decoded frame.',
      );
    });

    test('JPEG stops only after first frame from the active session', () {
      expect(
        shouldStopDesktopPreview(
          hasActiveWebRtcSession: true,
          firstFrameRendered: true,
        ),
        isTrue,
      );
    });

    test(
      'stale first-frame notification cannot stop preview without session',
      () {
        expect(
          shouldStopDesktopPreview(
            hasActiveWebRtcSession: false,
            firstFrameRendered: true,
          ),
          isFalse,
        );
      },
    );
  });
}
