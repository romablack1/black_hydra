import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show ValueNotifier, visibleForTesting;

import '../models/connection_profile.dart';

typedef ConnectionFileExists = Future<bool> Function(String path);
typedef ConnectionAbsoluteDirectory = String Function(String path);
typedef ConnectionProcessRunner = Future<ProcessResult> Function(
  String executable,
  List<String> arguments, {
  String? workingDirectory,
  required bool runInShell,
});
typedef ConnectionProcessStarter = Future<void> Function(
  String executable,
  List<String> arguments, {
  String? workingDirectory,
  required bool runInShell,
});
typedef ConnectionManagedProcessStarter = Future<Process> Function(
  String executable,
  List<String> arguments, {
  String? workingDirectory,
  required bool runInShell,
});

/// Operating-system and process boundary used by [ConnectionService].
///
/// The system factory preserves the production behavior. Tests can inject a
/// deterministic implementation so platform-specific branches are exercised
/// without launching real browsers, Docker, scrcpy, or Moonlight.
class ConnectionServiceRuntime {
  const ConnectionServiceRuntime({
    required this.isWindows,
    required this.isLinux,
    required this.isMacOS,
    required this.isAndroid,
    required this.environment,
    required this.pathSeparator,
    required this.fileExists,
    required this.absoluteDirectoryPath,
    required this.runProcess,
    required this.startProcess,
    this.startManagedProcess,
  });

  factory ConnectionServiceRuntime.system() {
    return ConnectionServiceRuntime(
      isWindows: Platform.isWindows,
      isLinux: Platform.isLinux,
      isMacOS: Platform.isMacOS,
      isAndroid: Platform.isAndroid,
      environment: Platform.environment,
      pathSeparator: Platform.pathSeparator,
      fileExists: (path) => File(path).exists(),
      absoluteDirectoryPath: (path) => Directory(path).absolute.path,
      runProcess:
          (executable, arguments, {workingDirectory, required runInShell}) {
            return Process.run(
              executable,
              arguments,
              workingDirectory: workingDirectory,
              runInShell: runInShell,
            );
          },
      startProcess:
          (
            executable,
            arguments, {
            workingDirectory,
            required runInShell,
          }) async {
            await Process.start(
              executable,
              arguments,
              workingDirectory: workingDirectory,
              runInShell: runInShell,
              mode: ProcessStartMode.detached,
            );
          },
      startManagedProcess:
          (executable, arguments, {workingDirectory, required runInShell}) =>
              Process.start(
                executable,
                arguments,
                workingDirectory: workingDirectory,
                runInShell: runInShell,
              ),
    );
  }

  final bool isWindows;
  final bool isLinux;
  final bool isMacOS;
  final bool isAndroid;
  final Map<String, String> environment;
  final String pathSeparator;
  final ConnectionFileExists fileExists;
  final ConnectionAbsoluteDirectory absoluteDirectoryPath;
  final ConnectionProcessRunner runProcess;
  final ConnectionProcessStarter startProcess;
  final ConnectionManagedProcessStarter? startManagedProcess;
}

class AdbDevice {
  const AdbDevice({
    required this.serial,
    required this.state,
    this.model,
    this.product,
    this.transportId,
  });

  final String serial;
  final String state;
  final String? model;
  final String? product;
  final String? transportId;

  bool get isReady => state == 'device';

  String get displayName {
    final label = model?.replaceAll('_', ' ').trim();
    if (label != null && label.isNotEmpty) return '$label · $serial';
    return serial;
  }
}

class PortCheckResult {
  const PortCheckResult({
    required this.open,
    required this.elapsed,
    this.error,
  });

  final bool open;
  final Duration elapsed;
  final String? error;
}

class ManagedProcessSnapshot {
  const ManagedProcessSnapshot({
    this.running = false,
    this.pid,
    this.action,
    this.stdoutLines = const <String>[],
    this.stderrLines = const <String>[],
    this.exitCode,
  });

  final bool running;
  final int? pid;
  final String? action;
  final List<String> stdoutLines;
  final List<String> stderrLines;
  final int? exitCode;

  String get recentOutput => <String>[
    ...stdoutLines.map((line) => line),
    ...stderrLines.map((line) => 'ERR: $line'),
  ].join('\n');
}

class SunshineHostDiagnostics {
  const SunshineHostDiagnostics({
    required this.platform,
    required this.installed,
    required this.running,
    required this.serviceState,
    required this.version,
    required this.encoderSummary,
    required this.configSummary,
  });

  final String platform;
  final bool installed;
  final bool running;
  final String serviceState;
  final String version;
  final String encoderSummary;
  final String configSummary;
}

class SunshineDiscoveredHost {
  const SunshineDiscoveredHost({
    required this.serviceName,
    required this.hostName,
    required this.address,
    required this.port,
  });

  final String serviceName;
  final String hostName;
  final String address;
  final int port;

  String get displayName => serviceName.isEmpty ? hostName : serviceName;
}

class ConnectionService {
  static ConnectionServiceRuntime _runtime = ConnectionServiceRuntime.system();
  static Process? _scrcpyProcess;
  static Process? _moonlightProcess;
  static final ValueNotifier<bool> scrcpyRunning = ValueNotifier<bool>(false);
  static final ValueNotifier<ManagedProcessSnapshot> scrcpySession =
      ValueNotifier<ManagedProcessSnapshot>(const ManagedProcessSnapshot());
  static final ValueNotifier<ManagedProcessSnapshot> moonlightSession =
      ValueNotifier<ManagedProcessSnapshot>(const ManagedProcessSnapshot());
  static ({
    int maxSize,
    int bitRateMbps,
    int fps,
    String? serial,
    String? ipAddress,
    bool forwardAudio,
  })?
  _lastScrcpySettings;

  static bool get isScrcpyRunning => scrcpyRunning.value;

  @visibleForTesting
  static void setRuntimeForTesting(ConnectionServiceRuntime? runtime) {
    _runtime = runtime ?? ConnectionServiceRuntime.system();
  }

