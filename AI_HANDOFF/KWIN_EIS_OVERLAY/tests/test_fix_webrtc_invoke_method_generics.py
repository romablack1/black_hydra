#!/usr/bin/env python3
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
FIXER = HERE.parent / "patcher/fix_webrtc_invoke_method_generics.py"
SOURCE = (HERE.parent / "native/kde_remote_desktop_input.dart").read_text(encoding="utf-8")
FIXED = (
    "WebRTC.invokeMethod<Map<dynamic, dynamic>, Map<String, Object?>>(",
    "WebRTC.invokeMethod<bool, dynamic>(_activeMethod)",
    "WebRTC.invokeMethod<bool, dynamic>(_stopMethod)",
    "WebRTC.invokeMethod<bool, Map<String, Object?>>(_sendMethod, <String, Object?>{",
)
OLD = (
    "WebRTC.invokeMethod<Map<dynamic, dynamic>>(",
    "WebRTC.invokeMethod<bool>(_activeMethod)",
    "WebRTC.invokeMethod<bool>(_stopMethod)",
    "WebRTC.invokeMethod<bool>(_sendMethod, <String, Object?>{",
)


def run(cmd):
    result = subprocess.run(cmd, text=True, capture_output=True)
    if result.returncode:
        raise AssertionError(f"{cmd}\nstdout={result.stdout}\nstderr={result.stderr}")
    return result.stdout + result.stderr


def make_old(source: str) -> str:
    out = source
    for fixed, old in zip(FIXED, OLD):
        assert out.count(fixed) == 1
        out = out.replace(fixed, old, 1)
    return out


def main():
    with tempfile.TemporaryDirectory(prefix="bh-webrtc-generic-fix-") as temp:
        project = Path(temp) / "PROJECT_SOURCE"
        targets = (
            Path("lib/services/kde_remote_desktop_input.dart"),
            Path("AI_HANDOFF/KWIN_EIS_OVERLAY/native/kde_remote_desktop_input.dart"),
            Path("AI_HANDOFF/KWIN_EIS_OVERLAY/application/lib/services/kde_remote_desktop_input.dart"),
        )
        for rel in targets:
            path = project / rel
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(make_old(SOURCE), encoding="utf-8")
        plugin = project / "third_party/flutter_webrtc_local/lib/src/native/utils.dart"
        plugin.parent.mkdir(parents=True, exist_ok=True)
        plugin.write_text("static Future<T?> invokeMethod<T, P>(String methodName, [P? param]) async => null;\n", encoding="utf-8")
        output = run([sys.executable, str(FIXER), "--project", str(project)])
        assert "WEBRTC_INVOKE_METHOD_GENERICS_FIXED files=3" in output
        for rel in targets:
            text = (project / rel).read_text(encoding="utf-8")
            for call in FIXED:
                assert text.count(call) == 1
            for call in OLD:
                assert call not in text
        output = run([sys.executable, str(FIXER), "--project", str(project)])
        assert "WEBRTC_INVOKE_METHOD_GENERICS_ALREADY_FIXED" in output
        backups = list((project / "AI_HANDOFF/KWIN_EIS_OVERLAY_BACKUP").glob("invoke_method_generics_*"))
        assert len(backups) == 1
        assert (backups[0] / "manifest.txt").is_file()

    with tempfile.TemporaryDirectory(prefix="bh-webrtc-generic-fresh-") as temp:
        project = Path(temp) / "PROJECT_SOURCE"
        for rel in targets[1:]:
            path = project / rel
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(make_old(SOURCE), encoding="utf-8")
        output = run([sys.executable, str(FIXER), "--project", str(project)])
        assert "WEBRTC_INVOKE_METHOD_GENERICS_FIXED files=2" in output
    print("WEBRTC_INVOKE_METHOD_FIXER_IDEMPOTENCY_BACKUP_OK")


if __name__ == "__main__":
    main()
