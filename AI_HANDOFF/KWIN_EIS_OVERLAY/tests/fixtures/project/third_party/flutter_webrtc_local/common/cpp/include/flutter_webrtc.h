#include "flutter_screen_capture.h"
namespace flutter_webrtc_plugin {
class FlutterWebRTC {
 private:
  void initLoggerCallback(RTCLoggingSeverity severity);
  RTCLoggingSeverity str2LogSeverity(std::string str);
};
}
