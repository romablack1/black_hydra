import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  group('BLACK HYDRA Android WebRTC network permissions', () {
    test('main and platform template manifests include plugin requirements', () async {
      for (final path in <String>[
        'android/app/src/main/AndroidManifest.xml',
        'platform_templates/android/app/src/main/AndroidManifest.xml',
      ]) {
        final manifest = await File(path).readAsString();
        expect(
          manifest,
          contains('android.permission.ACCESS_NETWORK_STATE'),
          reason: '$path must grant the WebRTC network state permission.',
        );
        expect(
          manifest,
          contains('android.permission.CHANGE_NETWORK_STATE'),
          reason: '$path must grant the WebRTC network configuration permission.',
        );
      }
    });
  });
}
