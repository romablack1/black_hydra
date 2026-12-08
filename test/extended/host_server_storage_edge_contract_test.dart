import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:black_hydra/services/host_server.dart';

class _HydraRealStorageHttpBinding extends AutomatedTestWidgetsFlutterBinding {
  @override
  bool get overrideHttpClient => false;
}

void main() {
  _HydraRealStorageHttpBinding();

  group('HydraHostServer drop-directory and upload recovery contracts', () {
    late Directory drop;
    late HydraHostServer host;
    late HttpClient http;

    setUp(() async {
      drop = await Directory.systemTemp.createTemp(
        'black-hydra-wave6-storage-',
      );
      host = HydraHostServer(dropDirectory: drop);
      http = HttpClient();
      await host.start(port: 0, allowLan: false);
    });

    tearDown(() async {
      http.close(force: true);
      await host.stop();
      host.dispose();
      if (await drop.exists()) await drop.delete(recursive: true);
    });

    Uri endpoint(String path, [Map<String, String>? query]) => Uri(
      scheme: 'http',
      host: InternetAddress.loopbackIPv4.address,
      port: host.port,
      path: path,
      queryParameters: query,
    );

    void authorize(HttpClientRequest request) {
      request.headers.set(
        HttpHeaders.authorizationHeader,
        'Bearer ${host.token}',
      );
    }

    Future<Map<String, dynamic>> readJson(HttpClientResponse response) async {
      return jsonDecode(await response.transform(utf8.decoder).join())
          as Map<String, dynamic>;
    }

    Future<HttpClientResponse> uploadStatus({
      required String name,
      String? uploadId,
      int? total,
    }) async {
      final query = <String, String>{'name': name};
      if (uploadId != null) query['uploadId'] = uploadId;
      if (total != null) query['total'] = '$total';
      final request = await http.getUrl(endpoint('/api/upload/status', query));
      authorize(request);
      return request.close();
    }

    Future<HttpClientResponse> cancelUpload({
      required String name,
      required String uploadId,
    }) async {
      final request = await http.deleteUrl(
        endpoint('/api/upload', {'name': name, 'uploadId': uploadId}),
      );
      authorize(request);
      return request.close();
    }

    test('file listing includes only public regular files and returns hardened JSON headers', () async {
      final separator = Platform.pathSeparator;
      final visible = File('${drop.path}${separator}visible-report.txt');
      await visible.writeAsBytes([1, 2, 3, 4], flush: true);
      await File('${drop.path}${separator}.hidden.txt').writeAsString('hidden');
      await File('${drop.path}${separator}partial.part')
          .writeAsString('partial');
      await File('${drop.path}${separator}temporary.tmp')
          .writeAsString('temporary');
      await Directory('${drop.path}${separator}nested-folder').create();

      if (Platform.isLinux || Platform.isMacOS) {
        await Link('${drop.path}${separator}visible-link.txt')
            .create(visible.path);
      }

      final request = await http.getUrl(endpoint('/api/files'));
      authorize(request);
      final response = await request.close();
      final body = await readJson(response);

      expect(response.statusCode, HttpStatus.ok);
      expect(response.headers.contentType?.mimeType, 'application/json');
      expect(
        response.headers.value(HttpHeaders.cacheControlHeader),
        'no-store',
      );
      expect(response.headers.value('X-Content-Type-Options'), 'nosniff');
      expect(body['ok'], isTrue);
      final files = (body['files'] as List)
          .cast<Map>()
          .map((item) => item['name'])
          .toList();
      expect(files, ['visible-report.txt']);
      expect((body['files'] as List).single['size'], 4);
    });

    test(
      'upload status recovers an atomic rename completed before receipt write',
      () async {
        const name = 'recovered-final.bin';
        const uploadId = 'crash-recovery-upload-id-1234567890';
        final destination = File('${drop.path}${Platform.pathSeparator}$name');
        await destination.writeAsBytes([10, 20, 30, 40, 50], flush: true);
        final metadata = File(
          '${drop.path}${Platform.pathSeparator}.$name.hydra-upload.json',
        );
        await metadata.writeAsString(
          jsonEncode({
            'uploadId': uploadId,
            'total': 5,
            'createdAt': '2026-12-02T18:00:00.000Z',
          }),
        );

        final response = await uploadStatus(
          name: name,
          uploadId: uploadId,
          total: 5,
        );
        final body = await readJson(response);

        expect(response.statusCode, HttpStatus.ok);
        expect(body['ok'], isTrue);
        expect(body['complete'], isTrue);
        expect(body['uploadedBytes'], 5);
        expect(await metadata.exists(), isFalse);
        final receipt = File(
          '${drop.path}${Platform.pathSeparator}.$name.hydra-complete.json',
        );
        expect(await receipt.exists(), isTrue);
        expect(jsonDecode(await receipt.readAsString())['uploadId'], uploadId);
      },
    );

    test('upload status rejects an existing destination without a valid completion receipt', () async {
      const name = 'already-there.bin';
      await File('${drop.path}${Platform.pathSeparator}$name')
          .writeAsBytes([1, 2]);

      final response = await uploadStatus(name: name, total: 2);
      final body = await readJson(response);

      expect(response.statusCode, HttpStatus.conflict);
      expect(body['ok'], isFalse);
      expect(body['error'], 'destination_exists');
    });

    test(
      'upload status detects a partial file larger than the declared total',
      () async {
        const name = 'oversized-partial.bin';
        await File('${drop.path}${Platform.pathSeparator}$name.part')
            .writeAsBytes([1, 2, 3, 4]);

        final response = await uploadStatus(name: name, total: 3);
        final body = await readJson(response);

        expect(response.statusCode, HttpStatus.conflict);
        expect(body['ok'], isFalse);
        expect(body['error'], 'partial_exceeds_total');
        expect(body['uploadedBytes'], 4);
      },
    );

    test(
      'explicit cancellation removes an orphan partial file with no sidecar',
      () async {
        const name = 'orphan-partial.bin';
        const uploadId = 'orphan-cancel-upload-id-123456789';
        final partial = File('${drop.path}${Platform.pathSeparator}$name.part');
        await partial.writeAsBytes([1, 2, 3]);

        final response = await cancelUpload(name: name, uploadId: uploadId);
        final body = await readJson(response);

        expect(response.statusCode, HttpStatus.ok);
        expect(body['ok'], isTrue);
        expect(body['cancelled'], isTrue);
        expect(body['orphanPartial'], isTrue);
        expect(await partial.exists(), isFalse);
      },
    );

    test('cancellation with a different upload identity preserves the active partial', () async {
      const name = 'identity-preserved.bin';
      const correctId = 'correct-upload-identity-123456789';
      const wrongId = 'wrong-upload-identity-1234567890';
      final partial = File('${drop.path}${Platform.pathSeparator}$name.part');
      final metadata = File(
        '${drop.path}${Platform.pathSeparator}.$name.hydra-upload.json',
      );
      await partial.writeAsBytes([7, 8, 9]);
      await metadata.writeAsString(
        jsonEncode({'uploadId': correctId, 'total': 12}),
      );

      final response = await cancelUpload(name: name, uploadId: wrongId);
      final body = await readJson(response);

      expect(response.statusCode, HttpStatus.conflict);
      expect(body['error'], 'upload_identity_mismatch');
      expect(await partial.readAsBytes(), [7, 8, 9]);
      expect(jsonDecode(await metadata.readAsString())['uploadId'], correctId);
    });
  });
}
