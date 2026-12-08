#!/usr/bin/env python3
"""Apply the BLACK HYDRA KWin v6/PipeWire backend to flutter_webrtc 1.7.0."""
from __future__ import annotations

import argparse
import datetime as dt
import re
import shutil
import sys
from pathlib import Path


PLUGIN_VERSION = "1.7.0"


def require(condition: bool, message: str) -> None:
    if not condition:
        raise RuntimeError(message)


def backup(path: Path, backup_root: Path, project_root: Path) -> None:
    if path.exists():
        relative = path.relative_to(project_root)
        target = backup_root / relative
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(path, target)


def replace_once(text: str, old: str, new: str, label: str) -> str:
    count = text.count(old)
    if count == 0:
        raise RuntimeError(f"Не найден участок для изменения: {label}")
    if count != 1:
        raise RuntimeError(f"Участок не уникален ({count} совпадений): {label}")
    return text.replace(old, new, 1)


def repair_existing_capture_lifecycle(plugin: Path) -> bool:
    """Repair the early Part 1 overlay's duplicate declaration/Stop-under-lock bug.

    This is safe to run on an already patched local plugin. It changes only the
    KWin StopScreenCaptureForTrack method and creates a separate backup first.
    """
    screen_path = plugin / "common/cpp/src/flutter_screen_capture.cc"
    if not screen_path.is_file():
        return False
    source = screen_path.read_text(errors="replace")
    if "BLACK_HYDRA_KWIN_NATIVE_CAPTURE_V1" not in source:
        return False

    method = r"""void FlutterScreenCapture::StopScreenCaptureForTrack(const std::string& track_id) {
#ifdef BLACK_HYDRA_HAVE_KWIN
  std::shared_ptr<KWinScreencastCapture> capture;
  {
    std::lock_guard<std::mutex> lock(kwin_captures_mutex_);
    const auto it = kwin_captures_.find(track_id);
    const bool owns_capture = it != kwin_captures_.end() ||
                              active_kwin_track_id_ == track_id;
    if (!owns_capture) {
      return;
    }
    if (it != kwin_captures_.end()) {
      capture = it->second;
    }
    // Keep active_kwin_track_id_ reserved until Stop() has joined the capture
    // threads. Do not hold kwin_captures_mutex_ while joining those threads.
    kwin_starting_ = true;
  }

  if (capture) {
    capture->Stop();
  }

  {
    std::lock_guard<std::mutex> lock(kwin_captures_mutex_);
    kwin_captures_.erase(track_id);
    if (active_kwin_track_id_ == track_id) {
      active_kwin_track_id_.clear();
    }
    kwin_starting_ = false;
  }
#else
  (void)track_id;
#endif
}"""

    pattern = re.compile(
        r"void FlutterScreenCapture::StopScreenCaptureForTrack\(\s*"
        r"const std::string& track_id\)\s*\{.*?\n\}",
        re.DOTALL,
    )
    match = pattern.search(source)
    if not match:
        raise RuntimeError("KWin capture is marked applied, but StopScreenCaptureForTrack was not found")
    current = match.group(0).strip()
    if current == method:
        return False

    project = plugin.parent.parent
    stamp = dt.datetime.now().strftime("%Y%m%d_%H%M%S_%f")
    backup_dir = project / f"_kwin_native_lifecycle_repair_{stamp}"
    backup_path = backup_dir / "common/cpp/src/flutter_screen_capture.cc"
    backup_path.parent.mkdir(parents=True, exist_ok=False)
    shutil.copy2(screen_path, backup_path)

    repaired = source[:match.start()] + method + source[match.end():]
    temp = screen_path.with_name(screen_path.name + ".lifecycle-repair.tmp")
    temp.write_text(repaired)
    temp.replace(screen_path)
    print(f"KWIN_NATIVE_LIFECYCLE_REPAIRED backup={backup_dir}")
    return True


