from __future__ import annotations
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / "scripts/repair_phase2_build_compat.py"
KWINTEMPLATE = (ROOT / "linux/kwin_screencast_capture.cc").read_text()
EISTEMPLATE = (ROOT.parent / "KWIN_EIS_OVERLAY/native/kde_remote_desktop_eis.cc").read_text()

with tempfile.TemporaryDirectory(prefix="bh-phase2-hotfix-") as temp:
    project = Path(temp)
    plugin = project / "third_party/flutter_webrtc_local"
    (plugin / "linux").mkdir(parents=True)
    (plugin / "common/cpp/src").mkdir(parents=True)
    (plugin / "pubspec.yaml").write_text("name: flutter_webrtc\nversion: 1.7.0\n")

    # Simulate the old, already-applied plugin copy that produced the user's build errors.
    old_kwin = KWINTEMPLATE.replace(
        "  const spa_pod* params[1] = {nullptr};", "  const spa_pod* params[1];", 1
    ).replace(
        "params[0] = static_cast<const spa_pod*>(spa_pod_builder_add_object(",
        "params[0] = spa_pod_builder_add_object(", 1
    )
    old_kwin = old_kwin.replace(
        "          &default_size, &minimum_size, &maximum_size),",
        "          &SPA_RECTANGLE(1920, 1080), &SPA_RECTANGLE(2, 2), &SPA_RECTANGLE(kMaxVideoWidth, kMaxVideoHeight)),",
        1
    ).replace(
        "          &default_framerate, &minimum_framerate, &maximum_framerate)));",
        "          &SPA_FRACTION(30, 1), &SPA_FRACTION(1, 1), &SPA_FRACTION(60, 1)));",
        1
    )
    (plugin / "linux/kwin_screencast_capture.cc").write_text(old_kwin)
    (plugin / "common/cpp/src/kde_remote_desktop_eis.cc").write_text(EISTEMPLATE.replace("#include <libei.h>", "#include <ei.h>", 1))
    (plugin / "linux/CMakeLists.txt").write_text(
        'pkg_check_modules(LIBEI REQUIRED IMPORTED_TARGET libei-1.0)\n'
        '  set(BLACK_HYDRA_KWIN_PROTOCOL_CPP "${CMAKE_CURRENT_BINARY_DIR}/zkde-screencast-unstable-v1-protocol.cpp")\n'
    )

    first = subprocess.run([sys.executable, str(SCRIPT), "--project", str(project)], capture_output=True, text=True)
    assert first.returncode == 0, first.stdout + first.stderr
    repaired_kwin = (plugin / "linux/kwin_screencast_capture.cc").read_text()
    repaired_eis = (plugin / "common/cpp/src/kde_remote_desktop_eis.cc").read_text()
    repaired_cmake = (plugin / "linux/CMakeLists.txt").read_text()
    assert "static_cast<const spa_pod*>" in repaired_kwin
    assert "const spa_rectangle default_size{" in repaired_kwin
    assert "SPA_RECTANGLE(" not in repaired_kwin
    assert "#include <libei.h>" in repaired_eis and "#include <ei.h>" not in repaired_eis
    assert "-Wno-error=unused-const-variable" in repaired_cmake
    assert len(list(project.glob("_phase2_build_hotfix_backup_*"))) == 1

    second = subprocess.run([sys.executable, str(SCRIPT), "--project", str(project)], capture_output=True, text=True)
    assert second.returncode == 0, second.stdout + second.stderr
    assert "PHASE2_BUILD_COMPAT_ALREADY_FIXED" in second.stdout
    assert len(list(project.glob("_phase2_build_hotfix_backup_*"))) == 1

print("PHASE2_BUILD_HOTFIX_FIXTURE_IDEMPOTENCY_BACKUP_OK")
