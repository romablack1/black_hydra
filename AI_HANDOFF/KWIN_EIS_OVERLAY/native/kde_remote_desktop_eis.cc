#include "kde_remote_desktop_eis.h"

#include <libei.h>
#include <gio/gio.h>
#include <gio/gunixfdlist.h>
#include <glib-unix.h>
#include <linux/input-event-codes.h>
#include <poll.h>
#include <set>
#include <unistd.h>

#include <algorithm>
#include <atomic>
#include <cerrno>
#include <chrono>
#include <cstdint>
#include <cstring>
#include <map>
#include <mutex>
#include <thread>
#include <system_error>
#include <utility>
#include <vector>

namespace flutter_webrtc_plugin {
namespace {
constexpr char kPortalBus[] = "org.freedesktop.portal.Desktop";
constexpr char kPortalPath[] = "/org/freedesktop/portal/desktop";
constexpr char kRemoteDesktopIface[] = "org.freedesktop.portal.RemoteDesktop";
constexpr char kRequestIface[] = "org.freedesktop.portal.Request";
constexpr char kRegistryIface[] = "org.freedesktop.host.portal.Registry";
constexpr char kSessionIface[] = "org.freedesktop.portal.Session";
constexpr char kAppId[] = "com.blackhydra.black_hydra";
constexpr guint kRequestTimeoutMs = 90000;
constexpr guint kRequestCancelPollMs = 50;
constexpr guint kPortalMethodTimeoutMs = 10000;
constexpr guint kPortalDeviceKeyboard = 1u;
constexpr guint kPortalDevicePointer = 2u;
constexpr guint kPortalDeviceTouchscreen = 4u;

std::string RandomHandleToken() {
  static std::atomic<uint64_t> counter{0};
  const auto now = static_cast<uint64_t>(g_get_monotonic_time());
  const auto n = counter.fetch_add(1, std::memory_order_relaxed);
  char value[48];
  g_snprintf(value, sizeof(value), "bh_%llx_%llx",
             static_cast<unsigned long long>(now),
             static_cast<unsigned long long>(n));
  return value;
}

bool ValidRestoreToken(const std::string& token) {
  if (token.empty() || token.size() > 8192) return false;
  for (const unsigned char c : token) {
    if (c < 0x21 || c == 0x7f) return false;
  }
  return true;
}

GVariant* EmptyVardict() {
  GVariantBuilder b;
  g_variant_builder_init(&b, G_VARIANT_TYPE_VARDICT);
  return g_variant_builder_end(&b);
}

struct RequestWait {
  GMainLoop* loop = nullptr;
  std::string expected_path;
  std::string received_path;
  guint response = 2;
  GVariant* results = nullptr;
  std::atomic<bool>* stopping = nullptr;
  bool response_received = false;
  bool timed_out = false;
  bool cancelled = false;
};

void OnPortalResponse(GDBusConnection*, const gchar*, const gchar* object_path,
                      const gchar*, const gchar*, GVariant* parameters,
                      gpointer user_data) {
  auto* wait = static_cast<RequestWait*>(user_data);
  if (!object_path) return;
  if (!wait->expected_path.empty() && wait->expected_path != object_path) return;
  if (wait->response_received) return;
  wait->received_path = object_path;
  g_variant_get(parameters, "(u@a{sv})", &wait->response, &wait->results);
  wait->response_received = true;
  if (wait->loop && g_main_loop_is_running(wait->loop)) {
    g_main_loop_quit(wait->loop);
  }
}

gboolean OnRequestTimeout(gpointer data) {
  auto* wait = static_cast<RequestWait*>(data);
  wait->timed_out = true;
  if (wait->loop && g_main_loop_is_running(wait->loop)) {
    g_main_loop_quit(wait->loop);
  }
  return G_SOURCE_REMOVE;
}

gboolean OnRequestCancelPoll(gpointer data) {
  auto* wait = static_cast<RequestWait*>(data);
  if (!wait->stopping || !wait->stopping->load(std::memory_order_acquire)) {
    return G_SOURCE_CONTINUE;
  }
  wait->cancelled = true;
  if (wait->loop && g_main_loop_is_running(wait->loop)) {
    g_main_loop_quit(wait->loop);
  }
  return G_SOURCE_REMOVE;
}

GVariant* CallPortalRequest(GDBusConnection* connection,
                            GMainContext* context,
                            std::atomic<bool>* stopping,
                            const char* method,
                            GVariant* parameters,
                            GError** error) {
  RequestWait wait;
  wait.loop = g_main_loop_new(context, FALSE);
  wait.stopping = stopping;
  // Subscribe broadly before invoking the portal. The portal returns the
  // request object path synchronously; queued signal delivery starts only
  // when this private context is iterated below.
  const guint subscription = g_dbus_connection_signal_subscribe(
      connection, kPortalBus, kRequestIface, "Response", nullptr, nullptr,
      G_DBUS_SIGNAL_FLAGS_NONE, OnPortalResponse, &wait, nullptr);

  GVariant* reply = g_dbus_connection_call_sync(
      connection, kPortalBus, kPortalPath, kRemoteDesktopIface, method,
      parameters, G_VARIANT_TYPE("(o)"), G_DBUS_CALL_FLAGS_NONE,
      kPortalMethodTimeoutMs, nullptr, error);
  if (!reply) {
    g_dbus_connection_signal_unsubscribe(connection, subscription);
    g_main_loop_unref(wait.loop);
    return nullptr;
  }

  const gchar* request_path = nullptr;
  g_variant_get(reply, "(&o)", &request_path);
  wait.expected_path = request_path ? request_path : "";
  g_variant_unref(reply);
  // A fast portal/backend can emit Response while the synchronous method
  // reply is still being dispatched. Preserve that early signal, but reject
  // it if it belongs to a different request path.
  if (wait.response_received && wait.received_path != wait.expected_path) {
    if (wait.results) g_variant_unref(wait.results);
    wait.results = nullptr;
    wait.response = 2;
    wait.response_received = false;
  }
  if (stopping && stopping->load(std::memory_order_acquire)) {
    wait.cancelled = true;
  }

  GSource* timeout = g_timeout_source_new(kRequestTimeoutMs);
  g_source_set_callback(timeout, OnRequestTimeout, &wait, nullptr);
  g_source_attach(timeout, context);
  GSource* cancel_poll = g_timeout_source_new(kRequestCancelPollMs);
  g_source_set_callback(cancel_poll, OnRequestCancelPoll, &wait, nullptr);
  g_source_attach(cancel_poll, context);
  if (!wait.response_received) {
    g_main_loop_run(wait.loop);
  }
  g_source_destroy(timeout);
  g_source_unref(timeout);
  g_source_destroy(cancel_poll);
  g_source_unref(cancel_poll);
  g_dbus_connection_signal_unsubscribe(connection, subscription);
  g_main_loop_unref(wait.loop);

  if (wait.timed_out || wait.cancelled || wait.response != 0 || !wait.results) {
    if (wait.results) g_variant_unref(wait.results);
    const GIOErrorEnum code = wait.cancelled ? G_IO_ERROR_CANCELLED :
        (wait.timed_out ? G_IO_ERROR_TIMED_OUT : G_IO_ERROR_FAILED);
    g_set_error(error, G_IO_ERROR, code,
                "RemoteDesktop.%s request %s (response %u)", method,
                wait.cancelled ? "was cancelled" :
                    (wait.timed_out ? "timed out" : "was denied"), wait.response);
    return nullptr;
  }
  return wait.results;
}

void AddStringOption(GVariantBuilder* builder, const char* key,
                     const std::string& value) {
  g_variant_builder_add(builder, "{sv}", key, g_variant_new_string(value.c_str()));
}
void AddUintOption(GVariantBuilder* builder, const char* key, guint value) {
  g_variant_builder_add(builder, "{sv}", key, g_variant_new_uint32(value));
}

}  // namespace

struct KdeRemoteDesktopEis::Impl {
  struct Input {
    std::string type;
    int x = 0;
    int y = 0;
    int code = 0;
    bool down = false;
    int touch_id = 0;
    std::string text;
  };

