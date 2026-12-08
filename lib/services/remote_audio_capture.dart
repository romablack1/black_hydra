import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';

typedef HydraAudioFrameCallback = void Function(Uint8List frame);
typedef HydraAudioCaptureErrorCallback = void Function(String message);

/// Android microphone capture adapter for the optional CLIENT → Linux HOST
/// backchannel. Android's RECORD_AUDIO runtime permission is requested only
/// after the HOST has explicitly authorized this client.
class HydraAndroidMicrophoneCapture {
  HydraAndroidMicrophoneCapture({bool? isAndroid})
    : _isAndroid = isAndroid ?? Platform.isAndroid;

  static const MethodChannel _methodChannel = MethodChannel(
    'black_hydra/audio_capture',
  );
  static const EventChannel _eventChannel = EventChannel(
    'black_hydra/audio_capture_events',
  );

  static const int sampleRate = 48000;
  static const int channels = 1;
  static const int bytesPerSample = 2;
  static const int frameDurationMs = 20;
  static const int frameBytes =
      sampleRate * channels * bytesPerSample * frameDurationMs ~/ 1000;

  final bool _isAndroid;
  StreamSubscription<dynamic>? _subscription;
  bool _started = false;
  bool _starting = false;
  int _generation = 0;
  Future<void> _stopFuture = Future<void>.value();

  bool get isStarted => _started;
  bool get isStarting => _starting;

  Future<void> start({
    required HydraAudioFrameCallback onFrame,
    required HydraAudioCaptureErrorCallback onError,
  }) async {
    if (!_isAndroid) {
      throw UnsupportedError(
        'Захват микрофона CLIENT пока доступен только на Android.',
      );
    }
    if (_started || _starting) return;

    final generation = ++_generation;
    await _stopFuture;
    if (generation != _generation || _started || _starting) return;
    _starting = true;

    StreamSubscription<dynamic>? subscription;
    try {
      subscription = _eventChannel.receiveBroadcastStream().listen(
        (dynamic value) {
          if (generation != _generation) return;
          final bytes = switch (value) {
            Uint8List data => data,
            List<int> data => Uint8List.fromList(data),
            _ => null,
          };
          if (bytes == null || bytes.length != frameBytes) {
            onError('Android прислал микрофонный кадр неверного размера.');
            return;
          }
          onFrame(bytes);
        },
        onError: (Object error) {
          if (generation == _generation) {
            onError('Ошибка Android AudioRecord: $error');
          }
        },
        onDone: () {
          if (generation == _generation && _started) {
            _started = false;
            onError('Android завершил поток микрофона.');
          }
        },
        cancelOnError: false,
      );
      _subscription = subscription;

      await _methodChannel.invokeMethod<bool>('start');
      if (generation != _generation) {
        await subscription.cancel();
        if (identical(_subscription, subscription)) _subscription = null;
        return;
      }
      _started = true;
      _starting = false;
    } on Object {
      if (generation == _generation) {
        _started = false;
        _starting = false;
      }
      await subscription?.cancel();
      if (identical(_subscription, subscription)) _subscription = null;
      // A stop/disconnect may deliberately cancel the pending Android
      // permission dialog. Do not surface that expected cancellation as an error.
      if (generation != _generation) return;
      rethrow;
    }
  }

  Future<void> stop() async {
    ++_generation;
    final wasActiveOrStarting = _started || _starting;
    _started = false;
    _starting = false;
    final subscription = _subscription;
    _subscription = null;
    final previousStop = _stopFuture;

    late final Future<void> cleanup;
    cleanup = () async {
      await previousStop;
      if (wasActiveOrStarting) {
        try {
          await _methodChannel.invokeMethod<bool>('stop');
        } on Object {
          // Cleanup is best-effort: the engine or Android recorder may already be detached.
        }
      }
      await subscription?.cancel();
    }();
    _stopFuture = cleanup;
    try {
      await cleanup;
    } finally {
      if (identical(_stopFuture, cleanup)) {
        _stopFuture = Future<void>.value();
      }
    }
  }
}
