import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:black_hydra/screens/remote_tools_screen.dart';
import 'package:black_hydra/services/remote_control_client.dart';
import 'package:black_hydra/services/remote_tools_storage.dart';

class _Wave6WidgetBinding extends AutomatedTestWidgetsFlutterBinding {}

class _MemoryRemoteToolsStorage implements RemoteToolsStorage {
  String? savedHostUrl;
  Map<String, dynamic>? savedFilesCache;
  Map<String, dynamic>? savedRemoteStreamSettings;

  @override
  Future<String?> readLastHostUrl() async => savedHostUrl;

  @override
  Future<Map<String, dynamic>?> readFilesCache() async => savedFilesCache;

  @override
  Future<void> writeLastHostUrl(String origin) async {
    savedHostUrl = origin;
  }

  @override
  Future<void> writeFilesCache(
    String host,
    List<Map<String, dynamic>> files,
  ) async {
    savedFilesCache = <String, dynamic>{
      'host': host,
      'files': files.map((item) => Map<String, dynamic>.from(item)).toList(),
    };
  }

  @override
  Future<Map<String, dynamic>?> readRemoteStreamSettings() async =>
      savedRemoteStreamSettings;

  @override
  Future<void> writeRemoteStreamSettings(Map<String, Object?> settings) async {
    savedRemoteStreamSettings = Map<String, dynamic>.from(settings);
  }
}

class _FakeRemoteToolsClient implements RemoteToolsClient {
  _FakeRemoteToolsClient();

  // Mutable knobs are assigned explicitly by the tests that need them.
  // Keeping defaults on the fields avoids dead optional-parameter warnings.
  bool rejectConnect = false;
  int listFailuresRemaining = 0;
  int connectCount = 0;
  String clipboard = 'Текст с тестового хоста';
  final List<Map<String, dynamic>> commands = <Map<String, dynamic>>[];
  final StreamController<Map<String, dynamic>> _events =
      StreamController<Map<String, dynamic>>.broadcast(sync: true);

  bool _connected = false;
  bool disposed = false;
  String? connectedUrl;
  String? connectedToken;
  final List<Map<String, dynamic>> files = <Map<String, dynamic>>[
    <String, dynamic>{
      'name': 'remote-report.txt',
      'size': 37,
      'modified': '2026-12-02T18:00:00.000Z',
    },
  ];

  @override
  bool get isConnected => _connected;

  @override
  Stream<Map<String, dynamic>> get events => _events.stream;

  void emit(Map<String, dynamic> event) {
    if (!_events.isClosed) _events.add(Map<String, dynamic>.from(event));
  }

  void _record(Map<String, Object?> command) {
    commands.add(Map<String, dynamic>.from(command));
  }

  @override
  Future<void> connect({
    required String serverUrl,
    required String token,
  }) async {
    connectCount++;
    connectedUrl = serverUrl;
    connectedToken = token;
    if (token.trim().length < 32) {
      throw const FormatException('Тестовый токен слишком короткий.');
    }
    if (rejectConnect)
      throw StateError('Fake host rejected the WebSocket handshake.');
    _connected = true;
  }

  @override
  Future<void> dispose() async {
    if (disposed) return;
    disposed = true;
    _connected = false;
    await _events.close();
  }

  @override
  Future<List<Map<String, dynamic>>> listFiles() async {
    if (listFailuresRemaining > 0) {
      listFailuresRemaining--;
      throw HttpException('HTTP 500: simulated file-list failure');
    }
    return files.map((item) => Map<String, dynamic>.from(item)).toList();
  }

  @override
  Future<void> setRemoteClipboard(String text) async {
    _record(<String, Object?>{'type': 'clipboard_set', 'text': text});
    clipboard = text;
  }

  @override
  Future<String> getRemoteClipboard() async {
    _record(const <String, Object?>{'type': 'clipboard_get'});
    return clipboard;
  }

  @override
  Future<Map<String, dynamic>> runMacro(String action) async {
    _record(<String, Object?>{'type': 'macro', 'action': action});
    return <String, dynamic>{'ok': true, 'message': 'Fake macro completed'};
  }

  @override
  Future<void> send(Map<String, Object?> payload) async {
    _record(payload);
  }

  @override
  Future<void> sendAudioFrame(Uint8List frame) async {
    _record(<String, Object?>{
      'type': 'audio_mic_frame',
      'bytes': frame.length,
    });
  }