  mutable std::mutex mutex;
  // Serializes std::thread ownership across StartAsync()/Stop().
  std::mutex lifecycle_mutex;
  std::thread worker;
  GMainContext* context = nullptr;
  GMainLoop* loop = nullptr;
  GDBusConnection* bus = nullptr;
  struct ei* ei_context = nullptr;
  GSource* ei_source = nullptr;
  std::string session_handle;
  bool starting = false;
  bool is_active = false;
  std::atomic<bool> stopping{false};
  std::atomic<bool> connected{false};
  uint32_t sequence = 0;
  std::vector<struct ei_seat*> seats;
  std::vector<struct ei_device*> devices;
  std::set<struct ei_device*> ready_devices;
  std::atomic<uint32_t> ready_caps{0};
  std::map<int, struct ei_touch*> touches;
  std::map<struct ei_device*, std::set<uint32_t>> pressed_keys;
  std::map<struct ei_device*, std::set<uint32_t>> pressed_buttons;
  std::set<struct ei_device*> emulating_devices;
  guint owner_changed_subscription = 0;

  static gboolean OnStopPoll(gpointer user_data) {
    auto* self = static_cast<Impl*>(user_data);
    if (!self->IsStopping()) return G_SOURCE_CONTINUE;
    if (self->loop && g_main_loop_is_running(self->loop)) {
      g_main_loop_quit(self->loop);
    }
    return G_SOURCE_REMOVE;
  }

  static gboolean OnEiFd(gint fd, GIOCondition condition, gpointer user_data) {
    auto* self = static_cast<Impl*>(user_data);
    if (!self->ei_context) return G_SOURCE_REMOVE;
    if ((condition & (G_IO_ERR | G_IO_HUP | G_IO_NVAL)) != 0) {
      self->connected.store(false, std::memory_order_release);
      {
        std::lock_guard<std::mutex> lock(self->mutex);
        self->is_active = false;
      }
      if (self->loop && g_main_loop_is_running(self->loop)) {
        g_main_loop_quit(self->loop);
      }
      return G_SOURCE_REMOVE;
    }
    ei_dispatch(self->ei_context);
    self->DrainEiEvents();
    return G_SOURCE_CONTINUE;
  }

  void DrainEiEvents() {
    struct ei_event* event = nullptr;
    while ((event = ei_get_event(ei_context)) != nullptr) {
      HandleEiEvent(event);
      ei_event_unref(event);
    }
  }

  void UpdateReadyCapabilities() {
    uint32_t mask = 0;
    for (auto* device : ready_devices) {
      if (ei_device_has_capability(device, EI_DEVICE_CAP_POINTER) ||
          ei_device_has_capability(device, EI_DEVICE_CAP_POINTER_ABSOLUTE)) mask |= 1u;
      if (ei_device_has_capability(device, EI_DEVICE_CAP_POINTER)) mask |= 128u;
      if (ei_device_has_capability(device, EI_DEVICE_CAP_KEYBOARD)) mask |= 2u;
      if (ei_device_has_capability(device, EI_DEVICE_CAP_TOUCH)) mask |= 4u;
      if (ei_device_has_capability(device, EI_DEVICE_CAP_TEXT)) mask |= 8u;
      if (ei_device_has_capability(device, EI_DEVICE_CAP_SCROLL)) mask |= 16u;
      if (ei_device_has_capability(device, EI_DEVICE_CAP_BUTTON)) mask |= 32u;
      if (ei_device_has_capability(device, EI_DEVICE_CAP_POINTER_ABSOLUTE)) mask |= 64u;
    }
    ready_caps.store(mask, std::memory_order_release);
  }

