add_library(${PLUGIN_NAME} SHARED
  "../common/cpp/src/flutter_screen_capture.cc"
  "../common/cpp/src/flutter_webrtc.cc"
)
find_package(PkgConfig)
target_link_libraries(${PLUGIN_NAME} PRIVATE PkgConfig::GTK)
