import 'dart:typed_data';

/// Reads the original dimensions from a PNG or JPEG frame.
///
/// Invalid, truncated, or unsupported image headers return (0, 0).
(int, int) readImageDimensions(Uint8List bytes) {
  // PNG signature, IHDR chunk length and IHDR chunk type.
  if (bytes.length >= 24 &&
      bytes[0] == 0x89 &&
      bytes[1] == 0x50 &&
      bytes[2] == 0x4E &&
      bytes[3] == 0x47 &&
      bytes[4] == 0x0D &&
      bytes[5] == 0x0A &&
      bytes[6] == 0x1A &&
      bytes[7] == 0x0A &&
      bytes[8] == 0x00 &&
      bytes[9] == 0x00 &&
      bytes[10] == 0x00 &&
      bytes[11] == 0x0D &&
      bytes[12] == 0x49 &&
      bytes[13] == 0x48 &&
      bytes[14] == 0x44 &&
      bytes[15] == 0x52) {
    final data = ByteData.sublistView(bytes);
    final width = data.getUint32(16);
    final height = data.getUint32(20);

    if (width > 0 && height > 0) return (width, height);
    return (0, 0);
  }

  if (bytes.length >= 4 && bytes[0] == 0xFF && bytes[1] == 0xD8) {
    var offset = 2;

    while (offset + 9 < bytes.length) {
      if (bytes[offset] != 0xFF) {
        offset++;
        continue;
      }

      while (offset < bytes.length && bytes[offset] == 0xFF) {
        offset++;
      }

      if (offset >= bytes.length) break;

      final marker = bytes[offset++];

      if (marker == 0xD9 || marker == 0xDA) break;
      if (offset + 2 > bytes.length) break;

      final segmentLength = (bytes[offset] << 8) | bytes[offset + 1];

      if (segmentLength < 2 || offset + segmentLength > bytes.length) {
        break;
      }

      if ({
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
      }.contains(marker)) {
        // A JPEG SOF segment needs at least 8 bytes including its length.
        if (segmentLength < 8) return (0, 0);

        final height = (bytes[offset + 3] << 8) | bytes[offset + 4];
        final width = (bytes[offset + 5] << 8) | bytes[offset + 6];

        if (width <= 0 || height <= 0) return (0, 0);
        return (width, height);
      }

      offset += segmentLength;
    }
  }

  return (0, 0);
}

String appleScriptTextExpression(String text) {
  if (text.isEmpty) return '""';
  final parts = <String>[];
  final buffer = StringBuffer();
  void flush() {
    if (buffer.length == 0) return;
    final escaped = buffer
        .toString()
        .replaceAll('\\', '\\\\')
        .replaceAll('"', '\\"');
    parts.add('"$escaped"');
    buffer.clear();
  }

  final normalized = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  for (final rune in normalized.runes) {
    if (rune == 10) {
      flush();
      parts.add('return');
    } else if (rune == 9) {
      flush();
      parts.add('tab');
    } else {
      buffer.writeCharCode(rune);
    }
  }
  flush();
  return parts.join(' & ');
}

/// Stop the JPEG fallback only after this active WebRTC session has received
/// an explicit first-frame-rendered notification from the remote renderer.
/// PeerConnection/ICE connectivity and an attached MediaStream are not enough.
bool shouldStopDesktopPreview({
  required bool hasActiveWebRtcSession,
  required bool firstFrameRendered,
}) => hasActiveWebRtcSession && firstFrameRendered;
