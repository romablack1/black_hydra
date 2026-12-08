#!/usr/bin/env python3
"""Static source-contract checks for the native KWin v6/PipeWire overlay."""
from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[1]
XML = (ROOT / "linux/protocols/zkde-screencast-unstable-v1.xml").read_text()
CAPTURE_H = (ROOT / "linux/kwin_screencast_capture.h").read_text()
CAPTURE_CC = (ROOT / "linux/kwin_screencast_capture.cc").read_text()
CONVERTER_CC = (ROOT / "linux/kwin_frame_converter.cc").read_text()
PATCHER = (ROOT / "scripts/apply_kwin_native_overlay.py").read_text()


def need(condition: bool, message: str) -> None:
    if not condition:
        raise AssertionError(message)


need('interface name="zkde_screencast_unstable_v1" version="6"' in XML,
     "KWin manager protocol must be v6")
need('event name="serial" since="6"' in XML and "object_serial_hi" in XML and "object_serial_low" in XML,
     "KWin v6 object serial event is missing")
need('event name="created" deprecated-since="6"' in XML,
     "Deprecated node event must remain marked deprecated")
need('entry name="embedded" value="2"' in XML and "ZKDE_SCREENCAST_UNSTABLE_V1_POINTER_EMBEDDED" in PATCHER,
     "KWin pointer embedding enum must be defined and selected")
need("const uint64_t serial = (static_cast<uint64_t>(serial_hi) << 32U)" in CAPTURE_CC,
     "PipeWire serial must be reconstructed as uint64")
need("PW_KEY_TARGET_OBJECT, serial_text.c_str()" in CAPTURE_CC,
     "PipeWire must resolve the object serial, not reuse node IDs")
need("pw_stream_connect(" in CAPTURE_CC and "PW_STREAM_FLAG_MAP_BUFFERS" in CAPTURE_CC,
     "PipeWire stream connection and CPU buffer mapping flags are required")
need("const spa_rectangle default_size{1920, 1080};" in CAPTURE_CC and
     "const spa_fraction default_framerate{30, 1};" in CAPTURE_CC and
     "&SPA_RECTANGLE(" not in CAPTURE_CC and "&SPA_FRACTION(" not in CAPTURE_CC,
     "SPA POD builder arguments must use standard C++ objects, not C compound literals")
need('"${BLACK_HYDRA_KWIN_PROTOCOL_H}"' in PATCHER.split('  target_sources(${PLUGIN_NAME} PRIVATE', 1)[1].split('  target_include_directories', 1)[0],
     "Generated Wayland client header must be a CMake target source/dependency")
need("SPA_POD_CHOICE_ENUM_Id(4,\n          SPA_VIDEO_FORMAT_BGRA,\n          SPA_VIDEO_FORMAT_BGRx,\n          SPA_VIDEO_FORMAT_RGBA,\n          SPA_VIDEO_FORMAT_RGBx)" in CAPTURE_CC,
     "PipeWire format enum choice must have a count matching the four values")
need("pw_stream_get_node_id" not in CAPTURE_CC and "PW_KEY_NODE_NAME, serial_text" not in CAPTURE_CC,
     "PipeWire target must not fall back to a possibly recycled node ID")
need("spa_format_video_raw_parse" in CAPTURE_CC and "plane->chunk->stride" in CAPTURE_CC,
     "Negotiated format and per-buffer stride must be inspected")
need("plane->chunk->offset" in CAPTURE_CC and "plane->maxsize" in CAPTURE_CC,
     "PipeWire data offsets and bounds must be validated")
need("Convert32BitToI420" in CAPTURE_CC and "RTCVideoFrame::Create" in CAPTURE_CC,
     "Real PipeWire pixels must be converted into a libwebrtc frame")
need("source_->OnCapturedFrame(rtc_frame)" in CAPTURE_CC,
     "Frame must enter the actual WebRTC video source")
need("first_frame_received_" in CAPTURE_CC and "kPipeWireFirstFrameTimeout" in CAPTURE_CC,
     "Capture start must wait for a real first video frame")
need("lifecycle_mutex_" in CAPTURE_H and "stop_mutex_" in CAPTURE_H,
     "Start/Stop lifetime race guards are required")
need("kwin_starting_ = false" in PATCHER and "kwin_starting_ = true" in PATCHER,
     "The Flutter plugin must reserve one HOST capture slot before async setup")
need("StopPipeWire();" in CAPTURE_CC[CAPTURE_CC.index("void KWinScreencastCapture::WaylandLoop"):],
     "Wayland loop exit must release the PipeWire stream")
need("required_bytes > 256ULL * 1024ULL * 1024ULL" in CONVERTER_CC,
     "Converter must bound input allocation/row stride")
need("chroma_width = (width + 1U) / 2U" in CONVERTER_CC,
     "Odd-sized frames must be supported with ceil chroma dimensions")
need("GetDisplayMediaPortal(constraints, result)" in PATCHER,
     "Original generic Portal path must remain available")
need('status == KWinScreencastCapture::StartStatus::kUnsupported' in PATCHER,
     "Only pre-request unsupported status may fall back to Portal")
need("KWinPipeWireCaptureFailed" in PATCHER,
     "Failure after KWin request must not launch a second picker")
need('"blackHydraKWinCaptureFailed"' in PATCHER and "PostResult([this, track_id, reason]()" in PATCHER,
     "Runtime capture failure must be delivered to Dart on the Flutter task runner")
need("StopScreenCaptureForTrack" in PATCHER and "FlutterWebRTC::StopScreenCaptureForTrack" in PATCHER,
     "Track/stream disposal must route to the native capture owner")
need("def repair_media_stream_lifecycle(\n    plugin: Path," in PATCHER,
     "The patcher must repair lifecycle hooks in existing installations")
need("repair_media_stream_lifecycle(plugin, backup_root=backup_root)" in PATCHER,
     "Fresh KWin overlay installation must use the same validated lifecycle repair")
stop_body = PATCHER.split("void FlutterScreenCapture::StopScreenCaptureForTrack", 1)[1].split("\n#else", 1)[0]
need(stop_body.count("const bool owns_capture") == 1,
     "Stop hook must not contain duplicate ownership declarations")
need(stop_body.index("capture->Stop();") > stop_body.index("std::lock_guard<std::mutex> lock(kwin_captures_mutex_);") and
     "kwin_starting_ = true;" in stop_body,
     "Capture thread join must occur outside the map mutex while the slot remains reserved")

print("KWIN_NATIVE_OVERLAY_CONTRACT_TESTS_OK (28 checks)")
