import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/connection_profile.dart';
import '../services/connection_service.dart';

class GameScreen extends StatefulWidget {
  const GameScreen({super.key, this.profile});
  final ConnectionProfile? profile;

  @override
  State<GameScreen> createState() => _GameScreenState();
}

class _GameScreenState extends State<GameScreen> {
  late final TextEditingController _host;
  late final TextEditingController _sunshinePort;
  late final TextEditingController _appName;
  int _quality = 1;
  bool _busy = false;
  bool _checkingSunshine = false;
  bool _checkingLocalSunshine = false;
  bool _checkingMoonlightApps = false;
  bool _checkingMoonlightClient = false;
  bool _discoveringSunshine = false;
  PortCheckResult? _sunshinePortResult;
  SunshineHostDiagnostics? _localSunshine;
  ManagedProcessSnapshot _moonlightSnapshot = const ManagedProcessSnapshot();
  String? _moonlightAppsSummary;
  List<SunshineDiscoveredHost> _discoveredSunshine =
      const <SunshineDiscoveredHost>[];

  static const _qualities =
      <
        ({String name, String details, int bitrate, String resolution, int fps})
      >[
        (
          name: 'Эконом',
          details: '720p · 30 FPS · 4 Мбит/с',
          bitrate: 4,
          resolution: '1280x720',
          fps: 30,
        ),
        (
          name: 'Баланс',
          details: '1080p · 30 FPS · 8 Мбит/с',
          bitrate: 8,
          resolution: '1920x1080',
          fps: 30,
        ),
        (
          name: 'Плавно',
          details: '1080p · 60 FPS · 15 Мбит/с',
          bitrate: 15,
          resolution: '1920x1080',
          fps: 60,
        ),
      ];

  @override
  void initState() {
    super.initState();
    _host = TextEditingController(text: widget.profile?.serverUrl ?? '');
    _sunshinePort = TextEditingController(text: '47990');
    _appName = TextEditingController(text: 'Desktop');
    _moonlightSnapshot = ConnectionService.moonlightSession.value;
    ConnectionService.moonlightSession.addListener(_syncMoonlightSession);
  }

  @override
  void dispose() {
    ConnectionService.moonlightSession.removeListener(_syncMoonlightSession);
    _host.dispose();
    _sunshinePort.dispose();
    _appName.dispose();
    super.dispose();
  }

  void _syncMoonlightSession() {
    if (!mounted) return;
    final next = ConnectionService.moonlightSession.value;
    if (identical(next, _moonlightSnapshot)) return;
    setState(() => _moonlightSnapshot = next);
  }

  Future<void> _discoverSunshineHosts() async {
    if (!Platform.isLinux) {
      _message(
        'Автоматическое mDNS-обнаружение через Avahi сейчас доступно на Linux.',
      );
      return;
    }
    setState(() {
      _discoveringSunshine = true;
      _discoveredSunshine = const <SunshineDiscoveredHost>[];
    });
    try {
      final hosts = await ConnectionService.discoverSunshineHosts();
      if (!mounted) return;
      setState(() => _discoveredSunshine = hosts);
      _message(
        hosts.isEmpty
            ? 'Sunshine по mDNS не найден. Проверь Avahi и нахождение устройств в одной локальной сети.'
            : 'Обнаружено Sunshine-хостов: ${hosts.length}.',
      );
    } on Object catch (error) {
      if (mounted) _message('mDNS Sunshine: $error');
    } finally {
      if (mounted) setState(() => _discoveringSunshine = false);
    }
  }

  Future<void> _inspectLocalSunshine() async {
    setState(() => _checkingLocalSunshine = true);
    try {
      final result = await ConnectionService.inspectSunshineHost();
      if (mounted) setState(() => _localSunshine = result);
    } on Object catch (error) {
      if (mounted) _message('Диагностика локального Sunshine: $error');
    } finally {
      if (mounted) setState(() => _checkingLocalSunshine = false);
    }
  }