def repair_runtime_failure_event(plugin: Path) -> bool:
    """Upgrade an already-installed KWin callback to notify Dart safely."""
    screen_path = plugin / "common/cpp/src/flutter_screen_capture.cc"
    if not screen_path.is_file():
        return False
    source = screen_path.read_text(errors="replace")
    marker = '"blackHydraKWinCaptureFailed"'
    if marker in source:
        return False
    old = '''      [track_id](const std::string& reason) {
        g_warning("BLACK HYDRA KWin capture failed after first frame (track %s): %s",
                  track_id.c_str(), reason.c_str());
      });'''
    new = '''      [this, track_id](const std::string& reason) {
        g_warning("BLACK HYDRA KWin capture failed after first frame (track %s): %s",
                  track_id.c_str(), reason.c_str());
        // PipeWire calls this callback from its processing thread. Publish the
        // failure only through the Flutter task runner; the Dart HOST can then
        // close the WebRTC track and resume JPEG preview without joining the
        // capture thread from inside its own callback.
        PostResult([this, track_id, reason]() {
          EncodableMap event;
          event[EncodableValue("event")] = EncodableValue("blackHydraKWinCaptureFailed");
          event[EncodableValue("trackId")] = EncodableValue(track_id);
          event[EncodableValue("reason")] = EncodableValue(reason);
          base_->event_channel()->Success(EncodableValue(event));
        });
      });'''
    if old not in source:
        raise RuntimeError("Installed KWin capture has no recognized runtime failure callback; refusing blind edit")
    project = plugin.parent.parent
    stamp = dt.datetime.now().strftime("%Y%m%d_%H%M%S_%f")
    backup_dir = project / f"_kwin_native_runtime_event_repair_{stamp}"
    backup_path = backup_dir / "common/cpp/src/flutter_screen_capture.cc"
    backup_path.parent.mkdir(parents=True, exist_ok=False)
    shutil.copy2(screen_path, backup_path)
    updated = source.replace(old, new, 1)
    temp = screen_path.with_name(screen_path.name + ".runtime-event-repair.tmp")
    temp.write_text(updated)
    temp.replace(screen_path)
    print(f"KWIN_NATIVE_RUNTIME_EVENT_REPAIRED backup={backup_dir}")
    return True


def repair_kwin_protocol_header_dependency(plugin: Path) -> bool:
    """Make the generated Wayland header a dependency of the plugin target."""
    cmake_path = plugin / "linux/CMakeLists.txt"
    if not cmake_path.is_file():
        return False
    source = cmake_path.read_text(errors="replace")
    block_start = source.find("target_sources(${PLUGIN_NAME} PRIVATE")
    if block_start < 0:
        return False
    block_end = source.find("target_include_directories", block_start)
    if block_end < 0:
        raise RuntimeError("Cannot find end of KWin target_sources block")
    block = source[block_start:block_end]
    if '"${BLACK_HYDRA_KWIN_PROTOCOL_H}"' in block:
        return False
    marker = '    "kwin_frame_converter.cc"\n'
    if marker not in block:
        raise RuntimeError("Installed KWin CMake source block differs; refusing blind edit")
    project = plugin.parent.parent
    stamp = dt.datetime.now().strftime("%Y%m%d_%H%M%S_%f")
    backup_dir = project / f"_kwin_native_cmake_repair_{stamp}"
    backup_path = backup_dir / "linux/CMakeLists.txt"
    backup_path.parent.mkdir(parents=True, exist_ok=False)
    shutil.copy2(cmake_path, backup_path)
    updated = source[:block_start] + block.replace(
        marker, marker + '    "${BLACK_HYDRA_KWIN_PROTOCOL_H}"\n', 1
    ) + source[block_end:]
    temp = cmake_path.with_name(cmake_path.name + ".cmake-repair.tmp")
    temp.write_text(updated)
    temp.replace(cmake_path)
    print(f"KWIN_NATIVE_PROTOCOL_HEADER_DEPENDENCY_REPAIRED backup={backup_dir}")
    return True



def _remove_capture_hook_lines(source: str, hook: str) -> str:
    pattern = re.compile(
        r"^[ \t]*" + re.escape(hook) + r"[ \t]*\r?\n",
        re.MULTILINE,
    )
    return pattern.sub("", source)


def _ensure_video_stop_before_remove(
    function_source: str,
    loop_anchor: str,
    hook: str,
    label: str,
) -> str:
    if function_source.count(loop_anchor) != 1:
        raise RuntimeError(
            f"{label}: expected exactly one video-track loop anchor, "
            f"found {function_source.count(loop_anchor)}"
        )
    cleaned = _remove_capture_hook_lines(function_source, hook)
    loop_start = cleaned.find(loop_anchor)
    remove_at = cleaned.find("stream->RemoveTrack(track);", loop_start)
    if remove_at < 0:
        raise RuntimeError(f"{label}: video stream->RemoveTrack(track) anchor not found")
    line_start = cleaned.rfind("\n", 0, remove_at) + 1
    indent = cleaned[line_start:remove_at]
    if indent.strip():
        raise RuntimeError(f"{label}: unexpected indentation before video track removal")
    return cleaned[:line_start] + indent + hook + "\n" + cleaned[line_start:]


