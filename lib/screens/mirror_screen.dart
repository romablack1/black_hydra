import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/connection_service.dart';

class MirrorScreen extends StatefulWidget {
  const MirrorScreen({super.key, this.autoDiscover = true});

  final bool autoDiscover;

  @override
  State<MirrorScreen> createState() => _MirrorScreenState();
}

class _MirrorScreenState extends State<MirrorScreen> {
  final _pairAddress = TextEditingController();
  final _pairingCode = TextEditingController();
  final _connectAddress = TextEditingController();
  int _size = 1280;
  int _bitrate = 4;
  int _fps = 30;
  bool _busy = false;
  bool _refreshing = false;
  bool _scrcpyRunning = false;
  bool _forwardAudio = true;
  ManagedProcessSnapshot _scrcpySession = ConnectionService.scrcpySession.value;
  String? _adbError;
  List<AdbDevice> _devices = const <AdbDevice>[];
  String? _selectedSerial;

  bool get _isDesktop =>
      Platform.isWindows || Platform.isLinux || Platform.isMacOS;

  String get _command => <String>[
    'scrcpy',
    if (_selectedSerial != null && _selectedSerial!.isNotEmpty)
      '--serial=$_selectedSerial',
    if ((_selectedSerial == null || _selectedSerial!.isEmpty) &&
        _connectAddress.text.trim().isNotEmpty)
      '--tcpip=${_connectAddress.text.trim()}',
    '--max-size=$_size',
    '--video-bit-rate=${_bitrate}M',
    '--max-fps=$_fps',
    if (!_forwardAudio) '--no-audio',
  ].join(' ');

