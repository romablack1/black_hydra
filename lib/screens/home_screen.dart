import 'package:flutter/material.dart';

import '../services/app_storage.dart';
import '../services/host_server.dart';
import '../widgets/hydra_brand.dart';
import 'host_screen.dart';
import 'remote_tools_screen.dart';

/// The application shell intentionally has only two destinations:
/// the remote CLIENT workspace and the local SERVER (HOST) workspace.
/// The former Dashboard / Connections / Tools pages are no longer part of
/// the primary navigation. Their source modules remain in the project so
/// existing integrations are not destroyed by this UI simplification.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.storage});

  final AppStorage storage;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  HydraHostServer? _hostServer;
  late int _roleIndex;
  bool _clientVisited = false;
  bool _hostVisited = false;

  @override
  void initState() {
    super.initState();
    _roleIndex = widget.storage.deviceRole == 'host' ? 1 : 0;
    _clientVisited = _roleIndex == 0;
    _hostVisited = _roleIndex == 1;
  }

  @override
  void dispose() {
    _hostServer?.dispose();
    super.dispose();
  }

  Future<void> _selectRole(int index) async {
    if (index == _roleIndex) return;
    setState(() {
      _roleIndex = index;
      if (index == 0) {
        _clientVisited = true;
      } else {
        _hostVisited = true;
      }
    });
    await widget.storage.updateSettings(
      deviceRole: index == 1 ? 'host' : 'client',
    );
  }

  @override
  Widget build(BuildContext context) {
    final compactClientLandscape =
        _roleIndex == 0 &&
        MediaQuery.orientationOf(context) == Orientation.landscape &&
        MediaQuery.sizeOf(context).height < 600;

    return Scaffold(
      appBar: compactClientLandscape
          ? null
          : AppBar(
              title: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Flexible(child: HydraBrand(compact: true)),
                  if (MediaQuery.sizeOf(context).width >= 360) ...[
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFF241A32),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        _roleIndex == 0 ? 'ГЛАВНАЯ' : 'СЕРВЕР',
                        style: const TextStyle(
                          fontSize: 9,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.5,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              actions: [
                IconButton(
                  tooltip: 'Заблокировать приложение',
                  onPressed: widget.storage.lock,
                  icon: const Icon(Icons.lock_outline),
                ),
                const SizedBox(width: 4),
              ],
            ),
      body: Column(
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(
              12,
              compactClientLandscape ? 4 : 8,
              12,
              compactClientLandscape ? 4 : 8,
            ),
            child: SizedBox(
              width: double.infinity,
              child: SegmentedButton<int>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment<int>(
                    value: 0,
                    icon: Icon(Icons.devices_other),
                    label: Text('КЛИЕНТ'),
                  ),
                  ButtonSegment<int>(
                    value: 1,
                    icon: Icon(Icons.dns_outlined),
                    label: Text('СЕРВЕР'),
                  ),
                ],
                selected: {_roleIndex},
                onSelectionChanged: (selection) {
                  _selectRole(selection.first);
                },
              ),
            ),
          ),
          Expanded(
            child: IndexedStack(
              index: _roleIndex,
              children: [
                _clientVisited
                    ? const RemoteToolsScreen()
                    : const SizedBox.shrink(),
                _hostVisited
                    ? HostScreen(
                        server: _hostServer ??= HydraHostServer(storage: widget.storage),
                      )
                    : const SizedBox.shrink(),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