  void HandleEiEvent(struct ei_event* event) {
    const auto type = ei_event_get_type(event);
    switch (type) {
      case EI_EVENT_CONNECT:
        connected.store(true, std::memory_order_release);
        break;
      case EI_EVENT_DISCONNECT:
        connected.store(false, std::memory_order_release);
        {
          std::lock_guard<std::mutex> lock(mutex);
          is_active = false;
        }
        if (loop && g_main_loop_is_running(loop)) g_main_loop_quit(loop);
        break;
      case EI_EVENT_SEAT_ADDED: {
        auto* seat = ei_event_get_seat(event);
        if (!seat) break;
        seats.push_back(ei_seat_ref(seat));
        std::vector<ei_device_capability> requested;
        for (auto cap : {EI_DEVICE_CAP_POINTER, EI_DEVICE_CAP_POINTER_ABSOLUTE,
                         EI_DEVICE_CAP_KEYBOARD, EI_DEVICE_CAP_TOUCH,
                         EI_DEVICE_CAP_SCROLL, EI_DEVICE_CAP_BUTTON,
                         EI_DEVICE_CAP_TEXT}) {
          if (ei_seat_has_capability(seat, cap)) requested.push_back(cap);
        }
        // The API is sentinel varargs, so bind one supported capability per
        // call. This avoids requesting capabilities the EIS seat did not
        // advertise, which would be a protocol error.
        for (const auto cap : requested) {
          ei_seat_bind_capabilities(seat, cap, nullptr);
        }
        break;
      }
      case EI_EVENT_SEAT_REMOVED: {
        auto* seat = ei_event_get_seat(event);
        seats.erase(std::remove_if(seats.begin(), seats.end(),
          [seat](struct ei_seat* item) {
            if (item == seat) { ei_seat_unref(item); return true; }
            return false;
          }), seats.end());
        break;
      }
      case EI_EVENT_DEVICE_ADDED: {
        auto* device = ei_event_get_device(event);
        if (!device) break;
        if (std::find(devices.begin(), devices.end(), device) == devices.end()) {
          devices.push_back(ei_device_ref(device));
        }
        break;
      }
      case EI_EVENT_DEVICE_PAUSED: {
        auto* device = ei_event_get_device(event);
        ReleaseDeviceState(device);
        if (emulating_devices.erase(device) != 0) {
          ei_device_stop_emulating(device);
        }
        ready_devices.erase(device);
        UpdateReadyCapabilities();
        break;
      }
      case EI_EVENT_DEVICE_RESUMED: {
        auto* device = ei_event_get_device(event);
        if (device) {
          ready_devices.insert(device);
          if (emulating_devices.insert(device).second) {
            ei_device_start_emulating(device, ++sequence);
          }
        }
        UpdateReadyCapabilities();
        break;
      }
      case EI_EVENT_DEVICE_REMOVED: {
        auto* device = ei_event_get_device(event);
        ReleaseDeviceState(device);
        if (emulating_devices.erase(device) != 0) {
          ei_device_stop_emulating(device);
        }
        ready_devices.erase(device);
        UpdateReadyCapabilities();
        devices.erase(std::remove_if(devices.begin(), devices.end(),
          [device](struct ei_device* item) {
            if (item == device) { ei_device_unref(item); return true; }
            return false;
          }), devices.end());
        break;
      }
      default:
        break;
    }
  }

  void ReleaseDeviceState(struct ei_device* device) {
    if (!device) return;
    bool sent = false;
    auto keys = pressed_keys.find(device);
    if (keys != pressed_keys.end()) {
      for (const auto keycode : keys->second) {
        ei_device_keyboard_key(device, keycode, false);
        sent = true;
      }
      pressed_keys.erase(keys);
    }
    auto buttons = pressed_buttons.find(device);
    if (buttons != pressed_buttons.end()) {
      for (const auto button : buttons->second) {
        ei_device_button_button(device, button, false);
        sent = true;
      }
      pressed_buttons.erase(buttons);
    }
    for (auto it = touches.begin(); it != touches.end();) {
      if (ei_touch_get_device(it->second) == device) {
        ei_touch_cancel(it->second);
        ei_touch_unref(it->second);
        it = touches.erase(it);
        sent = true;
      } else {
        ++it;
      }
    }
    if (sent && ei_context) ei_device_frame(device, ei_now(ei_context));
  }

  struct ei_device* FindDevice(ei_device_capability capability) {
    for (auto* device : ready_devices) {
      if (ei_device_has_capability(device, capability)) return device;
    }
    return nullptr;
  }

  struct RegionTarget {
    struct ei_device* device = nullptr;
    struct ei_region* region = nullptr;
    bool ambiguous = false;
  };

  // The KWin-native capture path currently exposes one stream but does not
  // provide the XDG ScreenCast mapping_id that would pair it with an EIS
  // region. Until the unified portal path is used, accept normalized absolute
  // input only when EIS exposes exactly one matching region. Refusing an
  // ambiguous multi-output layout is safer than moving the cursor to the
  // wrong monitor.
  RegionTarget FindSingleRegionTarget(ei_device_capability capability) {
    RegionTarget target;
    size_t matches = 0;
    for (auto* device : ready_devices) {
      if (!ei_device_has_capability(device, capability)) continue;
      for (size_t index = 0;; ++index) {
        auto* region = ei_device_get_region(device, index);
        if (!region) break;
        ++matches;
        if (matches == 1) {
          target.device = device;
          target.region = region;
        } else {
          target.ambiguous = true;
          return target;
        }
      }
    }
    if (matches != 1) {
      target.device = nullptr;
      target.region = nullptr;
    }
    return target;
  }

