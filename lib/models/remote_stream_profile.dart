/// User-selectable WebRTC desktop-stream quality profiles.
///
/// Bitrate values are encoder ceilings, not promised throughput. WebRTC still
/// adapts to the available network and the host's capture/encode capacity.
enum RemoteStreamProfile {
  economical,
  balanced,
  smooth,
  automatic;

  String get label => switch (this) {
    RemoteStreamProfile.economical => 'Экономичный · 30 FPS',
    RemoteStreamProfile.balanced => 'Сбалансированный · 45 FPS',
    RemoteStreamProfile.smooth => 'Плавный · 60 FPS',
    RemoteStreamProfile.automatic => 'Авто · до 60 FPS',
  };

  String get description => switch (this) {
    RemoteStreamProfile.economical => 'Для мобильного интернета',
    RemoteStreamProfile.balanced => 'Для обычной работы',
    RemoteStreamProfile.smooth => 'Максимальная плавность',
    RemoteStreamProfile.automatic => 'WebRTC подстраивает поток под сеть',
  };

  String get wireValue => name;

  int get frameRate => switch (this) {
    RemoteStreamProfile.economical => 30,
    RemoteStreamProfile.balanced => 45,
    RemoteStreamProfile.smooth => 60,
    RemoteStreamProfile.automatic => 60,
  };

  int get maxBitrate => switch (this) {
    RemoteStreamProfile.economical => 3000000,
    RemoteStreamProfile.balanced => 5000000,
    RemoteStreamProfile.smooth => 8000000,
    RemoteStreamProfile.automatic => 8000000,
  };

  int get width => 1280;
  int get height => 720;

  bool get adaptsToNetwork => this == RemoteStreamProfile.automatic;

  static RemoteStreamProfile fromWire(Object? value) {
    return switch (value?.toString()) {
      'economical' => RemoteStreamProfile.economical,
      'balanced' => RemoteStreamProfile.balanced,
      'automatic' => RemoteStreamProfile.automatic,
      'smooth' || 'low_latency' => RemoteStreamProfile.smooth,
      _ => RemoteStreamProfile.smooth,
    };
  }
}
