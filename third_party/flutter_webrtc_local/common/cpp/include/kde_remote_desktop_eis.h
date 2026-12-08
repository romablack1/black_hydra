#pragma once

#include <cstdint>
#include <functional>
#include <memory>
#include <string>

namespace flutter_webrtc_plugin {

struct KdeEisStartResult {
  bool ok = false;
  bool persistent = false;
  uint32_t devices = 0;
  std::string restore_token;
  std::string error;
};

// Owns one XDG RemoteDesktop portal session and its libei sender context.
// All portal and libei operations run on a private GLib context/thread.
// The portal's EIS FD is transferred to libei via ei_setup_backend_fd().
class KdeRemoteDesktopEis {
 public:
  using StartCallback = std::function<void(KdeEisStartResult)>;

  KdeRemoteDesktopEis();
  ~KdeRemoteDesktopEis();
  KdeRemoteDesktopEis(const KdeRemoteDesktopEis&) = delete;
  KdeRemoteDesktopEis& operator=(const KdeRemoteDesktopEis&) = delete;

  // Returns false if already starting/active. Completion is always delivered
  // asynchronously on the worker thread and must be marshalled to Flutter's
  // platform thread by the caller.
  bool StartAsync(std::string restore_token, StartCallback callback);
  void Stop();
  bool active() const;
  uint32_t capabilities() const;

  // Queues a validated input event onto the libei context thread.
  bool Send(const std::string& type, int x, int y, int code,
            bool down, int touch_id, const std::string& text);

 private:
  struct Impl;
  std::unique_ptr<Impl> impl_;
};

}  // namespace flutter_webrtc_plugin
