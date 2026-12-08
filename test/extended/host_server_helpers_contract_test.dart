import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter_test/flutter_test.dart';
import 'package:black_hydra/services/host_server.dart';
import 'package:black_hydra/services/host_server_helpers.dart';

class _HelpersTestBinding extends AutomatedTestWidgetsFlutterBinding {
  @override
  bool get overrideHttpClient => false;
}

Uint8List _pngHeader({int width = 1920, int height = 1080}) {
  final bytes = Uint8List(24);

  bytes.setAll(0, <int>[
    0x89,
    0x50,
    0x4E,
    0x47,
    0x0D,
    0x0A,
    0x1A,
    0x0A,
    0x00,
    0x00,
    0x00,
    0x0D,
    0x49,
    0x48,
    0x44,
    0x52,
  ]);

  final data = ByteData.sublistView(bytes);
  data.setUint32(16, width, Endian.big);
  data.setUint32(20, height, Endian.big);

  return bytes;
}

Uint8List _jpegFrame({int marker = 0xC0, int width = 640, int height = 480}) {
  final frameHeader = <int>[
    0x08,
    (height >> 8) & 0xFF,
    height & 0xFF,
    (width >> 8) & 0xFF,
    width & 0xFF,
    0x03,
    0x01,
    0x11,
    0x00,
    0x02,
    0x11,
    0x00,
    0x03,
    0x11,
    0x00,
  ];

  final segmentLength = frameHeader.length + 2;

  return Uint8List.fromList(<int>[
    0xFF,
    0xD8,
    0xFF,
    marker,
    (segmentLength >> 8) & 0xFF,
    segmentLength & 0xFF,
    ...frameHeader,
  ]);
}

