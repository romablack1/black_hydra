import 'dart:io' show Platform;

import 'package:flutter_test/flutter_test.dart';
import 'package:black_hydra/services/windows_native_input.dart';

void main() {
  late List<List<int>> mouseCalls;
  late List<List<int>> cursorCalls;
  late List<List<int>> keyCalls;
  late List<List<int>> messageCalls;

  late int cursorResult;
  late (int, int)? cursorPosition;
  late int screenWidth;
  late int screenHeight;

  setUp(() {
    mouseCalls = [];
    cursorCalls = [];
    keyCalls = [];
    messageCalls = [];
    cursorResult = 1;
    cursorPosition = (100, 200);
    screenWidth = 1920;
    screenHeight = 1080;

    HydraWindowsNativeInput.setBindingsForTesting(
      HydraWindowsNativeInputBindings(
        mouseEvent: (a, b, c, d, e) {
          mouseCalls.add([a, b, c, d, e]);
        },
        setCursorPos: (x, y) {
          cursorCalls.add([x, y]);
          return cursorResult;
        },
        keybdEvent: (a, b, c, d) {
          keyCalls.add([a, b, c, d]);
        },
        sendMessage: (a, b, c, d) {
          messageCalls.add([a, b, c, d]);
          return 0;
        },
        getPhysicalCursorPos: () => cursorPosition,
        getSystemMetrics: (index) => switch (index) {
          0 => screenWidth,
          1 => screenHeight,
          _ => 0,
        },
      ),
    );
  });

  tearDown(() {
    HydraWindowsNativeInput.setBindingsForTesting(null);
  });

  group('Windows native mouse input', () {
    test('sends relative movement and preserves signed coordinates', () {
      HydraWindowsNativeInput.moveMouse(-2, 3);

      expect(mouseCalls, [
        [0x0001, (-2 & 0xFFFFFFFF), 3, 0, 0],
      ]);
    });

    test('sets absolute cursor coordinates', () {
      HydraWindowsNativeInput.moveMouseAbsolute(123, 456);

      expect(cursorCalls, [
        [123, 456],
      ]);
    });

    test('moves by exact physical pixels without mouse acceleration', () {
      HydraWindowsNativeInput.moveMouseRelativePrecise(12, -7);

      expect(cursorCalls, [
        [112, 193],
      ]);
      expect(mouseCalls, isEmpty);
      expect(cursorPosition, (100, 200));
    });

    test('clamps exact relative movement to the primary screen bounds', () {
      cursorPosition = (1918, 1078);
      HydraWindowsNativeInput.moveMouseRelativePrecise(40, 50);

      expect(cursorCalls, [
        [1919, 1079],
      ]);
      expect(mouseCalls, isEmpty);
    });

    test('maps normalized absolute coordinates to physical screen pixels', () {
      HydraWindowsNativeInput.moveMouseAbsoluteNormalized(500000, 250000);

      expect(cursorCalls, [
        [960, 270],
      ]);
      expect(mouseCalls, isEmpty);
    });

    test('reads actual physical cursor position with normalized coordinates', () {
      cursorPosition = (1919, 1079);
      final snapshot = HydraWindowsNativeInput.readCursorSnapshot();

      expect(snapshot.x, 1919);
      expect(snapshot.y, 1079);
      expect(snapshot.screenWidth, 1920);
      expect(snapshot.screenHeight, 1080);
      expect(snapshot.normalizedX, 1000000);
      expect(snapshot.normalizedY, 1000000);
      expect(snapshot.visible, isTrue);
    });

    test('maps normalized relative deltas to display pixels', () {
      cursorPosition = (100, 200);
      HydraWindowsNativeInput.moveMouseRelativeNormalized(50000, -50000);

      expect(cursorCalls, [
        [196, 146],
      ]);
      expect(mouseCalls, isEmpty);
    });

    test('marks a cursor outside the primary screen as not visible', () {
      cursorPosition = (2000, 1200);
      final snapshot = HydraWindowsNativeInput.readCursorSnapshot();

      expect(snapshot.visible, isFalse);
      expect(snapshot.x, 1919);
      expect(snapshot.y, 1079);
    });

    test('reports SetCursorPos failure', () {
      cursorResult = 0;

      expect(
        () => HydraWindowsNativeInput.moveMouseAbsolute(10, 20),
        throwsA(isA<StateError>()),
      );

      expect(cursorCalls, [
        [10, 20],
      ]);
    });

    test('sends press and release for all three mouse buttons', () {
      HydraWindowsNativeInput.clickMouse('left');
      HydraWindowsNativeInput.clickMouse('right');
      HydraWindowsNativeInput.clickMouse('middle');

      expect(mouseCalls, [
        [0x0002, 0, 0, 0, 0],
        [0x0004, 0, 0, 0, 0],
        [0x0008, 0, 0, 0, 0],
        [0x0010, 0, 0, 0, 0],
        [0x0020, 0, 0, 0, 0],
        [0x0040, 0, 0, 0, 0],
      ]);
    });

    test('rejects unknown mouse buttons without dispatching events', () {
      expect(
        () => HydraWindowsNativeInput.clickMouse('unknown'),
        throwsArgumentError,
      );

      expect(mouseCalls, isEmpty);
    });

    test('clamps positive and negative scroll values', () {
      HydraWindowsNativeInput.scrollMouse(5000);
      HydraWindowsNativeInput.scrollMouse(-5000);

      expect(mouseCalls, [
        [0x0800, 0, 0, 1200, 0],
        [0x0800, 0, 0, (-1200 & 0xFFFFFFFF), 0],
      ]);
    });
  });

  group('Windows native keyboard input', () {
    test('handles normal, extended and forced-extended keys', () {
      HydraWindowsNativeInput.key(0x141, true);
      HydraWindowsNativeInput.key(0x41, false);
      HydraWindowsNativeInput.key(0x25, true);
      HydraWindowsNativeInput.key(0x25, false);
      HydraWindowsNativeInput.key(0x41, true, forceExtended: true);

      expect(keyCalls, [
        [0x41, 0, 0, 0],
        [0x41, 0, 0x0002, 0],
        [0x25, 0, 0x0001, 0],
        [0x25, 0, 0x0003, 0],
        [0x41, 0, 0x0001, 0],
      ]);
    });

    test('presses combo in order and releases keys in reverse order', () {
      HydraWindowsNativeInput.keyCombo([0x11, 0x43]);

      expect(keyCalls, [
        [0x11, 0, 0, 0],
        [0x43, 0, 0, 0],
        [0x43, 0, 0x0002, 0],
        [0x11, 0, 0x0002, 0],
      ]);
    });
  });

  test('sends the correct monitor power-off message', () {
    HydraWindowsNativeInput.turnOffMonitor();

    expect(messageCalls, [
      [0xFFFF, 0x0112, 0xF170, 2],
    ]);
  });

  if (!Platform.isWindows) {
    test('does not attempt to load user32.dll on non-Windows', () {
      HydraWindowsNativeInput.setBindingsForTesting(null);

      expect(
        () => HydraWindowsNativeInput.moveMouse(1, 2),
        throwsUnsupportedError,
      );
    });
  }

  if (Platform.isWindows) {
    test('reads the real Windows cursor position and monitor metrics', () {
      HydraWindowsNativeInput.setBindingsForTesting(null);

      final snapshot = HydraWindowsNativeInput.readCursorSnapshot();

      expect(snapshot.screenWidth, greaterThan(0));
      expect(snapshot.screenHeight, greaterThan(0));
      expect(snapshot.x, inInclusiveRange(0, snapshot.screenWidth - 1));
      expect(snapshot.y, inInclusiveRange(0, snapshot.screenHeight - 1));
      expect(snapshot.normalizedX, inInclusiveRange(0, 1000000));
      expect(snapshot.normalizedY, inInclusiveRange(0, 1000000));
    });

    test('resolves user32.dll exports without dispatching input', () {
      HydraWindowsNativeInput.setBindingsForTesting(null);

      final bindings =
          HydraWindowsNativeInput.validateNativeBindingsForTesting();

      expect(bindings, isA<HydraWindowsNativeInputBindings>());
    });
  }
}
