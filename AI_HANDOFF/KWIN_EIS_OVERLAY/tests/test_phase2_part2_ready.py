#!/usr/bin/env python3
from __future__ import annotations

import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
VERIFIER = ROOT / "patcher/verify_phase2_part2_ready.py"


class Phase2Part2ReadyTests(unittest.TestCase):
    def make_project(self, root: Path) -> None:
        files = {
            "lib/services/host_server.dart": """
class Host {
  _remoteDesktopInput = KdeRemoteDesktopInput();
  unawaited(_startRemoteDesktopInput());
  _remoteDesktopInput.key(code, down);
  _remoteDesktopInput.button(button, true);
}
""",
            "lib/services/app_storage.dart": """
Future<void> saveKdeRemoteDesktopRestoreToken(String token) async {}
Future<String?> readKdeRemoteDesktopRestoreToken() async => null;
""",
            "lib/services/kde_remote_desktop_input.dart": "// fixed generic API\n",
            "third_party/flutter_webrtc_local/pubspec.yaml": "name: flutter_webrtc\nversion: 1.7.0\n",
            "third_party/flutter_webrtc_local/common/cpp/src/kde_remote_desktop_eis.cc": """
#include <libei.h>
void Start() { SelectDevices(); Start(); ConnectToEIS(); persist_mode(); restore_token(); }
""",
            "third_party/flutter_webrtc_local/common/cpp/include/kde_remote_desktop_eis.h": "class KdeRemoteDesktopEis {};\n",
            "third_party/flutter_webrtc_local/common/cpp/include/flutter_webrtc.h": "#include \\\"kde_remote_desktop_eis.h\\\"\nKdeRemoteDesktopEis kde_remote_desktop_eis_;\n",
            "third_party/flutter_webrtc_local/common/cpp/src/flutter_webrtc.cc": """
blackHydraRemoteDesktopStart blackHydraRemoteDesktopStop
blackHydraRemoteDesktopSend blackHydraRemoteDesktopIsActive
""",
            "third_party/flutter_webrtc_local/linux/CMakeLists.txt": """
../common/cpp/src/kde_remote_desktop_eis.cc
pkg_check_modules(LIBEI REQUIRED IMPORTED_TARGET libei-1.0)
pkg_check_modules(GIO_UNIX REQUIRED IMPORTED_TARGET gio-unix-2.0)
BLACK_HYDRA_HAVE_KDE_EIS=1
zkde-screencast-unstable-v1-protocol.c
BLACK_HYDRA_KWIN_PROTOCOL_C
""",
        }
        for rel, content in files.items():
            path = root / rel
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(content, encoding="utf-8")

    def test_exact_phase2_part2_markers_are_accepted_read_only(self):
        with tempfile.TemporaryDirectory(prefix="bh-phase2-part2-ready-") as temp_dir:
            project = Path(temp_dir)
            self.make_project(project)
            before = {p: p.read_bytes() for p in project.rglob("*") if p.is_file()}
            result = subprocess.run(
                [sys.executable, str(VERIFIER), "--project", str(project)],
                capture_output=True, text=True, check=False,
            )
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertIn("PHASE2_PART2_ALREADY_APPLIED_CONFIRMED_SKIP_REAPPLICATION_OK", result.stdout)
            after = {p: p.read_bytes() for p in project.rglob("*") if p.is_file()}
            self.assertEqual(before, after, "preflight must be read-only")

    def test_missing_native_cmake_wiring_fails_closed(self):
        with tempfile.TemporaryDirectory(prefix="bh-phase2-part2-incomplete-") as temp_dir:
            project = Path(temp_dir)
            self.make_project(project)
            cmake = project / "third_party/flutter_webrtc_local/linux/CMakeLists.txt"
            cmake.write_text("pkg_check_modules(LIBEI REQUIRED IMPORTED_TARGET libei-1.0)\n", encoding="utf-8")
            before = cmake.read_bytes()
            result = subprocess.run(
                [sys.executable, str(VERIFIER), "--project", str(project)],
                capture_output=True, text=True, check=False,
            )
            self.assertEqual(result.returncode, 2)
            self.assertIn("PHASE2_PART2_PREFLIGHT_FAILED_NO_FILES_CHANGED", result.stdout)
            self.assertEqual(cmake.read_bytes(), before)


if __name__ == "__main__":
    unittest.main(verbosity=2)
