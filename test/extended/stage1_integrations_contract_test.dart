import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:black_hydra/services/connection_service.dart';

class _Stage1Runtime {
  bool isWindows = false;
  bool isLinux = true;
  bool isMacOS = false;
  bool isAndroid = false;
  final Map<String, String> environment = <String, String>{};
  final Map<String, ProcessResult> results = <String, ProcessResult>{};
  final List<(String, List<String>)> runCalls = <(String, List<String>)>[];
  final List<(String, List<String>)> startCalls = <(String, List<String>)>[];

  static String key(String executable, List<String> args) =>
      '$executable ${args.join(' ')}';

  ConnectionServiceRuntime build() => ConnectionServiceRuntime(
    isWindows: isWindows,
    isLinux: isLinux,
    isMacOS: isMacOS,
    isAndroid: isAndroid,
    environment: environment,
    pathSeparator: Platform.pathSeparator,
    fileExists: (path) async => false,
    absoluteDirectoryPath: (path) => path,
    runProcess:
        (executable, arguments, {workingDirectory, required runInShell}) async {
          final args = List<String>.from(arguments);
          runCalls.add((executable, args));
          return results[key(executable, args)] ??
              ProcessResult(1, 1, '', 'not configured');
        },
    startProcess:
        (executable, arguments, {workingDirectory, required runInShell}) async {
          startCalls.add((executable, List<String>.from(arguments)));
        },
  );
}

ProcessResult _ok([Object stdout = '', Object stderr = '']) =>
    ProcessResult(77, 0, stdout, stderr);

void main() {
  late _Stage1Runtime fake;

  setUp(() {
    fake = _Stage1Runtime();
    ConnectionService.setRuntimeForTesting(fake.build());
    ConnectionService.scrcpySession.value = const ManagedProcessSnapshot();
    ConnectionService.moonlightSession.value = const ManagedProcessSnapshot();
  });

  tearDown(() {
    ConnectionService.setRuntimeForTesting(null);
    ConnectionService.scrcpySession.value = const ManagedProcessSnapshot();
    ConnectionService.moonlightSession.value = const ManagedProcessSnapshot();
  });

  group('Sunshine discovery', () {
    test('parses Avahi GameStream service records and deduplicates host endpoints', () async {
      const record =
          '=;2;IPv4;Office PC;_nvstream._tcp;local;sunshine.local.;192.168.31.10;47989;\"\n';
      fake.results[_Stage1Runtime.key('timeout', const <String>[
        '12s',
        'avahi-browse',
        '-rtp',
        '_nvstream._tcp',
      ])] = _ok(
        '$record$record',
      );

      final hosts = await ConnectionService.discoverSunshineHosts();

      expect(hosts, hasLength(1));
      expect(hosts.single.serviceName, 'Office PC');
      expect(hosts.single.hostName, 'sunshine.local');
      expect(hosts.single.address, '192.168.31.10');
      expect(hosts.single.port, 47989);
      expect(fake.runCalls.single.$1, 'timeout');
      expect(fake.runCalls.single.$2, contains('_nvstream._tcp'));
    });

    test('does not claim Avahi discovery on non-Linux platforms', () async {
      fake.isLinux = false;
      fake.isWindows = true;
      ConnectionService.setRuntimeForTesting(fake.build());

      await expectLater(
        ConnectionService.discoverSunshineHosts(),
        throwsA(isA<UnsupportedError>()),
      );
      expect(fake.runCalls, isEmpty);
    });
  });

  group('Moonlight PC CLI', () {
    setUp(() {
      fake.results[_Stage1Runtime.key('which', const <String>['moonlight'])] =
          _ok('/usr/bin/moonlight\n');
      ConnectionService.setRuntimeForTesting(fake.build());
    });

    test(
      'pair launches the official CLI pair action with a validated host',
      () async {
        await ConnectionService.pairMoonlightHost('192.168.31.10');

        expect(fake.startCalls, hasLength(1));
        expect(fake.startCalls.single.$1, '/usr/bin/moonlight');
        expect(fake.startCalls.single.$2, ['pair', '192.168.31.10']);
      },
    );

    test('pair accepts the resolved GameStream service port', () async {
      await ConnectionService.pairMoonlightHost('192.168.31.10:47989');

      expect(fake.startCalls.single.$2, ['pair', '192.168.31.10:47989']);
    });

    test(
      'stream applies selected resolution, FPS and bitrate in kbps',
      () async {
        await ConnectionService.startMoonlightStream(
          host: '192.168.31.10',
          appName: 'Desktop',
          resolution: '1920x1080',
          fps: 60,
          bitRateKbps: 15000,
        );

        expect(fake.startCalls.single.$2, [
          'stream',
          '192.168.31.10',
          'Desktop',
          '--resolution',
          '1920x1080',
          '--fps',
          '60',
          '--bitrate',
          '15000',
        ]);
      },
    );

    test('list reads app names from the CLI output', () async {
      fake.results[_Stage1Runtime.key('/usr/bin/moonlight', const <String>[
        'list',
        '192.168.31.10',
      ])] = _ok(
        'Desktop\nSteam Big Picture\n',
      );

      final output = await ConnectionService.listMoonlightApps('192.168.31.10');

      expect(output, contains('Desktop'));
      expect(output, contains('Steam Big Picture'));
    });

    test(
      'rejects a host string containing credentials or a URL path',
      () async {
        await expectLater(
          ConnectionService.pairMoonlightHost(
            'https://user:pass@example.test/panel',
          ),
          throwsA(isA<FormatException>()),
        );
        expect(fake.startCalls, isEmpty);
      },
    );
  });

  group('scrcpy audio forwarding option', () {
    test('keeps audio forwarding enabled by default', () async {
      await ConnectionService.startScrcpySession(
        maxSize: 1280,
        bitRateMbps: 4,
        fps: 30,
      );
      expect(fake.startCalls.single.$1, 'scrcpy');
      expect(fake.startCalls.single.$2, isNot(contains('--no-audio')));
    });

    test(
      'adds --no-audio only when the user disables audio forwarding',
      () async {
        await ConnectionService.startScrcpySession(
          maxSize: 1280,
          bitRateMbps: 4,
          fps: 30,
          forwardAudio: false,
        );
        expect(fake.startCalls.single.$2, contains('--no-audio'));
      },
    );
  });
}
