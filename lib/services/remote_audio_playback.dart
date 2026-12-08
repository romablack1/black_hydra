import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';

/// Native Android PCM playback sink used by the BLACK HYDRA audio channel.
/// The host protocol currently sends 48 kHz, stereo, signed 16-bit PCM frames.
class HydraAndroidAudioPlayback {
  HydraAndroidAudioPlayback({bool? isAndroid})
    : _isAndroid = isAndroid ?? Platform.isAndroid;

  static const MethodChannel _channel = MethodChannel(
    'black_hydra/audio_playback',
  );
  static const int sampleRate = 48000;
  static const int channels = 2;

  final bool _isAndroid;
  Future<void> _writeQueue = Future<void>.value();
  bool _started = false;

  bool get isStarted => _started;

  Future<void> start({double volume = 0.8}) async {
    if (!_isAndroid) {
      throw UnsupportedError(
        'В этой версии собственное воспроизведение аудиопотока доступно на Android CLIENT.',
      );
    }
    if (!volume.isFinite || volume < 0 || volume > 1) {
      throw RangeError.range(volume, 0, 1, 'volume');
    }
    if (_started) return;
    await _channel.invokeMethod<bool>('start', <String, Object>{
      'sampleRate': sampleRate,
      'channels': channels,
      'volume': volume,
    });
    _started = true;
  }

  Future<void> write(Uint8List frame) {
    if (!_started) return Future<void>.value();
    if (frame.isEmpty || frame.length > 64 * 1024) {
      return Future<void>.error(
        const FormatException('Некорректный размер аудиокадра.'),
      );
    }
    final payload = Uint8List.fromList(frame);
    final next = _writeQueue.catchError((Object _) {}).then((_) async {
      if (!_started) return;
      await _channel.invokeMethod<bool>('write', <String, Object>{
        'bytes': payload,
      });
    });
    _writeQueue = next;
    return next;
  }

  Future<void> setVolume(double volume) async {
    if (!volume.isFinite || volume < 0 || volume > 1) {
      throw RangeError.range(volume, 0, 1, 'volume');
    }
    if (!_started) return;
    await _channel.invokeMethod<bool>('setVolume', <String, Object>{
      'volume': volume,
    });
  }

  Future<void> stop() async {
    if (!_started) return;
    _started = false;
    try {
      await _writeQueue;
    } on Object {
      // A late frame may fail while the native AudioTrack is shutting down.
    }
    try {
      await _channel.invokeMethod<bool>('stop');
    } on MissingPluginException {
      // The Flutter engine may already be detached during Activity teardown.
    } on PlatformException {
      // Native playback may already have stopped after an audio device error.
    }
  }
}