def repair_media_stream_lifecycle(
    plugin: Path,
    backup_root: Path | None = None,
) -> bool:
    """Place KWin stop hooks in VIDEO disposal paths and repair old bad placement."""
    media_path = plugin / "common/cpp/src/flutter_media_stream.cc"
    if not media_path.is_file():
        raise RuntimeError(f"Missing media-stream lifecycle source: {media_path}")
    source = media_path.read_text()

    dispose_start = source.find("void FlutterMediaStream::MediaStreamDispose(")
    create_start = source.find(
        "void FlutterMediaStream::CreateLocalMediaStream(",
        dispose_start,
    )
    track_start = source.find(
        "void FlutterMediaStream::MediaStreamTrackDispose(",
        create_start,
    )
    namespace_end = source.find("\n}  // namespace", track_start)
    if min(dispose_start, create_start, track_start, namespace_end) < 0:
        raise RuntimeError(
            "Media-stream lifecycle functions do not match the known "
            "flutter_webrtc 1.7.0 layout; refusing a blind edit"
        )
    if not dispose_start < create_start < track_start < namespace_end:
        raise RuntimeError("Unexpected media-stream function order; refusing a blind edit")

    dispose_function = source[dispose_start:create_start]
    track_function = source[track_start:namespace_end]
    dispose_function = _ensure_video_stop_before_remove(
        dispose_function,
        "for (auto track : video_tracks.std_vector()) {",
        "base_->StopScreenCaptureForTrack(track->id().std_string());",
        "MediaStreamDispose",
    )

    audio_marker = "auto audio_tracks = stream->audio_tracks();"
    video_marker = "auto video_tracks = stream->video_tracks();"
    if track_function.count(audio_marker) != 1 or track_function.count(video_marker) != 1:
        raise RuntimeError(
            "MediaStreamTrackDispose: expected one audio-track and one video-track section"
        )
    video_section_start = track_function.find(video_marker)
    audio_section = _remove_capture_hook_lines(
        track_function[:video_section_start],
        "base_->StopScreenCaptureForTrack(track_id);",
    )
    track_function = audio_section + track_function[video_section_start:]
    track_function = _ensure_video_stop_before_remove(
        track_function,
        "for (auto track : video_tracks.std_vector()) {",
        "base_->StopScreenCaptureForTrack(track_id);",
        "MediaStreamTrackDispose",
    )

    video_section_start = track_function.find(video_marker)
    if "base_->StopScreenCaptureForTrack(track_id);" in track_function[:video_section_start]:
        raise RuntimeError("MediaStreamTrackDispose still stops KWin from the audio-track loop")
    if track_function.count("base_->StopScreenCaptureForTrack(track_id);") != 1:
        raise RuntimeError("MediaStreamTrackDispose must contain exactly one video stop hook")
    if dispose_function.count(
        "base_->StopScreenCaptureForTrack(track->id().std_string());"
    ) != 1:
        raise RuntimeError("MediaStreamDispose must contain exactly one video stop hook")

    updated = (
        source[:dispose_start]
        + dispose_function
        + source[create_start:track_start]
        + track_function
        + source[namespace_end:]
    )
    if updated == source:
        return False

    project = plugin.parent.parent
    if backup_root is None:
        stamp = dt.datetime.now().strftime("%Y%m%d_%H%M%S_%f")
        backup_root = project / f"_kwin_native_media_lifecycle_repair_{stamp}"
    backup_path = backup_root / media_path.relative_to(project)
    if not backup_path.exists():
        backup_path.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(media_path, backup_path)

    temporary = media_path.with_name(media_path.name + ".lifecycle-repair.tmp")
    temporary.write_text(updated)
    temporary.replace(media_path)
    print(f"KWIN_NATIVE_MEDIA_STREAM_LIFECYCLE_REPAIRED backup={backup_root}")
    return True


