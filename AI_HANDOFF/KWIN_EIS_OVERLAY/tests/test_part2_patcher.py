#!/usr/bin/env python3
import hashlib
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
OVERLAY = HERE.parent
PATCHER = OVERLAY / "patcher/apply_part2.py"
ROLLBACK = OVERLAY / "patcher/rollback_part2.py"
FIXTURE = HERE / "fixtures/project"


def run(cmd):
    p = subprocess.run(cmd, text=True, capture_output=True)
    if p.returncode:
        raise AssertionError(f"command failed: {cmd}\nstdout={p.stdout}\nstderr={p.stderr}")
    return p.stdout + p.stderr


def sha(p: Path):
    return hashlib.sha256(p.read_bytes()).hexdigest()


def main():
    with tempfile.TemporaryDirectory(prefix="bh-part2-patcher-") as temp:
        project = Path(temp) / "PROJECT_SOURCE"
        shutil.copytree(FIXTURE, project)
        before = {
            p.relative_to(project): sha(p)
            for p in project.rglob("*") if p.is_file()
        }
        output = run([sys.executable, str(PATCHER), "--project", str(project)])
        assert "BLACK_HYDRA_PART2_APPLIED" in output
        assert (project / "lib/services/kde_remote_desktop_input.dart").is_file()
        dart_input = (project / "lib/services/kde_remote_desktop_input.dart").read_text()
        assert "WebRTC.invokeMethod<Map<dynamic, dynamic>, Map<String, Object?>>" in dart_input
        assert "WebRTC.invokeMethod<bool, dynamic>(_activeMethod)" in dart_input
        assert "WebRTC.invokeMethod<bool, dynamic>(_stopMethod)" in dart_input
        assert "WebRTC.invokeMethod<bool, Map<String, Object?>>(_sendMethod" in dart_input
        assert (project / "test/kde_remote_desktop_storage_test.dart").is_file()
        assert (project / "test/kde_remote_desktop_input_test.dart").is_file()
        patched_host = (project / "lib/services/host_server.dart").read_text()
        assert "unawaited(_startRemoteDesktopInput())" in patched_host
        assert (project / "third_party/flutter_webrtc_local/common/cpp/src/kde_remote_desktop_eis.cc").is_file()
        cc = (project / "third_party/flutter_webrtc_local/common/cpp/src/flutter_webrtc.cc").read_text()
        cmake = (project / "third_party/flutter_webrtc_local/linux/CMakeLists.txt").read_text()
        assert "blackHydraRemoteDesktopStart" in cc
        assert "blackHydraRemoteDesktopSend" in cc
        assert "blackHydraRemoteDesktopIsActive" in cc
        assert cc.count("kde_remote_desktop_eis_.Stop();") == 2  # method + destructor
        assert "PkgConfig::LIBEI" in cmake and "PkgConfig::GIO_UNIX" in cmake
        assert "BLACK_HYDRA_HAVE_KDE_EIS=1" in cmake
        header = (project / "third_party/flutter_webrtc_local/common/cpp/include/flutter_webrtc.h").read_text()
        assert "#ifdef BLACK_HYDRA_HAVE_KDE_EIS" in header

        # User's successful Phase-2 compatibility repair changes the Part-2
        # EIS translation unit from <ei.h> to <libei.h>. Phase 3 must preserve
        # that exact known intermediate, then the normalized-input patcher
        # upgrades it to the final region-aware implementation.
        previous_eis = (OVERLAY / "tests/fixtures/kde_remote_desktop_eis.part2.cc").read_bytes()
        repaired_eis = previous_eis.replace(b"#include <ei.h>", b"#include <libei.h>")
        assert hashlib.sha256(repaired_eis).hexdigest() == "2273999ca3661762703474768cd65fb448cf04ce099a595214064b91e29ead5d"
        with tempfile.TemporaryDirectory(prefix="bh-part2-phase2-intermediate-") as phase2_temp:
            phase2_project = Path(phase2_temp) / "PROJECT_SOURCE"
            shutil.copytree(FIXTURE, phase2_project)
            phase2_plugin = phase2_project / "third_party/flutter_webrtc_local"
            phase2_dest = phase2_plugin / "common/cpp/src/kde_remote_desktop_eis.cc"
            phase2_dest.parent.mkdir(parents=True, exist_ok=True)
            phase2_dest.write_bytes(repaired_eis)
            phase2_output = run([sys.executable, str(PATCHER), "--project", str(phase2_project)])
            assert "PART2_PHASE2_LIBEI_HEADER_REPAIR_PRESERVED_OK" in phase2_output
            assert phase2_dest.read_bytes() == repaired_eis

        output2 = run([sys.executable, str(PATCHER), "--project", str(project)])
        assert "BLACK_HYDRA_PART2_ALREADY_APPLIED" in output2
        run([sys.executable, str(ROLLBACK), "--project", str(project)])
        for rel, digest in before.items():
            p = project / rel
            assert p.is_file() and sha(p) == digest, f"rollback mismatch: {rel}"
        assert not (project / "lib/services/kde_remote_desktop_input.dart").exists()
        assert not (project / "third_party/flutter_webrtc_local/common/cpp/src/kde_remote_desktop_eis.cc").exists()
        assert not (project / "test/kde_remote_desktop_input_test.dart").exists()
    print("PART2_PATCHER_ROLLBACK_FIXTURE_OK")


if __name__ == "__main__":
    main()
