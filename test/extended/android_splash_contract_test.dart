import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  group('BLACK HYDRA Android launch splash', () {
    test(
      'Android 12 day and night themes use the padded transparent logo',
      () async {
        for (final path in <String>[
          'android/app/src/main/res/values-v31/styles.xml',
          'android/app/src/main/res/values-night-v31/styles.xml',
        ]) {
          final xml = await File(path).readAsString();
          expect(xml, contains('@drawable/black_hydra_splash_icon'));
          expect(xml, isNot(contains('@drawable/black_hydra_splash"')));
          expect(xml, contains('@color/hydra_splash_background'));
        }
      },
    );

    test('legacy and Android 12 launch windows use the same safe-area artwork', () async {
      for (final path in <String>[
        'android/app/src/main/res/drawable/launch_background.xml',
        'android/app/src/main/res/drawable-v21/launch_background.xml',
      ]) {
        final xml = await File(path).readAsString();
        expect(xml, contains('@drawable/black_hydra_splash_icon'));
      }
      expect(
        await File(
          'android/app/src/main/res/drawable-nodpi/black_hydra_splash_icon.png',
        ).exists(),
        isTrue,
      );
    });
  });
}