  void ApplyInput(Input input) {
    if (!connected.load(std::memory_order_acquire) || !ei_context) return;
    struct ei_device* device = nullptr;
    if (input.type == "key") {
      device = FindDevice(EI_DEVICE_CAP_KEYBOARD);
      if (!device || input.code <= 0) return;
      const uint32_t keycode = static_cast<uint32_t>(input.code);
      ei_device_keyboard_key(device, keycode, input.down);
      if (input.down) {
        pressed_keys[device].insert(keycode);
      } else {
        auto held = pressed_keys.find(device);
        if (held != pressed_keys.end()) {
          held->second.erase(keycode);
          if (held->second.empty()) pressed_keys.erase(held);
        }
      }
      ei_device_frame(device, ei_now(ei_context));
      return;
    }
    if (input.type == "text") {
      device = FindDevice(EI_DEVICE_CAP_TEXT);
      if (!device || input.text.empty()) return;
      ei_device_text_utf8(device, input.text.c_str());
      ei_device_frame(device, ei_now(ei_context));
      return;
    }
    if (input.type == "move") {
      device = FindDevice(EI_DEVICE_CAP_POINTER);
      if (!device) return;
      ei_device_pointer_motion(device, input.x, input.y);
      ei_device_frame(device, ei_now(ei_context));
      return;
    }
    if (input.type == "absolute") {
      if (input.x < 0 || input.x > 1000000 ||
          input.y < 0 || input.y > 1000000) return;
      const RegionTarget target =
          FindSingleRegionTarget(EI_DEVICE_CAP_POINTER_ABSOLUTE);
      if (target.ambiguous || !target.device || !target.region) return;
      const uint32_t width = ei_region_get_width(target.region);
      const uint32_t height = ei_region_get_height(target.region);
      if (width == 0 || height == 0) return;
      const double nx = std::min(input.x, 999999) / 1000000.0;
      const double ny = std::min(input.y, 999999) / 1000000.0;
      // Absolute pointer events are expressed in the EIS desktop-wide logical
      // coordinate space (including the region offset). The compositor handles
      // logical-to-physical scaling for this region.
      const double x = ei_region_get_x(target.region) + nx * (width - 1u);
      const double y = ei_region_get_y(target.region) + ny * (height - 1u);
      if (!ei_region_contains(target.region, x, y)) return;
      ei_device_pointer_motion_absolute(target.device, x, y);
      ei_device_frame(target.device, ei_now(ei_context));
      return;
    }
    if (input.type == "absolute-pixel") {
      // Compatibility path for older clients that send desktop-wide pixel
      // coordinates. New BLACK HYDRA clients use normalized "absolute".
      double x = input.x;
      double y = input.y;
      struct ei_region* region = nullptr;
      for (auto* candidate : ready_devices) {
        if (!ei_device_has_capability(candidate, EI_DEVICE_CAP_POINTER_ABSOLUTE)) continue;
        auto* candidate_region = ei_device_get_region_at(candidate, x, y);
        if (candidate_region) { device = candidate; region = candidate_region; break; }
      }
      if (!device || !region || !ei_region_contains(region, x, y)) return;
      // Coordinates stay desktop-wide. ei_device_pointer_motion_absolute()
      // requires a point inside the advertised region; convert_point() would
      // subtract the region offset and move to the wrong location.
      ei_device_pointer_motion_absolute(device, x, y);
      ei_device_frame(device, ei_now(ei_context));
      return;
    }
    if (input.type == "button") {
      device = FindDevice(EI_DEVICE_CAP_BUTTON);
      if (!device) return;
      uint32_t code = BTN_LEFT;
      if (input.code == 1) code = BTN_RIGHT;
      if (input.code == 2) code = BTN_MIDDLE;
      ei_device_button_button(device, code, input.down);
      if (input.down) {
        pressed_buttons[device].insert(code);
      } else {
        auto held = pressed_buttons.find(device);
        if (held != pressed_buttons.end()) {
          held->second.erase(code);
          if (held->second.empty()) pressed_buttons.erase(held);
        }
      }
      ei_device_frame(device, ei_now(ei_context));
      return;
    }
    if (input.type == "scroll") {
      device = FindDevice(EI_DEVICE_CAP_SCROLL);
      if (!device) return;
      ei_device_scroll_delta(device, 0.0, static_cast<double>(input.y));
      ei_device_scroll_stop(device, false, true);
      ei_device_frame(device, ei_now(ei_context));
      return;
    }
    if (input.type == "touch-down" || input.type == "touch-move" ||
        input.type == "touch-up") {
      auto it = touches.find(input.touch_id);
      if (input.type == "touch-down") {
        const RegionTarget target = FindSingleRegionTarget(EI_DEVICE_CAP_TOUCH);
        if (target.ambiguous || !target.device || !target.region) return;
        device = target.device;
        if (it != touches.end()) {
          ei_touch_cancel(it->second);
          ei_touch_unref(it->second);
          touches.erase(it);
        }
        // EIS touchscreen events use desktop-wide logical coordinates. Unlike
        // absolute-pointer events, they must NOT be passed through
        // ei_region_convert_point(), which subtracts the region origin.
        auto* region = target.region;
        const uint32_t width = ei_region_get_width(region);
        const uint32_t height = ei_region_get_height(region);
        if (width == 0 || height == 0) return;
        auto* touch = ei_device_touch_new(device);
        if (!touch) return;
        const double nx = std::min(input.x, 999999) / 1000000.0;
        const double ny = std::min(input.y, 999999) / 1000000.0;
        const double x = ei_region_get_x(region) + nx * (width - 1u);
        const double y = ei_region_get_y(region) + ny * (height - 1u);
        if (!ei_region_contains(region, x, y)) {
          ei_touch_unref(touch);
          return;
        }
        ei_touch_down(touch, x, y);
        touches[input.touch_id] = touch;
      } else if (it != touches.end()) {
        // Resolve the original touch's device. The device selected for a new
        // touch may differ after a hotplug or seat reconfiguration.
        device = ei_touch_get_device(it->second);
        if (!device) return;
        if (input.type == "touch-up") {
          ei_touch_up(it->second);
          ei_touch_unref(it->second);
          touches.erase(it);
        } else {
          const RegionTarget target = FindSingleRegionTarget(EI_DEVICE_CAP_TOUCH);
          if (target.ambiguous || target.device != device || !target.region) return;
          auto* region = target.region;
          const uint32_t width = ei_region_get_width(region);
          const uint32_t height = ei_region_get_height(region);
          if (width == 0 || height == 0) return;
          const double nx = std::min(input.x, 999999) / 1000000.0;
          const double ny = std::min(input.y, 999999) / 1000000.0;
          const double x = ei_region_get_x(region) + nx * (width - 1u);
          const double y = ei_region_get_y(region) + ny * (height - 1u);
          if (!ei_region_contains(region, x, y)) return;
          ei_touch_motion(it->second, x, y);
        }
      } else {
        return;
      }
      ei_device_frame(device, ei_now(ei_context));
    }
  }

