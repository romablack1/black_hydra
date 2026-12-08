import 'package:flutter/material.dart';

import '../services/network_diagnostics.dart';

class NetworkDiagnosticsScreen extends StatefulWidget {
  const NetworkDiagnosticsScreen({super.key});

  @override
  State<NetworkDiagnosticsScreen> createState() =>
      _NetworkDiagnosticsScreenState();
}

class _NetworkDiagnosticsScreenState extends State<NetworkDiagnosticsScreen> {
  final TextEditingController _url = TextEditingController(
    text: 'https://example.invalid',
  );
  final TextEditingController _token = TextEditingController();
  final HydraNetworkDiagnostics _diagnostics = const HydraNetworkDiagnostics();
  HydraNetworkDiagnosticsReport? _report;
  bool _running = false;
  bool _showToken = false;
  String? _error;

  @override
  void dispose() {
    _url.dispose();
    _token.dispose();
    super.dispose();
  }

  Future<void> _run() async {
    FocusScope.of(context).unfocus();
    setState(() {
      _running = true;
      _error = null;
      _report = null;
    });
    if (_token.text.trim().isEmpty) {
      setState(() {
        _running = false;
        _error = 'Введи Bearer token HOST: HydraHostServer защищает и HTTP, и WebSocket запросы.';
      });
      return;
    }
    try {
      final report = await _diagnostics.run(
        serverUrl: _url.text,
        token: _token.text,
      );
      if (mounted) setState(() => _report = report);
    } on Object catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final report = _report;
    return Scaffold(
      appBar: AppBar(title: const Text('Диагностика сети')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Проверка маршрута BLACK HYDRA',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Проверяются только указанный узел: DNS → TCP → TLS → HTTPS с Bearer token → WebSocket Upgrade с тем же token. Токен используется в памяти только для текущей проверки и не сохраняется.',
                    style: TextStyle(
                      fontSize: 12,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _url,
                    keyboardType: TextInputType.url,
                    autocorrect: false,
                    decoration: const InputDecoration(
                      labelText: 'URL узла',
                      hintText: 'https://example.net',
                      prefixIcon: Icon(Icons.link),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _token,
                    obscureText: !_showToken,
                    autocorrect: false,
                    enableSuggestions: false,
                    decoration: InputDecoration(
                      labelText: 'Токен HOST (Bearer)',
                      prefixIcon: const Icon(Icons.key),
                      suffixIcon: IconButton(
                        tooltip: _showToken ? 'Скрыть токен' : 'Показать токен',
                        onPressed: () =>
                            setState(() => _showToken = !_showToken),
                        icon: Icon(
                          _showToken ? Icons.visibility_off : Icons.visibility,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: _running ? null : _run,
                      icon: _running
                          ? const SizedBox(
                              width: 17,
                              height: 17,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.network_check),
                      label: Text(
                        _running ? 'ПРОВЕРКА…' : 'ЗАПУСТИТЬ ДИАГНОСТИКУ',
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (_running) const LinearProgressIndicator(),
          if (_error != null) ...[
            const SizedBox(height: 12),
            _messageCard('Ошибка диагностики', _error!, Colors.redAccent),
          ],
          if (report != null) ...[
            const SizedBox(height: 12),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        report.origin.toString(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '${report.passedCount} OK · ${report.failedCount} ошибок',
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        color: report.failedCount == 0
                            ? Colors.greenAccent
                            : Colors.orangeAccent,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            for (final item in report.results) _resultTile(item),
            const SizedBox(height: 8),
            _messageCard(
              'Интерпретация',
              'Тайм-аут или отказ подтверждает только неудачу конкретного шага. Это не определяет тип сетевой фильтрации и не доказывает блокировку по IP, DNS или SNI. Используй только разрешённый VPN/overlay, одобренный relay или доступную сеть.',
              Colors.white70,
            ),
          ],
          const SizedBox(height: 12),
        ],
      ),
    );
  }

  Widget _resultTile(HydraProbeResult result) {
    final (icon, color) = switch (result.status) {
      HydraProbeStatus.passed => (Icons.check_circle, Colors.greenAccent),
      HydraProbeStatus.failed => (Icons.error, Colors.redAccent),
      HydraProbeStatus.skipped => (Icons.remove_circle_outline, Colors.white54),
    };
    return Card(
      child: ListTile(
        leading: Icon(icon, color: color),
        title: Text(
          result.name,
          style: const TextStyle(fontWeight: FontWeight.w800),
        ),
        subtitle: Text(result.message),
        trailing: result.elapsed == Duration.zero
            ? null
            : Text('${result.elapsed.inMilliseconds} ms'),
      ),
    );
  }

  Widget _messageCard(String title, String message, Color color) => Card(
    child: Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(fontWeight: FontWeight.w800, color: color),
          ),
          const SizedBox(height: 5),
          Text(message, style: const TextStyle(fontSize: 12)),
        ],
      ),
    ),
  );
}
