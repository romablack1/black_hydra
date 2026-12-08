import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:black_hydra/models/connection_profile.dart';
import 'package:black_hydra/screens/game_screen.dart';
import 'package:black_hydra/screens/mirror_screen.dart';
import 'package:black_hydra/screens/session_screen.dart';

ConnectionProfile _profile({
  String name = 'Домашний ПК',
  String serverUrl = 'guac.example.test',
  int port = 443,
  bool forwardTokenAsQuery = false,
}) {
  return ConnectionProfile(
    id: 'test-profile',
    name: name,
    serverUrl: serverUrl,
    port: port,
    forwardTokenAsQuery: forwardTokenAsQuery,
  );
}

Future<void> _pumpScreen(WidgetTester tester, Widget screen) async {
  await tester.pumpWidget(MaterialApp(home: screen));
}

Future<void> _tapAndShowSnackBar(WidgetTester tester, Finder target) async {
  final listView = find.byType(ListView);
  final listScrollable = find
      .descendant(of: listView, matching: find.byType(Scrollable))
      .first;

  await tester.scrollUntilVisible(target, 250, scrollable: listScrollable);
  await tester.pumpAndSettle();

  final button = find.ancestor(
    of: target,
    matching: find.byWidgetPredicate(
      (widget) =>
          widget is FilledButton ||
          widget is OutlinedButton ||
          widget is TextButton,
    ),
  );
  expect(button, findsOneWidget);

  await tester.ensureVisible(button);
  await tester.pumpAndSettle();
  await tester.tap(button);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

Future<void> _runWithTargetPlatform(
  TargetPlatform platform,
  Future<void> Function() body,
) async {
  final previous = debugDefaultTargetPlatformOverride;
  debugDefaultTargetPlatformOverride = platform;
  try {
    await body();
  } finally {
    debugDefaultTargetPlatformOverride = previous;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SessionScreen desktop fallback', () {
    testWidgets('shows the Guacamole address and external-browser action', (
      tester,
    ) async {
      await _runWithTargetPlatform(TargetPlatform.linux, () async {
        final profile = _profile(name: 'Рабочий компьютер');

        await _pumpScreen(tester, SessionScreen(profile: profile));

        expect(find.text('Рабочий компьютер'), findsOneWidget);
        expect(find.text('Guacamole откроется в браузере'), findsOneWidget);
        expect(find.text(profile.guacamoleUri().toString()), findsOneWidget);
        expect(find.text('Открыть удалённый рабочий стол'), findsOneWidget);
      });
    });

    testWidgets('renders the explicitly enabled portal token in the URL', (
      tester,
    ) async {
      await _runWithTargetPlatform(TargetPlatform.linux, () async {
        final profile = _profile(
          serverUrl: 'https://guac.example.test',
          port: 8443,
          forwardTokenAsQuery: true,
        );

        await _pumpScreen(
          tester,
          SessionScreen(profile: profile, token: 'test-token'),
        );

        final expected = profile.guacamoleUri(token: 'test-token').toString();
        expect(find.text(expected), findsOneWidget);
        expect(expected, contains('token=test-token'));
      });
    });
  });

  group('GameScreen validation and quality selection', () {
    testWidgets('Moonlight refuses to launch when host is empty', (
      tester,
    ) async {
      await _pumpScreen(tester, const GameScreen());

      await _tapAndShowSnackBar(tester, find.text('Открыть Moonlight'));

      expect(
        find.text('Сначала введи корректный адрес домашнего хоста.'),
        findsOneWidget,
      );
    });

    testWidgets('Sunshine panel requires a host address', (tester) async {
      await _pumpScreen(tester, const GameScreen());

      await _tapAndShowSnackBar(
        tester,
        find.text('Открыть панель Sunshine · 47990'),
      );

      expect(find.text('Укажи адрес домашнего ПК.'), findsOneWidget);
    });

    testWidgets('Sunshine panel rejects an invalid host authority', (
      tester,
    ) async {
      await _pumpScreen(tester, const GameScreen());
      await tester.enterText(
        find.byType(TextField).first,
        'https:///missing-host',
      );

      await _tapAndShowSnackBar(
        tester,
        find.text('Открыть панель Sunshine · 47990'),
      );

      expect(find.text('Проверь адрес хоста.'), findsOneWidget);
    });

    testWidgets('Sunshine panel validates port bounds before launching', (
      tester,
    ) async {
      await _pumpScreen(tester, const GameScreen());
      await tester.enterText(find.byType(TextField).first, '192.168.1.50');
      await tester.enterText(find.byType(TextField).at(1), '65536');

      await _tapAndShowSnackBar(
        tester,
        find.text('Открыть панель Sunshine · 47990'),
      );

      expect(
        find.text('Порт панели должен быть от 1 до 65535.'),
        findsOneWidget,
      );
    });

    testWidgets('quality selection updates the manual bitrate hint', (
      tester,
    ) async {
      await _pumpScreen(tester, const GameScreen());

      final scrollable = find.byType(Scrollable).first;
      final balancedHint = find.textContaining('около 8 Мбит/с');

      await tester.scrollUntilVisible(
        balancedHint,
        250,
        scrollable: scrollable,
      );
      expect(balancedHint, findsOneWidget);

      final smoothOption = find.text('Плавно');
      await tester.scrollUntilVisible(
        smoothOption,
        250,
        scrollable: scrollable,
      );
      await tester.tap(smoothOption);
      await tester.pump();

      final smoothHint = find.textContaining('около 15 Мбит/с');
      await tester.scrollUntilVisible(smoothHint, 250, scrollable: scrollable);
      expect(smoothHint, findsOneWidget);
    });
  });

  group('MirrorScreen command configuration', () {
    testWidgets('shows the default USB scrcpy command', (tester) async {
      await _pumpScreen(tester, const MirrorScreen(autoDiscover: false));
      final command = find.byKey(
        const ValueKey<String>('mirror-scrcpy-command'),
      );
      await tester.scrollUntilVisible(
        command,
        240,
        scrollable: find.byType(Scrollable).first,
      );

      expect(
        tester.widget<SelectableText>(command).data,
        'scrcpy --max-size=1280 --video-bit-rate=4M --max-fps=30',
      );
      expect(find.text('Частота кадров: 30 FPS'), findsOneWidget);
    });

    testWidgets('IP address is added to the displayed command', (tester) async {
      await _pumpScreen(tester, const MirrorScreen(autoDiscover: false));
      final address = find.byKey(
        const ValueKey<String>('mirror-connect-address'),
      );
      await tester.scrollUntilVisible(
        address,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.enterText(address, ' 192.168.1.25 ');
      await tester.pump();

      final command = find.byKey(
        const ValueKey<String>('mirror-scrcpy-command'),
      );
      await tester.scrollUntilVisible(
        command,
        240,
        scrollable: find.byType(Scrollable).first,
      );
      expect(
        tester.widget<SelectableText>(command).data,
        'scrcpy --tcpip=192.168.1.25 --max-size=1280 --video-bit-rate=4M --max-fps=30',
      );
    });

    testWidgets('FPS selection updates the command and visible setting', (
      tester,
    ) async {
      await _pumpScreen(tester, const MirrorScreen(autoDiscover: false));
      final fpsOption = find.descendant(
        of: find.byKey(const ValueKey<String>('mirror-fps-selector')),
        matching: find.text('60'),
      );
      await tester.scrollUntilVisible(
        fpsOption,
        220,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(fpsOption);
      await tester.pumpAndSettle();
      expect(fpsOption.hitTestable(), findsOneWidget);
      await tester.tap(fpsOption);
      await tester.pumpAndSettle();

      final selectedFps = tester.widget<SegmentedButton<int>>(
        find.byKey(const ValueKey<String>('mirror-fps-selector')),
      );
      expect(selectedFps.selected, <int>{60});
      expect(find.text('Частота кадров: 60 FPS'), findsOneWidget);
      final command = find.byKey(
        const ValueKey<String>('mirror-scrcpy-command'),
      );
      await tester.scrollUntilVisible(
        command,
        240,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(command);
      await tester.pumpAndSettle();
      expect(
        tester.widget<SelectableText>(command).data,
        'scrcpy --max-size=1280 --video-bit-rate=4M --max-fps=60',
      );
    });
  });
}
