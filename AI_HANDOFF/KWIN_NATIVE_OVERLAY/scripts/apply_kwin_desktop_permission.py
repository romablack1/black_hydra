#!/usr/bin/env python3
"""Register the BLACK HYDRA executable for KWin's app-scoped Screencast interface."""
from __future__ import annotations

import argparse
import json
import shutil
from datetime import datetime
from pathlib import Path

APP_ID = "com.blackhydra.black_hydra"
KW_KEY = "X-KDE-Wayland-Interfaces"
KW_VALUE = "zkde_screencast_unstable_v1"

OLD_INSTALLER_AWK = '''awk -v exec_path="$APP_EXEC" '
  /^Exec=/ { print "Exec=\\\"" exec_path "\\\""; replaced=1; next }
  { print }
  END { if (!replaced) { print "Exec=\\\"" exec_path "\\\"" } }
' "$DESKTOP_SOURCE" > "$DESKTOP_DIR/$APP_ID.desktop"'''

NEW_INSTALLER_AWK = '''awk -v exec_path="$APP_EXEC" '
  /^Exec=/ { print "Exec=\\\"" exec_path "\\\""; replaced=1; next }
  /^X-KDE-Wayland-Interfaces=/ {
    print "X-KDE-Wayland-Interfaces=zkde_screencast_unstable_v1"
    interface=1
    next
  }
  { print }
  END {
    if (!replaced) { print "Exec=\\\"" exec_path "\\\"" }
    if (!interface) { print "X-KDE-Wayland-Interfaces=zkde_screencast_unstable_v1" }
  }
' "$DESKTOP_SOURCE" > "$DESKTOP_DIR/$APP_ID.desktop"'''


# Newer +39 installer variant. It already passes the exact KWin interface key
# to AWK and rewrites both Exec= and X-KDE-Wayland-Interfaces= in the output.
CURRENT_INSTALLER_AWK = r'''awk -v exec_path="$APP_EXEC" -v kwin_interfaces="$KWIN_WAYLAND_INTERFACES" '
  /^Exec=/ {
    print "Exec=\"" exec_path "\""
    exec_done=1
    next
  }
  /^X-KDE-Wayland-Interfaces=/ {
    if (!kwin_done) print "X-KDE-Wayland-Interfaces=" kwin_interfaces
    kwin_done=1
    next
  }
  { print }
  END {
    if (!exec_done) print "Exec=\"" exec_path "\""
    if (!kwin_done) print "X-KDE-Wayland-Interfaces=" kwin_interfaces
  }
' "$DESKTOP_SOURCE" > "$DESKTOP_DIR/$APP_ID.desktop"'''
CURRENT_INSTALLER_MARKER = 'KWIN_WAYLAND_INTERFACES="zkde_screencast_unstable_v1"'


def patch_desktop(path: Path) -> bytes:
    lines = path.read_text(encoding="utf-8").splitlines()
    indexes = [i for i, line in enumerate(lines) if line.startswith(KW_KEY + "=")]
    if len(indexes) > 1:
        raise RuntimeError(f"{path}: multiple {KW_KEY} keys; refusing ambiguous desktop entry")
    wanted = KW_VALUE
    if indexes:
        values = [value.strip() for value in lines[indexes[0]].split("=", 1)[1].split(",") if value.strip()]
        if wanted not in values:
            values.append(wanted)
        lines[indexes[0]] = f"{KW_KEY}={','.join(values)}"
    else:
        # Put the app-scoped interface grant alongside its existing KDE metadata.
        anchor = f"X-KDE-DBUS-Restricted-Interfaces=org.kde.KWin.ScreenShot2"
        hits = [i for i, line in enumerate(lines) if line == anchor]
        if len(hits) != 1:
            raise RuntimeError(f"{path}: expected exactly one known KWin helper-interface anchor")
        lines.insert(hits[0] + 1, f"{KW_KEY}={wanted}")
    if sum(1 for line in lines if line.startswith(KW_KEY + "=")) != 1:
        raise RuntimeError(f"{path}: failed to produce exactly one {KW_KEY} key")
    text = "\n".join(lines) + "\n"
    return text.encode("utf-8")


def patch_installer(path: Path) -> bytes:
    text = path.read_text(encoding="utf-8")

    # Idempotent current form produced by this patcher.
    if NEW_INSTALLER_AWK in text:
        return text.encode("utf-8")

    # A newer +39 installer already carries the same app-scoped permission.
    # Accept only the complete known form, not a loose occurrence in comments.
    has_current_permission = (
        CURRENT_INSTALLER_MARKER in text
        and CURRENT_INSTALLER_AWK in text
        and 'APP_EXEC="$APP_DIR/black_hydra"' in text
        and r'APP_EXEC="${APP_EXEC//\\/\\\\}"' in text
        and r'APP_EXEC="${APP_EXEC//\"/\\\"}"' in text
    )
    if has_current_permission:
        return text.encode("utf-8")

    # Previous installer form: the template is patched below, and this AWK
    # rewrite is upgraded to also inject the interface key if the bundle's
    # desktop template predates the permission key.
    count = text.count(OLD_INSTALLER_AWK)
    if count == 1:
        text = text.replace(OLD_INSTALLER_AWK, NEW_INSTALLER_AWK, 1)
        return text.encode("utf-8")

    raise RuntimeError(
        f"{path}: main-desktop installer logic is neither the known legacy AWK "
        f"(matches={count}) nor the recognized current +39 permission-aware AWK; "
        "refusing blind modification"
    )


def atomic_write(path: Path, data: bytes) -> None:
    temp = path.with_name(path.name + ".kwin-permission.tmp")
    temp.write_bytes(data)
    temp.replace(path)


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--project", required=True, type=Path)
    args = ap.parse_args()
    project = args.project.expanduser().resolve()
    targets = {
        project / "linux/runner" / f"{APP_ID}.desktop": patch_desktop,
        project / "scripts/install-linux-user.sh": patch_installer,
    }
    before: dict[Path, bytes] = {}
    after: dict[Path, bytes] = {}
    for path, patch in targets.items():
        if not path.is_file():
            raise RuntimeError(f"Required KWin desktop permission file missing: {path}")
        old = path.read_bytes()
        before[path] = old
        after[path] = patch(path)
    if all(before[path] == after[path] for path in targets):
        print("KWIN_DESKTOP_SCREENCAST_PERMISSION_ALREADY_REGISTERED".upper())
        return 0

    stamp = datetime.now().strftime("%Y%m%d_%H%M%S")
    backup = project / f"_kwin_desktop_permission_backup_{stamp}"
    backup.mkdir(parents=True, exist_ok=False)
    manifest = []
    for path, old in before.items():
        rel = path.relative_to(project)
        dest = backup / rel
        dest.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(path, dest)
        manifest.append({"path": str(rel), "sha256_before": __import__("hashlib").sha256(old).hexdigest()})
    (backup / "manifest.json").write_text(json.dumps(manifest, indent=2), encoding="utf-8")
    try:
        for path, data in after.items():
            atomic_write(path, data)
    except Exception:
        for path, old in before.items():
            atomic_write(path, old)
        raise
    print(f"KWIN_DESKTOP_SCREENCAST_PERMISSION_PATCHED backup={backup}".upper())
    print(f"DESKTOP_KEY={KW_KEY}={KW_VALUE}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
