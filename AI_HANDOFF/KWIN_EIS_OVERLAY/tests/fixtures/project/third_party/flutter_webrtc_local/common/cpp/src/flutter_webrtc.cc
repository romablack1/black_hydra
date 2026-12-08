#include "flutter_webrtc.h"
#include "flutter_data_channel.h"
namespace flutter_webrtc_plugin {
FlutterWebRTC::~FlutterWebRTC() {}
void FlutterWebRTC::HandleMethodCall(const MethodCallProxy& method_call,
                                     std::unique_ptr<MethodResultProxy> result) {
  EnsureWebRTCInitialized();

  if (method_call.method_name().compare("createPeerConnection") == 0) {
  }
}
}
