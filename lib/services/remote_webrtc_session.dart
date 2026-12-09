import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:flutter_webrtc/src/native/event_channel.dart'
    show FlutterWebRTCEventChannel;

/// WebRTC peer used by the remote-control screen for live desktop video and
/// by the separate diagnostics screen. Production SDP and ICE candidates are
/// signalled over the authenticated BLACK HYDRA WebSocket using trickle ICE.
/// The manual-SDP diagnostics screen has no candidate channel, so it retains
/// a bounded complete-gathering wait. System audio remains on PipeWire PCM.
class HydraWebRtcSession {
  HydraWebRtcSession({Stream<Map<String, dynamic>>? nativeEvents})
    : _nativeEventsOverride = nativeEvents;

  static const String _kwinCaptureFailedEvent = 'blackHydraKWinCaptureFailed';
  static const String _kwinCursorMetadataEvent = 'blackHydraCursorMetadata';
  final Stream<Map<String, dynamic>>? _nativeEventsOverride;
  StreamSubscription<Map<String, dynamic>>? _nativeEventSubscription;
  final Map<String, String> _pendingNativeCaptureFailures =
      <String, String>{};
  final Map<String, Map<String, dynamic>> _pendingNativeCursorMetadata =
      <String, Map<String, dynamic>>{};
  bool _nativeCaptureFailureReported = false;
  /// Public STUN discovery for direct peer-to-peer paths. Networks with
  /// symmetric NAT or blocked UDP still require a configured TURN relay.
  static const List<Map<String, dynamic>> defaultIceServers =
      <Map<String, dynamic>>[
        <String, dynamic>{'urls': 'stun:stun.l.google.com:19302'},
      ];

  final RTCVideoRenderer remoteRenderer = RTCVideoRenderer();
  RTCPeerConnection? _peer;
  MediaStream? _localStream;
  bool _rendererInitialized = false;
  bool _firstFrameRendered = false;
  Completer<void>? _iceGathering;
  bool _remoteDescriptionSet = false;
  bool _localDescriptionSignaled = false;
  final List<RTCIceCandidate> _pendingRemoteCandidates = <RTCIceCandidate>[];
  final List<Map<String, dynamic>> _pendingLocalCandidates =
      <Map<String, dynamic>>[];
  bool _closed = false;
  bool _disposed = false;
  Future<void> _lifecycleQueue = Future<void>.value();
  Future<void>? _closeFuture;
  String _connectionState = 'Не запущено';
  String _role = '—';
  String? _lastError;
  void Function()? onStateChanged;
  void Function()? onFirstFrameRendered;
  void Function(Map<String, dynamic> candidate)? onIceCandidate;
  void Function(String reason)? onCaptureFailed;
  void Function(Map<String, dynamic> cursor)? onCursorMetadata;

  String get connectionState => _connectionState;
  bool get firstFrameRendered => _firstFrameRendered;
  String get role => _role;
  String? get lastError => _lastError;
  bool get isStarted => _peer != null;
  bool get rendererReady => _rendererInitialized;

  Future<void> initializeRenderer() =>
      _enqueue<void>(_initializeRendererInternal);

  Future<void> _initializeRendererInternal() async {
    _ensureAvailable();
    if (_rendererInitialized) return;
    await remoteRenderer.initialize();
    _rendererInitialized = true;
    remoteRenderer.onFirstFrameRendered = _handleFirstFrameRendered;
    // close() marks the session disposed synchronously while this native
    // initialization may still be in flight. Its queued cleanup will now
    // dispose the renderer after this operation returns.
    _ensureAvailable();
  }

  void _handleFirstFrameRendered() {
    if (_disposed || _closed || !_rendererInitialized ||
        remoteRenderer.srcObject == null || _firstFrameRendered) {
      return;
    }
    _firstFrameRendered = true;
    try {
      onFirstFrameRendered?.call();
    } on Object catch (error) {
      _lastError = 'Не удалось сообщить о первом видеокадре: $error';
    }
    _notify();
  }

