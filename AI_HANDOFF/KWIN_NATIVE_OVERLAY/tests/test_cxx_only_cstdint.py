#!/usr/bin/env python3
"""Regression test for C++-only cstdint force-include in flutter_webrtc."""
from __future__ import annotations

import importlib.util
import json
import os
import shlex
import sys
import shutil
import subprocess
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
PATCHER = HERE.parent / "scripts/fix_cxx_only_cstdint.py"
spec = importlib.util.spec_from_file_location("fix_cxx_only_cstdint", PATCHER)
assert spec and spec.loader
patcher = importlib.util.module_from_spec(spec)
spec.loader.exec_module(patcher)


def run(command: list[str], cwd: Path | None = None) -> str:
    completed = subprocess.run(command, cwd=cwd, text=True, stdout=subprocess.PIPE,
                               stderr=subprocess.STDOUT, check=True)
    return completed.stdout


def main() -> None:
    cmake = shutil.which("cmake")
    ninja = shutil.which("ninja")
    cc = shutil.which("clang") or shutil.which("gcc") or shutil.which("cc")
    cxx = shutil.which("clang++") or shutil.which("g++") or shutil.which("c++")
    assert cmake and ninja and cc and cxx, "cmake, ninja, C and C++ compilers are required"

    with tempfile.TemporaryDirectory(prefix="phase2-cxx-cstdint-") as temp_name:
        temp = Path(temp_name)
        project = temp / "project"
        plugin = project / "third_party/flutter_webrtc_local"
        (plugin / "linux").mkdir(parents=True)
        (plugin / "pubspec.yaml").write_text("name: flutter_webrtc\nversion: 1.7.0\n", encoding="utf-8")
        cmake_file = plugin / "linux/CMakeLists.txt"
        original_cmake = (
            'if(CMAKE_CXX_COMPILER_ID MATCHES "GNU|Clang")\n'
            '  target_compile_options(${PLUGIN_NAME} PRIVATE -include cstdint)\n'
            'endif()\n')
        cmake_file.write_text(original_cmake, encoding="utf-8")

        first_apply = run([sys.executable, str(PATCHER), "--project", str(project)])
        assert "PHASE2_CXX_ONLY_CSTDINT_PATCHED" in first_apply, first_apply
        backups = list(project.glob("_phase2_cxx_cstdint_backup_*/third_party/flutter_webrtc_local/linux/CMakeLists.txt"))
        assert len(backups) == 1, backups
        assert backups[0].read_text(encoding="utf-8") == original_cmake
        patched = cmake_file.read_text(encoding="utf-8")
        patched_again = run([sys.executable, str(PATCHER), "--project", str(project)])
        assert "PHASE2_CXX_ONLY_CSTDINT_ALREADY_FIXED" in patched_again, patched_again
        assert cmake_file.read_text(encoding="utf-8") == patched
        assert len(list(project.glob("_phase2_cxx_cstdint_backup_*/third_party/flutter_webrtc_local/linux/CMakeLists.txt"))) == 1
        assert "target_compile_options(${PLUGIN_NAME} PRIVATE -include cstdint)" not in patched

        build_project = temp / "cmake_probe"
        build_project.mkdir()
        (build_project / "probe.c").write_text(
            "int phase2_c_probe(void) { return 7; }\n", encoding="utf-8")
        (build_project / "probe.cpp").write_text(
            "int phase2_cpp_probe() { return sizeof(std::uint32_t) == 4 ? 0 : 1; }\n",
            encoding="utf-8")
        (build_project / "CMakeLists.txt").write_text(
            "cmake_minimum_required(VERSION 3.20)\n"
            "project(phase2_language_flag_probe LANGUAGES C CXX)\n"
            "add_library(language_probe OBJECT probe.c probe.cpp)\n"
            'if(CMAKE_CXX_COMPILER_ID MATCHES "GNU|Clang")\n'
            "  target_compile_options(language_probe PRIVATE\n"
            '    "$<$<COMPILE_LANGUAGE:CXX>:-include>"\n'
            '    "$<$<COMPILE_LANGUAGE:CXX>:cstdint>"\n'
            "  )\n"
            "endif()\n", encoding="utf-8")

        build = build_project / "build"
        run([cmake, "-S", str(build_project), "-B", str(build), "-G", "Ninja",
             f"-DCMAKE_C_COMPILER={cc}", f"-DCMAKE_CXX_COMPILER={cxx}",
             "-DCMAKE_EXPORT_COMPILE_COMMANDS=ON"])
        commands = json.loads((build / "compile_commands.json").read_text(encoding="utf-8"))
        c_command = next(item["command"] for item in commands if item["file"].endswith("probe.c"))
        cpp_command = next(item["command"] for item in commands if item["file"].endswith("probe.cpp"))
        c_args = shlex.split(c_command)
        cpp_args = shlex.split(cpp_command)
        assert "-include" not in c_args and "cstdint" not in c_args, c_command
        assert "-include" in cpp_args and "cstdint" in cpp_args, cpp_command
        run([cmake, "--build", str(build), "--verbose"])

    print("PHASE2_CXX_ONLY_CSTDINT_PATCHER_APPLY_BACKUP_IDEMPOTENCY_OK")
    print("PHASE2_C_COMPILE_COMMAND_HAS_NO_CXX_FORCE_INCLUDE_OK")
    print("PHASE2_CXX_COMPILE_COMMAND_KEEPS_CSTDINT_FORCE_INCLUDE_OK")
    print("PHASE2_C_AND_CXX_BUILD_FIXTURE_OK")


if __name__ == "__main__":
    main()
