import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show WebRTC;

import 'app_storage.dart';

/// Linux/Wayland RemoteDesktop v2 + libei client for BLACK HYDRA.
/// The portal session is independent from WSS and screen-capture lifetimes.
class KdeRemoteDesktopInput {
  KdeRemoteDesktopInput({bool? isSupportedOverride})
      : _isSupportedOverride = isSupportedOverride;

  final bool? _isSupportedOverride;

  static const _startMethod = 'blackHydraRemoteDesktopStart';
  static const _stopMethod = 'blackHydraRemoteDesktopStop';
  static const _activeMethod = 'blackHydraRemoteDesktopIsActive';
  static const _sendMethod = 'blackHydraRemoteDesktopSend';

  bool _active = false;
  bool _starting = false;
  bool _restoreTokenPersisted = false;
  int _generation = 0;
  Timer? _healthTimer;
  bool get active => _active;
  bool get isStarting => _starting;
  bool get restoreTokenPersisted => _restoreTokenPersisted;

  bool get isSupported => _isSupportedOverride ??
      (Platform.isLinux &&
          (Platform.environment['WAYLAND_DISPLAY']?.isNotEmpty ?? false));

  Future<bool> start(AppStorage? storage) async {
    if (!isSupported || storage == null || _active || _starting) return false;
    // Do not request persistent permission when the application cannot save
    // the one-use restore token. The user can unlock the existing PIN vault
    // before starting HOST; no token is written to plaintext storage.
    if (!storage.isUnlocked) return false;
    _starting = true;
    _restoreTokenPersisted = false;
    final generation = ++_generation;
    try {
      String? restoreToken;
      if (storage.isUnlocked) {
        restoreToken = await storage.readKdeRemoteDesktopRestoreToken();
      }
      if (generation != _generation) return false;
      final response = await WebRTC.invokeMethod<Map<dynamic, dynamic>, Map<String, Object?>>(
        _startMethod,
        <String, Object?>{'restoreToken': restoreToken ?? ''},
      );
      if (response == null) {
        await _stopNativeQuietly();
        return false;
      }

      // The portal invalidates the old token after a successful Start().
      // A later ConnectToEIS failure must not discard the rotated token.
      // Never replace a saved token with an empty/malformed value.
      final rotated = response['restoreToken'];
      if (storage.isUnlocked && rotated is String && _validToken(rotated)) {
        await storage.saveKdeRemoteDesktopRestoreToken(rotated);
        _restoreTokenPersisted = true;
      } else {
        _restoreTokenPersisted = false;
      }
      if (generation != _generation) {
        await _stopNativeQuietly();
        return false;
      }
      if (response['ok'] != true) return false;
      _active = true;
      _startHealthMonitoring();
      return true;
    } on MissingPluginException {
      await _stopNativeQuietly();
      return false;
    } on PlatformException {
      await _stopNativeQuietly();
      return false;
    } on Object {
      // If vault persistence or the channel fails after native startup, close
      // the session rather than leaving an untracked input path active.
      await _stopNativeQuietly();
      return false;
    } finally {
      // A concurrent stop does not clear _starting. This request owns that
      // flag until it completes, so a new start cannot race with a late
      // completion from the cancelled generation.
      _starting = false;
    }
  }

  void _startHealthMonitoring() {
    _healthTimer?.cancel();
    _healthTimer = Timer.periodic(const Duration(seconds: 2), (_) {
      unawaited(_refreshNativeState());
    });
  }

  Future<void> _refreshNativeState() async {
    if (!_active) return;
    try {
      final nativeActive = await WebRTC.invokeMethod<bool, dynamic>(_activeMethod) ?? false;
      if (!nativeActive) {
        _active = false;
        _healthTimer?.cancel();
        _healthTimer = null;
      }
    } on Object {
      _active = false;
      _healthTimer?.cancel();
      _healthTimer = null;
    }
  }

  bool _validToken(String token) => token.isNotEmpty &&
      token.length <= 8192 &&
      !token.contains(RegExp(r'[\x00-\x20\x7f]'));

  Future<void> _stopNativeQuietly() async {
    _healthTimer?.cancel();
    _healthTimer = null;
    try {
      await WebRTC.invokeMethod<bool, dynamic>(_stopMethod);
    } on Object {
      // Native plugin/session may already be stopped during teardown.
    } finally {
      _active = false;
    }
  }

  Future<void> stop() async {
    if (!_active && !_starting) {
      _healthTimer?.cancel();
      _healthTimer = null;
      return;
    }
    final startWasPending = _starting;
    _generation++;
    await _stopNativeQuietly();
    // Do not clear _starting here. The in-flight start() owns that flag and
    // clears it in its finally block after observing the generation change.
    if (!startWasPending) _starting = false;
  }

  Future<bool> _send(String type,
      {int x = 0,
      int y = 0,
      int code = 0,
      bool down = false,
      int touchId = 0,
      String text = ''}) async {
    if (!_active) return false;
    try {
      return await WebRTC.invokeMethod<bool, Map<String, Object?>>(_sendMethod, <String, Object?>{
            'type': type,
            'x': x,
            'y': y,
            'code': code,
            'down': down,
            'touchId': touchId,
            'text': text,
          }) ??
          false;
    } on Object {
      return false;
    }
  }

  Future<bool> moveRelative(int dx, int dy) =>
      _send('move', x: dx, y: dy);

  /// Normalized coordinates in the 0..1,000,000 range. EIS regions use
  /// compositor logical coordinates, not necessarily captured pixel sizes.
  Future<bool> moveAbsoluteNormalized(int x, int y) =>
      _send('absolute', x: x, y: y);

  /// Compatibility path for older clients that send desktop-wide pixels.
  Future<bool> moveAbsolute(int x, int y) =>
      _send('absolute-pixel', x: x, y: y);

  Future<bool> button(String button, bool down) {
    final code = switch (button) {
      'left' => 0,
      'right' => 1,
      'middle' => 2,
      _ => -1,
    };
    if (code < 0) return Future.value(false);
    return _send('button', code: code, down: down);
  }

  Future<bool> scroll(int deltaY) => _send('scroll', y: deltaY);

  Future<bool> key(int linuxKeyCode, bool down) =>
      _send('key', code: linuxKeyCode, down: down);

  Future<bool> text(String value) => _send('text', text: value);

  static int _nextTouchId = 1;

  Future<bool> gesture({
    required String action,
    required double x,
    required double y,
    double? endX,
    double? endY,
    required int durationMs,
  }) async {
    if (!_active || (action != 'tap' && action != 'swipe')) return false;
    final id = _nextTouchId++;
    int coord(double value) => (value.clamp(0.0, 1.0) * 1000000).round();
    if (!await _send('touch-down',
        x: coord(x), y: coord(y), touchId: id)) return false;
    if (action == 'tap') {
      await Future<void>.delayed(const Duration(milliseconds: 35));
    } else {
      if (endX == null || endY == null) {
        await _send('touch-up', touchId: id);
        return false;
      }
      const frames = 8;
      final interval = Duration(
        milliseconds: (durationMs ~/ frames).clamp(8, 80).toInt(),
      );
      for (var i = 1; i <= frames; i++) {
        await Future<void>.delayed(interval);
        final t = i / frames;
        final moved = await _send(
          'touch-move',
          x: coord(x + (endX - x) * t),
          y: coord(y + (endY - y) * t),
          touchId: id,
        );
        if (!moved) break;
      }
    }
    return _send('touch-up', touchId: id);
  }
}
