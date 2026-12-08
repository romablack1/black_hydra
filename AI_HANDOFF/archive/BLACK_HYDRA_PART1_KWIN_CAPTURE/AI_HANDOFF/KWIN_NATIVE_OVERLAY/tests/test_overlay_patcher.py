#!/usr/bin/env python3
"""Exercise the patcher against a fixture matching flutter_webrtc 1.7.0 anchors."""
from pathlib import Path
import subprocess
import sys
import tempfile

OVERLAY = Path(__file__).resolve().parents[1]
PATCHER = OVERLAY / "scripts/apply_kwin_native_overlay.py"
ROLLBACK = OVERLAY / "scripts/rollback_kwin_native_overlay.py"


def write(path: Path, text: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text)


def main() -> None:
    with tempfile.TemporaryDirectory(prefix="bh_kwin_patcher_test_") as tmp:
        project = Path(tmp) / "project"
        plugin = project / "third_party/flutter_webrtc_local"
        write(project / "pubspec.yaml", "name: fixture\n")
        write(plugin / "pubspec.yaml", "name: flutter_webrtc\nversion: 1.7.0\n")
        write(plugin / "linux/CMakeLists.txt", "# List of absolute paths to libraries that should be bundled with the plugin\n")
        write(plugin / "common/cpp/include/flutter_webrtc_base.h", """
class FlutterWebRTCBase {
 public:
  virtual scoped_refptr<RTCMediaTrack> MediaTrackForId(const std::string& id);
};
""")
        write(plugin / "common/cpp/include/flutter_screen_capture.h", """
#pragma once
#include <memory>
#include <mutex>
#include <string>
#include <vector>
namespace flutter_webrtc_plugin {

class FlutterScreenCapture {
 public:
  virtual ~FlutterScreenCapture();
 private:
  scoped_refptr<RTCAudioSource> loopback_audio_source_;
};
}
""")
        write(plugin / "common/cpp/src/flutter_screen_capture.cc", """
#include "flutter_screen_capture.h"
namespace flutter_webrtc_plugin {
FlutterScreenCapture::~FlutterScreenCapture() {
  closing_ = true;
  observer_proxy_->Detach();
  StopWorker();
}

void FlutterScreenCapture::StopWorker() {}
void FlutterScreenCapture::GetDisplayMedia(
    const EncodableMap& constraints,
    std::unique_ptr<MethodResultProxy> result) {
  result->Success();
}
}
""")
        write(plugin / "common/cpp/include/flutter_webrtc.h", """
namespace flutter_webrtc_plugin {
class FlutterWebRTC {
 public:
  virtual ~FlutterWebRTC();
};
}
""")
        write(plugin / "common/cpp/src/flutter_webrtc.cc", """
namespace flutter_webrtc_plugin {
FlutterWebRTC::~FlutterWebRTC() {}
}  // namespace flutter_webrtc_plugin
""")
        write(plugin / "common/cpp/src/flutter_media_stream.cc", """
void MediaStreamDispose() {
    for (auto track : video_tracks.std_vector()) {
      stream->RemoveTrack(track);
    }
}
void MediaStreamTrackDispose() {
      if (track->id().std_string() == track_id) {
        stream->RemoveTrack(track);
      }
}
""")

        command = [sys.executable, str(PATCHER), "--project", str(project),
                   "--plugin", str(plugin), "--overlay", str(OVERLAY)]
        first = subprocess.run(command, capture_output=True, text=True, check=False)
        assert first.returncode == 0, first.stdout + first.stderr
        assert "KWIN_NATIVE_OVERLAY_APPLIED" in first.stdout, first.stdout + first.stderr

        screen_cpp = (plugin / "common/cpp/src/flutter_screen_capture.cc").read_text()
        base_header = (plugin / "common/cpp/include/flutter_webrtc_base.h").read_text()
        webrtc_header = (plugin / "common/cpp/include/flutter_webrtc.h").read_text()
        webrtc_cpp = (plugin / "common/cpp/src/flutter_webrtc.cc").read_text()
        media_cpp = (plugin / "common/cpp/src/flutter_media_stream.cc").read_text()
        cmake = (plugin / "linux/CMakeLists.txt").read_text()

        assert "BLACK_HYDRA_KWIN_NATIVE_CAPTURE_V1" in screen_cpp
        assert "GetDisplayMediaPortal" in screen_cpp
        assert "base_->StopScreenCaptureForTrack" in media_cpp
        assert "virtual void StopScreenCaptureForTrack" in base_header
        assert "StopScreenCaptureForTrack(const std::string& track_id) override" in webrtc_header
        assert "FlutterWebRTC::StopScreenCaptureForTrack" in webrtc_cpp
        assert "kwin_frame_converter.cc" in cmake
        assert "bool kwin_starting_ = false;" in (plugin / "common/cpp/include/flutter_screen_capture.h").read_text()
        assert (plugin / "linux/protocols/zkde-screencast-unstable-v1.xml").is_file()

        second = subprocess.run(command, capture_output=True, text=True, check=True)
        assert "KWIN_NATIVE_OVERLAY_ALREADY_APPLIED" in second.stdout

        rollback = subprocess.run(
            [sys.executable, str(ROLLBACK), "--project", str(project)],
            capture_output=True, text=True, check=False
        )
        assert rollback.returncode == 0, rollback.stdout + rollback.stderr
        assert "ROLLBACK_OK" in rollback.stdout
        assert "BLACK_HYDRA_KWIN_NATIVE_CAPTURE_V1" not in (plugin / "linux/CMakeLists.txt").read_text()
        assert not (plugin / "linux/kwin_screencast_capture.cc").exists()

    print("KWIN_OVERLAY_PATCHER_AND_ROLLBACK_TESTS_OK")


if __name__ == "__main__":
    main()
