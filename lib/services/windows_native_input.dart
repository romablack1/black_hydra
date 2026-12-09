import 'dart:ffi' as ffi;
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show visibleForTesting;

/// Signatures used by the Win32 input adapter.
typedef HydraMouseEvent = void Function(int, int, int, int, int);

typedef HydraSetCursorPos = int Function(int, int);
typedef HydraKeybdEvent = void Function(int, int, int, int);
typedef HydraSendMessage = int Function(int, int, int, int);
typedef HydraGetPhysicalCursorPos = (int, int)? Function();
typedef HydraGetSystemMetrics = int Function(int);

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
    required this.getPhysicalCursorPos,
    required this.getSystemMetrics,
  });

  final HydraMouseEvent mouseEvent;
  final HydraSetCursorPos setCursorPos;
  final HydraKeybdEvent keybdEvent;
  final HydraSendMessage sendMessage;
  final HydraGetPhysicalCursorPos getPhysicalCursorPos;
  final HydraGetSystemMetrics getSystemMetrics;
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
    final ole32 = ffi.DynamicLibrary.open('ole32.dll');
    final getPhysicalCursorPos = user32.lookupFunction<
      _GetPhysicalCursorPosNative,
      _GetPhysicalCursorPosDart
    >('GetPhysicalCursorPos');
    final getSystemMetrics = user32.lookupFunction<
      _GetSystemMetricsNative,
      _GetSystemMetricsDart
    >('GetSystemMetrics');
    final coTaskMemAlloc = ole32.lookupFunction<
      _CoTaskMemAllocNative,
      _CoTaskMemAllocDart
    >('CoTaskMemAlloc');
    final coTaskMemFree = ole32.lookupFunction<
      _CoTaskMemFreeNative,
      _CoTaskMemFreeDart
    >('CoTaskMemFree');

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
      getPhysicalCursorPos: () {
        final allocation = coTaskMemAlloc(ffi.sizeOf<_Win32Point>());
        if (allocation.address == 0) {
          throw StateError('Не удалось выделить память для POINT.');
        }
        final point = allocation.cast<_Win32Point>();
        try {
          if (getPhysicalCursorPos(point) == 0) {
            throw StateError('GetPhysicalCursorPos вернул FALSE.');
          }
          return (point.ref.x, point.ref.y);
        } finally {
          coTaskMemFree(allocation);
        }
      },
      getSystemMetrics: getSystemMetrics,
    );
  }

  static void moveMouse(int dx, int dy) {
    _bindings.mouseEvent(0x0001, dx & 0xFFFFFFFF, dy & 0xFFFFFFFF, 0, 0);
  }

  static const int _smCxScreen = 0;
  static const int _smCyScreen = 1;

  static (int, int) getPrimaryScreenSize() {
    final width = _bindings.getSystemMetrics(_smCxScreen);
    final height = _bindings.getSystemMetrics(_smCyScreen);
    if (width <= 0 || height <= 0) {
      throw StateError('GetSystemMetrics вернул неверный размер экрана.');
    }
    return (width, height);
  }

  /// Reads the actual physical cursor position and primary-monitor bounds.
  /// The runner manifest opts into PerMonitorV2 so these remain physical pixels.
  static HydraWindowsCursorSnapshot readCursorSnapshot() {
    final position = _bindings.getPhysicalCursorPos();
    if (position == null) {
      throw StateError('GetPhysicalCursorPos не вернул позицию курсора.');
    }
    final (width, height) = getPrimaryScreenSize();
    final x = position.$1;
    final y = position.$2;
    final visible = x >= 0 && y >= 0 && x < width && y < height;
    final clampedX = x.clamp(0, width - 1).toInt();
    final clampedY = y.clamp(0, height - 1).toInt();
    return HydraWindowsCursorSnapshot(
      x: clampedX,
      y: clampedY,
      screenWidth: width,
      screenHeight: height,
      normalizedX: ((clampedX / (width - 1).clamp(1, width)) * 1000000)
          .round()
          .clamp(0, 1000000)
          .toInt(),
      normalizedY: ((clampedY / (height - 1).clamp(1, height)) * 1000000)
          .round()
          .clamp(0, 1000000)
          .toInt(),
      visible: visible,
    );
  }

  static void moveMouseAbsolute(int x, int y) {
    if (_bindings.setCursorPos(x, y) == 0) {
      throw StateError('SetCursorPos вернул FALSE.');
    }
  }

  /// Maps the remote frame's normalized coordinate into real Windows pixels.
  /// This avoids treating a downscaled 1280x720 stream as the host's raw display
  /// size and avoids DPI-virtualized pixel assumptions in the Flutter client.
  static void moveMouseAbsoluteNormalized(int normalizedX, int normalizedY) {
    if (normalizedX < 0 ||
        normalizedX > 1000000 ||
        normalizedY < 0 ||
        normalizedY > 1000000) {
      throw RangeError('Нормализованные координаты должны быть 0..1000000.');
    }
    final (width, height) = getPrimaryScreenSize();
    final x = (normalizedX / 1000000 * (width - 1)).round();
    final y = (normalizedY / 1000000 * (height - 1)).round();
    moveMouseAbsolute(x, y);
  }

  /// Converts normalized trackpad deltas to physical display pixels. The
  /// mobile client normalizes its movement against the rendered remote surface,
  /// so 1% of the phone preview equals 1% of the Windows desktop.
  static void moveMouseRelativeNormalized(int normalizedDx, int normalizedDy) {
    final (width, height) = getPrimaryScreenSize();
    final dx = (normalizedDx.clamp(-1000000, 1000000) / 1000000 * width)
        .round();
    final dy = (normalizedDy.clamp(-1000000, 1000000) / 1000000 * height)
        .round();
    moveMouseRelativePrecise(dx, dy);
  }

  /// Relative trackpad movement is applied as an exact physical-pixel delta.
  /// SetCursorPos deliberately bypasses Windows pointer acceleration, which
  /// otherwise makes the Android cursor prediction diverge from the real one.
  static void moveMouseRelativePrecise(int dx, int dy) {
    if (dx == 0 && dy == 0) return;
    final position = _bindings.getPhysicalCursorPos();
    if (position == null) {
      throw StateError('GetPhysicalCursorPos не вернул позицию курсора.');
    }
    final (width, height) = getPrimaryScreenSize();
    final x = (position.$1 + dx).clamp(0, width - 1).toInt();
    final y = (position.$2 + dy).clamp(0, height - 1).toInt();
    moveMouseAbsolute(x, y);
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

typedef _GetPhysicalCursorPosNative = ffi.Int32 Function(
  ffi.Pointer<_Win32Point>,
);
typedef _GetPhysicalCursorPosDart = int Function(ffi.Pointer<_Win32Point>);

typedef _GetSystemMetricsNative = ffi.Int32 Function(ffi.Int32);
typedef _GetSystemMetricsDart = int Function(int);

typedef _CoTaskMemAllocNative = ffi.Pointer<ffi.Void> Function(ffi.IntPtr);
typedef _CoTaskMemAllocDart = ffi.Pointer<ffi.Void> Function(int);

typedef _CoTaskMemFreeNative = ffi.Void Function(ffi.Pointer<ffi.Void>);
typedef _CoTaskMemFreeDart = void Function(ffi.Pointer<ffi.Void>);

final class _Win32Point extends ffi.Struct {
  @ffi.Int32()
  external int x;

  @ffi.Int32()
  external int y;
}

class HydraWindowsCursorSnapshot {
  const HydraWindowsCursorSnapshot({
    required this.x,
    required this.y,
    required this.screenWidth,
    required this.screenHeight,
    required this.normalizedX,
    required this.normalizedY,
    required this.visible,
  });

  final int x;
  final int y;
  final int screenWidth;
  final int screenHeight;
  final int normalizedX;
  final int normalizedY;
  final bool visible;
}
