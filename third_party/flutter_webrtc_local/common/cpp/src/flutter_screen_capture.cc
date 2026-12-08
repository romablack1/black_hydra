#include "flutter_screen_capture.h"
#ifdef BLACK_HYDRA_HAVE_KWIN
#include "kwin_screencast_capture.h"
#endif

#include <cstdlib>
#include <string>
#ifdef BLACK_HYDRA_HAVE_KWIN
#include <glib.h>
#endif
#include "flutter_utf8_sanitize.h"

#include "task_runner.h"

#include <chrono>
#include <stdexcept>

#ifdef _WIN32
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#endif

namespace flutter_webrtc_plugin {

namespace {

// Waits, for a bounded time, until `capturer` holds the only reference left,
// so that the capturer is destroyed on the calling thread when this returns
// rather than on whichever thread happens to let go of it last. Callers move
// their reference in, so that `capturer` is the caller's only one.
void ReleaseOnCurrentThread(scoped_refptr<RTCDesktopCapturer> capturer) {
  const auto deadline =
      std::chrono::steady_clock::now() + std::chrono::seconds(2);
  while (std::chrono::steady_clock::now() < deadline) {
    // AddRef returns the new count, so 2 means `capturer` is the only owner.
    const int count = capturer->AddRef();
    capturer->Release();
    if (count <= 2) {
      break;
    }
    std::this_thread::sleep_for(std::chrono::milliseconds(5));
  }
}

}  // namespace

// libwebrtc keeps raw pointers to its media list and capturer observers. It
// checks them on one thread and calls them on the signaling thread, without
// synchronization, and it can still call them while the plugin is torn down
// (for example, a thumbnail finishing, or a capturer stopping when the
// factory is released). Clearing the pointer with DeRegister...Observer() is
// not safe for the same reason. So libwebrtc is given this proxy instead of
// the FlutterScreenCapture itself. Detach() turns every later call into a
// no-op, and the proxy is intentionally never freed.
class FlutterScreenCapture::ObserverProxy : public MediaListObserver,
                                            public DesktopCapturerObserver {
 public:
  explicit ObserverProxy(FlutterScreenCapture* target) : target_(target) {}

  // Waits for a call in progress to return.
  void Detach() {
    std::lock_guard<std::mutex> lock(mutex_);
    target_ = nullptr;
  }

  void OnMediaSourceAdded(scoped_refptr<MediaSource> source) override {
    std::lock_guard<std::mutex> lock(mutex_);
    if (target_) {
      target_->OnMediaSourceAdded(source);
    }
  }

  void OnMediaSourceRemoved(scoped_refptr<MediaSource> source) override {
    std::lock_guard<std::mutex> lock(mutex_);
    if (target_) {
      target_->OnMediaSourceRemoved(source);
    }
  }

  void OnMediaSourceNameChanged(scoped_refptr<MediaSource> source) override {
    std::lock_guard<std::mutex> lock(mutex_);
    if (target_) {
      target_->OnMediaSourceNameChanged(source);
    }
  }

  void OnMediaSourceThumbnailChanged(
      scoped_refptr<MediaSource> source) override {
    std::lock_guard<std::mutex> lock(mutex_);
    if (target_) {
      target_->OnMediaSourceThumbnailChanged(source);
    }
  }

  void OnStart(scoped_refptr<RTCDesktopCapturer> capturer) override {
    std::lock_guard<std::mutex> lock(mutex_);
    if (target_) {
      target_->OnStart(capturer);
    }
  }

  void OnPaused(scoped_refptr<RTCDesktopCapturer> capturer) override {
    std::lock_guard<std::mutex> lock(mutex_);
    if (target_) {
      target_->OnPaused(capturer);
    }
  }

  void OnStop(scoped_refptr<RTCDesktopCapturer> capturer) override {
    std::lock_guard<std::mutex> lock(mutex_);
    if (target_) {
      target_->OnStop(capturer);
    }
  }

  void OnError(scoped_refptr<RTCDesktopCapturer> capturer) override {
    std::lock_guard<std::mutex> lock(mutex_);
    if (target_) {
      target_->OnError(capturer);
    }
  }

 private:
  std::mutex mutex_;
  FlutterScreenCapture* target_;
};

FlutterScreenCapture::FlutterScreenCapture(FlutterWebRTCBase* base)
    : base_(base), observer_proxy_(new ObserverProxy(this)) {
  // Started here rather than in the initializer list, so that every member
  // the loop uses is constructed first.
  worker_thread_ = std::thread([this] { WorkerLoop(); });
}

FlutterScreenCapture::~FlutterScreenCapture() {
  closing_ = true;

  // From here on libwebrtc callbacks no longer reach this object.
  observer_proxy_->Detach();

  // Stop the capturers that are still running, so that their capture loops
  // end now. They are destroyed later, when the factory is released, and
  // that joins each capture thread.
  std::vector<scoped_refptr<RTCDesktopCapturer>> capturers;
  {
    std::lock_guard<std::mutex> lock(capturers_mutex_);
    capturers.swap(active_capturers_);
  }
  for (auto& capturer : capturers) {
    capturer->Stop();
  }

#ifdef BLACK_HYDRA_HAVE_KWIN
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

void FlutterScreenCapture::StopWorker() {
  {
    std::lock_guard<std::mutex> lock(worker_mutex_);
    worker_stopping_ = true;
  }
  worker_cv_.notify_all();
#ifdef _WIN32
  // The task in progress may be enumerating or capturing windows of this
  // process, which sends messages to this thread and waits for the answer.
  // Keep answering sent messages until the worker is done. Posted messages
  // are left in the queue.
  while (!worker_exited_) {
    MsgWaitForMultipleObjects(0, nullptr, FALSE, 10, QS_SENDMESSAGE);
    MSG msg;
    PeekMessage(&msg, nullptr, 0, 0, PM_NOREMOVE | PM_QS_SENDMESSAGE);
  }
#endif
  if (worker_thread_.joinable()) {
    worker_thread_.join();
  }
}

void FlutterScreenCapture::PostToWorker(std::function<void()> task) {
  {
    std::lock_guard<std::mutex> lock(worker_mutex_);
    if (worker_stopping_) {
      return;
    }
    worker_tasks_.push_back(std::move(task));
  }
  worker_cv_.notify_one();
}

void FlutterScreenCapture::WorkerLoop() {
  for (;;) {
    std::function<void()> task;
    {
      std::unique_lock<std::mutex> lock(worker_mutex_);
      worker_cv_.wait(
          lock, [this] { return worker_stopping_ || !worker_tasks_.empty(); });
      if (worker_stopping_) {
        break;
      }
      task = std::move(worker_tasks_.front());
      worker_tasks_.pop_front();
    }
    task();
  }
  // Drop the tasks still queued on this thread rather than the destructor's.
  // A queued task may hold the last reference to a stopped capturer, and
  // releasing that reference joins the capturer's thread.
  std::deque<std::function<void()>> dropped;
  {
    std::lock_guard<std::mutex> lock(worker_mutex_);
    dropped.swap(worker_tasks_);
  }
  dropped.clear();
  worker_exited_ = true;
}

void FlutterScreenCapture::PostResult(std::function<void()> reply) {
  if (closing_) {
    return;
  }
  if (base_->task_runner_) {
    base_->task_runner_->EnqueueTask(std::move(reply));
  } else {
    reply();
  }
}

#ifdef BLACK_HYDRA_HAVE_KWIN
void FlutterScreenCapture::PostCursorEvent(EncodableMap payload) {
  bool schedule_flush = false;
  {
    std::lock_guard<std::mutex> lock(cursor_event_mutex_);
    const auto previous_bitmap =
        pending_cursor_event_.find(EncodableValue("rgba"));
    const auto incoming_bitmap = payload.find(EncodableValue("rgba"));

    // A position-only update must not erase a bitmap that has not reached
    // Dart yet. Do not retain already-delivered bitmaps between flushes.
    if (incoming_bitmap == payload.end() &&
        previous_bitmap != pending_cursor_event_.end()) {
      payload[EncodableValue("rgba")] = previous_bitmap->second;
      for (const char* key : {"width", "height"}) {
        const EncodableValue map_key(key);
        const auto previous_value = pending_cursor_event_.find(map_key);
        if (previous_value != pending_cursor_event_.end()) {
          payload[map_key] = previous_value->second;
        }
      }
    }

    pending_cursor_event_ = std::move(payload);
    if (!cursor_event_scheduled_) {
      cursor_event_scheduled_ = true;
      schedule_flush = true;
    }
  }

  if (schedule_flush) {
    PostResult([this]() { FlushCursorEvent(); });
  }
}

void FlutterScreenCapture::FlushCursorEvent() {
  EncodableMap payload;
  {
    std::lock_guard<std::mutex> lock(cursor_event_mutex_);
    payload = std::move(pending_cursor_event_);
    pending_cursor_event_.clear();
    cursor_event_scheduled_ = false;
  }
  if (closing_ || payload.empty()) return;
  base_->event_channel()->Success(EncodableValue(std::move(payload)), false);
}
#endif

std::vector<scoped_refptr<MediaSource>>
FlutterScreenCapture::SourcesSnapshot() {
  std::lock_guard<std::mutex> lock(sources_mutex_);
  return sources_;
}

scoped_refptr<MediaSource> FlutterScreenCapture::FindSource(
    const std::string& source_id) {
  std::lock_guard<std::mutex> lock(sources_mutex_);
  scoped_refptr<MediaSource> source;
  for (auto src : sources_) {
    if (src->id().std_string() == source_id) {
      source = src;
    }
  }
  return source;
}

bool FlutterScreenCapture::BuildDesktopSourcesList(const EncodableList& types,
                                                   bool force_reload) {
  std::lock_guard<std::mutex> build_lock(build_mutex_);
  size_t size = types.size();
  std::vector<scoped_refptr<MediaSource>> sources;
  // Publishes whatever was built so far, also when an unknown type stops the
  // build early, as the list was always left that way before.
  auto publish = [this, &sources]() {
    std::lock_guard<std::mutex> lock(sources_mutex_);
    sources_ = std::move(sources);
  };
  for (size_t i = 0; i < size; i++) {
    std::string type_str = GetValue<std::string>(types[i]);
    DesktopType desktop_type = DesktopType::kScreen;
    if (type_str == "screen") {
      desktop_type = DesktopType::kScreen;
    } else if (type_str == "window") {
      desktop_type = DesktopType::kWindow;
    } else {
      publish();
      return false;
    }
    scoped_refptr<RTCDesktopMediaList> source_list;
    auto it = medialist_.find(desktop_type);
    if (it != medialist_.end()) {
      source_list = (*it).second;
    } else {
      source_list = base_->desktop_device_->GetDesktopMediaList(desktop_type);
      source_list->RegisterMediaListObserver(observer_proxy_);
      medialist_[desktop_type] = source_list;
    }
#ifdef __linux__
    try {
      source_list->UpdateSourceList(force_reload, false);
    } catch (...) {
      continue;
    }
#else
    source_list->UpdateSourceList(force_reload, false);
#endif
    int count = source_list->GetSourceCount();
    for (int j = 0; j < count; j++) {
      sources.push_back(source_list->GetSource(j));
    }
  }
  publish();
  return true;
}

void FlutterScreenCapture::GetDesktopSources(
    const EncodableList& types,
    std::unique_ptr<MethodResultProxy> result) {
  std::shared_ptr<MethodResultProxy> shared_result(std::move(result));
  PostToWorker([this, types, shared_result]() {
    if (!BuildDesktopSourcesList(types, true)) {
      PostResult([shared_result]() {
        shared_result->Error("Bad Arguments", "Failed to get desktop sources");
      });
      return;
    }

    EncodableList sources;
    for (auto source : SourcesSnapshot()) {
      EncodableMap info;
      info[EncodableValue("id")] = EncodableValue(source->id().std_string());
      info[EncodableValue("name")] =
          EncodableValue(SanitizeUtf8ForFlutter(source->name().std_string()));
      info[EncodableValue("type")] =
          EncodableValue(source->type() == kWindow ? "window" : "screen");
      // TODO "thumbnailSize"
      info[EncodableValue("thumbnailSize")] = EncodableMap{
          {EncodableValue("width"), EncodableValue(0)},
          {EncodableValue("height"), EncodableValue(0)},
      };
      sources.push_back(EncodableValue(info));
    }

    auto map = EncodableMap();
    map[EncodableValue("sources")] = sources;
    PostResult([shared_result, map]() {
      shared_result->Success(EncodableValue(map));
    });
  });
}

void FlutterScreenCapture::UpdateDesktopSources(
    const EncodableList& types,
    std::unique_ptr<MethodResultProxy> result) {
  std::shared_ptr<MethodResultProxy> shared_result(std::move(result));
  PostToWorker([this, types, shared_result]() {
    if (!BuildDesktopSourcesList(types, false)) {
      PostResult([shared_result]() {
        shared_result->Error("Bad Arguments",
                             "Failed to update desktop sources");
      });
      return;
    }
    auto map = EncodableMap();
    map[EncodableValue("result")] = true;
    PostResult([shared_result, map]() {
      shared_result->Success(EncodableValue(map));
    });
  });
}

void FlutterScreenCapture::OnMediaSourceAdded(
    scoped_refptr<MediaSource> source) {
  EncodableMap info;
  info[EncodableValue("event")] = "desktopSourceAdded";
  info[EncodableValue("id")] = EncodableValue(source->id().std_string());
  info[EncodableValue("name")] =
      EncodableValue(SanitizeUtf8ForFlutter(source->name().std_string()));
  info[EncodableValue("type")] =
      EncodableValue(source->type() == kWindow ? "window" : "screen");
  // TODO "thumbnailSize"
  info[EncodableValue("thumbnailSize")] = EncodableMap{
      {EncodableValue("width"), EncodableValue(0)},
      {EncodableValue("height"), EncodableValue(0)},
  };
  base_->event_channel()->Success(EncodableValue(info));
}

void FlutterScreenCapture::OnMediaSourceRemoved(
    scoped_refptr<MediaSource> source) {
  EncodableMap info;
  info[EncodableValue("event")] = "desktopSourceRemoved";
  info[EncodableValue("id")] = EncodableValue(source->id().std_string());
  base_->event_channel()->Success(EncodableValue(info));
}

void FlutterScreenCapture::OnMediaSourceNameChanged(
    scoped_refptr<MediaSource> source) {
  EncodableMap info;
  info[EncodableValue("event")] = "desktopSourceNameChanged";
  info[EncodableValue("id")] = EncodableValue(source->id().std_string());
  info[EncodableValue("name")] =
      EncodableValue(SanitizeUtf8ForFlutter(source->name().std_string()));
  base_->event_channel()->Success(EncodableValue(info));
}

void FlutterScreenCapture::OnMediaSourceThumbnailChanged(
    scoped_refptr<MediaSource> source) {
  EncodableMap info;
  info[EncodableValue("event")] = "desktopSourceThumbnailChanged";
  info[EncodableValue("id")] = EncodableValue(source->id().std_string());
  info[EncodableValue("thumbnail")] =
      EncodableValue(source->thumbnail().std_vector());
  base_->event_channel()->Success(EncodableValue(info));
}

void FlutterScreenCapture::OnStart(scoped_refptr<RTCDesktopCapturer> capturer) {
}

void FlutterScreenCapture::OnPaused(
    scoped_refptr<RTCDesktopCapturer> capturer) {}

void FlutterScreenCapture::OnStop(scoped_refptr<RTCDesktopCapturer> capturer) {
  if (loopback_capturer_) {
    loopback_capturer_->Stop();
    loopback_capturer_.reset();
    loopback_audio_source_ = nullptr;
  }

  // The capturer is stopping, typically from its track source's destructor,
  // which is about to drop its own reference. Hand ours to the worker thread
  // so the final release, which joins the capturer's thread, happens there.
  scoped_refptr<RTCDesktopCapturer> retired;
  {
    std::lock_guard<std::mutex> lock(capturers_mutex_);
    for (auto it = active_capturers_.begin(); it != active_capturers_.end();
         ++it) {
      if (it->get() == capturer.get()) {
        retired = *it;
        active_capturers_.erase(it);
        break;
      }
    }
  }
  if (retired.get()) {
    PostToWorker([retired]() mutable {
      ReleaseOnCurrentThread(std::move(retired));
    });
  }
}

void FlutterScreenCapture::OnError(scoped_refptr<RTCDesktopCapturer> capturer) {
}

void FlutterScreenCapture::GetDesktopSourceThumbnail(
    std::string source_id,
    int width,
    int height,
    std::unique_ptr<MethodResultProxy> result) {
  (void)width;
  (void)height;
  std::shared_ptr<MethodResultProxy> shared_result(std::move(result));
  PostToWorker([this, source_id, shared_result]() {
    scoped_refptr<MediaSource> source = FindSource(source_id);
    if (source.get() == nullptr) {
      PostResult([shared_result]() {
        shared_result->Error("Bad Arguments",
                             "Failed to get desktop source thumbnail");
      });
      return;
    }
    source->UpdateThumbnail();
    EncodableValue thumbnail(source->thumbnail().std_vector());
    PostResult(
        [shared_result, thumbnail]() { shared_result->Success(thumbnail); });
  });
}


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
  const std::string requested_cursor_mode =
      findString(video_constraints, "blackHydraCursorMode");
  if (requested_cursor_mode == "metadata") {
    pointer_mode = ZKDE_SCREENCAST_UNSTABLE_V1_POINTER_METADATA;
  } else if (requested_cursor_mode == "embedded") {
    pointer_mode = ZKDE_SCREENCAST_UNSTABLE_V1_POINTER_EMBEDDED;
  }

  // Handle both WebRTC cursor constraint representations:
  // strings ("always", "motion", "never") and plain booleans.
  const auto cursor_it = video_constraints.find(EncodableValue("cursor"));
  if (cursor_it != video_constraints.end()) {
    const std::string cursor = findString(video_constraints, "cursor");

    if (cursor == "never") {
      pointer_mode = ZKDE_SCREENCAST_UNSTABLE_V1_POINTER_HIDDEN;
    } else if (TypeIs<bool>(cursor_it->second) &&
               !GetValue<bool>(cursor_it->second)) {
      pointer_mode = ZKDE_SCREENCAST_UNSTABLE_V1_POINTER_HIDDEN;
    }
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
      },
      [this, track_id](const KWinCursorUpdate& cursor) {
        EncodableMap payload;
        payload[EncodableValue("trackId")] = EncodableValue(track_id);
        payload[EncodableValue("cursorId")] = EncodableValue(static_cast<int32_t>(cursor.id));
        payload[EncodableValue("x")] = EncodableValue(cursor.x);
        payload[EncodableValue("y")] = EncodableValue(cursor.y);
        payload[EncodableValue("hotspotX")] = EncodableValue(cursor.hotspot_x);
        payload[EncodableValue("hotspotY")] = EncodableValue(cursor.hotspot_y);
        payload[EncodableValue("frameWidth")] = EncodableValue(static_cast<int32_t>(cursor.frame_width));
        payload[EncodableValue("frameHeight")] = EncodableValue(static_cast<int32_t>(cursor.frame_height));
        payload[EncodableValue("visible")] = EncodableValue(cursor.visible);
        payload[EncodableValue("width")] = EncodableValue(static_cast<int32_t>(cursor.width));
        payload[EncodableValue("height")] = EncodableValue(static_cast<int32_t>(cursor.height));
        if (cursor.has_bitmap && !cursor.rgba.empty()) {
          EncodableList rgba;
          rgba.reserve(cursor.rgba.size());
          for (const uint8_t value : cursor.rgba) {
            rgba.emplace_back(static_cast<int32_t>(value));
          }
          payload[EncodableValue("rgba")] = EncodableValue(std::move(rgba));
        }
        payload[EncodableValue("event")] = EncodableValue("blackHydraCursorMetadata");
        PostCursorEvent(std::move(payload));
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

void FlutterScreenCapture::GetDisplayMediaPortal(
    const EncodableMap& constraints,
    std::shared_ptr<MethodResultProxy> result) {
  std::string source_id = "0";
  // DesktopType source_type = kScreen;
  double fps = 30.0;
  // Whether the OS cursor is composited into the captured frames, driven by the
  // getDisplayMedia "cursor" video constraint. Defaults to true so behaviour is
  // unchanged when the constraint is absent — that is libwebrtc's own default.
  bool show_cursor = true;

  const EncodableMap video = findMap(constraints, "video");
  if (video != EncodableMap()) {
    const EncodableMap deviceId = findMap(video, "deviceId");
    if (deviceId != EncodableMap()) {
      source_id = findString(deviceId, "exact");
      if (source_id.empty()) {
        result->Error("Bad Arguments", "Incorrect video->deviceId->exact");
        return;
      }
      if (source_id != "0") {
        // source_type = DesktopType::kWindow;
      }
    }
    const EncodableMap mandatory = findMap(video, "mandatory");
    if (mandatory != EncodableMap()) {
      double frameRate = findDouble(mandatory, "frameRate");
      if (frameRate != 0.0) {
        fps = frameRate;
      }
    }
    // Accept both the spec's string form ("always"/"never") and a plain bool.
    // Only an explicitly supplied constraint moves off the default, so callers
    // that pass no "cursor" key keep exactly the behaviour they have today.
    const std::string cursor = findString(video, "cursor");
    if (!cursor.empty()) {
      show_cursor = (cursor == "always");
    } else if (video.find(EncodableValue("cursor")) != video.end()) {
      show_cursor = findBoolean(video, "cursor");
    }
  }

  std::string uuid = base_->GenerateUUID();

  scoped_refptr<RTCMediaStream> stream =
      base_->factory_->CreateStream(uuid.c_str());

  EncodableMap params;
  params[EncodableValue("streamId")] = EncodableValue(uuid);

  // AUDIO

  bool capture_audio = false;
  {
    auto audio_it = constraints.find(EncodableValue("audio"));
    if (audio_it != constraints.end()) {
      if (TypeIs<bool>(audio_it->second)) {
        capture_audio = GetValue<bool>(audio_it->second);
      } else if (TypeIs<EncodableMap>(audio_it->second)) {
        capture_audio = true;
      }
    }
  }

  if (capture_audio) {
    // Stop any previous loopback session before starting a new one.
    if (loopback_capturer_) {
      loopback_capturer_->Stop();
      loopback_capturer_.reset();
    }

    // Disable all audio processing for loopback capture.  Echo cancellation,
    // AGC, and noise suppression are designed for microphone input; applied to
    // system audio they treat the captured content as echo/noise and destroy it.
    RTCAudioOptions loopback_opts;
    loopback_opts.echo_cancellation = false;
    loopback_opts.auto_gain_control = false;
    loopback_opts.noise_suppression = false;
    const std::string loopback_source_label =
      "screen_loopback_input_" + base_->GenerateUUID();
    loopback_audio_source_ = base_->factory_->CreateAudioSource(
      loopback_source_label.c_str(), RTCAudioSource::SourceType::kCustom,
        loopback_opts);

    std::string audio_uuid = base_->GenerateUUID();
    scoped_refptr<RTCAudioTrack> audio_track =
        base_->factory_->CreateAudioTrack(loopback_audio_source_,
                                          audio_uuid.c_str());

    loopback_capturer_ = CreateLoopbackCapturer(source_id);

    if (loopback_capturer_ && loopback_capturer_->Start(loopback_audio_source_)) {
      EncodableMap audio_info;
      audio_info[EncodableValue("id")] =
          EncodableValue(audio_track->id().std_string());
      audio_info[EncodableValue("label")] =
          EncodableValue(audio_track->id().std_string());
      audio_info[EncodableValue("kind")] =
          EncodableValue(audio_track->kind().std_string());
      audio_info[EncodableValue("enabled")] =
          EncodableValue(audio_track->enabled());

      EncodableList audioTracks;
      audioTracks.push_back(EncodableValue(audio_info));
      params[EncodableValue("audioTracks")] = EncodableValue(audioTracks);

      stream->AddTrack(audio_track);
      base_->local_tracks_[audio_track->id().std_string()] = audio_track;
    } else {
      // Loopback init failed or not supported — continue without audio.
      loopback_capturer_.reset();
      loopback_audio_source_ = nullptr;
      params[EncodableValue("audioTracks")] = EncodableValue(EncodableList());
    }
  } else {
    params[EncodableValue("audioTracks")] = EncodableValue(EncodableList());
  }

  // VIDEO

  EncodableMap video_constraints;
  auto it = constraints.find(EncodableValue("video"));
  if (it != constraints.end() && TypeIs<EncodableMap>(it->second)) {
    video_constraints = GetValue<EncodableMap>(it->second);
  }

  scoped_refptr<MediaSource> source = FindSource(source_id);

#ifdef __linux__
  // If the caller didn't specify a source (source_id == "0"), fall back to
  // the first available screen. When a specific source_id was requested but
  // isn't in the (possibly stale) cached list, rebuild the list and retry
  // the match instead of silently capturing the wrong source.
  // This fallback builds the list on the platform thread. That is safe on
  // Linux, where enumerating windows does not wait on their message loops.
  {
    auto sources = SourcesSnapshot();
    if (!source.get() && !sources.empty() && source_id == "0") {
      source = sources.front();
    }
  }
  if (!source.get()) {
    EncodableList types;
    types.push_back(EncodableValue(std::string("screen")));
    BuildDesktopSourcesList(types, true);
    source = FindSource(source_id);
    auto sources = SourcesSnapshot();
    if (!source.get() && !sources.empty() && source_id == "0") {
      source = sources.front();
    }
  }
#endif

  if (!source.get()) {
    result->Error("Bad Arguments", "source not found!");
    return;
  }

  scoped_refptr<RTCDesktopCapturer> desktop_capturer =
      base_->desktop_device_->CreateDesktopCapturer(source, show_cursor);

  if (!desktop_capturer.get()) {
    result->Error("Bad Arguments", "CreateDesktopCapturer failed!");
    return;
  }

  desktop_capturer->RegisterDesktopCapturerObserver(observer_proxy_);
  {
    std::lock_guard<std::mutex> lock(capturers_mutex_);
    active_capturers_.push_back(desktop_capturer);
  }

  const char* video_source_label = "screen_capture_input";

  scoped_refptr<RTCVideoSource> video_source =
      base_->factory_->CreateDesktopSource(
          desktop_capturer, video_source_label,
          base_->ParseMediaConstraints(video_constraints));

  // TODO: RTCVideoSource -> RTCVideoTrack

  scoped_refptr<RTCVideoTrack> track =
      base_->factory_->CreateVideoTrack(video_source, uuid.c_str());

  EncodableList videoTracks;
  EncodableMap info;
  info[EncodableValue("id")] = EncodableValue(track->id().std_string());
  info[EncodableValue("label")] = EncodableValue(track->id().std_string());
  info[EncodableValue("kind")] = EncodableValue(track->kind().std_string());
  info[EncodableValue("enabled")] = EncodableValue(track->enabled());
  videoTracks.push_back(EncodableValue(info));
  params[EncodableValue("videoTracks")] = EncodableValue(videoTracks);

  stream->AddTrack(track);

  base_->local_tracks_[track->id().std_string()] = track;
  base_->video_sources_[track->id().std_string()] = {video_source};

  base_->local_streams_[uuid] = stream;

  desktop_capturer->Start(uint32_t(fps));

  result->Success(EncodableValue(params));
}

}  // namespace flutter_webrtc_plugin