  static gboolean OnInputInvoke(gpointer data) {
    auto* input = static_cast<std::pair<Impl*, Input>*>(data);
    input->first->ApplyInput(std::move(input->second));
    return G_SOURCE_REMOVE;
  }

  static void OnInputDestroy(gpointer data) {
    delete static_cast<std::pair<Impl*, Input>*>(data);
  }

  static void OnPortalOwnerChanged(GDBusConnection*, const gchar*,
      const gchar*, const gchar*, const gchar*, GVariant* parameters,
      gpointer user_data) {
    auto* self = static_cast<Impl*>(user_data);
    const gchar *name = nullptr, *old_owner = nullptr, *new_owner = nullptr;
    g_variant_get(parameters, "(&s&s&s)", &name, &old_owner, &new_owner);
    if (g_strcmp0(name, kPortalBus) == 0 && old_owner && *old_owner &&
        (!new_owner || !*new_owner)) {
      self->registry_registered = false;
      self->stopping.store(true, std::memory_order_release);
      self->connected.store(false, std::memory_order_release);
      {
        std::lock_guard<std::mutex> lock(self->mutex);
        self->is_active = false;
      }
      if (self->loop && g_main_loop_is_running(self->loop)) {
        g_main_loop_quit(self->loop);
      }
    }
  }

  bool registry_registered = false;

  bool IsStopping() const {
    return stopping.load(std::memory_order_acquire);
  }

  bool RegisterApplication(GError** error) {
    if (registry_registered) return true;
    GVariant* reply = g_dbus_connection_call_sync(
        bus, kPortalBus, kPortalPath, kRegistryIface, "Register",
        g_variant_new("(s@a{sv})", kAppId, EmptyVardict()),
        G_VARIANT_TYPE("()"), G_DBUS_CALL_FLAGS_NONE, 5000, nullptr, error);
    if (!reply) {
      // Registry is optional on older portals. Do not retry with an empty app
      // id; KDE's app-specific preauthorization must not become a wildcard.
      if (error && *error) {
        const bool optional = g_error_matches(*error, G_DBUS_ERROR,
                            G_DBUS_ERROR_UNKNOWN_METHOD) ||
                              g_error_matches(*error, G_DBUS_ERROR,
                            G_DBUS_ERROR_UNKNOWN_INTERFACE);
        if (optional) { g_clear_error(error); return true; }
      }
      return false;
    }
    g_variant_unref(reply);
    registry_registered = true;
    return true;
  }

  bool CheckRemoteDesktopVersion(GError** error) {
    GVariant* reply = g_dbus_connection_call_sync(
        bus, kPortalBus, kPortalPath, "org.freedesktop.DBus.Properties", "Get",
        g_variant_new("(ss)", kRemoteDesktopIface, "version"),
        G_VARIANT_TYPE("(v)"), G_DBUS_CALL_FLAGS_NONE, 5000, nullptr, error);
    if (!reply) return false;
    GVariant* boxed = nullptr;
    g_variant_get(reply, "(v)", &boxed);
    guint version = 0;
    if (boxed && g_variant_is_of_type(boxed, G_VARIANT_TYPE_UINT32)) {
      version = g_variant_get_uint32(boxed);
    }
    if (boxed) g_variant_unref(boxed);
    g_variant_unref(reply);
    if (version < 2) {
      g_set_error(error, G_IO_ERROR, G_IO_ERROR_NOT_SUPPORTED,
                  "RemoteDesktop portal v2 is required (found v%u)", version);
      return false;
    }
    return true;
  }

  bool WaitRequest(const char* method, GVariant* parameters,
                   GVariant** results, GError** error) {
    GVariant* response = CallPortalRequest(bus, context, &stopping,
                                            method, parameters, error);
    if (!response) return false;
    *results = response;
    return true;
  }

  bool CreatePortalSession(const std::string& restore,
                           guint* granted_devices,
                           std::string* new_restore,
                           GError** error) {
    if (IsStopping()) {
      g_set_error(error, G_IO_ERROR, G_IO_ERROR_CANCELLED,
                  "RemoteDesktop startup was cancelled");
      return false;
    }
    if (!RegisterApplication(error) || !CheckRemoteDesktopVersion(error)) return false;
    if (IsStopping()) {
      g_set_error(error, G_IO_ERROR, G_IO_ERROR_CANCELLED,
                  "RemoteDesktop startup was cancelled");
      return false;
    }

    GVariantBuilder create_options;
    g_variant_builder_init(&create_options, G_VARIANT_TYPE_VARDICT);
    AddStringOption(&create_options, "handle_token", RandomHandleToken());
    AddStringOption(&create_options, "session_handle_token", RandomHandleToken());
    GVariant* create_results = nullptr;
    if (!WaitRequest("CreateSession",
        g_variant_new("(@a{sv})", g_variant_builder_end(&create_options)),
        &create_results, error)) return false;
    // xdg-desktop-portal historically returned session_handle as a string
    // ("s") even though it contains a D-Bus object path. Newer implementations
    // may expose the proper object-path type ("o"). Accept both wire formats,
    // but never trust a malformed path from the portal.
    const gchar* session = nullptr;
    bool got_session =
        g_variant_lookup(create_results, "session_handle", "&o", &session);
    if (!got_session) {
      got_session =
          g_variant_lookup(create_results, "session_handle", "&s", &session);
    }
    const bool valid_session =
        got_session && session && g_variant_is_object_path(session);
    if (valid_session) session_handle = session;
    g_variant_unref(create_results);
    if (IsStopping()) {
      g_set_error(error, G_IO_ERROR, G_IO_ERROR_CANCELLED,
                  "RemoteDesktop startup was cancelled");
      return false;
    }
    if (session_handle.empty()) {
      g_set_error(error, G_IO_ERROR, G_IO_ERROR_INVALID_DATA,
                  "CreateSession response has no valid session_handle (expected object path o or legacy string s)");
      return false;
    }

    GVariantBuilder select_options;
    g_variant_builder_init(&select_options, G_VARIANT_TYPE_VARDICT);
    AddStringOption(&select_options, "handle_token", RandomHandleToken());
    AddUintOption(&select_options, "types", kPortalDeviceKeyboard |
        kPortalDevicePointer | kPortalDeviceTouchscreen);
    AddUintOption(&select_options, "persist_mode", 2u);
    if (ValidRestoreToken(restore)) AddStringOption(&select_options, "restore_token", restore);
    GVariant* select_results = nullptr;
    if (!WaitRequest("SelectDevices",
        g_variant_new("(o@a{sv})", session_handle.c_str(),
                      g_variant_builder_end(&select_options)),
        &select_results, error)) return false;
    g_variant_unref(select_results);
    if (IsStopping()) {
      g_set_error(error, G_IO_ERROR, G_IO_ERROR_CANCELLED,
                  "RemoteDesktop startup was cancelled");
      return false;
    }

    GVariantBuilder start_options;
    g_variant_builder_init(&start_options, G_VARIANT_TYPE_VARDICT);
    AddStringOption(&start_options, "handle_token", RandomHandleToken());
    GVariant* start_results = nullptr;
    if (!WaitRequest("Start",
        g_variant_new("(os@a{sv})", session_handle.c_str(), "",
                      g_variant_builder_end(&start_options)),
        &start_results, error)) return false;
    guint devices_granted = 0;
    g_variant_lookup(start_results, "devices", "u", &devices_granted);
    const gchar* rotated = nullptr;
    if (g_variant_lookup(start_results, "restore_token", "&s", &rotated) &&
        rotated && ValidRestoreToken(rotated)) {
      *new_restore = rotated;
    }
    g_variant_unref(start_results);
    if ((devices_granted & (kPortalDeviceKeyboard | kPortalDevicePointer)) !=
        (kPortalDeviceKeyboard | kPortalDevicePointer)) {
      g_set_error(error, G_IO_ERROR, G_IO_ERROR_PERMISSION_DENIED,
                  "Portal did not grant both keyboard and pointer devices");
      return false;
    }
    *granted_devices = devices_granted;
    return true;
  }