  static Future<PortCheckResult> checkPort(
    ConnectionProfile profile, {
    Duration timeout = const Duration(seconds: 5),
  }) async {
    if (profile.port < 1 || profile.port > 65535) {
      return const PortCheckResult(
        open: false,
        elapsed: Duration.zero,
        error: 'Укажи корректный адрес сервера и TCP-порт от 1 до 65535.',
      );
    }

    try {
      final host = profile.host.trim();
      if (host.isEmpty) {
        return const PortCheckResult(
          open: false,
          elapsed: Duration.zero,
          error: 'Укажи корректный адрес сервера и TCP-порт от 1 до 65535.',
        );
      }
      return await checkTcpHostPort(host, profile.port, timeout: timeout);
    } on FormatException catch (error) {
      return PortCheckResult(
        open: false,
        elapsed: Duration.zero,
        error: error.message.toString(),
      );
    } on ArgumentError catch (error) {
      return PortCheckResult(
        open: false,
        elapsed: Duration.zero,
        error: error.message?.toString() ?? 'Некорректный адрес сервера.',
      );
    }
  }

  /// Checks only TCP reachability. It does not validate TLS, HTTP, credentials,
  /// application health, or network policy classification.
  static Future<PortCheckResult> checkTcpHostPort(
    String host,
    int port, {
    Duration timeout = const Duration(seconds: 5),
  }) async {
    final normalizedHost = host.trim();
    if (normalizedHost.isEmpty || port < 1 || port > 65535) {
      return const PortCheckResult(
        open: false,
        elapsed: Duration.zero,
        error: 'Укажи корректный адрес и TCP-порт от 1 до 65535.',
      );
    }
    final watch = Stopwatch()..start();
    Socket? socket;
    try {
      socket = await Socket.connect(normalizedHost, port, timeout: timeout);
      watch.stop();
      return PortCheckResult(open: true, elapsed: watch.elapsed);
    } on Object catch (error) {
      watch.stop();
      return PortCheckResult(
        open: false,
        elapsed: watch.elapsed,
        error: error.toString(),
      );
    } finally {
      socket?.destroy();
    }
  }

  static void _appendManagedLog(
    ValueNotifier<ManagedProcessSnapshot> notifier,
    String line, {
    required bool isStderr,
  }) {
    final current = notifier.value;
    final target = isStderr
        ? <String>[...current.stderrLines, line]
        : <String>[...current.stdoutLines, line];
    if (target.length > 100) {
      target.removeRange(0, target.length - 100);
    }
    notifier.value = ManagedProcessSnapshot(
      running: current.running,
      pid: current.pid,
      action: current.action,
      stdoutLines: isStderr
          ? current.stdoutLines
          : List<String>.unmodifiable(target),
      stderrLines: isStderr
          ? List<String>.unmodifiable(target)
          : current.stderrLines,
      exitCode: current.exitCode,
    );
  }

