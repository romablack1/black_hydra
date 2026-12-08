#!/usr/bin/env python3
"""Limit Phase 4 Flutter analysis to first-party application lib/ and test/."""
from __future__ import annotations

import argparse
import datetime as dt
import hashlib
import os
import re
import shutil
import stat
from pathlib import Path

CANDIDATE_NAMES = (
    "run_phase_4.sh",
    "run_phase4.sh",
    "run_phase_4_validation.sh",
)
ANALYZE_LINE = re.compile(r"^(?P<indent>[ \t]*)flutter[ \t]+analyze\b(?P<tail>.*)$")
MARKER = "# PHASE4_ANALYZE_SCOPE_V12: first-party lib/ and test/ only"


def sha256(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def locate_runner(project: Path) -> Path:
    scripts = project / "AI_HANDOFF" / "scripts"
    preferred = [scripts / name for name in CANDIDATE_NAMES if (scripts / name).is_file()]
    if len(preferred) == 1:
        return preferred[0]
    if len(preferred) > 1:
        raise RuntimeError("multiple Phase-4 runner candidates found; refusing ambiguous edit")

    discovered: list[Path] = []
    if scripts.is_dir():
        for path in scripts.glob("*.sh"):
            try:
                text = path.read_text(encoding="utf-8")
            except (OSError, UnicodeDecodeError):
                continue
            if "ANALYZE_RC=" in text and re.search(r"(?m)^\s*flutter\s+analyze\b", text):
                discovered.append(path)
    if len(discovered) != 1:
        raise RuntimeError(
            "could not identify exactly one Phase-4 runner containing ANALYZE_RC and flutter analyze"
        )
    return discovered[0]


def patch_text(text: str) -> tuple[str, bool]:
    if MARKER in text:
        # Still validate that the command remains correctly scoped.
        scoped = re.findall(r"(?m)^\s*flutter\s+analyze\s+lib\s+test\b", text)
        if len(scoped) != 1:
            raise RuntimeError("V12 marker exists but scoped analyzer command is missing or ambiguous")
        return text, False

    lines = text.splitlines(keepends=True)
    matches: list[int] = []
    for i, line in enumerate(lines):
        if ANALYZE_LINE.match(line.rstrip("\r\n")):
            matches.append(i)
    if len(matches) != 1:
        raise RuntimeError(f"expected exactly one standalone 'flutter analyze' command, found {len(matches)}")

    idx = matches[0]
    line = lines[idx]
    body = line.rstrip("\r\n")
    ending = line[len(body):]
    match = ANALYZE_LINE.match(body)
    assert match is not None
    tail = match.group("tail")
    if re.search(r"(?:^|\s)(?:lib|test)(?:/|\s|$)", tail):
        raise RuntimeError("analyzer command already has a target path, but not the exact V12 scope")

    # Keep every existing flag and redirection; insert targets immediately
    # after the command name. This transforms e.g.:
    #   flutter analyze --no-pub >> \"$LOG\" 2>&1
    # into:
    #   flutter analyze lib test --no-pub >> \"$LOG\" 2>&1
    lines[idx] = f"{match.group('indent')}flutter analyze lib test{tail}{ending}"

    # Marker is comment-only and sits beside the command; it does not change execution.
    comment = f"{match.group('indent')}{MARKER}\n"
    lines.insert(idx, comment)
    updated = "".join(lines)
    if updated.count(MARKER) != 1:
        raise RuntimeError("V12 marker insertion failed")
    if len(re.findall(r"(?m)^\s*flutter\s+analyze\s+lib\s+test\b", updated)) != 1:
        raise RuntimeError("post-patch analyzer scope verification failed")
    return updated, True


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--project", required=True, type=Path)
    args = parser.parse_args()
    project = args.project.expanduser().resolve()
    if not (project / "pubspec.yaml").is_file():
        raise RuntimeError(f"not a Flutter project: {project}")

    target = locate_runner(project)
    original_bytes = target.read_bytes()
    original = original_bytes.decode("utf-8")
    updated, changed = patch_text(original)
    if not changed:
        print("PHASE4_ANALYZE_SCOPE_V12_ALREADY_APPLIED")
        print(f"RUNNER={target.relative_to(project)}")
        print(f"SHA256={sha256(target)}")
        return 0

    stamp = dt.datetime.now().strftime("%Y%m%d_%H%M%S")
    backup_root = project / f"_phase4_analyze_scope_v12_backup_{stamp}"
    backup = backup_root / target.relative_to(project)
    backup.parent.mkdir(parents=True, exist_ok=False)
    shutil.copy2(target, backup)
    mode = stat.S_IMODE(target.stat().st_mode)
    temporary = target.with_name(target.name + ".v12tmp")
    try:
        temporary.write_text(updated, encoding="utf-8", newline="")
        os.chmod(temporary, mode)
        os.replace(temporary, target)
        actual = target.read_text(encoding="utf-8")
        checked, changed_again = patch_text(actual)
        if changed_again or checked != actual:
            raise RuntimeError("post-write idempotency verification failed")
    except Exception:
        if temporary.exists():
            temporary.unlink()
        shutil.copy2(backup, target)
        raise

    print(f"PHASE4_ANALYZE_SCOPE_V12_PATCHED backup={backup_root}")
    print(f"RUNNER={target.relative_to(project)}")
    print(f"RUNNER_SHA256={sha256(target)}")
    print("ANALYZE_TARGETS=lib test")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except Exception as exc:
        print(f"ERROR: {exc}", file=__import__("sys").stderr)
        raise SystemExit(2)
