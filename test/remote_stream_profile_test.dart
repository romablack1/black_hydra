import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:black_hydra/models/remote_stream_profile.dart';
import 'package:black_hydra/services/remote_tools_storage.dart';

void main() {
  group('RemoteStreamProfile', () {
    test('provides bounded FPS and bitrate ceilings for each profile', () {
      expect(RemoteStreamProfile.economical.frameRate, 30);
      expect(RemoteStreamProfile.economical.maxBitrate, 3000000);

      expect(RemoteStreamProfile.balanced.frameRate, 45);
      expect(RemoteStreamProfile.balanced.maxBitrate, 5000000);

      expect(RemoteStreamProfile.smooth.frameRate, 60);
      expect(RemoteStreamProfile.smooth.maxBitrate, 8000000);

      expect(RemoteStreamProfile.automatic.frameRate, 60);
      expect(RemoteStreamProfile.automatic.adaptsToNetwork, isTrue);
    });

    test('keeps compatibility with the previous low_latency preset', () {
      expect(
        RemoteStreamProfile.fromWire('low_latency'),
        RemoteStreamProfile.smooth,
      );
      expect(
        RemoteStreamProfile.fromWire('unknown-preset'),
        RemoteStreamProfile.smooth,
      );
    });
  });

  group('FileRemoteToolsStorage stream preferences', () {
    late Directory directory;
    late FileRemoteToolsStorage storage;

    setUp(() async {
      directory = await Directory.systemTemp.createTemp(
        'black-hydra-stream-settings-',
      );
      storage = FileRemoteToolsStorage(
        supportDirectoryProvider: () async => directory,
      );
    });

    tearDown(() async {
      if (await directory.exists()) {
        await directory.delete(recursive: true);
      }
    });

    test('persists profile, auto-start and cursor synchronization choices', () async {
      const settings = <String, Object?>{
        'profile': 'economical',
        'autoStartLive': true,
        'embedCursorInVideo': true,
      };

      await storage.writeRemoteStreamSettings(settings);

      expect(await storage.readRemoteStreamSettings(), settings);
    });

    test('returns null when no stream preference file exists', () async {
      expect(await storage.readRemoteStreamSettings(), isNull);
    });
  });
}