  static void _watchManagedProcess(
    Process process,
    ValueNotifier<ManagedProcessSnapshot> notifier, {
    required String action,
    required void Function(int exitCode) onExit,
  }) {
    notifier.value = ManagedProcessSnapshot(
      running: true,
      pid: process.pid,
      action: action,
    );
    process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) => _appendManagedLog(notifier, line, isStderr: false));
    process.stderr
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) => _appendManagedLog(notifier, line, isStderr: true));
    unawaited(
      process.exitCode.then(
        onExit,
        onError: (Object error) {
          _appendManagedLog(
            notifier,
            'Process exit status unavailable: $error',
            isStderr: true,
          );
          onExit(-1);
        },
      ),
    );
  }

  static Future<ProcessResult?> _tryRun(
    String executable,
    List<String> arguments, {
    Duration timeout = const Duration(seconds: 5),
  }) async {
    try {
      return await _runtime
          .runProcess(executable, arguments, runInShell: false)
          .timeout(timeout);
    } on Object {
      return null;
    }
  }

  static Future<String> _readSunshineConfigSummary() async {
    final home =
        _runtime.environment['HOME'] ?? _runtime.environment['USERPROFILE'];
    final candidates = <String>[
      if (_runtime.isLinux && _runtime.environment['XDG_CONFIG_HOME'] != null)
        '${_runtime.environment['XDG_CONFIG_HOME']}${_runtime.pathSeparator}sunshine${_runtime.pathSeparator}sunshine.conf',
      if (home != null)
        '$home${_runtime.pathSeparator}.config${_runtime.pathSeparator}sunshine${_runtime.pathSeparator}sunshine.conf',
      if (_runtime.isWindows && _runtime.environment['APPDATA'] != null)
        '${_runtime.environment['APPDATA']}${_runtime.pathSeparator}Sunshine${_runtime.pathSeparator}sunshine.conf',
    ];
    const safeKeys = <String>{
      'capture',
      'encoder',
      'min_log_level',
      'origin_web_ui_allowed',
      'address_family',
      'port',
      'hevc_mode',
      'av1_mode',
      'channels',
    };
    for (final path in candidates) {
      try {
        final file = File(path);
        if (!await file.exists()) continue;
        final lines = await file.readAsLines();
        final safe = <String>[];
        for (final line in lines) {
          final trimmed = line.trim();
          if (trimmed.isEmpty ||
              trimmed.startsWith('#') ||
              !trimmed.contains('='))
            continue;
          final index = trimmed.indexOf('=');
          final key = trimmed.substring(0, index).trim();
          if (safeKeys.contains(key))
            safe.add('$key=${trimmed.substring(index + 1).trim()}');
        }
        return safe.isEmpty
            ? 'Конфигурация найдена, но безопасные параметры из allowlist не обнаружены.'
            : 'Файл: $path\n${safe.join('\n')}';
      } on Object catch (error) {
        return 'Не удалось прочитать локальный конфиг: $error';
      }
    }
    return 'sunshine.conf не найден в стандартных пользовательских каталогах.';
  }

  static Future<SunshineHostDiagnostics> inspectSunshineHost() async {
    if (!_runtime.isWindows && !_runtime.isLinux && !_runtime.isMacOS) {
      throw UnsupportedError(
        'Диагностика локального Sunshine доступна на Windows, Linux и macOS.',
      );
    }

    final platform = _runtime.isLinux
        ? 'Linux'
        : (_runtime.isWindows ? 'Windows' : 'macOS');
    String executable = '';
    if (_runtime.isWindows) {
      final where = await _tryRun('where.exe', const <String>['sunshine.exe']);
      if (where != null && where.exitCode == 0) {
        executable = where.stdout
            .toString()
            .split(RegExp(r'\r?\n'))
            .first
            .trim();
      }
      if (executable.isEmpty) {
        final roots = <String>[
          if (_runtime.environment['ProgramFiles'] != null)
            _runtime.environment['ProgramFiles']!,
          if (_runtime.environment['ProgramFiles(x86)'] != null)
            _runtime.environment['ProgramFiles(x86)']!,
        ];
        for (final directory in roots) {
          final candidate = '$directory\\Sunshine\\sunshine.exe';
          if (await _runtime.fileExists(candidate)) {
            executable = candidate;
            break;
          }
        }
      }
    } else {
      final which = await _tryRun('which', const <String>['sunshine']);
      if (which != null && which.exitCode == 0) {
        executable = which.stdout
            .toString()
            .trim()
            .split(RegExp(r'\r?\n'))
            .first;
      }
      if (executable.isEmpty && _runtime.isMacOS) {
        const candidate = '/Applications/Sunshine.app/Contents/MacOS/sunshine';
        if (await _runtime.fileExists(candidate)) executable = candidate;
      }
    }

    String version = executable.isEmpty
        ? 'Не найден исполняемый файл sunshine.'
        : 'Версия не определена.';
    if (executable.isNotEmpty) {
      final result = await _tryRun(executable, const <String>['--version']);
      if (result != null && result.exitCode == 0) {
        final output = '${result.stdout}\n${result.stderr}'.trim();
        if (output.isNotEmpty)
          version = output.split(RegExp(r'\r?\n')).take(3).join(' · ');
      }
    }

    String serviceState = 'Состояние службы не определено.';
    bool running = false;
    if (_runtime.isLinux) {
      final userService = await _tryRun('systemctl', const <String>[
        '--user',
        'is-active',
        'sunshine',
      ]);
      final kmsService = await _tryRun('systemctl', const <String>[
        '--user',
        'is-active',
        'sunshine-kms',
      ]);
      final systemService = await _tryRun('systemctl', const <String>[
        'is-active',
        'sunshine',
      ]);
      final states = <String>[
        if (userService != null &&
            userService.stdout.toString().trim() == 'active')
          'user: sunshine active',
        if (kmsService != null &&
            kmsService.stdout.toString().trim() == 'active')
          'user: sunshine-kms active',
        if (systemService != null &&
            systemService.stdout.toString().trim() == 'active')
          'system: sunshine active',
      ];
      final process = await _tryRun('pgrep', const <String>['-x', 'sunshine']);
      running =
          states.isNotEmpty ||
          (process != null &&
              process.exitCode == 0 &&
              process.stdout.toString().trim().isNotEmpty);
      serviceState = states.isNotEmpty
          ? states.join('; ')
          : (running
                ? 'Процесс обнаружен; systemd unit не подтверждён.'
                : 'Служба/процесс не активны.');
    } else if (_runtime.isWindows) {
      final process = await _tryRun('tasklist.exe', const <String>[
        '/FI',
        'IMAGENAME eq sunshine.exe',
        '/FO',
        'CSV',
        '/NH',
      ]);
      final output = process?.stdout.toString() ?? '';
      running =
          process != null &&
          process.exitCode == 0 &&
          output.toLowerCase().contains('sunshine.exe');
      serviceState = running
          ? 'Процесс sunshine.exe обнаружен.'
          : 'Процесс sunshine.exe не найден.';
    } else {
      final process = await _tryRun('pgrep', const <String>['-fl', 'sunshine']);
      running =
          process != null &&
          process.exitCode == 0 &&
          process.stdout.toString().trim().isNotEmpty;
      serviceState = running
          ? 'Процесс Sunshine обнаружен.'
          : 'Процесс Sunshine не найден.';
    }

    String encoderSummary;
    if (_runtime.isLinux) {
      final vainfo = await _tryRun(
        'vainfo',
        const <String>[],
        timeout: const Duration(seconds: 8),
      );
      if (vainfo == null) {
        encoderSummary = 'vainfo не найден или не запустился; аппаратный encoder не проверен.';
      } else {
        final output = '${vainfo.stdout}\n${vainfo.stderr}';
        final encLines = output
            .split(RegExp(r'\r?\n'))
            .where(
              (line) =>
                  line.contains('VAEntrypointEncSlice') ||
                  line.contains('VAEntrypointEncSliceLP'),
            )
            .map((line) => line.trim())
            .where((line) => line.isNotEmpty)
            .toSet()
            .toList();
        final h264 = encLines.any((line) => line.contains('H264'));
        final hevc = encLines.any((line) => line.contains('HEVC'));
        final av1 = encLines.any((line) => line.contains('AV1'));
        if (encLines.isEmpty) {
          encoderSummary = vainfo.exitCode == 0
              ? 'VA-API найден, но encode entrypoint в выводе не обнаружен.'
              : 'VA-API encoder не подтверждён: ${output.trim().split(RegExp(r'\r?\n')).take(2).join(' ')}';
        } else {
          encoderSummary =
              'VA-API encode: ${<String>[if (h264) 'H.264', if (hevc) 'HEVC', if (av1) 'AV1'].join(', ')}. Это capability драйвера, а не подтверждение выбранного encoder Sunshine.';
        }
      }
    } else {
      encoderSummary = 'Автопроверка encoder этой ОС пока не реализована; проверь вкладку Troubleshooting/Configuration Sunshine.';
    }

    return SunshineHostDiagnostics(
      platform: platform,
      installed: executable.isNotEmpty || running,
      running: running,
      serviceState: serviceState,
      version: version,
      encoderSummary: encoderSummary,
      configSummary: await _readSunshineConfigSummary(),
    );
  }

  /// Discovers GameStream/Sunshine hosts announced via mDNS DNS-SD.
  /// Linux uses the system Avahi client; discovery is bounded by GNU timeout.
  /// This is local-link discovery only and does not scan arbitrary ports.
  static Future<List<SunshineDiscoveredHost>> discoverSunshineHosts() async {
    if (!_runtime.isLinux) {
      throw UnsupportedError(
        'Автоматическое mDNS-обнаружение пока подключено через Avahi на Linux. '
        'На Android/Windows/macOS используй обнаружение Moonlight или введи адрес вручную.',
      );
    }

    const browseArguments = <String>[
      '12s',
      'avahi-browse',
      '-rtp',
      '_nvstream._tcp',
    ];
    ProcessResult result;
    try {
      result = await _runtime
          .runProcess('timeout', browseArguments, runInShell: false)
          .timeout(const Duration(seconds: 14));
    } on Object catch (error) {
      throw StateError(
        'Не удалось запустить локальное mDNS-обнаружение через Avahi. '
        'CachyOS/Arch: `sudo pacman -S avahi` и `sudo systemctl enable --now avahi-daemon.service`. '
        'Причина: $error',
      );
    }

    final hosts = <String, SunshineDiscoveredHost>{};
    for (final rawLine in result.stdout.toString().split(RegExp(r'\r?\n'))) {
      final fields = rawLine.split(';');
      if (fields.length < 9 ||
          fields[0].trim() != '=' ||
          fields[2].trim() != 'IPv4') {
        continue;
      }
      final serviceName = fields[3].trim();
      final hostName = fields[6].trim().replaceAll(RegExp(r'\.$'), '');
      final address = fields[7].trim();
      final port = int.tryParse(fields[8].trim());
      if (address.isEmpty || port == null || port < 1 || port > 65535) continue;
      final discovered = SunshineDiscoveredHost(
        serviceName: serviceName,
        hostName: hostName,
        address: address,
        port: port,
      );
      hosts['$address:$port'] = discovered;
    }

    if (hosts.isEmpty && result.exitCode != 0 && result.exitCode != 124) {
      final output = '${result.stdout}\n${result.stderr}'.trim();
      const setupHint =
          'CachyOS/Arch: установи пакет avahi (`sudo pacman -S avahi`) и проверь `avahi-daemon.service`.';
      throw ProcessException(
        'timeout',
        browseArguments,
        '${output.isEmpty ? 'Avahi discovery failed.' : output}\n$setupHint',
        result.exitCode,
      );
    }
    return List<SunshineDiscoveredHost>.unmodifiable(hosts.values);
  }

  static String get _adbExecutable => _runtime.isWindows ? 'adb.exe' : 'adb';

  static Future<List<AdbDevice>> listAdbDevices() async {
    if (!_runtime.isWindows && !_runtime.isLinux && !_runtime.isMacOS) {
      throw UnsupportedError(
        'ADB-устройства можно обнаруживать на Windows, Linux и macOS.',
      );
    }
    final result = await _runtime
        .runProcess(_adbExecutable, const <String>[
          'devices',
          '-l',
        ], runInShell: false)
        .timeout(const Duration(seconds: 8));
    if (result.exitCode != 0) {
      final details = result.stderr.toString().trim();
      throw ProcessException(
        _adbExecutable,
        const <String>['devices', '-l'],
        details.isEmpty
            ? 'ADB завершился с кодом ${result.exitCode}.'
            : details,
        result.exitCode,
      );
    }

    final devices = <AdbDevice>[];
    final output = result.stdout.toString();
    for (final rawLine in output.split(RegExp(r'\r?\n'))) {
      final line = rawLine.trim();
      if (line.isEmpty ||
          line.startsWith('List of devices attached') ||
          line.startsWith('* daemon')) {
        continue;
      }
      final fields = line.split(RegExp(r'\s+'));
      if (fields.length < 2) continue;
      final serial = fields.first.trim();
      final state = fields[1].trim();
      if (serial.isEmpty || state.isEmpty || serial.startsWith('*')) continue;
      String? readField(String name) {
        for (final field in fields.skip(2)) {
          if (field.startsWith('$name:'))
            return field.substring(name.length + 1);
        }
        return null;
      }

      devices.add(
        AdbDevice(
          serial: serial,
          state: state,
          model: readField('model'),
          product: readField('product'),
          transportId: readField('transport_id'),
        ),
      );
    }
    return devices;
  }

  static String _normalizeAdbEndpoint(String value) {
    final endpoint = value.trim();
    if (endpoint.isEmpty || endpoint.contains(RegExp(r'\s'))) {
      throw const FormatException('Укажи адрес ADB в формате host:port.');
    }
    final ipv6 = RegExp(r'^\[([0-9a-fA-F:]+)\]:(\d{1,5})$')
        .firstMatch(endpoint);
    final hostPort = RegExp(r'^([A-Za-z0-9.-]+):(\d{1,5})$')
        .firstMatch(endpoint);
    final match = ipv6 ?? hostPort;
    if (match == null) {
      throw const FormatException(
        'Адрес ADB должен иметь вид 192.168.1.25:5555 или [IPv6]:port.',
      );
    }
    final port = int.tryParse(match.group(2) ?? '');
    if (port == null || port < 1 || port > 65535) {
      throw const FormatException('Порт ADB должен быть от 1 до 65535.');
    }
    return endpoint;
  }

  static Future<String> connectAdbDevice(String endpoint) async {
    if (!_runtime.isWindows && !_runtime.isLinux && !_runtime.isMacOS) {
      throw UnsupportedError(
        'ADB по Wi-Fi настраивается на принимающем компьютере.',
      );
    }
    final normalized = _normalizeAdbEndpoint(endpoint);
    final result = await _runtime
        .runProcess(_adbExecutable, <String>[
          'connect',
          normalized,
        ], runInShell: false)
        .timeout(const Duration(seconds: 10));
    final output = '${result.stdout}\n${result.stderr}'.trim();
    final normalizedOutput = output.toLowerCase();
    if (result.exitCode != 0 ||
        normalizedOutput.contains('unable to connect') ||
        normalizedOutput.contains('failed to connect') ||
        normalizedOutput.contains('connection refused')) {
      throw StateError(
        output.isEmpty ? 'ADB не смог подключиться к $normalized.' : output,
      );
    }
    return output.isEmpty ? 'ADB подключён к $normalized.' : output;
  }

  static Future<String> pairAdbDevice(
    String endpoint,
    String pairingCode,
  ) async {
    if (!_runtime.isWindows && !_runtime.isLinux && !_runtime.isMacOS) {
      throw UnsupportedError(
        'ADB pairing выполняется на принимающем компьютере.',
      );
    }
    final normalized = _normalizeAdbEndpoint(endpoint);
    final code = pairingCode.trim();
    if (!RegExp(r'^\d{6}$').hasMatch(code)) {
      throw const FormatException(
        'Код Wireless Debugging должен содержать 6 цифр.',
      );
    }
    final result = await _runtime
        .runProcess(_adbExecutable, <String>[
          'pair',
          normalized,
          code,
        ], runInShell: false)
        .timeout(const Duration(seconds: 20));
    final output = '${result.stdout}\n${result.stderr}'.trim();
    if (result.exitCode != 0 || output.toLowerCase().contains('failed')) {
      throw StateError(
        output.isEmpty
            ? 'ADB не смог выполнить pairing с $normalized.'
            : output,
      );
    }
    return output.isEmpty ? 'ADB pairing выполнен.' : output;
  }

  static Future<String> openInSystemBrowser(Uri uri) async {
    if (_runtime.isWindows) {
      final candidates = <String>[];
      final local = _runtime.environment['LOCALAPPDATA'];
      final programFiles = _runtime.environment['ProgramFiles'];
      final programFilesX86 = _runtime.environment['ProgramFiles(x86)'];

      if (local != null) {
        candidates.add('$local\\Microsoft\\Edge\\Application\\msedge.exe');
        candidates.add('$local\\Google\\Chrome\\Application\\chrome.exe');
      }
      if (programFiles != null) {
        candidates.add(
          '$programFiles\\Microsoft\\Edge\\Application\\msedge.exe',
        );
        candidates.add(
          '$programFiles\\Google\\Chrome\\Application\\chrome.exe',
        );
      }
      if (programFilesX86 != null) {
        candidates.add(
          '$programFilesX86\\Microsoft\\Edge\\Application\\msedge.exe',
        );
        candidates.add(
          '$programFilesX86\\Google\\Chrome\\Application\\chrome.exe',
        );
      }

      for (final candidate in candidates) {
        if (await _runtime.fileExists(candidate)) {
          await _runtime.startProcess(candidate, [
            '--app=${uri.toString()}',
          ], runInShell: false);
          return 'Открыто в ${candidate.toLowerCase().contains('edge') ? 'Microsoft Edge' : 'Google Chrome'}.';
        }
      }

      await _runtime.startProcess('explorer.exe', [
        uri.toString(),
      ], runInShell: false);
      return 'Открыто в браузере Windows по умолчанию.';
    }

    if (_runtime.isMacOS) {
      await _runtime.startProcess('/usr/bin/open', [
        uri.toString(),
      ], runInShell: false);
      return 'Открыто в браузере macOS по умолчанию.';
    }

    if (_runtime.isLinux) {
      const browsers = <String>[
        'microsoft-edge',
        'microsoft-edge-stable',
        'google-chrome',
        'chromium',
        'chromium-browser',
      ];

      for (final binary in browsers) {
        try {
          final result = await _runtime.runProcess('which', [
            binary,
          ], runInShell: false);
          if (result.exitCode == 0) {
            await _runtime.startProcess(binary, [
              '--app=${uri.toString()}',
            ], runInShell: false);
            return 'Открыто в $binary.';
          }
        } on Object {
          // Try the next browser.
        }
      }

      await _runtime.startProcess('xdg-open', [
        uri.toString(),
      ], runInShell: false);
      return 'Открыто в браузере Linux по умолчанию.';
    }

    throw UnsupportedError(
      'Автоматический запуск браузера поддержан на Windows, macOS и Linux; '
      'на Android используется встроенный WebView.',
    );
  }

  static Future<ProcessResult> runDockerCompose(
    String directory, {
    required bool start,
  }) async {
    if (!_runtime.isWindows && !_runtime.isLinux && !_runtime.isMacOS) {
      throw UnsupportedError(
        'Docker Compose доступен на desktop-хостах Windows, Linux и macOS.',
      );
    }

    final folder = _runtime.absoluteDirectoryPath(
      directory.trim().isEmpty ? '.' : directory,
    );
    final composePath = _joinPath(folder, 'docker-compose.yml');
    if (!await _runtime.fileExists(composePath)) {
      throw FileSystemException('Не найден docker-compose.yml', composePath);
    }

    final envFile = _joinPath(folder, '.env');
    final installScript = _joinPath(_joinPath(folder, 'scripts'), 'install.sh');

    if (start && !await _runtime.fileExists(envFile)) {
      if (_runtime.isLinux && await _runtime.fileExists(installScript)) {
        return _runtime.runProcess(
          'bash',
          [installScript],
          workingDirectory: folder,
          runInShell: false,
        );
      }

      throw StateError(
        'Первичная инициализация сервера ещё не выполнена: отсутствует .env. '
        'На CachyOS/Linux запусти scripts/install.sh из серверного комплекта. '
        'На macOS установи и запусти Docker Desktop, затем создай .env по документации серверного комплекта. '
        'На Windows сначала инициализируй стек в поддерживаемой Linux/WSL-среде.',
      );
    }

    final args = [
      'compose',
      '-f',
      composePath,
      if (start) 'up' else 'down',
      if (start) '-d',
    ];

    final dockerExecutable = _runtime.isMacOS
        ? await _firstExistingExecutable(const <String>[
            '/Applications/Docker.app/Contents/Resources/bin/docker',
            '/opt/homebrew/bin/docker',
            '/usr/local/bin/docker',
          ], fallback: 'docker')
        : (_runtime.isWindows ? 'docker.exe' : 'docker');

    return _runtime.runProcess(
      dockerExecutable,
      args,
      workingDirectory: folder,
      runInShell: false,
    );
  }

  static Future<String> runScrcpy({
    required int maxSize,
    required int bitRateMbps,
    required int fps,
    String? ipAddress,
  }) async {
    if (!_runtime.isWindows && !_runtime.isLinux && !_runtime.isMacOS) {
      throw UnsupportedError(
        'scrcpy запускается на принимающем компьютере Windows/Linux/macOS.',
      );
    }

    final args = <String>[
      '--max-size=$maxSize',
      '--video-bit-rate=${bitRateMbps}M',
      '--max-fps=$fps',
      if (ipAddress != null && ipAddress.trim().isNotEmpty)
        '--tcpip=${ipAddress.trim()}',
    ];

    final executable = _runtime.isWindows
        ? 'scrcpy.exe'
        : (_runtime.isMacOS
              ? await _firstExistingExecutable(const <String>[
                  '/opt/homebrew/bin/scrcpy',
                  '/usr/local/bin/scrcpy',
                ], fallback: 'scrcpy')
              : 'scrcpy');

    await _runtime.startProcess(executable, args, runInShell: false);

    return 'scrcpy запущен. Окно зеркалирования работает отдельно; закрой его, чтобы завершить сеанс.';
  }

  static Future<String> startScrcpySession({
    required int maxSize,
    required int bitRateMbps,
    required int fps,
    String? serial,
    String? ipAddress,
    bool forwardAudio = true,
  }) async {
    if (!_runtime.isWindows && !_runtime.isLinux && !_runtime.isMacOS) {
      throw UnsupportedError(
        'scrcpy запускается на принимающем компьютере Windows/Linux/macOS.',
      );
    }
    if (maxSize < 320 ||
        maxSize > 4096 ||
        bitRateMbps < 1 ||
        bitRateMbps > 100 ||
        fps < 1 ||
        fps > 120) {
      throw RangeError('Параметры scrcpy вне допустимого диапазона.');
    }
    if (_scrcpyProcess != null) {
      throw StateError(
        'Сеанс scrcpy уже запущен. Сначала останови текущую трансляцию.',
      );
    }
    final selectedSerial = serial?.trim();
    final address = ipAddress?.trim();
    final args = <String>[
      '--max-size=$maxSize',
      '--video-bit-rate=${bitRateMbps}M',
      '--max-fps=$fps',
      if (!forwardAudio) '--no-audio',
      if (selectedSerial != null && selectedSerial.isNotEmpty)
        '--serial=$selectedSerial',
      if ((selectedSerial == null || selectedSerial.isEmpty) &&
          address != null &&
          address.isNotEmpty)
        '--tcpip=$address',
    ];
    _lastScrcpySettings = (
      maxSize: maxSize,
      bitRateMbps: bitRateMbps,
      fps: fps,
      serial: selectedSerial,
      ipAddress: address,
      forwardAudio: forwardAudio,
    );
    final executable = _runtime.isWindows
        ? 'scrcpy.exe'
        : (_runtime.isMacOS
              ? await _firstExistingExecutable(const <String>[
                  '/opt/homebrew/bin/scrcpy',
                  '/usr/local/bin/scrcpy',
                ], fallback: 'scrcpy')
              : 'scrcpy');

    final managedStarter = _runtime.startManagedProcess;
    if (managedStarter == null) {
      await _runtime.startProcess(executable, args, runInShell: false);
      scrcpySession.value = const ManagedProcessSnapshot(
        running: true,
        action: 'scrcpy (detached test runtime)',
      );
      return 'scrcpy запущен отсоединённым процессом; в этом runtime доступен только факт запуска.';
    }

    final process = await managedStarter(executable, args, runInShell: false);
    _scrcpyProcess = process;
    scrcpyRunning.value = true;
    _watchManagedProcess(
      process,
      scrcpySession,
      action: 'scrcpy',
      onExit: (exitCode) {
        if (identical(_scrcpyProcess, process)) {
          _scrcpyProcess = null;
          scrcpyRunning.value = false;
        }
        final current = scrcpySession.value;
        if (current.pid == process.pid) {
          scrcpySession.value = ManagedProcessSnapshot(
            running: false,
            pid: process.pid,
            action: 'scrcpy',
            stdoutLines: current.stdoutLines,
            stderrLines: current.stderrLines,
            exitCode: exitCode,
          );
        }
      },
    );
    return 'scrcpy запущен${selectedSerial == null || selectedSerial.isEmpty ? '' : ' для $selectedSerial'}. Логи, exit code и управление доступны в BLACK HYDRA.';
  }

  static Future<String> restartScrcpySession() async {
    final settings = _lastScrcpySettings;
    if (settings == null) {
      throw StateError('Нет сохранённых параметров scrcpy для перезапуска.');
    }
    if (_scrcpyProcess != null) await stopScrcpySession();
    return startScrcpySession(
      maxSize: settings.maxSize,
      bitRateMbps: settings.bitRateMbps,
      fps: settings.fps,
      serial: settings.serial,
      ipAddress: settings.ipAddress,
      forwardAudio: settings.forwardAudio,
    );
  }

  static Future<String> stopScrcpySession() async {
    final process = _scrcpyProcess;
    if (process == null) return 'Активный процесс scrcpy не найден.';
    _scrcpyProcess = null;
    scrcpyRunning.value = false;
    try {
      process.kill();
      final exitCode = await process.exitCode.timeout(
        const Duration(seconds: 3),
      );
      final current = scrcpySession.value;
      scrcpySession.value = ManagedProcessSnapshot(
        running: false,
        pid: process.pid,
        action: 'scrcpy',
        stdoutLines: current.stdoutLines,
        stderrLines: current.stderrLines,
        exitCode: exitCode,
      );
      return 'Процесс scrcpy остановлен (exit code $exitCode).';
    } on TimeoutException {
      // Escalate from the graceful termination request to a hard stop on POSIX.
      try {
        if (_runtime.isWindows) {
          process.kill();
        } else {
          process.kill(ProcessSignal.sigkill);
        }
      } on Object {
        process.kill();
      }
      return 'scrcpy не завершился по обычному сигналу; отправлен принудительный сигнал остановки.';
    } on Object catch (error) {
      return 'Не удалось подтвердить остановку scrcpy: $error';
    }
  }

  static Future<String> _firstExistingExecutable(
    List<String> candidates, {
    required String fallback,
  }) async {
    for (final candidate in candidates) {
      if (await _runtime.fileExists(candidate)) return candidate;
    }
    return fallback;
  }

  static String _joinPath(String directory, String name) {
    if (directory.endsWith(_runtime.pathSeparator)) return '$directory$name';
    return '$directory${_runtime.pathSeparator}$name';
  }

  static Future<({String executable, List<String> prefix})>
  _resolveMoonlightCommand() async {
    if (_runtime.isAndroid) {
      throw UnsupportedError(
        'CLI Moonlight недоступен на Android; используй установленное приложение Moonlight.',
      );
    }
    if (_runtime.isWindows) {
      for (final name in const <String>['moonlight.exe', 'Moonlight.exe']) {
        final result = await _tryRun('where.exe', <String>[name]);
        if (result != null && result.exitCode == 0) {
          final path = result.stdout
              .toString()
              .split(RegExp(r'\r?\n'))
              .first
              .trim();
          if (path.isNotEmpty)
            return (executable: path, prefix: const <String>[]);
        }
      }
      final local = _runtime.environment['LOCALAPPDATA'];
      final programFiles = _runtime.environment['ProgramFiles'];
      final candidates = <String>[
        if (local != null) '$local\\Programs\\Moonlight\\moonlight.exe',
        if (programFiles != null)
          '$programFiles\\Moonlight Game Streaming\\Moonlight.exe',
      ];
      for (final candidate in candidates) {
        if (await _runtime.fileExists(candidate)) {
          return (executable: candidate, prefix: const <String>[]);
        }
      }
    } else if (_runtime.isMacOS) {
      const appBinary = '/Applications/Moonlight.app/Contents/MacOS/Moonlight';
      if (await _runtime.fileExists(appBinary)) {
        return (executable: appBinary, prefix: const <String>[]);
      }
      final which = await _tryRun('which', const <String>['moonlight']);
      if (which != null &&
          which.exitCode == 0 &&
          which.stdout.toString().trim().isNotEmpty) {
        return (
          executable: which.stdout
              .toString()
              .trim()
              .split(RegExp(r'\r?\n'))
              .first,
          prefix: const <String>[],
        );
      }
    } else if (_runtime.isLinux) {
      final which = await _tryRun('which', const <String>['moonlight']);
      if (which != null &&
          which.exitCode == 0 &&
          which.stdout.toString().trim().isNotEmpty) {
        return (
          executable: which.stdout
              .toString()
              .trim()
              .split(RegExp(r'\r?\n'))
              .first,
          prefix: const <String>[],
        );
      }
      final flatpak = await _tryRun('flatpak', const <String>[
        'info',
        'com.moonlight_stream.Moonlight',
      ]);
      if (flatpak != null && flatpak.exitCode == 0) {
        return (
          executable: 'flatpak',
          prefix: const <String>['run', 'com.moonlight_stream.Moonlight'],
        );
      }
    }
    throw ProcessException(
      'moonlight',
      const <String>[],
      'Официальный Moonlight PC CLI не найден.',
    );
  }

  static String _validateMoonlightHost(String value) {
    final raw = value.trim();
    if (raw.isEmpty ||
        raw.contains(RegExp(r'\s')) ||
        raw.contains('/') ||
        raw.contains('@')) {
      throw const FormatException(
        'Укажи IP-адрес или имя Sunshine-хоста без пути и учётных данных.',
      );
    }
    final parsed = Uri.tryParse(raw.contains('://') ? raw : 'https://$raw');
    if (parsed == null ||
        parsed.host.isEmpty ||
        parsed.userInfo.isNotEmpty ||
        (parsed.path.isNotEmpty && parsed.path != '/') ||
        parsed.hasQuery ||
        parsed.hasFragment) {
      throw const FormatException(
        'Некорректный адрес Sunshine-хоста. Нужен IP или DNS-имя, не URL панели.',
      );
    }
    final host = parsed.host.contains(':') ? '[${parsed.host}]' : parsed.host;
    return parsed.hasPort ? '$host:${parsed.port}' : host;
  }

  static Future<String> _startMoonlightProcess(
    List<String> arguments, {
    required String action,
  }) async {
    if (_moonlightProcess != null) {
      throw StateError(
        'Процесс Moonlight уже запущен (${moonlightSession.value.action}). Сначала останови его.',
      );
    }
    final command = await _resolveMoonlightCommand();
    final args = <String>[...command.prefix, ...arguments];
    final starter = _runtime.startManagedProcess;
    if (starter == null) {
      await _runtime.startProcess(command.executable, args, runInShell: false);
      moonlightSession.value = ManagedProcessSnapshot(
        running: true,
        action: '$action (detached)',
      );
      return 'Moonlight $action запущен. В тестовом runtime логи и остановка недоступны.';
    }
    final process = await starter(command.executable, args, runInShell: false);
    _moonlightProcess = process;
    _watchManagedProcess(
      process,
      moonlightSession,
      action: action,
      onExit: (exitCode) {
        if (identical(_moonlightProcess, process)) _moonlightProcess = null;
        final current = moonlightSession.value;
        if (current.pid == process.pid) {
          moonlightSession.value = ManagedProcessSnapshot(
            running: false,
            pid: process.pid,
            action: action,
            stdoutLines: current.stdoutLines,
            stderrLines: current.stderrLines,
            exitCode: exitCode,
          );
        }
      },
    );
    return 'Moonlight $action запущен (PID ${process.pid}). Вывод и состояние доступны ниже.';
  }

  static Future<String> inspectMoonlightClient() async {
    final command = await _resolveMoonlightCommand();
    final result = await _tryRun(command.executable, <String>[
      ...command.prefix,
      '--version',
    ], timeout: const Duration(seconds: 8));
    if (result == null)
      return 'Moonlight обнаружен, но версию получить не удалось.';
    final output = '${result.stdout}\n${result.stderr}'.trim();
    if (result.exitCode != 0) {
      return 'Moonlight CLI найден, но --version завершился с кодом ${result.exitCode}: $output';
    }
    return output.isEmpty
        ? 'Moonlight PC CLI найден; строка версии не выведена.'
        : output;
  }

  static Future<String> pairMoonlightHost(String host) async {
    final normalized = _validateMoonlightHost(host);
    return _startMoonlightProcess(<String>[
      'pair',
      normalized,
    ], action: 'pair $normalized');
  }

  static Future<String> startMoonlightStream({
    required String host,
    required String appName,
    required String resolution,
    required int fps,
    required int bitRateKbps,
  }) async {
    final normalizedHost = _validateMoonlightHost(host);
    final app = appName.trim();
    if (app.isEmpty || app.length > 128 || app.contains(RegExp(r'[\r\n]'))) {
      throw const FormatException(
        'Укажи точное имя приложения из Sunshine, например Desktop.',
      );
    }
    if (!RegExp(r'^\d{3,5}x\d{3,5}$').hasMatch(resolution) ||
        fps < 10 ||
        fps > 240 ||
        bitRateKbps < 500 ||
        bitRateKbps > 200000) {
      throw RangeError('Параметры Moonlight вне допустимого диапазона.');
    }
    return _startMoonlightProcess(<String>[
      'stream',
      normalizedHost,
      app,
      '--resolution',
      resolution,
      '--fps',
      '$fps',
      '--bitrate',
      '$bitRateKbps',
    ], action: 'stream $normalizedHost · $app');
  }

  static Future<String> listMoonlightApps(String host) async {
    final normalized = _validateMoonlightHost(host);
    final command = await _resolveMoonlightCommand();
    final result = await _runtime
        .runProcess(command.executable, <String>[
          ...command.prefix,
          'list',
          normalized,
        ], runInShell: false)
        .timeout(const Duration(seconds: 40));
    final output = '${result.stdout}\n${result.stderr}'.trim();
    if (result.exitCode != 0) {
      throw ProcessException(
        command.executable,
        <String>[...command.prefix, 'list', normalized],
        output.isEmpty
            ? 'Moonlight list завершился с кодом ${result.exitCode}.'
            : output,
        result.exitCode,
      );
    }
    return output.isEmpty
        ? 'Moonlight list завершился без списка приложений.'
        : output;
  }

  static Future<String> stopMoonlightSession() async {
    final process = _moonlightProcess;
    if (process == null) return 'Активный процесс Moonlight не найден.';
    _moonlightProcess = null;
    try {
      process.kill();
      final exitCode = await process.exitCode.timeout(
        const Duration(seconds: 3),
      );
      final current = moonlightSession.value;
      moonlightSession.value = ManagedProcessSnapshot(
        running: false,
        pid: process.pid,
        action: current.action,
        stdoutLines: current.stdoutLines,
        stderrLines: current.stderrLines,
        exitCode: exitCode,
      );
      return 'Процесс Moonlight остановлен (exit code $exitCode).';
    } on TimeoutException {
      try {
        if (_runtime.isWindows) {
          process.kill();
        } else {
          process.kill(ProcessSignal.sigkill);
        }
      } on Object catch (error) {
        return 'Не удалось завершить Moonlight: $error';
      }
      return 'Moonlight не завершился по обычному сигналу; отправлен принудительный сигнал.';
    } on Object catch (error) {
      return 'Не удалось подтвердить остановку Moonlight: $error';
    }
  }

  static Future<String> launchMoonlight() async {
    if (_runtime.isAndroid) {
      throw UnsupportedError(
        'Для Android используйте приложение Moonlight. Откройте его вручную после установки.',
      );
    }

    if (_runtime.isMacOS) {
      try {
        await _runtime.startProcess('/usr/bin/open', const [
          '-a',
          'Moonlight',
        ], runInShell: false);
        return 'Moonlight запущен. Добавь адрес хоста и выполни PIN-сопряжение.';
      } on ProcessException catch (error) {
        return 'Moonlight не найден в Applications: ${error.message}';
      }
    }

    if (_runtime.isWindows) {
      for (final binary in ['moonlight.exe', 'Moonlight.exe']) {
        try {
          final result = await _runtime.runProcess('where.exe', [
            binary,
          ], runInShell: false);
          if (result.exitCode == 0) {
            final path = (result.stdout as String)
                .split(RegExp(r'\r?\n'))
                .first
                .trim();
            await _runtime.startProcess(path, const [], runInShell: false);
            return 'Moonlight запущен. Добавь адрес хоста в Moonlight и выполни PIN-сопряжение.';
          }
        } on Object {
          // Try next candidate.
        }
      }
    } else if (_runtime.isLinux) {
      try {
        final result = await _runtime.runProcess('which', [
          'moonlight',
        ], runInShell: false);
        if (result.exitCode == 0) {
          await _runtime.startProcess('moonlight', const [], runInShell: false);
          return 'Moonlight запущен. Добавь адрес хоста и выполни PIN-сопряжение.';
        }
      } on Object {
        // Fall through to a helpful message.
      }
    }

    return 'Moonlight не найден. Установи официальный клиент Moonlight и запусти его отдельно.';
  }
}
