import 'dart:io';

import 'package:black_hydra/screens/host_screen.dart';
import 'package:black_hydra/services/host_server.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

class _FakePathProviderPlatform extends PathProviderPlatform {
  _FakePathProviderPlatform(this.supportPath);

  final String supportPath;

  @override
  Future<String?> getApplicationSupportPath() async => supportPath;
}

class _FakeHydraHostServer extends HydraHostServer {
  _FakeHydraHostServer({bool initiallyRunning = false})
    : running = initiallyRunning {
    if (initiallyRunning) tokenValue = 'test-secret-token-1234567890';
  }

  bool running;
  bool disposedValue = false;
  bool captureEnabledValue = false;
  bool terminalEnabledValue = false;
  String? tokenValue;
  int portValue = 9090;
  int startCalls = 0;
  int stopCalls = 0;
  int captureCalls = 0;
  int terminalCalls = 0;
  int lastRequestedPort = -1;
  bool lastAllowLan = false;
  bool captureResult = true;
  Object? startError;
  Object? captureError;
  Object? terminalError;
  bool? lastTerminalEnabled;
  String? lastMasterPassword;
  List<HydraHostLogEntry> logEntries = <HydraHostLogEntry>[];

  @override
  bool get isRunning => running;

  @override
  bool get captureEnabled => captureEnabledValue;

  @override
  bool get remoteTerminalEnabled => terminalEnabledValue;

  @override
  String? get token => tokenValue;

  @override
  int get port => portValue;

  @override
  int get clientCount => running ? 2 : 0;

  @override
  String get hostName => 'hydra-test-host';

  @override
  String get operatingSystem => 'linux';

  @override
  List<HydraHostLogEntry> get logs =>
      List<HydraHostLogEntry>.unmodifiable(logEntries);

  @override
  Future<void> start({int port = 9090, bool allowLan = true}) async {
    startCalls++;
    lastRequestedPort = port;
    lastAllowLan = allowLan;
    if (startError != null) throw startError!;
    running = true;
    portValue = port;
    tokenValue = 'test-secret-token-1234567890';
    notifyListeners();
  }

  @override
  Future<void> stop() async {
    stopCalls++;
    running = false;
    captureEnabledValue = false;
    terminalEnabledValue = false;
    tokenValue = null;
    if (!disposedValue) notifyListeners();
  }

  @override
  void dispose() {
    disposedValue = true;
    super.dispose();
  }

  @override
  Future<List<String>> localAccessUrls() async => <String>[
    'http://192.168.31.10:$portValue/',
    'http://127.0.0.1:$portValue/',
  ];

  @override
  Future<void> configureRemoteTerminal({
    required bool enabled,
    String? masterPassword,
  }) async {
    terminalCalls++;
    lastTerminalEnabled = enabled;
    lastMasterPassword = masterPassword;
    if (terminalError != null) throw terminalError!;
    terminalEnabledValue = enabled;
    notifyListeners();
  }

  @override
  Future<bool> setScreenCaptureEnabled(bool enabled) async {
    captureCalls++;
    if (captureError != null) throw captureError!;
    if (!enabled) {
      captureEnabledValue = false;
      notifyListeners();
      return false;
    }
    captureEnabledValue = captureResult;
    notifyListeners();
    return captureEnabledValue;
  }
}

const _testSurfaceSize = Size(1000, 2400);

Future<void> _pumpHostScreen(
  WidgetTester tester,
  _FakeHydraHostServer server,
) async {
  await tester.binding.setSurfaceSize(_testSurfaceSize);
  addTearDown(() async {
    await tester.binding.setSurfaceSize(null);
  });
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(body: HostScreen(server: server)),
    ),
  );
  await tester.pumpAndSettle();
}

Finder _hostPortField() => find.byWidgetPredicate(
  (widget) =>
      widget is TextField && widget.decoration?.labelText == 'Локальный порт',
);

Finder _terminalPasswordField() => find.byWidgetPredicate(
  (widget) =>
      widget is TextField &&
      widget.decoration?.labelText == 'Мастер-пароль (минимум 14 символов)',
);

