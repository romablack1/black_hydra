import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:vector_math/vector_math_64.dart' show Matrix4;

import '../services/host_platform_bridge.dart';
import '../services/remote_control_client.dart';
import '../services/remote_audio_playback.dart';
import '../services/remote_audio_capture.dart';
import '../services/remote_webrtc_session.dart';
import '../services/remote_tools_storage.dart';
import '../models/remote_stream_profile.dart';
import '../widgets/keyboard_panel.dart';

typedef RemoteToolsClientFactory = RemoteToolsClient Function();

class _FallbackRemoteCursorPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..moveTo(size.width * 0.08, size.height * 0.04)
      ..lineTo(size.width * 0.08, size.height * 0.82)
      ..lineTo(size.width * 0.30, size.height * 0.62)
      ..lineTo(size.width * 0.48, size.height * 0.98)
      ..lineTo(size.width * 0.64, size.height * 0.90)
      ..lineTo(size.width * 0.46, size.height * 0.56)
      ..lineTo(size.width * 0.78, size.height * 0.54)
      ..close();
    canvas.drawPath(
      path,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.fill,
    );
    canvas.drawPath(
      path,
      Paint()
        ..color = const Color(0xFF17121F)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );
  }

  @override
  bool shouldRepaint(covariant _FallbackRemoteCursorPainter oldDelegate) =>
      false;
}


class _RemoteCursorState {
  const _RemoteCursorState({
    required this.x,
    required this.y,
    required this.frameWidth,
    required this.frameHeight,
    required this.hotspotX,
    required this.hotspotY,
    required this.visible,
    required this.width,
    required this.height,
    required this.image,
  });

  final double x;
  final double y;
  final int frameWidth;
  final int frameHeight;
  final int hotspotX;
  final int hotspotY;
  final bool visible;
  final int width;
  final int height;
  final ui.Image? image;
}

class RemoteToolsScreen extends StatefulWidget {
  const RemoteToolsScreen({
    super.key,
    this.clientFactory,
    this.storage,
    this.enableNativeFileDrop = true,
  });

  /// Optional seams for deterministic widget tests; normal app defaults are
  /// the real authenticated client and file-backed persistence.
  final RemoteToolsClientFactory? clientFactory;
  final RemoteToolsStorage? storage;

  /// Allows widget tests to exercise the file panel without registering the
  /// platform drag-and-drop plugin. The production default remains enabled.
  final bool enableNativeFileDrop;

  @override
  State<RemoteToolsScreen> createState() => _RemoteToolsScreenState();
}

class _RemoteToolsScreenState extends State<RemoteToolsScreen> {
  bool _filesDropHovered = false;
  final TextEditingController _url = TextEditingController(
    text: 'https://example.invalid',
  );
  final TextEditingController _token = TextEditingController();
  final TextEditingController _clipboardText = TextEditingController();
  final TextEditingController _terminalCommand = TextEditingController();
  final TextEditingController _terminalMasterPassword = TextEditingController();
  final List<String> _events = <String>[];
  final List<String> _terminalHistory = <String>[];
  final Set<String> _latchedModifiers = <String>{};
  RemoteToolsClient? _client;
  StreamSubscription<Map<String, dynamic>>? _eventSubscription;
  Map<String, dynamic> _telemetry = const {};
  List<Map<String, dynamic>> _files = const [];
  bool _hasFileMetadata = false;
  String? _filesHost;
  bool _connecting = false;
  bool _connectAttemptActive = false;
  bool _busy = false;
  bool _isUploading = false;
  bool _isLoadingFiles = false;
  late final RemoteToolsStorage _storage;
  Future<void>? _cacheLoadFuture;
  Future<bool>? _fileRefreshFuture;
  RemoteToolsClient? _fileRefreshOwner;
  final List<String> _pendingEvents = <String>[];
  final List<String> _pendingTerminalLines = <String>[];
  Map<String, dynamic>? _pendingTelemetry;
  Timer? _eventBatchTimer;
  int _frameGeneration = 0;
  Timer? _reconnectTimer;
  int _reconnectAttempts = 0;
  bool _reconnectInProgress = false;
  bool _manualDisconnecting = false;
  Timer? _liveRetryTimer;
  int _liveRetryAttempts = 0;
  bool _liveRetryInProgress = false;
  bool _fullscreenViewerOpen = false;
  final ValueNotifier<Uint8List?> _remoteScreenFrame =
      ValueNotifier<Uint8List?>(null);
  final ValueNotifier<_RemoteCursorState?> _remoteCursor =
      ValueNotifier<_RemoteCursorState?>(null);
  int _cursorBitmapGeneration = 0;
  bool _connected = false;
  String? _connectionError;
  final HydraAndroidAudioPlayback _audioPlayback = HydraAndroidAudioPlayback();
  final HydraAndroidMicrophoneCapture _microphoneCapture =
      HydraAndroidMicrophoneCapture();
  final HydraWebRtcSession _webrtcSession = HydraWebRtcSession();
  bool _webrtcNegotiating = false;
  bool _webrtcVideoReady = false;
  RemoteStreamProfile _streamProfile = RemoteStreamProfile.smooth;
  bool _activeCursorEmbedded = false;
  Timer? _webrtcStatsTimer;
  String _webrtcStatsLine = '';
  bool _webrtcStatsUpdating = false;
  int? _lastDecodedFrames;
  DateTime? _lastDecodedFramesAt;
  bool _directAbsoluteInputUnavailable = false;
  bool _remoteEisSupported = false;
  bool _remoteEisActive = false;
  bool _remoteTouchInputAvailable = false;
  bool _remoteRelativePointerAvailable = false;
  bool _remoteButtonInputAvailable = false;
  String _webrtcStatus =
      'Ожидаем разрешение захвата экрана на HOST и WebRTC-соединение.';
  bool _audioListening = false;
  bool _audioStartInProgress = false;
  int _audioGeneration = 0;
  bool _audioHostAllowed = false;
  double _audioVolume = 0.8;
  String _audioStatus = 'Ожидание разрешения со стороны HOST.';
  bool _microphoneRequested = false;
  bool _microphoneActive = false;
  bool _microphoneHostAllowed = false;
  int _microphoneFramesInFlight = 0;
  String _microphoneStatus = 'HOST не разрешил микрофонный канал.';
  String? _activeTransferKey;
  String? _activeTransferName;
  String _transferStatus = '';
  HydraFileTransferProgress? _transferProgress;
  HydraFileTransferProgress? _pendingTransferProgress;
  Timer? _progressUiTimer;
  bool _trackpadEnabled = true; // Trackpad is the default touch mode on phones
  final TransformationController _screenTransformation =
      TransformationController();
  int _pointerCount = 0;
  final Map<int, Offset> _pointerDown = <int, Offset>{};
  final Map<int, Offset> _pointerLast = <int, Offset>{};
  bool _hadMultiPointer = false;
  bool _multiPointerMoved = false;
  double _maxPointerTravel = 0;
  double _pendingScrollDelta = 0;
  Timer? _scrollTimer;
  Timer? _trackpadMoveTimer;
  int _pendingMouseDx = 0;
  int _pendingMouseDy = 0;
  Size? _pendingTrackpadSurfaceSize;
  int _remoteScreenWidth = 0;
  int _remoteScreenHeight = 0;
  Timer? _directMoveTimer;
  Offset? _pendingDirectPoint;
  Size? _pendingDirectSurfaceSize;

  @override
  void initState() {
    super.initState();
    _storage = widget.storage ?? FileRemoteToolsStorage();
    _webrtcSession.onIceCandidate = (candidate) {
      final activeClient = _client;
      if (activeClient == null || !activeClient.isConnected) return;
      unawaited(
        activeClient
            .send(<String, Object?>{
              'type': 'webrtc_ice_candidate',
              'candidate': candidate,
            })
            .catchError((Object error) {
              if (mounted) {
                setState(
                  () => _webrtcStatus = 'ICE candidate не отправлен: $error',
                );
              }
            }),
      );
    };
    _webrtcSession.onFirstFrameRendered = () {
      _liveRetryAttempts = 0;
      _liveRetryTimer?.cancel();
      _liveRetryTimer = null;
      final activeClient = _client;
      if (activeClient == null || !activeClient.isConnected) return;
      unawaited(
        activeClient
            .send(<String, Object?>{
              'type': 'webrtc_video_first_frame',
              'rendered': true,
            })
            .catchError((Object error) {
              if (mounted) {
                setState(
                  () => _webrtcStatus =
                      'Первый видеокадр получен, но HOST не уведомлён: $error',
                );
              }
            }),
      );
    };
    _webrtcSession.onStateChanged = () {
      if (!mounted) return;
      final state = _webrtcSession.connectionState;
      final terminal =
          state.toLowerCase().contains('failed') ||
          state.toLowerCase().contains('closed');
      final hasVideo =
          _webrtcSession.rendererReady &&
          _webrtcSession.remoteRenderer.srcObject != null &&
          _webrtcSession.firstFrameRendered &&
          !terminal;
      setState(() {
        _webrtcStatus = state;
        _webrtcVideoReady = hasVideo;
        if (hasVideo || terminal) _webrtcNegotiating = false;
      });
      if (hasVideo) {
        _liveRetryAttempts = 0;
        _liveRetryTimer?.cancel();
        _liveRetryTimer = null;
        _startWebRtcStatsPolling();
      } else {
        _stopWebRtcStatsPolling();
        if (terminal &&
            _connected &&
            !_cursorModeSwitchInProgress &&
            !_liveRetryInProgress) {
          _scheduleLiveRetry();
        }
      }
    };
    _isLoadingFiles = true;
    _cacheLoadFuture = _loadSavedHostUrl();
  }

  Future<void> _loadSavedHostUrl() async {
    try {
      final settings = await _storage.readRemoteStreamSettings();
      if (settings != null && mounted) {
        setState(() {
          _streamProfile = RemoteStreamProfile.fromWire(settings['profile']);
        });
      }
    } on Object {
      // A malformed optional stream preference must not hide the saved host URL.
    }
    try {
      final saved = await _storage.readLastHostUrl();
      if (saved != null && saved.trim().isNotEmpty && mounted) {
        setState(() => _url.text = saved.trim());
      }
      await _loadCachedFiles();
    } catch (_) {
      await _loadCachedFiles();
    } finally {
      if (mounted) setState(() => _isLoadingFiles = false);
    }
  }

  String _hostOrigin(String value) {
    try {
      final parsed = Uri.parse(value.trim());
      if (!parsed.hasAuthority ||
          parsed.host.isEmpty ||
          !{'http', 'https'}.contains(parsed.scheme))
        return '';
      return Uri(
        scheme: parsed.scheme,
        host: parsed.host,
        port: parsed.hasPort ? parsed.port : null,
      ).toString();
    } on FormatException {
      return '';
    }
  }

  Future<void> _loadCachedFiles() async {
    try {
      final decoded = await _storage.readFilesCache();
      if (decoded == null ||
          decoded['host']?.toString() != _hostOrigin(_url.text)) {
        return;
      }
      final rawFiles = decoded['files'];
      if (rawFiles is List && mounted) {
        setState(() {
          _files = rawFiles
              .whereType<Map>()
              .map((item) => Map<String, dynamic>.from(item))
              .toList(growable: false);
          _hasFileMetadata = true;
          _filesHost = decoded['host']?.toString();
        });
      }
    } on Object {
      // A stale or partially-written cache is ignored; the server remains source of truth.
    }
  }

  Future<void> _saveFilesCache(List<Map<String, dynamic>> files) async {
    try {
      final host = _hostOrigin(_url.text);
      if (host.isEmpty) return;
      await _storage.writeFilesCache(host, files);
      _filesHost = host;
    } on Object {
      // Caching metadata is best effort; file transfer itself is unaffected.
    }
  }

  Future<void> _saveHostUrl(String url) async {
    try {
      final origin = _hostOrigin(url);
      if (origin.isEmpty) return;
      // Persist only the node origin. Query, fragment, user-info and any
      // accidental inline credentials must never become part of this setting.
      await _storage.writeLastHostUrl(origin);
    } catch (_) {}
  }

  Future<void> _persistRemoteStreamSettings() async {
    try {
      await _storage.writeRemoteStreamSettings(<String, Object?>{
        'profile': _streamProfile.wireValue,
      });
    } on Object {
      // Streaming preferences are optional; a storage failure must not
      // interrupt an established remote-control session.
    }
  }

  @override
  void dispose() {
    _reconnectTimer?.cancel();
    _liveRetryTimer?.cancel();
    _trackpadMoveTimer?.cancel();
    _scrollTimer?.cancel();
    _directMoveTimer?.cancel();
    _progressUiTimer?.cancel();
    _eventBatchTimer?.cancel();
    _eventSubscription?.cancel();
    _isUploading = false;
    _isLoadingFiles = false;
    _webrtcStatsTimer?.cancel();
    _webrtcStatsTimer = null;
    _frameGeneration++;
    _remoteScreenFrame.dispose();
    _clearRemoteCursor();
    _remoteCursor.dispose();
    _screenTransformation.dispose();
    _webrtcSession.onStateChanged = null;
    unawaited(_webrtcSession.close());
    // HydraRemoteClient.dispose() owns the one cancellation path for every
    // active transfer and keeps its HTTP client alive until DELETE is attempted.
    unawaited(_audioPlayback.stop());
    unawaited(_microphoneCapture.stop());
    final client = _client;
    if (client != null) unawaited(client.dispose());
    _url.dispose();
    _token.dispose();
    _clipboardText.dispose();
    _terminalCommand.dispose();
    _terminalMasterPassword.dispose();
    unawaited(HostPlatformBridge.setKeepScreenOn(false));
    super.dispose();
  }

  Future<void> _connect() async {
    if (_connectAttemptActive || _connecting || _connected) return;
    _manualDisconnecting = false;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _reconnectAttempts = 0;
    _liveRetryTimer?.cancel();
    _liveRetryTimer = null;
    final url = _url.text.trim();
    final token = _token.text.trim();
    if (url.isEmpty || token.isEmpty) {
      _toast('Введи адрес узла и секретный токен.');
      return;
    }

    // Set the guard before the first await: two rapid taps must not create
    // overlapping clients and independently request desktop capture.
    _connectAttemptActive = true;
    try {
      if (_filesHost != null && _filesHost != _hostOrigin(url)) {
        setState(() {
          _files = const [];
          _hasFileMetadata = false;
          _isLoadingFiles = true;
        });
      }
      await _saveHostUrl(
        url,
      ); // Persist the host address only; the secret token is never written.
      await _audioPlayback.stop();
      await _microphoneCapture.stop();
      await _webrtcSession.reset();
      setState(() {
        _connecting = true;
        _connected = false;
        _connectionError = null;
        _audioListening = false;
        _audioHostAllowed = false;
        _audioStatus = 'Ожидание разрешения со стороны HOST.';
        _microphoneRequested = false;
        _microphoneActive = false;
        _microphoneHostAllowed = false;
        _microphoneFramesInFlight = 0;
        _microphoneStatus = 'HOST не разрешил микрофонный канал.';
        _remoteScreenWidth = 0;
        _remoteScreenHeight = 0;
        _remoteScreenFrame.value = null;
        _webrtcNegotiating = false;
        _webrtcVideoReady = false;
        _activeCursorEmbedded = false;
        _webrtcStatus = 'JPEG-превью активно; автоматически подключаем LIVE…';
        _directAbsoluteInputUnavailable = false;
      });
      await _eventSubscription?.cancel();
      await _client?.dispose();
      _client = null;
      final client = widget.clientFactory?.call() ?? HydraRemoteClient();
      try {
        await client.connect(serverUrl: url, token: token);
        _client = client;
        await HostPlatformBridge.setKeepScreenOn(true);
        _eventSubscription = client.events.listen(_onServerEvent);
        if (mounted) {
          setState(() {
            _connected = true;
            _connectionError = null;
            _connectionExpanded = false;
            _events.insert(0, 'Подключение установлено: $url');
          });
        }
        // LIVE is the default transport. The HOST still controls screen-share
        // permission and KDE may ask the desktop owner to approve capture.
        unawaited(_requestLiveVideo());
        await _refreshFiles(silent: true);
        _toast('BLACK HYDRA подключена.');
      } on Object catch (error) {
        await client.dispose();
        if (mounted) {
          setState(() {
            _connected = false;
            // The connection card is the single source of truth for failed
            // attempts. A SnackBar here would duplicate the same diagnostic.
            _connectionError = 'Ошибка подключения: $error';
          });
        }
      } finally {
        if (mounted) setState(() => _connecting = false);
      }
    } finally {
      _connectAttemptActive = false;
      if (mounted && _connecting) {
        setState(() => _connecting = false);
      }
    }
  }


  void _scheduleReconnect() {
    if (!mounted ||
        _manualDisconnecting ||
        _connected ||
        _connecting ||
        _connectAttemptActive ||
        _reconnectInProgress ||
        _reconnectTimer != null ||
        _client == null) {
      return;
    }
    const delays = <int>[1, 2, 4, 8, 15, 30];
    final delaySeconds = delays[
      _reconnectAttempts.clamp(0, delays.length - 1)
    ];
    _reconnectAttempts++;
    _reconnectTimer = Timer(Duration(seconds: delaySeconds), () {
      _reconnectTimer = null;
      unawaited(_attemptReconnect());
    });
    _pendingEvents.add('Связь потеряна. Повторное подключение через $delaySeconds с…');
    _queueUiFlush();
  }

