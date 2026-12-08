import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

Future<String> _readProjectFile(String path) => File(path).readAsString();

void main() {
  group('BLACK HYDRA low-latency transport contracts', () {
    test('production WebRTC signalling uses trickle ICE', () async {
      final source = await _readProjectFile(
        'lib/services/remote_webrtc_session.dart',
      );
      expect(source, contains('peer.onIceCandidate ='));
      expect(source, contains('peer.addCandidate(candidate)'));
      expect(source, contains('markLocalDescriptionSignaled'));
      expect(source, contains('_flushPendingRemoteCandidates(peer)'));

      final offerStart = source.indexOf('Future<String> _createOffer()');
      final offerEnd = source.indexOf(
        'Future<String> acceptOfferAndCreateAnswer(',
        offerStart,
      );
      expect(offerStart, greaterThanOrEqualTo(0));
      expect(offerEnd, greaterThan(offerStart));
      final productionOffer = source.substring(offerStart, offerEnd);
      expect(productionOffer, contains('if (onIceCandidate == null)'));
      expect(
        productionOffer,
        contains('_waitForIceGathering(peer)'),
        reason: 'Only the manual-SDP fallback may wait for complete ICE.',
      );
    });

    test(
      'early remote ICE candidates survive PeerConnection creation',
      () async {
        final source = await _readProjectFile(
          'lib/services/remote_webrtc_session.dart',
        );
        final peerStart = source.indexOf('Future<void> _ensurePeer(');
        final peerEnd = source.indexOf(
          'void _cancelIceGatheringWait()',
          peerStart,
        );
        expect(peerStart, greaterThanOrEqualTo(0));
        expect(peerEnd, greaterThan(peerStart));
        final peerCreation = source.substring(peerStart, peerEnd);
        expect(
          peerCreation,
          isNot(contains('_pendingRemoteCandidates.clear()')),
        );
        expect(source, contains('_pendingRemoteCandidates.clear();'));
      },
    );

    test('host defaults to bounded 720p60 low-latency profile', () async {
      final source = await _readProjectFile('lib/services/host_server.dart');
      expect(
        source,
        contains("message['preset']?.toString() ?? 'low_latency'"),
      );
      expect(source, contains('final frameRate = isBalanced ? 30 : 60;'));
      expect(source, contains('final width = isBalanced ? 1920 : 1280;'));
      expect(source, contains('final height = isBalanced ? 1080 : 720;'));
      expect(
        source,
        contains('final maxBitrate = isBalanced ? 10000000 : 8000000;'),
      );
      final capture = await _readProjectFile(
        'lib/services/remote_webrtc_session.dart',
      );
      expect(capture, contains('if (Platform.isLinux)'));
      expect(capture, contains("'frameRate': frameRate.toDouble()"));
      expect(capture, contains("'maxWidth': width"));
      expect(capture, contains("'maxHeight': height"));
      expect(source, contains('Timer.periodic(const Duration(seconds: 1)'));
    });

    test(
      'client connection flow rejects overlapping attempts before awaits',
      () async {
        final source = await _readProjectFile(
          'lib/screens/remote_tools_screen.dart',
        );
        expect(
          source,
          contains(
            'if (_connectAttemptActive || _connecting || _connected) return;',
          ),
        );
        expect(source, contains('_connectAttemptActive = true;'));
        expect(source, contains('_connectAttemptActive = false;'));
      },
    );

    test(
      'Linux runner is single-instance and carries portal app identity',
      () async {
        final runner = await _readProjectFile('linux/runner/my_application.cc');
        expect(runner, isNot(contains('G_APPLICATION_NON_UNIQUE')));
        expect(runner, contains('gtk_application_get_windows'));
        expect(runner, contains('gtk_window_present'));
        expect(runner, contains('gtk_window_set_title(window, "BLACK HYDRA")'));

        final cmake = await _readProjectFile('linux/CMakeLists.txt');
        expect(cmake, contains(r'runner/${APPLICATION_ID}.desktop'));
        expect(cmake, contains(r'runner/${APPLICATION_ID}.capture.desktop'));
        expect(cmake, contains('share/icons/hicolor/512x512/apps'));

        final installer = await _readProjectFile(
          'scripts/install-linux-user.sh',
        );
        expect(installer, contains('Запуск из меню KDE: BLACK HYDRA'));
      },
    );

    test(
      'file panel accepts OS drag-and-drop and streams staged content',
      () async {
        final source = await _readProjectFile(
          'lib/screens/remote_tools_screen.dart',
        );
        expect(source, contains('DropTarget('));
        expect(source, contains('onDragDone: (details)'));
        expect(source, contains('details.files.whereType<DropItemFile>()'));
        expect(source, contains('final sink = stagedFile.openWrite();'));
        expect(
          source,
          contains('await for (final chunk in item.openRead()) {'),
        );
        expect(source, contains('sink.add(chunk);'));
        expect(source, contains('await sink.flush();'));
        expect(source, contains('await sink.close();'));
        expect(source, contains('item.extraAppleBookmark'));
        expect(
          source,
          contains(
            'if (Platform.isIOS || !widget.enableNativeFileDrop) return panel',
          ),
        );
        expect(source, contains('this.enableNativeFileDrop = true'));
        expect(source, contains("'ПРИКРЕПИТЬ ФАЙЛ'"));
        expect(source, contains("tooltip: 'Отправить файл на HOST'"));
        expect(source, contains('HostPlatformBridge.pickUploadFile()'));
        expect(source, contains('FilePicker.platform.pickFiles('));
        expect(source, contains('if (Platform.isAndroid || Platform.isIOS)'));

        final pubspec = await _readProjectFile('pubspec.yaml');
        expect(pubspec, contains('file_picker: ^8.3.7'));
        expect(pubspec, contains('desktop_drop: ^0.8.4'));
      },
    );
  });
}
