import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Linux PipeWire loopback capture for the BLACK HYDRA host.
///
/// The stream is intentionally PCM for this first transport increment:
/// 48 kHz, stereo, signed 16-bit little-endian, split into 20 ms frames.
/// No microphone capture is performed by this class.
class HydraLinuxSystemAudioCapture {
  static const int sampleRate = 48000;
  static const int channels = 2;
  static const int bytesPerSample = 2;
  static const int frameDurationMs = 20;
  static const int frameBytes =
      sampleRate * channels * bytesPerSample * frameDurationMs ~/ 1000;

  Process? _process;
  StreamSubscription<List<int>>? _stdoutSubscription;
  StreamSubscription<String>? _stderrSubscription;
  final List<int> _pendingBytes = <int>[];
  String _stderrTail = '';
  String? _monitorName;
  bool _running = false;
  bool _stopping = false;
  void Function(Uint8List frame)? _onFrame;
  void Function(String message)? _onError;

  bool get isRunning => _running && _process != null;
  String? get monitorName => _monitorName;

  Future<void> start({
    required void Function(Uint8List frame) onFrame,
    required void Function(String message) onError,
  }) async {
    if (!Platform.isLinux) {
      throw UnsupportedError(
        'Захват системного звука BLACK HYDRA пока поддерживается только на Linux HOST.',
      );
    }
    if (isRunning) return;
    if (_process != null) {
      throw StateError(
        'Предыдущий процесс захвата звука ещё завершает работу.',
      );
    }

    final sinkResult = await Process.run('pactl', <String>[
      'get-default-sink',
    ]).timeout(const Duration(seconds: 3));
    if (sinkResult.exitCode != 0) {
      throw StateError(
        'Не удалось получить устройство вывода PipeWire/PulseAudio: '
        '${sinkResult.stderr.toString().trim()}',
      );
    }
    final sink = sinkResult.stdout.toString().trim();
    if (sink.isEmpty || !RegExp(r'^[A-Za-z0-9_.:-]{1,256}$').hasMatch(sink)) {
      throw StateError('PipeWire вернул некорректное имя устройства вывода.');
    }

    final monitor = '$sink.monitor';
    final sourcesResult = await Process.run('pactl', <String>[
      'list',
      'short',
      'sources',
    ]).timeout(const Duration(seconds: 3));
    if (sourcesResult.exitCode != 0) {
      throw StateError(
        'Не удалось прочитать список аудиоисточников: '
        '${sourcesResult.stderr.toString().trim()}',
      );
    }
    final monitorAvailable = sourcesResult.stdout
        .toString()
        .split('\n')
        .where((line) => line.trim().isNotEmpty)
        .any((line) {
          final fields = line.trim().split(RegExp(r'\s+'));
          return fields.length > 1 && fields[1] == monitor;
        });
    if (!monitorAvailable) {
      throw StateError(
        'Не найден monitor текущего устройства вывода ($monitor). '
        'Проверь, что PipeWire и pipewire-pulse запущены.',
      );
    }

    final process = await Process.start('pw-record', <String>[
      '--target=$monitor',
      '--raw',
      '--rate=$sampleRate',
      '--channels=$channels',
      '--format=s16',
      '-',
    ], runInShell: false);

    _process = process;
    _monitorName = monitor;
    _onFrame = onFrame;
    _onError = onError;
    _stderrTail = '';
    _pendingBytes.clear();
    _stopping = false;
    _running = true;
    _stdoutSubscription = process.stdout.listen(
      _consume,
      onError: (Object error) =>
          _reportUnexpectedExit(process, 'Ошибка чтения PipeWire: $error'),
      cancelOnError: true,
    );
    _stderrSubscription = utf8.decoder
        .bind(process.stderr)
        .listen(_appendStderr, onError: (Object _) {}, cancelOnError: false);
    unawaited(_watchProcess(process));

    // Detect a missing pw-record executable, unavailable PipeWire graph, or an
    // invalid target before reporting that audio is ready to the client.
    final earlyExit = await Future.any<Object?>(<Future<Object?>>[
      process.exitCode.then<Object?>((code) => code),
      Future<Object?>.delayed(const Duration(milliseconds: 650), () => null),
    ]);
    if (earlyExit is int) {
      final detail = _stderrTail.trim();
      _process = null;
      _running = false;
      _monitorName = null;
      await _stdoutSubscription?.cancel();
      await _stderrSubscription?.cancel();
      _stdoutSubscription = null;
      _stderrSubscription = null;
      _onFrame = null;
      _onError = null;
      _stopping = false;
      throw StateError(
        'pw-record завершился при запуске (код $earlyExit). '
        '${detail.isEmpty ? 'Проверь PipeWire и выбранный monitor.' : detail}',
      );
    }
  }

  void _appendStderr(String part) {
    _stderrTail = (_stderrTail + part);
    if (_stderrTail.length > 4000) {
      _stderrTail = _stderrTail.substring(_stderrTail.length - 4000);
    }
  }

  void _consume(List<int> bytes) {
    if (!_running || bytes.isEmpty) return;
    _pendingBytes.addAll(bytes);
    while (_pendingBytes.length >= frameBytes) {
      final frame = Uint8List.fromList(_pendingBytes.sublist(0, frameBytes));
      _pendingBytes.removeRange(0, frameBytes);
      try {
        _onFrame?.call(frame);
      } on Object catch (error) {
        _onError?.call('Не удалось передать аудиокадр: $error');
      }
    }
  }

  Future<void> _watchProcess(Process process) async {
    final exitCode = await process.exitCode;
    if (!identical(_process, process) || _stopping) return;
    _process = null;
    _running = false;
    _monitorName = null;
    _pendingBytes.clear();
    final stdoutSubscription = _stdoutSubscription;
    final stderrSubscription = _stderrSubscription;
    _stdoutSubscription = null;
    _stderrSubscription = null;
    unawaited(stdoutSubscription?.cancel());
    unawaited(stderrSubscription?.cancel());
    final detail = _stderrTail.trim();
    final onError = _onError;
    _onError = null;
    _onFrame = null;
    onError?.call(
      'Захват PipeWire остановился (код $exitCode). '
      '${detail.isEmpty ? '' : detail}',
    );
  }

  void _reportUnexpectedExit(Process process, String message) {
    if (!identical(_process, process) || _stopping || !_running) return;
    _running = false;
    final onError = _onError;
    _onError = null;
    onError?.call(message);
    try {
      process.kill(ProcessSignal.sigterm);
    } on Object {
      process.kill();
    }
  }

  Future<void> stop() async {
    final process = _process;
    _running = false;
    _stopping = true;
    _monitorName = null;
    _pendingBytes.clear();
    if (process == null) {
      await _stdoutSubscription?.cancel();
      await _stderrSubscription?.cancel();
      _stdoutSubscription = null;
      _stderrSubscription = null;
      _onFrame = null;
      _onError = null;
      _stopping = false;
      return;
    }

    try {
      process.kill(ProcessSignal.sigterm);
    } on Object {
      process.kill();
    }
    try {
      await process.exitCode.timeout(const Duration(seconds: 1));
    } on TimeoutException {
      try {
        process.kill(ProcessSignal.sigkill);
      } on Object {
        process.kill();
      }
      await process.exitCode.timeout(
        const Duration(seconds: 1),
        onTimeout: () => -1,
      );
    }
    await _stdoutSubscription?.cancel();
    await _stderrSubscription?.cancel();
    _stdoutSubscription = null;
    _stderrSubscription = null;
    if (identical(_process, process)) _process = null;
    _onFrame = null;
    _onError = null;
    _stopping = false;
  }
}