  @override
  Future<Map<String, dynamic>> clickMouse(String button) async {
    _record(<String, Object?>{'type': 'mouse_click', 'button': button});
    return <String, dynamic>{'ok': true, 'message': 'Fake click acknowledged'};
  }

  @override
  Future<Map<String, dynamic>> sendKey(String key, bool down) async {
    _record(<String, Object?>{'type': 'key', 'key': key, 'down': down});
    return <String, dynamic>{'ok': true};
  }

  @override
  Future<Map<String, dynamic>> sendText(String text) async {
    _record(<String, Object?>{'type': 'text', 'text': text});
    return <String, dynamic>{'ok': true, 'message': 'Fake text acknowledged'};
  }

  @override
  Future<Map<String, dynamic>> applyPhoneResolution({
    required int width,
    required int height,
    required String orientation,
  }) async {
    final command = <String, Object?>{
      'type': 'screen_resolution_apply',
      'width': width,
      'height': height,
      'orientation': orientation,
    };
    _record(command);
    return <String, dynamic>{'ok': true, 'message': 'Fake resolution applied'};
  }

  @override
  Future<Map<String, dynamic>> restoreOriginalResolution() async {
    _record(const <String, Object?>{'type': 'screen_resolution_restore'});
    return <String, dynamic>{'ok': true, 'message': 'Fake resolution restored'};
  }

  @override
  Future<Map<String, dynamic>> runTerminal({
    required String command,
    required String masterPassword,
  }) async {
    _record(<String, Object?>{
      'type': 'terminal_run',
      'command': command,
      'masterPassword': masterPassword,
    });
    emit(<String, dynamic>{
      'type': 'terminal_output',
      'requestId': 'fake-terminal-request',
      'stream': 'stdout',
      'text': 'fake terminal output',
    });
    emit(<String, dynamic>{
      'type': 'terminal_complete',
      'replyTo': 'fake-terminal-request',
      'ok': true,
      'message': 'Fake command completed',
    });
    return <String, dynamic>{'ok': true, 'message': 'Fake command completed'};
  }

  @override
  Future<void> uploadPath(
    String path, {
    String? fileName,
    HydraTransferProgressCallback? onProgress,
    HydraTransferStatusCallback? onStatus,
  }) async {
    _record(<String, Object?>{
      'type': 'upload_path',
      'path': path,
      'fileName': fileName,
    });
  }

  @override
  Future<File> downloadFile(
    String fileName,
    Directory destination, {
    int? expectedSize,
    HydraTransferProgressCallback? onProgress,
    HydraTransferStatusCallback? onStatus,
  }) async {
    _record(<String, Object?>{
      'type': 'download_file',
      'fileName': fileName,
      'expectedSize': expectedSize,
    });
    throw UnsupportedError('Downloads are not part of this UI contract suite.');
  }

  @override
  Future<void> cancelTransfer(String key) async {
    _record(<String, Object?>{'type': 'cancel_transfer', 'key': key});
  }
}

const String _urlFieldLabel = 'URL хоста';
const String _tokenFieldLabel = 'Одноразовый секретный токен';
const String _testToken = 'wave-six-fake-client-token-0123456789-abcdef';
const String _defaultUrl = 'https://example.invalid';
const MethodChannel _hostBridgeTestChannel = MethodChannel('black_hydra/host');

Finder _textFieldWithLabel(String label) => find.byWidgetPredicate(
  (widget) => widget is TextField && widget.decoration?.labelText == label,
);

String _visibleTextSnapshot(WidgetTester tester) => find
    .byType(Text)
    .evaluate()
    .map((element) {
      final widget = element.widget as Text;
      return widget.data ?? widget.textSpan?.toPlainText() ?? '';
    })
    .where((value) => value.isNotEmpty)
    .join(' | ');

Future<void> _pumpSeveral(WidgetTester tester, {int count = 6}) async {
  for (var index = 0; index < count; index++) {
    await tester.pump(const Duration(milliseconds: 35));
  }
}

Future<void> _pumpRemoteScreen(
  WidgetTester tester,
  _FakeRemoteToolsClient client,
  _MemoryRemoteToolsStorage storage,
) async {
  final previousSize = tester.view.physicalSize;
  final previousRatio = tester.view.devicePixelRatio;
  addTearDown(() {
    tester.view.physicalSize = previousSize;
    tester.view.devicePixelRatio = previousRatio;
  });
  tester.view.physicalSize = const Size(1280, 1600);
  tester.view.devicePixelRatio = 1;
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData.dark(),
      home: Scaffold(
        body: RemoteToolsScreen(
          clientFactory: () => client,
          storage: storage,
          enableNativeFileDrop: false,
        ),
      ),
    ),
  );
  // The fake store completes inside the same FakeAsync zone. No plugin,
  // filesystem or socket Future is involved in this widget suite.
  await _pumpSeveral(tester, count: 5);
}