Finder _selectableText(String value) => find.byWidgetPredicate(
  (widget) => widget is SelectableText && widget.data == value,
);

Future<void> _tapText(WidgetTester tester, String label) async {
  final target = find.text(label);
  expect(target, findsOneWidget, reason: 'Missing control: $label');
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> _invokeButtonCallback(WidgetTester tester, String label) async {
  final button = find.ancestor(
    of: find.text(label),
    matching: find.byType(FilledButton),
  );
  expect(button, findsOneWidget, reason: 'Missing action button: $label');
  final callback = tester.widget<FilledButton>(button).onPressed;
  expect(callback, isNotNull, reason: 'Action button is disabled: $label');
  // _start() persists the selected port with dart:io File.writeAsString.
  // Run the callback outside the widget-test FakeAsync zone so real filesystem
  // I/O can complete instead of leaving the test pending indefinitely.
  await tester.runAsync<void>(() async {
    final dynamic result = Function.apply(callback!, const <Object?>[]);
    if (result is Future) await result;
  });
  await tester.pumpAndSettle();
}

Future<void> _tapSwitchFor(WidgetTester tester, String title) async {
  final tile = find.widgetWithText(SwitchListTile, title);
  expect(tile, findsOneWidget, reason: 'Missing switch tile: $title');
  await tester.tap(tile);
  await tester.pumpAndSettle();
}

Future<void> _enterText(
  WidgetTester tester,
  Finder target,
  String value,
) async {
  expect(target, findsOneWidget);
  await tester.tap(target);
  await tester.enterText(target, value);
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  String? clipboardText;
  late Directory supportDirectory;
  late PathProviderPlatform originalPathProvider;

  setUp(() async {
    clipboardText = null;
    supportDirectory = await Directory.systemTemp.createTemp(
      'black_hydra_host_screen_test_',
    );
    originalPathProvider = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _FakePathProviderPlatform(
      supportDirectory.path,
    );
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        final arguments = Map<Object?, Object?>.from(call.arguments as Map);
        clipboardText = arguments['text']?.toString();
      }
      return null;
    });
  });

  tearDown(() async {
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    PathProviderPlatform.instance = originalPathProvider;
    if (await supportDirectory.exists()) {
      await supportDirectory.delete(recursive: true);
    }
  });

  group('HostScreen server lifecycle and settings', () {
    late _FakeHydraHostServer server;

    setUp(() {
      server = _FakeHydraHostServer();
    });

    tearDown(() {
      server.dispose();
    });

    testWidgets('renders the offline node state and safe defaults', (
      tester,
    ) async {
      await _pumpHostScreen(tester, server);

      expect(find.text('BLACK HYDRA NODE'), findsOneWidget);
      expect(find.text('ОФЛАЙН'), findsOneWidget);
      expect(find.text('ЗАПУСТИТЬ УЗЕЛ'), findsOneWidget);
      expect(
        tester.widget<TextField>(_hostPortField()).controller!.text,
        '9090',
      );
      expect(find.text('Событий пока нет.'), findsOneWidget);
      expect(server.startCalls, 0);
    });

    testWidgets('rejects a privileged port before calling the server', (
      tester,
    ) async {
      await _pumpHostScreen(tester, server);
      tester.widget<TextField>(_hostPortField()).controller!.text = '80';
      await _invokeButtonCallback(tester, 'ЗАПУСТИТЬ УЗЕЛ');

      expect(server.startCalls, 0);
      expect(server.isRunning, isFalse);
    });

    testWidgets(
      'rejects a port above the TCP range before calling the server',
      (tester) async {
        await _pumpHostScreen(tester, server);
        tester.widget<TextField>(_hostPortField()).controller!.text = '65536';
        await _invokeButtonCallback(tester, 'ЗАПУСТИТЬ УЗЕЛ');

        expect(server.startCalls, 0);
        expect(server.isRunning, isFalse);
      },
    );

    testWidgets(
      'starts the node with the selected port and exposes token and URLs',
      (tester) async {
        await _pumpHostScreen(tester, server);
        tester.widget<TextField>(_hostPortField()).controller!.text = '9090';
        await _invokeButtonCallback(tester, 'ЗАПУСТИТЬ УЗЕЛ');

        expect(server.startCalls, 1);
        expect(server.lastRequestedPort, 9090);
        expect(server.lastAllowLan, isTrue);
        expect(server.isRunning, isTrue);
        expect(find.text('ОНЛАЙН'), findsOneWidget);
        expect(_selectableText('test-secret-token-1234567890'), findsOneWidget);
        expect(_selectableText('http://192.168.31.10:9090/'), findsOneWidget);
        expect(find.text('ОСТАНОВИТЬ УЗЕЛ'), findsOneWidget);
      },
    );

    testWidgets('handles a socket bind failure and remains offline', (
      tester,
    ) async {
      server.startError = const SocketException('Address already in use');
      await _pumpHostScreen(tester, server);
      await _invokeButtonCallback(tester, 'ЗАПУСТИТЬ УЗЕЛ');

      expect(server.startCalls, 1);
      expect(server.isRunning, isFalse);
      final startButton = find.ancestor(
        of: find.text('ЗАПУСТИТЬ УЗЕЛ'),
        matching: find.byType(FilledButton),
      );
      expect(startButton, findsOneWidget);
      expect(tester.widget<FilledButton>(startButton).onPressed, isNotNull);
    });

    testWidgets('handles an unexpected start failure and clears busy state', (
      tester,
    ) async {
      server.startError = StateError('simulated start failure');
      await _pumpHostScreen(tester, server);
      await _invokeButtonCallback(tester, 'ЗАПУСТИТЬ УЗЕЛ');

      expect(server.startCalls, 1);
      expect(server.isRunning, isFalse);
      final button = find.ancestor(
        of: find.text('ЗАПУСТИТЬ УЗЕЛ'),
        matching: find.byType(FilledButton),
      );
      expect(button, findsOneWidget);
      expect(tester.widget<FilledButton>(button).onPressed, isNotNull);
    });

    testWidgets('stops the node and removes active access details', (
      tester,
    ) async {
      server.running = true;
      server.tokenValue = 'test-secret-token-1234567890';
      await _pumpHostScreen(tester, server);
      expect(_selectableText('test-secret-token-1234567890'), findsOneWidget);

      await _tapText(tester, 'ОСТАНОВИТЬ УЗЕЛ');

      expect(server.stopCalls, 1);
      expect(server.isRunning, isFalse);
      expect(server.token, isNull);
      expect(find.text('ОФЛАЙН'), findsOneWidget);
      expect(_selectableText('test-secret-token-1234567890'), findsNothing);
      expect(find.text('ЗАПУСТИТЬ УЗЕЛ'), findsOneWidget);
    });

    testWidgets('records and renders server log entries', (tester) async {
      server.logEntries = <HydraHostLogEntry>[
        HydraHostLogEntry(
          DateTime(2026, 12, 2, 19, 0, 0),
          'Контрактный успех',
          level: 'success',
        ),
        HydraHostLogEntry(
          DateTime(2026, 12, 2, 19, 0, 1),
          'Контрактное предупреждение',
          level: 'warning',
        ),
        HydraHostLogEntry(
          DateTime(2026, 12, 2, 19, 0, 2),
          'Контрактная ошибка',
          level: 'error',
        ),
      ];
      await _pumpHostScreen(tester, server);

      expect(find.text('3 событий'), findsOneWidget);
      expect(find.text('Контрактный успех'), findsOneWidget);
      expect(find.text('Контрактное предупреждение'), findsOneWidget);
      expect(find.text('Контрактная ошибка'), findsOneWidget);
    });
  });

  group('HostScreen terminal and screen capture controls', () {
    late _FakeHydraHostServer server;

    setUp(() {
      server = _FakeHydraHostServer(initiallyRunning: true);
    });

    tearDown(() {
      server.dispose();
    });

    testWidgets(
      'rejects a terminal password shorter than fourteen characters locally',
      (tester) async {
        await _pumpHostScreen(tester, server);
        await _enterText(tester, _terminalPasswordField(), 'short-pass');
        await _tapSwitchFor(tester, 'Разрешить удалённый терминал');

        expect(server.terminalCalls, 0);
        expect(server.remoteTerminalEnabled, isFalse);
        expect(
          find.text(
            'По умолчанию выключен. Включай только на доверенной сети.',
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'enables and disables the terminal after local password validation',
      (tester) async {
        await _pumpHostScreen(tester, server);
        const password = 'A-long-and-unique-master-password!';
        await _enterText(tester, _terminalPasswordField(), password);
        await _tapSwitchFor(tester, 'Разрешить удалённый терминал');

        expect(server.terminalCalls, 1);
        expect(server.lastTerminalEnabled, isTrue);
        expect(server.lastMasterPassword, password);
        expect(server.remoteTerminalEnabled, isTrue);
        expect(
          find.textContaining('Включён до остановки узла'),
          findsOneWidget,
        );

        await _tapSwitchFor(tester, 'Разрешить удалённый терминал');
        expect(server.terminalCalls, 2);
        expect(server.lastTerminalEnabled, isFalse);
        expect(server.remoteTerminalEnabled, isFalse);
        expect(
          find.text(
            'По умолчанию выключен. Включай только на доверенной сети.',
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets('restores terminal UI state when server configuration fails', (
      tester,
    ) async {
      server.terminalError = StateError('simulated terminal failure');
      await _pumpHostScreen(tester, server);
      await _enterText(
        tester,
        _terminalPasswordField(),
        'A-long-and-unique-master-password!',
      );
      await _tapSwitchFor(tester, 'Разрешить удалённый терминал');

      expect(server.terminalCalls, 1);
      expect(server.remoteTerminalEnabled, isFalse);
      expect(
        find.text('По умолчанию выключен. Включай только на доверенной сети.'),
        findsOneWidget,
      );
    });

    testWidgets(
      'enables and disables screen capture through the server contract',
      (tester) async {
        await _pumpHostScreen(tester, server);
        await _tapText(tester, 'РАЗРЕШИТЬ ЗАХВАТ ЭКРАНА');

        expect(server.captureCalls, 1);
        expect(server.captureEnabled, isTrue);
        expect(find.text('ОСТАНОВИТЬ ЗАХВАТ'), findsOneWidget);

        await _tapText(tester, 'ОСТАНОВИТЬ ЗАХВАТ');
        expect(server.captureCalls, 2);
        expect(server.captureEnabled, isFalse);
        expect(find.text('РАЗРЕШИТЬ ЗАХВАТ ЭКРАНА'), findsOneWidget);
      },
    );

    testWidgets('keeps capture disabled when the OS permission is denied', (
      tester,
    ) async {
      server.captureResult = false;
      await _pumpHostScreen(tester, server);
      await _tapText(tester, 'РАЗРЕШИТЬ ЗАХВАТ ЭКРАНА');

      expect(server.captureCalls, 1);
      expect(server.captureEnabled, isFalse);
      expect(find.text('РАЗРЕШИТЬ ЗАХВАТ ЭКРАНА'), findsOneWidget);
    });

    testWidgets('reports a capture failure without enabling capture', (
      tester,
    ) async {
      server.captureError = StateError('simulated capture failure');
      await _pumpHostScreen(tester, server);
      await _tapText(tester, 'РАЗРЕШИТЬ ЗАХВАТ ЭКРАНА');

      expect(server.captureCalls, 1);
      expect(server.captureEnabled, isFalse);
      expect(find.text('РАЗРЕШИТЬ ЗАХВАТ ЭКРАНА'), findsOneWidget);
    });

    testWidgets(
      'copies the active node token through the platform clipboard channel',
      (tester) async {
        await _pumpHostScreen(tester, server);
        await _tapText(tester, 'Скопировать токен');

        expect(clipboardText, 'test-secret-token-1234567890');
      },
    );

    testWidgets('copies access URLs as newline-separated clipboard text', (
      tester,
    ) async {
      await _pumpHostScreen(tester, server);
      await _tapText(tester, 'Скопировать ссылки');

      expect(
        clipboardText,
        'http://192.168.31.10:9090/\nhttp://127.0.0.1:9090/',
      );
    });
  });
}
