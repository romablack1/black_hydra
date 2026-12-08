import 'dart:async';

import 'package:flutter/services.dart';

class FlutterWebRTCEventChannel {
  FlutterWebRTCEventChannel._internal() {
    EventChannel('FlutterWebRTC.Event')
        .receiveBroadcastStream()
        .listen(eventListener, onError: errorListener);
  }

  static final FlutterWebRTCEventChannel instance =
      FlutterWebRTCEventChannel._internal();

  final StreamController<Map<String, dynamic>> handleEvents =
      StreamController.broadcast();

  static Map<String, dynamic>? normalizeEvent(dynamic event) {
    if (event is! Map) return null;
    final eventName = event['event'];
    if (eventName is! String || eventName.isEmpty) return null;

    final payload = <String, dynamic>{};
    for (final entry in event.entries) {
      if (entry.key is String) {
        payload[entry.key as String] = entry.value;
      }
    }
    return <String, dynamic>{eventName: payload};
  }

  void eventListener(dynamic event) {
    final normalized = normalizeEvent(event);
    if (normalized != null) handleEvents.add(normalized);
  }

  void errorListener(Object obj) {
    if (obj is Exception) {
      throw obj;
    }
  }
}