  Future<void> _attemptReconnect() async {
    final client = _client;
    if (!mounted ||
        _manualDisconnecting ||
        _connected ||
        _reconnectInProgress ||
        client == null) {
      return;
    }
    _reconnectInProgress = true;
    if (mounted) setState(() => _connecting = true);
    try {
      await _audioPlayback.stop();
      await _microphoneCapture.stop();
      await _webrtcSession.reset();
      await client.connect(
        serverUrl: _url.text.trim(),
        token: _token.text.trim(),
      );
      if (!mounted || !identical(client, _client) || !client.isConnected) {
        return;
      }
      await HostPlatformBridge.setKeepScreenOn(true);
      _reconnectAttempts = 0;
      if (mounted) {
        setState(() {
          _connected = true;
          _connecting = false;
          _connectionError = null;
          _audioListening = false;
          _audioHostAllowed = false;
          _audioStatus = 'Ожидание разрешения со стороны HOST.';
          _microphoneRequested = false;
          _microphoneActive = false;
          _microphoneHostAllowed = false;
          _microphoneFramesInFlight = 0;
          _remoteScreenWidth = 0;
          _remoteScreenHeight = 0;
          _remoteScreenFrame.value = null;
          _webrtcNegotiating = false;
          _webrtcVideoReady = false;
          _activeCursorEmbedded = false;
          _webrtcStatus = 'Связь восстановлена; запускаем LIVE…';
          _directAbsoluteInputUnavailable = false;
          _events.insert(0, 'Соединение с BLACK HYDRA восстановлено.');
        });
      }
      unawaited(_requestLiveVideo());
      await _refreshFiles(silent: true);
      _toast('Связь восстановлена. LIVE запускается автоматически.');
    } on Object catch (error) {
      if (mounted) {
        _pendingEvents.add('Повторное подключение не удалось: $error');
        _queueUiFlush();
      }
    } finally {
      _reconnectInProgress = false;
      if (mounted) setState(() => _connecting = false);
      if (mounted && !_connected && !_manualDisconnecting) {
        _scheduleReconnect();
      }
    }
  }

  void _scheduleLiveRetry() {
    if (!mounted ||
        !_connected ||
        _webrtcNegotiating ||
        _webrtcVideoReady ||
        _liveRetryTimer != null ||
        _liveRetryInProgress ||
        _cursorModeSwitchInProgress) {
      return;
    }
    const delays = <int>[2, 4, 8, 15, 30];
    final delaySeconds = delays[
      _liveRetryAttempts.clamp(0, delays.length - 1)
    ];
    _liveRetryAttempts++;
    _liveRetryTimer = Timer(Duration(seconds: delaySeconds), () {
      _liveRetryTimer = null;
      if (!mounted ||
          !_connected ||
          _webrtcNegotiating ||
          _webrtcVideoReady ||
          _liveRetryInProgress ||
          _cursorModeSwitchInProgress) {
        return;
      }
      _liveRetryInProgress = true;
      unawaited(() async {
        try {
          try {
            await _webrtcSession.reset();
          } on Object {
            // A peer may already have completed its close sequence.
          }
        } finally {
          // Ignore the terminal callback generated by this intentional reset.
          _liveRetryInProgress = false;
        }
        if (mounted &&
            _connected &&
            !_webrtcNegotiating &&
            !_webrtcVideoReady &&
            !_cursorModeSwitchInProgress) {
          unawaited(_requestLiveVideo());
        }
      }());
    });
  }

  Future<void> _disconnect() async {
    _manualDisconnecting = true;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _liveRetryTimer?.cancel();
    _liveRetryTimer = null;
    final client = _client;
    for (final modifier in _latchedModifiers.toList()) {
      try {
        await client?.sendKey(_remoteKeyAlias(modifier), false);
      } on Object {
        // The socket may already have been dropped by the peer.
      }
    }
    _latchedModifiers.clear();
    try {
      await client?.send(<String, Object?>{'type': 'webrtc_stop'});
    } on Object {
      // A closed socket already releases the host peer in its onDone handler.
    }
    await _webrtcSession.reset();
    if (_audioListening) {
      try {
        await client?.send(<String, Object?>{
          'type': 'audio_subscribe',
          'enabled': false,
        });
      } on Object {
        // Socket may already be closed.
      }
    }
    if (_microphoneRequested || _microphoneActive) {
      try {
        await client?.send(<String, Object?>{
          'type': 'audio_mic_subscribe',
          'enabled': false,
        });
      } on Object {
        // Socket may already be closed.
      }
    }
    await _microphoneCapture.stop();
    _microphoneFramesInFlight = 0;
    await _audioPlayback.stop();
    _remoteScreenWidth = 0;
    _remoteScreenHeight = 0;
    _remoteScreenFrame.value = null;
    _pointerDown.clear();
    _pointerLast.clear();
    _pointerCount = 0;
    _maxPointerTravel = 0;
    _pendingScrollDelta = 0;
    _scrollTimer?.cancel();
    _scrollTimer = null;
    _directMoveTimer?.cancel();
    _directMoveTimer = null;
    _pendingDirectPoint = null;
    _pendingDirectSurfaceSize = null;
    _pendingMouseDx = 0;
    _pendingMouseDy = 0;
    _pendingTrackpadSurfaceSize = null;
    _trackpadMoveTimer?.cancel();
    _trackpadMoveTimer = null;
    await _eventSubscription?.cancel();
    _eventSubscription = null;
    await client?.dispose();
    await HostPlatformBridge.setKeepScreenOn(false);
    _client = null;
    if (mounted)
      setState(() {
        _connected = false;
        _telemetry = const {};
        _webrtcNegotiating = false;
        _webrtcVideoReady = false;
        _activeCursorEmbedded = false;
        _webrtcStatus = 'Видеопоток остановлен.';
        _audioListening = false;
        _audioHostAllowed = false;
        _audioStatus = 'Соединение закрыто.';
        _microphoneRequested = false;
        _microphoneActive = false;
        _microphoneHostAllowed = false;
        _microphoneStatus = 'Соединение закрыто.';
      });
    _toast('Соединение закрыто.');
  }

  String _remoteKeyAlias(String key) => switch (key) {
    'Caps' => 'CapsLock',
    'Ctrl' => 'Ctrl',
    'Win' => 'Win',
    'Num' => 'NumLock',
    'Del' => 'Delete',
    '↵' => 'Enter',
    'PrtSc' => 'PrintScreen',
    'Ins' => 'Insert',
    'PgUp' => 'PageUp',
    'PgDn' => 'PageDown',
    '⌫' => 'Backspace',
    '↑' => 'ArrowUp',
    '↓' => 'ArrowDown',
    '←' => 'ArrowLeft',
    '→' => 'ArrowRight',
    _ => key,
  };

  void _queueUiFlush() {
    if (_eventBatchTimer?.isActive == true) return;
    _eventBatchTimer = Timer(
      const Duration(milliseconds: 120),
      _flushPendingUi,
    );
  }

  void _flushPendingUi() {
    _eventBatchTimer = null;
    if (!mounted) return;
    if (_pendingEvents.isEmpty &&
        _pendingTerminalLines.isEmpty &&
        _pendingTelemetry == null)
      return;
    setState(() {
      if (_pendingTelemetry != null) {
        _telemetry = _pendingTelemetry!;
        _audioHostAllowed = _telemetry['systemAudioAllowed'] == true;
        _microphoneHostAllowed = _telemetry['remoteMicrophoneAllowed'] == true;
        if (!_audioListening && !_audioStartInProgress) {
          _audioStatus = _audioHostAllowed
              ? 'HOST разрешил передачу; ожидаем автоматическое подключение звука.'
              : 'Ожидание разрешения со стороны HOST.';
        }
        if (!_microphoneRequested && !_microphoneActive) {
          _microphoneStatus = _microphoneHostAllowed
              ? 'HOST разрешил микрофон. Можно включить отправку.'
              : 'HOST не разрешил микрофонный канал.';
        }
        _pendingTelemetry = null;
      }
      if (_pendingTerminalLines.isNotEmpty) {
        _terminalHistory.addAll(_pendingTerminalLines);
        _pendingTerminalLines.clear();
        if (_terminalHistory.length > 500)
          _terminalHistory.removeRange(0, _terminalHistory.length - 500);
      }
      if (_pendingEvents.isNotEmpty) {
        _events.insertAll(0, _pendingEvents.reversed);
        _pendingEvents.clear();
        if (_events.length > 80) _events.removeRange(80, _events.length);
      }
    });
  }

  void _startWebRtcStatsPolling() {
    _webrtcStatsTimer ??= Timer.periodic(
      const Duration(seconds: 1),
      (_) => unawaited(_updateWebRtcStats()),
    );
    unawaited(_updateWebRtcStats());
  }

  void _stopWebRtcStatsPolling() {
    _webrtcStatsTimer?.cancel();
    _webrtcStatsTimer = null;
    _lastDecodedFrames = null;
    _lastDecodedFramesAt = null;
    if (mounted && _webrtcStatsLine.isNotEmpty) {
      setState(() => _webrtcStatsLine = '');
    }
  }

  double? _statsNumber(Map<String, dynamic> values, String key) {
    final value = values[key];
    if (value is num) return value.toDouble();
    if (value is String) return double.tryParse(value);
    return null;
  }

  bool _statsTrue(Object? value) =>
      value == true || value == 1 || value?.toString() == 'true';

  Future<void> _updateWebRtcStats() async {
    if (!mounted || !_webrtcVideoReady || _webrtcStatsUpdating) return;
    _webrtcStatsUpdating = true;
    try {
      final reports = await _webrtcSession.getStatsSnapshot();
      if (!mounted || !_webrtcVideoReady) return;

      Map<String, dynamic>? videoValues;
      for (final report in reports) {
        if (report['type'] != 'inbound-rtp') continue;
        final rawValues = report['values'];
        if (rawValues is! Map) continue;
        final values = Map<String, dynamic>.from(rawValues);
        final kind = (values['kind'] ?? values['mediaType'] ?? '').toString();
        if (kind == 'video' || values.containsKey('framesDecoded')) {
          videoValues = values;
          break;
        }
      }
      if (videoValues == null) {
        if (_webrtcStatsLine != 'WebRTC подключён · статистика недоступна') {
          setState(
            () => _webrtcStatsLine = 'WebRTC подключён · статистика недоступна',
          );
        }
        return;
      }

      final now = DateTime.now();
      final frames = _statsNumber(videoValues, 'framesDecoded')?.round();
      final reportedFps = _statsNumber(videoValues, 'framesPerSecond');
      double? calculatedFps;
      if (frames != null &&
          _lastDecodedFrames != null &&
          _lastDecodedFramesAt != null) {
        final elapsedMs = now.difference(_lastDecodedFramesAt!).inMilliseconds;
        final delta = frames - _lastDecodedFrames!;
        if (elapsedMs > 0 && delta >= 0) {
          calculatedFps = delta * 1000 / elapsedMs;
        }
      }
      if (frames != null) {
        _lastDecodedFrames = frames;
        _lastDecodedFramesAt = now;
      }

      final fps = reportedFps ?? calculatedFps;
      final width = _statsNumber(videoValues, 'frameWidth')?.round();
      final height = _statsNumber(videoValues, 'frameHeight')?.round();
      final jitterSeconds = _statsNumber(videoValues, 'jitter');
      final jitterMs = jitterSeconds == null ? null : jitterSeconds * 1000;
      final jitterDelay = _statsNumber(videoValues, 'jitterBufferDelay');
      final jitterCount = _statsNumber(videoValues, 'jitterBufferEmittedCount');
      final jitterBufferMs =
          jitterDelay != null && jitterCount != null && jitterCount > 0
          ? jitterDelay / jitterCount * 1000
          : null;
      final totalDecodeTime = _statsNumber(videoValues, 'totalDecodeTime');
      final decodeMs = totalDecodeTime != null && frames != null && frames > 0
          ? totalDecodeTime / frames * 1000
          : null;
      final framesDropped = _statsNumber(videoValues, 'framesDropped')?.round();
      final packetsLost = _statsNumber(videoValues, 'packetsLost');
      final packetsReceived = _statsNumber(videoValues, 'packetsReceived');
      final totalPackets = (packetsLost ?? 0) + (packetsReceived ?? 0);
      final lossPercent = totalPackets > 0
          ? (packetsLost ?? 0) / totalPackets * 100
          : null;

      double? rttMs;
      for (final report in reports) {
        if (report['type'] != 'candidate-pair') continue;
        final rawValues = report['values'];
        if (rawValues is! Map) continue;
        final values = Map<String, dynamic>.from(rawValues);
        final nominated = _statsTrue(values['nominated']);
        final state = values['state']?.toString();
        if (state == 'succeeded' && (nominated || rttMs == null)) {
          final seconds = _statsNumber(values, 'currentRoundTripTime');
          if (seconds != null) rttMs = seconds * 1000;
          if (nominated && rttMs != null) break;
        }
      }

      final parts = <String>[];
      if (fps != null) parts.add('${fps.toStringAsFixed(0)} FPS');
      if (decodeMs != null)
        parts.add('decode ${decodeMs.toStringAsFixed(1)} мс/кадр');
      if (framesDropped != null && framesDropped > 0) {
        parts.add('пропуски $framesDropped');
      }
      if (width != null && height != null) parts.add('$width×$height');
      if (rttMs != null) parts.add('RTT ${rttMs.toStringAsFixed(0)} мс');
      if (jitterMs != null)
        parts.add('jitter ${jitterMs.toStringAsFixed(1)} мс');
      if (jitterBufferMs != null) {
        parts.add('буфер ${jitterBufferMs.toStringAsFixed(0)} мс');
      }
      if (lossPercent != null && lossPercent > 0) {
        parts.add('потери ${lossPercent.toStringAsFixed(1)}%');
      }
      final line = parts.isEmpty
          ? 'WebRTC · получены кадры: ${frames ?? 0}'
          : parts.join('  ·  ');
      if (line != _webrtcStatsLine && mounted) {
        setState(() => _webrtcStatsLine = line);
      }
    } on Object {
      // A transient stats failure must not interrupt the video session.
    } finally {
      _webrtcStatsUpdating = false;
    }
  }

  Future<void> _requestLiveVideo() async {
    final client = _client;
    if (client == null ||
        !_connected ||
        _webrtcNegotiating ||
        _webrtcVideoReady) {
      return;
    }
    _liveRetryTimer?.cancel();
    _liveRetryTimer = null;
    setState(() {
      _webrtcNegotiating = true;
      _activeCursorEmbedded = false;
      _webrtcStatus = 'Запрашиваем WebRTC-видео у HOST…';
    });
    try {
      _clearRemoteCursor();
      await client.send(<String, Object?>{
        'type': 'webrtc_start',
        'preset': _streamProfile.wireValue,
        'cursorMode': _trackpadEnabled ? 'metadata' : 'hidden',
      });
    } on Object catch (error) {
      if (mounted) {
        setState(() {
          _webrtcNegotiating = false;
          _activeCursorEmbedded = false;
          _webrtcStatus = 'Не удалось запросить видеопоток: $error';
        });
      }
      _scheduleLiveRetry();
    }
  }

  Future<void> _acceptLiveVideoOffer(Map<String, dynamic> event) async {
    final client = _client;
    final offer = event['sdp']?.toString() ?? '';
    if (client == null || !_connected || offer.isEmpty) return;
    try {
      await _webrtcSession.reset();
      final answer = await _webrtcSession.acceptOfferAndCreateAnswer(
        offer,
        captureMicrophone: false,
        iceServers: HydraWebRtcSession.defaultIceServers,
      );
      if (!mounted || !identical(client, _client) || !client.isConnected) {
        await _webrtcSession.reset();
        return;
      }
      await client.send(<String, Object?>{
        'type': 'webrtc_answer',
        'sdp': answer,
      });
      await _webrtcSession.markLocalDescriptionSignaled();
      if (mounted) {
        setState(() {
          _webrtcNegotiating = false;
          _webrtcStatus =
              'SDP отправлен; ICE-кандидаты передаются по мере готовности…';
        });
      }
    } on Object catch (error) {
      await _webrtcSession.reset();
      if (mounted) {
        setState(() {
          _webrtcNegotiating = false;
          _webrtcVideoReady = false;
          _webrtcStatus = 'WebRTC не запустился: $error';
        });
        _pendingEvents.add('WebRTC: $error');
        _queueUiFlush();
      }
      try {
        await client.send(<String, Object?>{'type': 'webrtc_stop'});
      } on Object {
        // Socket may have been closed during negotiation.
      }
      _scheduleLiveRetry();
    }
  }

