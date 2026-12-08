#!/usr/bin/env python3
"""Repair known C++ build incompatibilities in BLACK HYDRA's local flutter_webrtc 1.7.0 copy."""
from __future__ import annotations
import argparse
import datetime as dt
import shutil
from pathlib import Path


def require(ok: bool, message: str) -> None:
    if not ok:
        raise RuntimeError(message)


def atomic_write(path: Path, data: str) -> None:
    tmp = path.with_name(path.name + ".phase2-hotfix.tmp")
    tmp.write_text(data, encoding="utf-8")
    tmp.replace(path)


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--project", required=True, type=Path)
    args = ap.parse_args()
    project = args.project.expanduser().resolve()
    overlay = Path(__file__).resolve().parents[1]
    plugin = project / "third_party/flutter_webrtc_local"
    version_file = plugin / "pubspec.yaml"
    require(version_file.is_file(), f"Local plugin missing: {version_file}")
    require(any(line.strip() == "version: 1.7.0" for line in version_file.read_text().splitlines()),
            "This repair is pinned to flutter_webrtc 1.7.0")

    kwin_path = plugin / "linux/kwin_screencast_capture.cc"
    eis_path = plugin / "common/cpp/src/kde_remote_desktop_eis.cc"
    cmake_path = plugin / "linux/CMakeLists.txt"
    for path in (kwin_path, eis_path, cmake_path):
        require(path.is_file(), f"Expected already-applied native overlay file is missing: {path}")

    kwin_old = kwin_path.read_text(encoding="utf-8")
    kwin_template = (overlay / "linux/kwin_screencast_capture.cc").read_text(encoding="utf-8")
    start_marker = "  uint8_t pod_buffer[2048]{};"
    end_marker = "  const int connect_result = pw_stream_connect("
    require("KWinScreencastCapture::Start" in kwin_old,
            "Installed KWin source does not match expected overlay; refusing to overwrite")
    require(kwin_old.count(start_marker) == 1 and kwin_old.count(end_marker) == 1,
            "PipeWire SPA format block is not unique; refusing blind replacement")
    require(kwin_template.count(start_marker) == 1 and kwin_template.count(end_marker) == 1,
            "Canonical overlay SPA format block is invalid")
    old_start = kwin_old.index(start_marker)
    old_end = kwin_old.index(end_marker, old_start)
    new_start = kwin_template.index(start_marker)
    new_end = kwin_template.index(end_marker, new_start)
    canonical_block = kwin_template[new_start:new_end]
    kwin_new = kwin_old[:old_start] + canonical_block + kwin_old[old_end:]
    require("static_cast<const spa_pod*>" in canonical_block,
            "Canonical block lacks explicit spa_pod pointer conversion")
    require("const spa_rectangle default_size{" in canonical_block and
            "const spa_fraction default_framerate{" in canonical_block,
            "Canonical block lacks stable SPA value objects")

    eis_old = eis_path.read_text(encoding="utf-8")
    require('"kde_remote_desktop_eis.h"' in eis_old,
            "Installed EIS source does not match expected native overlay")
    eis_new = eis_old.replace("#include <ei.h>", "#include <libei.h>")
    require("#include <libei.h>" in eis_new,
            "EIS source must include the installed public libei header <libei.h>")

    cmake_old = cmake_path.read_text(encoding="utf-8")
    require("BLACK_HYDRA_KWIN_PROTOCOL_CPP" in cmake_old,
            "KWin generated protocol CMake target was not applied")
    require("pkg_check_modules(LIBEI REQUIRED IMPORTED_TARGET libei-1.0)" in cmake_old,
            "EIS libei CMake dependency is missing; apply Part 2 first")
    cmake_marker = '  set(BLACK_HYDRA_KWIN_PROTOCOL_CPP "${CMAKE_CURRENT_BINARY_DIR}/zkde-screencast-unstable-v1-protocol.cpp")\n'
    if "-Wno-error=unused-const-variable" in cmake_old:
        cmake_new = cmake_old
    else:
        require(cmake_old.count(cmake_marker) == 1,
                "Cannot locate generated protocol source variable; refusing blind CMake edit")
        cmake_new = cmake_old.replace(
            cmake_marker,
            cmake_marker +
            '  # wayland-scanner emits an intentionally unreferenced interface descriptor.\n'
            '  # Keep project-wide -Werror intact; downgrade only this generated source warning.\n'
            '  set_source_files_properties("${BLACK_HYDRA_KWIN_PROTOCOL_CPP}" PROPERTIES\n'
            '    COMPILE_OPTIONS "-Wno-error=unused-const-variable")\n',
            1)

    changes = [(kwin_path, kwin_old, kwin_new),
               (eis_path, eis_old, eis_new),
               (cmake_path, cmake_old, cmake_new)]
    changed = [(p, old, new) for p, old, new in changes if old != new]
    if not changed:
        print("PHASE2_BUILD_COMPAT_ALREADY_FIXED")
        return 0

    stamp = dt.datetime.now().strftime("%Y%m%d_%H%M%S_%f")
    backup_root = project / f"_phase2_build_hotfix_backup_{stamp}"
    for path, old, new in changed:
        rel = path.relative_to(project)
        backup = backup_root / rel
        backup.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(path, backup)
    for path, old, new in changed:
        atomic_write(path, new)
    print("PHASE2_BUILD_COMPAT_REPAIRED")
    print(f"BACKUP={backup_root}")
    for path, _, _ in changed:
        print(f"PATCHED={path.relative_to(project)}")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except Exception as exc:
        print(f"ERROR: {exc}")
        raise SystemExit(2)
