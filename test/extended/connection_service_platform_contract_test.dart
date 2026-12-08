import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:black_hydra/services/connection_service.dart';

class _RunCall {
  const _RunCall(
    this.executable,
    this.arguments,
    this.workingDirectory,
    this.runInShell,
  );

  final String executable;
  final List<String> arguments;
  final String? workingDirectory;
  final bool runInShell;
}

class _StartCall {
  const _StartCall(
    this.executable,
    this.arguments,
    this.workingDirectory,
    this.runInShell,
  );

  final String executable;
  final List<String> arguments;
  final String? workingDirectory;
  final bool runInShell;
}

class _FakeRuntime {
  bool isWindows = false;
  bool isLinux = true;
  bool isMacOS = false;
  bool isAndroid = false;
  String pathSeparator = '/';
  final Map<String, String> environment = {};
  final Set<String> existingFiles = {};
  final Map<String, ProcessResult> runResults = {};
  final Set<String> runFailures = {};
  final Set<String> startFailures = {};
  final List<_RunCall> runCalls = [];
  final List<_StartCall> startCalls = [];

  String _key(String executable, List<String> arguments) =>
      '$executable ${arguments.join(' ')}';

  ConnectionServiceRuntime build() {
    return ConnectionServiceRuntime(
      isWindows: isWindows,
      isLinux: isLinux,
      isMacOS: isMacOS,
      isAndroid: isAndroid,
      environment: environment,
      pathSeparator: pathSeparator,
      absoluteDirectoryPath: (path) => path,
      fileExists: (path) async => existingFiles.contains(path),
      runProcess:
          (
            executable,
            arguments, {
            workingDirectory,
            required runInShell,
          }) async {
            runCalls.add(
              _RunCall(
                executable,
                List<String>.from(arguments),
                workingDirectory,
                runInShell,
              ),
            );
            final key = _key(executable, arguments);
            if (runFailures.contains(key)) {
              throw ProcessException(
                executable,
                arguments,
                'simulated process failure',
              );
            }
            return runResults[key] ?? ProcessResult(1, 1, '', 'not found');
          },
      startProcess:
          (
            executable,
            arguments, {
            workingDirectory,
            required runInShell,
          }) async {
            startCalls.add(
              _StartCall(
                executable,
                List<String>.from(arguments),
                workingDirectory,
                runInShell,
              ),
            );
            final key = _key(executable, arguments);
            if (startFailures.contains(key)) {
              throw ProcessException(
                executable,
                arguments,
                'simulated start failure',
              );
            }
          },
    );
  }
}

ProcessResult _success({Object stdout = '', Object stderr = ''}) =>
    ProcessResult(123, 0, stdout, stderr);

