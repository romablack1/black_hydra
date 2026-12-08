import 'dart:async';
import 'dart:io';

import 'package:black_hydra/services/app_storage.dart';
import 'package:black_hydra/services/kde_remote_desktop_input.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show WebRTC;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('FlutterWebRTC.Method');

  late Directory directory;
  late AppStorage storage;

  setUp(() async {
    WebRTC.initialized = false;
    directory = await Directory.systemTemp.createTemp('black-hydra-eis-input-');
    storage = AppStorage(baseDirectory: directory);
    await storage.initialize();
    await storage.createPin('test-eis-vault-123');
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    storage.dispose();
    if (await directory.exists()) {
      await directory.delete(recursive: true);
    }
  });

  test('starts once, stores rotated restore token, and stops', () async {
    var starts = 0;
    var stops = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'initialize':
          return null;
        case 'blackHydraRemoteDesktopStart':
          starts++;
          return <String, Object?>{
            'ok': true,
            'persistent': true,
            'devices': 7,
            'restoreToken': 'rotated-restore-token-one',
            'error': '',
          };
        case 'blackHydraRemoteDesktopCapabilities':
          return 7; // Pointer + keyboard + touch; no absolute pointer.
        case 'blackHydraRemoteDesktopStop':
          stops++;
          return true;
        default:
          return null;
      }
    });

    final input = KdeRemoteDesktopInput(isSupportedOverride: true);
    expect(await input.start(storage), isTrue);
    expect(input.active, isTrue);
    expect(input.restoreTokenPersisted, isTrue);
    expect(input.capabilities, 7);
    expect(input.supportsTouch, isTrue);
    expect(input.supportsAbsolutePointer, isFalse);
    expect(input.supportsRelativePointer, isFalse);
    expect(await storage.readKdeRemoteDesktopRestoreToken(),
        'rotated-restore-token-one');
    expect(starts, 1);

    await input.stop();
    expect(input.active, isFalse);
    expect(stops, 1);
    // Stopping the portal session does not delete the persisted one-use token.
    expect(await storage.readKdeRemoteDesktopRestoreToken(),
        'rotated-restore-token-one');
  });

  test('reports relative pointer when EIS omits absolute pointer and touch', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'initialize':
          return null;
        case 'blackHydraRemoteDesktopStart':
          return <String, Object?>{
            'ok': true,
            'persistent': false,
            'devices': 3,
            'restoreToken': '',
            'error': '',
          };
        case 'blackHydraRemoteDesktopCapabilities':
          return 163; // Generic pointer + keyboard + relative pointer + button.
        case 'blackHydraRemoteDesktopStop':
          return true;
        default:
          return null;
      }
    });
    final input = KdeRemoteDesktopInput(isSupportedOverride: true);
    expect(await input.start(storage), isTrue);
    expect(input.supportsAbsolutePointer, isFalse);
    expect(input.supportsTouch, isFalse);
    expect(input.supportsRelativePointer, isTrue);
    expect(input.supportsButtons, isTrue);
    await input.stop();
  });

  test('prevents a second start while the first portal request is pending', () async {
    final response = Completer<Object?>();
    final started = Completer<void>();
    var starts = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'initialize':
          return null;
        case 'blackHydraRemoteDesktopStart':
          starts++;
          if (!started.isCompleted) started.complete();
          return response.future;
        case 'blackHydraRemoteDesktopStop':
          return true;
        default:
          return null;
      }
    });

    final input = KdeRemoteDesktopInput(isSupportedOverride: true);
    final first = input.start(storage);
    await started.future;
    expect(input.isStarting, isTrue);
    expect(await input.start(storage), isFalse);
    expect(starts, 1);

    response.complete(<String, Object?>{
      'ok': true,
      'persistent': true,
      'devices': 3,
      'restoreToken': 'rotated-restore-token-two',
      'error': '',
    });
    expect(await first, isTrue);
    expect(input.active, isTrue);
  });

  test('stop cancels pending start and stale completion cannot reactivate it', () async {
    final response = Completer<Object?>();
    final started = Completer<void>();
    var stopCalls = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'initialize':
          return null;
        case 'blackHydraRemoteDesktopStart':
          if (!started.isCompleted) started.complete();
          return response.future;
        case 'blackHydraRemoteDesktopStop':
          stopCalls++;
          return true;
        default:
          return null;
      }
    });

    final input = KdeRemoteDesktopInput(isSupportedOverride: true);
    final first = input.start(storage);
    await started.future;
    await input.stop();
    expect(input.isStarting, isTrue,
        reason: 'the pending start owns its guard until its response completes');
    expect(await input.start(storage), isFalse);

    response.complete(<String, Object?>{
      'ok': true,
      'persistent': true,
      'devices': 3,
      'restoreToken': 'rotated-restore-token-three',
      'error': '',
    });
    expect(await first, isFalse);
    expect(input.active, isFalse);
    expect(input.isStarting, isFalse);
    expect(stopCalls, greaterThanOrEqualTo(2));
  });
}
