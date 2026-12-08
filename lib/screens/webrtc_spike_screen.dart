import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../services/remote_webrtc_session.dart';

/// Separate, explicitly experimental WebRTC spike. It does not replace the
/// production WSS/JPEG/PCM remote-control channel.
class WebRtcSpikeScreen extends StatefulWidget {
  const WebRtcSpikeScreen({super.key});

  @override
  State<WebRtcSpikeScreen> createState() => _WebRtcSpikeScreenState();
}

class _WebRtcSpikeScreenState extends State<WebRtcSpikeScreen> {
  final HydraWebRtcSession _session = HydraWebRtcSession();
  final TextEditingController _iceServers = TextEditingController();
  final TextEditingController _offer = TextEditingController();
  final TextEditingController _answer = TextEditingController();
  bool _busy = false;
  String _status = 'Сессия не создана';
  String? _error;
  bool _hostPrepared = false;
  bool _clientPrepared = false;
  List<Map<String, dynamic>> _stats = const <Map<String, dynamic>>[];

  @override
  void initState() {
    super.initState();
    _session.onStateChanged = () {
      if (mounted) setState(() => _status = _session.connectionState);
    };
    unawaited(
      _session
          .initializeRenderer()
          .then((_) {
            if (mounted) setState(() {});
          })
          .catchError((Object error) {
            if (mounted) setState(() => _error = error.toString());
          }),
    );
  }

  @override
  void dispose() {
    _session.onStateChanged = null;
    _iceServers.dispose();
    _offer.dispose();
    _answer.dispose();
    unawaited(_session.close());
    super.dispose();
  }

  List<Map<String, dynamic>> _readIceServers() {
    final value = _iceServers.text.trim();
    if (value.isEmpty) return const <Map<String, dynamic>>[];
    final decoded = jsonDecode(value);
    if (decoded is! List) {
      throw const FormatException(
        'ICE-конфигурация должна быть JSON-массивом.',
      );
    }
    return decoded
        .map((item) {
          if (item is! Map)
            throw const FormatException('Элемент ICE должен быть объектом.');
          final server = Map<String, dynamic>.from(item);
          if (server['urls'] == null) {
            throw const FormatException('У ICE-сервера отсутствует поле urls.');
          }
          return server;
        })
        .toList(growable: false);
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } on Object catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _startHost() => _run(() async {
    await _session.startHostCapture(iceServers: _readIceServers());
    final offer = await _session.createOffer();
    _offer.text = offer;
    setState(() {
      _hostPrepared = true;
      _clientPrepared = false;
      _answer.clear();
      _status = 'HOST offer готов. Передай его на CLIENT.';
    });
  });

  Future<void> _startClient() => _run(() async {
    final answer = await _session.acceptOfferAndCreateAnswer(
      _offer.text,
      captureMicrophone: true,
      iceServers: _readIceServers(),
    );
    _answer.text = answer;
    setState(() {
      _clientPrepared = true;
      _status = 'CLIENT answer готов. Передай его на HOST.';
    });
  });

  Future<void> _applyAnswer() => _run(() async {
    await _session.applyAnswer(_answer.text);
    setState(() => _status = 'SDP answer применён; ожидается ICE-соединение.');
  });

