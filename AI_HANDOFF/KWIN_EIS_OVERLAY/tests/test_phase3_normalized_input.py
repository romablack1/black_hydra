#!/usr/bin/env python3
from __future__ import annotations

import argparse
import hashlib
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PATCHER = ROOT / "patcher/apply_phase3_normalized_input.py"
PROJECT_SOURCE: Path | None = None


class Phase3NormalizedInputTests(unittest.TestCase):
    def test_phase2_libei_header_intermediate_is_an_allowed_input_to_phase3(self):
        import importlib.util
        import sys

        spec = importlib.util.spec_from_file_location("phase3_patcher", PATCHER)
        module = importlib.util.module_from_spec(spec)
        sys.modules[spec.name] = module
        assert spec.loader is not None
        spec.loader.exec_module(module)
        self.assertEqual(
            module.KNOWN_PHASE2_LIBEI_EIS_CPP_SHA256,
            "2273999ca3661762703474768cd65fb448cf04ce099a595214064b91e29ead5d",
        )
        self.assertIn(
            module.KNOWN_PHASE2_LIBEI_EIS_CPP_SHA256,
            {module.EXPECTED_PLUGIN_CPP, module.KNOWN_PHASE2_LIBEI_EIS_CPP_SHA256},
        )

    def test_native_uses_normalized_coordinates_and_fails_closed(self):
        cpp = (ROOT / "native/kde_remote_desktop_eis.cc").read_text()
        self.assertIn('if (input.type == "absolute")', cpp)
        self.assertIn('FindSingleRegionTarget(EI_DEVICE_CAP_POINTER_ABSOLUTE)', cpp)
        self.assertIn('target.ambiguous || !target.device || !target.region', cpp)
        self.assertIn('ei_region_get_x(target.region) + nx * (width - 1u)', cpp)
        self.assertIn('ei_device_pointer_motion_absolute(target.device, x, y)', cpp)
        self.assertIn('if (input.type == "absolute-pixel")', cpp)
        self.assertNotIn('ei_region_convert_point(region, &x, &y)', cpp)

    def test_touch_requires_unique_region_and_uses_desktop_wide_coords(self):
        cpp = (ROOT / "native/kde_remote_desktop_eis.cc").read_text()
        self.assertGreaterEqual(cpp.count('FindSingleRegionTarget(EI_DEVICE_CAP_TOUCH)'), 2)
        touch = cpp.split('if (input.type == "touch-down" || input.type == "touch-move" ||', 1)[1].split('static gboolean OnInputInvoke', 1)[0]
        self.assertIn('ei_region_get_x(region) + nx * (width - 1u)', touch)
        self.assertIn('ei_region_contains(region, x, y)', touch)
        self.assertNotIn('ei_region_convert_point(region, &x, &y)', touch)

    def test_ui_sends_normalized_fields_for_both_direct_move_and_click(self):
        ui = (ROOT / "application/lib/screens/remote_tools_screen.dart").read_text()
        self.assertIn('_normalizedDesktopInputCoordinate(\n        remote.dx, _remoteScreenWidth, size.width)', ui)
        self.assertIn("'normalizedX': _normalizedDesktopInputCoordinate(", ui)
        self.assertEqual(ui.count("'normalizedY': _normalizedDesktopInputCoordinate("), 2)

    def test_ui_patcher_structurally_preserves_both_known_plus39_revisions(self):
        import importlib.util
        import sys

        spec = importlib.util.spec_from_file_location("phase3_patcher", PATCHER)
        module = importlib.util.module_from_spec(spec)
        sys.modules[spec.name] = module
        assert spec.loader is not None
        spec.loader.exec_module(module)

        for fixture_name in (
            "remote_tools_screen.plus39.dart",
            "remote_tools_screen.handoff_plus39.dart",
        ):
            with self.subTest(fixture=fixture_name):
                original = (ROOT / "tests/fixtures" / fixture_name).read_text()
                patched = module.patch_ui(original)
                self.assertIn("_webrtcSession.onFirstFrameRendered = ()", patched)
                self.assertIn("_webrtcSession.firstFrameRendered", patched)
                self.assertEqual(patched.count("_normalizedDesktopInputCoordinate("), 5)
                self.assertIn("_sendDirectClick(remote, 'left', surfaceSize)", patched)
                self.assertIn("_sendDirectClick(remote, 'right', surfaceSize)", patched)
                # Preserve the source revision's original presentation instead of
                # replacing the whole file with another branch's target snapshot.
                for preserved_visual in ("Icons.play_arrow", "Icons.refresh"):
                    if preserved_visual in original:
                        self.assertIn(preserved_visual, patched)
                for preserved_status in ("JPEG-режим: ожидаем кадры HOST", "JPEG preview активен"):
                    if preserved_status in original:
                        self.assertIn(preserved_status, patched)
                self.assertEqual(module.patch_ui(patched), patched)

    def test_dart_api_distinguishes_new_and_legacy_coordinate_units(self):
        dart = (ROOT / "application/lib/services/kde_remote_desktop_input.dart").read_text()
        self.assertIn("moveAbsoluteNormalized(int x, int y)", dart)
        self.assertIn("_send('absolute', x: x, y: y)", dart)
        self.assertIn("_send('absolute-pixel', x: x, y: y)", dart)

    def test_patcher_is_idempotent_and_creates_backup(self):
        if PROJECT_SOURCE is None:
            self.skipTest("Pass --project with a real Phase-2-applied project to run the portable patcher fixture")
        source = PROJECT_SOURCE
        required = {
            "plugin C++": source / "third_party/flutter_webrtc_local/common/cpp/src/kde_remote_desktop_eis.cc",
            "Dart service": source / "lib/services/kde_remote_desktop_input.dart",
            "remote-tools UI": source / "lib/screens/remote_tools_screen.dart",
            "HostServer": source / "lib/services/host_server.dart",
        }
        missing = [f"{label}: {path}" for label, path in required.items() if not path.is_file()]
        if missing:
            self.fail("Phase-2 project is incomplete; required source files missing:\n" + "\n".join(missing))

        with tempfile.TemporaryDirectory(prefix="blackhydra-phase3-fixture-") as td:
            project = Path(td)
            plugin = project / "third_party/flutter_webrtc_local"
            (plugin / "common/cpp/src").mkdir(parents=True)
            (plugin / "pubspec.yaml").write_text("name: flutter_webrtc\nversion: 1.7.0\n", encoding="utf-8")

            copies = {
                required["plugin C++"]: plugin / "common/cpp/src/kde_remote_desktop_eis.cc",
                required["Dart service"]: project / "lib/services/kde_remote_desktop_input.dart",
                required["remote-tools UI"]: project / "lib/screens/remote_tools_screen.dart",
                required["HostServer"]: project / "lib/services/host_server.dart",
            }
            for src, dst in copies.items():
                dst.parent.mkdir(parents=True, exist_ok=True)
                shutil.copy2(src, dst)
            before = {dst: dst.read_bytes() for dst in copies.values()}

            first = subprocess.run(
                ["python3", str(PATCHER), "--project", str(project)],
                capture_output=True, text=True, check=False,
            )
            self.assertEqual(first.returncode, 0, first.stdout + first.stderr)
            first_patched = "PHASE3_NORMALIZED_INPUT_PATCHED" in first.stdout
            first_already = "PHASE3_NORMALIZED_INPUT_ALREADY_APPLIED" in first.stdout
            self.assertNotEqual(
                first_patched,
                first_already,
                "patcher must report exactly one valid state: " + first.stdout,
            )

            backups = list(project.glob("_black_hydra_phase3_backup_*"))
            if first_patched:
                self.assertEqual(len(backups), 1)
                for path, old_bytes in before.items():
                    saved = backups[0] / path.relative_to(project)
                    self.assertTrue(saved.is_file(), f"missing backup for {path}")
                    self.assertEqual(saved.read_bytes(), old_bytes, f"backup changed for {path}")
            else:
                # The test fixture was copied from an already Phase-3-patched
                # PROJECT_SOURCE. A no-op is correct and must not create backup.
                self.assertEqual(len(backups), 0)
                self.assertEqual(
                    (plugin / "common/cpp/src/kde_remote_desktop_eis.cc").read_bytes(),
                    (ROOT / "native/kde_remote_desktop_eis.cc").read_bytes(),
                )
                self.assertEqual(
                    (project / "lib/services/kde_remote_desktop_input.dart").read_bytes(),
                    (ROOT / "application/lib/services/kde_remote_desktop_input.dart").read_bytes(),
                )
            expected_backup_count = 1 if first_patched else 0

            second = subprocess.run(
                ["python3", str(PATCHER), "--project", str(project)],
                capture_output=True, text=True, check=False,
            )
            self.assertEqual(second.returncode, 0, second.stdout + second.stderr)
            self.assertIn("PHASE3_NORMALIZED_INPUT_ALREADY_APPLIED", second.stdout)
            self.assertEqual(len(list(project.glob("_black_hydra_phase3_backup_*"))), expected_backup_count)

            self.assertEqual(
                (project / "third_party/flutter_webrtc_local/common/cpp/src/kde_remote_desktop_eis.cc").read_bytes(),
                (ROOT / "native/kde_remote_desktop_eis.cc").read_bytes(),
            )
            patched_ui = (project / "lib/screens/remote_tools_screen.dart").read_text()
            self.assertIn("_webrtcSession.onFirstFrameRendered = ()", patched_ui)
            self.assertIn("_webrtcSession.firstFrameRendered", patched_ui)
            self.assertIn("_sendDirectClick(remote, 'left', surfaceSize)", patched_ui)
            self.assertTrue(
                "Icons.play_arrow" in patched_ui or "Icons.refresh" in patched_ui
            )


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="Phase 3 normalized EIS source and patcher tests")
    parser.add_argument("--project", type=Path, help="Phase-2-applied project to use as an isolated patcher fixture")
    args = parser.parse_args()
    if args.project is not None:
        PROJECT_SOURCE = args.project.expanduser().resolve()
    unittest.main(argv=[__file__], verbosity=2)