  Future<void> _pairMoonlightHost() async {
    if (Platform.isAndroid) {
      _message(
        'На Android открой Moonlight и добавь адрес кнопкой +. CLI-сопряжение доступно на desktop.',
      );
      return;
    }
    final host = _normalizedMoonlightHost();
    if (host.isEmpty) {
      _message('Сначала введи IP-адрес или DNS-имя Sunshine-хоста.');
      return;
    }
    setState(() => _busy = true);
    try {
      final result = await ConnectionService.pairMoonlightHost(host);
      if (mounted)
        _message(
          '$result В отдельном окне Moonlight появится PIN; введи его в панели Sunshine на HOST.',
        );
    } on Object catch (error) {
      if (mounted) _message('Moonlight pairing: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _listMoonlightApps() async {
    if (Platform.isAndroid) {
      _message(
        'Список приложений через Moonlight CLI доступен на desktop. На Android открой список внутри Moonlight.',
      );
      return;
    }
    final host = _normalizedMoonlightHost();
    if (host.isEmpty) {
      _message('Сначала введи IP-адрес или DNS-имя Sunshine-хоста.');
      return;
    }
    setState(() {
      _checkingMoonlightApps = true;
      _moonlightAppsSummary = null;
    });
    try {
      final output = await ConnectionService.listMoonlightApps(host);
      if (mounted) setState(() => _moonlightAppsSummary = output);
    } on Object catch (error) {
      if (mounted)
        setState(() => _moonlightAppsSummary = 'Проверка не удалась: $error');
    } finally {
      if (mounted) setState(() => _checkingMoonlightApps = false);
    }
  }

  Future<void> _startMoonlightStream() async {
    if (Platform.isAndroid) {
      await _launchMoonlight();
      return;
    }
    final host = _normalizedMoonlightHost();
    if (host.isEmpty) {
      _message('Сначала введи IP-адрес или DNS-имя Sunshine-хоста.');
      return;
    }
    final quality = _qualities[_quality];
    setState(() => _busy = true);
    try {
      final result = await ConnectionService.startMoonlightStream(
        host: host,
        appName: _appName.text,
        resolution: quality.resolution,
        fps: quality.fps,
        bitRateKbps: quality.bitrate * 1000,
      );
      if (mounted) _message(result);
    } on Object catch (error) {
      if (mounted) _message('Запуск Moonlight stream: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _stopMoonlight() async {
    setState(() => _busy = true);
    try {
      final result = await ConnectionService.stopMoonlightSession();
      if (mounted) _message(result);
    } on Object catch (error) {
      if (mounted) _message('Остановка Moonlight: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _normalizedMoonlightHost() {
    final raw = _host.text.trim();
    if (raw.isEmpty) return '';
    final hasExplicitScheme = raw.contains('://');
    final parsed = Uri.tryParse(hasExplicitScheme ? raw : 'https://$raw');
    if (parsed == null || parsed.host.isEmpty) return raw;
    final normalizedHost = parsed.host.contains(':')
        ? '[${parsed.host}]'
        : parsed.host;
    final isDefaultSchemePort =
        hasExplicitScheme &&
        parsed.hasPort &&
        ((parsed.scheme == 'https' && parsed.port == 443) ||
            (parsed.scheme == 'http' && parsed.port == 80));
    return parsed.hasPort && !isDefaultSchemePort
        ? '$normalizedHost:${parsed.port}'
        : normalizedHost;
  }

  Future<void> _launchMoonlight() async {
    final host = _normalizedMoonlightHost();
    if (host.isEmpty) {
      _message('Сначала введи корректный адрес домашнего хоста.');
      return;
    }
    await Clipboard.setData(ClipboardData(text: host));
    setState(() => _busy = true);
    try {
      if (Platform.isAndroid) {
        const channel = MethodChannel('black_hydra/platform');
        await channel.invokeMethod<void>('launchMoonlight');
      } else {
        final message = await ConnectionService.launchMoonlight();
        if (mounted)
          _message('$message Адрес хоста скопирован в буфер обмена.');
      }
    } on PlatformException catch (error) {
      if (mounted)
        _message(
          '${error.message ?? 'Не удалось открыть Moonlight.'} Адрес хоста уже скопирован.',
        );
    } on Object catch (error) {
      if (mounted) _message('${error.toString()} Адрес хоста уже скопирован.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _checkSunshinePort() async {
    final raw = _host.text.trim();
    final parsed = Uri.tryParse(raw.contains('://') ? raw : 'https://$raw');
    if (parsed == null || parsed.host.isEmpty) {
      _message('Проверь адрес хоста.');
      return;
    }
    final port = int.tryParse(_sunshinePort.text.trim());
    if (port == null || port < 1 || port > 65535) {
      _message('Порт панели должен быть от 1 до 65535.');
      return;
    }
    setState(() {
      _checkingSunshine = true;
      _sunshinePortResult = null;
    });
    try {
      final result = await ConnectionService.checkTcpHostPort(
        parsed.host,
        port,
        timeout: const Duration(seconds: 3),
      );
      if (!mounted) return;
      setState(() => _sunshinePortResult = result);
      _message(
        result.open
            ? 'TCP $port доступен (${result.elapsed.inMilliseconds} мс). Это не проверка авторизации Sunshine или готовности игрового потока.'
            : 'TCP $port недоступен: ${result.error ?? 'тайм-аут'}.',
      );
    } on Object catch (error) {
      if (mounted) _message('Проверка Sunshine: $error');
    } finally {
      if (mounted) setState(() => _checkingSunshine = false);
    }
  }

  Future<void> _openSunshine() async {
    final raw = _host.text.trim();
    if (raw.isEmpty) {
      _message('Укажи адрес домашнего ПК.');
      return;
    }
    final parsed = Uri.tryParse(raw.contains('://') ? raw : 'https://$raw');
    if (parsed == null || parsed.host.isEmpty) {
      _message('Проверь адрес хоста.');
      return;
    }
    final port = int.tryParse(_sunshinePort.text.trim());
    if (port == null || port < 1 || port > 65535) {
      _message('Порт панели должен быть от 1 до 65535.');
      return;
    }
    final uri = Uri(scheme: 'https', host: parsed.host, port: port);
    try {
      String result;
      if (Platform.isAndroid) {
        await const MethodChannel('black_hydra/platform')
            .invokeMethod<bool>('openUrl', {'url': uri.toString()});
        result = 'Панель открыта в браузере Android.';
      } else {
        result = await ConnectionService.openInSystemBrowser(uri);
      }
      if (mounted)
        _message('$result Проверь сертификат Sunshine перед продолжением.');
    } on Object catch (error) {
      if (mounted) _message(error.toString());
    }
  }

  Future<void> _copyHost() async {
    await Clipboard.setData(ClipboardData(text: _normalizedMoonlightHost()));
    _message(
      'Адрес скопирован. Добавь его в Moonlight и выполни штатное PIN-сопряжение.',
    );
  }

  void _message(String value) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(value)));
  }

  @override
  Widget build(BuildContext context) {
    final quality = _qualities[_quality];
    return Scaffold(
      appBar: AppBar(title: const Text('Игровой поток'), centerTitle: false),
      body: ListView(
        padding: const EdgeInsets.all(18),
        children: [
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20),
              gradient: const LinearGradient(
                colors: [Color(0xFF2C1748), Color(0xFF17111F)],
              ),
              border: Border.all(color: const Color(0xFF69409B)),
            ),
            child: const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.sports_esports, color: Color(0xFFCE9BFF), size: 36),
                SizedBox(height: 10),
                Text(
                  'Sunshine + Moonlight',
                  style: TextStyle(fontSize: 21, fontWeight: FontWeight.w900),
                ),
                SizedBox(height: 6),
                Text(
                  'Игровой видеопоток — отдельный протокол. Для реального стриминга Sunshine должен работать на домашнем ПК, Moonlight — на клиенте.',
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          TextField(
            controller: _host,
            decoration: const InputDecoration(
              labelText: 'Адрес Sunshine / GameStream HOST',
              hintText: '192.168.31.10 или sunshine.example.net:47989',
              helperText: 'IP/DNS домашнего ПК; не порт BLACK HYDRA 9090 и не панель 47990.',
              prefixIcon: Icon(Icons.computer),
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _sunshinePort,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              labelText: 'Порт веб-панели Sunshine',
              helperText: 'По умолчанию 47990. Игровые порты Moonlight настраиваются отдельно в Sunshine.',
              prefixIcon: Icon(Icons.settings_ethernet),
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _appName,
            decoration: const InputDecoration(
              labelText: 'Имя приложения в Sunshine',
              hintText: 'Desktop',
              helperText: 'Имя должно точно совпадать с пунктом в Applications Sunshine.',
              prefixIcon: Icon(Icons.apps),
            ),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: Platform.isAndroid || _checkingLocalSunshine
                ? null
                : _inspectLocalSunshine,
            icon: _checkingLocalSunshine
                ? const SizedBox(
                    width: 17,
                    height: 17,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.monitor_heart_outlined),
            label: const Text('Диагностика Sunshine на этом компьютере'),
          ),
          if (_localSunshine != null)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Локальный HOST · ${_localSunshine!.platform}',
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      'Исполняемый файл/процесс обнаружен: ${_localSunshine!.installed ? 'да' : 'нет'}',
                    ),
                    Text(
                      'Процесс активен: ${_localSunshine!.running ? 'да' : 'нет/не подтверждён'}',
                    ),
                    Text('Служба: ${_localSunshine!.serviceState}'),
                    Text('Версия: ${_localSunshine!.version}'),
                    const SizedBox(height: 5),
                    Text(
                      'Encoder: ${_localSunshine!.encoderSummary}',
                      style: const TextStyle(fontSize: 12),
                    ),
                    const SizedBox(height: 5),
                    const Text(
                      'Безопасные параметры локального конфига:',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 12,
                      ),
                    ),
                    SelectableText(
                      _localSunshine!.configSummary,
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
            onPressed: _discoveringSunshine || !Platform.isLinux
                ? null
                : _discoverSunshineHosts,
            icon: _discoveringSunshine
                ? const SizedBox(
                    width: 17,
                    height: 17,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.radar),
            label: Text(
              Platform.isLinux
                  ? 'Найти Sunshine в локальной сети (mDNS)'
                  : 'mDNS-дискавери: Linux / Avahi',
            ),
          ),
          if (Platform.isLinux && _discoveredSunshine.isNotEmpty)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Обнаруженные GameStream-хосты',
                      style: TextStyle(fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 6),
                    ..._discoveredSunshine.map(
                      (host) => ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text(host.displayName),
                        subtitle: Text(
                          '${host.address}:${host.port} · ${host.hostName}',
                        ),
                        trailing: TextButton(
                          onPressed: () {
                            setState(
                              () => _host.text = '${host.address}:${host.port}',
                            );
                            _message(
                              'Адрес и GameStream service port выбраны. Web UI port 47990 задаётся отдельно.',
                            );
                          },
                          child: const Text('Выбрать'),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 16),
          Text(
            'Профиль качества',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          ...List.generate(_qualities.length, (index) {
            final item = _qualities[index];
            return RadioListTile<int>(
              value: index,
              groupValue: _quality,
              onChanged: (value) => setState(() => _quality = value ?? 1),
              title: Text(item.name),
              subtitle: Text(item.details),
              activeColor: const Color(0xFFB36BFF),
              contentPadding: EdgeInsets.zero,
            );
          }),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Text(
                'Профиль для CLI stream: ${quality.resolution}, ${quality.fps} FPS, около ${quality.bitrate} Мбит/с. На desktop параметры передаются Moonlight PC CLI; при ручном запуске Android Moonlight настрой их внутри клиента.',
              ),
            ),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: _checkingSunshine ? null : _checkSunshinePort,
            icon: _checkingSunshine
                ? const SizedBox(
                    width: 17,
                    height: 17,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.network_check),
            label: const Text('Проверить доступность панели Sunshine'),
          ),
          if (_sunshinePortResult != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(
                _sunshinePortResult!.open
                    ? 'TCP доступен · ${_sunshinePortResult!.elapsed.inMilliseconds} мс'
                    : 'TCP недоступен · ${_sunshinePortResult!.error ?? 'неизвестная ошибка'}',
                style: TextStyle(
                  fontSize: 12,
                  color: _sunshinePortResult!.open
                      ? Colors.greenAccent
                      : Colors.orangeAccent,
                ),
              ),
            ),
          FilledButton.icon(
            onPressed: _busy ? null : _launchMoonlight,
            icon: _busy
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.play_arrow),
            label: const Text('Открыть Moonlight'),
          ),
          const SizedBox(height: 9),
          OutlinedButton.icon(
            onPressed: Platform.isAndroid || _checkingMoonlightClient
                ? null
                : () async {
                    setState(() => _checkingMoonlightClient = true);
                    try {
                      final result =
                          await ConnectionService.inspectMoonlightClient();
                      if (mounted) _message(result);
                    } on Object catch (error) {
                      if (mounted) _message('Moonlight: $error');
                    } finally {
                      if (mounted)
                        setState(() => _checkingMoonlightClient = false);
                    }
                  },
            icon: _checkingMoonlightClient
                ? const SizedBox(
                    width: 17,
                    height: 17,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.verified_outlined),
            label: const Text('Проверить Moonlight PC CLI'),
          ),
          OutlinedButton.icon(
            onPressed: _busy ? null : _pairMoonlightHost,
            icon: const Icon(Icons.link),
            label: const Text('Сопрячь Moonlight с Sunshine (desktop CLI)'),
          ),
          OutlinedButton.icon(
            onPressed: _checkingMoonlightApps ? null : _listMoonlightApps,
            icon: _checkingMoonlightApps
                ? const SizedBox(
                    width: 17,
                    height: 17,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.list_alt),
            label: const Text('Проверить pairing и список приложений'),
          ),
          if (_moonlightAppsSummary != null)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: SelectableText(
                  _moonlightAppsSummary!,
                  style: const TextStyle(fontSize: 12),
                ),
              ),
            ),
          if (_moonlightSnapshot.running)
            FilledButton.icon(
              onPressed: _busy ? null : _stopMoonlight,
              icon: const Icon(Icons.stop),
              label: Text(
                'Остановить Moonlight · ${_moonlightSnapshot.action ?? 'процесс'}',
              ),
              style: FilledButton.styleFrom(
                backgroundColor: Colors.red.shade800,
              ),
            )
          else
            FilledButton.icon(
              onPressed: _busy ? null : _startMoonlightStream,
              icon: const Icon(Icons.cast),
              label: const Text('Запустить игровой поток Moonlight'),
            ),
          if (_moonlightSnapshot.pid != null ||
              _moonlightSnapshot.recentOutput.isNotEmpty ||
              _moonlightSnapshot.exitCode != null)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Moonlight CLI · ${_moonlightSnapshot.running ? 'работает' : 'завершён'} · ${_moonlightSnapshot.action ?? '—'}',
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                    if (_moonlightSnapshot.exitCode != null)
                      Text('Exit code: ${_moonlightSnapshot.exitCode}'),
                    if (_moonlightSnapshot.recentOutput.isNotEmpty)
                      SelectableText(
                        _moonlightSnapshot.recentOutput,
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
            onPressed: _openSunshine,
            icon: const Icon(Icons.open_in_browser),
            label: const Text('Открыть панель Sunshine · 47990'),
          ),
          TextButton.icon(
            onPressed: _copyHost,
            icon: const Icon(Icons.copy),
            label: const Text('Скопировать адрес хоста'),
          ),
          const SizedBox(height: 8),
          Text(
            Platform.isAndroid
                ? 'Android: BLACK HYDRA копирует адрес и открывает официальный Moonlight. Добавь адрес через + внутри Moonlight и выполни PIN-сопряжение. Публичный deep-link для добавления хоста официальным Android-клиентом не предполагается.'
                : 'Desktop: CLI позволяет выполнить pair, проверить список приложений и передать host/app/профиль в stream. PIN подтверждай в Sunshine Web UI на HOST. Локальная диагностика проверяет только этот компьютер. Не публикуй веб-панель Sunshine (47990) в Интернет.',
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
              fontSize: 12,
            ),
          ),
        ],
      ),
    );
  }
}
