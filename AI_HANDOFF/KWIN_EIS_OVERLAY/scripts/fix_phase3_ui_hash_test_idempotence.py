#!/usr/bin/env python3
"""Make the Phase-3 UI hash regression test idempotent for the exact known target.

Only the test assertion is changed. The application source and Phase-3 patcher
are not modified. Unknown UI hashes remain rejected.
"""
from __future__ import annotations

import argparse
import hashlib
import re
import shutil
from datetime import datetime
from pathlib import Path

BASE_UI_SHA256 = "66b81ebc5ec13304163445b6d5d5068f729838131c88dbb6f10997ae9842ace6"
PATCHED_UI_SHA256 = "f492cf2d56af8d45d9792b6419bbe4051ab896d8d61fa550ce87ef8c695aa791"
TEST_REL = Path("AI_HANDOFF/KWIN_EIS_OVERLAY/tests/test_phase3_ui_hash_hotfix.py")
UI_REL = Path("lib/screens/remote_tools_screen.dart")


def sha256(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def patch_test_text(text: str) -> tuple[str, bool]:
    # Confirm the existing test still names the exact pristine +39 revision.
    if BASE_UI_SHA256 not in text or "KNOWN_UI" not in text:
        raise RuntimeError(
            "UI hash test is not the expected V5 revision; refusing to edit an unknown test"
        )

    pattern = re.compile(
        r"(?m)^(?P<indent>[ \t]*)self\.assertEqual\(sha\(source_bytes\),\s*KNOWN_UI\)[ \t]*$"
    )
    matches = list(pattern.finditer(text))
    if not matches:
        # Idempotent path: whitespace/indentation may differ, but the assertion
        # shape and both exact accepted states must still match this hotfix.
        already_fixed = re.search(
            r"self\.assertIn\(\s*sha\(source_bytes\),\s*"
            + re.escape(f'(KNOWN_UI, "{PATCHED_UI_SHA256}")')
            + r"\s*,\s*"
            + re.escape('"Only the exact original +39 UI or exact Phase-3 target is accepted"')
            + r",?\s*\)",
            text,
        )
        if already_fixed:
            return text, False
        raise RuntimeError(
            "Expected single source-hash assertion was not found; test file was not changed"
        )
    if len(matches) != 1:
        raise RuntimeError(
            f"Expected exactly one UI source-hash assertion, found {len(matches)}; refusing edit"
        )

    match = matches[0]
    indent = match.group("indent")
    replacement = (
        f"{indent}self.assertIn(\n"
        f"{indent}    sha(source_bytes),\n"
        f'{indent}    (KNOWN_UI, "{PATCHED_UI_SHA256}"),\n'
        f'{indent}    "Only the exact original +39 UI or exact Phase-3 target is accepted",\n'
        f"{indent})"
    )
    updated = text[: match.start()] + replacement + text[match.end() :]
    compile(updated, str(TEST_REL), "exec")
    return updated, True


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--project", required=True, type=Path)
    args = ap.parse_args()

    project = args.project.expanduser().resolve()
    test_path = project / TEST_REL
    ui_path = project / UI_REL
    if not test_path.is_file():
        raise RuntimeError(f"V5 UI hash test not found: {test_path}")
    if not ui_path.is_file():
        raise RuntimeError(f"Project UI not found: {ui_path}")

    ui_hash = sha256(ui_path.read_bytes())
    allowed = {BASE_UI_SHA256, PATCHED_UI_SHA256}
    if ui_hash not in allowed:
        raise RuntimeError(
            "remote_tools_screen.dart имеет неизвестный SHA-256; тест не будет ослаблен.\n"
            f"current_sha256={ui_hash}"
        )

    original = test_path.read_text(encoding="utf-8")
    updated, changed = patch_test_text(original)
    if not changed:
        print("PHASE3_UI_HASH_TEST_IDEMPOTENCE_ALREADY_FIXED")
        print(f"REMOTE_TOOLS_UI_SHA256={ui_hash}")
        return 0

    stamp = datetime.now().strftime("%Y%m%d_%H%M%S")
    backup = test_path.with_name(test_path.name + f".bak_phase3_ui_hash_v7_{stamp}")
    shutil.copy2(test_path, backup)
    temp = test_path.with_name(test_path.name + ".v7.tmp")
    temp.write_text(updated, encoding="utf-8", newline="")
    temp.replace(test_path)

    # Verify the edited test is syntactically valid and the hash pair is explicit.
    compile(test_path.read_text(encoding="utf-8"), str(test_path), "exec")
    final_text = test_path.read_text(encoding="utf-8")
    if PATCHED_UI_SHA256 not in final_text or BASE_UI_SHA256 not in final_text:
        raise RuntimeError("Post-write verification failed; expected hashes are not both present")

    print(f"PHASE3_UI_HASH_TEST_IDEMPOTENCE_FIXED backup={backup}")
    print(f"REMOTE_TOOLS_UI_SHA256={ui_hash}")
    print(f"ACCEPTED_KNOWN_UI_SHA256={BASE_UI_SHA256}")
    print(f"ACCEPTED_PATCHED_UI_SHA256={PATCHED_UI_SHA256}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
