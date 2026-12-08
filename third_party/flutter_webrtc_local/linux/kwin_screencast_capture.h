#pragma once

#include <atomic>
#include <condition_variable>
#include <functional>
#include <cstdint>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

#include <pipewire/pipewire.h>
#include <spa/param/video/format-utils.h>
#include <spa/param/video/raw.h>
#include <wayland-client.h>
#include "zkde-screencast-unstable-v1-client-protocol.h"

#include "rtc_video_source.h"
#include "kwin_frame_converter.h"

namespace flutter_webrtc_plugin {

struct KWinCursorUpdate {
  uint32_t id = 0;
  int32_t x = 0;
  int32_t y = 0;
  int32_t hotspot_x = 0;
  int32_t hotspot_y = 0;
  uint32_t frame_width = 0;
  uint32_t frame_height = 0;
  uint32_t width = 0;
  uint32_t height = 0;
  bool visible = false;
  bool has_bitmap = false;
  std::vector<uint8_t> rgba;
};

// A single-output KWin v6 -> PipeWire capturer. It owns every native object it
// creates and injects validated I420 frames into the supplied libwebrtc source.
// This class is Linux-only and never opens an XDG ScreenCast picker.
class KWinScreencastCapture final {
 public:
  enum class StartStatus { kStarted, kUnsupported, kFailed };

  using FailureCallback = std::function<void(const std::string&)>;
  using CursorCallback = std::function<void(const KWinCursorUpdate&)>;

  explicit KWinScreencastCapture(
      libwebrtc::scoped_refptr<libwebrtc::RTCVideoSource> source,
      uint32_t pointer_mode, FailureCallback failure_callback = {},
      CursorCallback cursor_callback = {});
  ~KWinScreencastCapture();

  KWinScreencastCapture(const KWinScreencastCapture&) = delete;
  KWinScreencastCapture& operator=(const KWinScreencastCapture&) = delete;

  // Unsupported is returned only before stream_output is sent. Once the KWin
  // stream request is sent, all errors are hard failures (no second picker).
  StartStatus Start(std::string* error);
  void Stop();

  bool first_frame_received() const noexcept {
    return first_frame_received_.load(std::memory_order_acquire);
  }

 private:
  enum class StartupState { kPending, kReady, kFailed };

  bool PrepareWayland(std::string* error);
  void WaylandLoop();
  void DestroyWaylandOnOwnerThread();
  void WakeWayland() noexcept;
  void SetStartupFailed(const std::string& reason);
  bool StartPipeWire(uint64_t object_serial, std::string* error);
  void StopPipeWire();
  void OnPipeWireProcess();
  void PublishCursorMetadata(const struct spa_buffer* buffer,
                             uint32_t frame_width, uint32_t frame_height);

  static void RegistryGlobal(void* data, wl_registry* registry,
                             uint32_t name, const char* interface,
                             uint32_t version);
  static void RegistryGlobalRemove(void* data, wl_registry* registry,
                                   uint32_t name);
  static void StreamClosed(void* data,
                           zkde_screencast_stream_unstable_v1* stream);
  static void StreamCreatedDeprecated(void* data,
                                      zkde_screencast_stream_unstable_v1* stream,
                                      uint32_t node);
  static void StreamFailed(void* data,
                           zkde_screencast_stream_unstable_v1* stream,
                           const char* message);
  static void StreamSerial(void* data,
                           zkde_screencast_stream_unstable_v1* stream,
                           uint32_t serial_hi, uint32_t serial_low);

  static void PipeWireStateChanged(void* data, enum pw_stream_state old_state,
                                   enum pw_stream_state state, const char* error);
  static void PipeWireParamChanged(void* data, uint32_t id,
                                   const struct spa_pod* param);
  static void PipeWireProcess(void* data);

  libwebrtc::scoped_refptr<libwebrtc::RTCVideoSource> source_;
  const uint32_t pointer_mode_;
  FailureCallback failure_callback_;
  CursorCallback cursor_callback_;
  uint32_t last_cursor_id_ = 0;
  int32_t last_cursor_x_ = 0;
  int32_t last_cursor_y_ = 0;
  bool has_cursor_position_ = false;
  bool last_cursor_visible_ = false;

  // Start setup and Stop must not race while Wayland objects/eventfd are being
  // created. stop_mutex_ serializes repeated Stop calls.
  std::mutex lifecycle_mutex_;
  std::mutex stop_mutex_;
  bool start_called_ = false;
  std::atomic<bool> runtime_failure_reported_{false};
  std::atomic<bool> stop_requested_{false};
  std::atomic<bool> first_frame_received_{false};
  std::mutex startup_mutex_;
  std::condition_variable startup_cv_;
  StartupState startup_state_ = StartupState::kPending;
  std::string startup_error_;
  bool pw_format_valid_ = false;
  enum spa_video_format pw_format_ = SPA_VIDEO_FORMAT_UNKNOWN;
  uint32_t pw_width_ = 0;
  uint32_t pw_height_ = 0;

  wl_display* display_ = nullptr;
  wl_registry* registry_ = nullptr;
  wl_output* output_ = nullptr;
  zkde_screencast_unstable_v1* manager_ = nullptr;
  zkde_screencast_stream_unstable_v1* stream_ = nullptr;
  uint32_t manager_version_ = 0;
  uint32_t output_global_name_ = 0;
  int wake_fd_ = -1;
  std::thread wayland_thread_;
  bool stream_request_sent_ = false;

  wl_registry_listener registry_listener_{};
  zkde_screencast_stream_unstable_v1_listener stream_listener_{};
  pw_stream_events pw_events_{};
  spa_hook pw_hook_{};
  pw_thread_loop* pw_loop_ = nullptr;
  pw_context* pw_context_ = nullptr;
  pw_core* pw_core_ = nullptr;
  pw_stream* pw_stream_ = nullptr;
};

}  // namespace flutter_webrtc_plugin
