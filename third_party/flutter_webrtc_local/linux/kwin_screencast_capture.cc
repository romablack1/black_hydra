#include "kwin_screencast_capture.h"

#include <cerrno>
#include <chrono>
#include <cstdlib>
#include <cstring>
#include <memory>
#include <vector>
#include <poll.h>
#include <glib.h>
#include <sys/eventfd.h>
#include <unistd.h>

#include <spa/param/format.h>
#include <spa/buffer/buffer.h>
#include <spa/buffer/meta.h>
#include <spa/param/format-utils.h>
#include <spa/param/meta.h>
#include <spa/param/param.h>
#include <spa/param/video/format-utils.h>
#include <spa/param/video/raw.h>
#include <spa/pod/builder.h>
#include <spa/utils/result.h>

namespace flutter_webrtc_plugin {
namespace {

constexpr auto kKWinStartupTimeout = std::chrono::seconds(12);
constexpr auto kPipeWireFirstFrameTimeout = std::chrono::seconds(9);
constexpr uint32_t kMaxVideoWidth = 7680;
constexpr uint32_t kMaxVideoHeight = 4320;
constexpr uint64_t kMaxVideoPixels = 16ULL * 1024ULL * 1024ULL;

std::once_flag g_pipewire_init_once;

bool IsSupportedVideoFormat(enum spa_video_format format) {
  return format == SPA_VIDEO_FORMAT_BGRA ||
         format == SPA_VIDEO_FORMAT_BGRx ||
         format == SPA_VIDEO_FORMAT_RGBA ||
         format == SPA_VIDEO_FORMAT_RGBx;
}

}  // namespace

KWinScreencastCapture::KWinScreencastCapture(
    libwebrtc::scoped_refptr<libwebrtc::RTCVideoSource> source,
    uint32_t pointer_mode, FailureCallback failure_callback,
    CursorCallback cursor_callback)
    : source_(std::move(source)),
      pointer_mode_(pointer_mode),
      failure_callback_(std::move(failure_callback)),
      cursor_callback_(std::move(cursor_callback)) {
  registry_listener_.global = &KWinScreencastCapture::RegistryGlobal;
  registry_listener_.global_remove = &KWinScreencastCapture::RegistryGlobalRemove;

  stream_listener_.closed = &KWinScreencastCapture::StreamClosed;
  stream_listener_.created = &KWinScreencastCapture::StreamCreatedDeprecated;
  stream_listener_.failed = &KWinScreencastCapture::StreamFailed;
  stream_listener_.serial = &KWinScreencastCapture::StreamSerial;

  pw_events_.version = PW_VERSION_STREAM_EVENTS;
  pw_events_.state_changed = &KWinScreencastCapture::PipeWireStateChanged;
  pw_events_.param_changed = &KWinScreencastCapture::PipeWireParamChanged;
  pw_events_.process = &KWinScreencastCapture::PipeWireProcess;
}

KWinScreencastCapture::~KWinScreencastCapture() { Stop(); }

KWinScreencastCapture::StartStatus KWinScreencastCapture::Start(
    std::string* error) {
  if (error) error->clear();
  if (!source_) {
    if (error) *error = "libwebrtc custom video source is null";
    return StartStatus::kFailed;
  }

  StartStatus setup_status = StartStatus::kStarted;
  std::string setup_error;
  {
    // Stop() takes the same mutex before touching any partially initialized
    // Wayland object. This closes the start/disconnect race.
    std::lock_guard<std::mutex> lifecycle_lock(lifecycle_mutex_);
    if (start_called_) {
      if (error) *error = "KWin capture Start() was called more than once";
      return StartStatus::kFailed;
    }
    start_called_ = true;
    if (stop_requested_.load(std::memory_order_acquire)) {
      if (error) *error = "KWin capture was stopped before it started";
      return StartStatus::kFailed;
    }
    if (std::getenv("WAYLAND_DISPLAY") == nullptr) {
      return StartStatus::kUnsupported;
    }

    if (!PrepareWayland(&setup_error)) {
      // A KWin global/permission/output miss is detected before stream_output.
      // The caller can safely select the generic Portal backend in this case.
      setup_status = StartStatus::kUnsupported;
    } else {
      stream_ = zkde_screencast_unstable_v1_stream_output(
          manager_, output_, pointer_mode_);
      if (stream_ == nullptr) {
        setup_error = "KWin refused to create the screencast stream object";
        setup_status = StartStatus::kFailed;
      } else {
        zkde_screencast_stream_unstable_v1_add_listener(
            stream_, &stream_listener_, this);
        stream_request_sent_ = true;

        wake_fd_ = eventfd(0, EFD_CLOEXEC | EFD_NONBLOCK);
        if (wake_fd_ < 0) {
          setup_error = std::string("eventfd failed: ") + std::strerror(errno);
          setup_status = StartStatus::kFailed;
        } else if (wl_display_flush(display_) < 0 && errno != EAGAIN) {
          setup_error = std::string("Wayland flush failed: ") + std::strerror(errno);
          setup_status = StartStatus::kFailed;
        } else {
          try {
            wayland_thread_ = std::thread([this] { WaylandLoop(); });
          } catch (const std::exception& exception) {
            setup_error = std::string("Could not start Wayland dispatch thread: ") +
                          exception.what();
            setup_status = StartStatus::kFailed;
          }
        }
      }
    }
  }

  if (setup_status != StartStatus::kStarted) {
    if (error) *error = setup_error;
    Stop();
    return setup_status;
  }

  std::unique_lock<std::mutex> lock(startup_mutex_);
  const bool completed = startup_cv_.wait_for(
      lock, kKWinStartupTimeout,
      [this] { return startup_state_ != StartupState::kPending ||
                      stop_requested_.load(std::memory_order_acquire); });
  if (completed && startup_state_ == StartupState::kReady &&
      first_frame_received_.load(std::memory_order_acquire)) {
    return StartStatus::kStarted;
  }

  std::string failure = startup_error_;
  if (failure.empty()) {
    failure = completed ? "KWin/PipeWire capture stopped during startup"
                        : "Timed out waiting for the first PipeWire video frame";
  }
  lock.unlock();
  if (error) *error = failure;
  Stop();
  return StartStatus::kFailed;
}

bool KWinScreencastCapture::PrepareWayland(std::string* error) {
  display_ = wl_display_connect(nullptr);
  if (display_ == nullptr) {
    if (error) *error = "Cannot connect to the current Wayland display";
    return false;
  }

  registry_ = wl_display_get_registry(display_);
  if (registry_ == nullptr) {
    if (error) *error = "wl_display_get_registry failed";
    return false;
  }
  wl_registry_add_listener(registry_, &registry_listener_, this);
  if (wl_display_roundtrip(display_) < 0) {
    if (error) *error = std::string("Wayland registry roundtrip failed: ") +
                        std::strerror(errno);
    return false;
  }

  // Plasma 6.8 advertises protocol v6. v6 provides the 64-bit PipeWire object
  // serial; the deprecated 32-bit node id is deliberately not used.
  if (manager_ == nullptr || manager_version_ < 6) {
    if (error) *error = "KWin screencast v6 global is not available to this app";
    return false;
  }
  if (output_ == nullptr) {
    if (error) *error = "KWin registry contains no wl_output";
    return false;
  }
  return true;
}

void KWinScreencastCapture::RegistryGlobal(
    void* data, wl_registry* registry, uint32_t name, const char* interface,
    uint32_t version) {
  auto* self = static_cast<KWinScreencastCapture*>(data);
  if (std::strcmp(interface, "zkde_screencast_unstable_v1") == 0 &&
      self->manager_ == nullptr) {
    const uint32_t bind_version = version < 6 ? version : 6;
    self->manager_version_ = bind_version;
    self->manager_ = static_cast<zkde_screencast_unstable_v1*>(wl_registry_bind(
        registry, name, &zkde_screencast_unstable_v1_interface, bind_version));
  } else if (std::strcmp(interface, "wl_output") == 0 &&
             self->output_ == nullptr) {
    const uint32_t bind_version = version < 4 ? version : 4;
    self->output_global_name_ = name;
    self->output_ = static_cast<wl_output*>(
        wl_registry_bind(registry, name, &wl_output_interface, bind_version));
  }
}

void KWinScreencastCapture::RegistryGlobalRemove(
    void* data, wl_registry* registry, uint32_t name) {
  (void)registry;
  auto* self = static_cast<KWinScreencastCapture*>(data);
  if (name == self->output_global_name_ && self->stream_request_sent_) {
    self->SetStartupFailed("The selected KWin output was removed");
    self->stop_requested_.store(true, std::memory_order_release);
    self->WakeWayland();
  }
}

void KWinScreencastCapture::StreamClosed(
    void* data, zkde_screencast_stream_unstable_v1* stream) {
  (void)stream;
  auto* self = static_cast<KWinScreencastCapture*>(data);
  self->SetStartupFailed("KWin closed the screencast stream");
  self->stop_requested_.store(true, std::memory_order_release);
  self->WakeWayland();
}

void KWinScreencastCapture::StreamCreatedDeprecated(
    void* data, zkde_screencast_stream_unstable_v1* stream, uint32_t node) {
  (void)data;
  (void)stream;
  (void)node;
  // KWin v6 sends serial before this deprecated node event. Never use the
  // node id as PipeWire target because node IDs can be reused.
}

void KWinScreencastCapture::StreamFailed(
    void* data, zkde_screencast_stream_unstable_v1* stream,
    const char* message) {
  (void)stream;
  auto* self = static_cast<KWinScreencastCapture*>(data);
  self->SetStartupFailed(message == nullptr ? "KWin stream creation failed"
                                             : std::string("KWin: ") + message);
  self->stop_requested_.store(true, std::memory_order_release);
  self->WakeWayland();
}

void KWinScreencastCapture::StreamSerial(
    void* data, zkde_screencast_stream_unstable_v1* stream,
    uint32_t serial_hi, uint32_t serial_low) {
  (void)stream;
  auto* self = static_cast<KWinScreencastCapture*>(data);
  const uint64_t serial = (static_cast<uint64_t>(serial_hi) << 32U) |
                         static_cast<uint64_t>(serial_low);
  if (serial == 0) {
    self->SetStartupFailed("KWin returned an invalid PipeWire object serial");
    self->stop_requested_.store(true, std::memory_order_release);
    self->WakeWayland();
    return;
  }
  g_message("BLACK HYDRA: KWin screencast serial received; connecting PipeWire by object serial");
  std::string error;
  if (!self->StartPipeWire(serial, &error)) {
    self->SetStartupFailed(error.empty() ? "PipeWire startup failed" : error);
    self->stop_requested_.store(true, std::memory_order_release);
    self->WakeWayland();
  }
}

void KWinScreencastCapture::WaylandLoop() {
  const int display_fd = wl_display_get_fd(display_);
  if (display_fd < 0) {
    SetStartupFailed("Wayland display has no pollable file descriptor");
    stop_requested_.store(true, std::memory_order_release);
  }

  pollfd descriptors[2]{};
  descriptors[0].fd = display_fd;
  descriptors[0].events = POLLIN;
  descriptors[1].fd = wake_fd_;
  descriptors[1].events = POLLIN;

  while (!stop_requested_.load(std::memory_order_acquire)) {
    while (wl_display_prepare_read(display_) != 0) {
      if (wl_display_dispatch_pending(display_) < 0) {
        SetStartupFailed("Wayland dispatch_pending failed");
        stop_requested_.store(true, std::memory_order_release);
        break;
      }
    }
    if (stop_requested_.load(std::memory_order_acquire)) {
      wl_display_cancel_read(display_);
      break;
    }

    if (wl_display_flush(display_) < 0 && errno != EAGAIN) {
      wl_display_cancel_read(display_);
      SetStartupFailed(std::string("Wayland flush failed: ") + std::strerror(errno));
      break;
    }

    const int poll_result = poll(descriptors, 2, 250);
    if (poll_result < 0 && errno == EINTR) {
      wl_display_cancel_read(display_);
      continue;
    }
    if (poll_result < 0) {
      wl_display_cancel_read(display_);
      SetStartupFailed(std::string("Wayland poll failed: ") + std::strerror(errno));
      break;
    }

    if (descriptors[1].revents & POLLIN) {
      uint64_t value = 0;
      while (read(wake_fd_, &value, sizeof(value)) == sizeof(value)) {}
    }

    if (descriptors[0].revents & POLLIN) {
      if (wl_display_read_events(display_) < 0) {
        SetStartupFailed("Wayland read_events failed");
        break;
      }
    } else {
      wl_display_cancel_read(display_);
    }

    if (descriptors[0].revents & (POLLERR | POLLHUP | POLLNVAL)) {
      SetStartupFailed("Wayland display connection was closed");
      break;
    }
    if (wl_display_dispatch_pending(display_) < 0) {
      SetStartupFailed("Wayland dispatch_pending failed");
      break;
    }
  }

  DestroyWaylandOnOwnerThread();
  // If the compositor disconnects or PipeWire reports a fatal stream error,
  // the Wayland loop owns final PipeWire teardown. Stop() joins this thread
  // before making a second idempotent StopPipeWire() call.
  StopPipeWire();
}

void KWinScreencastCapture::DestroyWaylandOnOwnerThread() {
  if (stream_ != nullptr) {
    zkde_screencast_stream_unstable_v1_close(stream_);
    stream_ = nullptr;
  }
  if (manager_ != nullptr) {
    zkde_screencast_unstable_v1_destroy(manager_);
    manager_ = nullptr;
  }
  if (output_ != nullptr) {
    wl_output_destroy(output_);
    output_ = nullptr;
  }
  if (registry_ != nullptr) {
    wl_registry_destroy(registry_);
    registry_ = nullptr;
  }
  if (display_ != nullptr) {
    wl_display_flush(display_);
    wl_display_disconnect(display_);
    display_ = nullptr;
  }
}

void KWinScreencastCapture::WakeWayland() noexcept {
  if (wake_fd_ >= 0) {
    const uint64_t one = 1;
    const ssize_t ignored = write(wake_fd_, &one, sizeof(one));
    (void)ignored;
  }
}

void KWinScreencastCapture::SetStartupFailed(const std::string& reason) {
  {
    std::lock_guard<std::mutex> lock(startup_mutex_);
    startup_state_ = StartupState::kFailed;
    if (startup_error_.empty()) startup_error_ = reason;
  }
  startup_cv_.notify_all();

  // Once a valid first frame has been injected, any later transport/format
  // failure is a runtime failure. Stop dispatching and notify the owner once;
  // the owner performs Stop() on its platform thread, never from PipeWire's
  // process callback.
  if (first_frame_received_.load(std::memory_order_acquire)) {
    stop_requested_.store(true, std::memory_order_release);
    WakeWayland();
    if (!runtime_failure_reported_.exchange(true, std::memory_order_acq_rel) &&
        failure_callback_) {
      try {
        failure_callback_(reason);
      } catch (...) {
        // Native capture teardown must not throw through a PipeWire callback.
      }
    }
  }
}

bool KWinScreencastCapture::StartPipeWire(uint64_t object_serial,
                                          std::string* error) {
  std::call_once(g_pipewire_init_once, [] { pw_init(nullptr, nullptr); });

  pw_loop_ = pw_thread_loop_new("black-hydra-kwin-capture", nullptr);
  if (pw_loop_ == nullptr) {
    if (error) *error = "pw_thread_loop_new failed";
    return false;
  }
  if (pw_thread_loop_start(pw_loop_) < 0) {
    if (error) *error = "pw_thread_loop_start failed";
    pw_thread_loop_destroy(pw_loop_);
    pw_loop_ = nullptr;
    return false;
  }

  pw_thread_loop_lock(pw_loop_);
  pw_context_ = pw_context_new(pw_thread_loop_get_loop(pw_loop_), nullptr, 0);
  if (pw_context_ == nullptr) {
    pw_thread_loop_unlock(pw_loop_);
    if (error) *error = "pw_context_new failed";
    StopPipeWire();
    return false;
  }
  pw_core_ = pw_context_connect(pw_context_, nullptr, 0);
  if (pw_core_ == nullptr) {
    pw_thread_loop_unlock(pw_loop_);
    if (error) *error = "Cannot connect to the user's PipeWire server";
    StopPipeWire();
    return false;
  }

  const std::string serial_text = std::to_string(object_serial);
  pw_properties* properties = pw_properties_new(
      PW_KEY_MEDIA_TYPE, "Video",
      PW_KEY_MEDIA_CATEGORY, "Capture",
      PW_KEY_MEDIA_ROLE, "Screen",
      PW_KEY_TARGET_OBJECT, serial_text.c_str(),
      PW_KEY_NODE_NAME, "black-hydra-kwin-capture",
      PW_KEY_APP_ID, "com.blackhydra.black_hydra",
      nullptr);
  if (properties == nullptr) {
    pw_thread_loop_unlock(pw_loop_);
    if (error) *error = "pw_properties_new failed";
    StopPipeWire();
    return false;
  }
  pw_stream_ = pw_stream_new(pw_core_, "BLACK HYDRA KWin Screen Capture", properties);
  if (pw_stream_ == nullptr) {
    pw_thread_loop_unlock(pw_loop_);
    if (error) *error = "pw_stream_new failed";
    StopPipeWire();
    return false;
  }
  pw_stream_add_listener(pw_stream_, &pw_hook_, &pw_events_, this);

  uint8_t pod_buffer[2048]{};
  spa_pod_builder builder = SPA_POD_BUILDER_INIT(pod_buffer, sizeof(pod_buffer));
  const spa_pod* params[1] = {nullptr};
  // Keep the SPA POD arguments as named C++ objects. The SPA_RECTANGLE and
  // SPA_FRACTION macros expand to C compound literals, which are compiler
  // extensions in C++ and can fail under stricter C++ toolchains.
  const spa_rectangle default_size{1920, 1080};
  const spa_rectangle minimum_size{2, 2};
  const spa_rectangle maximum_size{kMaxVideoWidth, kMaxVideoHeight};
  const spa_fraction default_framerate{30, 1};
  // KWin's PipeWire source advertises variable FPS as 0/1 and sets
  // maxFramerate separately. A minimum of 1/1 rejects that valid format,
  // leaving PipeWire with "no more input formats" before the first frame.
  const spa_fraction minimum_framerate{0, 1};
  const spa_fraction maximum_framerate{60, 1};
  params[0] = static_cast<const spa_pod*>(spa_pod_builder_add_object(
      &builder, SPA_TYPE_OBJECT_Format, SPA_PARAM_EnumFormat,
      SPA_FORMAT_mediaType, SPA_POD_Id(SPA_MEDIA_TYPE_video),
      SPA_FORMAT_mediaSubtype, SPA_POD_Id(SPA_MEDIA_SUBTYPE_raw),
      SPA_FORMAT_VIDEO_format,
      SPA_POD_CHOICE_ENUM_Id(4,
          SPA_VIDEO_FORMAT_BGRA,
          SPA_VIDEO_FORMAT_BGRx,
          SPA_VIDEO_FORMAT_RGBA,
          SPA_VIDEO_FORMAT_RGBx),
      SPA_FORMAT_VIDEO_size,
      SPA_POD_CHOICE_RANGE_Rectangle(
          &default_size, &minimum_size, &maximum_size),
      SPA_FORMAT_VIDEO_framerate,
      SPA_POD_CHOICE_RANGE_Fraction(
          &default_framerate, &minimum_framerate, &maximum_framerate)));
  if (params[0] == nullptr) {
    pw_thread_loop_unlock(pw_loop_);
    if (error) *error = "Failed to build PipeWire SPA video format pod";
    StopPipeWire();
    return false;
  }
  const int connect_result = pw_stream_connect(
      pw_stream_, PW_DIRECTION_INPUT, PW_ID_ANY,
      static_cast<pw_stream_flags>(PW_STREAM_FLAG_AUTOCONNECT |
                                   PW_STREAM_FLAG_MAP_BUFFERS),
      params, 1);
  pw_thread_loop_unlock(pw_loop_);
  if (connect_result < 0) {
    if (error) *error = std::string("pw_stream_connect failed: ") +
                        spa_strerror(connect_result);
    StopPipeWire();
    return false;
  }

  // The KWin object serial is the stable PipeWire target. Node IDs are
  // intentionally not used, because PipeWire may reuse them after removal.
  std::unique_lock<std::mutex> lock(startup_mutex_);
  const bool got_frame = startup_cv_.wait_for(
      lock, kPipeWireFirstFrameTimeout,
      [this] { return startup_state_ != StartupState::kPending ||
                      stop_requested_.load(std::memory_order_acquire); });
  const bool ok = got_frame && startup_state_ == StartupState::kReady &&
                  first_frame_received_.load(std::memory_order_acquire);
  if (!ok && error) {
    *error = startup_error_.empty()
                 ? "PipeWire did not deliver a valid first video frame"
                 : startup_error_;
  }
  return ok;
}

void KWinScreencastCapture::StopPipeWire() {
  if (pw_loop_ == nullptr) return;

  // pw_thread_loop_lock waits for any in-flight process callback to finish;
  // source_ stays alive until after stream destruction.
  pw_thread_loop_lock(pw_loop_);
  if (pw_stream_ != nullptr) {
    pw_stream_disconnect(pw_stream_);
    pw_stream_destroy(pw_stream_);
    pw_stream_ = nullptr;
  }
  if (pw_core_ != nullptr) {
    pw_core_disconnect(pw_core_);
    pw_core_ = nullptr;
  }
  if (pw_context_ != nullptr) {
    pw_context_destroy(pw_context_);
    pw_context_ = nullptr;
  }
  pw_thread_loop_unlock(pw_loop_);
  pw_thread_loop_stop(pw_loop_);
  pw_thread_loop_destroy(pw_loop_);
  pw_loop_ = nullptr;
}

void KWinScreencastCapture::PipeWireStateChanged(
    void* data, enum pw_stream_state old_state, enum pw_stream_state state,
    const char* error) {
  (void)old_state;
  auto* self = static_cast<KWinScreencastCapture*>(data);
  if (state == PW_STREAM_STATE_ERROR) {
    self->SetStartupFailed(error == nullptr ? "PipeWire stream entered ERROR state"
                                           : std::string("PipeWire: ") + error);
  }
}

void KWinScreencastCapture::PipeWireParamChanged(
    void* data, uint32_t id, const spa_pod* param) {
  auto* self = static_cast<KWinScreencastCapture*>(data);
  if (id != SPA_PARAM_Format || param == nullptr) return;

  uint32_t media_type = 0;
  uint32_t media_subtype = 0;
  spa_video_info_raw raw{};
  if (spa_format_parse(param, &media_type, &media_subtype) < 0 ||
      media_type != SPA_MEDIA_TYPE_video ||
      media_subtype != SPA_MEDIA_SUBTYPE_raw ||
      spa_format_video_raw_parse(param, &raw) < 0 ||
      !IsSupportedVideoFormat(raw.format) ||
      raw.size.width == 0 || raw.size.height == 0 ||
      raw.size.width > kMaxVideoWidth || raw.size.height > kMaxVideoHeight ||
      static_cast<uint64_t>(raw.size.width) * raw.size.height > kMaxVideoPixels) {
    self->SetStartupFailed("PipeWire negotiated an unsupported or unsafe video format");
    return;
  }

  {
    std::lock_guard<std::mutex> lock(self->startup_mutex_);
    self->pw_format_ = raw.format;
    self->pw_width_ = raw.size.width;
    self->pw_height_ = raw.size.height;
    self->pw_format_valid_ = true;
  }

  // Request cursor metadata after the video format has been negotiated. This
  // is PipeWire's consumer handshake: SPA_PARAM_Meta is applied with
  // pw_stream_update_params(), not passed as an extra connect format.
  uint8_t meta_pod_buffer[256]{};
  spa_pod_builder meta_builder =
      SPA_POD_BUILDER_INIT(meta_pod_buffer, sizeof(meta_pod_buffer));
  const uint32_t min_cursor_meta =
      sizeof(spa_meta_cursor) + sizeof(spa_meta_bitmap) + 4U;
  const uint32_t default_cursor_meta =
      sizeof(spa_meta_cursor) + sizeof(spa_meta_bitmap) + 64U * 64U * 4U;
  const uint32_t max_cursor_meta =
      sizeof(spa_meta_cursor) + sizeof(spa_meta_bitmap) + 256U * 256U * 4U;
  const spa_pod* metadata_params[1] = {
      static_cast<const spa_pod*>(spa_pod_builder_add_object(
          &meta_builder, SPA_TYPE_OBJECT_ParamMeta, SPA_PARAM_Meta,
          SPA_PARAM_META_type, SPA_POD_Id(SPA_META_Cursor),
          SPA_PARAM_META_size,
          SPA_POD_CHOICE_RANGE_Int(default_cursor_meta,
                                  min_cursor_meta, max_cursor_meta)))};
  if (metadata_params[0] == nullptr) {
    self->SetStartupFailed("Failed to build PipeWire SPA_META_Cursor request");
    return;
  }
  const int metadata_result =
      pw_stream_update_params(self->pw_stream_, metadata_params, 1);
  if (metadata_result < 0) {
    self->SetStartupFailed(std::string("PipeWire cursor metadata request failed: ") +
                           spa_strerror(metadata_result));
    return;
  }
  self->startup_cv_.notify_all();
}

void KWinScreencastCapture::PipeWireProcess(void* data) {
  static_cast<KWinScreencastCapture*>(data)->OnPipeWireProcess();
}


void KWinScreencastCapture::PublishCursorMetadata(
    const spa_buffer* buffer, uint32_t frame_width, uint32_t frame_height) {
  if (!cursor_callback_ || buffer == nullptr) return;

  spa_meta* meta = spa_buffer_find_meta(buffer, SPA_META_Cursor);
  if (meta == nullptr || meta->data == nullptr ||
      meta->size < sizeof(spa_meta_cursor)) {
    return;
  }
  const auto* cursor = static_cast<const spa_meta_cursor*>(meta->data);
  if (!spa_meta_cursor_is_valid(cursor)) return;  // id 0 means no new update.

  KWinCursorUpdate update;
  update.id = cursor->id;
  update.x = cursor->position.x;
  update.y = cursor->position.y;
  update.hotspot_x = cursor->hotspot.x;
  update.hotspot_y = cursor->hotspot.y;
  update.frame_width = frame_width;
  update.frame_height = frame_height;
  update.visible = last_cursor_visible_;

  bool bitmap_update = false;
  if (cursor->bitmap_offset != 0) {
    if (cursor->bitmap_offset < sizeof(spa_meta_cursor) ||
        cursor->bitmap_offset > meta->size ||
        sizeof(spa_meta_bitmap) > meta->size - cursor->bitmap_offset) {
      return;
    }
    const auto* bitmap = reinterpret_cast<const spa_meta_bitmap*>(
        static_cast<const uint8_t*>(meta->data) + cursor->bitmap_offset);
    bitmap_update = true;
    if (!spa_meta_bitmap_is_valid(bitmap) || bitmap->offset == 0) {
      // A valid bitmap record with offset 0 explicitly means invisible.
      update.visible = false;
    } else {
      const uint32_t width = bitmap->size.width;
      const uint32_t height = bitmap->size.height;
      const uint64_t row_bytes = static_cast<uint64_t>(width) * 4U;
      const uint64_t available = static_cast<uint64_t>(meta->size) -
                                 cursor->bitmap_offset;
      if (width == 0 || height == 0 || width > 1024 || height > 1024 ||
          bitmap->stride < 0 ||
          static_cast<uint64_t>(bitmap->stride) < row_bytes ||
          bitmap->offset < sizeof(spa_meta_bitmap) ||
          static_cast<uint64_t>(bitmap->offset) > available) {
        return;
      }
      const uint64_t needed =
          static_cast<uint64_t>(bitmap->stride) * (height - 1U) + row_bytes;
      if (needed > available - bitmap->offset ||
          needed > 4ULL * 1024ULL * 1024ULL) {
        return;
      }

      const auto* source = reinterpret_cast<const uint8_t*>(bitmap) +
                           bitmap->offset;
      update.width = width;
      update.height = height;
      update.rgba.resize(static_cast<size_t>(width) * height * 4U);
      for (uint32_t y = 0; y < height; ++y) {
        const auto* row = source + static_cast<size_t>(y) * bitmap->stride;
        auto* destination = update.rgba.data() +
                            static_cast<size_t>(y) * width * 4U;
        for (uint32_t x = 0; x < width; ++x) {
          const auto* pixel = row + static_cast<size_t>(x) * 4U;
          auto* out = destination + static_cast<size_t>(x) * 4U;
          switch (bitmap->format) {
            case SPA_VIDEO_FORMAT_RGBA:
              out[0] = pixel[0]; out[1] = pixel[1];
              out[2] = pixel[2]; out[3] = pixel[3];
              break;
            case SPA_VIDEO_FORMAT_BGRA:
              out[0] = pixel[2]; out[1] = pixel[1];
              out[2] = pixel[0]; out[3] = pixel[3];
              break;
            case SPA_VIDEO_FORMAT_ARGB:
              out[0] = pixel[1]; out[1] = pixel[2];
              out[2] = pixel[3]; out[3] = pixel[0];
              break;
            case SPA_VIDEO_FORMAT_RGBx:
              out[0] = pixel[0]; out[1] = pixel[1];
              out[2] = pixel[2]; out[3] = 255;
              break;
            case SPA_VIDEO_FORMAT_BGRx:
              out[0] = pixel[2]; out[1] = pixel[1];
              out[2] = pixel[0]; out[3] = 255;
              break;
            default:
              update.rgba.clear();
              update.width = 0;
              update.height = 0;
              bitmap_update = false;
              break;
          }
          if (!update.rgba.empty() && out == update.rgba.data() +
                  static_cast<size_t>(y) * width * 4U +
                  static_cast<size_t>(x) * 4U) {
            // Continue while the format is supported.
          } else if (update.rgba.empty()) {
            break;
          }
        }
        if (update.rgba.empty()) break;
      }
      if (!update.rgba.empty()) {
        update.visible = true;
        update.has_bitmap = true;
      }
    }
  }

  const bool id_changed = !has_cursor_position_ || update.id != last_cursor_id_;
  const bool position_changed = !has_cursor_position_ ||
      update.x != last_cursor_x_ || update.y != last_cursor_y_;
  const bool visibility_changed = update.visible != last_cursor_visible_;
  if (!id_changed && !position_changed && !visibility_changed && !bitmap_update) {
    return;
  }

  last_cursor_id_ = update.id;
  last_cursor_x_ = update.x;
  last_cursor_y_ = update.y;
  has_cursor_position_ = true;
  last_cursor_visible_ = update.visible;
  cursor_callback_(update);
}

void KWinScreencastCapture::OnPipeWireProcess() {
  pw_buffer* pw_buffer = pw_stream_dequeue_buffer(pw_stream_);
  if (pw_buffer == nullptr) return;

  spa_buffer* buffer = pw_buffer->buffer;
  if (buffer != nullptr) {
    uint32_t frame_width = 0;
    uint32_t frame_height = 0;
    {
      std::lock_guard<std::mutex> lock(startup_mutex_);
      frame_width = pw_width_;
      frame_height = pw_height_;
    }
    PublishCursorMetadata(buffer, frame_width, frame_height);
  }
  if (buffer == nullptr || buffer->n_datas == 0) {
    SetStartupFailed("PipeWire delivered a buffer without data planes");
  } else {
    spa_data* plane = &buffer->datas[0];
    if (plane->data == nullptr) {
      // MAP_BUFFERS asks PipeWire to map CPU-readable buffers. A non-mappable
      // DMA-BUF must not be interpreted as pixels or replaced with a fake frame.
      SetStartupFailed("PipeWire supplied an unmapped DMA-BUF; CPU frame conversion is unavailable");
    } else if (plane->chunk == nullptr) {
      SetStartupFailed("PipeWire video buffer has no chunk metadata");
    } else {
      enum spa_video_format format;
      uint32_t width;
      uint32_t height;
      bool format_valid;
      {
        std::lock_guard<std::mutex> lock(startup_mutex_);
        format = pw_format_;
        width = pw_width_;
        height = pw_height_;
        format_valid = pw_format_valid_;
      }
      const uint32_t row_bytes = width * 4U;
      const int32_t signed_stride = plane->chunk->stride;
      const uint32_t stride = signed_stride > 0
                                  ? static_cast<uint32_t>(signed_stride)
                                  : 0U;
      const uint64_t required = height == 0
                                    ? 0
                                    : static_cast<uint64_t>(stride) * (height - 1U) + row_bytes;
      const uint64_t end = static_cast<uint64_t>(plane->chunk->offset) +
                           static_cast<uint64_t>(plane->chunk->size);
      if (!format_valid || !IsSupportedVideoFormat(format) || width == 0 ||
          height == 0 || stride < row_bytes ||
          end > plane->maxsize || required > plane->chunk->size) {
        SetStartupFailed("PipeWire video buffer failed dimensions/stride/size validation");
      } else {
        const auto* pixels = static_cast<const uint8_t*>(plane->data) +
                             plane->chunk->offset;
        const bool red_first = format == SPA_VIDEO_FORMAT_RGBA ||
                               format == SPA_VIDEO_FORMAT_RGBx;
        std::string conversion_error;
        black_hydra::video::I420Frame frame;
        if (!black_hydra::video::Convert32BitToI420(
                pixels, width, height, stride, red_first, &frame,
                &conversion_error)) {
          SetStartupFailed(conversion_error.empty()
                               ? "BGRA/RGBA to I420 conversion failed"
                               : conversion_error);
        } else {
          auto rtc_frame = libwebrtc::RTCVideoFrame::Create(
              static_cast<int>(width), static_cast<int>(height),
              frame.y.data(), static_cast<int>(frame.y_stride),
              frame.u.data(), static_cast<int>(frame.chroma_stride),
              frame.v.data(), static_cast<int>(frame.chroma_stride));
          if (!rtc_frame) {
            SetStartupFailed("libwebrtc RTCVideoFrame::Create returned null");
          } else {
            source_->OnCapturedFrame(rtc_frame);
            if (!first_frame_received_.exchange(true, std::memory_order_acq_rel)) {
              g_message("BLACK HYDRA: first validated KWin/PipeWire frame injected into libwebrtc");
              {
                std::lock_guard<std::mutex> lock(startup_mutex_);
                if (startup_state_ == StartupState::kPending) {
                  startup_state_ = StartupState::kReady;
                }
              }
              startup_cv_.notify_all();
            }
          }
        }
      }
    }
  }

  pw_stream_queue_buffer(pw_stream_, pw_buffer);
}

void KWinScreencastCapture::Stop() {
  std::lock_guard<std::mutex> stop_lock(stop_mutex_);
  {
    std::lock_guard<std::mutex> lifecycle_lock(lifecycle_mutex_);
    stop_requested_.store(true, std::memory_order_release);
    startup_cv_.notify_all();
    WakeWayland();
  }

  if (wayland_thread_.joinable() &&
      wayland_thread_.get_id() != std::this_thread::get_id()) {
    wayland_thread_.join();
  } else if (!wayland_thread_.joinable()) {
    std::lock_guard<std::mutex> lifecycle_lock(lifecycle_mutex_);
    DestroyWaylandOnOwnerThread();
  }

  // Joining the Wayland thread guarantees that a serial callback cannot still
  // be creating the PipeWire stream. StopPipeWire then joins the data path and
  // waits for any in-flight OnPipeWireProcess callback before releasing source_.
  StopPipeWire();
  source_ = nullptr;
  if (wake_fd_ >= 0) {
    close(wake_fd_);
    wake_fd_ = -1;
  }
}

}  // namespace flutter_webrtc_plugin
