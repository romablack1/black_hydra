#!/usr/bin/env python3
"""Repair the duplicate first-frame declarations created by the V8/+39 patcher.

This is deliberately fail-closed and only accepts the exact, recognized V8
corruption pattern or an already repaired V9 state.
"""
from __future__ import annotations

import argparse
import datetime as dt
import shutil
from pathlib import Path
import re

# PHASE3_FIRST_FRAME_REPAIR_V11_LAZY_COMPAT


def _remove_second_occurrence(text: str, token: str, label: str) -> str:
    count = text.count(token)
    if count == 1:
        return text
    if count != 2:
        raise RuntimeError(f"{label}: expected one or two occurrences, found {count}")
    first = text.find(token)
    second = text.find(token, first + len(token))
    # Keep the original +39 occurrence (the first for declarations/getters).
    return text[:second] + text[second + len(token):]


def _matching_brace(text: str, open_pos: int) -> int:
    """Return the matching } for a known simple Dart method body."""
    depth = 0
    for pos in range(open_pos, len(text)):
        char = text[pos]
        if char == "{":
            depth += 1
        elif char == "}":
            depth -= 1
            if depth == 0:
                return pos + 1
    raise RuntimeError("unterminated _handleFirstFrameRendered method")


def _remove_v8_duplicate_original_handler(text: str) -> str:
    pattern = "  void _handleFirstFrameRendered() {\n"
    starts = [m.start() for m in re.finditer(re.escape(pattern), text)]
    if len(starts) == 1:
        return text
    if len(starts) != 2:
        raise RuntimeError(f"first-frame handler: expected one or two definitions, found {len(starts)}")
    enqueue = text.find("  Future<T> _enqueue<T>(Future<T> Function() operation) {")
    if enqueue < 0 or not (starts[0] < enqueue < starts[1]):
        raise RuntimeError("duplicate first-frame handlers do not match known V8 insertion layout")
    open_pos = text.find("{", starts[1])
    end = _matching_brace(text, open_pos)
    # Keep the new guarded V8 handler (before _enqueue); remove the older
    # original handler that followed it, so the callback points to one method.
    while end < len(text) and text[end] in " \t":
        end += 1
    if end < len(text) and text[end] == "\n":
        end += 1
    if end < len(text) and text[end] == "\n":
        end += 1
    return text[:starts[1]] + text[end:]


