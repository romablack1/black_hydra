import 'dart:io';

import 'package:black_hydra/screens/remote_tools_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

class _TestPathProviderPlatform extends PathProviderPlatform {
  _TestPathProviderPlatform(this.supportPath);
  final String supportPath;

  @override
  Future<String?> getApplicationSupportPath() async => supportPath;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory supportDirectory;
  late PathProviderPlatform previousPathProvider;

  setUp(() async {
    supportDirectory = await Directory.systemTemp.createTemp(
      'black-hydra-remote-tools-contract-',
    );
    previousPathProvider = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _TestPathProviderPlatform(
      supportDirectory.path,
    );
  });

  tearDown(() async {
    PathProviderPlatform.instance = previousPathProvider;
    if (await supportDirectory.exists()) {
      await supportDirectory.delete(recursive: true);
    }
  });

  Future<void> pumpTools(WidgetTester tester) async {
    final viewport = tester.view.physicalSize;
    if (viewport.width > viewport.height && viewport.height >= 600) {
      final previousRatio = tester.view.devicePixelRatio;
      addTearDown(() {
        tester.view.physicalSize = viewport;
        tester.view.devicePixelRatio = previousRatio;
      });
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1.0;
    }
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: RemoteToolsScreen(enableNativeFileDrop: false))),
    );
    await tester.pumpAndSettle();
  }

  Finder _field(String label) => find.byWidgetPredicate(
    (widget) => widget is TextField && widget.decoration?.labelText == label,
  );

  Future<void> _openTab(WidgetTester tester, String label) async {
    // Select the real DefaultTabController directly. This avoids hit-testing
    // clipped/scrollable labels and avoids pumpAndSettle while an offstage
    // tab contains an indeterminate progress indicator.
    const labels = <String>[
      'Экран',
      'Файлы',
      'Буфер',
      'Терминал',
      'Клавиатура',
    ];
    final index = labels.indexOf(label);
    if (index < 0) {
      throw ArgumentError.value(label, 'label', 'Unknown RemoteTools tab');
    }
    final tabBar = find.byType(TabBar);
    expect(tabBar, findsOneWidget);
    final controller = DefaultTabController.of(tester.element(tabBar));
    controller.animateTo(index, duration: Duration.zero);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1));
  }

  group('RemoteToolsScreen offline UI, navigation and input contracts', () {
    testWidgets('renders offline state and default host connection fields', (
      tester,
    ) async {
      await pumpTools(tester);

      expect(find.text('Подключение к узлу'), findsOneWidget);
      expect(find.text('OFFLINE'), findsOneWidget);
      expect(
        tester.widget<TextField>(_field('URL хоста')).controller!.text,
        'https://example.invalid',
      );
      expect(find.byType(TextField), findsAtLeastNWidgets(2));
      expect(find.text('ПОДКЛЮЧИТЬСЯ'), findsOneWidget);
    });

    testWidgets('landscape workspace has no obsolete exit-to-dashboard action', (
      tester,
    ) async {
      final originalSize = tester.view.physicalSize;
      final originalRatio = tester.view.devicePixelRatio;
      addTearDown(() {
        tester.view.physicalSize = originalSize;
        tester.view.devicePixelRatio = originalRatio;
      });
      tester.view.physicalSize = const Size(800, 400);
      tester.view.devicePixelRatio = 1.0;

      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: RemoteToolsScreen(enableNativeFileDrop: false))),
      );
      await tester.pumpAndSettle();

      expect(find.byTooltip('Выйти из пульта'), findsNothing);
      expect(find.byTooltip('Настройки соединения'), findsOneWidget);
    });

    testWidgets('Escape is not consumed as a hidden page-navigation command', (
      tester,
    ) async {
      final originalSize = tester.view.physicalSize;
      final originalRatio = tester.view.devicePixelRatio;
      addTearDown(() {
        tester.view.physicalSize = originalSize;
        tester.view.devicePixelRatio = originalRatio;
      });
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1.0;

      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: RemoteToolsScreen(enableNativeFileDrop: false))),
      );
      await tester.pumpAndSettle();

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();

      expect(find.text('Подключение к узлу'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('uses Trackpad by default and exposes a 50x zoomable viewer', (
      tester,
    ) async {
      await pumpTools(tester);

      final controls = tester.widget<SegmentedButton<bool>>(
        find.byType(SegmentedButton<bool>).first,
      );
      expect(controls.selected, {true});
      final viewer = tester.widget<InteractiveViewer>(
        find.byType(InteractiveViewer).first,
      );
      expect(viewer.minScale, 1.0);
      expect(viewer.maxScale, 50.0);
    });

    testWidgets('zoom reset restores the remote screen to 100%', (
      tester,
    ) async {
      await pumpTools(tester);

      final viewer = tester.widget<InteractiveViewer>(
        find.byType(InteractiveViewer).first,
      );
      final controller = viewer.transformationController!;
      final resetButton = find.byKey(
        const ValueKey<String>('remote-tools-screen-zoom-reset'),
      );
      expect(resetButton, findsNothing);

      controller.value = Matrix4.diagonal3Values(4.0, 4.0, 1.0);
      await tester.pump();
      expect(controller.value.getMaxScaleOnAxis(), 4.0);

      final visibleResetButton = find.byKey(
        const ValueKey<String>('remote-tools-screen-zoom-reset'),
      );
      expect(visibleResetButton, findsOneWidget);
      // The pill is only shown after the viewer has been zoomed.
      await tester.ensureVisible(visibleResetButton);
      await tester.pumpAndSettle();
      await tester.tap(visibleResetButton);
      await tester.pump();
      expect(controller.value.getMaxScaleOnAxis(), 1.0);
      await tester.pump();
      expect(find.byKey(
        const ValueKey<String>('remote-tools-screen-zoom-reset'),
      ), findsNothing);
    });

    testWidgets(
      'landscape mode hides tool tabs and lays out without overflow',
      (tester) async {
        final originalSize = tester.view.physicalSize;
        final originalRatio = tester.view.devicePixelRatio;
        addTearDown(() {
          tester.view.physicalSize = originalSize;
          tester.view.devicePixelRatio = originalRatio;
        });
        tester.view.physicalSize = const Size(800, 400);
        tester.view.devicePixelRatio = 1.0;

        await pumpTools(tester);

        expect(find.byType(TabBar), findsNothing);
        expect(find.byType(InteractiveViewer), findsOneWidget);
        expect(find.text('HOST OFFLINE'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('renders five workspace tabs and the screen waiting state', (
      tester,
    ) async {
      await pumpTools(tester);

      expect(find.byType(Tab), findsNWidgets(5));
      expect(find.text('ОЖИДАНИЕ КАДРА ПК'), findsOneWidget);
      expect(
        find.text('Включи захват экрана в режиме Сервера'),
        findsOneWidget,
      );
    });

    testWidgets(
      'files tab exposes the upload controls and keeps transfer disabled offline',
      (tester) async {
        await pumpTools(tester);
        await _openTab(tester, 'Файлы');

        // The picker opens a native file dialog; no manual path entry is
        // required on desktop or mobile. The action stays disabled offline.
        expect(find.text('BlackHydra_Drop'), findsOneWidget);
        expect(_field('Путь к файлу на этом устройстве'), findsNothing);
        final upload = tester.widget<FilledButton>(
          find.widgetWithText(FilledButton, 'ПРИКРЕПИТЬ ФАЙЛ'),
        );
        expect(upload.onPressed, isNull);
      },
    );

    testWidgets('clipboard controls remain disabled while disconnected', (
      tester,
    ) async {
      await pumpTools(tester);
      await _openTab(tester, 'Буфер');

      expect(find.text('Двусторонний буфер обмена'), findsOneWidget);
      expect(_field('Текст буфера'), findsOneWidget);
      final send = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'ОТПРАВИТЬ НА ПК'),
      );
      final read = tester.widget<OutlinedButton>(
        find.widgetWithText(OutlinedButton, 'ЗАБРАТЬ С ПК'),
      );
      expect(send.onPressed, isNull);
      expect(read.onPressed, isNull);
    });

    testWidgets(
      'terminal command stays disabled until authenticated connection',
      (tester) async {
        await pumpTools(tester);
        await _openTab(tester, 'Терминал');

        expect(find.text('Экстренный терминал хоста'), findsOneWidget);
        expect(_field('Мастер-пароль терминала'), findsOneWidget);
        expect(_field('Команда для хоста'), findsOneWidget);
        // The output placeholder sits below the visible portion of the terminal
        // ListView on the default test viewport; the two inputs and disabled
        // action button are the relevant offline contract for this test.
        final run = tester.widget<FilledButton>(
          find.widgetWithText(FilledButton, 'ВЫПОЛНИТЬ КОМАНДУ'),
        );
        expect(run.onPressed, isNull);
      },
    );

    testWidgets('keyboard panel explains that a host connection is required', (
      tester,
    ) async {
      await pumpTools(tester);
      await _openTab(tester, 'Клавиатура');

      expect(find.text('Клавиатура удалённого ПК'), findsOneWidget);
      expect(
        find.text('Подключись к хосту, чтобы отправлять клавиши.'),
        findsOneWidget,
      );
      expect(find.text('Сброс модификаторов'), findsOneWidget);
      final reset = tester.widget<TextButton>(
        find.widgetWithText(TextButton, 'Сброс модификаторов'),
      );
      expect(reset.onPressed, isNull);
    });

    testWidgets(
      'empty credentials are rejected locally without network access',
      (tester) async {
        await pumpTools(tester);
        await tester.enterText(_field('URL хоста'), '');
        await tester.enterText(_field('Одноразовый секретный токен'), '');
        await tester.tap(find.text('ПОДКЛЮЧИТЬСЯ'));
        await tester.pump();

        expect(
          find.text('Введи адрес узла и секретный токен.'),
          findsOneWidget,
        );
        expect(find.text('OFFLINE'), findsOneWidget);
      },
    );

    testWidgets('unsupported URL scheme is rejected before opening a socket', (
      tester,
    ) async {
      await pumpTools(tester);
      await tester.enterText(_field('URL хоста'), 'ftp://invalid.example.test');
      await tester.enterText(
        _field('Одноразовый секретный токен'),
        '0123456789abcdef0123456789abcdef',
      );
      await tester.tap(find.text('ПОДКЛЮЧИТЬСЯ'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(
        find.textContaining('Укажи URL узла в формате http://'),
        findsOneWidget,
      );
      expect(find.text('OFFLINE'), findsOneWidget);
    });

    testWidgets('connection details can be collapsed and expanded', (
      tester,
    ) async {
      await pumpTools(tester);
      expect(_field('URL хоста'), findsOneWidget);

      await tester.tap(find.text('Подключение к узлу'));
      await tester.pumpAndSettle();
      expect(_field('URL хоста'), findsNothing);
      expect(find.text('OFFLINE'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.expand_more));
      await tester.pumpAndSettle();
      expect(_field('URL хоста'), findsOneWidget);
    });

    testWidgets('clipboard text field accepts multiline UTF-8 input offline', (
      tester,
    ) async {
      await pumpTools(tester);
      await _openTab(tester, 'Буфер');
      const value = 'BLACK HYDRA\nПроверка UTF-8: Привет, мир!';
      await tester.enterText(_field('Текст буфера'), value);
      await tester.pump();

      expect(
        tester.widget<TextField>(_field('Текст буфера')).controller!.text,
        value,
      );
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'ОТПРАВИТЬ НА ПК'),
            )
            .onPressed,
        isNull,
      );
    });

    testWidgets('remote action cards are visible but unavailable offline', (
      tester,
    ) async {
      await pumpTools(tester);

      final remotePanelScrollable = find
          .descendant(
            of: find.byKey(
              const ValueKey<String>('remote-tools-remote-panel-scroll'),
            ),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        find.text('Быстрые действия'),
        180,
        scrollable: remotePanelScrollable,
      );
      expect(find.text('Быстрые действия'), findsOneWidget);
      for (final label in <String>[
        'Свернуть все окна',
        'Перезапустить прокси',
        'Перезапустить KRDP',
        'Выключить монитор',
        'Заблокировать экран',
      ]) {
        await tester.scrollUntilVisible(
          find.text(label),
          180,
          scrollable: remotePanelScrollable,
        );
        expect(find.text(label), findsOneWidget);
      }
      final macro = find.ancestor(
        of: find.text('Свернуть все окна'),
        matching: find.byType(InkWell),
      );
      expect(macro, findsOneWidget);
      expect(tester.widget<InkWell>(macro).onTap, isNull);
    });
  });
}
