#!/usr/bin/env python3
"""Regression test for the flutter_webrtc 1.7.0 two-parameter API."""
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SOURCES = (
    ROOT / "native/kde_remote_desktop_input.dart",
    ROOT / "application/lib/services/kde_remote_desktop_input.dart",
)

for path in SOURCES:
    text = path.read_text(encoding="utf-8")
    expected = (
        "WebRTC.invokeMethod<Map<dynamic, dynamic>, Map<String, Object?>>(",
        "WebRTC.invokeMethod<bool, dynamic>(_activeMethod)",
        "WebRTC.invokeMethod<bool, dynamic>(_stopMethod)",
        "WebRTC.invokeMethod<bool, Map<String, Object?>>(_sendMethod, <String, Object?>{",
    )
    for call in expected:
        assert text.count(call) == 1, f"{path}: missing/duplicate fixed call: {call}"
    obsolete = (
        "WebRTC.invokeMethod<Map<dynamic, dynamic>>(",
        "WebRTC.invokeMethod<bool>(_activeMethod)",
        "WebRTC.invokeMethod<bool>(_stopMethod)",
        "WebRTC.invokeMethod<bool>(_sendMethod, <String, Object?>{",
    )
    for call in obsolete:
        assert call not in text, f"{path}: obsolete call remains: {call}"

print("PART2_WEBRTC_INVOKE_METHOD_GENERICS_OK")
