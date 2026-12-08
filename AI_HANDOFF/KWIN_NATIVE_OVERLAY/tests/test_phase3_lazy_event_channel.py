#!/usr/bin/env python3
from __future__ import annotations

import importlib.util
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PATCHER = ROOT / "scripts/apply_phase3_lazy_event_channel.py"
FIXTURE = ROOT / "tests/fixtures/remote_webrtc_session.plus39.dart"
spec = importlib.util.spec_from_file_location("lazy_event_patcher", PATCHER)
module = importlib.util.module_from_spec(spec)
sys.modules[spec.name] = module
assert spec.loader is not None
spec.loader.exec_module(module)


class Phase3LazyEventChannelTests(unittest.TestCase):
    def test_patch_defers_channel_until_capture_and_is_idempotent(self):
        source = FIXTURE.read_text(encoding="utf-8")
        patched, changed = module.patch(source)
        self.assertTrue(changed)
        self.assertIn(module.NEW_CONSTRUCTOR, patched)
        self.assertIn(module.NEW_FIELD, patched)
        self.assertIn(module.NEW_SUBSCRIPTION, patched)
        ctor = patched[patched.index("  HydraWebRtcSession({"):patched.index(
            "  static const String _kwinCaptureFailedEvent")]
        self.assertNotIn("FlutterWebRTCEventChannel.instance", ctor)
        self.assertEqual(patched.count("FlutterWebRTCEventChannel.instance.handleEvents.stream"), 1)
        again, changed_again = module.patch(patched)
        self.assertFalse(changed_again)
        self.assertEqual(again, patched)

    def test_unknown_constructor_fails_closed(self):
        with self.assertRaisesRegex(RuntimeError, "unknown HydraWebRtcSession constructor"):
            module.patch("class HydraWebRtcSession {\n}")

    def test_injected_event_stream_remains_supported(self):
        patched, _ = module.patch(FIXTURE.read_text(encoding="utf-8"))
        self.assertIn("_nativeEventsOverride = nativeEvents", patched)
        self.assertIn("_nativeEventsOverride ??", patched)


if __name__ == "__main__":
    unittest.main(verbosity=2)
