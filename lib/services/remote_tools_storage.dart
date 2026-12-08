import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// Persistence contract used by RemoteToolsScreen.
///
/// The application uses [FileRemoteToolsStorage] by default. Widget tests can
/// inject an in-memory implementation without invoking platform channels or
/// filesystem I/O from Flutter's FakeAsync zone.
abstract interface class RemoteToolsStorage {
  Future<String?> readLastHostUrl();
  Future<Map<String, dynamic>?> readFilesCache();
  Future<void> writeLastHostUrl(String origin);
  Future<void> writeFilesCache(String host, List<Map<String, dynamic>> files);
  Future<Map<String, dynamic>?> readRemoteStreamSettings();
  Future<void> writeRemoteStreamSettings(Map<String, Object?> settings);
}

class FileRemoteToolsStorage implements RemoteToolsStorage {
  FileRemoteToolsStorage({
    Future<Directory> Function()? supportDirectoryProvider,
  }) : _supportDirectoryProvider =
           supportDirectoryProvider ?? getApplicationSupportDirectory;

  final Future<Directory> Function() _supportDirectoryProvider;

  Future<File> _file(String name) async {
    final directory = await _supportDirectoryProvider();
    return File('${directory.path}${Platform.pathSeparator}$name');
  }

  @override
  Future<String?> readLastHostUrl() async {
    final file = await _file('last_host_url.txt');
    if (!await file.exists()) return null;
    final value = (await file.readAsString()).trim();
    return value.isEmpty ? null : value;
  }

  @override
  Future<Map<String, dynamic>?> readFilesCache() async {
    final file = await _file('last_remote_files_cache.json');
    if (!await file.exists()) return null;
    final decoded = jsonDecode(await file.readAsString());
    if (decoded is! Map) return null;
    return Map<String, dynamic>.from(decoded);
  }

  @override
  Future<void> writeLastHostUrl(String origin) async {
    final file = await _file('last_host_url.txt');
    await file.writeAsString(origin, flush: true);
  }

  @override
  Future<void> writeFilesCache(
    String host,
    List<Map<String, dynamic>> files,
  ) async {
    final file = await _file('last_remote_files_cache.json');
    await file.writeAsString(
      jsonEncode(<String, Object?>{'host': host, 'files': files}),
      flush: true,
    );
  }

  @override
  Future<Map<String, dynamic>?> readRemoteStreamSettings() async {
    final file = await _file('remote_stream_settings.json');
    if (!await file.exists()) return null;
    final decoded = jsonDecode(await file.readAsString());
    if (decoded is! Map) return null;
    return Map<String, dynamic>.from(decoded);
  }

  @override
  Future<void> writeRemoteStreamSettings(
    Map<String, Object?> settings,
  ) async {
    final file = await _file('remote_stream_settings.json');
    await file.writeAsString(jsonEncode(settings), flush: true);
  }
}