  Future<T> _enqueue<T>(Future<T> Function() operation) {
    final completer = Completer<T>();
    _lifecycleQueue = _lifecycleQueue.then((_) async {
      try {
        completer.complete(await operation());
      } catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      }
    });
    return completer.future;
  }

  void _ensureAvailable() {
    if (_disposed || _closed) {
      throw StateError('WebRTC-сессия уже закрывается или закрыта.');
    }
  }

  bool _isCurrentPeer(RTCPeerConnection peer) =>
      identical(_peer, peer) && !_disposed && !_closed;

  void _ensureCurrentPeer(RTCPeerConnection peer) {
    if (!_isCurrentPeer(peer)) {
      throw StateError('WebRTC PeerConnection уже остановлен.');
    }
  }

  void _emitLocalCandidate(Map<String, dynamic> candidate) {
    if (_disposed || _closed) return;
    try {
      onIceCandidate?.call(candidate);
    } on Object catch (error) {
      _lastError = 'Не удалось передать ICE candidate: $error';
      _notify();
    }
  }

  Future<void> markLocalDescriptionSignaled() => _enqueue<void>(() async {
    _ensureAvailable();
    _localDescriptionSignaled = true;
    final pending = List<Map<String, dynamic>>.of(_pendingLocalCandidates);
    _pendingLocalCandidates.clear();
    for (final candidate in pending) {
      _emitLocalCandidate(candidate);
    }
  });

  Future<void> addRemoteIceCandidate(Map<String, dynamic> value) =>
      _enqueue<void>(() => _addRemoteIceCandidate(value));

  Future<void> _addRemoteIceCandidate(Map<String, dynamic> value) async {
    _ensureAvailable();
    final peer = _peer;
    final rawCandidate = value['candidate'];
    if (rawCandidate != null && rawCandidate is! String) {
      throw const FormatException('Поле ICE candidate должно быть строкой.');
    }
    final mid = value['sdpMid'];
    final lineIndex = value['sdpMLineIndex'];
    if (mid != null && mid is! String) {
      throw const FormatException('Поле sdpMid должно быть строкой.');
    }
    if (lineIndex != null && lineIndex is! num) {
      throw const FormatException('Поле sdpMLineIndex должно быть числом.');
    }
    final candidate = RTCIceCandidate(
      rawCandidate as String?,
      mid as String?,
      (lineIndex as num?)?.toInt(),
    );
    if (peer == null || !_remoteDescriptionSet) {
      _pendingRemoteCandidates.add(candidate);
      return;
    }
    await peer.addCandidate(candidate);
    _ensureCurrentPeer(peer);
  }

  Future<void> _flushPendingRemoteCandidates(RTCPeerConnection peer) async {
    _ensureCurrentPeer(peer);
    _remoteDescriptionSet = true;
    final pending = List<RTCIceCandidate>.of(_pendingRemoteCandidates);
    _pendingRemoteCandidates.clear();
    for (final candidate in pending) {
      _ensureCurrentPeer(peer);
      await peer.addCandidate(candidate);
    }
  }

  Future<void> _disposeStream(MediaStream stream) async {
    try {
      for (final track in stream.getTracks()) {
        try {
          await track.stop();
        } on Object {
          // The OS may already have stopped the capture track.
        }
      }
    } on Object {
      // Continue to dispose if the native stream no longer exposes its tracks.
    }
    try {
      await stream.dispose();
    } on Object {
      // Ignore a stream that the native capture API already released.
    }
  }

  Future<void> _disposePeer(RTCPeerConnection peer) async {
    try {
      await peer.close();
    } on Object {
      // Continue disposal even if the native peer is already detached.
    }
    try {
      await peer.dispose();
    } on Object {
      // The native peer may already have been disposed by the platform.
    }
  }

  Future<void> startHostCapture({
    List<Map<String, dynamic>> iceServers = const <Map<String, dynamic>>[],
    int frameRate = 60,
    int width = 1280,
    int height = 720,
    int maxBitrate = 8000000,
    bool adaptive = false,
    String cursorMode = 'metadata',
  }) => _enqueue<void>(
    () => _startHostCapture(
      iceServers: iceServers,
      frameRate: frameRate,
      width: width,
      height: height,
      maxBitrate: maxBitrate,
      adaptive: adaptive,
      cursorMode: cursorMode,
    ),
  );

  Future<void> _startHostCapture({
    List<Map<String, dynamic>> iceServers = const <Map<String, dynamic>>[],
    int frameRate = 60,
    int width = 1280,
    int height = 720,
    int maxBitrate = 8000000,
    bool adaptive = false,
    String cursorMode = 'metadata',
  }) async {
    _ensureAvailable();
    await _ensurePeer(iceServers);
    _role = 'HOST — отправитель экрана';
    _lastError = null;
    _nativeCaptureFailureReported = false;
    _pendingNativeCaptureFailures.clear();
    _pendingNativeCursorMetadata.clear();
    _nativeEventSubscription ??= (
      _nativeEventsOverride ??
      FlutterWebRTCEventChannel.instance.handleEvents.stream
    ).listen(
      _handleNativeCaptureEvent,
    );
    try {
      final stream = await navigator.mediaDevices.getDisplayMedia(<
        String,
        dynamic
      >{
        'video': <String, dynamic>{
          'frameRate': <String, dynamic>{'ideal': frameRate, 'max': frameRate},
          'width': <String, dynamic>{'ideal': width},
          'height': <String, dynamic>{'ideal': height},
          if (Platform.isLinux) 'blackHydraCursorMode': cursorMode,
          // The client renders the cursor from authoritative host metadata.
          // Keep the OS pointer out of the video frame to avoid a doubled cursor.
          if (Platform.isLinux && cursorMode == 'hidden') 'cursor': 'never',
          if (Platform.isWindows && cursorMode != 'embedded')
            'cursor': 'never',
          // flutter_webrtc 1.7.0's Linux getDisplayMedia implementation
          // defaults its native desktop capturer to 30 FPS and only reads
          // video.mandatory.frameRate. Keep ideal/max for modern platform
          // implementations, and provide legacy constraints on desktop.
          if (Platform.isLinux)
            'mandatory': <String, dynamic>{
              'frameRate': frameRate.toDouble(),
              'maxWidth': width,
              'maxHeight': height,
            },
        },
        // Existing PipeWire PCM downlink remains the compatibility audio
        // path until a real system-audio track is verified on Linux.
        'audio': false,
      });
      if (_disposed || _closed) {
        await _disposeStream(stream);
        throw StateError('Захват экрана отменён: WebRTC-сессия закрывается.');
      }
      final peer = _peer;
      if (peer == null) {
        await _disposeStream(stream);
        throw StateError('PeerConnection не создан для захвата экрана.');
      }
      _localStream = stream;
      _consumePendingNativeCaptureFailures(stream);
      _consumePendingNativeCursorMetadata(stream);
      for (final track in stream.getVideoTracks()) {
        _ensureCurrentPeer(peer);
        await peer.addTrack(track, stream);
      }
      _ensureCurrentPeer(peer);
      await _applyVideoSenderTuning(
        peer,
        frameRate: frameRate,
        maxBitrate: maxBitrate,
        adaptive: adaptive,
      );
      _ensureCurrentPeer(peer);
      _connectionState =
          'Захват HOST активен: ${width}×$height, $frameRate FPS target';
      _notify();
    } on Object catch (error) {
      if (_localStream == null) {
        await _cancelNativeCaptureSubscription();
      }
      if (!_disposed) {
        _lastError = error.toString();
        _connectionState = 'Ошибка захвата экрана';
        _notify();
      }
      rethrow;
    }
  }

  void _handleNativeCaptureEvent(Map<String, dynamic> envelope) {
    final dynamic cursorPayload = envelope[_kwinCursorMetadataEvent];
    if (cursorPayload is Map) {
      final cursor = Map<String, dynamic>.from(cursorPayload);
      final trackId = cursor['trackId']?.toString() ?? '';
      if (trackId.isNotEmpty) {
        final stream = _localStream;
        if (stream == null) {
          final previous = _pendingNativeCursorMetadata[trackId];
          if (previous != null && cursor['rgba'] is! List && previous['rgba'] is List) {
            cursor['rgba'] = previous['rgba'];
            cursor['width'] = previous['width'];
            cursor['height'] = previous['height'];
          }
          _pendingNativeCursorMetadata[trackId] = cursor;
        } else if (stream.getVideoTracks().any((track) => track.id == trackId)) {
          onCursorMetadata?.call(cursor);
        }
      }
    }
    final dynamic payload = envelope[_kwinCaptureFailedEvent];
    if (payload is! Map) return;
    final trackId = payload['trackId']?.toString() ?? '';
    if (trackId.isEmpty || _nativeCaptureFailureReported) return;
    final reason = payload['reason']?.toString() ??
        'KWin/PipeWire capture stopped unexpectedly.';
    final stream = _localStream;
    if (stream == null) {
      _pendingNativeCaptureFailures[trackId] = reason;
      return;
    }
    if (!stream.getVideoTracks().any((track) => track.id == trackId)) return;
    _reportNativeCaptureFailure(reason);
  }

  void _consumePendingNativeCursorMetadata(MediaStream stream) {
    final activeTrackIds = stream.getVideoTracks().map((track) => track.id).toSet();
    for (final entry in _pendingNativeCursorMetadata.entries) {
      if (activeTrackIds.contains(entry.key)) onCursorMetadata?.call(entry.value);
    }
    _pendingNativeCursorMetadata.clear();
  }

  void _consumePendingNativeCaptureFailures(MediaStream stream) {
    if (_nativeCaptureFailureReported) return;
    final activeTrackIds = stream.getVideoTracks().map((track) => track.id).toSet();
    for (final entry in _pendingNativeCaptureFailures.entries) {
      if (activeTrackIds.contains(entry.key)) {
        _reportNativeCaptureFailure(entry.value);
        break;
      }
    }
    _pendingNativeCaptureFailures.clear();
  }

  void _reportNativeCaptureFailure(String reason) {
    if (_nativeCaptureFailureReported || _disposed || _closed) return;
    _nativeCaptureFailureReported = true;
    _lastError = 'Native KWin/PipeWire capture failed: $reason';
    _connectionState = 'Ошибка захвата экрана';
    _notify();
    try {
      onCaptureFailed?.call(reason);
    } on Object catch (error) {
      _lastError = 'Ошибка обработки отказа захвата экрана: $error';
      _notify();
    }
  }

  Future<void> _cancelNativeCaptureSubscription() async {
    final subscription = _nativeEventSubscription;
    _nativeEventSubscription = null;
    _pendingNativeCaptureFailures.clear();
    _pendingNativeCursorMetadata.clear();
    if (subscription != null) await subscription.cancel();
  }

  Future<void> _applyVideoSenderTuning(
    RTCPeerConnection peer, {
    required int frameRate,
    required int maxBitrate,
    required bool adaptive,
  }) async {
    final senders = await peer.getSenders();
    _ensureCurrentPeer(peer);
    for (final sender in senders) {
      if (sender.track?.kind != 'video') continue;
      try {
        final parameters = sender.parameters;
        // Automatic mode lets libwebrtc trade frame rate and resolution
        // against the available bandwidth. Fixed profiles preserve FPS.
        parameters.degradationPreference = adaptive
            ? RTCDegradationPreference.BALANCED
            : RTCDegradationPreference.MAINTAIN_FRAMERATE;
        final encodings = parameters.encodings;
        if (encodings != null) {
          for (final encoding in encodings) {
            encoding.maxBitrate = maxBitrate;
            encoding.maxFramerate = frameRate;
          }
        }
        final applied = await sender.setParameters(parameters);
        if (!applied) {
          _lastError = 'Платформа не применила лимит видеопотока; используется профиль WebRTC по умолчанию.';
          _notify();
        }
      } on Object catch (error) {
        // The stream must remain usable even if a platform encoder ignores
        // optional RTCRtpSender tuning parameters.
        _lastError = 'Настройка видеокодера не применена: $error';
        _notify();
      }
    }
  }

  Future<String> createOffer() => _enqueue<String>(_createOffer);

  Future<String> _createOffer() async {
    _ensureAvailable();
    final peer = _peer;
    if (peer == null || _localStream == null) {
      throw StateError('Сначала запусти захват экрана на HOST.');
    }
    _ensureCurrentPeer(peer);
    final offer = await peer.createOffer();
    _ensureCurrentPeer(peer);
    await peer.setLocalDescription(offer);
    _ensureCurrentPeer(peer);
    // Production signalling uses trickle ICE. The isolated manual-SDP
    // diagnostics screen has no candidate channel, so keep its legacy
    // all-candidates-in-SDP behaviour without slowing the production path.
    if (onIceCandidate == null) await _waitForIceGathering(peer);
    _ensureCurrentPeer(peer);
    final local = await peer.getLocalDescription();
    _ensureCurrentPeer(peer);
    if (local?.sdp == null || local!.sdp!.isEmpty) {
      throw StateError('WebRTC не сформировал локальный SDP offer.');
    }
    _connectionState = 'Offer готов; передай его CLIENT';
    _notify();
    return jsonEncode(<String, dynamic>{'type': local.type, 'sdp': local.sdp});
  }

  Future<String> acceptOfferAndCreateAnswer(
    String offerJson, {
    required bool captureMicrophone,
    List<Map<String, dynamic>> iceServers = const <Map<String, dynamic>>[],
  }) => _enqueue<String>(
    () => _acceptOfferAndCreateAnswer(
      offerJson,
      captureMicrophone: captureMicrophone,
      iceServers: iceServers,
    ),
  );

  Future<String> _acceptOfferAndCreateAnswer(
    String offerJson, {
    required bool captureMicrophone,
    List<Map<String, dynamic>> iceServers = const <Map<String, dynamic>>[],
  }) async {
    _ensureAvailable();
    await _ensurePeer(iceServers);
    _role = 'CLIENT — получатель экрана';
    _lastError = null;
    final decoded = _decodeDescription(offerJson, expectedType: 'offer');
    final peer = _peer;
    if (peer == null) throw StateError('PeerConnection не создан.');
    await peer.setRemoteDescription(
      RTCSessionDescription(decoded['sdp'] as String, 'offer'),
    );
    _ensureCurrentPeer(peer);
    await _flushPendingRemoteCandidates(peer);

    if (captureMicrophone) {
      final mic = await navigator.mediaDevices.getUserMedia(<String, dynamic>{
        'audio': true,
        'video': false,
      });
      if (!_isCurrentPeer(peer)) {
        await _disposeStream(mic);
        throw StateError(
          'Захват микрофона отменён: WebRTC-сессия закрывается.',
        );
      }
      _localStream = mic;
      for (final track in mic.getAudioTracks()) {
        _ensureCurrentPeer(peer);
        await peer.addTrack(track, mic);
      }
    }

    _ensureCurrentPeer(peer);
    final answer = await peer.createAnswer();
    _ensureCurrentPeer(peer);
    await peer.setLocalDescription(answer);
    _ensureCurrentPeer(peer);
    if (onIceCandidate == null) await _waitForIceGathering(peer);
    _ensureCurrentPeer(peer);
    final local = await peer.getLocalDescription();
    _ensureCurrentPeer(peer);
    if (local?.sdp == null || local!.sdp!.isEmpty) {
      throw StateError('WebRTC не сформировал локальный SDP answer.');
    }
    _connectionState = 'Answer готов; передай его HOST';
    _notify();
    return jsonEncode(<String, dynamic>{'type': local.type, 'sdp': local.sdp});
  }

  Future<void> applyAnswer(String answerJson) =>
      _enqueue<void>(() => _applyAnswer(answerJson));

  Future<void> _applyAnswer(String answerJson) async {
    _ensureAvailable();
    final peer = _peer;
    if (peer == null) throw StateError('Сначала создай offer на HOST.');
    final decoded = _decodeDescription(answerJson, expectedType: 'answer');
    await peer.setRemoteDescription(
      RTCSessionDescription(decoded['sdp'] as String, 'answer'),
    );
    _ensureCurrentPeer(peer);
    await _flushPendingRemoteCandidates(peer);
    _connectionState = 'Answer применён; устанавливается ICE-соединение';
    _notify();
  }

  Future<List<Map<String, dynamic>>> getStatsSnapshot() =>
      _enqueue<List<Map<String, dynamic>>>(_getStatsSnapshot);

  Future<List<Map<String, dynamic>>> _getStatsSnapshot() async {
    _ensureAvailable();
    final peer = _peer;
    if (peer == null) return const <Map<String, dynamic>>[];
    final reports = await peer.getStats();
    if (!_isCurrentPeer(peer)) return const <Map<String, dynamic>>[];
    return reports
        .map(
          (report) => <String, dynamic>{
            'id': report.id,
            'type': report.type,
            'timestamp': report.timestamp,
            'values': Map<String, dynamic>.from(report.values),
          },
        )
        .toList(growable: false);
  }

  Future<void> reset() {
    if (_disposed) return _closeFuture ?? Future<void>.value();
    _closed = true;
    _cancelIceGatheringWait();
    return _enqueue<void>(_resetInternal);
  }

  Future<void> _resetInternal() async {
    _closed = true;
    await _cancelNativeCaptureSubscription();
    _nativeCaptureFailureReported = false;
    _firstFrameRendered = false;
    final peer = _peer;
    _peer = null;
    _remoteDescriptionSet = false;
    _localDescriptionSignaled = false;
    _cancelIceGatheringWait();
    _pendingRemoteCandidates.clear();
    _pendingLocalCandidates.clear();
    final stream = _localStream;
    _localStream = null;
    if (stream != null) await _disposeStream(stream);
    if (peer != null) await _disposePeer(peer);

    if (_rendererInitialized) {
      try {
        remoteRenderer.srcObject = null;
      } on Object catch (error) {
        // Recover the lifecycle flag if the native renderer was already
        // released by the platform; the next session can initialize it again.
        _lastError = 'Очистка видеорендерера: $error';
        try {
          await remoteRenderer.dispose();
        } on Object {
          // Best-effort cleanup after an already-released native renderer.
        }
        _rendererInitialized = false;
      }
    }
    _connectionState = 'Остановлено';
    _role = '—';
    _closed = _disposed;
    _notify();
  }

  Future<void> close() {
    final existing = _closeFuture;
    if (existing != null) return existing;
    _disposed = true;
    _closed = true;
    _cancelIceGatheringWait();
    final future = _enqueue<void>(_closeInternal);
    _closeFuture = future;
    return future;
  }

  Future<void> _closeInternal() async {
    await _resetInternal();
    if (_rendererInitialized) {
      try {
        remoteRenderer.onFirstFrameRendered = null;
        await remoteRenderer.dispose();
      } on Object catch (error) {
        _lastError = 'Освобождение видеорендерера: $error';
      } finally {
        _rendererInitialized = false;
      }
    }
    _closed = true;
  }

  void _notify() => onStateChanged?.call();

  Future<void> _ensurePeer(List<Map<String, dynamic>> iceServers) async {
    _ensureAvailable();
    if (_peer != null) return;
    await _initializeRendererInternal();
    _ensureAvailable();
    final peer = await createPeerConnection(<String, dynamic>{
      'sdpSemantics': 'unified-plan',
      'bundlePolicy': 'max-bundle',
      'rtcpMuxPolicy': 'require',
      'iceCandidatePoolSize': 1,
      'iceServers': iceServers,
    });
    if (_disposed || _closed) {
      await _disposePeer(peer);
      throw StateError('Создание WebRTC PeerConnection отменено.');
    }
    _peer = peer;
    _remoteDescriptionSet = false;
    _localDescriptionSignaled = false;
    // Do not clear queued remote candidates here: a peer may receive trickled
    // candidates before the offer/answer operation has created its native peer.
    // _resetInternal() is the single place that clears candidates from an old
    // session, so candidates queued for the new session survive peer creation.
    _pendingLocalCandidates.clear();
    peer.onIceGatheringState = (state) {
      if (!_isCurrentPeer(peer)) return;
      if (state.toString().toLowerCase().contains('complete')) {
        final waiter = _iceGathering;
        if (waiter != null && !waiter.isCompleted) waiter.complete();
      }
    };
    peer.onIceCandidate = (candidate) {
      if (!_isCurrentPeer(peer) || onIceCandidate == null) return;
      final value = <String, dynamic>{
        'candidate': candidate.candidate,
        'sdpMid': candidate.sdpMid,
        'sdpMLineIndex': candidate.sdpMLineIndex,
      };
      if (_localDescriptionSignaled) {
        _emitLocalCandidate(value);
      } else {
        _pendingLocalCandidates.add(value);
      }
    };
    peer.onConnectionState = (state) {
      if (!_isCurrentPeer(peer)) return;
      _connectionState = state.toString().split('.').last;
      _notify();
    };
    peer.onIceConnectionState = (state) {
      if (!_isCurrentPeer(peer)) return;
      _connectionState = 'ICE: ${state.toString().split('.').last}';
      _notify();
    };
    peer.onTrack = (event) {
      if (!_isCurrentPeer(peer) || !_rendererInitialized) return;
      if (event.streams.isNotEmpty) {
        try {
          _firstFrameRendered = false;
          remoteRenderer.srcObject = event.streams.first;
        } on Object catch (error) {
          _lastError = 'Не удалось назначить видеопоток: $error';
          _connectionState = 'Ошибка видеорендерера';
          _notify();
          return;
        }
      }
      _connectionState = 'Удалённая медиадорожка получена';
      _notify();
    };
  }

  void _cancelIceGatheringWait() {
    final waiter = _iceGathering;
    _iceGathering = null;
    if (waiter != null && !waiter.isCompleted) {
      waiter.completeError(StateError('WebRTC ICE gathering отменён.'));
    }
  }

  Future<void> _waitForIceGathering(RTCPeerConnection peer) async {
    _ensureCurrentPeer(peer);
    if (peer.iceGatheringState.toString().toLowerCase().contains('complete')) {
      return;
    }
    final waiter = Completer<void>();
    _iceGathering = waiter;
    try {
      await waiter.future.timeout(const Duration(seconds: 20));
      _ensureCurrentPeer(peer);
    } finally {
      if (identical(_iceGathering, waiter)) _iceGathering = null;
    }
  }

  Map<String, dynamic> _decodeDescription(
    String value, {
    required String expectedType,
  }) {
    final decoded = jsonDecode(value);
    if (decoded is! Map)
      throw const FormatException('SDP должен быть JSON-объектом.');
    final map = Map<String, dynamic>.from(decoded);
    final type = map['type']?.toString();
    final sdp = map['sdp']?.toString();
    if (type != expectedType || sdp == null || !sdp.startsWith('v=0')) {
      throw FormatException('Ожидался корректный SDP $expectedType.');
    }
    return map;
  }
}