  bool ConnectEis(GError** error) {
    GVariantBuilder options;
    g_variant_builder_init(&options, G_VARIANT_TYPE_VARDICT);
    GUnixFDList* fd_list = nullptr;
    GVariant* reply = g_dbus_connection_call_with_unix_fd_list_sync(
        bus, kPortalBus, kPortalPath, kRemoteDesktopIface, "ConnectToEIS",
        g_variant_new("(o@a{sv})", session_handle.c_str(),
                      g_variant_builder_end(&options)),
        G_VARIANT_TYPE("(h)"), G_DBUS_CALL_FLAGS_NONE, 10000,
        nullptr, &fd_list, nullptr, error);
    if (!reply) return false;
    gint32 handle = -1;
    g_variant_get(reply, "(h)", &handle);
    g_variant_unref(reply);
    if (!fd_list || handle < 0) {
      if (fd_list) g_object_unref(fd_list);
      g_set_error(error, G_IO_ERROR, G_IO_ERROR_INVALID_DATA,
                  "ConnectToEIS returned no Unix FD");
      return false;
    }
    const int fd = g_unix_fd_list_get(fd_list, handle, error);
    g_object_unref(fd_list);
    if (fd < 0) return false;
    ei_context = ei_new_sender(this);
    if (!ei_context) {
      close(fd);
      g_set_error(error, G_IO_ERROR, G_IO_ERROR_NO_SPACE,
                  "ei_new_sender failed");
      return false;
    }
    ei_configure_name(ei_context, "BLACK HYDRA Remote Desktop");
    const int rc = ei_setup_backend_fd(ei_context, fd);
    if (rc < 0) {
      // ei_setup_backend_fd takes ownership only on success. On failure the
      // descriptor remains ours and must be closed here.
      close(fd);
      g_set_error(error, G_IO_ERROR, G_IO_ERROR_FAILED,
                  "ei_setup_backend_fd failed: %d", rc);
      ei_unref(ei_context);
      ei_context = nullptr;
      return false;
    }
    ei_source = g_unix_fd_source_new(ei_get_fd(ei_context),
                                    static_cast<GIOCondition>(G_IO_IN | G_IO_ERR | G_IO_HUP));
    g_source_set_callback(ei_source, G_SOURCE_FUNC(OnEiFd), this, nullptr);
    g_source_attach(ei_source, context);

    // Complete the EIS handshake before reporting success to Dart. This
    // prevents input packets being accepted and then discarded before the
    // sender context has emitted EI_EVENT_CONNECT.
    const auto deadline = std::chrono::steady_clock::now() +
                          std::chrono::seconds(5);
    while (!connected && std::chrono::steady_clock::now() < deadline && !IsStopping()) {
      pollfd pfd{ei_get_fd(ei_context), POLLIN | POLLERR | POLLHUP, 0};
      const int polled = poll(&pfd, 1, 100);
      if (polled > 0) {
        if (pfd.revents & (POLLERR | POLLHUP)) break;
        ei_dispatch(ei_context);
        DrainEiEvents();
      }
    }
    if (!connected.load(std::memory_order_acquire)) {
      g_set_error(error, G_IO_ERROR, G_IO_ERROR_TIMED_OUT,
                  "EIS did not complete its sender handshake in 5 seconds");
      return false;
    }
    return true;
  }

  void ClosePortalSession() {
    if (!session_handle.empty() && bus) {
      GError* error = nullptr;
      GVariant* reply = g_dbus_connection_call_sync(
          bus, kPortalBus, session_handle.c_str(), kSessionIface, "Close",
          g_variant_new("()"), G_VARIANT_TYPE("()"), G_DBUS_CALL_FLAGS_NONE,
          3000, nullptr, &error);
      if (reply) g_variant_unref(reply);
      if (error) g_error_free(error);
    }
    session_handle.clear();
  }

