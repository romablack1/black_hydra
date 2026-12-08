#!/usr/bin/env python3
"""Limit flutter_webrtc's forced <cstdint> include to C++ compilation only.

The local flutter_webrtc 1.7.0 Linux plugin also compiles wayland-scanner's
private-code output as C. A target-wide `-include cstdint` breaks that C source.
This patch uses CMake COMPILE_LANGUAGE generator expressions so the two
arguments are emitted only for CXX translation units.
"""
from __future__ import annotations

import argparse
import datetime as dt
import re
import shutil
from pathlib import Path

OLD_BLOCK = re.compile(
    r'(?m)^(?P<indent>[ \t]*)if\(CMAKE_CXX_COMPILER_ID MATCHES "GNU\|Clang"\)[ \t]*\r?\n'
    r'(?P=indent)[ \t]*target_compile_options\(\$\{PLUGIN_NAME\} PRIVATE -include cstdint\)[ \t]*\r?\n'
    r'(?P=indent)endif\(\)[ \t]*'
)

NEW_BLOCK = '''if(CMAKE_CXX_COMPILER_ID MATCHES "GNU|Clang")
  # The bundled libwebrtc headers need <cstdint>, but the generated Wayland
  # private-code source is C. Apply both -include arguments only to C++ files.
  target_compile_options(${PLUGIN_NAME} PRIVATE
    "$<$<COMPILE_LANGUAGE:CXX>:-include>"
    "$<$<COMPILE_LANGUAGE:CXX>:cstdint>"
  )
endif()'''


def require(condition: bool, message: str) -> None:
    if not condition:
        raise RuntimeError(message)


def atomic_write(path: Path, text: str) -> None:
    temp = path.with_name(path.name + ".cxx-cstdint.tmp")
    temp.write_text(text, encoding="utf-8", newline="\n")
    temp.replace(path)


def patch_text(source: str) -> tuple[str, bool]:
    if '"$<$<COMPILE_LANGUAGE:CXX>:-include>"' in source and '"$<$<COMPILE_LANGUAGE:CXX>:cstdint>"' in source:
        require(not OLD_BLOCK.search(source), "Both old and new cstdint compile-option blocks are present")
        return source, False

    matches = list(OLD_BLOCK.finditer(source))
    require(len(matches) == 1,
            f"Expected exactly one target-wide -include cstdint block; found {len(matches)}")
    match = matches[0]
    indent = match.group("indent")
    replacement = "\n".join((indent + line if line else line) for line in NEW_BLOCK.splitlines())
    updated = source[:match.start()] + replacement + source[match.end():]

    require(not OLD_BLOCK.search(updated), "Target-wide -include cstdint block remains after patch")
    require(updated.count('"$<$<COMPILE_LANGUAGE:CXX>:-include>"') == 1,
            "CXX-only -include generator expression missing or duplicated")
    require(updated.count('"$<$<COMPILE_LANGUAGE:CXX>:cstdint>"') == 1,
            "CXX-only cstdint generator expression missing or duplicated")
    return updated, True


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--project", required=True, type=Path)
    args = parser.parse_args()

    project = args.project.expanduser().resolve()
    plugin = project / "third_party/flutter_webrtc_local"
    version_file = plugin / "pubspec.yaml"
    cmake_file = plugin / "linux/CMakeLists.txt"

    require(version_file.is_file(), f"Local plugin not found: {version_file}")
    version_lines = version_file.read_text(encoding="utf-8").splitlines()
    require(any(line.strip() == "version: 1.7.0" for line in version_lines),
            "This patch is pinned to flutter_webrtc 1.7.0")
    require(cmake_file.is_file(), f"Plugin CMake file not found: {cmake_file}")

    original = cmake_file.read_text(encoding="utf-8")
    updated, changed = patch_text(original)
    if not changed:
        print("PHASE2_CXX_ONLY_CSTDINT_ALREADY_FIXED")
        print(f"CMAKE={cmake_file}")
        return 0

    stamp = dt.datetime.now().strftime("%Y%m%d_%H%M%S_%f")
    backup_root = project / f"_phase2_cxx_cstdint_backup_{stamp}"
    backup = backup_root / "third_party/flutter_webrtc_local/linux/CMakeLists.txt"
    backup.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(cmake_file, backup)
    atomic_write(cmake_file, updated)

    # Verify the generated plugin symlink resolves to the same edited source,
    # when Flutter has already created it.
    symlink_cmake = project / "linux/flutter/ephemeral/.plugin_symlinks/flutter_webrtc/linux/CMakeLists.txt"
    if symlink_cmake.exists():
        require(symlink_cmake.resolve() == cmake_file.resolve(),
                "Flutter plugin CMake symlink does not point to the patched local plugin")
        symlink_text = symlink_cmake.read_text(encoding="utf-8")
        require('"$<$<COMPILE_LANGUAGE:CXX>:-include>"' in symlink_text and
                '"$<$<COMPILE_LANGUAGE:CXX>:cstdint>"' in symlink_text,
                "Flutter plugin symlink does not expose the patched CMake file")

    print("PHASE2_CXX_ONLY_CSTDINT_PATCHED")
    print(f"BACKUP={backup}")
    print(f"PATCHED={cmake_file.relative_to(project)}")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except Exception as error:
        print(f"ERROR: {error}")
        raise SystemExit(2)