  void _onServerEvent(Map<String, dynamic> event) {
    if (!mounted) return;
    final type = event['type']?.toString() ?? 'event';
    if (type == 'webrtc_offer') {
      final offeredCursorMode = event['cursorMode']?.toString();
      setState(() {
        // Use the effective mode acknowledged by HOST, not only the requested
        // setting. This also handles a deliberate HOST-side environment override.
        if (offeredCursorMode == 'embedded' ||
            offeredCursorMode == 'metadata' ||
            offeredCursorMode == 'hidden') {
          _activeCursorEmbedded = offeredCursorMode == 'embedded';
        }
        _webrtcNegotiating = true;
        _webrtcStatus =
            event['message']?.toString() ?? 'Получен SDP offer от HOST.';
      });
      unawaited(_acceptLiveVideoOffer(event));
      return;
    }
    if (type == 'error' &&
        (event['event']?.toString().startsWith('webrtc_') ?? false)) {
      if (mounted) {
        setState(() {
          _webrtcNegotiating = false;
          _webrtcVideoReady = false;
          _activeCursorEmbedded = false;
          _webrtcStatus = event['message']?.toString() ?? 'Ошибка WebRTC.';
        });
      }
      _scheduleLiveRetry();
      return;
    }
    if (type == 'webrtc_ice_candidate') {
      final rawCandidate = event['candidate'];
      if (rawCandidate is Map) {
        unawaited(
          _webrtcSession
              .addRemoteIceCandidate(Map<String, dynamic>.from(rawCandidate))
              .catchError((Object error) {
                if (mounted) {
                  setState(
                    () => _webrtcStatus = 'Ошибка ICE candidate: $error',
                  );
                }
              }),
        );
      }
      return;
    }
    if (type == 'cursor') {
      unawaited(_applyRemoteCursorEvent(event));
      return;
    }
    if (type == 'webrtc_status') {
      final state = event['state']?.toString() ?? 'status';
      final terminalState =
          state == 'capture_failed' ||
          state.toLowerCase().contains('failed') ||
          state.toLowerCase().contains('closed');
      if (mounted) {
        setState(() {
          _webrtcStatus = event['message']?.toString() ?? state;
          if (state == 'stopped' ||
              state == 'capture_failed' ||
              state.toLowerCase().contains('failed') ||
              state.toLowerCase().contains('closed')) {
            _webrtcNegotiating = false;
            _webrtcVideoReady = false;
            _activeCursorEmbedded = false;
            _clearRemoteCursor();
          }
        });
      }
      if (terminalState) _scheduleLiveRetry();
      return;
    }
    if (type == 'direct_input_status' ||
        (type == 'error' && event['event'] == 'mouse_move_absolute')) {
      final firstFailure = !_directAbsoluteInputUnavailable;
      _directAbsoluteInputUnavailable = true;
      final message = event['message']?.toString() ?? 'Direct absolute input недоступен.';
      if (firstFailure) {
        _pendingEvents.add('Direct absolute: $message');
        _queueUiFlush();
        _toast(_remoteRelativePointerAvailable
            ? 'Direct: абсолютный ввод недоступен; использую относительную EIS-мышь.'
            : (_remoteTouchInputAvailable
                ? 'Direct: абсолютный указатель недоступен; использую EIS Touch.'
                : 'Direct: $message'));
      }
      return;
    }
    if (type == 'ack' && event['event'] == 'gesture' && event['accepted'] == false) {
      final note = event['note']?.toString() ?? 'HOST отклонил touch-жест.';
      if (mounted) _toast('Direct Touch: $note');
      return;
    }
    if (type == 'telemetry') {
      final nextAudioPermission = event['systemAudioAllowed'] == true;
      final audioPermissionChanged = nextAudioPermission != _audioHostAllowed;
      _audioHostAllowed = nextAudioPermission;
      if (audioPermissionChanged && Platform.isAndroid && _connected) {
        if (nextAudioPermission) {
          _audioStatus = 'HOST разрешил звук; подключаем аудиопоток…';
          unawaited(_setAudioListening(true));
        } else {
          _audioGeneration++;
          _audioListening = false;
          unawaited(_audioPlayback.stop());
          _audioStatus = 'HOST отключил передачу системного звука.';
        }
      }
      final capabilities = (event['remoteDesktopInputCapabilities'] as num?)?.toInt() ?? 0;
      final inputActive = event['remoteDesktopInputActive'] == true;
      _remoteEisSupported = event['remoteDesktopInputSupported'] == true;
      _remoteEisActive = inputActive;
      _remoteTouchInputAvailable = inputActive && (capabilities & 4) != 0;
      _remoteRelativePointerAvailable = inputActive && (capabilities & 128) != 0;
      _remoteButtonInputAvailable = inputActive && (capabilities & 32) != 0;
      _directAbsoluteInputUnavailable = _remoteEisSupported
          ? (!inputActive || (capabilities & 64) == 0)
          : false;
      _pendingTelemetry = event;
      _queueUiFlush();
      return;
    }
    if (type == 'audio_mic_permission') {
      final allowed = event['allowed'] == true;
      if (mounted) {
        setState(() {
          _microphoneHostAllowed = allowed;
          if (!allowed) {
            _microphoneRequested = false;
            _microphoneActive = false;
            _microphoneFramesInFlight = 0;
            _microphoneStatus = 'HOST отозвал разрешение на микрофон.';
          } else if (!_microphoneRequested && !_microphoneActive) {
            _microphoneStatus =
                'HOST разрешил микрофон. Можно включить отправку.';
          }
        });
      }
      if (!allowed) {
        _microphoneFramesInFlight = 0;
        unawaited(_microphoneCapture.stop());
      }
      return;
    }
    if (type == 'audio_mic_ack') {
      if (_microphoneFramesInFlight > 0) _microphoneFramesInFlight--;
      if (event['accepted'] == false && mounted && _microphoneActive) {
        _microphoneStatus = 'Сеть или PipeWire не успевает: часть микрофонных кадров пропущена.';
        _queueUiFlush();
      }
      return;
    }
    if (type == 'audio_mic_status') {
      final enabled = event['enabled'] == true;
      final message = event['message']?.toString();
      if (!enabled) {
        _microphoneRequested = false;
        _microphoneActive = false;
        _microphoneFramesInFlight = 0;
        if (mounted) {
          setState(() {
            _microphoneHostAllowed = event['allowed'] == true;
            _microphoneStatus = message?.isNotEmpty == true
                ? message!
                : 'Отправка микрофона выключена.';
          });
        }
        unawaited(_microphoneCapture.stop());
      } else {
        _microphoneHostAllowed = event['allowed'] == true;
        final client = _client;
        if (client != null && _microphoneRequested && !_microphoneActive) {
          unawaited(_activateMicrophoneCapture(client));
        } else if (!_microphoneRequested) {
          unawaited(
            client?.send(<String, Object?>{
              'type': 'audio_mic_subscribe',
              'enabled': false,
            }),
          );
        }
      }
      return;
    }
    if (type == 'audio_pcm') {
      final bytes = event['bytes'];
      if (_audioListening && Platform.isAndroid && bytes is Uint8List) {
        final audioClient = _client;
        unawaited(
          _audioPlayback
              .write(bytes)
              .then((_) async {
                // One ACK per accepted PCM frame forms a small credit window on the
                // HOST and prevents the mobile WebSocket send queue from growing.
                if (!mounted ||
                    !_audioListening ||
                    audioClient == null ||
                    !identical(audioClient, _client)) {
                  return;
                }
                await audioClient.send(<String, Object?>{'type': 'audio_ack'});
              })
              .catchError((Object error) {
                if (!mounted) return;
                _audioGeneration++;
                setState(() {
                  _audioListening = false;
                  _audioStatus = 'Ошибка воспроизведения: $error';
                });
                unawaited(_audioPlayback.stop());
                final client = _client;
                if (client != null) {
                  unawaited(
                    client
                        .send(<String, Object?>{
                          'type': 'audio_subscribe',
                          'enabled': false,
                        })
                        .catchError((Object _) {}),
                  );
                }
              }),
        );
      }
      return;
    }
    if (type == 'audio_permission') {
      final allowed = event['allowed'] == true;
      if (mounted) {
        setState(() {
          _audioHostAllowed = allowed;
          if (!allowed) {
            _audioGeneration++;
            _audioListening = false;
            _audioStatus = 'HOST отключил передачу системного звука.';
          } else {
            _audioStatus = 'HOST разрешил передачу; подключаем аудиопоток…';
          }
        });
      }
      if (allowed && Platform.isAndroid && _connected) {
        unawaited(_setAudioListening(true));
      } else if (!allowed) {
        _audioGeneration++;
        _audioListening = false;
        unawaited(_audioPlayback.stop());
      }
      return;
    }
    if (type == 'audio_status') {
      final enabled = event['enabled'] == true;
      if (!enabled) _audioGeneration++;
      if (mounted) {
        setState(() {
          _audioHostAllowed = event['allowed'] == true;
          _audioListening = enabled && _audioListening;
          final audioSource = event['source']?.toString();
          _audioStatus =
              event['message']?.toString() ??
              (enabled
                  ? (audioSource == null || audioSource.isEmpty
                        ? 'Системный звук передаётся.'
                        : 'Системный звук передаётся ($audioSource).')
                  : 'Передача системного звука выключена.');
        });
      }
      if (!enabled) unawaited(_audioPlayback.stop());
      return;
    }
    if (type == 'frame') {
      final generation = ++_frameGeneration;
      final bytes = event['bytes'];
      if (bytes is Uint8List) {
        // Both the compact preview and the pushed fullscreen route listen to
        // one notifier, so the latter never freezes on its initial frame.
        if (!mounted || generation != _frameGeneration) return;
        _remoteScreenWidth =
            (event['width'] as num?)?.toInt() ?? _remoteScreenWidth;
        _remoteScreenHeight =
            (event['height'] as num?)?.toInt() ?? _remoteScreenHeight;
        _remoteScreenFrame.value = bytes;
        return;
      }
      // Compatibility fallback for older hosts that still send base64-only frames.
      final b64 = event['data']?.toString();
      if (b64 == null || b64.isEmpty) return;
      unawaited(() async {
        try {
          final decoded = await Isolate.run<Uint8List>(() => base64Decode(b64));
          if (!mounted || generation != _frameGeneration) return;
          _remoteScreenWidth =
              (event['width'] as num?)?.toInt() ?? _remoteScreenWidth;
          _remoteScreenHeight =
              (event['height'] as num?)?.toInt() ?? _remoteScreenHeight;
          _remoteScreenFrame.value = decoded;
        } on Object catch (error) {
          if (mounted) {
            _pendingEvents.add('Ошибка декодирования кадра: $error');
            _queueUiFlush();
          }
        }
      }());
      return;
    }
    final message = event['message']?.toString();
    if (type == 'terminal_output') {
      final stream = event['stream']?.toString() ?? 'stdout';
      final text = event['text']?.toString() ?? '';
      if (text.isNotEmpty) {
        _pendingTerminalLines.add('[$stream] $text');
        if (_pendingTerminalLines.length > 100)
          _pendingTerminalLines.removeRange(
            0,
            _pendingTerminalLines.length - 100,
          );
        _queueUiFlush();
      }
      return;
    }
    if (type == 'terminal_complete') {
      _pendingTerminalLines.add(
        '[system] ${event['message']?.toString() ?? 'Терминальная команда завершена.'}',
      );
      _queueUiFlush();
      return;
    }
    final line = message == null || message.isEmpty ? type : '$type: $message';
    _pendingEvents.add(
      '${DateTime.now().toLocal().toString().substring(11, 19)}  $line',
    );
    if (_pendingEvents.length > 80)
      _pendingEvents.removeRange(0, _pendingEvents.length - 80);
    if (type == 'connection_closed' || type == 'connection_error') {
      _connected = false;
      _audioListening = false;
      _audioStatus = 'Соединение закрыто; аудио остановлено.';
      _microphoneRequested = false;
      _microphoneActive = false;
      _microphoneFramesInFlight = 0;
      _microphoneStatus = 'Соединение закрыто; микрофон остановлен.';
      unawaited(_audioPlayback.stop());
      unawaited(_microphoneCapture.stop());
      _remoteScreenWidth = 0;
      _remoteScreenHeight = 0;
      _remoteScreenFrame.value = null;
      _clearRemoteCursor();
      _webrtcNegotiating = false;
      _webrtcVideoReady = false;
      _webrtcStatus = 'Соединение закрыто.';
      unawaited(_webrtcSession.reset());
      _scheduleReconnect();
    }
    _queueUiFlush();
  }

  Future<void> _setAudioListening(bool enabled) async {
    final client = _client;
    if (client == null || !_connected) {
      _toast('Сначала подключись к узлу.');
      return;
    }
    if (!Platform.isAndroid) {
      _toast(
        'Воспроизведение собственного аудиопотока пока доступно на Android CLIENT.',
      );
      return;
    }

    if (enabled) {
      // Telemetry and audio_permission can arrive back-to-back. Keep one
      // native AudioTrack and one WSS subscription, even if both request
      // automatic playback at the same time.
      if (_audioListening || _audioStartInProgress) return;
      _audioStartInProgress = true;
      final generation = ++_audioGeneration;
      if (mounted) {
        setState(() => _audioStatus = 'Подключаем системный звук…');
      }
      try {
        await _audioPlayback.start(volume: _audioVolume);
        if (!mounted ||
            generation != _audioGeneration ||
            !identical(client, _client) ||
            !_connected) {
          await _audioPlayback.stop();
          return;
        }
        setState(() {
          _audioListening = true;
          _audioStatus = 'Звук запущен на Android; ожидаем PCM от HOST…';
        });
        await client.send(<String, Object?>{
          'type': 'audio_subscribe',
          'enabled': true,
        });
      } on Object catch (error) {
        await _audioPlayback.stop();
        if (mounted && generation == _audioGeneration) {
          setState(() {
            _audioListening = false;
            _audioStatus = 'Не удалось включить звук: $error';
          });
        }
        _toast('Не удалось включить звук: $error');
      } finally {
        _audioStartInProgress = false;
      }
      return;
    }

    // A user/offline stop invalidates an AudioTrack start that is still in
    // flight, so it cannot re-enable playback after the user switched it off.
    _audioGeneration++;
    setState(() {
      _audioListening = false;
      _audioStatus = 'Останавливаем прослушивание…';
    });
    try {
      await client.send(<String, Object?>{
        'type': 'audio_subscribe',
        'enabled': false,
      });
    } on Object {
      // Audio output is stopped locally even if the socket has gone away.
    }
    await _audioPlayback.stop();
    if (mounted) setState(() => _audioStatus = 'Прослушивание выключено.');
  }

  Future<void> _setMicrophoneSending(bool enabled) async {
    final client = _client;
    if (client == null || !_connected) {
      _toast('Сначала подключись к узлу.');
      return;
    }
    if (!Platform.isAndroid) {
      _toast(
        'Передача микрофона собственного аудиоканала доступна на Android CLIENT.',
      );
      return;
    }
    if (enabled && !_microphoneHostAllowed) {
      _toast('Сначала владелец HOST должен разрешить микрофонный канал.');
      return;
    }

    if (enabled) {
      setState(() {
        _microphoneRequested = true;
        _microphoneActive = false;
        _microphoneFramesInFlight = 0;
        _microphoneStatus = 'Запрашиваем разрешение HOST…';
      });
      try {
        await client.send(<String, Object?>{
          'type': 'audio_mic_subscribe',
          'enabled': true,
        });
      } on Object catch (error) {
        if (mounted) {
          setState(() {
            _microphoneRequested = false;
            _microphoneStatus = 'Не удалось запросить микрофон: $error';
          });
        }
        _toast('Не удалось запросить микрофон: $error');
      }
      return;
    }

    setState(() {
      _microphoneRequested = false;
      _microphoneActive = false;
      _microphoneFramesInFlight = 0;
      _microphoneStatus = 'Останавливаем микрофон…';
    });
    try {
      await client.send(<String, Object?>{
        'type': 'audio_mic_subscribe',
        'enabled': false,
      });
    } on Object {
      // The local capture is stopped even if the host is already disconnected.
    }
    await _microphoneCapture.stop();
    if (mounted) setState(() => _microphoneStatus = 'Микрофон выключен.');
  }

  Future<void> _activateMicrophoneCapture(RemoteToolsClient client) async {
    if (_microphoneCapture.isStarted || _microphoneCapture.isStarting) return;
    try {
      await _microphoneCapture.start(
        onFrame: (frame) {
          if (!mounted ||
              !_microphoneRequested ||
              !_microphoneCapture.isStarted ||
              !identical(client, _client) ||
              !_connected) {
            return;
          }
          // Match the HOST's bounded eight-frame credit window. A delayed ACK
          // causes the newest capture frame to be dropped rather than queued.
          if (_microphoneFramesInFlight >= 8) return;
          _microphoneFramesInFlight++;
          unawaited(
            client.sendAudioFrame(frame).catchError((Object error) {
              if (_microphoneFramesInFlight > 0) _microphoneFramesInFlight--;
              if (mounted && identical(client, _client)) {
                _handleMicrophoneCaptureError(
                  client,
                  'Ошибка отправки микрофона: $error',
                );
              }
            }),
          );
        },
        onError: (message) {
          if (mounted && identical(client, _client)) {
            _handleMicrophoneCaptureError(client, message);
          }
        },
      );
      if (!mounted ||
          !identical(client, _client) ||
          !_microphoneRequested ||
          !_connected) {
        await _microphoneCapture.stop();
        return;
      }
      setState(() {
        _microphoneActive = true;
        _microphoneStatus = 'Микрофон передаётся на Linux HOST (48 кГц, mono).';
      });
    } on Object catch (error) {
      _handleMicrophoneCaptureError(
        client,
        'Не удалось запустить микрофон Android: $error',
      );
    }
  }

  void _handleMicrophoneCaptureError(RemoteToolsClient client, String message) {
    if (!identical(client, _client)) return;
    _microphoneRequested = false;
    _microphoneActive = false;
    _microphoneFramesInFlight = 0;
    if (mounted) {
      setState(() => _microphoneStatus = message);
    }
    unawaited(_microphoneCapture.stop());
    unawaited(
      client
          .send(<String, Object?>{
            'type': 'audio_mic_subscribe',
            'enabled': false,
          })
          .catchError((Object _) {}),
    );
  }

