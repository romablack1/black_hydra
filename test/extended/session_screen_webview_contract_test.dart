import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

import 'package:black_hydra/models/connection_profile.dart';
import 'package:black_hydra/screens/session_screen.dart';

const _fakeWebViewKey = ValueKey<String>('fake-session-webview');

ConnectionProfile _profile({
  String name = 'Тестовый ПК',
  String serverUrl = 'https://guac.example.test',
  int port = 443,
  bool forwardTokenAsQuery = false,
}) {
  return ConnectionProfile(
    id: 'session-screen-test',
    name: name,
    serverUrl: serverUrl,
    port: port,
    forwardTokenAsQuery: forwardTokenAsQuery,
  );
}

class _FakeWebViewPlatform extends WebViewPlatform {
  _FakeWebViewController? controller;
  _FakeNavigationDelegate? navigationDelegate;
  String? failOn;

  @override
  PlatformWebViewController createPlatformWebViewController(
    PlatformWebViewControllerCreationParams params,
  ) {
    final created = _FakeWebViewController(params, this);
    controller = created;
    return created;
  }

  @override
  PlatformNavigationDelegate createPlatformNavigationDelegate(
    PlatformNavigationDelegateCreationParams params,
  ) {
    final created = _FakeNavigationDelegate(params);
    navigationDelegate = created;
    return created;
  }

  @override
  PlatformWebViewWidget createPlatformWebViewWidget(
    PlatformWebViewWidgetCreationParams params,
  ) {
    return _FakeWebViewWidget(params);
  }
}

class _FakeWebViewController extends PlatformWebViewController {
  _FakeWebViewController(super.params, this.owner) : super.implementation();

  final _FakeWebViewPlatform owner;
  LoadRequestParams? loadedRequest;
  PlatformNavigationDelegate? navigationHandler;
  final List<String> javaScriptCalls = <String>[];
  bool canGoBackValue = false;
  int goBackCalls = 0;

  void _maybeFail(String operation) {
    if (owner.failOn == operation) {
      throw StateError('fake WebView failure at $operation');
    }
  }

  @override
  Future<void> setJavaScriptMode(JavaScriptMode javaScriptMode) async {
    _maybeFail('setJavaScriptMode');
  }

  @override
  Future<void> setBackgroundColor(Color color) async {
    _maybeFail('setBackgroundColor');
  }

  @override
  Future<void> setPlatformNavigationDelegate(
    PlatformNavigationDelegate handler,
  ) async {
    _maybeFail('setPlatformNavigationDelegate');
    navigationHandler = handler;
  }

  @override
  Future<void> enableZoom(bool enabled) async {
    _maybeFail('enableZoom');
  }

  @override
  Future<void> loadRequest(LoadRequestParams params) async {
    _maybeFail('loadRequest');
    loadedRequest = params;
  }

  @override
  Future<bool> canGoBack() async => canGoBackValue;

  @override
  Future<void> goBack() async {
    goBackCalls++;
  }

  @override
  Future<void> runJavaScript(String javaScript) async {
    javaScriptCalls.add(javaScript);
    _maybeFail('runJavaScript');
  }
}

class _FakeNavigationDelegate extends PlatformNavigationDelegate {
  _FakeNavigationDelegate(super.params) : super.implementation();

  NavigationRequestCallback? onNavigationRequest;
  PageEventCallback? onPageStarted;
  PageEventCallback? onPageFinished;
  WebResourceErrorCallback? onWebResourceError;
  HttpResponseErrorCallback? onHttpError;

  @override
  Future<void> setOnHttpError(HttpResponseErrorCallback callback) async {
    onHttpError = callback;
  }

  @override
  Future<void> setOnNavigationRequest(
    NavigationRequestCallback callback,
  ) async {
    onNavigationRequest = callback;
  }

  @override
  Future<void> setOnPageStarted(PageEventCallback callback) async {
    onPageStarted = callback;
  }

