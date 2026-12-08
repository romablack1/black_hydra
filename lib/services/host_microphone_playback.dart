import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Host-side sink for PCM microphone frames received from an authenticated
/// Android client. Permission is controlled by [HydraHostServer] and defaults
/// to denied; this class only owns the local PipeWire playback process.
abstract interface class HydraRemoteMicrophoneSink {
  bool get isRunning;

  Future<void> start({required void Function(String message) onError});

  Future<bool> writeFrame(Uint8List frame);

  Future<void> stop();
}

/// Plays mono 48 kHz signed 16-bit PCM on the Linux HOST default output.
/// Frames are fixed at 20 ms (1,920 bytes). Both the pending write queue and
/// process lifetime are bounded so a slow audio device cannot grow memory use.
class HydraLinuxMicrophonePlayback implements HydraRemoteMicrophoneSink {
  static const int sampleRate = 48000;
  static const int channels = 1;
  static const int bytesPerSample = 2;
  static const int frameDurationMs = 20;
  static const int frameBytes =
      sampleRate * channels * bytesPerSample * frameDurationMs ~/ 1000;
  static const int maxQueuedFrames = 8;

  Process? _process;
  StreamSubscription<String>? _stderrSubscription;
  String _stderrTail = '';
  bool _running = false;
  bool _stopping = false;
  int _queuedFrames = 0;
  Future<void> _writeQueue = Future<void>.value();
  void Function(String message)? _onError;

  @override
  bool get isRunning => _running && _process != null;

  @override
  Future<void> start({required void Function(String message) onError}) async {
    if (!Platform.isLinux) {
      throw UnsupportedError(
        'Приём микрофона BLACK HYDRA пока поддерживается только на Linux HOST.',
      );
    }
    if (isRunning) return;
    if (_process != null) {
      throw StateError(
        'Предыдущий процесс воспроизведения микрофона ещё завершает работу.',
      );
    }

    final process = await Process.start('pw-play', <String>[
      '--raw',
      '--rate=$sampleRate',
      '--channels=$channels',
      '--format=s16',
      '--latency=40ms',
      '-',
    ], runInShell: false);

    _process = process;
    _onError = onError;
    _stderrTail = '';
    _queuedFrames = 0;
    _writeQueue = Future<void>.value();
    _stopping = false;
    _running = true;
    // pw-play has no useful stdout in this raw-stdin mode.
    unawaited(process.stdout.drain<void>());
    _stderrSubscription = utf8.decoder
        .bind(process.stderr)
        .listen(_appendStderr, onError: (Object _) {}, cancelOnError: false);
    unawaited(_watchProcess(process));

    final earlyExit = await Future.any<Object?>(<Future<Object?>>[
      process.exitCode.then<Object?>((code) => code),
      Future<Object?>.delayed(const Duration(milliseconds: 450), () => null),
    ]);
    if (earlyExit is int) {
      final detail = _stderrTail.trim();
      _process = null;
      _running = false;
      await _stderrSubscription?.cancel();
      _stderrSubscription = null;
      _onError = null;
      _stopping = false;
      throw StateError(
        'pw-play завершился при запуске (код $earlyExit). '
        '${detail.isEmpty ? 'Проверь PipeWire и устройство вывода.' : detail}',
      );
    }
  }

  void _appendStderr(String part) {
    _stderrTail += part;
    if (_stderrTail.length > 4000) {
      _stderrTail = _stderrTail.substring(_stderrTail.length - 4000);
    }
  }

  @override
  Future<bool> writeFrame(Uint8List frame) {
    if (!isRunning || frame.length != frameBytes) {
      return Future<bool>.value(false);
    }
    if (_queuedFrames >= maxQueuedFrames) {
      return Future<bool>.value(false);
    }

    final process = _process!;
    final payload = Uint8List.fromList(frame);
    final completer = Completer<bool>();
    _queuedFrames++;
    _writeQueue = _writeQueue
        .then((_) async {
          if (!_running || !identical(_process, process)) {
            if (!completer.isCompleted) completer.complete(false);
            return;
          }
          process.stdin.add(payload);
          await process.stdin.flush().timeout(
            const Duration(milliseconds: 250),
          );
          if (!completer.isCompleted) completer.complete(true);
        })
        .catchError((Object error) {
          if (!completer.isCompleted) completer.complete(false);
          _reportUnexpectedFailure(
            process,
            'Не удалось передать микрофонный PCM в PipeWire: $error',
          );
        })
        .whenComplete(() {
          if (_queuedFrames > 0) _queuedFrames--;
        });
    return completer.future;
  }

  Future<void> _watchProcess(Process process) async {
    final exitCode = await process.exitCode;
    if (!identical(_process, process)) return;
    final unexpected = _running && !_stopping;
    _process = null;
    _running = false;
    _queuedFrames = 0;
    final subscription = _stderrSubscription;
    _stderrSubscription = null;
    unawaited(subscription?.cancel());
    if (unexpected) {
      final detail = _stderrTail.trim();
      final callback = _onError;
      _onError = null;
      callback?.call(
        'pw-play остановился (код $exitCode). '
        '${detail.isEmpty ? '' : detail}',
      );
    }
  }

  void _reportUnexpectedFailure(Process process, String message) {
    if (!identical(_process, process) || _stopping || !_running) return;
    _running = false;
    final callback = _onError;
    _onError = null;
    callback?.call(message);
    try {
      process.kill(ProcessSignal.sigterm);
    } on Object {
      process.kill();
    }
  }

  @override
  Future<void> stop() async {
    final process = _process;
    _running = false;
    _stopping = true;
    if (process == null) {
      await _stderrSubscription?.cancel();
      _stderrSubscription = null;
      _onError = null;
      _queuedFrames = 0;
      _stopping = false;
      return;
    }

    try {
      await _writeQueue.timeout(const Duration(milliseconds: 350));
    } on Object {
      // Closing stdin below or terminating the child unblocks pending flushes.
    }
    try {
      await process.stdin.close().timeout(const Duration(milliseconds: 300));
    } on Object {
      // The process may already have exited or stopped reading.
    }
    try {
      await process.exitCode.timeout(const Duration(milliseconds: 450));
    } on TimeoutException {
      try {
        process.kill(ProcessSignal.sigterm);
      } on Object {
        process.kill();
      }
      try {
        await process.exitCode.timeout(const Duration(milliseconds: 350));
      } on Object {
        try {
          process.kill(ProcessSignal.sigkill);
        } on Object {
          process.kill();
        }
      }
    }

    await _stderrSubscription?.cancel();
    _stderrSubscription = null;
    if (identical(_process, process)) _process = null;
    _onError = null;
    _queuedFrames = 0;
    _stopping = false;
  }
}