  Future<void> _copy(TextEditingController controller, String label) async {
    if (controller.text.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: controller.text));
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('$label скопирован.')));
    }
  }

  Future<void> _captureStats() => _run(() async {
    final snapshot = await _session.getStatsSnapshot();
    setState(() => _stats = snapshot);
  });

  Future<void> _reset() => _run(() async {
    await _session.reset();
    _stats = const <Map<String, dynamic>>[];
    _offer.clear();
    _answer.clear();
    setState(() {
      _hostPrepared = false;
      _clientPrepared = false;
      _status = 'Сброшено';
    });
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('WebRTC · эксперимент'),
        actions: [
          IconButton(
            tooltip: 'Сбросить сессию',
            onPressed: _busy ? null : _reset,
            icon: const Icon(Icons.restart_alt),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Row(
                    children: [
                      Icon(Icons.science, color: Color(0xFFD8B4FE)),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Отдельный транспортный spike',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Пока используется ручной обмен SDP offer/answer между двумя устройствами. ICE-кандидаты включаются в SDP после сбора. Эта лаборатория не заменяет основной WSS/JPEG/PCM Remote Control и не подключена к его кнопке «Пульт».',
                    style: TextStyle(fontSize: 12),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _iceServers,
                    minLines: 1,
                    maxLines: 4,
                    autocorrect: false,
                    decoration: const InputDecoration(
                      labelText: 'ICE servers JSON (необязательно)',
                      hintText: '[{"urls":"stun:stun.example.net:3478"}]',
                      helperText: 'Для одной домашней LAN можно начать без STUN. TURN указывай только свой или разрешённый сервер.',
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _busy ? null : _startHost,
                          icon: const Icon(Icons.desktop_windows),
                          label: const Text('HOST · ЗАХВАТ ЭКРАНА'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: _busy ? null : _startClient,
                          icon: const Icon(Icons.phone_android),
                          label: const Text('CLIENT · ПРИНЯТЬ OFFER + MIC'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Состояние: $_status',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (_busy) const LinearProgressIndicator(),
                  if (_error != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      _error!,
                      style: const TextStyle(
                        color: Colors.redAccent,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          _sdpCard(
            title: 'SDP OFFER · HOST → CLIENT',
            controller: _offer,
            editable: !_hostPrepared,
          ),
          _sdpCard(
            title: 'SDP ANSWER · CLIENT → HOST',
            controller: _answer,
            editable: !_clientPrepared,
          ),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: _busy || !_hostPrepared || _answer.text.isEmpty
                  ? null
                  : _applyAnswer,
              icon: const Icon(Icons.check_circle_outline),
              label: const Text('HOST · ПРИМЕНИТЬ ANSWER'),
            ),
          ),
          const SizedBox(height: 12),
          const Text(
            'Удалённое видео',
            style: TextStyle(fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 8),
          Container(
            height: 240,
            decoration: BoxDecoration(
              color: const Color(0xFF08070D),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFF3B2A4D)),
            ),
            clipBehavior: Clip.antiAlias,
            child: _session.rendererReady
                ? RTCVideoView(
                    _session.remoteRenderer,
                    objectFit:
                        RTCVideoViewObjectFit.RTCVideoViewObjectFitContain,
                  )
                : const Center(child: CircularProgressIndicator()),
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: _busy || !_session.isStarted ? null : _captureStats,
              icon: const Icon(Icons.monitor_heart_outlined),
              label: const Text('СНЯТЬ WEBRTC STATS'),
            ),
          ),
          if (_stats.isNotEmpty) ...[
            const SizedBox(height: 8),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: SelectableText(
                  const JsonEncoder.withIndent('  ').convert(_stats),
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 10),
                ),
              ),
            ),
          ],
          const SizedBox(height: 12),
          const Card(
            child: Padding(
              padding: EdgeInsets.all(12),
              child: Text(
                'Ограничения текущего spike: нет автоматического signaling через HydraHostServer, нет TURN-сервера в комплекте, нет замеров FPS/latency и нет подтверждения H.264/Opus для конкретного устройства. На HOST видео берётся через системный picker; системный звук остаётся на текущем PCM/WSS fallback. Микрофон CLIENT запрашивает Android-разрешение. Для мобильной сети за NAT может потребоваться разрешённый TURN.',
                style: TextStyle(fontSize: 11, color: Colors.white70),
              ),
            ),
          ),
          const SizedBox(height: 14),
        ],
      ),
    );
  }

  Widget _sdpCard({
    required String title,
    required TextEditingController controller,
    required bool editable,
  }) => Card(
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
              IconButton(
                tooltip: 'Скопировать SDP',
                onPressed: controller.text.isEmpty
                    ? null
                    : () => _copy(controller, title),
                icon: const Icon(Icons.copy),
              ),
            ],
          ),
          TextField(
            controller: controller,
            readOnly: !editable,
            minLines: 3,
            maxLines: 7,
            autocorrect: false,
            enableSuggestions: false,
            style: const TextStyle(fontFamily: 'monospace', fontSize: 10),
            decoration: InputDecoration(
              hintText: editable
                  ? 'Вставь сюда SDP JSON или создай его кнопкой выше…'
                  : 'SDP сформирован…',
            ),
          ),
        ],
      ),
    ),
  );
}