void main() {
  late _FakeRuntime fake;

  setUp(() {
    fake = _FakeRuntime();
    ConnectionService.setRuntimeForTesting(fake.build());
  });

  tearDown(() {
    ConnectionService.setRuntimeForTesting(null);
  });

  group('ConnectionService system browser', () {
    const uri = 'https://example.test/guacamole/';

    test('selects Edge from LOCALAPPDATA on Windows', () async {
      fake.isWindows = true;
      fake.isLinux = false;
      fake.pathSeparator = r'\';
      fake.environment['LOCALAPPDATA'] = r'C:\Users\Test\AppData\Local';
      const edge =
          r'C:\Users\Test\AppData\Local\Microsoft\Edge\Application\msedge.exe';
      fake.existingFiles.add(edge);
      ConnectionService.setRuntimeForTesting(fake.build());

      final message = await ConnectionService.openInSystemBrowser(
        Uri.parse(uri),
      );

      expect(message, contains('Microsoft Edge'));
      expect(fake.startCalls.single.executable, edge);
      expect(fake.startCalls.single.arguments, ['--app=$uri']);
      expect(fake.startCalls.single.runInShell, isFalse);
    });

    test('selects Chrome from ProgramFiles when Edge is absent', () async {
      fake.isWindows = true;
      fake.isLinux = false;
      fake.pathSeparator = r'\';
      fake.environment['ProgramFiles'] = r'C:\Program Files';
      const chrome = r'C:\Program Files\Google\Chrome\Application\chrome.exe';
      fake.existingFiles.add(chrome);
      ConnectionService.setRuntimeForTesting(fake.build());

      final message = await ConnectionService.openInSystemBrowser(
        Uri.parse(uri),
      );

      expect(message, contains('Google Chrome'));
      expect(fake.startCalls.single.executable, chrome);
    });

    test('checks ProgramFiles(x86) candidates', () async {
      fake.isWindows = true;
      fake.isLinux = false;
      fake.pathSeparator = r'\';
      fake.environment['ProgramFiles(x86)'] = r'C:\Program Files (x86)';
      const edge =
          r'C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe';
      fake.existingFiles.add(edge);
      ConnectionService.setRuntimeForTesting(fake.build());

      expect(
        await ConnectionService.openInSystemBrowser(Uri.parse(uri)),
        contains('Microsoft Edge'),
      );
      expect(fake.startCalls.single.executable, edge);
    });

    test('uses Windows default browser when no known browser exists', () async {
      fake.isWindows = true;
      fake.isLinux = false;
      fake.environment['LOCALAPPDATA'] = r'C:\Local';
      fake.environment['ProgramFiles'] = r'C:\Program Files';
      fake.environment['ProgramFiles(x86)'] = r'C:\Program Files (x86)';
      fake.pathSeparator = r'\';
      ConnectionService.setRuntimeForTesting(fake.build());

      expect(
        await ConnectionService.openInSystemBrowser(Uri.parse(uri)),
        contains('Windows по умолчанию'),
      );
      expect(fake.startCalls.single.executable, 'explorer.exe');
      expect(fake.startCalls.single.arguments, [uri]);
    });

    test('uses the macOS open command', () async {
      fake.isLinux = false;
      fake.isMacOS = true;
      ConnectionService.setRuntimeForTesting(fake.build());

      expect(
        await ConnectionService.openInSystemBrowser(Uri.parse(uri)),
        contains('macOS'),
      );
      expect(fake.startCalls.single.executable, '/usr/bin/open');
      expect(fake.startCalls.single.arguments, [uri]);
    });

    test('uses the first available Linux browser', () async {
      fake.runResults['which chromium'] = _success(
        stdout: '/usr/bin/chromium\n',
      );

      final message = await ConnectionService.openInSystemBrowser(
        Uri.parse(uri),
      );

      expect(message, contains('chromium'));
      expect(fake.startCalls.single.executable, 'chromium');
      expect(fake.startCalls.single.arguments, ['--app=$uri']);
      expect(fake.runCalls.map((call) => call.arguments.single), [
        'microsoft-edge',
        'microsoft-edge-stable',
        'google-chrome',
        'chromium',
      ]);
    });

    test('continues after a Linux browser lookup throws', () async {
      fake.runFailures.add('which microsoft-edge');
      fake.runResults['which google-chrome'] = _success(
        stdout: '/usr/bin/google-chrome\n',
      );

      expect(
        await ConnectionService.openInSystemBrowser(Uri.parse(uri)),
        contains('google-chrome'),
      );
      expect(fake.startCalls.single.executable, 'google-chrome');
    });

    test(
      'falls back to xdg-open when Linux browsers are unavailable',
      () async {
        expect(
          await ConnectionService.openInSystemBrowser(Uri.parse(uri)),
          contains('Linux по умолчанию'),
        );
        expect(fake.runCalls, hasLength(5));
        expect(fake.startCalls.single.executable, 'xdg-open');
        expect(fake.startCalls.single.arguments, [uri]);
      },
    );

    test('rejects platforms without automatic browser launch', () async {
      fake.isLinux = false;
      fake.isAndroid = true;
      ConnectionService.setRuntimeForTesting(fake.build());

      await expectLater(
        ConnectionService.openInSystemBrowser(Uri.parse(uri)),
        throwsUnsupportedError,
      );
      expect(fake.startCalls, isEmpty);
    });

    test('propagates Windows browser start errors', () async {
      fake.isWindows = true;
      fake.isLinux = false;
      fake.environment['LOCALAPPDATA'] = r'C:\Local';
      const edge = r'C:\Local\Microsoft\Edge\Application\msedge.exe';
      fake.existingFiles.add(edge);
      fake.startFailures.add('$edge --app=$uri');
      ConnectionService.setRuntimeForTesting(fake.build());

      await expectLater(
        ConnectionService.openInSystemBrowser(Uri.parse(uri)),
        throwsA(isA<ProcessException>()),
      );
    });
  });

  group('ConnectionService Docker Compose', () {
    const directory = '/test/stack';
    const compose = '$directory/docker-compose.yml';
    const env = '$directory/.env';
    const install = '$directory/scripts/install.sh';

    test('rejects unsupported platforms', () async {
      fake.isLinux = false;
      fake.isAndroid = true;
      ConnectionService.setRuntimeForTesting(fake.build());

      await expectLater(
        ConnectionService.runDockerCompose(directory, start: true),
        throwsUnsupportedError,
      );
    });

    test('normalizes empty and separator-terminated compose directories', () async {
      fake.existingFiles.addAll([
        './docker-compose.yml',
        './.env',
        '/test/stack/docker-compose.yml',
        '/test/stack/.env',
      ]);
      fake.runResults['docker compose -f ./docker-compose.yml down'] =
          _success();
      fake.runResults['docker compose -f /test/stack/docker-compose.yml down'] =
          _success();

      await ConnectionService.runDockerCompose('  ', start: false);
      await ConnectionService.runDockerCompose('/test/stack/', start: false);

      expect(fake.runCalls[0].arguments, [
        'compose',
        '-f',
        './docker-compose.yml',
        'down',
      ]);
      expect(fake.runCalls[1].arguments, [
        'compose',
        '-f',
        '/test/stack/docker-compose.yml',
        'down',
      ]);
    });

    test('reports a missing compose file', () async {
      await expectLater(
        ConnectionService.runDockerCompose(directory, start: false),
        throwsA(isA<FileSystemException>()),
      );
      expect(fake.runCalls, isEmpty);
    });

    test(
      'runs Linux install script when first start has no env file',
      () async {
        fake.existingFiles.addAll([compose, install]);
        ConnectionService.setRuntimeForTesting(fake.build());

        final result = await ConnectionService.runDockerCompose(
          directory,
          start: true,
        );

        expect(result.exitCode, 1);
        expect(fake.runCalls.single.executable, 'bash');
        expect(fake.runCalls.single.arguments, [install]);
        expect(fake.runCalls.single.workingDirectory, directory);
        expect(fake.runCalls.single.runInShell, isFalse);
      },
    );

    test(
      'rejects first start when env and Linux install script are missing',
      () async {
        fake.existingFiles.add(compose);

        await expectLater(
          ConnectionService.runDockerCompose(directory, start: true),
          throwsA(isA<StateError>()),
        );
        expect(fake.runCalls, isEmpty);
      },
    );

    test('rejects first start without env on Windows', () async {
      fake.isWindows = true;
      fake.isLinux = false;
      fake.pathSeparator = r'\';
      const windowsCompose = r'C:\stack\docker-compose.yml';
      fake.existingFiles.add(windowsCompose);
      ConnectionService.setRuntimeForTesting(fake.build());

      await expectLater(
        ConnectionService.runDockerCompose(r'C:\stack', start: true),
        throwsA(isA<StateError>()),
      );
    });

    test('starts Docker Compose on Windows with expected arguments', () async {
      fake.isWindows = true;
      fake.isLinux = false;
      fake.pathSeparator = r'\';
      const windowsCompose = r'C:\stack\docker-compose.yml';
      const windowsEnv = r'C:\stack\.env';
      fake.existingFiles.addAll([windowsCompose, windowsEnv]);
      fake.runResults['docker.exe compose -f $windowsCompose up -d'] =
          _success();
      ConnectionService.setRuntimeForTesting(fake.build());

      final result = await ConnectionService.runDockerCompose(
        r'C:\stack',
        start: true,
      );

      expect(result.exitCode, 0);
      expect(fake.runCalls.single.executable, 'docker.exe');
      expect(fake.runCalls.single.arguments, [
        'compose',
        '-f',
        windowsCompose,
        'up',
        '-d',
      ]);
      expect(fake.runCalls.single.workingDirectory, r'C:\stack');
    });

    test(
      'starts Linux Docker Compose when compose and env files exist',
      () async {
        fake.existingFiles.addAll([compose, env]);
        fake.runResults['docker compose -f $compose up -d'] = _success();

        final result = await ConnectionService.runDockerCompose(
          directory,
          start: true,
        );

        expect(result.exitCode, 0);
        expect(fake.runCalls.single.executable, 'docker');
        expect(fake.runCalls.single.arguments, [
          'compose',
          '-f',
          compose,
          'up',
          '-d',
        ]);
      },
    );

    test('stops Docker Compose without detached flag', () async {
      fake.existingFiles.addAll([compose, env]);
      fake.runResults['docker compose -f $compose down'] = _success();

      final result = await ConnectionService.runDockerCompose(
        directory,
        start: false,
      );

      expect(result.exitCode, 0);
      expect(fake.runCalls.single.arguments, [
        'compose',
        '-f',
        compose,
        'down',
      ]);
    });

    test('preserves Docker Compose non-zero exit results', () async {
      fake.existingFiles.addAll([compose, env]);
      fake.runResults['docker compose -f $compose down'] = ProcessResult(
        456,
        17,
        '',
        'daemon unavailable',
      );

      final result = await ConnectionService.runDockerCompose(
        directory,
        start: false,
      );

      expect(result.exitCode, 17);
      expect(result.stderr, 'daemon unavailable');
    });

    test('uses Docker Desktop binary on macOS when present', () async {
      fake.isLinux = false;
      fake.isMacOS = true;
      const dockerApp =
          '/Applications/Docker.app/Contents/Resources/bin/docker';
      fake.existingFiles.addAll([compose, env, dockerApp]);
      fake.runResults['$dockerApp compose -f $compose up -d'] = _success();
      ConnectionService.setRuntimeForTesting(fake.build());

      await ConnectionService.runDockerCompose(directory, start: true);

      expect(fake.runCalls.single.executable, dockerApp);
    });

    test(
      'falls back to docker on macOS when bundled binaries are absent',
      () async {
        fake.isLinux = false;
        fake.isMacOS = true;
        fake.existingFiles.addAll([compose, env]);
        fake.runResults['docker compose -f $compose down'] = _success();
        ConnectionService.setRuntimeForTesting(fake.build());

        await ConnectionService.runDockerCompose(directory, start: false);

        expect(fake.runCalls.single.executable, 'docker');
      },
    );

    test(
      'uses CachyOS install instructions on missing env in unsupported setup',
      () async {
        fake.isMacOS = true;
        fake.isLinux = false;
        fake.existingFiles.add(compose);
        ConnectionService.setRuntimeForTesting(fake.build());

        await expectLater(
          ConnectionService.runDockerCompose(directory, start: true),
          throwsA(
            isA<StateError>().having(
              (error) => error.message,
              'message',
              contains('Docker Desktop'),
            ),
          ),
        );
      },
    );
  });

  group('ConnectionService scrcpy', () {
    test('rejects unsupported platforms', () async {
      fake.isLinux = false;
      fake.isAndroid = true;
      ConnectionService.setRuntimeForTesting(fake.build());

      await expectLater(
        ConnectionService.runScrcpy(maxSize: 1280, bitRateMbps: 8, fps: 60),
        throwsUnsupportedError,
      );
      expect(fake.startCalls, isEmpty);
    });

    test('builds Linux arguments and trims optional Wi-Fi address', () async {
      final message = await ConnectionService.runScrcpy(
        maxSize: 1280,
        bitRateMbps: 8,
        fps: 60,
        ipAddress: ' 192.168.1.25:5555 ',
      );

      expect(message, contains('scrcpy запущен'));
      expect(fake.startCalls.single.executable, 'scrcpy');
      expect(fake.startCalls.single.arguments, [
        '--max-size=1280',
        '--video-bit-rate=8M',
        '--max-fps=60',
        '--tcpip=192.168.1.25:5555',
      ]);
    });

    test('omits empty optional address', () async {
      await ConnectionService.runScrcpy(
        maxSize: 720,
        bitRateMbps: 4,
        fps: 30,
        ipAddress: '  ',
      );

      expect(fake.startCalls.single.arguments, [
        '--max-size=720',
        '--video-bit-rate=4M',
        '--max-fps=30',
      ]);
    });

    test('uses Windows executable name', () async {
      fake.isWindows = true;
      fake.isLinux = false;
      ConnectionService.setRuntimeForTesting(fake.build());

      await ConnectionService.runScrcpy(maxSize: 1000, bitRateMbps: 5, fps: 45);

      expect(fake.startCalls.single.executable, 'scrcpy.exe');
    });

    test('uses Homebrew scrcpy binary on macOS when present', () async {
      fake.isLinux = false;
      fake.isMacOS = true;
      const binary = '/opt/homebrew/bin/scrcpy';
      fake.existingFiles.add(binary);
      ConnectionService.setRuntimeForTesting(fake.build());

      await ConnectionService.runScrcpy(maxSize: 1000, bitRateMbps: 5, fps: 45);

      expect(fake.startCalls.single.executable, binary);
    });

    test('falls back to scrcpy command on macOS', () async {
      fake.isLinux = false;
      fake.isMacOS = true;
      ConnectionService.setRuntimeForTesting(fake.build());

      await ConnectionService.runScrcpy(maxSize: 1000, bitRateMbps: 5, fps: 45);

      expect(fake.startCalls.single.executable, 'scrcpy');
    });

    test('propagates process start errors', () async {
      fake.startFailures.add(
        'scrcpy --max-size=1280 --video-bit-rate=8M --max-fps=60',
      );

      await expectLater(
        ConnectionService.runScrcpy(maxSize: 1280, bitRateMbps: 8, fps: 60),
        throwsA(isA<ProcessException>()),
      );
    });
  });

  group('ConnectionService ADB', () {
    test(
      'parses ready, unauthorized and offline devices with model metadata',
      () async {
        fake.runResults[fake._key('adb', const ['devices', '-l'])] = _success(
          stdout:
              'List of devices attached\n'
              'R58N123ABC device product:panther model:Pixel_7 transport_id:4\n'
              'emulator-5554 unauthorized usb:1-1\n'
              '192.168.1.25:5555 offline\n',
        );
        ConnectionService.setRuntimeForTesting(fake.build());

        final devices = await ConnectionService.listAdbDevices();

        expect(devices, hasLength(3));
        expect(devices.first.serial, 'R58N123ABC');
        expect(devices.first.isReady, isTrue);
        expect(devices.first.model, 'Pixel_7');
        expect(devices[1].state, 'unauthorized');
        expect(devices[1].isReady, isFalse);
        expect(devices[2].state, 'offline');
        expect(fake.runCalls.single.arguments, const ['devices', '-l']);
      },
    );

    test('pairs a device using adb pair and a six-digit code', () async {
      fake.runResults[fake._key('adb', const [
        'pair',
        '192.168.1.25:37123',
        '123456',
      ])] = _success(
        stdout: 'Successfully paired to 192.168.1.25:37123',
      );
      ConnectionService.setRuntimeForTesting(fake.build());

      final result = await ConnectionService.pairAdbDevice(
        '192.168.1.25:37123',
        '123456',
      );

      expect(result, contains('Successfully paired'));
      expect(fake.runCalls.single.arguments, const [
        'pair',
        '192.168.1.25:37123',
        '123456',
      ]);
      expect(fake.runCalls.single.runInShell, isFalse);
    });

    test('rejects invalid pairing codes and malformed endpoints before process execution', () async {
      await expectLater(
        ConnectionService.pairAdbDevice('192.168.1.25:37123', '12ab56'),
        throwsFormatException,
      );
      await expectLater(
        ConnectionService.connectAdbDevice('192.168.1.25:70000'),
        throwsFormatException,
      );
      expect(fake.runCalls, isEmpty);
    });

    test('connects to a paired wireless debugging endpoint', () async {
      fake.runResults[fake._key('adb', const [
        'connect',
        '192.168.1.25:41237',
      ])] = _success(
        stdout: 'connected to 192.168.1.25:41237',
      );
      ConnectionService.setRuntimeForTesting(fake.build());

      final result = await ConnectionService.connectAdbDevice(
        '192.168.1.25:41237',
      );

      expect(result, contains('connected to'));
      expect(fake.runCalls.single.executable, 'adb');
      expect(fake.runCalls.single.arguments, const [
        'connect',
        '192.168.1.25:41237',
      ]);
    });
  });

  group('ConnectionService Moonlight', () {
    test(
      'rejects Android because Moonlight must be started manually',
      () async {
        fake.isLinux = false;
        fake.isAndroid = true;
        ConnectionService.setRuntimeForTesting(fake.build());

        await expectLater(
          ConnectionService.launchMoonlight(),
          throwsUnsupportedError,
        );
      },
    );

    test('opens Moonlight through the macOS Launch Services command', () async {
      fake.isLinux = false;
      fake.isMacOS = true;
      ConnectionService.setRuntimeForTesting(fake.build());

      expect(
        await ConnectionService.launchMoonlight(),
        contains('Moonlight запущен'),
      );
      expect(fake.startCalls.single.executable, '/usr/bin/open');
      expect(fake.startCalls.single.arguments, ['-a', 'Moonlight']);
    });

    test('returns a helpful message when macOS Moonlight is missing', () async {
      fake.isLinux = false;
      fake.isMacOS = true;
      fake.startFailures.add('/usr/bin/open -a Moonlight');
      ConnectionService.setRuntimeForTesting(fake.build());

      final message = await ConnectionService.launchMoonlight();

      expect(message, contains('Moonlight не найден'));
      expect(message, contains('simulated start failure'));
    });

    test('finds Windows Moonlight through where.exe', () async {
      fake.isWindows = true;
      fake.isLinux = false;
      fake.runResults['where.exe moonlight.exe'] = _success(
        stdout: 'C:\\Apps\\Moonlight\\moonlight.exe\r\n',
      );
      ConnectionService.setRuntimeForTesting(fake.build());

      expect(
        await ConnectionService.launchMoonlight(),
        contains('Moonlight запущен'),
      );
      expect(
        fake.startCalls.single.executable,
        r'C:\Apps\Moonlight\moonlight.exe',
      );
    });

    test(
      'continues to the second Windows executable after lookup failure',
      () async {
        fake.isWindows = true;
        fake.isLinux = false;
        fake.runFailures.add('where.exe moonlight.exe');
        fake.runResults['where.exe Moonlight.exe'] = _success(
          stdout: 'C:\\Apps\\Moonlight.exe\n',
        );
        ConnectionService.setRuntimeForTesting(fake.build());

        expect(
          await ConnectionService.launchMoonlight(),
          contains('Moonlight запущен'),
        );
        expect(fake.runCalls, hasLength(2));
        expect(fake.startCalls.single.executable, r'C:\Apps\Moonlight.exe');
      },
    );

    test(
      'returns not-found message when neither Windows executable exists',
      () async {
        fake.isWindows = true;
        fake.isLinux = false;
        ConnectionService.setRuntimeForTesting(fake.build());

        expect(
          await ConnectionService.launchMoonlight(),
          contains('Moonlight не найден'),
        );
        expect(fake.startCalls, isEmpty);
      },
    );

    test('launches Linux Moonlight when which succeeds', () async {
      fake.runResults['which moonlight'] = _success(
        stdout: '/usr/bin/moonlight\n',
      );

      expect(
        await ConnectionService.launchMoonlight(),
        contains('Moonlight запущен'),
      );
      expect(fake.startCalls.single.executable, 'moonlight');
    });

    test('returns not-found when Linux Moonlight is absent', () async {
      expect(
        await ConnectionService.launchMoonlight(),
        contains('Moonlight не найден'),
      );
      expect(fake.startCalls, isEmpty);
    });

    test('handles Linux lookup exceptions as not-found', () async {
      fake.runFailures.add('which moonlight');

      expect(
        await ConnectionService.launchMoonlight(),
        contains('Moonlight не найден'),
      );
      expect(fake.startCalls, isEmpty);
    });
  });

  test('system runtime adapters work with a temporary directory and harmless process', () async {
    final runtime = ConnectionServiceRuntime.system();
    final directory = await Directory.systemTemp.createTemp(
      'black-hydra-runtime-',
    );
    final marker = File('${directory.path}${Platform.pathSeparator}marker.txt');
    await marker.writeAsString('ok');

    try {
      expect(await runtime.fileExists(marker.path), isTrue);
      expect(runtime.absoluteDirectoryPath(directory.path), isNotEmpty);

      final executable = Platform.isWindows ? 'cmd.exe' : '/usr/bin/true';
      final arguments = Platform.isWindows
          ? const ['/c', 'exit', '0']
          : const <String>[];
      final result = await runtime.runProcess(
        executable,
        arguments,
        runInShell: false,
      );
      expect(result.exitCode, 0);

      await runtime.startProcess(executable, arguments, runInShell: false);
    } finally {
      await directory.delete(recursive: true);
    }
  });
}