  @override
  void initState() {
    super.initState();
    _connectAddress.addListener(_onConnectAddressChanged);
    _scrcpyRunning = ConnectionService.isScrcpyRunning;
    _scrcpySession = ConnectionService.scrcpySession.value;
    ConnectionService.scrcpyRunning.addListener(_syncScrcpyState);
    ConnectionService.scrcpySession.addListener(_syncScrcpySession);
    if (_isDesktop && widget.autoDiscover) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_refreshDevices(silent: true));
      });
    }
  }

  void _onConnectAddressChanged() {
    if (mounted) setState(() {});
  }

  void _syncScrcpyState() {
    if (!mounted || _scrcpyRunning == ConnectionService.isScrcpyRunning) return;
    setState(() => _scrcpyRunning = ConnectionService.isScrcpyRunning);
  }

  void _syncScrcpySession() {
    if (!mounted) return;
    final next = ConnectionService.scrcpySession.value;
    if (identical(next, _scrcpySession)) return;
    setState(() => _scrcpySession = next);
  }

  @override
  void dispose() {
    ConnectionService.scrcpyRunning.removeListener(_syncScrcpyState);
    ConnectionService.scrcpySession.removeListener(_syncScrcpySession);
    _connectAddress.removeListener(_onConnectAddressChanged);
    _pairAddress.dispose();
    _pairingCode.dispose();
    _connectAddress.dispose();
    if (ConnectionService.isScrcpyRunning) {
      unawaited(ConnectionService.stopScrcpySession());
    }
    super.dispose();
  }

  Future<void> _refreshDevices({bool silent = false}) async {
    if (!_isDesktop || _refreshing) return;
    setState(() {
      _refreshing = true;
      _adbError = null;
    });
    try {
      final devices = await ConnectionService.listAdbDevices();
      final ready = devices.where((device) => device.isReady).toList();
      final nextSelection =
          ready.any((device) => device.serial == _selectedSerial)
          ? _selectedSerial
          : (ready.length == 1 ? ready.single.serial : null);
      if (!mounted) return;
      setState(() {
        _devices = devices;
        _selectedSerial = nextSelection;
        _scrcpyRunning = ConnectionService.isScrcpyRunning;
      });
      if (!silent) {
        _message(
          ready.isEmpty
              ? 'ADB запущен, но готовых устройств не найдено. Проверь USB debugging или Wireless Debugging.'
              : 'Найдено устройств: ${devices.length}; готово к scrcpy: ${ready.length}.',
        );
      }
    } on ProcessException catch (error) {
      if (mounted) {
        setState(() {
          _devices = const <AdbDevice>[];
          _selectedSerial = null;
          _adbError = 'ADB не найден или не запускается: ${error.message}';
        });
      }
      if (!silent) _message(_adbError!);
    } on Object catch (error) {
      if (mounted) setState(() => _adbError = error.toString());
      if (!silent) _message(error.toString());
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  Future<void> _pair() async {
    setState(() => _busy = true);
    try {
      final result = await ConnectionService.pairAdbDevice(
        _pairAddress.text,
        _pairingCode.text,
      );
      if (!mounted) return;
      _pairingCode.clear();
      _message(
        '$result Затем подключись к адресу Wireless Debugging (IP address & Port).',
      );
      await _refreshDevices(silent: true);
    } on Object catch (error) {
      if (mounted) _message('ADB pairing: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _connectWifi() async {
    setState(() => _busy = true);
    try {
      final result = await ConnectionService.connectAdbDevice(
        _connectAddress.text,
      );
      if (!mounted) return;
      _message(result);
      await _refreshDevices(silent: true);
    } on Object catch (error) {
      if (mounted) _message('ADB connect: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _copyCommand() async {
    await Clipboard.setData(ClipboardData(text: _command));
    _message(
      'Команда scrcpy скопирована. Выполни её на принимающем компьютере.',
    );
  }

  Future<void> _run() async {
    if (!_isDesktop) {
      await _copyCommand();
      return;
    }
    final ready = _devices.where((device) => device.isReady).toList();
    final selected = _selectedSerial;
    final address = _connectAddress.text.trim();
    if (selected == null && address.isEmpty && ready.length > 1) {
      _message('Выбери устройство из списка ADB перед запуском scrcpy.');
      return;
    }
    if (ready.isEmpty && address.isEmpty) {
      _message(
        'Нет готовых ADB-устройств. Подключи телефон по USB/Wireless Debugging или укажи IP:порт.',
      );
      return;
    }

    setState(() => _busy = true);
    try {
      final message = await ConnectionService.startScrcpySession(
        maxSize: _size,
        bitRateMbps: _bitrate,
        fps: _fps,
        serial: selected ?? (ready.length == 1 ? ready.single.serial : null),
        ipAddress: selected == null && address.isNotEmpty ? address : null,
        forwardAudio: _forwardAudio,
      );
      if (mounted) {
        setState(() => _scrcpyRunning = ConnectionService.isScrcpyRunning);
        _message(message);
      }
    } on ProcessException catch (error) {
      if (mounted) {
        _message(
          'Не найден scrcpy. Установи официальный scrcpy и ADB: ${error.message}',
        );
      }
    } on Object catch (error) {
      if (mounted) _message(error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _stop() async {
    setState(() => _busy = true);
    try {
      final message = await ConnectionService.stopScrcpySession();
      if (mounted) {
        setState(() => _scrcpyRunning = ConnectionService.isScrcpyRunning);
        _message(message);
      }
    } on Object catch (error) {
      if (mounted) _message(error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restart() async {
    setState(() => _busy = true);
    try {
      final message = await ConnectionService.restartScrcpySession();
      if (mounted) {
        setState(() {
          _scrcpyRunning = ConnectionService.isScrcpyRunning;
          _scrcpySession = ConnectionService.scrcpySession.value;
        });
        _message(message);
      }
    } on Object catch (error) {
      if (mounted) _message('Перезапуск scrcpy: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _message(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Widget _adbStatusCard() {
    final readyCount = _devices.where((device) => device.isReady).length;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'ADB-устройства',
                    style: TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
                Text(
                  '$readyCount готово / ${_devices.length} всего',
                  style: const TextStyle(fontSize: 11, color: Colors.white70),
                ),
                IconButton(
                  tooltip: 'Обновить список ADB',
                  onPressed: _busy || _refreshing
                      ? null
                      : () => _refreshDevices(),
                  icon: _refreshing
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.refresh),
                ),
              ],
            ),
            if (_adbError != null)
              Text(
                _adbError!,
                style: const TextStyle(
                  color: Colors.orangeAccent,
                  fontSize: 12,
                ),
              ),
            if (_devices.isEmpty && _adbError == null)
              const Text(
                'Устройств пока нет. Подключи телефон по USB, включи USB debugging и подтверди RSA-запрос на телефоне.',
                style: TextStyle(fontSize: 12, color: Colors.white70),
              ),
            if (_devices.isNotEmpty) ...[
              DropdownButtonFormField<String>(
                value: _selectedSerial,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Устройство для зеркалирования',
                ),
                hint: const Text('Выбери устройство со статусом device'),
                items: _devices
                    .map(
                      (device) => DropdownMenuItem<String>(
                        value: device.serial,
                        enabled: device.isReady,
                        child: Text(
                          '${device.displayName}${device.isReady ? '' : ' · ${device.state}'}',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    )
                    .toList(),
                onChanged: _busy
                    ? null
                    : (value) => setState(() => _selectedSerial = value),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _wirelessPairingCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Wireless Debugging',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 6),
            const Text(
              'На Android открой Для разработчиков → Беспроводная отладка → Сопряжение с помощью кода. Сначала выполни pairing, затем отдельно подключись к основному IP-адресу и порту устройства.',
              style: TextStyle(fontSize: 11, color: Colors.white70),
            ),
            const SizedBox(height: 10),
            TextField(
              key: const ValueKey<String>('mirror-pair-address'),
              controller: _pairAddress,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(
                labelText: 'Адрес сопряжения host:port',
                hintText: '192.168.31.24:37123',
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const ValueKey<String>('mirror-pairing-code'),
                    controller: _pairingCode,
                    keyboardType: TextInputType.number,
                    maxLength: 6,
                    decoration: const InputDecoration(
                      labelText: 'Код сопряжения',
                      counterText: '',
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton.tonal(
                  onPressed: _busy ? null : _pair,
                  child: const Text('Pair'),
                ),
              ],
            ),
            const SizedBox(height: 10),
            TextField(
              key: const ValueKey<String>('mirror-connect-address'),
              controller: _connectAddress,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(
                labelText: 'Адрес подключения host:port',
                hintText: '192.168.31.24:5555',
                helperText: 'Укажи основной адрес и порт из раздела Wireless Debugging.',
              ),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _busy ? null : _connectWifi,
              icon: const Icon(Icons.wifi),
              label: const Text('Подключить ADB по Wi-Fi'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final canLaunch =
        _isDesktop &&
        (_devices.any((device) => device.isReady) ||
            _connectAddress.text.trim().isNotEmpty);
    return Scaffold(
      appBar: AppBar(title: const Text('Телефон → компьютер')),
      body: ListView(
        padding: const EdgeInsets.all(18),
        children: [
          const Card(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.screen_share_outlined,
                    size: 34,
                    color: Color(0xFFBD83FF),
                  ),
                  SizedBox(height: 10),
                  Text(
                    'Зеркалирование через scrcpy',
                    style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
                  ),
                  SizedBox(height: 6),
                  Text(
                    'Телефон → компьютер. BLACK HYDRA обнаруживает Android-устройства через ADB, запускает scrcpy отдельным процессом и позволяет завершить этот процесс из приложения.',
                  ),
                ],
              ),
            ),
          ),
          if (_isDesktop) ...[_adbStatusCard(), _wirelessPairingCard()],
          const SizedBox(height: 8),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: _forwardAudio,
            onChanged: (value) => setState(() => _forwardAudio = value ?? true),
            title: const Text('Передавать звук телефона на компьютер'),
            subtitle: const Text(
              'scrcpy: Android 11+; на Android 11 экран должен быть разблокирован при старте. По умолчанию звук включён.',
            ),
            controlAffinity: ListTileControlAffinity.leading,
          ),
          Text('Максимальный размер: $_size px'),
          Slider(
            value: _size.toDouble(),
            min: 640,
            max: 2560,
            divisions: 6,
            onChanged: (value) => setState(() => _size = value.round()),
          ),
          Text('Битрейт: $_bitrate Мбит/с'),
          Slider(
            value: _bitrate.toDouble(),
            min: 1,
            max: 16,
            divisions: 15,
            onChanged: (value) => setState(() => _bitrate = value.round()),
          ),
          Text('Частота кадров: $_fps FPS'),
          SegmentedButton<int>(
            key: const ValueKey<String>('mirror-fps-selector'),
            segments: const [
              ButtonSegment(value: 15, label: Text('15')),
              ButtonSegment(value: 30, label: Text('30')),
              ButtonSegment(value: 60, label: Text('60')),
            ],
            selected: {_fps},
            onSelectionChanged: (selection) =>
                setState(() => _fps = selection.first),
          ),
          const SizedBox(height: 12),
          SelectableText(
            _command,
            key: const ValueKey<String>('mirror-scrcpy-command'),
            style: const TextStyle(fontFamily: 'monospace'),
          ),
          const SizedBox(height: 12),
          if (_isDesktop && _scrcpyRunning)
            FilledButton.icon(
              onPressed: _busy ? null : _stop,
              icon: const Icon(Icons.stop),
              label: const Text('ОСТАНОВИТЬ SCRCPY'),
              style: FilledButton.styleFrom(
                backgroundColor: Colors.red.shade800,
              ),
            )
          else
            FilledButton.icon(
              onPressed: _busy || (_isDesktop && !canLaunch) ? null : _run,
              icon: _busy
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.play_arrow),
              label: Text(
                _isDesktop ? 'ЗАПУСТИТЬ SCRCPY' : 'СКОПИРОВАТЬ ДЛЯ ПК',
              ),
            ),
          if (_scrcpySession.pid != null)
            OutlinedButton.icon(
              onPressed: _busy ? null : _restart,
              icon: const Icon(Icons.restart_alt),
              label: const Text('ПЕРЕЗАПУСТИТЬ SCRCPY С ТЕМИ ЖЕ ПАРАМЕТРАМИ'),
            ),
          if (_scrcpySession.pid != null ||
              _scrcpySession.recentOutput.isNotEmpty ||
              _scrcpySession.exitCode != null)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'scrcpy · ${_scrcpySession.running ? 'работает' : 'завершён'} · PID ${_scrcpySession.pid ?? '—'}',
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                    if (_scrcpySession.exitCode != null)
                      Text('Exit code: ${_scrcpySession.exitCode}'),
                    if (_scrcpySession.recentOutput.isNotEmpty)
                      SelectableText(
                        _scrcpySession.recentOutput,
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 10,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          OutlinedButton.icon(
            onPressed: _copyCommand,
            icon: const Icon(Icons.copy),
            label: const Text('Скопировать команду'),
          ),
          const SizedBox(height: 10),
          Text(
            'USB: подтверди RSA-ключ на телефоне. Wi-Fi: используй штатный Android Wireless Debugging pairing и адрес подключения. Не выставляй ADB 5555 в Интернет. На Android 11+ scrcpy может передавать звук; поддержка зависит от версии Android и приложения-источника. BLACK HYDRA управляет локальным процессом, выводит последние логи и exit code.',
            style: TextStyle(
              fontSize: 11,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}