def is_already_patched(plugin: Path) -> bool:
    screen = plugin / "common/cpp/src/flutter_screen_capture.cc"
    if not screen.exists() or "BLACK_HYDRA_KWIN_NATIVE_CAPTURE_V1" not in screen.read_text(errors="replace"):
        return False

    repair_existing_capture_lifecycle(plugin)
    repair_runtime_failure_event(plugin)
    repair_kwin_protocol_header_dependency(plugin)
    repair_media_stream_lifecycle(plugin)

    checks = {
        "linux/CMakeLists.txt": "BLACK_HYDRA_KWIN_NATIVE_CAPTURE_V1",
        "linux/kwin_screencast_capture.cc": "KWinScreencastCapture::Start",
        "linux/kwin_frame_converter.cc": "Convert32BitToI420",
        "common/cpp/include/flutter_webrtc_base.h": "StopScreenCaptureForTrack",
        "common/cpp/include/flutter_screen_capture.h": "bool kwin_starting_ = false;",
        "common/cpp/include/flutter_webrtc.h": "StopScreenCaptureForTrack(const std::string& track_id) override",
        "common/cpp/src/flutter_webrtc.cc": "FlutterWebRTC::StopScreenCaptureForTrack",
        "common/cpp/src/flutter_media_stream.cc": "base_->StopScreenCaptureForTrack",
        "linux/protocols/zkde-screencast-unstable-v1.xml": "object_serial_hi",
    }
    incomplete = []
    for relative, marker in checks.items():
        path = plugin / relative
        if not path.is_file() or marker not in path.read_text(errors="replace"):
            incomplete.append(relative)
    if incomplete:
        raise RuntimeError(
            "Обнаружен частично применённый KWin overlay. Не продолжайте сборку; "
            "восстановите резервную копию _kwin_native_backup_* либо повторите "
            "применение после ручного восстановления. Отсутствуют: " + ", ".join(incomplete)
        )
    return True


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--project", type=Path, default=Path.cwd(),
                        help="корень проекта BLACK HYDRA")
    parser.add_argument("--plugin", type=Path, default=None,
                        help="путь к локальной копии flutter_webrtc 1.7.0")
    parser.add_argument("--overlay", type=Path, default=None,
                        help="путь к папке KWIN_NATIVE_OVERLAY")
    args = parser.parse_args()

    project = args.project.expanduser().resolve()
    plugin = (args.plugin.expanduser().resolve() if args.plugin else
              (project / "third_party/flutter_webrtc_local").resolve())
    overlay = (args.overlay.expanduser().resolve() if args.overlay else
               (project / "AI_HANDOFF/KWIN_NATIVE_OVERLAY").resolve())

    require((project / "pubspec.yaml").is_file(), f"Не найден pubspec.yaml: {project}")
    require((plugin / "pubspec.yaml").is_file(), f"Не найден локальный плагин: {plugin}")
    require((overlay / "linux/kwin_screencast_capture.cc").is_file(), "Не найден overlay KWin C++")
    plugin_pubspec = (plugin / "pubspec.yaml").read_text(errors="replace")
    require(re.search(r"(?m)^version:\s*1\.7\.0\s*$", plugin_pubspec) is not None,
            "Патч предназначен только для flutter_webrtc 1.7.0")

    required = [
        plugin / "linux/CMakeLists.txt",
        plugin / "common/cpp/include/flutter_webrtc_base.h",
        plugin / "common/cpp/include/flutter_screen_capture.h",
        plugin / "common/cpp/src/flutter_screen_capture.cc",
        plugin / "common/cpp/src/flutter_media_stream.cc",
        plugin / "common/cpp/include/flutter_webrtc.h",
        plugin / "common/cpp/src/flutter_webrtc.cc",
    ]
    for path in required:
        require(path.is_file(), f"Не найден файл flutter_webrtc 1.7.0: {path}")

    if is_already_patched(plugin):
        print("KWIN_NATIVE_OVERLAY_ALREADY_APPLIED")
        return 0

    stamp = dt.datetime.now().strftime("%Y%m%d_%H%M%S")
    backup_root = project / f"_kwin_native_backup_{stamp}"
    backup_root.mkdir(parents=True, exist_ok=False)
    for path in required:
        backup(path, backup_root, project)

    # Copy native implementation and the exact protocol XML used to generate
    # the client bindings at build time.
    for relative in [
        "linux/kwin_screencast_capture.h",
        "linux/kwin_screencast_capture.cc",
        "linux/kwin_frame_converter.h",
        "linux/kwin_frame_converter.cc",
        "linux/protocols/zkde-screencast-unstable-v1.xml",
    ]:
        src = overlay / relative
        dst = plugin / "linux" / relative.removeprefix("linux/")
        require(src.is_file(), f"Нет файла overlay: {src}")
        dst.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(src, dst)

    # CMake: enable native KWin only when both development APIs and scanner
    # are installed. Otherwise preserve the existing generic Portal backend.
    cmake_path = plugin / "linux/CMakeLists.txt"
    cmake = cmake_path.read_text()
    if "BLACK_HYDRA_KWIN_NATIVE_CAPTURE_V1" not in cmake:
        marker = "# List of absolute paths for libraries that should be bundled with the plugin"
        if marker not in cmake:
            marker = "# List of absolute paths to libraries that should be bundled with the plugin"
        block = r'''
# BLACK_HYDRA_KWIN_NATIVE_CAPTURE_V1
# Optional native KWin v6 -> PipeWire capturer. On other Linux desktops or
# systems without the development headers, the existing Portal capturer stays
# enabled and is used unchanged.
find_program(BLACK_HYDRA_WAYLAND_SCANNER wayland-scanner)
pkg_check_modules(BLACK_HYDRA_WAYLAND_CLIENT QUIET IMPORTED_TARGET wayland-client)
pkg_check_modules(BLACK_HYDRA_PIPEWIRE QUIET IMPORTED_TARGET libpipewire-0.3)
if(BLACK_HYDRA_WAYLAND_SCANNER AND TARGET PkgConfig::BLACK_HYDRA_WAYLAND_CLIENT AND TARGET PkgConfig::BLACK_HYDRA_PIPEWIRE)
  set(BLACK_HYDRA_KWIN_PROTOCOL_XML "${CMAKE_CURRENT_SOURCE_DIR}/protocols/zkde-screencast-unstable-v1.xml")
  set(BLACK_HYDRA_KWIN_PROTOCOL_H "${CMAKE_CURRENT_BINARY_DIR}/zkde-screencast-unstable-v1-client-protocol.h")
  set(BLACK_HYDRA_KWIN_PROTOCOL_CPP "${CMAKE_CURRENT_BINARY_DIR}/zkde-screencast-unstable-v1-protocol.cpp")
  add_custom_command(
    OUTPUT "${BLACK_HYDRA_KWIN_PROTOCOL_H}" "${BLACK_HYDRA_KWIN_PROTOCOL_CPP}"
    COMMAND "${BLACK_HYDRA_WAYLAND_SCANNER}" client-header "${BLACK_HYDRA_KWIN_PROTOCOL_XML}" "${BLACK_HYDRA_KWIN_PROTOCOL_H}"
    COMMAND "${BLACK_HYDRA_WAYLAND_SCANNER}" private-code "${BLACK_HYDRA_KWIN_PROTOCOL_XML}" "${BLACK_HYDRA_KWIN_PROTOCOL_CPP}"
    DEPENDS "${BLACK_HYDRA_KWIN_PROTOCOL_XML}"
    VERBATIM)
  target_sources(${PLUGIN_NAME} PRIVATE
    "kwin_screencast_capture.cc"
    "kwin_frame_converter.cc"
    "${BLACK_HYDRA_KWIN_PROTOCOL_H}"
    "${BLACK_HYDRA_KWIN_PROTOCOL_CPP}")
  target_include_directories(${PLUGIN_NAME} PRIVATE "${CMAKE_CURRENT_BINARY_DIR}")
  target_link_libraries(${PLUGIN_NAME} PRIVATE
    PkgConfig::BLACK_HYDRA_WAYLAND_CLIENT
    PkgConfig::BLACK_HYDRA_PIPEWIRE)
  target_compile_definitions(${PLUGIN_NAME} PRIVATE BLACK_HYDRA_HAVE_KWIN=1)
  message(STATUS "BLACK HYDRA: native KWin v6/PipeWire capture enabled")
else()
  message(STATUS "BLACK HYDRA: native KWin dependencies unavailable; using existing Portal capture")
endif()
'''
        cmake = replace_once(cmake, marker, block + "\n" + marker, "CMake native dependency block")
        cmake_path.write_text(cmake)

    base_path = plugin / "common/cpp/include/flutter_webrtc_base.h"
    base = base_path.read_text()
    base_marker = "  virtual scoped_refptr<RTCMediaTrack> MediaTrackForId(const std::string& id);"
    base_insert = base_marker + "\n\n  // Stop a platform screen-capture backend associated with a local video track.\n  virtual void StopScreenCaptureForTrack(const std::string& track_id) { (void)track_id; }"
    if "StopScreenCaptureForTrack" not in base:
        base = replace_once(base, base_marker, base_insert, "base screen-capture stop hook")
        base_path.write_text(base)

    screen_header_path = plugin / "common/cpp/include/flutter_screen_capture.h"
    screen_header = screen_header_path.read_text()
    if "StopScreenCaptureForTrack" not in screen_header:
        screen_header = replace_once(
            screen_header,
            "  virtual ~FlutterScreenCapture();",
            "  virtual ~FlutterScreenCapture();\n\n  void StopScreenCaptureForTrack(const std::string& track_id);\n\n  void GetDisplayMediaPortal(const EncodableMap& constraints,\n                             std::shared_ptr<MethodResultProxy> result);\n\n  bool TryStartKWinCapture(const EncodableMap& constraints,\n                           std::shared_ptr<MethodResultProxy> result);",
            "screen-capture class methods")
        # Header already includes memory/thread/containers in upstream 1.7.0;
        # make the map declaration explicit rather than relying on transitive includes.
        if "#include <map>" not in screen_header:
            screen_header = screen_header.replace("#include <memory>", "#include <memory>\n#include <map>", 1)
        forward = "namespace flutter_webrtc_plugin {\n\nclass FlutterScreenCapture"
        forward_new = "namespace flutter_webrtc_plugin {\n\nclass KWinScreencastCapture;\n\nclass FlutterScreenCapture"
        screen_header = replace_once(screen_header, forward, forward_new, "KWin capture forward declaration")
        final_marker = "  scoped_refptr<RTCAudioSource> loopback_audio_source_;"
        final_new = final_marker + "\n\n#ifdef BLACK_HYDRA_HAVE_KWIN\n  std::mutex kwin_captures_mutex_;\n  std::map<std::string, std::shared_ptr<KWinScreencastCapture>> kwin_captures_;\n  std::string active_kwin_track_id_;\n  bool kwin_starting_ = false;\n#endif"
        screen_header = replace_once(screen_header, final_marker, final_new, "KWin capture ownership map")
        screen_header_path.write_text(screen_header)

    screen_cpp_path = plugin / "common/cpp/src/flutter_screen_capture.cc"
    screen_cpp = screen_cpp_path.read_text()
    if "BLACK_HYDRA_KWIN_NATIVE_CAPTURE_V1" not in screen_cpp:
        include_marker = '#include "flutter_screen_capture.h"'
        include_new = include_marker + "\n#ifdef BLACK_HYDRA_HAVE_KWIN\n#include \"kwin_screencast_capture.h\"\n#endif\n\n#include <cstdlib>\n#include <string>\n#include <glib.h>"
        screen_cpp = replace_once(screen_cpp, include_marker, include_new, "KWin capture include")

        old_signature = re.compile(
            r"void FlutterScreenCapture::GetDisplayMedia\(\s*"
            r"const EncodableMap& constraints,\s*"
            r"std::unique_ptr<MethodResultProxy> result\) \{",
            re.MULTILINE)
        matches = list(old_signature.finditer(screen_cpp))
        require(len(matches) == 1, "Не найдена единственная реализация GetDisplayMedia в flutter_webrtc 1.7.0")
        portal_signature = (
            "void FlutterScreenCapture::GetDisplayMediaPortal(\n"
            "    const EncodableMap& constraints,\n"
            "    std::shared_ptr<MethodResultProxy> result) {")
        screen_cpp = old_signature.sub(portal_signature, screen_cpp, count=1)

        wrapper = r'''
// BLACK_HYDRA_KWIN_NATIVE_CAPTURE_V1
void FlutterScreenCapture::GetDisplayMedia(
    const EncodableMap& constraints,
    std::unique_ptr<MethodResultProxy> result) {
  std::shared_ptr<MethodResultProxy> shared_result(std::move(result));
#ifdef BLACK_HYDRA_HAVE_KWIN
  {
    std::lock_guard<std::mutex> lock(kwin_captures_mutex_);
    if (kwin_starting_ || !active_kwin_track_id_.empty()) {
      shared_result->Error("CaptureAlreadyActive",
                           "A native KWin screen-capture session is already active");
      return;
    }
    // Reserve the one HOST capture slot before any native setup is attempted.
    // A second method call cannot race through stream/track construction.
    kwin_starting_ = true;
  }
  if (TryStartKWinCapture(constraints, shared_result)) {
    return;
  }
  {
    std::lock_guard<std::mutex> lock(kwin_captures_mutex_);
    kwin_starting_ = false;
  }
#endif
  GetDisplayMediaPortal(constraints, shared_result);
}

bool FlutterScreenCapture::TryStartKWinCapture(
    const EncodableMap& constraints,
    std::shared_ptr<MethodResultProxy> result) {
#ifndef BLACK_HYDRA_HAVE_KWIN
  (void)constraints;
  (void)result;
  return false;
#else
  const auto release_start_reservation = [this]() {
    std::lock_guard<std::mutex> lock(kwin_captures_mutex_);
    kwin_starting_ = false;
  };
  const char* wayland = std::getenv("WAYLAND_DISPLAY");
  const char* session_type = std::getenv("XDG_SESSION_TYPE");
  const char* desktop = std::getenv("XDG_CURRENT_DESKTOP");
  const char* kde_session = std::getenv("KDE_FULL_SESSION");
  const bool is_wayland = wayland != nullptr && wayland[0] != '\0' &&
      (session_type == nullptr || session_type[0] == '\0' ||
       std::string(session_type) == "wayland");
  const bool is_kde = (desktop != nullptr &&
      (std::string(desktop).find("KDE") != std::string::npos ||
       std::string(desktop).find("Plasma") != std::string::npos)) ||
      (kde_session != nullptr && std::string(kde_session) == "true");
  if (!is_wayland || !is_kde) {
    return false;
  }
  g_message("BLACK HYDRA: selecting native KWin v6/PipeWire screen capture");

  // Keep the existing system-audio loopback implementation on its established
  // Portal path. BLACK HYDRA host LIVE currently requests audio:false.
  const auto audio_it = constraints.find(EncodableValue("audio"));
  if (audio_it != constraints.end()) {
    if (TypeIs<bool>(audio_it->second) && GetValue<bool>(audio_it->second)) {
      return false;
    }
    if (TypeIs<EncodableMap>(audio_it->second)) {
      return false;
    }
  }

  {
    std::lock_guard<std::mutex> capture_lock(capturers_mutex_);
    if (!active_capturers_.empty()) {
      result->Error("CaptureAlreadyActive",
                    "A Portal desktop capture is already active");
      release_start_reservation();
      return true;
    }
  }
  {
    std::lock_guard<std::mutex> lock(kwin_captures_mutex_);
    if (!kwin_starting_ || !active_kwin_track_id_.empty()) {
      result->Error("CaptureAlreadyActive",
                    "A native KWin screen-capture session is already active");
      kwin_starting_ = false;
      return true;
    }
  }

  const EncodableMap video_constraints = findMap(constraints, "video");
  uint32_t pointer_mode = ZKDE_SCREENCAST_UNSTABLE_V1_POINTER_EMBEDDED;
  const std::string cursor = findString(video_constraints, "cursor");
  if (cursor == "never") {
    pointer_mode = ZKDE_SCREENCAST_UNSTABLE_V1_POINTER_HIDDEN;
  } else if (video_constraints.find(EncodableValue("cursor")) != video_constraints.end() &&
             !findBoolean(video_constraints, "cursor")) {
    pointer_mode = ZKDE_SCREENCAST_UNSTABLE_V1_POINTER_HIDDEN;
  }

  const std::string stream_id = base_->GenerateUUID();
  scoped_refptr<RTCMediaStream> stream = base_->factory_->CreateStream(stream_id.c_str());
  if (!stream) {
    result->Error("KWinCaptureInit", "Could not create a WebRTC media stream");
    release_start_reservation();
    return true;
  }
  scoped_refptr<RTCVideoSource> video_source = base_->factory_->CreateCustomVideoSource(
      "black_hydra_kwin_screen", base_->ParseMediaConstraints(video_constraints));
  if (!video_source) {
    result->Error("KWinCaptureInit", "libwebrtc did not create a custom video source");
    release_start_reservation();
    return true;
  }
  scoped_refptr<RTCVideoTrack> track =
      base_->factory_->CreateVideoTrack(video_source, stream_id.c_str());
  if (!track) {
    result->Error("KWinCaptureInit", "libwebrtc did not create a video track");
    release_start_reservation();
    return true;
  }

  const std::string track_id = track->id().std_string();
  if (!stream->AddTrack(track)) {
    result->Error("KWinCaptureInit", "Could not attach the video track to its stream");
    release_start_reservation();
    return true;
  }

  EncodableMap params;
  params[EncodableValue("streamId")] = EncodableValue(stream_id);
  params[EncodableValue("audioTracks")] = EncodableValue(EncodableList());
  EncodableMap track_info;
  track_info[EncodableValue("id")] = EncodableValue(track_id);
  track_info[EncodableValue("label")] = EncodableValue(track_id);
  track_info[EncodableValue("kind")] = EncodableValue(track->kind().std_string());
  track_info[EncodableValue("enabled")] = EncodableValue(track->enabled());
  EncodableList video_tracks;
  video_tracks.push_back(EncodableValue(track_info));
  params[EncodableValue("videoTracks")] = EncodableValue(video_tracks);

  auto capture = std::make_shared<KWinScreencastCapture>(
      video_source, pointer_mode,
      [this, track_id](const std::string& reason) {
        g_warning("BLACK HYDRA KWin capture failed after first frame (track %s): %s",
                  track_id.c_str(), reason.c_str());
        // PipeWire calls this callback from its processing thread. Publish the
        // failure only through the Flutter task runner; the Dart HOST can then
        // close the WebRTC track and resume JPEG preview without joining the
        // capture thread from inside its own callback.
        PostResult([this, track_id, reason]() {
          EncodableMap event;
          event[EncodableValue("event")] = EncodableValue("blackHydraKWinCaptureFailed");
          event[EncodableValue("trackId")] = EncodableValue(track_id);
          event[EncodableValue("reason")] = EncodableValue(reason);
          base_->event_channel()->Success(EncodableValue(event));
        });
      });
  {
    std::lock_guard<std::mutex> lock(kwin_captures_mutex_);
    if (!kwin_starting_ || !active_kwin_track_id_.empty()) {
      result->Error("CaptureAlreadyActive",
                    "A native KWin screen-capture session is already starting or active");
      kwin_starting_ = false;
      return true;
    }
    active_kwin_track_id_ = track_id;
    kwin_captures_[track_id] = capture;
  }
  base_->local_tracks_[track_id] = track;
  base_->video_sources_[track_id] = {video_source};
  base_->local_streams_[stream_id] = stream;

  PostToWorker([this, capture, stream_id, track_id, params, constraints, result]() {
    std::string start_error;
    const KWinScreencastCapture::StartStatus status = capture->Start(&start_error);
    if (status == KWinScreencastCapture::StartStatus::kStarted) {
      bool still_active = false;
      {
        std::lock_guard<std::mutex> lock(kwin_captures_mutex_);
        const auto active = kwin_captures_.find(track_id);
        still_active = active != kwin_captures_.end() &&
                       active_kwin_track_id_ == track_id;
        if (still_active) kwin_starting_ = false;
      }
      if (!still_active) {
        PostResult([result]() {
          result->Error("KWinCaptureCancelled",
                        "Screen capture was stopped before the WebRTC stream was published");
        });
        return;
      }
      PostResult([result, params]() {
        result->Success(EncodableValue(params));
      });
      return;
    }

    // Tear down the partially constructed native stream before touching the
    // Portal path. Only kUnsupported is eligible for Portal fallback: it means
    // no KWin stream_output request was sent. Any post-request failure is final
    // for this attempt and must not open another chooser automatically.
    PostResult([this, stream_id, track_id, constraints, result,
                status, start_error]() {
      StopScreenCaptureForTrack(track_id);
      base_->local_streams_.erase(stream_id);
      base_->local_tracks_.erase(track_id);
      base_->video_sources_.erase(track_id);
      if (status == KWinScreencastCapture::StartStatus::kUnsupported) {
        GetDisplayMediaPortal(constraints, result);
      } else {
        result->Error("KWinPipeWireCaptureFailed",
                      start_error.empty() ? "Native KWin/PipeWire capture failed"
                                          : start_error);
      }
    });
  });
  return true;
#endif
}

void FlutterScreenCapture::StopScreenCaptureForTrack(const std::string& track_id) {
#ifdef BLACK_HYDRA_HAVE_KWIN
  std::shared_ptr<KWinScreencastCapture> capture;
  {
    std::lock_guard<std::mutex> lock(kwin_captures_mutex_);
    const auto it = kwin_captures_.find(track_id);
    const bool owns_capture = it != kwin_captures_.end() ||
                              active_kwin_track_id_ == track_id;
    if (!owns_capture) {
      return;
    }
    if (it != kwin_captures_.end()) {
      capture = it->second;
    }
    // Keep active_kwin_track_id_ reserved until Stop() has joined the capture
    // threads. Do not hold kwin_captures_mutex_ while joining those threads.
    kwin_starting_ = true;
  }

  if (capture) {
    capture->Stop();
  }

  {
    std::lock_guard<std::mutex> lock(kwin_captures_mutex_);
    kwin_captures_.erase(track_id);
    if (active_kwin_track_id_ == track_id) {
      active_kwin_track_id_.clear();
    }
    kwin_starting_ = false;
  }
#else
  (void)track_id;
#endif
}

'''
        insert_marker = portal_signature
        screen_cpp = replace_once(screen_cpp, insert_marker, wrapper + insert_marker,
                                  "KWin GetDisplayMedia dispatcher and native track path")

    # FlutterScreenCapture and FlutterWebRTCBase are sibling bases. Route the
    # base-class lifetime hook through the concrete FlutterWebRTC multiply-
    # inherited plugin, rather than incorrectly marking the screen capturer as
    # a base-class override.
    webrtc_header_path = plugin / "common/cpp/include/flutter_webrtc.h"
    webrtc_header = webrtc_header_path.read_text()
    if "StopScreenCaptureForTrack(const std::string& track_id) override" not in webrtc_header:
        webrtc_header = replace_once(
            webrtc_header,
            "  virtual ~FlutterWebRTC();",
            "  virtual ~FlutterWebRTC();\n\n  void StopScreenCaptureForTrack(const std::string& track_id) override;",
            "FlutterWebRTC base lifecycle bridge declaration")
        webrtc_header_path.write_text(webrtc_header)

    webrtc_cpp_path = plugin / "common/cpp/src/flutter_webrtc.cc"
    webrtc_cpp = webrtc_cpp_path.read_text()
    if "FlutterWebRTC::StopScreenCaptureForTrack" not in webrtc_cpp:
        closing_namespace = "}  // namespace flutter_webrtc_plugin"
        require(webrtc_cpp.count(closing_namespace) == 1,
                "Не найден завершающий namespace в flutter_webrtc.cc")
        bridge = """
void FlutterWebRTC::StopScreenCaptureForTrack(const std::string& track_id) {
  FlutterScreenCapture::StopScreenCaptureForTrack(track_id);
}

"""
        webrtc_cpp = webrtc_cpp.replace(closing_namespace, bridge + closing_namespace, 1)
        webrtc_cpp_path.write_text(webrtc_cpp)

    # Explicitly stop KWin/PipeWire before the plugin worker is torn down.
    destructor_marker = "  StopWorker();\n}\n\nvoid FlutterScreenCapture::StopWorker()"
    destructor_insert = """#ifdef BLACK_HYDRA_HAVE_KWIN
  std::vector<std::shared_ptr<KWinScreencastCapture>> kwin_captures;
  {
    std::lock_guard<std::mutex> lock(kwin_captures_mutex_);
    for (const auto& entry : kwin_captures_) {
      kwin_captures.push_back(entry.second);
    }
    kwin_captures_.clear();
    active_kwin_track_id_.clear();
    kwin_starting_ = false;
  }
  for (const auto& capture : kwin_captures) {
    if (capture) capture->Stop();
  }
#endif

  StopWorker();
}

void FlutterScreenCapture::StopWorker()"""
    screen_cpp = replace_once(screen_cpp, destructor_marker, destructor_insert,
                              "native capture destructor cleanup")

    screen_cpp_path.write_text(screen_cpp)

    # Apply lifecycle hooks only to video tracks. The same validated repair
    # is also used by is_already_patched() for previous installations.
    repair_media_stream_lifecycle(plugin, backup_root=backup_root)

    print("KWIN_NATIVE_OVERLAY_APPLIED")
    print(f"Project: {project}")
    print(f"Plugin:  {plugin}")
    print(f"Backup:  {backup_root}")
    print("CMake dependencies: wayland-client + libpipewire-0.3 + wayland-scanner (optional)")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except Exception as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        raise SystemExit(2)