  void Cleanup() {
    if (ei_source) { g_source_destroy(ei_source); g_source_unref(ei_source); ei_source = nullptr; }
    // A portal session may close while a key/button/touch is held. Explicitly
    // release all depressed controls before stop_emulating; libei leaves
    // non-neutral device state untouched when emulation stops.
    for (auto* device : devices) ReleaseDeviceState(device);
    for (auto* device : devices) {
      if (emulating_devices.erase(device) != 0) {
        ei_device_stop_emulating(device);
      }
      ei_device_unref(device);
    }
    devices.clear();
    emulating_devices.clear();
    ready_devices.clear();
    ready_caps.store(0, std::memory_order_release);
    for (auto* seat : seats) ei_seat_unref(seat);
    seats.clear();
    if (ei_context) { ei_disconnect(ei_context); ei_unref(ei_context); ei_context = nullptr; }
    ClosePortalSession();
    if (bus) {
      if (owner_changed_subscription) {
        g_dbus_connection_signal_unsubscribe(bus, owner_changed_subscription);
        owner_changed_subscription = 0;
      }
      g_dbus_connection_close_sync(bus, nullptr, nullptr);
      g_object_unref(bus);
      bus = nullptr;
    }
    registry_registered = false;
    GMainLoop* loop_to_unref = nullptr;
    GMainContext* context_to_unref = nullptr;
    {
      std::lock_guard<std::mutex> lock(mutex);
      loop_to_unref = loop;
      loop = nullptr;
      context_to_unref = context;
      context = nullptr;
      is_active = false;
      starting = false;
    }
    if (loop_to_unref) g_main_loop_unref(loop_to_unref);
    if (context_to_unref) {
      g_main_context_pop_thread_default(context_to_unref);
      g_main_context_unref(context_to_unref);
    }
    connected.store(false, std::memory_order_release);
    stopping.store(false, std::memory_order_release);
  }