  @override
  Future<void> setOnPageFinished(PageEventCallback callback) async {
    onPageFinished = callback;
  }

  @override
  Future<void> setOnWebResourceError(WebResourceErrorCallback callback) async {
    onWebResourceError = callback;
  }
}

class _FakeWebViewWidget extends PlatformWebViewWidget {
  _FakeWebViewWidget(super.params) : super.implementation();

  @override
  Widget build(BuildContext context) {
    return const ColoredBox(key: _fakeWebViewKey, color: Color(0xFF090711));
  }
}

void _embeddedWebViewTest(
  String description,
  Future<void> Function(WidgetTester tester) body,
) {
  testWidgets(description, (tester) async {
    // Keep the global foundation override scoped strictly to the test body.
    // Flutter's postTest invariant check runs after this callback returns, so
    // the override must be restored before that point (not from tearDown).
    final previousTargetPlatform = debugDefaultTargetPlatformOverride;
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      await body(tester);
    } finally {
      // Dispose SessionScreen while the embedded platform is still selected.
      try {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      } finally {
        debugDefaultTargetPlatformOverride = previousTargetPlatform;
      }
    }
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _FakeWebViewPlatform fakePlatform;
  WebViewPlatform? previousWebViewPlatform;

  setUp(() {
    previousWebViewPlatform = WebViewPlatform.instance;
    fakePlatform = _FakeWebViewPlatform();
    WebViewPlatform.instance = fakePlatform;
  });

  tearDown(() {
    final previousPlatform = previousWebViewPlatform;
    if (previousPlatform != null) {
      WebViewPlatform.instance = previousPlatform;
    }
    // When the original platform was null, leave the fake installed: the
    // plugin singleton rejects null and the next setUp replaces this fake.
  });

  Future<void> pumpSession(
    WidgetTester tester, {
    ConnectionProfile? profile,
    String? token,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: SessionScreen(profile: profile ?? _profile(), token: token),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1));
    final pageFinished = fakePlatform.navigationDelegate?.onPageFinished;
    if (fakePlatform.failOn == null) {
      expect(pageFinished, isNotNull);
      pageFinished!('https://guac.example.test/guacamole/');
    }
    await tester.pumpAndSettle();
  }

  Future<void> openKeyboard(WidgetTester tester) async {
    await tester.tap(find.byIcon(Icons.keyboard_alt_outlined).first);
    await tester.pumpAndSettle();
    expect(find.text('ПК-КЛАВИАТУРА · NATIVE INPUT'), findsOneWidget);
  }

  group('SessionScreen embedded WebView contracts', () {
    _embeddedWebViewTest(
      'configures WebView and loads the profile URL with token policy',
      (tester) async {
        final profile = _profile(port: 8443, forwardTokenAsQuery: true);

        await pumpSession(tester, profile: profile, token: '  session-token  ');

        expect(fakePlatform.controller, isNotNull);
        expect(
          fakePlatform.controller!.loadedRequest!.uri,
          profile.guacamoleUri(token: 'session-token'),
        );
        expect(find.byKey(_fakeWebViewKey), findsOneWidget);
        expect(find.byType(SafeArea), findsOneWidget);
        expect(find.byType(LinearProgressIndicator), findsNothing);
        expect(
          fakePlatform.controller!.navigationHandler,
          same(fakePlatform.navigationDelegate),
        );
      },
    );

    _embeddedWebViewTest(
      'renders HTTP 403 inside the safe area with a retry action',
      (tester) async {
        await pumpSession(tester);
        final callback = fakePlatform.navigationDelegate!.onHttpError;
        expect(callback, isNotNull);
        callback!(
          HttpResponseError(
            response: WebResourceResponse(
              uri: Uri.parse('https://guac.example.test/guacamole/'),
              statusCode: 403,
            ),
          ),
        );
        await tester.pump();

        expect(find.text('Guacamole: HTTP 403 Forbidden'), findsOneWidget);
        expect(find.text('Повторить'), findsOneWidget);
        expect(find.byType(SafeArea), findsOneWidget);
      },
    );

    _embeddedWebViewTest('allows only HTTP and HTTPS navigation requests', (
      tester,
    ) async {
      await pumpSession(tester);
      final callback = fakePlatform.navigationDelegate!.onNavigationRequest!;

      expect(
        await callback(
          const NavigationRequest(
            url: 'https://guac.example.test/guacamole/',
            isMainFrame: true,
          ),
        ),
        NavigationDecision.navigate,
      );
      expect(
        await callback(
          const NavigationRequest(
            url: 'http://guac.example.test/guacamole/',
            isMainFrame: true,
          ),
        ),
        NavigationDecision.navigate,
      );
      expect(
        await callback(
          const NavigationRequest(
            url: 'javascript:alert(1)',
            isMainFrame: true,
          ),
        ),
        NavigationDecision.prevent,
      );
      expect(
        await callback(const NavigationRequest(url: '://', isMainFrame: false)),
        NavigationDecision.prevent,
      );
    });

    _embeddedWebViewTest(
      'page callbacks update loading and main-frame error state',
      (tester) async {
        await pumpSession(tester);
        final delegate = fakePlatform.navigationDelegate!;

        delegate.onPageFinished!('https://guac.example.test/');
        await tester.pump();
        expect(find.byType(LinearProgressIndicator), findsNothing);

        delegate.onWebResourceError!(
          const WebResourceError(
            errorCode: -2,
            description: 'subresource unavailable',
            isForMainFrame: false,
          ),
        );
        await tester.pump();
        expect(find.textContaining('Guacamole:'), findsNothing);

        delegate.onWebResourceError!(
          const WebResourceError(
            errorCode: -2,
            description: 'main frame unavailable',
            isForMainFrame: true,
          ),
        );
        await tester.pump();
        expect(find.text('Guacamole: main frame unavailable'), findsOneWidget);
        expect(find.byType(LinearProgressIndicator), findsNothing);

        delegate.onPageStarted!('https://guac.example.test/retry');
        await tester.pump();
        expect(find.textContaining('Guacamole:'), findsNothing);
        expect(find.byType(LinearProgressIndicator), findsOneWidget);
      },
    );

    _embeddedWebViewTest(
      'shows initialization errors without crashing the screen',
      (tester) async {
        fakePlatform.failOn = 'enableZoom';

        await pumpSession(tester);

        expect(
          find.textContaining(
            'Guacamole: Bad state: fake WebView failure at enableZoom',
          ),
          findsOneWidget,
        );
        expect(fakePlatform.controller!.loadedRequest, isNull);
        expect(find.byType(LinearProgressIndicator), findsNothing);
      },
    );

    _embeddedWebViewTest(
      'reports loadRequest errors through the error banner',
      (tester) async {
        fakePlatform.failOn = 'loadRequest';

        await pumpSession(tester);

        expect(
          find.textContaining('fake WebView failure at loadRequest'),
          findsOneWidget,
        );
      },
    );

    _embeddedWebViewTest(
      'back button navigates WebView history when available',
      (tester) async {
        await pumpSession(tester);
        fakePlatform.controller!.canGoBackValue = true;

        await tester.tap(find.byTooltip('Назад'));
        await tester.pumpAndSettle();

        expect(fakePlatform.controller!.goBackCalls, 1);
      },
    );

    _embeddedWebViewTest(
      'back button pops the Flutter route when WebView has no history',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: const Text('Главная страница'),
                floatingActionButton: FloatingActionButton(
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => SessionScreen(profile: _profile()),
                      ),
                    );
                  },
                  child: const Icon(Icons.open_in_new),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.byIcon(Icons.open_in_new));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 1));
        expect(fakePlatform.navigationDelegate?.onPageFinished, isNotNull);
        fakePlatform.navigationDelegate!.onPageFinished!(
          'https://guac.example.test/guacamole/',
        );
        await tester.pumpAndSettle();
        expect(find.byKey(_fakeWebViewKey), findsOneWidget);

        fakePlatform.controller!.canGoBackValue = false;
        await tester.tap(find.byTooltip('Назад'));
        await tester.pumpAndSettle();

        expect(find.text('Главная страница'), findsOneWidget);
        expect(find.byKey(_fakeWebViewKey), findsNothing);
      },
    );

    _embeddedWebViewTest(
      'keyboard opens and closes from the floating control',
      (tester) async {
        await pumpSession(tester);
        await openKeyboard(tester);

        await tester.tap(find.byTooltip('Свернуть клавиатуру'));
        await tester.pumpAndSettle();

        expect(find.text('ПК-КЛАВИАТУРА · NATIVE INPUT'), findsNothing);
        expect(find.byIcon(Icons.keyboard_alt_outlined), findsOneWidget);
      },
    );

    _embeddedWebViewTest(
      'latched modifiers are sent around a virtual key and reset',
      (tester) async {
        await pumpSession(tester);
        await openKeyboard(tester);

        for (final modifier in <String>['Ctrl', 'Alt', 'Shift', 'Win']) {
          final finder = find.text(modifier).first;
          await tester.ensureVisible(finder);
          await tester.tap(finder);
          await tester.pump();
        }
        expect(
          find.textContaining('Активно: Ctrl + Alt + Shift + Win'),
          findsOneWidget,
        );

        final escape = find.text('Esc').first;
        await tester.ensureVisible(escape);
        await tester.tap(escape);
        await tester.pumpAndSettle();

        final scripts = fakePlatform.controller!.javaScriptCalls;
        expect(scripts, hasLength(10));
        expect(scripts.join('\n'), contains("const type = \"keydown\""));
        expect(scripts.join('\n'), contains('ctrlKey: true'));
        expect(scripts.join('\n'), contains('altKey: true'));
        expect(scripts.join('\n'), contains('shiftKey: true'));
        expect(scripts.join('\n'), contains('metaKey: true'));
        expect(scripts.join('\n'), contains('Escape'));
        expect(
          find.text('Модификаторы залипают до следующего нажатия.'),
          findsOneWidget,
        );
      },
    );

    _embeddedWebViewTest(
      'text input is JSON-escaped and cleared after sending',
      (tester) async {
        await pumpSession(tester);
        await openKeyboard(tester);
        const message = 'Hydra "remote" session';

        await tester.enterText(find.byType(TextField), message);
        await tester.tap(find.byTooltip('Отправить текст на ПК'));
        await tester.pumpAndSettle();

        expect(
          fakePlatform.controller!.javaScriptCalls.single,
          contains('const value = ${jsonEncode(message)};'),
        );
        expect(
          tester.widget<TextField>(find.byType(TextField)).controller!.text,
          isEmpty,
        );
      },
    );

    _embeddedWebViewTest('JavaScript dispatch failures are shown to the user', (
      tester,
    ) async {
      await pumpSession(tester);
      await openKeyboard(tester);
      fakePlatform.failOn = 'runJavaScript';

      await tester.tap(find.text('Esc').first);
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        find.textContaining('Не удалось отправить клавишу:'),
        findsOneWidget,
      );
    });

    _embeddedWebViewTest('text injection failures are shown to the user', (
      tester,
    ) async {
      await pumpSession(tester);
      await openKeyboard(tester);
      fakePlatform.failOn = 'runJavaScript';

      await tester.enterText(find.byType(TextField), 'test payload');
      await tester.tap(find.byTooltip('Отправить текст на ПК'));
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        find.textContaining('Не удалось отправить текст:'),
        findsOneWidget,
      );
    });

    _embeddedWebViewTest('rotation action explains the desktop limitation', (
      tester,
    ) async {
      await pumpSession(tester);

      await tester.tap(find.byTooltip('Повернуть'));
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        find.text(
          'Принудительный поворот доступен на мобильных устройствах. На ПК измени ориентацию окна/монитора.',
        ),
        findsOneWidget,
      );
    });
  });
}
