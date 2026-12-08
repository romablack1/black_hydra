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



def assert_correct_video_lifecycle(media_cpp: str) -> None:
    dispose_start = media_cpp.index("void FlutterMediaStream::MediaStreamDispose()")
    create_start = media_cpp.index(
        "void FlutterMediaStream::CreateLocalMediaStream()", dispose_start
    )
    track_start = media_cpp.index(
        "void FlutterMediaStream::MediaStreamTrackDispose()", create_start
    )
    namespace_end = media_cpp.index("}  // namespace flutter_webrtc_plugin", track_start)
    dispose = media_cpp[dispose_start:create_start]
    track = media_cpp[track_start:namespace_end]

    dispose_hook = "base_->StopScreenCaptureForTrack(track->id().std_string());"
    track_hook = "base_->StopScreenCaptureForTrack(track_id);"
    dispose_video_start = dispose.index(
        "for (auto track : video_tracks.std_vector()) {"
    )
    dispose_video = dispose[dispose_video_start:]
    assert dispose_video.count(dispose_hook) == 1
    assert dispose_video.index(dispose_hook) < dispose_video.index("stream->RemoveTrack(track);")

    video_marker = "auto video_tracks = stream->video_tracks();"
    audio_section = track[:track.index(video_marker)]
    video_section = track[track.index(video_marker):]
    assert track_hook not in audio_section, "KWin stop hook must never be in the audio loop"
    assert video_section.count(track_hook) == 1
    assert video_section.index(track_hook) < video_section.index("stream->RemoveTrack(track);")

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
        write(plugin / "common/cpp/src/flutter_media_stream.cc", "namespace flutter_webrtc_plugin {\nvoid FlutterMediaStream::MediaStreamDispose() {\n  for (auto track : audio_tracks.std_vector()) {\n    stream->RemoveTrack(track);\n  }\n  for (auto track : video_tracks.std_vector()) {\n    stream->RemoveTrack(track);\n  }\n}\nvoid FlutterMediaStream::CreateLocalMediaStream() {}\nvoid FlutterMediaStream::MediaStreamTrackDispose() {\n  auto audio_tracks = stream->audio_tracks();\n  for (auto track : audio_tracks.std_vector()) {\n    if (track->id().std_string() == track_id) {\n      stream->RemoveTrack(track);\n    }\n  }\n  auto video_tracks = stream->video_tracks();\n  for (auto track : video_tracks.std_vector()) {\n    if (track->id().std_string() == track_id) {\n      stream->RemoveTrack(track);\n    }\n  }\n}\n}  // namespace flutter_webrtc_plugin\n")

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
        assert_correct_video_lifecycle(media_cpp)
        assert "virtual void StopScreenCaptureForTrack" in base_header
        assert "StopScreenCaptureForTrack(const std::string& track_id) override" in webrtc_header
        assert "FlutterWebRTC::StopScreenCaptureForTrack" in webrtc_cpp
        assert "kwin_frame_converter.cc" in cmake
        assert "bool kwin_starting_ = false;" in (plugin / "common/cpp/include/flutter_screen_capture.h").read_text()
        assert (plugin / "linux/protocols/zkde-screencast-unstable-v1.xml").is_file()

        second = subprocess.run(command, capture_output=True, text=True, check=True)
        assert "KWIN_NATIVE_OVERLAY_ALREADY_APPLIED" in second.stdout


        # Regression: reproduce the exact old patcher defect (the hook is
        # inside the audio loop and absent from both video teardown paths).
        broken_media = media_cpp.replace(
            "    base_->StopScreenCaptureForTrack(track->id().std_string());\n", "", 1
        ).replace(
            "      base_->StopScreenCaptureForTrack(track_id);\n", "", 1
        )
        broken_audio_anchor = """    if (track->id().std_string() == track_id) {
      stream->RemoveTrack(track);
    }
  }
  auto video_tracks = stream->video_tracks();"""
        broken_audio_replacement = """    if (track->id().std_string() == track_id) {
      base_->StopScreenCaptureForTrack(track_id);
      stream->RemoveTrack(track);
    }
  }
  auto video_tracks = stream->video_tracks();"""
        assert broken_audio_anchor in broken_media
        broken_media = broken_media.replace(
            broken_audio_anchor, broken_audio_replacement, 1
        )
        (plugin / "common/cpp/src/flutter_media_stream.cc").write_text(broken_media)
        media_repaired = subprocess.run(
            command, capture_output=True, text=True, check=True
        )
        assert "KWIN_NATIVE_MEDIA_STREAM_LIFECYCLE_REPAIRED" in media_repaired.stdout
        repaired_media = (
            plugin / "common/cpp/src/flutter_media_stream.cc"
        ).read_text()
        assert_correct_video_lifecycle(repaired_media)
        media_backups = list(project.glob("_kwin_native_media_lifecycle_repair_*"))
        assert len(media_backups) == 1

        # Simulate an older already-applied overlay with a stale Stop hook.
        # Re-applying Part 1 must repair it in place and preserve a separate
        # backup, rather than asking the user to delete/reinstall the plugin.
        import re
        stale_method = r"""void FlutterScreenCapture::StopScreenCaptureForTrack(const std::string& track_id) {
#ifdef BLACK_HYDRA_HAVE_KWIN
  std::shared_ptr<KWinScreencastCapture> capture;
  {
    std::lock_guard<std::mutex> lock(kwin_captures_mutex_);
    const auto it = kwin_captures_.find(track_id);
    const bool owns_capture = it != kwin_captures_.end() || active_kwin_track_id_ == track_id;
    if (!owns_capture) return;
    const bool owns_capture = it != kwin_captures_.end();
    if (it != kwin_captures_.end()) capture = it->second;
    if (capture) capture->Stop();
  }
  kwin_captures_.erase(track_id);
#else
  (void)track_id;
#endif
}"""
        method_pattern = re.compile(
            r"void FlutterScreenCapture::StopScreenCaptureForTrack\(\s*"
            r"const std::string& track_id\)\s*\{.*?\n\}",
            re.DOTALL,
        )
        screen_cpp = (plugin / "common/cpp/src/flutter_screen_capture.cc").read_text()
        screen_cpp, count = method_pattern.subn(stale_method, screen_cpp, count=1)
        assert count == 1, "could not inject stale lifecycle fixture"
        (plugin / "common/cpp/src/flutter_screen_capture.cc").write_text(screen_cpp)

        repaired = subprocess.run(command, capture_output=True, text=True, check=True)
        assert "KWIN_NATIVE_LIFECYCLE_REPAIRED" in repaired.stdout, repaired.stdout
        assert "KWIN_NATIVE_OVERLAY_ALREADY_APPLIED" in repaired.stdout, repaired.stdout
        repaired_cpp = (plugin / "common/cpp/src/flutter_screen_capture.cc").read_text()
        repaired_body = repaired_cpp.split(
            "void FlutterScreenCapture::StopScreenCaptureForTrack", 1
        )[1].split("\n#else", 1)[0]
        assert repaired_body.count("const bool owns_capture") == 1
        assert repaired_body.index("capture->Stop();") > repaired_body.index(
            "std::lock_guard<std::mutex> lock(kwin_captures_mutex_);"
        )
        repair_backups = list(project.glob("_kwin_native_lifecycle_repair_*"))
        assert len(repair_backups) == 1

        repeated = subprocess.run(command, capture_output=True, text=True, check=True)
        assert "KWIN_NATIVE_LIFECYCLE_REPAIRED" not in repeated.stdout
        assert "KWIN_NATIVE_OVERLAY_ALREADY_APPLIED" in repeated.stdout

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