Future<void> _connectToFakeClient(
  WidgetTester tester,
  _FakeRemoteToolsClient client, {
  String url = _defaultUrl,
}) async {
  await tester.enterText(_textFieldWithLabel(_urlFieldLabel), url);
  await tester.enterText(_textFieldWithLabel(_tokenFieldLabel), _testToken);
  await tester.tap(find.text('ПОДКЛЮЧИТЬСЯ'));
  await _pumpSeveral(tester, count: 8);
  expect(client.connectedUrl, url);
  expect(client.connectedToken, _testToken);
  if (client.rejectConnect) {
    expect(client.isConnected, isFalse);
    expect(client.disposed, isTrue);
    expect(find.text('OFFLINE'), findsOneWidget);
  } else {
    expect(
      client.isConnected && !client.disposed,
      isTrue,
      reason:
          'Fake client did not remain connected; disposed=${client.disposed}; visible=${_visibleTextSnapshot(tester)}',
    );
    expect(
      find.text('ONLINE'),
      findsOneWidget,
      reason:
          'RemoteToolsScreen did not render ONLINE; clientConnected=${client.isConnected}; disposed=${client.disposed}; visible=${_visibleTextSnapshot(tester)}',
    );
  }
}

Future<void> _selectTab(WidgetTester tester, String label) async {
  await tester.tap(find.text(label).first);
  await _pumpSeveral(tester, count: 10);
}

