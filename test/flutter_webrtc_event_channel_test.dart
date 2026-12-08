import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/src/native/event_channel.dart'
    show FlutterWebRTCEventChannel;

void main() {
  group('FlutterWebRTCEventChannel.normalizeEvent', () {
    test('normalizes a flat KWin cursor metadata event', () {
      final result = FlutterWebRTCEventChannel.normalizeEvent(
        <String, dynamic>{
          'event': 'blackHydraCursorMetadata',
          'trackId': 'track-123',
          'cursorId': 7,
          'x': 420,
          'y': 240,
          'visible': true,
        },
      );

      expect(result, isNotNull);
      final cursorEvent = result!['blackHydraCursorMetadata'];
      expect(cursorEvent, isA<Map<String, dynamic>>());
      expect(cursorEvent['trackId'], 'track-123');
      expect(cursorEvent['cursorId'], 7);
      expect(cursorEvent['x'], 420);
      expect(cursorEvent['visible'], isTrue);
    });

    test('ignores events without a non-empty event name', () {
      expect(
        FlutterWebRTCEventChannel.normalizeEvent(
          <String, dynamic>{'blackHydraCursorMetadata': <String, dynamic>{}},
        ),
        isNull,
      );
      expect(
        FlutterWebRTCEventChannel.normalizeEvent(
          <String, dynamic>{'event': null, 'trackId': 'track-123'},
        ),
        isNull,
      );
      expect(FlutterWebRTCEventChannel.normalizeEvent(null), isNull);
      expect(FlutterWebRTCEventChannel.normalizeEvent('not-a-map'), isNull);
    });
  });
}