void main() {
  _HelpersTestBinding();

  group('HostServer image dimension parser', () {
    test('reads PNG IHDR width and height', () {
      expect(readImageDimensions(_pngHeader()), (1920, 1080));
    });

    test('rejects truncated PNG and invalid PNG signature', () {
      final truncated = _pngHeader().sublist(0, 23);
      expect(readImageDimensions(truncated), (0, 0));

      final invalidSignature = _pngHeader()..[4] = 0;
      expect(readImageDimensions(invalidSignature), (0, 0));
    });

    test('rejects invalid IHDR chunk and zero PNG dimensions', () {
      final wrongChunk = _pngHeader()..[12] = 0;
      expect(readImageDimensions(wrongChunk), (0, 0));

      final wrongLength = _pngHeader()..[11] = 12;
      expect(readImageDimensions(wrongLength), (0, 0));

      expect(readImageDimensions(_pngHeader(width: 0)), (0, 0));
      expect(readImageDimensions(_pngHeader(height: 0)), (0, 0));
    });

    test('recognizes all supported JPEG SOF markers', () {
      const markers = <int>[
        0xC0,
        0xC1,
        0xC2,
        0xC3,
        0xC5,
        0xC6,
        0xC7,
        0xC9,
        0xCA,
        0xCB,
        0xCD,
        0xCE,
        0xCF,
      ];

      for (final marker in markers) {
        expect(readImageDimensions(_jpegFrame(marker: marker)), (
          640,
          480,
        ), reason: 'SOF marker 0x${marker.toRadixString(16)}');
      }
    });

    test('skips APP segments and repeated JPEG marker prefix bytes', () {
      final frame = _jpegFrame();

      final bytes = Uint8List.fromList(<int>[
        0xFF,
        0xD8,
        0xFF,
        0xE0,
        0x00,
        0x04,
        0x12,
        0x34,
        0xFF,
        0xFF,
        ...frame.skip(2),
      ]);

      expect(readImageDimensions(bytes), (640, 480));
    });

    test('skips a non-marker byte before a JPEG marker', () {
      final frame = _jpegFrame();
      final bytes = Uint8List.fromList(<int>[
        0xFF,
        0xD8,
        0x7F,
        ...frame.skip(2),
      ]);
      expect(readImageDimensions(bytes), (640, 480));
    });

    test('stops at EOI and SOS when no frame header was found', () {
      for (final marker in <int>[0xD9, 0xDA]) {
        final bytes = Uint8List.fromList(<int>[
          0xFF,
          0xD8,
          0xFF,
          marker,
          ...List<int>.filled(8, 0),
        ]);

        expect(readImageDimensions(bytes), (0, 0));
      }
    });

    test('rejects malformed and truncated JPEG segments safely', () {
      final shortLength = Uint8List.fromList(<int>[
        0xFF,
        0xD8,
        0xFF,
        0xE0,
        0x00,
        0x01,
        ...List<int>.filled(6, 0),
      ]);

      final truncatedSegment = Uint8List.fromList(<int>[
        0xFF,
        0xD8,
        0xFF,
        0xE0,
        0x00,
        0x20,
        ...List<int>.filled(6, 0),
      ]);

      expect(readImageDimensions(shortLength), (0, 0));
      expect(readImageDimensions(truncatedSegment), (0, 0));
    });

    test('rejects JPEG SOF segments shorter than their mandatory header', () {
      final bytes = Uint8List.fromList(<int>[
        0xFF,
        0xD8,
        0xFF,
        0xC0,
        0x00,
        0x07,
        0x08,
        0x00,
        0x10,
        0x00,
        0x20,
        0x03,
      ]);

      expect(readImageDimensions(bytes), (0, 0));
    });

    test('rejects zero-sized JPEG frames and unsupported data', () {
      expect(readImageDimensions(_jpegFrame(width: 0)), (0, 0));
      expect(readImageDimensions(_jpegFrame(height: 0)), (0, 0));
      expect(readImageDimensions(Uint8List(32)), (0, 0));
    });
  });

  group('AppleScript text expression', () {
    test('represents empty text as an empty string', () {
      expect(appleScriptTextExpression(''), '""');
    });

    test('escapes quotes and backslashes', () {
      expect(
        appleScriptTextExpression('say "hi"\\path'),
        r'"say \"hi\"\\path"',
      );
    });

    test('preserves Unicode characters and emoji', () {
      expect(appleScriptTextExpression('Привет — 🐉'), '"Привет — 🐉"');
    });

    test('normalizes CRLF and CR to AppleScript return', () {
      expect(
        appleScriptTextExpression('first\r\nsecond\rthird'),
        '"first" & return & "second" & return & "third"',
      );
    });

    test('converts tabs and consecutive newlines', () {
      expect(
        appleScriptTextExpression('a\n\nb\tc'),
        '"a" & return & return & "b" & tab & "c"',
      );
    });
  });

  group('HostServer screen capture disable path', () {
    late Directory drop;
    late HydraHostServer host;

    setUp(() async {
      drop = await Directory.systemTemp.createTemp('black-hydra-capture-test-');
      host = HydraHostServer(dropDirectory: drop);
    });

    tearDown(() async {
      await host.stop();
      host.dispose();

      if (await drop.exists()) {
        await drop.delete(recursive: true);
      }
    });

    test('requires the host to be running', () async {
      await expectLater(host.setScreenCaptureEnabled(false), throwsStateError);
    });

    test(
      'disabling an already inactive capture is safe and repeatable',
      () async {
        final previousPlatform = debugDefaultTargetPlatformOverride;
        debugDefaultTargetPlatformOverride = TargetPlatform.linux;
        try {
          await host.start(port: 0, allowLan: false);
          expect(host.captureEnabled, isFalse);
          expect(await host.setScreenCaptureEnabled(false), isFalse);
          expect(host.captureEnabled, isFalse);
          expect(await host.setScreenCaptureEnabled(false), isFalse);
          expect(host.captureEnabled, isFalse);
        } finally {
          try {
            await host.stop();
          } finally {
            debugDefaultTargetPlatformOverride = previousPlatform;
          }
        }
      },
    );
  });
}