  void _setAudioVolume(double volume) {
    setState(() => _audioVolume = volume);
    unawaited(_audioPlayback.setVolume(volume).catchError((Object _) {}));
  }

  Future<void> _runMacro(String action, String label) async {
    final client = _client;
    if (client == null) return _toast('Сначала подключись к хосту.');
    setState(() => _busy = true);
    try {
      final result = await client.runMacro(action);
      _toast(
        result['message']?.toString() ??
            (result['ok'] == true
                ? '$label выполнено.'
                : '$label не выполнено.'),
      );
    } on Object catch (error) {
      _toast('$label: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _sendClipboard() async {
    final client = _client;
    if (client == null) return _toast('Сначала подключись к хосту.');
    try {
      await client.setRemoteClipboard(_clipboardText.text);
      _toast('Текст отправлен в буфер обмена хоста.');
    } on Object catch (error) {
      _toast('Ошибка отправки буфера: $error');
    }
  }

  Future<void> _readClipboard() async {
    final client = _client;
    if (client == null) return _toast('Сначала подключись к хосту.');
    try {
      final text = await client.getRemoteClipboard();
      await Clipboard.setData(ClipboardData(text: text));
      if (mounted) setState(() => _clipboardText.text = text);
      _toast('Буфер хоста скопирован на это устройство.');
    } on Object catch (error) {
      _toast('Ошибка чтения буфера: $error');
    }
  }

  Future<bool> _refreshFiles({bool silent = false}) async {
    final client = _client;
    if (client == null) return false;
    final pendingRefresh = _fileRefreshFuture;
    if (pendingRefresh != null && identical(_fileRefreshOwner, client)) {
      return pendingRefresh;
    }
    if (pendingRefresh != null) await pendingRefresh;
    if (!mounted || !identical(client, _client)) return false;

    late final Future<bool> refresh;
    refresh = () async {
      // Do not race the startup URL/cache read: the cache is only a placeholder,
      // and the live server list must always become the authoritative state.
      await _cacheLoadFuture;
      if (!mounted || !identical(client, _client)) return false;
      setState(() => _isLoadingFiles = true);
      var loaded = false;
      try {
        final files = await client.listFiles();
        if (mounted && identical(client, _client)) {
          setState(() {
            _files = files;
            _hasFileMetadata = true;
            _filesHost = _hostOrigin(_url.text);
          });
          loaded = true;
          await _saveFilesCache(files);
        }
      } on Object catch (error) {
        if (!silent && mounted)
          _toast('Не удалось получить список файлов: $error');
      } finally {
        if (mounted) setState(() => _isLoadingFiles = false);
      }
      return loaded;
    }();
    _fileRefreshOwner = client;
    _fileRefreshFuture = refresh;
    try {
      return await refresh;
    } finally {
      if (identical(_fileRefreshFuture, refresh)) {
        _fileRefreshFuture = null;
        _fileRefreshOwner = null;
      }
    }
  }

  void _updateTransferProgress(HydraFileTransferProgress progress) {
    if (!mounted) return;
    _pendingTransferProgress = progress;
    // File streams can produce hundreds of thousands of 64 KiB events for a
    // multi-gigabyte transfer. Rebuild the UI at most four times per second.
    if (_progressUiTimer?.isActive == true) return;
    _progressUiTimer = Timer(const Duration(milliseconds: 250), () {
      if (!mounted) return;
      final latest = _pendingTransferProgress;
      if (latest != null) setState(() => _transferProgress = latest);
      _pendingTransferProgress = null;
    });
  }

  void _updateTransferStatus(String status) {
    if (!mounted || status == _transferStatus) return;
    setState(() => _transferStatus = status);
  }

  String _formatTransferBytes(int bytes) {
    const units = <String>['Б', 'КиБ', 'МиБ', 'ГиБ', 'ТиБ'];
    var value = bytes.toDouble();
    var unit = 0;
    while (value >= 1024 && unit < units.length - 1) {
      value /= 1024;
      unit++;
    }
    return '${value.toStringAsFixed(unit == 0 ? 0 : 2)} ${units[unit]}';
  }

  Future<void> _uploadFile() async {
    final client = _client;
    if (client == null) return _toast('Сначала подключись к хосту.');
    if (_isUploading || _busy) return;
    if (mounted) setState(() => _isUploading = true);

    late String localPath;
    String? uploadName;
    int? pickerReportedSize;
    var pickedMobileFile = false;
    var pickedFileCanBeCleared = false;
    try {
      if (Platform.isAndroid || Platform.isIOS) {
        final picked = await HostPlatformBridge.pickUploadFile();
        if (picked == null) return;
        localPath = picked.path;
        uploadName = picked.name;
        pickerReportedSize = picked.size;
        pickedMobileFile = true;
        // The original document remains in SAF/iCloud Files; the private
        // staging copy is disposable after success, cancellation or error.
        pickedFileCanBeCleared = true;
        if (!mounted || !identical(client, _client)) return;
      } else {
        final result = await FilePicker.platform.pickFiles(
          type: FileType.any,
          allowMultiple: false,
          withData: false,
        );
        if (result == null || result.files.isEmpty) return;
        final picked = result.files.single;
        final path = picked.path;
        if (path == null || path.isEmpty) {
          throw StateError(
            'Системный диалог не вернул путь к выбранному файлу. '
            'Проверь разрешения файловой системы.',
          );
        }
        localPath = path;
        uploadName = picked.name;
        pickerReportedSize = picked.size;
        if (!mounted || !identical(client, _client)) return;
      }

      await _transferFilePath(
        client,
        localPath,
        uploadName: uploadName,
        pickerReportedSize: pickerReportedSize,
      );
    } on HydraTransferCancelled {
      pickedFileCanBeCleared = true;
      _toast(
        'Передача остановлена; запрос на удаление незавершённой копии отправляется отдельно.',
      );
    } on Object catch (error) {
      _toast('Ошибка загрузки файла: $error');
    } finally {
      if (pickedMobileFile && pickedFileCanBeCleared) {
        try {
          await HostPlatformBridge.clearPickedFileTemp();
        } on Object {
          // Best-effort cleanup; the original SAF/iCloud document is untouched.
        }
      }
      _finishUploadUi();
    }
  }

  String _safeDroppedFileName(String input) {
    final leaf = input.split(RegExp(r'[/\\]')).last.trim();
    if (leaf.isEmpty || leaf == '.' || leaf == '..') return 'upload.bin';
    return leaf.replaceAll(RegExp(r'[\x00-\x1F]'), '_');
  }

  Future<void> _uploadDroppedFile(DropItemFile item) async {
    final client = _client;
    if (client == null || !_connected) {
      _toast('Сначала подключись к хосту.');
      return;
    }
    if (_isUploading || _busy) {
      _toast('Дождись завершения текущей передачи.');
      return;
    }

    if (mounted) setState(() => _isUploading = true);
    Directory? stagingDirectory;
    try {
      // desktop_drop may provide virtual/provider-backed files with no local
      // path. Copy them as a stream while the onDrop callback is still alive.
      stagingDirectory = await Directory.systemTemp.createTemp(
        'black-hydra-drop-',
      );
      final name = _safeDroppedFileName(item.name);
      final stagedFile = File(
        '${stagingDirectory.path}${Platform.pathSeparator}$name',
      );
      final bookmark = item.extraAppleBookmark;
      var scopedAccessStarted = false;
      try {
        if (Platform.isMacOS && bookmark != null && bookmark.isNotEmpty) {
          scopedAccessStarted = await DesktopDrop.instance
              .startAccessingSecurityScopedResource(bookmark: bookmark);
          if (!scopedAccessStarted) {
            throw StateError(
              'macOS не разрешила доступ к перетаскиваемому файлу.',
            );
          }
        }
        final sink = stagedFile.openWrite();
        try {
          await for (final chunk in item.openRead()) {
            sink.add(chunk);
          }
          await sink.flush();
        } finally {
          await sink.close();
        }
      } finally {
        if (scopedAccessStarted && bookmark != null) {
          await DesktopDrop.instance.stopAccessingSecurityScopedResource(
            bookmark: bookmark,
          );
        }
      }
      if (!mounted || !identical(client, _client)) return;
      await _transferFilePath(client, stagedFile.path, uploadName: name);
    } on HydraTransferCancelled {
      _toast('Передача перетаскиваемого файла отменена.');
    } on Object catch (error) {
      _toast('Не удалось принять перетаскиваемый файл: $error');
    } finally {
      try {
        await stagingDirectory?.delete(recursive: true);
      } on Object {
        // Temporary drop staging is best-effort cleanup.
      }
      _finishUploadUi();
    }
  }

  void _finishUploadUi() {
    if (!mounted) return;
    setState(() {
      _isUploading = false;
      _busy = false;
      _activeTransferKey = null;
      _activeTransferName = null;
      _filesDropHovered = false;
    });
  }

  Future<void> _transferFilePath(
    RemoteToolsClient client,
    String localPath, {
    String? uploadName,
    int? pickerReportedSize,
  }) async {
    if (!mounted || !identical(client, _client) || !client.isConnected) {
      throw StateError('Подключение к HOST потеряно до начала передачи.');
    }
    final file = File(localPath);
    if (!await file.exists()) {
      throw FileSystemException('Файл не найден.', localPath);
    }
    final uploadLength = await file.length();
    if (pickerReportedSize != null && pickerReportedSize != uploadLength) {
      throw FileSystemException(
        'Размер подготовленного файла не совпадает с размером из DocumentProvider ($pickerReportedSize != $uploadLength). Повтори выбор файла.',
        localPath,
      );
    }
    final name =
        uploadName ??
        (file.uri.pathSegments.isEmpty
            ? localPath.split(Platform.pathSeparator).last
            : file.uri.pathSegments.last);
    if (!mounted) return;
    setState(() {
      _busy = true;
      _isUploading = true;
      _activeTransferKey = 'upload:$name';
      _activeTransferName = name;
      _transferStatus = 'Подготовка потоковой загрузки...';
      _transferProgress = HydraFileTransferProgress(
        direction: 'upload',
        fileName: name,
        transferredBytes: 0,
        totalBytes: uploadLength,
        bytesPerSecond: 0,
        status: _transferStatus,
      );
    });
    await client.uploadPath(
      localPath,
      fileName: name,
      onProgress: _updateTransferProgress,
      onStatus: _updateTransferStatus,
    );
    final filesRefreshed = await _refreshFiles(silent: true);
    if (filesRefreshed) {
      _toast('Файл успешно передан: $name');
    } else {
      _toast('Файл передан, но список файлов не обновился. Нажми «Обновить».');
    }
  }

  Future<Directory> _localDownloadDirectory() async {
    if (Platform.isAndroid || Platform.isIOS)
      return Directory(await HostPlatformBridge.downloadsDirectory());
    final home = Platform.isWindows
        ? (Platform.environment['USERPROFILE'] ??
              Platform.environment['HOME'] ??
              Directory.current.path)
        : (Platform.environment['HOME'] ?? Directory.current.path);
    return Directory(
      '$home${Platform.pathSeparator}Downloads${Platform.pathSeparator}BlackHydra_Drop',
    );
  }

  Future<void> _downloadFile(String name, int expectedSize) async {
    final client = _client;
    if (client == null) return;
    setState(() {
      _busy = true;
      _activeTransferKey = 'download:$name';
      _activeTransferName = name;
      _transferStatus = 'Подготовка докачки...';
      _transferProgress = HydraFileTransferProgress(
        direction: 'download',
        fileName: name,
        transferredBytes: 0,
        totalBytes: expectedSize,
        bytesPerSecond: 0,
        status: _transferStatus,
      );
    });
    try {
      final destination = await _localDownloadDirectory();
      final file = await client.downloadFile(
        name,
        destination,
        expectedSize: expectedSize,
        onProgress: _updateTransferProgress,
        onStatus: _updateTransferStatus,
      );
      _toast('Скачано: ${file.path}');
    } on HydraTransferCancelled {
      _toast('Скачивание остановлено; локальная частичная копия удалена.');
    } on Object catch (error) {
      _toast('Ошибка скачивания файла: $error');
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _activeTransferKey = null;
          _activeTransferName = null;
        });
      }
    }
  }

  Future<void> _cancelActiveTransfer() async {
    final client = _client;
    final key = _activeTransferKey;
    if (client == null || key == null) return;
    if (mounted)
      setState(
        () => _transferStatus = 'Отмена и удаление незавершённого файла...',
      );
    try {
      await client.cancelTransfer(key);
      _toast(
        key.startsWith('upload:')
            ? 'Незавершённая копия на хосте удалена.'
            : 'Локальная незавершённая копия удалена.',
      );
    } on Object catch (error) {
      _toast(
        'Локальная передача остановлена, но удаление на хосте не подтверждено: $error',
      );
    }
  }

  Future<void> _adaptScreenToPhone() async {
    final client = _client;
    if (client == null) return _toast('Сначала подключись к хосту.');
    final media = MediaQuery.of(context);
    final dpr = media.devicePixelRatio;
    final width = (media.size.width * dpr).round();
    final height = (media.size.height * dpr).round();
    final orientation = media.orientation == Orientation.portrait
        ? 'portrait'
        : 'landscape';
    setState(() => _busy = true);
    try {
      final result = await client.applyPhoneResolution(
        width: width,
        height: height,
        orientation: orientation,
      );
      _toast(result['message']?.toString() ?? 'Разрешение применено.');
    } on Object catch (error) {
      _toast('Не удалось подогнать разрешение: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restoreScreenResolution() async {
    final client = _client;
    if (client == null) return _toast('Сначала подключись к хосту.');
    setState(() => _busy = true);
    try {
      final result = await client.restoreOriginalResolution();
      _toast(
        result['message']?.toString() ?? 'Исходное разрешение восстановлено.',
      );
    } on Object catch (error) {
      _toast('Не удалось восстановить разрешение: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _runTerminalCommand() async {
    final client = _client;
    if (client == null) return _toast('Сначала подключись к хосту.');
    final command = _terminalCommand.text.trim();
    final password = _terminalMasterPassword.text;
    if (command.isEmpty) return _toast('Введи команду.');
    if (password.length < 14)
      return _toast('Введи мастер-пароль терминала (минимум 14 символов).');
    setState(() {
      _busy = true;
      _terminalHistory.add('> $command');
    });
    try {
      await client.runTerminal(command: command, masterPassword: password);
      if (mounted) _terminalCommand.clear();
    } on Object catch (error) {
      if (mounted) setState(() => _terminalHistory.add('[error] $error'));
      _toast('Терминал: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _sendKeyboardText(String text) async {
    final client = _client;
    if (text.isEmpty || client == null) return;
    final modifiers = _latchedModifiers.toList(growable: false);
    try {
      if (modifiers.isEmpty) {
        final result = await client.sendText(text);
        _toast(result['message']?.toString() ?? 'Текст отправлен.');
        return;
      }

      // Native IMEs often return a whole input string. With Ctrl/Alt latched,
      // the first ASCII character is the next key press (the combo target); the
      // remaining text follows after modifiers are released.
      final first = String.fromCharCodes(text.runes.take(1));
      if (first.length != 1 || !RegExp(r'^[a-zA-Z0-9]$').hasMatch(first)) {
        throw StateError(
          'Для сочетания Ctrl/Alt введи одну латинскую букву или цифру.',
        );
      }
      var pressed = false;
      try {
        await client.sendKey(first, true);
        pressed = true;
        await client.sendKey(first, false);
        pressed = false;
      } finally {
        if (pressed) {
          try {
            await client.sendKey(first, false);
          } on Object {
            /* best effort */
          }
        }
        for (final modifier in modifiers.reversed) {
          try {
            await client.sendKey(_remoteKeyAlias(modifier), false);
          } on Object {
            /* best effort */
          }
        }
        _latchedModifiers.clear();
        if (mounted) setState(() {});
      }
      final remaining = String.fromCharCodes(text.runes.skip(1));
      if (remaining.isNotEmpty) {
        final result = await client.sendText(remaining);
        _toast(
          result['message']?.toString() ?? 'Сочетание и текст отправлены.',
        );
      } else {
        _toast('Сочетание отправлено.');
      }
    } on Object catch (error) {
      _toast('Ошибка отправки текста: $error');
    }
  }

  String _remoteKeyName(VirtualKey key) =>
      key.code.startsWith('Numpad') ? key.code : _remoteKeyAlias(key.label);

  Future<void> _applyVirtualKey(VirtualKey key) async {
    final client = _client;
    if (client == null) return;
    if (key.modifier) {
      final down = !_latchedModifiers.contains(key.label);
      try {
        await client.sendKey(_remoteKeyName(key), down);
        if (down) {
          _latchedModifiers.add(key.label);
        } else {
          _latchedModifiers.remove(key.label);
        }
        if (mounted) setState(() {});
      } on Object catch (error) {
        // Keep the visual latch state consistent with the last acknowledged key state.
        _toast('Ошибка модификатора ${key.label}: $error');
      }
      return;
    }

    final modifiers = _latchedModifiers.toList(growable: false);
    final symbol = key.label;
    if (const <String>{'~', '|', r'\', '`'}.contains(symbol) &&
        modifiers.isEmpty) {
      await _sendKeyboardText(symbol);
      return;
    }
    final shiftedSymbol = symbol == '~' || symbol == '|';
    final keyName = switch (symbol) {
      '~' || '`' => '`',
      '|' || r'\' => r'\',
      _ => _remoteKeyName(key),
    };
    var extraShiftDown = false;
    var keyDownAcknowledged = false;
    try {
      if (shiftedSymbol && !modifiers.contains('Shift')) {
        await client.sendKey('Shift', true);
        extraShiftDown = true;
      }
      // Modifier key-down events were sent when the user latched them. Re-send
      // only the target key, then release the latched modifiers in finally.
      await client.sendKey(keyName, true);
      keyDownAcknowledged = true;
      await client.sendKey(keyName, false);
      keyDownAcknowledged = false;
    } on Object catch (error) {
      _toast('Ошибка ввода клавиши: $error');
    } finally {
      if (keyDownAcknowledged) {
        try {
          await client.sendKey(keyName, false);
        } on Object {
          // Connection may have closed; host releases the virtual device on disconnect.
        }
      }
      if (extraShiftDown) {
        try {
          await client.sendKey('Shift', false);
        } on Object {
          /* best effort */
        }
      }
      for (final modifier in modifiers.reversed) {
        try {
          await client.sendKey(_remoteKeyAlias(modifier), false);
        } on Object {
          // Best-effort release avoids leaving modifiers latched after a network error.
        }
      }
      _latchedModifiers.clear();
      if (mounted) setState(() {});
    }
  }

  void _toast(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  bool _cursorModeSwitchInProgress = false;

  Future<void> _setTrackpadEnabled(bool enabled) async {
    if (_trackpadEnabled == enabled || _cursorModeSwitchInProgress) return;
    _cursorModeSwitchInProgress = true;
    _directMoveTimer?.cancel();
    _directMoveTimer = null;
    _pendingDirectPoint = null;
    _pendingDirectSurfaceSize = null;
    _trackpadMoveTimer?.cancel();
    _trackpadMoveTimer = null;
    _pendingMouseDx = 0;
    _pendingMouseDy = 0;
    _pendingTrackpadSurfaceSize = null;
    if (enabled) _resetScreenZoom();
    setState(() => _trackpadEnabled = enabled);
    _clearRemoteCursor();

    final client = _client;
    if (client == null || !_connected || !client.isConnected) {
      _cursorModeSwitchInProgress = false;
      return;
    }

    _liveRetryTimer?.cancel();
    _liveRetryTimer = null;
    setState(() {
      _webrtcNegotiating = true;
      _webrtcVideoReady = false;
      _activeCursorEmbedded = false;
      _webrtcStatus = enabled
          ? 'Перезапускаем LIVE с курсором Trackpad…'
          : 'Перезапускаем LIVE без курсора для Direct…';
    });
    try {
      // Keep the stop and next start ordered on the authenticated socket.
      // HOST awaits full native capture teardown before it accepts the new mode.
      await client.send(<String, Object?>{'type': 'webrtc_stop'});
      await _webrtcSession.reset();
      if (!mounted || !identical(client, _client) || !client.isConnected) {
        return;
      }
      setState(() => _webrtcNegotiating = false);
      await _requestLiveVideo();
    } on Object catch (error) {
      if (mounted) {
        setState(() {
          _webrtcNegotiating = false;
          _webrtcVideoReady = false;
          _webrtcStatus = 'Не удалось сменить режим курсора: $error';
        });
      }
      _scheduleLiveRetry();
    } finally {
      _cursorModeSwitchInProgress = false;
    }
  }

  void _onPointerDown(PointerDownEvent event) {
    if (!_connected) return;
    if (_pointerDown.isEmpty) {
      _maxPointerTravel = 0;
      _hadMultiPointer = false;
      _multiPointerMoved = false;
    }
    _pointerDown[event.pointer] = event.localPosition;
    _pointerLast[event.pointer] = event.localPosition;
    _pointerCount = _pointerDown.length;
    if (_pointerCount >= 2) {
      _hadMultiPointer = true;
      _multiPointerMoved = false;
      _maxPointerTravel = 0;
      // A pending one-finger absolute move must not leak into a two-finger
      // scroll gesture after the second finger touches the screen.
      _directMoveTimer?.cancel();
      _directMoveTimer = null;
      _pendingDirectPoint = null;
      _pendingDirectSurfaceSize = null;
    }
  }

  Offset _mapSurfaceToDesktop(Offset localPosition, Size surfaceSize) {
    final sourceWidth = _remoteScreenWidth > 0
        ? _remoteScreenWidth.toDouble()
        : surfaceSize.width;
    final sourceHeight = _remoteScreenHeight > 0
        ? _remoteScreenHeight.toDouble()
        : surfaceSize.height;
    final imageAspect = sourceWidth / sourceHeight;
    final surfaceAspect = surfaceSize.width / surfaceSize.height;
    late double renderedWidth;
    late double renderedHeight;
    late double offsetX;
    late double offsetY;
    if (surfaceAspect > imageAspect) {
      renderedHeight = surfaceSize.height;
      renderedWidth = renderedHeight * imageAspect;
      offsetX = (surfaceSize.width - renderedWidth) / 2;
      offsetY = 0;
    } else {
      renderedWidth = surfaceSize.width;
      renderedHeight = renderedWidth / imageAspect;
      offsetX = 0;
      offsetY = (surfaceSize.height - renderedHeight) / 2;
    }
    final normalizedX = ((localPosition.dx - offsetX) / renderedWidth).clamp(
      0.0,
      1.0,
    );
    final normalizedY = ((localPosition.dy - offsetY) / renderedHeight).clamp(
      0.0,
      1.0,
    );
    return Offset(
      (normalizedX * (sourceWidth - 1)).roundToDouble(),
      (normalizedY * (sourceHeight - 1)).roundToDouble(),
    );
  }

  int _normalizedDesktopInputCoordinate(
    double pixel,
    int extent,
    double fallbackExtent,
  ) {
    final resolvedExtent = extent > 0 ? extent : fallbackExtent.round();
    if (resolvedExtent <= 1) return 0;
    return ((pixel / (resolvedExtent - 1)).clamp(0.0, 1.0) * 1000000).round();
  }

  double get _screenZoom => _screenTransformation.value.getMaxScaleOnAxis();

  Offset _screenPoint(Offset viewportPosition) {
    if (_trackpadEnabled) return viewportPosition;
    return _screenTransformation.toScene(viewportPosition);
  }

  bool _isScreenZoomed(Matrix4 matrix) {
    final scale = matrix.getMaxScaleOnAxis();
    final translateX = matrix.entry(0, 3).abs();
    final translateY = matrix.entry(1, 3).abs();
    return scale > 1.02 || translateX > 1.0 || translateY > 1.0;
  }

  Widget _resetScreenZoomControl({bool compact = false}) =>
      ValueListenableBuilder<Matrix4>(
        valueListenable: _screenTransformation,
        builder: (context, matrix, _) {
          if (!_isScreenZoomed(matrix)) return const SizedBox.shrink();
          return OutlinedButton.icon(
            key: const ValueKey<String>('remote-tools-screen-zoom-reset'),
            onPressed: _resetScreenZoom,
            style: OutlinedButton.styleFrom(
              visualDensity: VisualDensity.compact,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              minimumSize: const Size(0, 32),
              padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 11),
              shape: const StadiumBorder(),
            ),
            icon: const Icon(Icons.fit_screen, size: 15),
            label: Text(compact ? 'Вписать' : 'К исходному виду'),
          );
        },
      );

  void _resetScreenZoom() {
    _screenTransformation.value = Matrix4.identity();
  }


  Future<ui.Image> _decodeCursorImage(
    Uint8List rgba,
    int width,
    int height,
  ) async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(rgba);
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    try {
      descriptor = ui.ImageDescriptor.raw(
        buffer,
        width: width,
        height: height,
        pixelFormat: ui.PixelFormat.rgba8888,
        rowBytes: width * 4,
      );
      codec = await descriptor.instantiateCodec();
      final frame = await codec.getNextFrame();
      return frame.image;
    } finally {
      codec?.dispose();
      descriptor?.dispose();
      buffer.dispose();
    }
  }

  void _clearRemoteCursor() {
    _cursorBitmapGeneration++;
    final oldImage = _remoteCursor.value?.image;
    _remoteCursor.value = null;
    oldImage?.dispose();
  }

  Future<void> _applyRemoteCursorEvent(Map<String, dynamic> event) async {
    // Embedded mode carries the pointer in the same RTP frame as the desktop.
    // Ignore metadata so it cannot create a second, unsynchronised cursor layer.
    if (_activeCursorEmbedded) return;
    final current = _remoteCursor.value;
    final reportedWidth = (event['width'] as num?)?.toInt() ?? 0;
    final reportedHeight = (event['height'] as num?)?.toInt() ?? 0;
    // PipeWire uses zero dimensions for position-only/visibility updates.
    // Keep the last shape until a new bitmap arrives.
    final nextWidth = reportedWidth > 0 ? reportedWidth : current?.width ?? 0;
    final nextHeight = reportedHeight > 0 ? reportedHeight : current?.height ?? 0;

    // Windows reports the actual physical cursor in normalized monitor
    // coordinates. Map that back onto the real decoded frame size, because
    // WebRTC/JPEG may be downscaled (for example 1920x1080 -> 1280x720).
    final reportedFrameWidth =
        (event['frameWidth'] as num?)?.toInt() ?? 0;
    final reportedFrameHeight =
        (event['frameHeight'] as num?)?.toInt() ?? 0;
    final nextFrameWidth = _remoteScreenWidth > 1
        ? _remoteScreenWidth
        : (reportedFrameWidth > 0
            ? reportedFrameWidth
            : current?.frameWidth ?? 0);
    final nextFrameHeight = _remoteScreenHeight > 1
        ? _remoteScreenHeight
        : (reportedFrameHeight > 0
            ? reportedFrameHeight
            : current?.frameHeight ?? 0);
    final normalizedX = (event['normalizedX'] as num?)?.toDouble();
    final normalizedY = (event['normalizedY'] as num?)?.toDouble();
    final nextX = normalizedX != null &&
            normalizedX >= 0 &&
            normalizedX <= 1000000 &&
            nextFrameWidth > 1
        ? (normalizedX / 1000000 * (nextFrameWidth - 1)).clamp(
            0.0,
            (nextFrameWidth - 1).toDouble(),
          )
        : (event['x'] as num?)?.toDouble() ?? current?.x ?? 0;
    final nextY = normalizedY != null &&
            normalizedY >= 0 &&
            normalizedY <= 1000000 &&
            nextFrameHeight > 1
        ? (normalizedY / 1000000 * (nextFrameHeight - 1)).clamp(
            0.0,
            (nextFrameHeight - 1).toDouble(),
          )
        : (event['y'] as num?)?.toDouble() ?? current?.y ?? 0;
    final nextState = _RemoteCursorState(
      x: nextX,
      y: nextY,
      frameWidth: nextFrameWidth,
      frameHeight: nextFrameHeight,
      hotspotX: (event['hotspotX'] as num?)?.toInt() ??
          current?.hotspotX ?? 0,
      hotspotY: (event['hotspotY'] as num?)?.toInt() ??
          current?.hotspotY ?? 0,
      visible: event['visible'] as bool? ?? current?.visible ?? false,
      width: nextWidth,
      height: nextHeight,
      image: current?.image,
    );
    _remoteCursor.value = nextState;

    final encoded = event['rgbaBase64'];
    if (encoded is! String || encoded.isEmpty ||
        nextWidth <= 0 || nextHeight <= 0 ||
        nextWidth > 1024 || nextHeight > 1024) {
      return;
    }
    final generation = ++_cursorBitmapGeneration;
    try {
      final decoded = base64Decode(encoded);
      final expectedBytes = nextWidth * nextHeight * 4;
      if (decoded.length != expectedBytes ||
          decoded.length > 4 * 1024 * 1024) {
        return;
      }
      final image = await _decodeCursorImage(
        Uint8List.fromList(decoded),
        nextWidth,
        nextHeight,
      );
      if (!mounted || generation != _cursorBitmapGeneration) {
        image.dispose();
        return;
      }
      final latest = _remoteCursor.value ?? nextState;
      final previousImage = latest.image;
      _remoteCursor.value = _RemoteCursorState(
        x: latest.x,
        y: latest.y,
        frameWidth: latest.frameWidth,
        frameHeight: latest.frameHeight,
        hotspotX: latest.hotspotX,
        hotspotY: latest.hotspotY,
        visible: latest.visible,
        width: nextWidth,
        height: nextHeight,
        image: image,
      );
      if (previousImage != null && previousImage != image) {
        previousImage.dispose();
      }
    } on Object catch (error) {
      if (mounted) {
        _pendingEvents.add('Не удалось декодировать курсор PipeWire: $error');
        _queueUiFlush();
      }
    }
  }

  void _predictCursorAt(Offset localPosition, Size surfaceSize) {
    if (_activeCursorEmbedded) return;
    final remote = _mapSurfaceToDesktop(
      _screenPoint(localPosition),
      surfaceSize,
    );
    final current = _remoteCursor.value;
    _remoteCursor.value = _RemoteCursorState(
      x: remote.dx,
      y: remote.dy,
      frameWidth: current?.frameWidth ?? _remoteScreenWidth,
      frameHeight: current?.frameHeight ?? _remoteScreenHeight,
      hotspotX: current?.hotspotX ?? 0,
      hotspotY: current?.hotspotY ?? 0,
      visible: true,
      width: current?.width ?? 0,
      height: current?.height ?? 0,
      image: current?.image,
    );
  }

  void _predictTrackpadCursor(Offset delta, Size surfaceSize) {
    if (_activeCursorEmbedded) return;
    final current = _remoteCursor.value;
    if (current == null || !current.visible) return;
    final frameWidth = current.frameWidth > 0
        ? current.frameWidth
        : _remoteScreenWidth;
    final frameHeight = current.frameHeight > 0
        ? current.frameHeight
        : _remoteScreenHeight;
    if (frameWidth <= 1 || frameHeight <= 1 ||
        surfaceSize.width <= 0 || surfaceSize.height <= 0) {
      return;
    }
    final scaleX = frameWidth / surfaceSize.width;
    final scaleY = frameHeight / surfaceSize.height;
    _remoteCursor.value = _RemoteCursorState(
      x: (current.x + delta.dx * 2.2 * scaleX)
          .clamp(0, frameWidth - 1)
          .toDouble(),
      y: (current.y + delta.dy * 2.2 * scaleY)
          .clamp(0, frameHeight - 1)
          .toDouble(),
      frameWidth: frameWidth,
      frameHeight: frameHeight,
      hotspotX: current.hotspotX,
      hotspotY: current.hotspotY,
      visible: true,
      width: current.width,
      height: current.height,
      image: current.image,
    );
  }

  Widget _remoteCursorOverlay(Size surfaceSize) {
    if (!_trackpadEnabled || _activeCursorEmbedded) {
      return const SizedBox.shrink();
    }
    return ValueListenableBuilder<_RemoteCursorState?>(
      valueListenable: _remoteCursor,
      builder: (context, cursor, _) {
        if (cursor == null || !cursor.visible) {
          return const SizedBox.shrink();
        }
        final frameWidth = cursor.frameWidth > 0
            ? cursor.frameWidth.toDouble()
            : (_remoteScreenWidth > 0
                ? _remoteScreenWidth.toDouble()
                : surfaceSize.width);
        final frameHeight = cursor.frameHeight > 0
            ? cursor.frameHeight.toDouble()
            : (_remoteScreenHeight > 0
                ? _remoteScreenHeight.toDouble()
                : surfaceSize.height);
        if (frameWidth <= 0 || frameHeight <= 0) {
          return const SizedBox.shrink();
        }
        final scale = min(
          surfaceSize.width / frameWidth,
          surfaceSize.height / frameHeight,
        );
        final imageWidth = frameWidth * scale;
        final imageHeight = frameHeight * scale;
        final imageLeft = (surfaceSize.width - imageWidth) / 2;
        final imageTop = (surfaceSize.height - imageHeight) / 2;
        final cursorWidth = (cursor.width > 0 ? cursor.width : 24) * scale;
        final cursorHeight = (cursor.height > 0 ? cursor.height : 32) * scale;
        final left = imageLeft +
            (cursor.x - cursor.hotspotX) * scale;
        final top = imageTop +
            (cursor.y - cursor.hotspotY) * scale;
        return Positioned(
          key: const ValueKey<String>('remote-cursor-overlay'),
          left: left,
          top: top,
          width: cursorWidth,
          height: cursorHeight,
          child: IgnorePointer(
            child: cursor.image != null
                ? RawImage(
                    image: cursor.image,
                    width: cursorWidth,
                    height: cursorHeight,
                    fit: BoxFit.fill,
                    filterQuality: FilterQuality.none,
                  )
                : CustomPaint(
                    painter: _FallbackRemoteCursorPainter(),
                  ),
          ),
        );
      },
    );
  }

  void _queueDirectMove(Offset localPosition, Size surfaceSize) {
    if (_directAbsoluteInputUnavailable) return;
    _pendingDirectPoint = localPosition;
    _pendingDirectSurfaceSize = surfaceSize;
    if (_directMoveTimer?.isActive == true) return;
    // Coalesce high-rate touch events into approximately 60 Hz absolute
    // pointer updates. KDE RemoteDesktop/EIS handles these without spawning
    // one helper process per point; the latest point always wins.
    _directMoveTimer = Timer(
      const Duration(milliseconds: 16),
      _flushDirectMove,
    );
  }

  void _flushDirectMove() {
    _directMoveTimer?.cancel();
    _directMoveTimer = null;
    final point = _pendingDirectPoint;
    final size = _pendingDirectSurfaceSize;
    _pendingDirectPoint = null;
    _pendingDirectSurfaceSize = null;
    if (point == null || size == null || !_connected || _trackpadEnabled)
      return;
    final remote = _mapSurfaceToDesktop(_screenPoint(point), size);
    _sendTrackpadMessage(<String, Object?>{
      'type': 'mouse_move_absolute',
      'x': remote.dx.round(),
      'y': remote.dy.round(),
      'normalizedX': _normalizedDesktopInputCoordinate(
        remote.dx, _remoteScreenWidth, size.width),
      'normalizedY': _normalizedDesktopInputCoordinate(
        remote.dy, _remoteScreenHeight, size.height),
    });
  }

  void _queueScroll(double deltaY) {
    if (deltaY.abs() < 0.1) return;
    _pendingScrollDelta = (_pendingScrollDelta + deltaY)
        .clamp(-1600.0, 1600.0)
        .toDouble();
    if (_scrollTimer?.isActive == true) return;
    _scrollTimer = Timer(const Duration(milliseconds: 33), () {
      _scrollTimer = null;
      final delta = _pendingScrollDelta;
      _pendingScrollDelta = 0;
      final scroll = (-delta * 1.5).round();
      if (scroll != 0)
        _sendTrackpadMessage(<String, Object?>{
          'type': 'mouse_scroll',
          'deltaY': scroll,
        });
    });
  }

  void _onPointerMove(PointerMoveEvent event, Size surfaceSize) {
    if (!_connected) return;
    final previous = _pointerLast[event.pointer];
    if (previous == null) return;
    final delta = event.localPosition - previous;
    _pointerLast[event.pointer] = event.localPosition;
    if (delta.distanceSquared > 0) {
      _maxPointerTravel = max(
        _maxPointerTravel,
        (event.localPosition -
                (_pointerDown[event.pointer] ?? event.localPosition))
            .distance,
      ).toDouble();
    }

    final pointerCount = _pointerDown.length;
    if (pointerCount == 1) {
      // Once a gesture became multi-touch, keep it classified as a scroll/right-
      // click gesture until every finger is lifted. The remaining finger must
      // not suddenly switch back to absolute Direct cursor movement.
      if (_hadMultiPointer) return;
      if (_trackpadEnabled) {
        _queueTrackpadMove(
          (delta.dx * 2.2).round(),
          (delta.dy * 2.2).round(),
          surfaceSize: surfaceSize,
        );
        _predictTrackpadCursor(delta, surfaceSize);
      } else if (_screenZoom <= 1.01) {
        if (_remoteTouchInputAvailable) {
          // A finger is sent as a remote touchscreen gesture on pointer-up.
          // Do not synthesize a mouse cursor or draw a local cursor preview.
        } else if (!_directAbsoluteInputUnavailable) {
          _predictCursorAt(event.localPosition, surfaceSize);
          _queueDirectMove(event.localPosition, surfaceSize);
        } else if (_remoteRelativePointerAvailable) {
          _queueTrackpadMove(
          (delta.dx * 2.2).round(),
          (delta.dy * 2.2).round(),
          surfaceSize: surfaceSize,
        );
          _predictTrackpadCursor(delta, surfaceSize);
        }
      }
      return;
    }
    if (pointerCount >= 2 && delta.distanceSquared >= 1.0) {
      _multiPointerMoved = true;
      // In Trackpad mode a two-finger drag scrolls the remote desktop.
      // In Direct mode InteractiveViewer owns the same gesture for pinch-zoom
      // and pan; sending scroll events here would make zoom move the remote page.
      if (_trackpadEnabled) {
        // Listener receives each finger separately; divide by pointer count so
        // the accumulated delta approximates the two-finger centroid movement.
        _queueScroll(delta.dy / pointerCount);
      }
    }
  }

  void _sendTrackpadMessage(Map<String, Object?> message) {
    final client = _client;
    if (client == null || !_connected) return;
    unawaited(
      client.send(message).catchError((Object error) {
        if (mounted) _toast('Управление мышью: $error');
      }),
    );
  }

  void _sendTrackpadClick(String button) {
    final client = _client;
    if (client == null || !_connected) return;
    if (_remoteEisSupported && _remoteEisActive && !_remoteButtonInputAvailable) {
      _toast('HOST EIS не предоставил BUTTON capability для клика.');
      return;
    }
    unawaited(
      client.clickMouse(button).then<void>((_) {}).catchError((Object error) {
        if (!mounted) return;
        if (error is TimeoutException) {
          _toast('HOST не подтвердил клик за 12 секунд. Клик мог уже выполниться; не повторяй нажатие сразу.');
        } else {
          _toast('Клик мыши: $error');
        }
      }),
    );
  }

  void _queueTrackpadMove(
    int dx,
    int dy, {
    required Size surfaceSize,
  }) {
    if (dx == 0 && dy == 0) return;
    _pendingMouseDx = (_pendingMouseDx + dx).clamp(-2000, 2000).toInt();
    _pendingMouseDy = (_pendingMouseDy + dy).clamp(-2000, 2000).toInt();
    _pendingTrackpadSurfaceSize = surfaceSize;
    if (_trackpadMoveTimer?.isActive == true) return;
    // EIS is a native in-session input path and can accept 60 Hz updates.
    // Keep the process-based fallback at 30 Hz to avoid spawning helper
    // processes excessively on desktops without an active EIS session.
    final moveInterval = _remoteEisActive
        ? const Duration(milliseconds: 16)
        : const Duration(milliseconds: 33);
    _trackpadMoveTimer = Timer(moveInterval, () {
      final pendingDx = _pendingMouseDx;
      final pendingDy = _pendingMouseDy;
      final surface = _pendingTrackpadSurfaceSize;
      _pendingMouseDx = 0;
      _pendingMouseDy = 0;
      _pendingTrackpadSurfaceSize = null;
      _trackpadMoveTimer = null;
      _sendTrackpadMessage(<String, Object?>{
        'type': 'mouse_move',
        'dx': pendingDx,
        'dy': pendingDy,
        if (surface != null &&
            surface.width > 1 &&
            surface.height > 1) ...{
          // Normalized deltas are ignored by Linux/macOS, but allow Windows
          // to convert the phone's relative movement into exact physical
          // display pixels rather than applying OS pointer acceleration.
          'normalizedDx': (pendingDx / surface.width * 1000000)
              .round()
              .clamp(-1000000, 1000000),
          'normalizedDy': (pendingDy / surface.height * 1000000)
              .round()
              .clamp(-1000000, 1000000),
        },
      });
    });
  }


  void _sendDirectTouchGesture(
    String action,
    Offset startPosition,
    Offset endPosition,
    Size surfaceSize,
  ) {
    if (!_remoteTouchInputAvailable) {
      final hostError = _telemetry['remoteDesktopInputError']?.toString();
      _toast(hostError?.isNotEmpty == true
          ? 'Direct Touch: $hostError'
          : 'HOST не предоставил KDE EIS Touch. Используй Trackpad.');
      return;
    }
    final start = _mapSurfaceToDesktop(_screenPoint(startPosition), surfaceSize);
    final end = _mapSurfaceToDesktop(_screenPoint(endPosition), surfaceSize);
    double normalized(double pixel, int extent, double fallback) {
      final resolved = extent > 0 ? extent : fallback.round();
      if (resolved <= 1) return 0;
      return (pixel / (resolved - 1)).clamp(0.0, 1.0);
    }
    _sendTrackpadMessage(<String, Object?>{
      'type': 'gesture',
      'action': action,
      'x': normalized(start.dx, _remoteScreenWidth, surfaceSize.width),
      'y': normalized(start.dy, _remoteScreenHeight, surfaceSize.height),
      if (action == 'swipe') ...{
        'endX': normalized(end.dx, _remoteScreenWidth, surfaceSize.width),
        'endY': normalized(end.dy, _remoteScreenHeight, surfaceSize.height),
        'durationMs': 250,
      },
    });
  }

  void _onPointerUp(PointerEvent event, Size surfaceSize) {
    if (!_connected) {
      _pointerDown.remove(event.pointer);
      _pointerLast.remove(event.pointer);
      _pointerCount = _pointerDown.length;
      return;
    }
    final before = _pointerDown.length;
    final start = _pointerDown[event.pointer] ?? event.localPosition;
    _maxPointerTravel = max(
      _maxPointerTravel,
      (event.localPosition - start).distance,
    ).toDouble();
    _pointerDown.remove(event.pointer);
    _pointerLast.remove(event.pointer);
    _pointerCount = _pointerDown.length;

    if (before == 1 && !_hadMultiPointer && _maxPointerTravel < 10) {
      if (_trackpadEnabled) {
        _sendTrackpadClick('left');
      } else if (_remoteTouchInputAvailable) {
        _sendDirectTouchGesture('tap', start, event.localPosition, surfaceSize);
      } else if (!_directAbsoluteInputUnavailable &&
          (!_remoteEisSupported || !_remoteEisActive || _remoteButtonInputAvailable)) {
        final remote = _mapSurfaceToDesktop(_screenPoint(event.localPosition), surfaceSize);
        _sendDirectClick(remote, 'left', surfaceSize);
      } else if (_remoteRelativePointerAvailable &&
          (!_remoteEisSupported || !_remoteEisActive || _remoteButtonInputAvailable)) {
        // Relative EIS is the mouse fallback; a stationary tap clicks current cursor.
        _sendTrackpadClick('left');
      } else {
        final hostError = _telemetry['remoteDesktopInputError']?.toString();
        _toast(hostError?.isNotEmpty == true
            ? hostError!
            : 'HOST не предоставил абсолютную/относительную мышь, кнопку или EIS Touch.');
      }
    } else if (before == 1 && !_hadMultiPointer) {
      if (!_trackpadEnabled && _screenZoom <= 1.01 && _remoteTouchInputAvailable) {
        _sendDirectTouchGesture('swipe', start, event.localPosition, surfaceSize);
      } else if (!_trackpadEnabled && _screenZoom > 1.01) {
        // At non-default zoom, a finger drag pans the local viewer.
      } else if (!_trackpadEnabled && _directAbsoluteInputUnavailable &&
          _remoteRelativePointerAvailable) {
        // Relative EIS movement was already sent during the drag.
      } else if (_screenZoom <= 1.01) {
        _flushDirectMove();
      }
    }

    if (_pointerCount == 0) {
      if (_hadMultiPointer && !_multiPointerMoved && _maxPointerTravel < 14) {
        if (_trackpadEnabled ||
            (_directAbsoluteInputUnavailable && _remoteRelativePointerAvailable &&
                (!_remoteEisSupported || !_remoteEisActive || _remoteButtonInputAvailable))) {
          _sendTrackpadClick('right');
        } else {
          final remote = _mapSurfaceToDesktop(
            _screenPoint(event.localPosition),
            surfaceSize,
          );
          _sendDirectClick(remote, 'right', surfaceSize);
        }
      } else if (!_trackpadEnabled && !_directAbsoluteInputUnavailable) {
        _flushDirectMove();
      }
      _hadMultiPointer = false;
      _multiPointerMoved = false;
      _maxPointerTravel = 0;
    }
  }

  void _onPointerCancel(PointerCancelEvent event) {
    _pointerDown.remove(event.pointer);
    _pointerLast.remove(event.pointer);
    _pointerCount = _pointerDown.length;
    if (_pointerCount == 0) {
      _hadMultiPointer = false;
      _multiPointerMoved = false;
      _maxPointerTravel = 0;
      _directMoveTimer?.cancel();
      _directMoveTimer = null;
      _pendingDirectPoint = null;
      _pendingDirectSurfaceSize = null;
      _scrollTimer?.cancel();
      _scrollTimer = null;
      _pendingScrollDelta = 0;
    }
  }

  void _sendDirectClick(Offset remote, String button, Size surfaceSize) {
    _directMoveTimer?.cancel();
    if (_directAbsoluteInputUnavailable) {
      if (_remoteRelativePointerAvailable &&
          (!_remoteEisSupported || !_remoteEisActive || _remoteButtonInputAvailable)) {
        _sendTrackpadClick(button);
      } else {
        final hostError = _telemetry['remoteDesktopInputError']?.toString();
        _toast(hostError?.isNotEmpty == true
            ? hostError!
            : 'HOST не предоставил подходящее EIS-устройство для клика.');
      }
      return;
    }
    if (_remoteEisSupported && _remoteEisActive && !_remoteButtonInputAvailable) {
      _toast('HOST EIS не предоставил BUTTON capability для клика.');
      return;
    }
    _directMoveTimer = null;
    _pendingDirectPoint = null;
    _pendingDirectSurfaceSize = null;
    final client = _client;
    if (client == null || !_connected) return;
    unawaited(
      client
          .send(<String, Object?>{
            'type': 'mouse_click_absolute',
            'x': remote.dx.round(),
            'y': remote.dy.round(),
            'normalizedX': _normalizedDesktopInputCoordinate(
              remote.dx, _remoteScreenWidth, surfaceSize.width),
            'normalizedY': _normalizedDesktopInputCoordinate(
              remote.dy, _remoteScreenHeight, surfaceSize.height),
            'button': button,
          })
          .catchError((Object error) {
            if (mounted) _toast('Direct click: $error');
          }),
    );
  }

  bool _connectionExpanded = true;
  Widget _connectionCard() {
    final compact = _connected && !_connectionExpanded;
    final connectionError = _connectionError;
    final cpu = (_telemetry['cpuPercent'] as num?)?.toStringAsFixed(0) ?? '—';
    final temperature =
        (_telemetry['cpuTemperatureC'] as num?)?.toStringAsFixed(0) ?? '—';
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: compact ? 9 : 14,
          vertical: compact ? 6 : 12,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                const Icon(
                  Icons.hub_outlined,
                  color: Color(0xFFCA9AFF),
                  size: 20,
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: InkWell(
                    onTap: () => setState(
                      () => _connectionExpanded = !_connectionExpanded,
                    ),
                    child: Text(
                      _connected
                          ? (_telemetry['hostName']?.toString() ??
                                'BLACK HYDRA')
                          : 'Подключение к узлу',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 13,
                      ),
                    ),
                  ),
                ),
                if (compact) ...[
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.green.withValues(alpha: .14),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: const Text(
                      'ONLINE',
                      style: TextStyle(
                        color: Colors.greenAccent,
                        fontSize: 8,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                  const SizedBox(width: 5),
                  Flexible(
                    child: Text(
                      'CPU $cpu% · $temperature°',
                      style: const TextStyle(
                        fontSize: 9,
                        color: Colors.white70,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 3),
                  IconButton(
                    icon: const Icon(
                      Icons.link_off,
                      size: 17,
                      color: Colors.redAccent,
                    ),
                    tooltip: 'Отключиться',
                    visualDensity: VisualDensity.compact,
                    constraints: const BoxConstraints.tightFor(
                      width: 32,
                      height: 32,
                    ),
                    padding: EdgeInsets.zero,
                    onPressed: _disconnect,
                  ),
                ] else ...[
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: (_connected ? Colors.green : Colors.grey)
                          .withValues(alpha: .14),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      _connected ? 'ONLINE' : 'OFFLINE',
                      style: TextStyle(
                        color: _connected ? Colors.greenAccent : Colors.white54,
                        fontSize: 9,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],
                IconButton(
                  onPressed: () => setState(
                    () => _connectionExpanded = !_connectionExpanded,
                  ),
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints.tightFor(
                    width: 30,
                    height: 32,
                  ),
                  padding: EdgeInsets.zero,
                  icon: Icon(
                    _connectionExpanded ? Icons.expand_less : Icons.expand_more,
                    size: 20,
                    color: Colors.white70,
                  ),
                ),
              ],
            ),
            if (_connectionExpanded) ...[
              const SizedBox(height: 8),
              TextField(
                controller: _url,
                enabled: !_connected,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(
                  labelText: 'URL хоста',
                  hintText: 'https://example.invalid или http://192.168.1.10:9090',
                ),
              ),
              const SizedBox(height: 7),
              TextField(
                controller: _token,
                enabled: !_connected,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'Одноразовый секретный токен',
                  prefixIcon: Icon(Icons.key),
                ),
              ),
              const SizedBox(height: 9),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: _connecting
                      ? null
                      : (_connected ? _disconnect : _connect),
                  icon: _connecting
                      ? const SizedBox(
                          width: 17,
                          height: 17,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Icon(_connected ? Icons.link_off : Icons.link),
                  label: Text(
                    _connecting
                        ? 'ПОДКЛЮЧЕНИЕ…'
                        : (_connected ? 'ОТКЛЮЧИТЬСЯ' : 'ПОДКЛЮЧИТЬСЯ'),
                  ),
                ),
              ),
              if (connectionError != null) ...[
                const SizedBox(height: 8),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFF3A171D),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFF8A343F)),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(
                        Icons.error_outline,
                        size: 18,
                        color: Color(0xFFFF8A91),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          connectionError,
                          style: const TextStyle(
                            color: Color(0xFFFFC1C5),
                            fontSize: 11,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              if (_connected) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    _telemetryChip(
                      Icons.computer,
                      _telemetry['hostName']?.toString() ?? 'Хост',
                    ),
                    _telemetryChip(
                      Icons.desktop_windows,
                      _telemetry['os']?.toString() ?? 'ОС',
                    ),
                    _telemetryChip(
                      Icons.people_alt_outlined,
                      'Сессии: ${_telemetry['activeSessions'] ?? 1}',
                    ),
                    _telemetryChip(Icons.memory, 'CPU: $cpu%'),
                    _telemetryChip(
                      Icons.storage,
                      'RAM: ${(_telemetry['ramUsedGb'] as num?)?.toStringAsFixed(1) ?? '—'} / ${(_telemetry['ramFreeGb'] as num?)?.toStringAsFixed(1) ?? '—'} ГБ',
                    ),
                    _telemetryChip(Icons.thermostat, 'CPU: $temperature°C'),
                    if (_telemetry['batteryPercent'] != null)
                      _telemetryChip(
                        Icons.battery_charging_full,
                        'АКБ: ${_telemetry['batteryPercent']}%',
                      ),
                    if (_telemetry['batteryTemperatureC'] is num)
                      _telemetryChip(
                        Icons.device_thermostat,
                        'АКБ: ${(_telemetry['batteryTemperatureC'] as num).toStringAsFixed(1)}°C',
                      ),
                    _telemetryChip(
                      Icons.public,
                      'Сеть 1.1.1.1: ${_telemetry['channelOnline'] == true ? 'ONLINE' : 'OFFLINE'}',
                    ),
                  ],
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }

  Widget _telemetryChip(IconData icon, String label) => Chip(
    avatar: Icon(icon, size: 15),
    label: Text(label, style: const TextStyle(fontSize: 11)),
  );

  Widget _buildAudioCard() => Card(
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.volume_up_rounded, color: Color(0xFFD8B4FE)),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Системный звук HOST',
                  style: TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
              Switch.adaptive(
                value: _audioListening,
                onChanged: _connected && Platform.isAndroid && _audioHostAllowed
                    ? _setAudioListening
                    : null,
              ),
            ],
          ),
          Text(
            Platform.isAndroid
                ? (_audioHostAllowed
                      ? 'HOST разрешил передачу — звук подключается автоматически. Переключателем можно выключить прослушивание.'
                      : 'На HOST владелец должен отдельно разрешить передачу звука.')
                : 'Собственное воспроизведение аудиопотока в этой версии доступно на Android CLIENT.',
            style: TextStyle(
              fontSize: 11,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          if (_audioListening) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                const Icon(Icons.volume_down, size: 18),
                Expanded(
                  child: Slider(
                    value: _audioVolume,
                    min: 0,
                    max: 1,
                    onChanged: _setAudioVolume,
                  ),
                ),
                const Icon(Icons.volume_up, size: 18),
                const SizedBox(width: 6),
                Text(
                  '${(_audioVolume * 100).round()}%',
                  style: const TextStyle(fontSize: 11),
                ),
              ],
            ),
          ],
          const SizedBox(height: 4),
          Text(
            _audioStatus,
            style: const TextStyle(fontSize: 11, color: Colors.white70),
          ),
          const Divider(height: 22),
          Row(
            children: [
              const Icon(Icons.mic_none_rounded, color: Color(0xFFD8B4FE)),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Микрофон CLIENT → HOST',
                  style: TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
              Switch.adaptive(
                value: _microphoneRequested || _microphoneActive,
                onChanged:
                    _connected && Platform.isAndroid && _microphoneHostAllowed
                    ? _setMicrophoneSending
                    : null,
              ),
            ],
          ),
          Text(
            Platform.isAndroid
                ? (_microphoneHostAllowed
                      ? 'HOST разрешил приём. При включении Android отдельно запросит системное разрешение микрофона.'
                      : 'На HOST владелец должен отдельно разрешить приём микрофона.')
                : 'Передача микрофона собственного аудиоканала доступна на Android CLIENT.',
            style: TextStyle(
              fontSize: 11,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            _microphoneStatus,
            style: const TextStyle(fontSize: 11, color: Colors.white70),
          ),
          const SizedBox(height: 5),
          const Text(
            'Микрофон основного Пульта: PCM 48 кГц / mono / 16 bit, около 0,77 Мбит/с (примерно 346 МБ/ч). WebRTC проверяется отдельно в Tools и пока не заменяет этот канал. Для обратной связи используй наушники.',
            style: TextStyle(fontSize: 10, color: Color(0xFFFFD98A)),
          ),
          const SizedBox(height: 4),
          const Text(
            'Важно: при HTTP без VPN аудио не шифруется. Для внешней сети используй HTTPS/WSS или доверенный зашифрованный VPN.',
            style: TextStyle(fontSize: 10, color: Color(0xFFFFB4AB)),
          ),
        ],
      ),
    ),
  );

  Widget _buildRemotePanel() {
    return ListView(
      key: const ValueKey<String>('remote-tools-remote-panel-scroll'),
      padding: const EdgeInsets.all(14),
      children: [
        _buildAudioCard(),
        const SizedBox(height: 8),
        const Text(
          'Быстрые действия',
          style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
        ),
        const SizedBox(height: 9),
        GridView.count(
          crossAxisCount: MediaQuery.of(context).size.width > 760 ? 3 : 2,
          crossAxisSpacing: 8,
          mainAxisSpacing: 8,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          childAspectRatio: 1.5,
          children: [
            _macroCard(
              Icons.desktop_windows,
              'Свернуть все окна',
              () => _runMacro('show_desktop', 'Свернуть все окна'),
            ),
            _macroCard(
              Icons.sync,
              'Перезапустить прокси',
              () => _runMacro('restart_proxy', 'Прокси'),
            ),
            _macroCard(
              Icons.restart_alt,
              'Перезапустить KRDP',
              () => _runMacro('restart_krdp', 'KRDP'),
            ),
            _macroCard(
              Icons.monitor,
              'Выключить монитор',
              () => _runMacro('monitor_off', 'Монитор'),
            ),
            _macroCard(
              Icons.lock_outline,
              'Заблокировать экран',
              () => _runMacro('lock_screen', 'Блокировка'),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _connected && !_busy ? _adaptScreenToPhone : null,
                icon: const Icon(Icons.fit_screen),
                label: const Text('Подогнать экран ПК'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _connected && !_busy
                    ? _restoreScreenResolution
                    : null,
                icon: const Icon(Icons.settings_backup_restore),
                label: const Text('Восстановить'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        const Text(
          'Последние события',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 7),
        Container(
          constraints: const BoxConstraints(maxHeight: 180),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: const Color(0xFF08070D),
            borderRadius: BorderRadius.circular(12),
          ),
          child: _events.isEmpty
              ? const Text(
                  'Событий пока нет.',
                  style: TextStyle(color: Colors.white54),
                )
              : ListView.builder(
                  shrinkWrap: true,
                  itemCount: _events.length,
                  itemBuilder: (_, index) => Padding(
                    padding: const EdgeInsets.only(bottom: 5),
                    child: Text(
                      _events[index],
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 10,
                      ),
                    ),
                  ),
                ),
        ),
      ],
    );
  }

  Widget _macroCard(IconData icon, String label, VoidCallback action) => Card(
    child: InkWell(
      borderRadius: BorderRadius.circular(15),
      onTap: !_connected || _busy ? null : action,
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, color: const Color(0xFFD8B4FE), size: 25),
            const SizedBox(height: 7),
            Text(
              label,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _buildClipboardPanel() => ListView(
    padding: const EdgeInsets.all(14),
    children: [
      const Text(
        'Двусторонний буфер обмена',
        style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
      ),
      const SizedBox(height: 8),
      TextField(
        controller: _clipboardText,
        minLines: 5,
        maxLines: 10,
        decoration: const InputDecoration(
          labelText: 'Текст буфера',
          hintText: 'Введи текст или получи его с хоста…',
        ),
      ),
      const SizedBox(height: 10),
      FilledButton.icon(
        onPressed: _connected ? _sendClipboard : null,
        icon: const Icon(Icons.upload),
        label: const Text('ОТПРАВИТЬ НА ПК'),
      ),
      OutlinedButton.icon(
        onPressed: _connected ? _readClipboard : null,
        icon: const Icon(Icons.download),
        label: const Text('ЗАБРАТЬ С ПК'),
      ),
      const SizedBox(height: 8),
      Text(
        'На Linux-хосте используется wl-copy/wl-paste с fallback на xclip. На Windows — PowerShell Set-Clipboard/Get-Clipboard.',
        style: TextStyle(
          fontSize: 11,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      ),
    ],
  );

  Future<void> _handleDroppedFiles(DropDoneDetails details) async {
    final droppedFiles = details.files.whereType<DropItemFile>().toList();
    if (mounted) setState(() => _filesDropHovered = false);
    for (final item in droppedFiles) {
      await _uploadDroppedFile(item);
    }
  }

  Widget _buildFilesPanel() {
    final panel = _buildFilesPanelContent();
    // desktop_drop 0.8.4 has no iOS implementation. iOS keeps the native
    // document-picker button and does not display a non-functional drop zone.
    if (Platform.isIOS || !widget.enableNativeFileDrop) return panel;

    return DropTarget(
      enable: _connected && !_busy && !_isUploading,
      onDragEntered: (_) {
        if (mounted) setState(() => _filesDropHovered = true);
      },
      onDragExited: (_) {
        if (mounted && _filesDropHovered) {
          setState(() => _filesDropHovered = false);
        }
      },
      onDragDone: (details) {
        unawaited(_handleDroppedFiles(details));
      },
      child: panel,
    );
  }

  Widget _buildFilesPanelContent() => ListView(
    padding: const EdgeInsets.all(14),
    children: [
      Row(
        children: [
          const Expanded(
            child: Text(
              'BlackHydra_Drop',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
            ),
          ),
          IconButton(
            onPressed: _connected ? () => _refreshFiles() : null,
            tooltip: 'Обновить',
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      FilledButton.icon(
        onPressed: _connected && !_busy && !_isUploading ? _uploadFile : null,
        icon: _isUploading
            ? const SizedBox(
                width: 17,
                height: 17,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Icon(Icons.attach_file),
        label: Text(_isUploading ? 'ОТПРАВКА…' : 'ПРИКРЕПИТЬ ФАЙЛ'),
      ),
      const SizedBox(height: 6),
      Text(
        Platform.isIOS
            ? 'Выбери файл через скрепку — передача на HOST начнётся автоматически.'
            : 'Выбери файл через скрепку или перетащи его в область ниже.',
        style: TextStyle(
          fontSize: 11,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      ),
      if (!Platform.isIOS) ...[
        const SizedBox(height: 10),
        AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
          decoration: BoxDecoration(
            color: _filesDropHovered
                ? const Color(0x3322C55E)
                : Theme.of(context).colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: _filesDropHovered
                  ? const Color(0xFF22C55E)
                  : Theme.of(context).colorScheme.outlineVariant,
              width: _filesDropHovered ? 2 : 1,
            ),
          ),
          child: Row(
            children: [
              Icon(
                _filesDropHovered
                    ? Icons.file_download_done
                    : Icons.move_to_inbox_outlined,
                color: _filesDropHovered
                    ? const Color(0xFF22C55E)
                    : Theme.of(context).colorScheme.onSurfaceVariant,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  _filesDropHovered
                      ? 'Отпусти файл — начнётся передача'
                      : 'Или перетащи файл сюда',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
      if (_activeTransferKey != null) ...[
        const SizedBox(height: 12),
        Card(
          color: const Color(0xFF171020),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.sync, color: Color(0xFFD8B4FE)),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _activeTransferName ?? 'Передача файла',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
                    ),
                    IconButton(
                      onPressed: _cancelActiveTransfer,
                      tooltip: 'Отменить и удалить',
                      icon: const Icon(
                        Icons.cancel_outlined,
                        color: Colors.redAccent,
                      ),
                    ),
                  ],
                ),
                Text(
                  _transferStatus,
                  style: const TextStyle(fontSize: 12, color: Colors.white70),
                ),
                const SizedBox(height: 8),
                LinearProgressIndicator(
                  value: (_transferProgress?.fraction ?? 0) > 0
                      ? _transferProgress!.fraction
                      : null,
                  minHeight: 7,
                  borderRadius: BorderRadius.circular(9),
                  color: const Color(0xFFB36BFF),
                ),
                const SizedBox(height: 7),
                if (_transferProgress != null)
                  Text(
                    '${_formatTransferBytes(_transferProgress!.transferredBytes)} / ${_formatTransferBytes(_transferProgress!.totalBytes)}  ·  ${(100 * _transferProgress!.fraction).toStringAsFixed(1)}%  ·  ${_formatTransferBytes(_transferProgress!.bytesPerSecond.round())}/с',
                    style: const TextStyle(fontSize: 11, color: Colors.white70),
                  ),
                const Text(
                  'При кратковременном обрыве выполняются до 6 повторов; продолжение идёт с последнего подтверждённого сервером байта.',
                  style: TextStyle(fontSize: 10, color: Color(0xFFD8B4FE)),
                ),
              ],
            ),
          ),
        ),
      ],
      const SizedBox(height: 12),
      if (_isLoadingFiles)
        const Padding(
          padding: EdgeInsets.all(22),
          child: Center(child: CircularProgressIndicator()),
        )
      else if (_files.isEmpty && !_hasFileMetadata)
        Padding(
          padding: const EdgeInsets.all(20),
          child: Text(
            _connected
                ? 'Список пока не получен. Нажми «Обновить», чтобы повторить запрос.'
                : 'Подключись к узлу, чтобы загрузить список файлов.',
            textAlign: TextAlign.center,
          ),
        )
      else if (_files.isEmpty)
        const Padding(
          padding: EdgeInsets.all(20),
          child: Text('Файлов пока нет.', textAlign: TextAlign.center),
        )
      else
        ..._files.map((file) {
          final name = file['name']?.toString() ?? '';
          final size = (file['size'] as num?)?.toInt() ?? 0;
          return Card(
            child: ListTile(
              leading: const Icon(
                Icons.insert_drive_file_outlined,
                color: Color(0xFFCA9AFF),
              ),
              title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(_formatTransferBytes(size)),
              trailing: IconButton(
                onPressed: _connected && !_busy
                    ? () => _downloadFile(name, size)
                    : null,
                tooltip: 'Скачать / продолжить',
                icon: const Icon(Icons.download),
              ),
            ),
          );
        }),
      const SizedBox(height: 8),
      Text(
        'Потоковая передача без лимита размера файла. Загрузка отправляется чанками по 12 МиБ, сервер пишет на диск частями по 64 КиБ. При обрыве сохраняется .part и выполняется автоматическая докачка. Кнопка отмены удаляет незавершённую копию.',
        style: TextStyle(
          fontSize: 11,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      ),
    ],
  );

  Widget _buildTerminalPanel() => ListView(
    padding: const EdgeInsets.all(14),
    children: [
      const Text(
        'Экстренный терминал хоста',
        style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
      ),
      const SizedBox(height: 7),
      const Text(
        'По умолчанию терминал выключен на хосте. Владелец должен включить его в режиме Сервера и задать отдельный мастер-пароль. Команды запускаются без повышения привилегий от имени пользователя BLACK HYDRA.',
        style: TextStyle(fontSize: 11, color: Colors.white60),
      ),
      const SizedBox(height: 10),
      TextField(
        controller: _terminalMasterPassword,
        obscureText: true,
        autocorrect: false,
        enableSuggestions: false,
        decoration: const InputDecoration(
          labelText: 'Мастер-пароль терминала',
          prefixIcon: Icon(Icons.password),
        ),
      ),
      const SizedBox(height: 8),
      TextField(
        controller: _terminalCommand,
        minLines: 1,
        maxLines: 4,
        autocorrect: false,
        enableSuggestions: false,
        decoration: const InputDecoration(
          labelText: 'Команда для хоста',
          hintText: 'Например: uname -a',
        ),
        onSubmitted: (_) => _busy ? null : _runTerminalCommand(),
      ),
      const SizedBox(height: 8),
      SizedBox(
        width: double.infinity,
        child: FilledButton.icon(
          onPressed: _connected && !_busy ? _runTerminalCommand : null,
          icon: _busy
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.play_arrow),
          label: const Text('ВЫПОЛНИТЬ КОМАНДУ'),
        ),
      ),
      const SizedBox(height: 12),
      Row(
        children: [
          const Expanded(
            child: Text(
              'Потоковый вывод',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
          ),
          TextButton(
            onPressed: () => setState(_terminalHistory.clear),
            child: const Text('Очистить'),
          ),
        ],
      ),
      Container(
        constraints: const BoxConstraints(minHeight: 180, maxHeight: 380),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: const Color(0xFF08070D),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: const Color(0xFF392451)),
        ),
        child: _terminalHistory.isEmpty
            ? const Center(
                child: Text(
                  'Вывод появится после выполнения команды.',
                  style: TextStyle(color: Colors.white54),
                ),
              )
            : ListView.builder(
                shrinkWrap: true,
                itemCount: _terminalHistory.length,
                itemBuilder: (_, index) => SelectableText(
                  _terminalHistory[index],
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 11,
                    color: _terminalHistory[index].startsWith('[error]')
                        ? Colors.redAccent
                        : Colors.greenAccent,
                  ),
                ),
              ),
      ),
      const SizedBox(height: 8),
      const Text(
        'Защита: TLS/VPN обязателен вне доверенной LAN. Токен узла + отдельный мастер-пароль; пять неверных попыток блокируют терминал на 5 минут. Ограничение вывода 256 КиБ и тайм-аут 120 секунд.',
        style: TextStyle(fontSize: 11, color: Color(0xFFFFD98A)),
      ),
    ],
  );

  Widget _screenSurface({required bool fullScreen}) {
    return ValueListenableBuilder<Uint8List?>(
      valueListenable: _remoteScreenFrame,
      builder: (context, frame, _) {
        final renderWebRtcHere =
            _webrtcVideoReady && (fullScreen || !_fullscreenViewerOpen);
        final surface = renderWebRtcHere
            ? RTCVideoView(
                _webrtcSession.remoteRenderer,
                objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitContain,
              )
            : _webrtcVideoReady && _fullscreenViewerOpen && !fullScreen
            ? const Center(
                child: Text(
                  'LIVE открыт на весь экран',
                  style: TextStyle(color: Colors.white54, fontSize: 11),
                ),
              )
            : frame == null
            ? Center(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.desktop_windows_outlined,
                        size: 34,
                        color: Color(0xFFD8B4FE),
                      ),
                      const SizedBox(height: 7),
                      const Text(
                        'ОЖИДАНИЕ КАДРА ПК',
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 11,
                          letterSpacing: 1,
                        ),
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        'Включи захват экрана в режиме Сервера',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 10, color: Colors.white70),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _webrtcStatus,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 10,
                          color: Colors.white60,
                        ),
                      ),
                      const SizedBox(height: 8),
                      OutlinedButton.icon(
                        onPressed: _connected && !_webrtcNegotiating
                            ? _requestLiveVideo
                            : null,
                        icon: const Icon(Icons.play_arrow, size: 16),
                        label: const Text('ПОВТОРИТЬ LIVE'),
                      ),
                    ],
                  ),
                ),
              )
            : Image.memory(
                frame,
                fit: BoxFit.contain,
                gaplessPlayback: true,
                filterQuality: FilterQuality.low,
              );
        return LayoutBuilder(
          builder: (context, constraints) {
            final availableWidth = constraints.maxWidth.isFinite &&
                    constraints.maxWidth > 0
                ? constraints.maxWidth
                : MediaQuery.sizeOf(context).width;
            final sourceWidth = _remoteScreenWidth > 0
                ? _remoteScreenWidth.toDouble()
                : 16.0;
            final sourceHeight = _remoteScreenHeight > 0
                ? _remoteScreenHeight.toDouble()
                : 9.0;
            final fullScreenHeight = constraints.maxHeight.isFinite &&
                    constraints.maxHeight > 0
                ? constraints.maxHeight
                : MediaQuery.sizeOf(context).height;
            final previewMaxHeight = constraints.maxHeight.isFinite &&
                    constraints.maxHeight > 0
                ? constraints.maxHeight
                : (MediaQuery.sizeOf(context).height * 0.42)
                    .clamp(168.0, 420.0)
                    .toDouble();
            late final double surfaceWidth;
            late final double surfaceHeight;
            if (fullScreen) {
              surfaceWidth = availableWidth;
              surfaceHeight = fullScreenHeight;
            } else {
              final widthScale = availableWidth / sourceWidth;
              final heightScale = previewMaxHeight / sourceHeight;
              final scale = widthScale < heightScale
                  ? widthScale
                  : heightScale;
              surfaceWidth = sourceWidth * scale;
              surfaceHeight = sourceHeight * scale;
            }
            final surfaceSize = Size(surfaceWidth, surfaceHeight);
            return Center(
              child: Listener(
                behavior: HitTestBehavior.opaque,
                onPointerDown: _onPointerDown,
                onPointerMove: (event) => _onPointerMove(event, surfaceSize),
                onPointerUp: (event) => _onPointerUp(event, surfaceSize),
                onPointerCancel: _onPointerCancel,
                child: Container(
                  width: surfaceWidth,
                  height: surfaceHeight,
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                    color: const Color(0xFF08060D),
                    borderRadius: BorderRadius.circular(fullScreen ? 0 : 14),
                    border: fullScreen
                        ? null
                        : Border.all(color: const Color(0xFF7546A4)),
                  ),
                  child: ValueListenableBuilder<Matrix4>(
                    valueListenable: _screenTransformation,
                    builder: (context, matrix, _) => InteractiveViewer(
                      transformationController: _screenTransformation,
                      minScale: 1.0,
                      maxScale: 50.0,
                      panEnabled: !_trackpadEnabled &&
                          matrix.getMaxScaleOnAxis() > 1.01,
                      scaleEnabled: !_trackpadEnabled,
                      constrained: true,
                      clipBehavior: Clip.hardEdge,
                      child: SizedBox.expand(
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            surface,
                            _remoteCursorOverlay(surfaceSize),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _openFullscreenViewer() async {
    if (_fullscreenViewerOpen) return;
    final previewTransform = Matrix4.copy(_screenTransformation.value);
    _screenTransformation.value = Matrix4.identity();
    setState(() => _fullscreenViewerOpen = true);
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (pageContext) => Scaffold(
          backgroundColor: const Color(0xFF08060D),
          body: SafeArea(
            child: Column(
              children: [
                Row(
                  children: [
                    IconButton(
                      onPressed: () => Navigator.pop(pageContext),
                      icon: const Icon(Icons.close),
                    ),
                    const Expanded(
                      child: Text(
                        'BLACK HYDRA · REMOTE DESKTOP',
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 12,
                          letterSpacing: 1,
                        ),
                      ),
                    ),
                    SegmentedButton<bool>(
                      showSelectedIcon: false,
                      segments: const [
                        ButtonSegment<bool>(
                          value: false,
                          label: Text('Direct'),
                        ),
                        ButtonSegment<bool>(
                          value: true,
                          label: Text('Trackpad'),
                        ),
                      ],
                      selected: {_trackpadEnabled},
                      onSelectionChanged: (value) => unawaited(_setTrackpadEnabled(value.first)),
                    ),
                    _resetScreenZoomControl(compact: true),
                    IconButton(
                      onPressed: _connected ? _openKeyboardOverlay : null,
                      tooltip: 'Клавиатура ПК',
                      icon: const Icon(Icons.keyboard_alt_outlined),
                    ),
                  ],
                ),
                Expanded(child: _screenSurface(fullScreen: true)),
              ],
            ),
          ),
          ),
        ),
      );
    } finally {
      if (mounted) {
        _screenTransformation.value = previewTransform;
        setState(() => _fullscreenViewerOpen = false);
      }
    }
  }

  Future<void> _openKeyboardOverlay() async {
    if (!_connected) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xF2171220),
      builder: (sheetContext) => KeyboardPanel(
        latchedModifiers: _latchedModifiers,
        onKey: _applyVirtualKey,
        onSendText: _sendKeyboardText,
        onClose: () => Navigator.pop(sheetContext),
        autoFocus: true,
      ),
    );
  }

  Widget _buildScreenPreview() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compact = constraints.maxWidth < 430;
          final title = const Text(
            'РАБОЧИЙ СТОЛ',
            style: TextStyle(
              fontSize: 10,
              letterSpacing: 1.1,
              fontWeight: FontWeight.w900,
            ),
          );
          // Wrap is intentional: even the compact phone layout may be narrower
          // than the combined Direct/Trackpad selector and three icon actions.
          // A Row with min intrinsic width overflows at 360 px on some devices.
          final controls = Wrap(
            alignment: WrapAlignment.end,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 3,
            runSpacing: 0,
            children: [
              SegmentedButton<bool>(
                showSelectedIcon: false,
                style: const ButtonStyle(
                  visualDensity: VisualDensity.compact,
                  textStyle: WidgetStatePropertyAll(TextStyle(fontSize: 10)),
                ),
                segments: const [
                  ButtonSegment<bool>(value: false, label: Text('Direct')),
                  ButtonSegment<bool>(value: true, label: Text('Trackpad')),
                ],
                selected: {_trackpadEnabled},
                onSelectionChanged: (value) => unawaited(_setTrackpadEnabled(value.first)),
              ),
              ValueListenableBuilder<Matrix4>(
                valueListenable: _screenTransformation,
                builder: (context, matrix, _) => Text(
                  '${matrix.getMaxScaleOnAxis().toStringAsFixed(1)}×',
                  style: const TextStyle(
                    fontSize: 10,
                    color: Color(0xFFD8B4FE),
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              _resetScreenZoomControl(compact: true),
              IconButton(
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints.tightFor(
                  width: 32,
                  height: 32,
                ),
                padding: EdgeInsets.zero,
                tooltip: 'На весь экран',
                onPressed: _openFullscreenViewer,
                icon: const Icon(Icons.fullscreen, size: 20),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints.tightFor(
                  width: 32,
                  height: 32,
                ),
                padding: EdgeInsets.zero,
                tooltip: 'Клавиатура ПК',
                onPressed: _connected ? _openKeyboardOverlay : null,
                icon: const Icon(Icons.keyboard_alt_outlined, size: 19),
              ),
            ],
          );

          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (compact) ...[
                Align(alignment: Alignment.centerLeft, child: title),
                Align(alignment: Alignment.centerRight, child: controls),
              ] else
                Row(
                  children: [
                    Expanded(child: title),
                    const SizedBox(width: 8),
                    Flexible(child: controls),
                  ],
                ),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      _webrtcVideoReady
                          ? 'LIVE · WebRTC · фактические параметры ниже'
                          : (_remoteScreenFrame.value != null
                                ? 'JPEG PREVIEW · LIVE: $_webrtcStatus'
                                : 'LIVE: $_webrtcStatus'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 9,
                        color: _webrtcVideoReady
                            ? Colors.greenAccent
                            : Colors.white54,
                      ),
                    ),
                  ),
                  if (_connected && !_webrtcNegotiating && !_webrtcVideoReady)
                    TextButton.icon(
                      onPressed: _requestLiveVideo,
                      icon: const Icon(Icons.refresh, size: 14),
                      label: const Text(
                        'ПОВТОРИТЬ LIVE',
                        style: TextStyle(fontSize: 9),
                      ),
                    ),
                ],
              ),
              Theme(
                data: Theme.of(context).copyWith(
                  dividerColor: const Color(0xFF392451),
                ),
                child: ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  childrenPadding: const EdgeInsets.only(bottom: 8),
                  dense: true,
                  title: Text(
                    'Настройки LIVE · ${_streamProfile.label}',
                    style: const TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFFD8B4FE),
                    ),
                  ),
                  children: [
                    DropdownButtonFormField<RemoteStreamProfile>(
                      value: _streamProfile,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Профиль видеопотока',
                        isDense: true,
                        border: OutlineInputBorder(),
                        helperText: 'Изменение применяется при следующем запуске LIVE.',
                      ),
                      items: RemoteStreamProfile.values
                          .map(
                            (profile) => DropdownMenuItem<RemoteStreamProfile>(
                              value: profile,
                              child: Text(
                                profile.label,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          )
                          .toList(growable: false),
                      onChanged: (profile) {
                        if (profile == null) return;
                        setState(() => _streamProfile = profile);
                        unawaited(_persistRemoteStreamSettings());
                      },
                    ),
                    const Padding(
                      padding: EdgeInsets.only(top: 8),
                      child: Text(
                        'LIVE подключается автоматически. Курсор ПК показывается только в Trackpad; в Direct палец управляет касаниями без стрелки.',
                        style: TextStyle(fontSize: 10, color: Colors.white60),
                      ),
                    ),
                  ],
                ),
              ),
              if (_webrtcVideoReady && _webrtcStatsLine.isNotEmpty)
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    _webrtcStatsLine,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 9,
                      color: Color(0xFFBBA6D0),
                    ),
                  ),
                ),
              _screenSurface(fullScreen: false),
            ],
          );
        },
      ),
    );
  }

  Widget _buildKeyboardPanel() => ListView(
    padding: const EdgeInsets.all(12),
    children: [
      Row(
        children: [
          const Expanded(
            child: Text(
              'Клавиатура удалённого ПК',
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
            ),
          ),
          TextButton(
            onPressed: _connected
                ? () async {
                    for (final modifier in _latchedModifiers.toList()) {
                      try {
                        await _client?.sendKey(modifier, false);
                      } on Object {
                        /* best effort */
                      }
                    }
                    if (mounted) setState(() => _latchedModifiers.clear());
                  }
                : null,
            child: const Text('Сброс модификаторов'),
          ),
        ],
      ),
      if (!_connected)
        const Text('Подключись к хосту, чтобы отправлять клавиши.')
      else
        KeyboardPanel(
          latchedModifiers: _latchedModifiers,
          onKey: _applyVirtualKey,
          onSendText: _sendKeyboardText,
          onClose: () {},
        ),
      const SizedBox(height: 10),
      const Text(
        'Буквы и обычный текст вводятся нативной клавиатурой телефона. Специальные клавиши и F1–F12 отправляются отдельно.',
        style: TextStyle(fontSize: 11, color: Colors.white60),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 5,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final availableHeight = constraints.maxHeight.isFinite
              ? constraints.maxHeight
              : MediaQuery.of(context).size.height;
          final isLandscape =
              MediaQuery.orientationOf(context) == Orientation.landscape &&
              availableHeight < 600;
          final isWideLandscape =
              MediaQuery.orientationOf(context) == Orientation.landscape &&
              !isLandscape;
          if (isLandscape) {
            return SafeArea(
              child: Column(
                children: [
                  Material(
                    color: const Color(0xFF100D16),
                    child: SizedBox(
                      height: 42,
                      child: Row(
                        children: [
                          Icon(
                            _connected ? Icons.link : Icons.link_off,
                            size: 17,
                            color: _connected
                                ? Colors.greenAccent
                                : Colors.white54,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              _connected ? 'HOST ONLINE' : 'HOST OFFLINE',
                              style: const TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          SegmentedButton<bool>(
                            showSelectedIcon: false,
                            style: const ButtonStyle(
                              visualDensity: VisualDensity.compact,
                              textStyle: WidgetStatePropertyAll(
                                TextStyle(fontSize: 10),
                              ),
                            ),
                            segments: const [
                              ButtonSegment<bool>(
                                value: false,
                                label: Text('Direct'),
                              ),
                              ButtonSegment<bool>(
                                value: true,
                                label: Text('Trackpad'),
                              ),
                            ],
                            selected: {_trackpadEnabled},
                            onSelectionChanged: (value) => unawaited(_setTrackpadEnabled(value.first)),
                          ),
                          const SizedBox(width: 4),
                          ValueListenableBuilder<Matrix4>(
                            valueListenable: _screenTransformation,
                            builder: (context, matrix, _) => Text(
                              '${matrix.getMaxScaleOnAxis().toStringAsFixed(1)}×',
                              style: const TextStyle(
                                fontSize: 10,
                                color: Color(0xFFD8B4FE),
                              ),
                            ),
                          ),
                          _resetScreenZoomControl(compact: true),
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            constraints: const BoxConstraints.tightFor(
                              width: 34,
                              height: 34,
                            ),
                            padding: EdgeInsets.zero,
                            tooltip: 'Настройки соединения',
                            onPressed: () => showModalBottomSheet<void>(
                              context: context,
                              isScrollControlled: true,
                              backgroundColor: const Color(0xF2171220),
                              builder: (sheetContext) => SafeArea(
                                child: SingleChildScrollView(
                                  child: _connectionCard(),
                                ),
                              ),
                            ),
                            icon: const Icon(Icons.settings, size: 18),
                          ),
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            constraints: const BoxConstraints.tightFor(
                              width: 34,
                              height: 34,
                            ),
                            padding: EdgeInsets.zero,
                            tooltip: 'Клавиатура ПК',
                            onPressed: _connected ? _openKeyboardOverlay : null,
                            icon: const Icon(
                              Icons.keyboard_alt_outlined,
                              size: 18,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  Expanded(child: _screenSurface(fullScreen: true)),
                ],
              ),
            );
          }

          // Portrait and desktop keep the full tool navigation. The connection
          // card is scrollable and capped so the workspace cannot overflow.
          final headerMaxHeight = availableHeight * 0.50;
          return Column(
            children: [
              if (isWideLandscape)
                Material(
                  color: const Color(0xFF100D16),
                  child: SizedBox(
                    height: 42,
                    child: Row(
                      children: [
                        const SizedBox(width: 12),
                        const Icon(Icons.home_outlined, size: 17),
                        const SizedBox(width: 8),
                        const Text(
                          'ГЛАВНАЯ',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.6,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ConstrainedBox(
                constraints: BoxConstraints(maxHeight: headerMaxHeight),
                child: SingleChildScrollView(
                  physics: const ClampingScrollPhysics(),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
                        child: _connectionCard(),
                      ),
                      _buildScreenPreview(),
                    ],
                  ),
                ),
              ),
              Material(
                color: const Color(0xFF100D16),
                child: const TabBar(
                  isScrollable: true,
                  tabs: [
                    Tab(
                      icon: Icon(Icons.desktop_windows_outlined),
                      text: 'Экран',
                    ),
                    Tab(icon: Icon(Icons.folder_copy), text: 'Файлы'),
                    Tab(icon: Icon(Icons.content_paste), text: 'Буфер'),
                    Tab(icon: Icon(Icons.terminal), text: 'Терминал'),
                    Tab(
                      icon: Icon(Icons.keyboard_alt_outlined),
                      text: 'Клавиатура',
                    ),
                  ],
                ),
              ),
              Expanded(
                child: TabBarView(
                  children: [
                    _buildRemotePanel(),
                    _buildFilesPanel(),
                    _buildClipboardPanel(),
                    _buildTerminalPanel(),
                    _buildKeyboardPanel(),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
