#!/usr/bin/env python3
"""Defer FlutterWebRTCEventChannel creation until an actual host capture starts.

This fixes test/runtime lifecycle construction when no ServicesBinding exists.
The injected Stream remains available for tests and alternate native hosts.
"""
from __future__ import annotations

import argparse
import datetime as dt
import hashlib
import shutil
from pathlib import Path

TARGET = Path("lib/services/remote_webrtc_session.dart")
OLD_CONSTRUCTOR = '''  HydraWebRtcSession({Stream<Map<String, dynamic>>? nativeEvents})
    : _nativeEvents = nativeEvents ??
          FlutterWebRTCEventChannel.instance.handleEvents.stream;
'''
NEW_CONSTRUCTOR = '''  HydraWebRtcSession({Stream<Map<String, dynamic>>? nativeEvents})
    : _nativeEventsOverride = nativeEvents;
'''
OLD_FIELD = '  final Stream<Map<String, dynamic>> _nativeEvents;\n'
NEW_FIELD = '  final Stream<Map<String, dynamic>>? _nativeEventsOverride;\n'
OLD_SUBSCRIPTION = '''    _nativeEventSubscription ??= _nativeEvents.listen(
      _handleNativeCaptureEvent,
    );
'''
NEW_SUBSCRIPTION = '''    _nativeEventSubscription ??= (
      _nativeEventsOverride ??
      FlutterWebRTCEventChannel.instance.handleEvents.stream
    ).listen(
      _handleNativeCaptureEvent,
    );
'''


def _replace_exact(source: str, old: str, new: str, label: str) -> str:
    if new in source:
        return source
    count = source.count(old)
    if count != 1:
        raise RuntimeError(f"{label}: expected exactly one known source block, found {count}")
    return source.replace(old, new, 1)


def patch(source: str) -> tuple[str, bool]:
    if NEW_CONSTRUCTOR not in source and OLD_CONSTRUCTOR not in source:
        raise RuntimeError("unknown HydraWebRtcSession constructor; refusing to guess")
    if NEW_FIELD not in source and OLD_FIELD not in source:
        raise RuntimeError("unknown native event stream field; refusing to guess")
    if NEW_SUBSCRIPTION not in source and OLD_SUBSCRIPTION not in source:
        raise RuntimeError("unknown native event subscription block; refusing to guess")

    updated = _replace_exact(source, OLD_CONSTRUCTOR, NEW_CONSTRUCTOR,
                             "defer EventChannel constructor access")
    updated = _replace_exact(updated, OLD_FIELD, NEW_FIELD,
                             "store optional injected event stream")
    updated = _replace_exact(updated, OLD_SUBSCRIPTION, NEW_SUBSCRIPTION,
                             "resolve native EventChannel at capture start")

    # The constructor must not touch the platform EventChannel. The only
    # singleton access belongs to _startHostCapture, after the app is running.
    ctor_start = updated.index("  HydraWebRtcSession({")
    ctor_end = updated.index("  static const String _kwinCaptureFailedEvent", ctor_start)
    ctor = updated[ctor_start:ctor_end]
    if "FlutterWebRTCEventChannel.instance" in ctor:
        raise RuntimeError("EventChannel still accessed eagerly from constructor")
    if updated.count("FlutterWebRTCEventChannel.instance.handleEvents.stream") != 1:
        raise RuntimeError("expected exactly one lazy EventChannel access")
    if updated.count("_nativeEventSubscription ??= (") != 1:
        raise RuntimeError("expected exactly one lazy subscription point")
    if "await _cancelNativeCaptureSubscription();" not in updated:
        raise RuntimeError("native event subscription cancellation was lost")
    return updated, updated != source


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--project", required=True, type=Path)
    args = parser.parse_args()
    project = args.project.expanduser().resolve()
    path = project / TARGET
    if not path.is_file():
        raise RuntimeError(f"source file not found: {path}")
    source = path.read_text(encoding="utf-8")
    updated, changed = patch(source)
    if not changed:
        print("PHASE3_LAZY_EVENT_CHANNEL_ALREADY_APPLIED")
        print(f"SOURCE_SHA256={hashlib.sha256(path.read_bytes()).hexdigest()}")
        return 0

    stamp = dt.datetime.now().strftime("%Y%m%d_%H%M%S")
    backup_dir = project / f"_phase3_lazy_event_channel_backup_{stamp}"
    backup_file = backup_dir / TARGET
    backup_file.parent.mkdir(parents=True, exist_ok=False)
    shutil.copy2(path, backup_file)
    temporary = path.with_suffix(path.suffix + ".v10tmp")
    try:
        temporary.write_text(updated, encoding="utf-8", newline="")
        temporary.replace(path)
        verified, changed_again = patch(path.read_text(encoding="utf-8"))
        if changed_again or verified != path.read_text(encoding="utf-8"):
            raise RuntimeError("post-write idempotence verification failed")
    except Exception:
        if temporary.exists():
            temporary.unlink()
        shutil.copy2(backup_file, path)
        raise

    print(f"PHASE3_LAZY_EVENT_CHANNEL_PATCHED backup={backup_dir}")
    print(f"SOURCE_SHA256={hashlib.sha256(path.read_bytes()).hexdigest()}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
