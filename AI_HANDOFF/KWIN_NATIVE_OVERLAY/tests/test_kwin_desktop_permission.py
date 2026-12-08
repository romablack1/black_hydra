#!/usr/bin/env python3
from __future__ import annotations

import importlib.util
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PATCHER = ROOT / "scripts/apply_kwin_desktop_permission.py"
FIXTURE = ROOT / "tests/fixtures/desktop_permission"

spec = importlib.util.spec_from_file_location("kwin_desktop_permission", PATCHER)
module = importlib.util.module_from_spec(spec)
sys.modules[spec.name] = module
assert spec.loader is not None
spec.loader.exec_module(module)


class KWinDesktopPermissionTests(unittest.TestCase):
    def make_project(self, installer_name: str, root: Path) -> tuple[Path, Path, bytes, bytes]:
        project = root / "PROJECT_SOURCE"
        (project / "linux/runner").mkdir(parents=True)
        (project / "scripts").mkdir(parents=True)
        desktop_fixture = FIXTURE / "linux/runner/com.blackhydra.black_hydra.desktop"
        installer_fixture = FIXTURE / "scripts" / installer_name
        desktop = project / "linux/runner/com.blackhydra.black_hydra.desktop"
        installer = project / "scripts/install-linux-user.sh"
        shutil.copy2(desktop_fixture, desktop)
        shutil.copy2(installer_fixture, installer)
        return project, desktop, desktop.read_bytes(), installer.read_bytes()

    def run_patcher(self, project: Path) -> subprocess.CompletedProcess[str]:
        return subprocess.run(
            [sys.executable, str(PATCHER), "--project", str(project)],
            capture_output=True, text=True, check=False,
        )

    def test_newer_plus39_permission_aware_installer_is_accepted(self):
        """The current +39 installer already writes both app-scoped keys."""
        with tempfile.TemporaryDirectory(prefix="bh-kwin-current-installer-") as temp_dir:
            project, desktop, original_desktop, original_installer = self.make_project(
                "install-linux-user.current-modern.sh", Path(temp_dir)
            )
            installer = project / "scripts/install-linux-user.sh"
            self.assertIn(module.CURRENT_INSTALLER_MARKER, installer.read_text())
            self.assertIn(module.CURRENT_INSTALLER_AWK, installer.read_text())

            first = self.run_patcher(project)
            self.assertEqual(first.returncode, 0, first.stdout + first.stderr)
            self.assertIn("KWIN_DESKTOP_SCREENCAST_PERMISSION_PATCHED", first.stdout)
            self.assertEqual(
                desktop.read_text().count("X-KDE-Wayland-Interfaces=zkde_screencast_unstable_v1"),
                1,
            )
            # This installer already implements the permission-aware output; leave it byte-identical.
            self.assertEqual(installer.read_bytes(), original_installer)

            # Exercise the two-argument AWK rule used by this current installer.
            out = project / "installed-applications"
            out.mkdir()
            script = "\n".join([
                f"APP_EXEC='{project}/.local/opt/black-hydra/black_hydra'",
                'KWIN_WAYLAND_INTERFACES="zkde_screencast_unstable_v1"',
                f"DESKTOP_SOURCE='{desktop}'",
                f"DESKTOP_DIR='{out}'",
                "APP_ID='com.blackhydra.black_hydra'",
                module.CURRENT_INSTALLER_AWK,
            ])
            simulated = subprocess.run(["bash", "-c", script], capture_output=True, text=True, check=False)
            self.assertEqual(simulated.returncode, 0, simulated.stdout + simulated.stderr)
            installed = (out / "com.blackhydra.black_hydra.desktop").read_text()
            self.assertIn(f'Exec="{project}/.local/opt/black-hydra/black_hydra"', installed)
            self.assertIn("X-KDE-Wayland-Interfaces=zkde_screencast_unstable_v1", installed)

            backups = list(project.glob("_kwin_desktop_permission_backup_*"))
            self.assertEqual(len(backups), 1)
            self.assertEqual(
                (backups[0] / "linux/runner/com.blackhydra.black_hydra.desktop").read_bytes(),
                original_desktop,
            )
            self.assertEqual(
                (backups[0] / "scripts/install-linux-user.sh").read_bytes(),
                original_installer,
            )

            second = self.run_patcher(project)
            self.assertEqual(second.returncode, 0, second.stdout + second.stderr)
            self.assertIn("KWIN_DESKTOP_SCREENCAST_PERMISSION_ALREADY_REGISTERED", second.stdout)
            self.assertEqual(len(list(project.glob("_kwin_desktop_permission_backup_*"))), 1)

    def test_legacy_installer_is_upgraded_to_explicit_permission_aware_awk(self):
        with tempfile.TemporaryDirectory(prefix="bh-kwin-legacy-installer-") as temp_dir:
            project, desktop, original_desktop, original_installer = self.make_project(
                "install-linux-user.legacy.sh", Path(temp_dir)
            )
            installer = project / "scripts/install-linux-user.sh"
            first = self.run_patcher(project)
            self.assertEqual(first.returncode, 0, first.stdout + first.stderr)
            self.assertIn("KWIN_DESKTOP_SCREENCAST_PERMISSION_PATCHED", first.stdout)
            self.assertNotEqual(installer.read_bytes(), original_installer)
            self.assertIn("X-KDE-Wayland-Interfaces=zkde_screencast_unstable_v1", installer.read_text())
            self.assertIn(module.NEW_INSTALLER_AWK, installer.read_text())
            self.assertEqual(
                desktop.read_text().count("X-KDE-Wayland-Interfaces=zkde_screencast_unstable_v1"),
                1,
            )
            self.assertEqual(len(list(project.glob("_kwin_desktop_permission_backup_*"))), 1)

    def test_unknown_installer_variant_fails_closed_without_changes(self):
        with tempfile.TemporaryDirectory(prefix="bh-kwin-unknown-installer-") as temp_dir:
            project, desktop, original_desktop, _ = self.make_project(
                "install-linux-user.current-modern.sh", Path(temp_dir)
            )
            installer = project / "scripts/install-linux-user.sh"
            installer.write_text("#!/usr/bin/env bash\n# unknown custom installer\n", encoding="utf-8")
            original_installer = installer.read_bytes()

            first = self.run_patcher(project)
            self.assertNotEqual(first.returncode, 0)
            self.assertIn("refusing blind modification", first.stderr)
            self.assertEqual(desktop.read_bytes(), original_desktop)
            self.assertEqual(installer.read_bytes(), original_installer)
            self.assertEqual(len(list(project.glob("_kwin_desktop_permission_backup_*"))), 0)


if __name__ == "__main__":
    unittest.main(verbosity=2)
