#!/usr/bin/env python3
"""Static source-contract checks for the KDE RemoteDesktop/EIS implementation."""
from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[1]
CPP = (ROOT / "native/kde_remote_desktop_eis.cc").read_text()
HEADER = (ROOT / "native/kde_remote_desktop_eis.h").read_text()
DART = (ROOT / "native/kde_remote_desktop_input.dart").read_text()
STORAGE = (ROOT / "application/lib/services/app_storage.dart").read_text()
HOST = (ROOT / "application/lib/services/host_server.dart").read_text()
PATCHER = (ROOT / "patcher/apply_part2.py").read_text()

# One RemoteDesktop v2 session, using only documented Portal methods.
for method in (
    '"Register"', '"CreateSession"', '"SelectDevices"', '"Start"', '"ConnectToEIS"', '"Close"'
):
    assert method in CPP, f"missing portal operation {method}"
assert CPP.index('"Register"') < CPP.index('"CreateSession"') < CPP.index('"SelectDevices"') < CPP.index('"Start"') < CPP.index('"ConnectToEIS"')
assert 'constexpr char kAppId[] = "com.blackhydra.black_hydra";' in CPP
assert 'g_variant_lookup(create_results, "session_handle", "&o", &session)' in CPP
assert 'g_variant_lookup(create_results, "session_handle", "&s", &session)' in CPP
assert 'g_variant_is_object_path(session)' in CPP
assert 'AddUintOption(&select_options, "persist_mode", 2u);' in CPP
assert 'AddStringOption(&select_options, "restore_token", restore);' in CPP
assert 'ValidRestoreToken(rotated)' in CPP
assert 'result.restore_token = std::move(rotated);' in CPP
assert 'The portal has already consumed the previous one-use token' in CPP
assert 'g_dbus_connection_call_with_unix_fd_list_sync' in CPP
assert '#include <libei.h>' in CPP
assert 'ei_new_sender(this)' in CPP and 'ei_setup_backend_fd(ei_context, fd)' in CPP
assert 'g_unix_fd_source_new' in CPP

# libei input path is the sole active native path once connected; no portal Notify* API.
for symbol in (
    'ei_device_keyboard_key', 'ei_device_text_utf8', 'ei_device_pointer_motion',
    'ei_device_pointer_motion_absolute', 'ei_device_button_button',
    'ei_device_scroll_delta', 'ei_device_scroll_stop', 'ei_device_touch_new',
    'ei_touch_down', 'ei_touch_motion', 'ei_touch_up', 'ei_touch_cancel',
    'ei_device_start_emulating', 'ei_device_stop_emulating',
    'ei_region_contains', 'PW_KEY_TARGET_OBJECT'
):
    if symbol == 'PW_KEY_TARGET_OBJECT':
        continue  # KWin capture is delivered in Part 1, not duplicated in Part 2.
    assert symbol in CPP, f"missing EIS operation {symbol}"
assert not re.search(r'\bNotify(?:Pointer|Keyboard|Touch)', CPP), "must not mix EIS with Portal Notify*"
assert 'KWIN_WAYLAND_NO_PERMISSION_CHECKS' not in CPP
assert 'OnStopPoll' in CPP and 'g_timeout_source_new(kRequestCancelPollMs)' in CPP
assert 'wait->response_received = true;' in CPP and 'wait.received_path != wait.expected_path' in CPP
touch_block = CPP.split('if (input.type == "touch-down" || input.type == "touch-move" ||', 1)[1].split('static gboolean OnInputInvoke', 1)[0]
assert 'ei_region_contains(region, x, y)' in touch_block
assert 'ei_region_convert_point(region, &x, &y)' not in touch_block, 'touch coords must stay desktop-wide'
assert 'ei_touch_get_device(it->second)' in touch_block
assert 'g_main_context_ref(impl_->context)' in CPP
assert 'std::system_error' in CPP

# Restore tokens remain inside the existing authenticated/encrypted vault and are atomically swapped.
assert 'AesGcm.with256bits()' in STORAGE
assert 'token:$_kdeRemoteDesktopSecretId' in STORAGE
assert 'await temp.rename(target.path);' in STORAGE
assert "${target.path}.tmp." in STORAGE
assert 'restoreToken' in DART and '_validToken(rotated)' in DART
assert 'generation != _generation' in DART
assert "'blackHydraRemoteDesktopStart'" in DART
assert "'blackHydraRemoteDesktopIsActive'" in DART
assert '_refreshNativeState()' in DART
assert 'if (!storage.isUnlocked) return false;' in DART

# HOST integration is Linux/Wayland only; a live EIS session does not run ydotool/wtype in parallel.
assert 'KdeRemoteDesktopInput' in HOST
assert 'unawaited(_startRemoteDesktopInput())' in HOST
assert 'Future<void> _startRemoteDesktopInput() async' in HOST
assert 'await _remoteDesktopInput.start(_storage)' in HOST
assert 'await _remoteDesktopInput.stop()' in HOST
assert "_remoteDesktopInput.active" in HOST
for event in ('.key(code, down)', '.text(text)', '.moveAbsolute(x, y)', '.moveRelative(dx, dy)', '.button(button, true)', '.scroll(deltaY)', '.gesture('):
    assert event in HOST, f"HOST lacks EIS integration for {event}"

# Patch must only target the supported local flutter_webrtc pin.
assert 'version != "1.7.0"' in PATCHER
assert 'third_party/flutter_webrtc_local' in PATCHER
assert 'pkg_check_modules(LIBEI REQUIRED IMPORTED_TARGET libei-1.0)' in PATCHER
assert 'pkg_check_modules(GIO_UNIX REQUIRED IMPORTED_TARGET gio-unix-2.0)' in PATCHER

print('PART2_NATIVE_SOURCE_CONTRACT_OK')