void main() {
  _Wave6WidgetBinding();

  late _FakeRemoteToolsClient client;
  late _MemoryRemoteToolsStorage storage;
  // These contracts run on the Linux host (CachyOS). Let Flutter inherit
  // the real host platform instead of mutating the global foundation debug
  // override. testWidgets verifies foundation invariants before package:test
  // executes its outer tearDown hooks.
  setUp(() {
    client = _FakeRemoteToolsClient();
    storage = _MemoryRemoteToolsStorage();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    // RemoteToolsScreen calls HostPlatformBridge.setKeepScreenOn after the
    // fake client's connect Future completes. Reply on the exact native host
    // channel so this widget contract never depends on an installed plugin.
    messenger.setMockMethodCallHandler(_hostBridgeTestChannel, (call) async {
      if (call.method == 'setKeepScreenOn') return null;
      return null;
    });
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') return null;
      return null;
    });
  });

  tearDown(() async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_hostBridgeTestChannel, null);
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    await client.dispose();
  });

  group('RemoteToolsScreen injected-client widget contracts', () {
    testWidgets(
      'screen toolbar keeps zoom/fullscreen/keyboard and omits file attachment',
      (tester) async {
        await _pumpRemoteScreen(tester, client, storage);

        expect(find.text('1.0×'), findsOneWidget);
        expect(find.byTooltip('На весь экран'), findsOneWidget);
        expect(find.byTooltip('Клавиатура ПК'), findsOneWidget);
        expect(find.byTooltip('Отправить файл на HOST'), findsNothing);
      },
    );

    testWidgets(
      'connects with a token, lists files and persists only the host origin',
      (tester) async {
        await _pumpRemoteScreen(tester, client, storage);
        const origin = 'https://example.invalid';
        const decoratedUrl = '$origin/ignored/path?token=DO_NOT_STORE#fragment';
        await _connectToFakeClient(tester, client, url: decoratedUrl);

        expect(find.text('ONLINE'), findsOneWidget);
        expect(client.isConnected, isTrue);
        final liveStart = client.commands.singleWhere(
          (message) => message['type'] == 'webrtc_start',
        );
        expect(liveStart['preset'], 'smooth');
        expect(liveStart['cursorMode'], 'metadata');
        expect(
          client.commands.where((message) => message['type'] != 'webrtc_start'),
          isEmpty,
        );
        expect(storage.savedHostUrl, origin);
        expect(storage.savedHostUrl, isNot(contains('DO_NOT_STORE')));
        expect(storage.savedHostUrl, isNot(contains('fragment')));
        expect(storage.savedFilesCache?['host'], origin);
        expect(
          (storage.savedFilesCache?['files'] as List).single['name'],
          'remote-report.txt',
        );

        await _selectTab(tester, 'Файлы');
        expect(find.text('remote-report.txt'), findsOneWidget);
      },
    );

    testWidgets(
      'refuses a connection rejected by the fake host and stays offline',
      (tester) async {
        client.rejectConnect = true;
        await _pumpRemoteScreen(tester, client, storage);
        await _connectToFakeClient(tester, client);

        expect(find.text('OFFLINE'), findsOneWidget);
        expect(find.textContaining('Ошибка подключения:'), findsOneWidget);
        expect(client.disposed, isTrue);
      },
    );

    testWidgets('file list refresh recovers after a client HTTP error', (
      tester,
    ) async {
      client.listFailuresRemaining = 1;
      await _pumpRemoteScreen(tester, client, storage);
      await _connectToFakeClient(tester, client);
      await _selectTab(tester, 'Файлы');
      expect(find.textContaining('Список пока не получен'), findsOneWidget);

      await tester.tap(find.byTooltip('Обновить'));
      await _pumpSeveral(tester, count: 8);
      expect(find.text('remote-report.txt'), findsOneWidget);
      expect(
        client.commands.where((message) => message['type'] != 'webrtc_start'),
        isEmpty,
      );
    });

    testWidgets(
      'batches telemetry and host events before updating the dashboard',
      (tester) async {
        await _pumpRemoteScreen(tester, client, storage);
        await _connectToFakeClient(tester, client);

        client.emit(<String, dynamic>{
          'type': 'telemetry',
          'hostName': 'wave6-linux-host',
          'os': 'Linux',
          'cpuPercent': 42.0,
          'cpuTemperatureC': 53.0,
          'ramUsedGb': 4.0,
          'ramFreeGb': 12.0,
          'activeSessions': 1,
          'channelOnline': true,
        });
        client.emit(<String, dynamic>{
          'type': 'host_notice',
          'message': 'fake notice event',
        });
        await tester.pump(const Duration(milliseconds: 160));

        expect(find.text('wave6-linux-host'), findsOneWidget);
        await tester.tap(find.text('wave6-linux-host'));
        await tester.pump();
        expect(find.text('CPU: 42%'), findsOneWidget);
        final notice = find.textContaining('host_notice: fake notice event');
        final remotePanelScrollable = find
            .descendant(
              of: find.byKey(
                const ValueKey<String>('remote-tools-remote-panel-scroll'),
              ),
              matching: find.byType(Scrollable),
            )
            .first;
        await tester.scrollUntilVisible(
          notice,
          220,
          scrollable: remotePanelScrollable,
        );
        expect(notice, findsOneWidget);
      },
    );

    testWidgets('host connection_closed event triggers reconnect and restarts LIVE', (
      tester,
    ) async {
      await _pumpRemoteScreen(tester, client, storage);
      await _connectToFakeClient(tester, client);
      final initialConnectCount = client.connectCount;
      final initialLiveStarts = client.commands
          .where((message) => message['type'] == 'webrtc_start')
          .length;

      client.emit(<String, dynamic>{'type': 'connection_closed'});
      await tester.pump(const Duration(milliseconds: 160));
      expect(find.text('OFFLINE'), findsOneWidget);

      await tester.pump(const Duration(seconds: 1));
      await _pumpSeveral(tester, count: 8);
      expect(client.connectCount, initialConnectCount + 1);
      expect(find.text('ONLINE'), findsOneWidget);
      expect(
        client.commands.where((message) => message['type'] == 'webrtc_start'),
        hasLength(initialLiveStarts + 1),
      );
    });

    testWidgets(
      'initial LIVE failure retries even before the first WebRTC frame',
      (tester) async {
        await _pumpRemoteScreen(tester, client, storage);
        await _connectToFakeClient(tester, client);
        final initialStarts = client.commands
            .where((message) => message['type'] == 'webrtc_start')
            .length;
        expect(initialStarts, 1);

        client.emit(<String, dynamic>{
          'type': 'error',
          'event': 'webrtc_start',
          'message': 'Simulated first ICE/capture failure',
        });
        await tester.pump();
        await tester.pump(const Duration(seconds: 2));
        await _pumpSeveral(tester, count: 6);

        expect(
          client.commands.where((message) => message['type'] == 'webrtc_start'),
          hasLength(initialStarts + 1),
        );
      },
    );

    testWidgets(
      'clipboard send and read dispatch through the injected client',
      (tester) async {
        await _pumpRemoteScreen(tester, client, storage);
        await _connectToFakeClient(tester, client);
        await _selectTab(tester, 'Буфер');

        await tester.enterText(
          _textFieldWithLabel('Текст буфера'),
          'Привет, BLACK HYDRA!',
        );
        await tester.tap(find.text('ОТПРАВИТЬ НА ПК'));
        await _pumpSeveral(tester, count: 4);
        final sent = client.commands.firstWhere(
          (message) => message['type'] == 'clipboard_set',
        );
        expect(sent['text'], 'Привет, BLACK HYDRA!');

        client.clipboard = 'Ответ с тестового хоста';
        await tester.tap(find.text('ЗАБРАТЬ С ПК'));
        await _pumpSeveral(tester, count: 5);
        expect(
          tester
              .widget<TextField>(_textFieldWithLabel('Текст буфера'))
              .controller
              ?.text,
          'Ответ с тестового хоста',
        );
      },
    );

    testWidgets('quick action sends only the selected macro name', (
      tester,
    ) async {
      await _pumpRemoteScreen(tester, client, storage);
      await _connectToFakeClient(tester, client);

      await tester.tap(find.text('Свернуть все окна'));
      await _pumpSeveral(tester, count: 4);
      final command = client.commands.singleWhere(
        (message) => message['type'] == 'macro',
      );
      expect(command['action'], 'show_desktop');
      expect(command.keys.toSet(), {'type', 'action'});
    });

    testWidgets(
      'terminal validates locally then sends the command through the client',
      (tester) async {
        await _pumpRemoteScreen(tester, client, storage);
        await _connectToFakeClient(tester, client);
        await _selectTab(tester, 'Терминал');

        // Find and tap the actual button, not only its descendant Text.
        // A non-null callback proves the connected UI enables the action.
        final submitButton = find.widgetWithText(
          FilledButton,
          'ВЫПОЛНИТЬ КОМАНДУ',
        );
        expect(submitButton, findsOneWidget);
        await tester.ensureVisible(submitButton);
        expect(
          tester.widget<FilledButton>(submitButton).onPressed,
          isNotNull,
          reason:
              'Terminal action should be enabled after the fake host connects.',
        );
        await tester.tap(submitButton);
        await _pumpSeveral(tester, count: 8);
        // Empty command must be rejected locally. The contract is that no
        // terminal_run request reaches the client; transient SnackBar timing
        // is deliberately not part of this transport/widget contract.
        expect(
          client.commands.where((m) => m['type'] == 'terminal_run'),
          isEmpty,
        );

        // Dismiss the first validation SnackBar before checking the second;
        // otherwise ScaffoldMessenger queues the next message behind it.
        ScaffoldMessenger.of(tester.element(find.byType(RemoteToolsScreen)))
            .hideCurrentSnackBar();
        await _pumpSeveral(tester, count: 10);

        final commandField = _textFieldWithLabel('Команда для хоста');
        await tester.ensureVisible(commandField);
        await tester.enterText(commandField, 'printf wave6');
        final passwordField = _textFieldWithLabel('Мастер-пароль терминала');
        await tester.ensureVisible(passwordField);
        await tester.enterText(passwordField, 'short');
        await tester.ensureVisible(submitButton);
        await tester.tap(submitButton);
        await _pumpSeveral(tester, count: 8);
        // A too-short password must also be rejected before the client call.
        expect(
          client.commands.where((m) => m['type'] == 'terminal_run'),
          isEmpty,
        );

        ScaffoldMessenger.of(tester.element(find.byType(RemoteToolsScreen)))
            .hideCurrentSnackBar();
        await _pumpSeveral(tester, count: 10);

        await tester.ensureVisible(passwordField);
        await tester.enterText(passwordField, 'valid-master-password-123');
        await tester.ensureVisible(submitButton);
        await tester.tap(submitButton);
        await tester.pump(const Duration(milliseconds: 160));
        final command = client.commands.singleWhere(
          (message) => message['type'] == 'terminal_run',
        );
        expect(command['command'], 'printf wave6');
        expect(command['masterPassword'], 'valid-master-password-123');
        expect(
          find.textContaining('[stdout] fake terminal output'),
          findsOneWidget,
        );
        expect(find.textContaining('Fake command completed'), findsOneWidget);
      },
    );

    testWidgets('keyboard releases a latched modifier after a special key', (
      tester,
    ) async {
      await _pumpRemoteScreen(tester, client, storage);
      await _connectToFakeClient(tester, client);
      await _selectTab(tester, 'Клавиатура');

      await tester.tap(find.text('Ctrl').first);
      await _pumpSeveral(tester, count: 3);
      expect(find.textContaining('Активно: Ctrl'), findsOneWidget);
      await tester.tap(find.text('Esc').first);
      await _pumpSeveral(tester, count: 5);

      final keys = client.commands
          .where((message) => message['type'] == 'key')
          .map((message) => '${message['key']}:${message['down']}')
          .toList();
      expect(keys, <String>[
        'Ctrl:true',
        'Esc:true',
        'Esc:false',
        'Ctrl:false',
      ]);
      expect(find.textContaining('Активно: Ctrl'), findsNothing);
    });

    testWidgets('keyboard text is sent as UTF-8 through the client contract', (
      tester,
    ) async {
      await _pumpRemoteScreen(tester, client, storage);
      await _connectToFakeClient(tester, client);
      await _selectTab(tester, 'Клавиатура');

      final editor = find.byWidgetPredicate(
        (widget) =>
            widget is TextField &&
            widget.decoration?.hintText ==
                'Нажми здесь — откроется клавиатура телефона',
      );
      await tester.enterText(editor, 'Русский текст 123');
      await tester.tap(find.byTooltip('Отправить текст на ПК'));
      await _pumpSeveral(tester, count: 4);

      final command = client.commands.singleWhere(
        (message) => message['type'] == 'text',
      );
      expect(command['text'], 'Русский текст 123');
    });

    testWidgets(
      'LIVE auto-starts even when legacy settings disabled it and keeps cursor separate',
      (tester) async {
        storage.savedRemoteStreamSettings = <String, dynamic>{
          'profile': 'economical',
          'autoStartLive': false,
          'embedCursorInVideo': true,
        };
        await _pumpRemoteScreen(tester, client, storage);
        await _connectToFakeClient(tester, client);

        await _pumpSeveral(tester, count: 6);
        final start = client.commands.singleWhere(
          (message) => message['type'] == 'webrtc_start',
        );
        expect(start['preset'], 'economical');
        expect(start['cursorMode'], 'metadata');
        expect(
          client.commands.where((message) => message['type'] == 'webrtc_start'),
          hasLength(1),
        );
      },
    );

    testWidgets('screen resolution actions are sent to the connected client', (
      tester,
    ) async {
      await _pumpRemoteScreen(tester, client, storage);
      await _connectToFakeClient(tester, client);

      final applyButton = find.text('Подогнать экран ПК');
      await tester.ensureVisible(applyButton);
      await tester.pumpAndSettle();
      await tester.tap(applyButton);
      await _pumpSeveral(tester, count: 4);
      final apply = client.commands.singleWhere(
        (message) => message['type'] == 'screen_resolution_apply',
      );
      expect(apply['width'], greaterThan(0));
      expect(apply['height'], greaterThan(0));
      expect(apply['orientation'], anyOf('portrait', 'landscape'));

      final restoreButton = find.text('Восстановить');
      await tester.ensureVisible(restoreButton);
      await tester.pumpAndSettle();
      await tester.tap(restoreButton);
      await _pumpSeveral(tester, count: 4);
      expect(
        client.commands.any(
          (message) => message['type'] == 'screen_resolution_restore',
        ),
        isTrue,
      );
    });

    testWidgets('direct screen tap maps coordinates and sends a left click', (
      tester,
    ) async {
      await _pumpRemoteScreen(tester, client, storage);
      await _connectToFakeClient(tester, client);
      await tester.tap(find.text('Direct'));
      await tester.pump();

      final surface = find.byWidgetPredicate(
        (widget) =>
            widget is Listener &&
            widget.onPointerDown != null &&
            widget.onPointerMove != null &&
            widget.onPointerUp != null,
      );
      expect(surface, findsOneWidget);
      await tester.tap(surface);
      await _pumpSeveral(tester, count: 4);
      final click = client.commands.firstWhere(
        (message) => message['type'] == 'mouse_click_absolute',
      );
      expect(click['x'], isA<int>());
      expect(click['y'], isA<int>());
      expect(click['button'], 'left');
      expect(
        client.commands.any((message) => message['type'] == 'mouse_click'),
        isFalse,
      );
    });

    testWidgets(
      'embedded cursor mode never paints a second metadata overlay',
      (tester) async {
        storage.savedRemoteStreamSettings = <String, dynamic>{
          'embedCursorInVideo': true,
        };
        await _pumpRemoteScreen(tester, client, storage);
        await _connectToFakeClient(tester, client);
        client.emit(<String, dynamic>{
          'type': 'webrtc_offer',
          'cursorMode': 'embedded',
        });
        await _pumpSeveral(tester, count: 2);

        client.emit(<String, dynamic>{
          'type': 'cursor',
          'cursorId': 7,
          'x': 220,
          'y': 110,
          'frameWidth': 1280,
          'frameHeight': 720,
          'hotspotX': 0,
          'hotspotY': 0,
          'visible': true,
          'width': 2,
          'height': 2,
          'rgbaBase64': base64Encode(<int>[
            255, 255, 255, 255,
            255, 255, 255, 255,
            255, 255, 255, 255,
            255, 255, 255, 255,
          ]),
        });
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 80));
        });
        await _pumpSeveral(tester, count: 3);

        expect(find.byKey(const ValueKey<String>('remote-cursor-overlay')), findsNothing);
        expect(find.byType(RawImage), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'PipeWire cursor bitmap renders in its own overlay and reuses cached shape',
      (tester) async {
        storage.savedRemoteStreamSettings = <String, dynamic>{
          'embedCursorInVideo': false,
        };
        await _pumpRemoteScreen(tester, client, storage);
        await _connectToFakeClient(tester, client);

        client.emit(<String, dynamic>{
          'type': 'cursor',
          'cursorId': 3,
          'x': 220,
          'y': 110,
          'frameWidth': 1280,
          'frameHeight': 720,
          'hotspotX': 0,
          'hotspotY': 0,
          'visible': true,
          'width': 2,
          'height': 2,
          'rgbaBase64': base64Encode(<int>[
            255, 255, 255, 255,
            255, 255, 255, 255,
            255, 255, 255, 255,
            255, 255, 255, 255,
          ]),
        });
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 100));
        });
        await _pumpSeveral(tester, count: 3);
        expect(find.byKey(const ValueKey<String>('remote-cursor-overlay')), findsOneWidget);
        expect(find.byType(RawImage), findsOneWidget);
        expect(tester.takeException(), isNull);

        // A position-only update has zero bitmap dimensions and must retain
        // the cursor image that arrived in the previous metadata event.
        client.emit(<String, dynamic>{
          'type': 'cursor',
          'cursorId': 3,
          'x': 260,
          'y': 140,
          'frameWidth': 1280,
          'frameHeight': 720,
          'hotspotX': 0,
          'hotspotY': 0,
          'visible': true,
          'width': 0,
          'height': 0,
        });
        await _pumpSeveral(tester, count: 3);
        expect(find.byType(RawImage), findsOneWidget);
        expect(tester.takeException(), isNull);

        client.emit(<String, dynamic>{
          'type': 'cursor',
          'cursorId': 3,
          'visible': false,
          'width': 0,
          'height': 0,
        });
        await _pumpSeveral(tester, count: 3);
        expect(find.byType(RawImage), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Direct falls back to relative EIS pointer when absolute is not available',
      (tester) async {
        await _pumpRemoteScreen(tester, client, storage);
        await _connectToFakeClient(tester, client);
        client.emit(<String, dynamic>{
          'type': 'telemetry',
          'remoteDesktopInputSupported': true,
          'remoteDesktopInputActive': true,
          'remoteDesktopInputCapabilities': 163,
          'remoteDesktopInputError': '',
        });
        await _pumpSeveral(tester, count: 4);
        await tester.tap(find.text('Direct'));
        await tester.pump();

        final surface = find.byWidgetPredicate(
          (widget) =>
              widget is Listener &&
              widget.onPointerDown != null &&
              widget.onPointerMove != null &&
              widget.onPointerUp != null,
        );
        final gesture = await tester.startGesture(tester.getCenter(surface));
        await gesture.moveBy(const Offset(20, 10));
        await tester.pump(const Duration(milliseconds: 60));
        await gesture.up();
        await _pumpSeveral(tester, count: 4);

        expect(
          client.commands.any((message) => message['type'] == 'mouse_move'),
          isTrue,
        );
        expect(
          client.commands.any((message) => message['type'] == 'mouse_move_absolute'),
          isFalse,
        );
        await tester.tap(surface);
        await _pumpSeveral(tester, count: 4);
        expect(
          client.commands.any((message) => message['type'] == 'mouse_click'),
          isTrue,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Direct prefers EIS touch even when absolute mouse is available',
      (tester) async {
        await _pumpRemoteScreen(tester, client, storage);
        await _connectToFakeClient(tester, client);
        client.emit(<String, dynamic>{
          'type': 'telemetry',
          'remoteDesktopInputSupported': true,
          'remoteDesktopInputActive': true,
          'remoteDesktopInputCapabilities': 103, // Keyboard, touch, absolute pointer and button.
          'remoteDesktopInputError': '',
        });
        await _pumpSeveral(tester, count: 4);
        await tester.tap(find.text('Direct'));
        await tester.pump();

        final surface = find.byWidgetPredicate(
          (widget) =>
              widget is Listener &&
              widget.onPointerDown != null &&
              widget.onPointerMove != null &&
              widget.onPointerUp != null,
        );
        await tester.tap(surface);
        await _pumpSeveral(tester, count: 4);
        final gesture = client.commands.firstWhere(
          (message) => message['type'] == 'gesture',
        );
        expect(gesture['action'], 'tap');
        expect(gesture['x'], isA<double>());
        expect(gesture['y'], isA<double>());
        expect(
          client.commands.any((message) => message['type'] == 'mouse_move_absolute'),
          isFalse,
        );
        expect(
          client.commands.any((message) => message['type'] == 'mouse_click_absolute'),
          isFalse,
        );
        expect(
          client.commands.any((message) => message['type'] == 'mouse_click'),
          isFalse,
        );
        final starts = client.commands
            .where((message) => message['type'] == 'webrtc_start')
            .toList();
        expect(starts.last['cursorMode'], 'hidden');
        expect(
          client.commands.any((message) => message['type'] == 'webrtc_stop'),
          isTrue,
        );
        expect(
          find.byKey(const ValueKey<String>('remote-cursor-overlay')),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'trackpad move is throttled and emits relative pointer deltas',
      (tester) async {
        await _pumpRemoteScreen(tester, client, storage);
        await _connectToFakeClient(tester, client);
        await tester.tap(find.text('Trackpad'));
        await tester.pump();

        final surface = find.byWidgetPredicate(
          (widget) =>
              widget is Listener &&
              widget.onPointerDown != null &&
              widget.onPointerMove != null &&
              widget.onPointerUp != null,
        );
        final gesture = await tester.startGesture(tester.getCenter(surface));
        await gesture.moveBy(const Offset(20, 10));
        await tester.pump(const Duration(milliseconds: 50));
        await gesture.up();
        await _pumpSeveral(tester, count: 3);
        final move = client.commands.firstWhere(
          (message) => message['type'] == 'mouse_move',
        );

        expect(move['dx'], 44);
        expect(move['dy'], 22);
        final surfaceSize = tester.getSize(surface);
        expect(
          move['normalizedDx'],
          (44 / surfaceSize.width * 1000000)
              .round()
              .clamp(-1000000, 1000000),
        );
        expect(
          move['normalizedDy'],
          (22 / surfaceSize.height * 1000000)
              .round()
              .clamp(-1000000, 1000000),
        );
      },
    );

    testWidgets('two-finger trackpad movement is translated into scroll', (
      tester,
    ) async {
      await _pumpRemoteScreen(tester, client, storage);
      await _connectToFakeClient(tester, client);
      await tester.tap(find.text('Trackpad'));
      await tester.pump();

      final surface = find.byWidgetPredicate(
        (widget) =>
            widget is Listener &&
            widget.onPointerDown != null &&
            widget.onPointerMove != null &&
            widget.onPointerUp != null,
      );
      final center = tester.getCenter(surface);
      final first = await tester.startGesture(center, pointer: 11);
      final second = await tester.startGesture(
        center + const Offset(30, 0),
        pointer: 12,
      );
      await first.moveBy(const Offset(0, 20));
      await second.moveBy(const Offset(0, 20));
      await tester.pump(const Duration(milliseconds: 50));
      await first.up();
      await second.up();
      await _pumpSeveral(tester, count: 3);

      final scroll = client.commands.firstWhere(
        (message) => message['type'] == 'mouse_scroll',
      );
      expect(scroll['deltaY'], lessThan(0));
    });
  });
}