def _repair_session(path: Path) -> tuple[str, bool]:
    src = path.read_text()
    original = src

    # The original +39 class already has one backing field. V8 only duplicated
    # the callback declaration, getter, handler, registration and reset line.
    if src.count("  bool _firstFrameRendered = false;\n") != 1:
        raise RuntimeError("backing first-frame state field is not the known +39 revision")

    src = _remove_second_occurrence(
        src, "  void Function()? onFirstFrameRendered;\n", "first-frame callback field"
    )
    src = _remove_second_occurrence(
        src, "  bool get firstFrameRendered => _firstFrameRendered;\n", "first-frame getter"
    )

    assignment = "    remoteRenderer.onFirstFrameRendered = _handleFirstFrameRendered;\n"
    assignment_count = src.count(assignment)
    if assignment_count == 2:
        # V8 inserted a callback registration before _rendererInitialized=true;
        # preserve the original +39 registration after the initialization flag.
        init_block = (
            "    await remoteRenderer.initialize();\n"
            + assignment
            + "    _rendererInitialized = true;\n"
            + assignment
        )
        fixed_block = (
            "    await remoteRenderer.initialize();\n"
            "    _rendererInitialized = true;\n"
            + assignment
        )
        if src.count(init_block) != 1:
            raise RuntimeError("duplicate renderer callback registrations do not match known V8 layout")
        src = src.replace(init_block, fixed_block, 1)
    elif assignment_count != 1:
        raise RuntimeError(f"renderer callback registration: expected one or two, found {assignment_count}")

    src = _remove_v8_duplicate_original_handler(src)

    # V8 inserted a second reset before the native event-subscription cleanup;
    # keep the original +39 reset that follows that cleanup.
    reset_start = src.find("  Future<void> _resetInternal() async {\n")
    reset_end = src.find("  Future<void> close()", reset_start)
    if reset_start < 0 or reset_end < 0:
        raise RuntimeError("could not find known _resetInternal section")
    reset_section = src[reset_start:reset_end]
    reset_line = "    _firstFrameRendered = false;\n"
    reset_count = reset_section.count(reset_line)
    if reset_count == 2:
        reset_section = reset_section.replace(reset_line, "", 1)
        src = src[:reset_start] + reset_section + src[reset_end:]
    elif reset_count != 1:
        raise RuntimeError(f"_resetInternal first-frame reset: expected one or two, found {reset_count}")

    # Preserve the Phase-3 event path and the lifecycle improvements it added.
    required = {
        "KWin native failure event": "blackHydraKWinCaptureFailed",
        "new remote stream reset": (
            "          _firstFrameRendered = false;\n"
            "          remoteRenderer.srcObject = event.streams.first;\n"
        ),
        "renderer callback detach": "        remoteRenderer.onFirstFrameRendered = null;\n",
        "host recovery callback": "void Function(String reason)? onCaptureFailed;",
    }
    for label, token in required.items():
        count = src.count(token)
        if count != 1:
            raise RuntimeError(f"{label}: expected exactly one marker after repair, found {count}")

    legacy_subscription = "_nativeEventSubscription ??= _nativeEvents.listen("
    lazy_subscription = (
        "_nativeEventSubscription ??= (\n"
        "      _nativeEventsOverride ??\n"
        "      FlutterWebRTCEventChannel.instance.handleEvents.stream\n"
        "    ).listen("
    )
    subscription_count = src.count(legacy_subscription) + src.count(lazy_subscription)
    if subscription_count != 1:
        raise RuntimeError(
            "native event subscription: expected exactly one known legacy or lazy marker, "
            f"found {subscription_count}"
        )

    for label, token in {
        "first-frame field": "  bool _firstFrameRendered = false;\n",
        "first-frame callback field": "  void Function()? onFirstFrameRendered;\n",
        "first-frame getter": "  bool get firstFrameRendered => _firstFrameRendered;\n",
        "renderer callback registration": assignment,
        "first-frame handler": "  void _handleFirstFrameRendered() {\n",
    }.items():
        if src.count(token) != 1:
            raise RuntimeError(f"{label}: normalization did not produce exactly one occurrence")

    if "remoteRenderer.srcObject == null || _firstFrameRendered" not in src:
        raise RuntimeError("guarded first-frame handler was not preserved")
    return src, src != original


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--project", type=Path, required=True)
    args = parser.parse_args()
    project = args.project.expanduser().resolve()
    session = project / "lib/services/remote_webrtc_session.dart"
    patcher = project / "AI_HANDOFF/KWIN_NATIVE_OVERLAY/scripts/apply_kwin_runtime_recovery.py"
    v9_patcher = project / "AI_HANDOFF/KWIN_NATIVE_OVERLAY/scripts/apply_kwin_runtime_recovery_v9.py"
    if not session.is_file() or not patcher.is_file() or not v9_patcher.is_file():
        raise RuntimeError("required source or V9 patcher file is missing")

    repaired, source_changed = _repair_session(session)
    old_patcher = patcher.read_text()
    new_patcher = v9_patcher.read_text()
    patcher_changed = old_patcher != new_patcher

    if not source_changed and not patcher_changed:
        print("V9_FIRST_FRAME_DUPLICATE_REPAIR_ALREADY_APPLIED")
        return 0

    # Recognize the known old patcher or the V9 patcher; reject unrelated edits.
    if patcher_changed and "and \"_handleFirstFrameRendered\" in session_text" not in old_patcher:
        if "KWIN_RUNTIME_RECOVERY_V9" not in old_patcher:
            raise RuntimeError("unknown recovery patcher revision; refusing to overwrite it")

    stamp = dt.datetime.now().strftime("%Y%m%d_%H%M%S")
    backup = project / f"_phase3_first_frame_v9_backup_{stamp}"
    backup.mkdir(parents=True, exist_ok=False)
    shutil.copy2(session, backup / "remote_webrtc_session.dart")
    shutil.copy2(patcher, backup / "apply_kwin_runtime_recovery.py")
    try:
        if source_changed:
            tmp = session.with_suffix(session.suffix + ".v9tmp")
            tmp.write_text(repaired)
            tmp.replace(session)
        if patcher_changed:
            tmp = patcher.with_suffix(patcher.suffix + ".v9tmp")
            tmp.write_text(new_patcher)
            tmp.replace(patcher)
    except Exception:
        shutil.copy2(backup / "remote_webrtc_session.dart", session)
        shutil.copy2(backup / "apply_kwin_runtime_recovery.py", patcher)
        raise

    print(f"V9_FIRST_FRAME_DUPLICATES_REPAIRED backup={backup}")
    print(f"SOURCE_CHANGED={int(source_changed)} PATCHER_CHANGED={int(patcher_changed)}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
