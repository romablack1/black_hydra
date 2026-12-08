import 'dart:io';

import 'package:black_hydra/screens/home_screen.dart';
import 'package:black_hydra/screens/host_screen.dart';
import 'package:black_hydra/screens/remote_tools_screen.dart';
import 'package:black_hydra/services/app_storage.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

class _MemoryHomeStorage extends AppStorage {
  String _role = 'client';
  bool _unlocked = true;

  @override
  bool get hasPin => true;

  @override
  bool get isUnlocked => _unlocked;

  @override
  String get deviceRole => _role;

  @override
  void lock() {
    _unlocked = false;
    notifyListeners();
  }

  @override
  Future<void> updateSettings({
    String? deviceRole,
    String? serverBundlePath,
  }) async {
    if (deviceRole != null) _role = deviceRole;
    notifyListeners();
  }
}

class _TestPathProvider extends PathProviderPlatform {
  _TestPathProvider(this.path);
  final String path;

  @override
  Future<String?> getApplicationSupportPath() async => path;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _MemoryHomeStorage storage;
  late Directory supportDirectory;
  late PathProviderPlatform previousPathProvider;

  setUp(() async {
    storage = _MemoryHomeStorage();
    supportDirectory = await Directory.systemTemp.createTemp(
      'black-hydra-two-page-home-',
    );
    previousPathProvider = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _TestPathProvider(supportDirectory.path);
  });

  tearDown(() async {
    PathProviderPlatform.instance = previousPathProvider;
    storage.dispose();
    if (await supportDirectory.exists()) {
      await supportDirectory.delete(recursive: true);
    }
  });

  Future<void> pumpHome(WidgetTester tester, {Size? size}) async {
    if (size != null) {
      final oldSize = tester.view.physicalSize;
      final oldRatio = tester.view.devicePixelRatio;
      addTearDown(() {
        tester.view.physicalSize = oldSize;
        tester.view.devicePixelRatio = oldRatio;
      });
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
    } else {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1;
    }
    await tester.pumpWidget(MaterialApp(home: HomeScreen(storage: storage)));
    await tester.pumpAndSettle();
  }

  group('HomeScreen simplified CLIENT/SERVER navigation', () {
    testWidgets('opens directly on the former remote-control workspace', (
      tester,
    ) async {
      await pumpHome(tester);

      expect(find.byType(RemoteToolsScreen), findsOneWidget);
      expect(find.byType(HostScreen), findsNothing);
      expect(find.text('ГЛАВНАЯ'), findsOneWidget);
      expect(find.text('Подключение к узлу'), findsOneWidget);
      expect(find.text('КЛИЕНТ'), findsOneWidget);
      expect(find.text('СЕРВЕР'), findsOneWidget);
      expect(find.byType(NavigationBar), findsNothing);
      expect(find.text('Сохранённые устройства'), findsNothing);
      expect(find.text('Серверный стек Guacamole'), findsNothing);
      expect(find.text('ТВОИ УСТРОЙСТВА. ТВОЙ ДОСТУП.'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('switches to SERVER and returns to CLIENT', (tester) async {
      await pumpHome(tester);

      await tester.tap(find.text('СЕРВЕР'));
      await tester.pumpAndSettle();

      expect(storage.deviceRole, 'host');
      expect(find.byType(HostScreen), findsOneWidget);
      expect(find.byType(RemoteToolsScreen), findsNothing);
      expect(find.text('BLACK HYDRA NODE'), findsOneWidget);

      await tester.tap(find.text('КЛИЕНТ'));
      await tester.pumpAndSettle();

      expect(storage.deviceRole, 'client');
      expect(find.byType(RemoteToolsScreen), findsOneWidget);
      expect(find.text('Подключение к узлу'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('restores the previously selected SERVER role', (tester) async {
      await storage.updateSettings(deviceRole: 'host');
      await pumpHome(tester);

      expect(find.byType(HostScreen), findsOneWidget);
      expect(find.text('BLACK HYDRA NODE'), findsOneWidget);
      expect(
        tester.widget<SegmentedButton<int>>(
          find.byType(SegmentedButton<int>),
        ).selected,
        {1},
      );
    });

    testWidgets('client is the single main page in phone portrait', (
      tester,
    ) async {
      await pumpHome(tester, size: const Size(360, 800));

      expect(find.byType(RemoteToolsScreen), findsOneWidget);
      expect(find.text('ГЛАВНАЯ'), findsOneWidget);
      expect(find.text('Подключение к узлу'), findsOneWidget);
      expect(find.text('Экран'), findsOneWidget);
      expect(find.text('Файлы'), findsOneWidget);
      expect(find.text('Буфер'), findsOneWidget);
      expect(find.text('Терминал'), findsOneWidget);
      expect(find.text('Клавиатура'), findsOneWidget);
      expect(find.byType(NavigationBar), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('compact landscape keeps both CLIENT and SERVER selectable', (
      tester,
    ) async {
      await pumpHome(tester, size: const Size(800, 400));

      expect(find.text('КЛИЕНТ'), findsOneWidget);
      expect(find.text('СЕРВЕР'), findsOneWidget);
      expect(find.byTooltip('Заблокировать приложение'), findsNothing);
      expect(find.byType(RemoteToolsScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('app-bar lock action still locks the local storage', (
      tester,
    ) async {
      await pumpHome(tester);
      expect(storage.isUnlocked, isTrue);

      await tester.tap(find.byTooltip('Заблокировать приложение'));
      await tester.pump();

      expect(storage.isUnlocked, isFalse);
    });
  });
}
