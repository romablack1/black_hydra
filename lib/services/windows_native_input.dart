import 'dart:ffi' as ffi;
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show visibleForTesting;

/// Signatures used by the Win32 input adapter.
typedef HydraMouseEvent = void Function(int, int, int, int, int);

typedef HydraSetCursorPos = int Function(int, int);
typedef HydraKeybdEvent = void Function(int, int, int, int);
typedef HydraSendMessage = int Function(int, int, int, int);

/// Injectable Win32 functions.
///
/// Production uses user32.dll. Tests can supply callbacks that record
/// arguments without sending real input to the operating system.
class HydraWindowsNativeInputBindings {
  const HydraWindowsNativeInputBindings({
    required this.mouseEvent,
    required this.setCursorPos,
    required this.keybdEvent,
    required this.sendMessage,
  });

  final HydraMouseEvent mouseEvent;
  final HydraSetCursorPos setCursorPos;
  final HydraKeybdEvent keybdEvent;
  final HydraSendMessage sendMessage;
}

/// Small pure-Dart FFI bridge to user32.dll.
///
/// Production calls are supported only on Windows.
/// Tests may inject safe callbacks using setBindingsForTesting.
class HydraWindowsNativeInput {
  HydraWindowsNativeInput._();

  static HydraWindowsNativeInputBindings? _testBindings;

  static final HydraWindowsNativeInputBindings _nativeBindings =
      _loadNativeBindings();

  static HydraWindowsNativeInputBindings get _bindings =>
      _testBindings ?? _nativeBindings;

  @visibleForTesting
  static void setBindingsForTesting(HydraWindowsNativeInputBindings? bindings) {
    _testBindings = bindings;
  }

  /// Resolves user32.dll and its exports without dispatching any input.
  ///
  /// Intended for a Windows-only integration test.
  @visibleForTesting
  static HydraWindowsNativeInputBindings validateNativeBindingsForTesting() {
    return _nativeBindings;
  }

  static HydraWindowsNativeInputBindings _loadNativeBindings() {
    if (!Platform.isWindows) {
      throw UnsupportedError(
        'HydraWindowsNativeInput доступен только на Windows.',
      );
    }

    final user32 = ffi.DynamicLibrary.open('user32.dll');

    return HydraWindowsNativeInputBindings(
      mouseEvent: user32.lookupFunction<_MouseEventNative, _MouseEventDart>(
        'mouse_event',
      ),
      setCursorPos: user32
          .lookupFunction<_SetCursorPosNative, _SetCursorPosDart>(
            'SetCursorPos',
          ),
      keybdEvent: user32.lookupFunction<_KeybdEventNative, _KeybdEventDart>(
        'keybd_event',
      ),
      sendMessage: user32.lookupFunction<_SendMessageNative, _SendMessageDart>(
        'SendMessageW',
      ),
    );
  }

  static void moveMouse(int dx, int dy) {
    _bindings.mouseEvent(0x0001, dx & 0xFFFFFFFF, dy & 0xFFFFFFFF, 0, 0);
  }

  static void moveMouseAbsolute(int x, int y) {
    if (_bindings.setCursorPos(x, y) == 0) {
      throw StateError('SetCursorPos вернул FALSE.');
    }
  }

  static void clickMouse(String button) {
    final flags = switch (button) {
      'left' => (0x0002, 0x0004),
      'right' => (0x0008, 0x0010),
      'middle' => (0x0020, 0x0040),
      _ => throw ArgumentError.value(button, 'button'),
    };

    _bindings.mouseEvent(flags.$1, 0, 0, 0, 0);
    _bindings.mouseEvent(flags.$2, 0, 0, 0, 0);
  }

  static void scrollMouse(int delta) {
    final clamped = delta.clamp(-1200, 1200).toInt();

    _bindings.mouseEvent(0x0800, 0, 0, clamped & 0xFFFFFFFF, 0);
  }

  static void key(int virtualKey, bool down, {bool forceExtended = false}) {
    const extendedKeys = <int>{
      0x2C, // Print Screen
      0x2D, // Insert
      0x2E, // Delete
      0x21, // Page Up
      0x22, // Page Down
      0x23, // End
      0x24, // Home
      0x25, // Left
      0x26, // Up
      0x27, // Right
      0x28, // Down
      0x5B, // Left Windows
      0x5C, // Right Windows
      0x5D, // Application/Menu
      0x6F, // Numpad divide
    };

    final flags =
        (down ? 0 : 0x0002) |
        ((forceExtended || extendedKeys.contains(virtualKey)) ? 0x0001 : 0);

    _bindings.keybdEvent(virtualKey & 0xFF, 0, flags, 0);
  }

  static void keyCombo(List<int> virtualKeys) {
    for (final keyCode in virtualKeys) {
      key(keyCode, true);
    }

    for (final keyCode in virtualKeys.reversed) {
      key(keyCode, false);
    }
  }

  static void turnOffMonitor() {
    // HWND_BROADCAST, WM_SYSCOMMAND, SC_MONITORPOWER, POWER_OFF.
    _bindings.sendMessage(0xFFFF, 0x0112, 0xF170, 2);
  }
}

typedef _MouseEventNative = ffi.Void Function(
  ffi.Uint32,
  ffi.Uint32,
  ffi.Uint32,
  ffi.Uint32,
  ffi.IntPtr,
);

typedef _MouseEventDart = void Function(int, int, int, int, int);

typedef _KeybdEventNative = ffi.Void Function(
  ffi.Uint8,
  ffi.Uint8,
  ffi.Uint32,
  ffi.IntPtr,
);

typedef _KeybdEventDart = void Function(int, int, int, int);

typedef _SendMessageNative = ffi.IntPtr Function(
  ffi.IntPtr,
  ffi.Uint32,
  ffi.IntPtr,
  ffi.IntPtr,
);

typedef _SendMessageDart = int Function(int, int, int, int);

typedef _SetCursorPosNative = ffi.Int32 Function(ffi.Int32, ffi.Int32);

typedef _SetCursorPosDart = int Function(int, int);