  void RunStart(std::string restore, StartCallback callback) {
    KdeEisStartResult result;
    GMainContext* worker_context = g_main_context_new();
    {
      std::lock_guard<std::mutex> lock(mutex);
      context = worker_context;
    }
    g_main_context_push_thread_default(worker_context);
    GError* error = nullptr;
    if (IsStopping()) {
      result.error = "RemoteDesktop startup was cancelled";
      Cleanup();
      callback(std::move(result));
      return;
    }
    // Use a dedicated D-Bus connection. g_bus_get_sync() returns a process-
    // shared connection that may already have issued portal calls through
    // another subsystem. Registry.Register must be the first portal call on
    // the registered peer, so sharing that connection is not safe here.
    gchar* bus_address = g_dbus_address_get_for_bus_sync(
        G_BUS_TYPE_SESSION, nullptr, &error);
    if (bus_address) {
      bus = g_dbus_connection_new_for_address_sync(
          bus_address,
          static_cast<GDBusConnectionFlags>(
              G_DBUS_CONNECTION_FLAGS_AUTHENTICATION_CLIENT |
              G_DBUS_CONNECTION_FLAGS_MESSAGE_BUS_CONNECTION),
          nullptr, nullptr, &error);
      g_free(bus_address);
    }
    if (!bus) {
      result.error = error ? error->message : "Cannot connect to session bus";
      if (error) g_error_free(error);
      Cleanup();
      callback(std::move(result));
      return;
    }
    g_dbus_connection_set_exit_on_close(bus, FALSE);
    if (IsStopping()) {
      result.error = "RemoteDesktop startup was cancelled";
      Cleanup();
      callback(std::move(result));
      return;
    }
    owner_changed_subscription = g_dbus_connection_signal_subscribe(
      bus, "org.freedesktop.DBus", "org.freedesktop.DBus", "NameOwnerChanged",
      "/org/freedesktop/DBus", kPortalBus, G_DBUS_SIGNAL_FLAGS_NONE,
      OnPortalOwnerChanged, this, nullptr);

    guint granted = 0;
    std::string rotated;
    if (!CreatePortalSession(restore, &granted, &rotated, &error)) {
      // CreatePortalSession can fail after RemoteDesktop.Start() has
      // succeeded (for example, when a requested capability was denied).
      // The portal has already consumed the previous one-use token, so return
      // a valid rotated token even on this partial-start path.
      result.persistent = !rotated.empty();
      result.devices = granted;
      result.restore_token = std::move(rotated);
      result.error = error ? error->message : "RemoteDesktop session failed";
      if (error) g_error_free(error);
      Cleanup();
      callback(std::move(result));
      return;
    }
    // Start() has succeeded and may have consumed the old restore token.
    // Return the valid rotated token even if EIS setup later fails, so the
    // encrypted vault can be updated and the user is not forced through an
    // avoidable new permission prompt on the next attempt.
    result.persistent = !rotated.empty();
    result.devices = granted;
    result.restore_token = rotated;
    if (!ConnectEis(&error)) {
      result.error = error ? error->message : "ConnectToEIS failed";
      if (error) g_error_free(error);
      Cleanup();
      callback(std::move(result));
      return;
    }
    const auto device_deadline = std::chrono::steady_clock::now() +
                                 std::chrono::seconds(5);
    while ((ready_caps.load(std::memory_order_acquire) & 3u) != 3u &&
           std::chrono::steady_clock::now() < device_deadline && !IsStopping()) {
      pollfd pfd{ei_get_fd(ei_context), POLLIN | POLLERR | POLLHUP, 0};
      const int polled = poll(&pfd, 1, 100);
      if (polled > 0 && (pfd.revents & POLLIN)) {
        ei_dispatch(ei_context);
        DrainEiEvents();
      }
    }
    if (IsStopping() || (ready_caps.load(std::memory_order_acquire) & 3u) != 3u) {
      result.error = IsStopping()
          ? "RemoteDesktop startup was cancelled"
          : "EIS connected but did not expose both ready pointer and keyboard devices";
      Cleanup();
      callback(std::move(result));
      return;
    }
    GMainLoop* worker_loop = g_main_loop_new(worker_context, FALSE);
    {
      std::lock_guard<std::mutex> lock(mutex);
      loop = worker_loop;
      is_active = true;
      starting = false;
    }
    // Stop() can arrive after the loop is published but before run() begins.
    // A context invoke in that window would see a non-running loop and return;
    // this periodic source guarantees the pending stop is observed once run()
    // starts, eliminating a rare Stop()/Start completion hang.
    GSource* stop_poll = g_timeout_source_new(kRequestCancelPollMs);
    g_source_set_callback(stop_poll, OnStopPoll, this, nullptr);
    g_source_attach(stop_poll, worker_context);
    result.ok = true;
    result.persistent = !rotated.empty();
    result.devices = granted;
    result.restore_token = std::move(rotated);
    callback(std::move(result));
    g_main_loop_run(worker_loop);
    g_source_destroy(stop_poll);
    g_source_unref(stop_poll);
    Cleanup();
  }
};

KdeRemoteDesktopEis::KdeRemoteDesktopEis() : impl_(std::make_unique<Impl>()) {}
KdeRemoteDesktopEis::~KdeRemoteDesktopEis() { Stop(); }

bool KdeRemoteDesktopEis::StartAsync(std::string restore_token,
                                     StartCallback callback) {
  std::lock_guard<std::mutex> lifecycle_lock(impl_->lifecycle_mutex);
  if (!callback) return false;
  {
    std::lock_guard<std::mutex> lock(impl_->mutex);
    if (impl_->starting || impl_->is_active) return false;
  }
  // A completed std::thread remains joinable. Reap it before starting a new
  // independent portal session, enabling reconnect after failed/closed runs.
  if (impl_->worker.joinable()) impl_->worker.join();
  {
    std::lock_guard<std::mutex> lock(impl_->mutex);
    if (impl_->starting || impl_->is_active) return false;
    impl_->stopping.store(false, std::memory_order_release);
    impl_->starting = true;
  }
  try {
    impl_->worker = std::thread([this, token = std::move(restore_token),
                                  callback = std::move(callback)]() mutable {
      impl_->RunStart(std::move(token), std::move(callback));
    });
  } catch (const std::system_error&) {
    std::lock_guard<std::mutex> lock(impl_->mutex);
    impl_->starting = false;
    return false;
  }
  return true;
}

void KdeRemoteDesktopEis::Stop() {
  if (!impl_) return;
  std::lock_guard<std::mutex> lifecycle_lock(impl_->lifecycle_mutex);
  GMainContext* context = nullptr;
  GMainLoop* loop = nullptr;
  {
    std::lock_guard<std::mutex> lock(impl_->mutex);
    impl_->stopping.store(true, std::memory_order_release);
    context = impl_->context ? g_main_context_ref(impl_->context) : nullptr;
    loop = impl_->loop ? g_main_loop_ref(impl_->loop) : nullptr;
  }
  if (context && loop) {
    // The queued quit callback owns a loop reference until it runs or its
    // source is destroyed with the context. This avoids a stale loop pointer
    // if another shutdown path exits the worker loop first.
    g_main_context_invoke_full(
        context, G_PRIORITY_HIGH,
        [](gpointer data) -> gboolean {
          auto* target = static_cast<GMainLoop*>(data);
          if (g_main_loop_is_running(target)) g_main_loop_quit(target);
          return G_SOURCE_REMOVE;
        }, loop,
        [](gpointer data) {
          g_main_loop_unref(static_cast<GMainLoop*>(data));
        });
    loop = nullptr;
  }
  if (loop) g_main_loop_unref(loop);
  if (context) g_main_context_unref(context);
  if (impl_->worker.joinable()) {
    impl_->worker.join();
  } else {
    impl_->stopping.store(false, std::memory_order_release);
  }
}

bool KdeRemoteDesktopEis::active() const {
  std::lock_guard<std::mutex> lock(impl_->mutex);
  return impl_->is_active && impl_->connected.load(std::memory_order_acquire) &&
         ((impl_->ready_caps.load(std::memory_order_acquire) & 3u) == 3u);
}

bool KdeRemoteDesktopEis::Send(const std::string& type, int x, int y, int code,
                               bool down, int touch_id,
                               const std::string& text) {
  if (type != "key" && type != "text" && type != "move" &&
      type != "absolute" && type != "absolute-pixel" && type != "button" && type != "scroll" &&
      type != "touch-down" && type != "touch-move" && type != "touch-up") {
    return false;
  }
  if (type == "key" && (code <= 0 || code > KEY_MAX)) return false;
  if (type == "button" && (code < 0 || code > 2)) return false;
  if (type == "text" && (text.empty() || text.size() > 10000)) return false;
  if ((type == "touch-down" || type == "touch-move" || type == "touch-up" ||
       type == "absolute") &&
      (x < 0 || x > 1000000 || y < 0 || y > 1000000)) return false;
  if ((type == "touch-down" || type == "touch-move" || type == "touch-up") &&
      touch_id <= 0) return false;
  const uint32_t caps = impl_->ready_caps.load(std::memory_order_acquire);
  if ((type == "key" && !(caps & 2u)) ||
      (type == "text" && !(caps & 8u)) ||
      (type == "move" && !(caps & 128u)) ||
      ((type == "absolute" || type == "absolute-pixel") && !(caps & 64u)) ||
      (type == "button" && !(caps & 32u)) ||
      (type == "scroll" && !(caps & 16u)) ||
      ((type == "touch-down" || type == "touch-move" || type == "touch-up") && !(caps & 4u))) {
    return false;
  }

  GMainContext* context = nullptr;
  {
    std::lock_guard<std::mutex> lock(impl_->mutex);
    if (!impl_->is_active || !impl_->context ||
        !impl_->connected.load(std::memory_order_acquire)) return false;
    // Keep the context alive while an event is being queued. Stop() may quit
    // the loop concurrently, but GLib will destroy the source and its payload
    // when the final context reference is released.
    context = g_main_context_ref(impl_->context);
  }
  Impl::Input input{type, x, y, code, down, touch_id, text};
  auto* payload = new std::pair<Impl*, Impl::Input>(impl_.get(), std::move(input));
  g_main_context_invoke_full(context, G_PRIORITY_DEFAULT, Impl::OnInputInvoke,
                             payload, Impl::OnInputDestroy);
  g_main_context_unref(context);
  return true;
}

}  // namespace flutter_webrtc_plugin
