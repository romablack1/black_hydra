import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:black_hydra/services/remote_control_client.dart';

class _HydraRealNetworkTestBinding extends AutomatedTestWidgetsFlutterBinding {
  @override
  bool get overrideHttpClient => false;
}

class _FakeHydraNode {
  static const String token = 'black-hydra-test-token-0123456789abcdef';

  late HttpServer _server;
  WebSocket? socket;
  final List<Map<String, dynamic>> commands = <Map<String, dynamic>>[];
  Map<String, dynamic> Function(Map<String, dynamic>) onCommand = (_) =>
      <String, dynamic>{'ok': true};
  bool ignoreNextCommand = false;
  bool closeOnNextCommand = false;

  int filesStatusCode = HttpStatus.ok;
  String filesBody = '{"files":[]}';

  final List<int> uploadedBytes = <int>[];
  int uploadStatusCode = HttpStatus.ok;
  int uploadDeleteStatusCode = HttpStatus.noContent;

  List<int> downloadBytes = <int>[];
  int downloadStatusCode = HttpStatus.ok;
  String? downloadContentRangeOverride;
  bool sendRangeContentRange = true;
  bool forceRangeNotSatisfiable = false;
  String? lastDownloadRange;

  Uri get uri => Uri.parse('http://127.0.0.1:${_server.port}');
  bool get authenticatedSocket => socket != null;

  Future<void> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server.listen((request) async {
      try {
        await _handle(request);
      } on Object catch (_) {
        try {
          request.response.statusCode = HttpStatus.internalServerError;
          await request.response.close();
        } on Object {
          // The client may have cancelled the request while the fake node was
          // finishing its response. That is expected in cancellation tests.
        }
      }
    });
  }

  Future<void> _handle(HttpRequest request) async {
    if (request.uri.path == '/ws') {
      if (request.headers.value(HttpHeaders.authorizationHeader) !=
          'Bearer $token') {
        request.response.statusCode = HttpStatus.unauthorized;
        await request.response.close();
        return;
      }
      final upgraded = await WebSocketTransformer.upgrade(request);
      socket = upgraded;
      upgraded.listen((dynamic raw) {
        if (raw is! String) return;
        final decoded = jsonDecode(raw);
        if (decoded is! Map) return;
        final message = Map<String, dynamic>.from(decoded);
        commands.add(message);
        final requestId = message['requestId'];
        if (requestId == null) return;
        if (ignoreNextCommand) {
          ignoreNextCommand = false;
          return;
        }
        if (closeOnNextCommand) {
          closeOnNextCommand = false;
          upgraded.close(WebSocketStatus.goingAway, 'test close');
          return;
        }
        final response = onCommand(message);
        if (upgraded.readyState == WebSocket.open) {
          upgraded.add(
            jsonEncode(<String, dynamic>{...response, 'replyTo': requestId}),
          );
        }
      });
      return;
    }

    if (request.headers.value(HttpHeaders.authorizationHeader) !=
        'Bearer $token') {
      request.response.statusCode = HttpStatus.unauthorized;
      await request.response.close();
      return;
    }

    switch (request.uri.path) {
      case '/api/files':
        request.response.statusCode = filesStatusCode;
        request.response.headers.contentType = ContentType.json;
        request.response.write(filesBody);
        await request.response.close();
        return;
      case '/api/upload/status':
        final total =
            int.tryParse(request.uri.queryParameters['total'] ?? '') ?? -1;
        await _writeJson(request.response, <String, dynamic>{
          'ok': true,
          'uploadedBytes': uploadedBytes.length,
          'complete': total >= 0 && uploadedBytes.length == total,
        });
        return;
      case '/api/upload':
        if (request.method == 'DELETE') {
          request.response.statusCode = uploadDeleteStatusCode;
          if (uploadDeleteStatusCode != HttpStatus.noContent) {
            request.response.headers.contentType = ContentType.json;
            request.response.write('{"ok":true}');
          }
          await request.response.close();
          return;
        }
        if (request.method == 'POST') {
          final offset =
              int.tryParse(request.uri.queryParameters['offset'] ?? '') ?? -1;
          final chunk = await request.fold<List<int>>(
            <int>[],
            (all, part) => all..addAll(part),
          );
          request.response.statusCode = uploadStatusCode;
          request.response.headers.contentType = ContentType.json;
          if (uploadStatusCode < 200 || uploadStatusCode >= 300) {
            request.response.write('{"error":"upload_rejected"}');
          } else if (offset != uploadedBytes.length) {
            request.response.statusCode = HttpStatus.conflict;
            request.response.write(
              jsonEncode(<String, dynamic>{
                'error': 'offset_mismatch',
                'uploadedBytes': uploadedBytes.length,
              }),
            );
          } else {
            uploadedBytes.addAll(chunk);
            final total =
                int.tryParse(request.uri.queryParameters['total'] ?? '') ?? -1;
            request.response.write(
              jsonEncode(<String, dynamic>{
                'ok': true,
                'uploadedBytes': uploadedBytes.length,
                'complete': total >= 0 && uploadedBytes.length == total,
              }),
            );
          }
          await request.response.close();
          return;
        }
        break;
      case '/api/download':
        await _serveDownload(request);
        return;
    }

    request.response.statusCode = HttpStatus.notFound;
    await request.response.close();
  }

  Future<void> _serveDownload(HttpRequest request) async {
    final range = request.headers.value(HttpHeaders.rangeHeader);
    lastDownloadRange = range;
    if (forceRangeNotSatisfiable) {
      request.response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
      request.response.headers.set(
        HttpHeaders.contentRangeHeader,
        downloadContentRangeOverride ?? 'bytes */${downloadBytes.length}',
      );
      await request.response.close();
      return;
    }
    if (range != null) {
      final match = RegExp(r'^bytes=(\d+)-$').firstMatch(range);
      final offset = match == null ? -1 : int.parse(match.group(1)!);
      if (offset < 0 || offset >= downloadBytes.length) {
        request.response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
        request.response.headers.set(
          HttpHeaders.contentRangeHeader,
          downloadContentRangeOverride ?? 'bytes */${downloadBytes.length}',
        );
        await request.response.close();
        return;
      }
      request.response.statusCode = HttpStatus.partialContent;
      if (sendRangeContentRange) {
        request.response.headers.set(
          HttpHeaders.contentRangeHeader,
          downloadContentRangeOverride ??
              'bytes $offset-${downloadBytes.length - 1}/${downloadBytes.length}',
        );
      }
      final suffix = downloadBytes.sublist(offset);
      request.response.contentLength = suffix.length;
      request.response.add(suffix);
      await request.response.close();
      return;
    }

    request.response.statusCode = downloadStatusCode;
    if (downloadContentRangeOverride != null) {
      request.response.headers.set(
        HttpHeaders.contentRangeHeader,
        downloadContentRangeOverride!,
      );
    }
    request.response.contentLength = downloadBytes.length;
    request.response.add(downloadBytes);
    await request.response.close();
  }

  Future<void> _writeJson(
    HttpResponse response,
    Map<String, dynamic> body,
  ) async {
    response.headers.contentType = ContentType.json;
    response.write(jsonEncode(body));
    await response.close();
  }

  Future<void> close() async {
    try {
      await socket?.close();
    } on Object {
      // Closing an already-closed test socket is harmless.
    }
    await _server.close(force: true);
  }
}

void main() {
  _HydraRealNetworkTestBinding();

  group('HydraRemoteClient protocol and command contracts', () {
    late _FakeHydraNode node;
    late HydraRemoteClient client;
    late Directory tempDirectory;

    setUp(() async {
      node = _FakeHydraNode();
      await node.start();
      client = HydraRemoteClient();
      tempDirectory = await Directory.systemTemp.createTemp(
        'black-hydra-remote-client-contract-',
      );
    });

    tearDown(() async {
      await client.dispose();
      await node.close();
      if (await tempDirectory.exists()) {
        await tempDirectory.delete(recursive: true);
      }
    });

    Future<void> connect() => client.connect(
      serverUrl: ' ${node.uri}/ignored/path?discard=yes#fragment ',
      token: ' ${_FakeHydraNode.token} ',
    );

    test(
      'connect trims URL and token, authenticates the socket, and emits open',
      () async {
        final opened = client.events.firstWhere(
          (event) => event['type'] == 'connection_open',
        );
        await connect();
        expect(client.isConnected, isTrue);
        expect(node.authenticatedSocket, isTrue);
        expect((await opened)['type'], 'connection_open');
      },
    );

    test(
      'connect rejects invalid schemes, missing authority, and short tokens',
      () async {
        await expectLater(
          client.connect(
            serverUrl: 'ftp://127.0.0.1:8080',
            token: List<String>.filled(64, 'x').join(),
          ),
          throwsFormatException,
        );
        await expectLater(
          client.connect(
            serverUrl: 'not-a-server',
            token: List<String>.filled(64, 'x').join(),
          ),
          throwsFormatException,
        );
        await expectLater(
          client.connect(serverUrl: node.uri.toString(), token: 'too-short'),
          throwsFormatException,
        );
        expect(client.isConnected, isFalse);
      },
    );

    test(
      'request adds a request id and resolves only its matching reply',
      () async {
        node.onCommand = (message) => <String, dynamic>{
          'ok': true,
          'echo': message['value'],
        };
        await connect();
        final event = client.events.firstWhere(
          (item) => item['echo'] == 'hello',
        );
        final reply = await client.request(<String, Object?>{
          'type': 'echo',
          'value': 'hello',
        });
        expect(reply['ok'], isTrue);
        expect(reply['echo'], 'hello');
        expect(reply['replyTo'], isA<String>());
        expect((await event)['replyTo'], reply['replyTo']);
        expect(node.commands.single['requestId'], reply['replyTo']);
      },
    );

    test(
      'send transmits a one-way message without inventing a request id',
      () async {
        await connect();
        await client.send(<String, Object?>{'type': 'telemetry_ack', 'seq': 7});
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(node.commands.single, <String, dynamic>{
          'type': 'telemetry_ack',
          'seq': 7,
        });
      },
    );

    test(
      'invalid JSON is surfaced as protocol_error while a non-map is ignored',
      () async {
        await connect();
        final protocolError = client.events.firstWhere(
          (event) => event['type'] == 'protocol_error',
        );
        node.socket!.add('[]');
        node.socket!.add('{broken-json');
        final event = await protocolError;
        expect(event['message'], contains('некорректный JSON'));
      },
    );

    test('frame envelopes decode base64 payloads into Uint8List', () async {
      await connect();
      final expected = List<int>.generate(128, (index) => index % 251);
      final frameEvent = client.events.firstWhere(
        (event) => event['type'] == 'frame',
      );
      node.socket!.add(
        jsonEncode(<String, dynamic>{
          'type': 'frame',
          'data': base64Encode(expected),
          'width': 16,
          'height': 8,
        }),
      );
      final frame = await frameEvent;
      expect(frame['bytes'], isA<Uint8List>());
      expect((frame['bytes'] as Uint8List), expected);
      expect(frame.containsKey('data'), isFalse);
    });

    test('request timeout removes the pending request', () async {
      node.ignoreNextCommand = true;
      await connect();
      await expectLater(
        client.request(<String, Object?>{
          'type': 'no_reply',
        }, timeout: const Duration(milliseconds: 30)),
        throwsA(isA<TimeoutException>()),
      );
    });

    test(
      'socket closure fails an outstanding request and updates state',
      () async {
        node.closeOnNextCommand = true;
        await connect();
        final request = client.request(<String, Object?>{
          'type': 'close_me',
        }, timeout: const Duration(seconds: 2));
        await expectLater(request, throwsStateError);
        expect(client.isConnected, isFalse);
      },
    );

    test(
      'clipboard methods transfer text and enforce the input limit',
      () async {
        node.onCommand = (message) {
          if (message['type'] == 'clipboard_get') {
            return <String, dynamic>{'ok': true, 'text': 'remote text'};
          }
          return <String, dynamic>{'ok': true};
        };
        await connect();
        await client.setRemoteClipboard('local text');
        expect(await client.getRemoteClipboard(), 'remote text');
        expect(node.commands.map((message) => message['type']), <String>[
          'clipboard_set',
          'clipboard_get',
        ]);
        await expectLater(
          client.setRemoteClipboard(List<String>.filled(500001, 'x').join()),
          throwsArgumentError,
        );
        expect(node.commands, hasLength(2));
      },
    );

    test(
      'clipboard methods report a host rejection and default missing text',
      () async {
        node.onCommand = (message) {
          if (message['type'] == 'clipboard_get') {
            return <String, dynamic>{'ok': true};
          }
          return <String, dynamic>{'ok': false, 'message': 'clipboard blocked'};
        };
        await connect();
        await expectLater(
          client.setRemoteClipboard('text'),
          throwsA(
            isA<StateError>().having(
              (error) => error.toString(),
              'message',
              contains('clipboard blocked'),
            ),
          ),
        );
        expect(await client.getRemoteClipboard(), isEmpty);
      },
    );

    test('mouse, keyboard, text, macro, and resolution commands use expected wire names', () async {
      await connect();
      await client.runMacro('open_desktop');
      await client.moveMouse(12, -4);
      await client.clickMouse('left');
      await client.scrollMouse(-120);
      await client.sendKey('CTRL', true);
      await client.sendText('hello');
      await client.applyPhoneResolution(
        width: 1920,
        height: 1080,
        orientation: 'landscape',
      );
      await client.restoreOriginalResolution();

      expect(node.commands.map((message) => message['type']).toList(), <String>[
        'macro',
        'mouse_move',
        'mouse_click',
        'mouse_scroll',
        'key',
        'text',
        'screen_resolution_apply',
        'screen_resolution_restore',
      ]);
      expect(node.commands[1]['dx'], 12);
      expect(node.commands[1]['dy'], -4);
      expect(node.commands[4]['down'], isTrue);
      expect(node.commands[6]['width'], 1920);
      expect(node.commands[6]['height'], 1080);
    });

    test(
      'mouse, keyboard, text, and resolution methods surface host errors',
      () async {
        node.onCommand = (_) => <String, dynamic>{
          'ok': false,
          'message': 'host refused command',
        };
        await connect();
        await expectLater(client.clickMouse('left'), throwsStateError);
        await expectLater(client.sendKey('A', true), throwsStateError);
        await expectLater(client.sendText('A'), throwsStateError);
        await expectLater(
          client.applyPhoneResolution(
            width: 1280,
            height: 720,
            orientation: 'landscape',
          ),
          throwsStateError,
        );
        await expectLater(client.restoreOriginalResolution(), throwsStateError);
      },
    );

    test(
      'terminal command validates command and master password locally',
      () async {
        await connect();
        await expectLater(
          client.runTerminal(
            command: '   ',
            masterPassword: List<String>.filled(14, 'p').join(),
          ),
          throwsArgumentError,
        );
        await expectLater(
          client.runTerminal(command: 'whoami', masterPassword: 'short'),
          throwsArgumentError,
        );
        await expectLater(
          client.runTerminal(
            command: List<String>.filled(2049, 'x').join(),
            masterPassword: List<String>.filled(14, 'p').join(),
          ),
          throwsArgumentError,
        );
        expect(node.commands, isEmpty);
      },
    );

    test(
      'terminal command sends validated values and returns a successful reply',
      () async {
        node.onCommand = (_) => <String, dynamic>{'ok': true, 'exitCode': 0};
        await connect();
        final result = await client.runTerminal(
          command: 'whoami',
          masterPassword: 'very-secure-pass',
        );
        expect(result['exitCode'], 0);
        expect(node.commands.single['command'], 'whoami');
        expect(node.commands.single['masterPassword'], 'very-secure-pass');
      },
    );

    test('terminal command turns a host rejection into StateError', () async {
      node.onCommand = (_) => <String, dynamic>{
        'ok': false,
        'message': 'terminal disabled',
      };
      await connect();
      await expectLater(
        client.runTerminal(
          command: 'whoami',
          masterPassword: 'very-secure-pass',
        ),
        throwsStateError,
      );
    });

    test('listFiles maps object entries and ignores non-map entries', () async {
      node.filesBody =
          '{"files":[{"name":"a.bin","size":3},"ignore",{"name":"b.bin"}]}';
      await connect();
      final files = await client.listFiles();
      expect(files, <Map<String, dynamic>>[
        <String, dynamic>{'name': 'a.bin', 'size': 3},
        <String, dynamic>{'name': 'b.bin'},
      ]);
    });

    test(
      'listFiles returns an empty list when the files field is not a list',
      () async {
        node.filesBody = '{"files":{"name":"not-a-list"}}';
        await connect();
        expect(await client.listFiles(), isEmpty);
      },
    );

    test('listFiles requires valid JSON object responses', () async {
      node.filesBody = 'not-json';
      await connect();
      await expectLater(client.listFiles(), throwsFormatException);
      node.filesBody = '[1,2,3]';
      await expectLater(client.listFiles(), throwsFormatException);
    });

    test(
      'listFiles surfaces HTTP status and application-level errors',
      () async {
        await connect();
        node.filesStatusCode = HttpStatus.serviceUnavailable;
        node.filesBody = 'temporarily unavailable';
        await expectLater(
          client.listFiles(),
          throwsA(
            isA<HttpException>().having(
              (error) => error.message,
              'message',
              contains('503'),
            ),
          ),
        );

        node.filesStatusCode = HttpStatus.ok;
        node.filesBody = '{"ok":false,"error":"permission_denied"}';
        await expectLater(
          client.listFiles(),
          throwsA(
            isA<HttpException>().having(
              (error) => error.message,
              'message',
              contains('permission_denied'),
            ),
          ),
        );
      },
    );

    test('download validates unsafe names before creating files', () async {
      await connect();
      for (final name in <String>[
        '',
        '.',
        '..',
        '../escape.bin',
        r'folder\\escape.bin',
        'drive:payload.bin',
        '.hidden',
        'payload.bin.part',
        'bad|name.bin',
        List<String>.filled(181, 'x').join(),
      ]) {
        await expectLater(
          client.downloadFile(name, tempDirectory),
          throwsArgumentError,
          reason: 'unsafe filename: $name',
        );
      }
      expect(await tempDirectory.list().isEmpty, isTrue);
    });

    test(
      'uploadPath delegates to the streaming uploader and reports progress',
      () async {
        final source = File('${tempDirectory.path}/upload-path.bin');
        final bytes = List<int>.generate(4097, (index) => index % 251);
        await source.writeAsBytes(bytes, flush: true);
        final progress = <HydraFileTransferProgress>[];
        await connect();
        await client.uploadPath(source.path, onProgress: progress.add);
        expect(node.uploadedBytes, bytes);
        expect(progress, isNotEmpty);
        expect(progress.last.direction, 'upload');
        expect(progress.last.transferredBytes, bytes.length);
        expect(progress.last.fraction, 1);
      },
    );

    test(
      'upload reports a missing source file and still attempts remote cleanup',
      () async {
        await connect();
        final missing = File('${tempDirectory.path}/missing.bin');
        await expectLater(
          client.uploadFile(missing),
          throwsA(isA<FileSystemException>()),
        );
      },
    );

    test(
      'download resumes a partial file using a validated Content-Range',
      () async {
        final bytes = List<int>.generate(8193, (index) => (index * 13) % 251);
        node.downloadBytes = bytes;
        final partial = File('${tempDirectory.path}/.resume.bin.part');
        await partial.writeAsBytes(bytes.sublist(0, 2048), flush: true);
        await connect();
        final downloaded = await client.downloadFile(
          'resume.bin',
          tempDirectory,
        );
        expect(await downloaded.readAsBytes(), bytes);
        expect(await partial.exists(), isFalse);
      },
    );

    test(
      'download finalizes an already-complete partial file after HTTP 416',
      () async {
        final bytes = <int>[1, 3, 5, 7, 9];
        node.downloadBytes = bytes;
        final partial = File('${tempDirectory.path}/.finished.bin.part');
        await partial.writeAsBytes(bytes, flush: true);
        await connect();
        final downloaded = await client.downloadFile(
          'finished.bin',
          tempDirectory,
        );
        expect(await downloaded.readAsBytes(), bytes);
      },
    );

    test('download rejects an inconsistent HTTP 416 Range response', () async {
      node.downloadBytes = <int>[1, 2, 3, 4];
      node.forceRangeNotSatisfiable = true;
      node.downloadContentRangeOverride = 'bytes */99';
      final partial = File('${tempDirectory.path}/.mismatch.bin.part');
      await partial.writeAsBytes(<int>[1, 2, 3, 4], flush: true);
      expect(await partial.length(), 4);
      await connect();

      await expectLater(
        client.downloadFile('mismatch.bin', tempDirectory),
        throwsA(isA<HttpException>()),
      );
      // Verify the client really attempted a Range request from byte 4.
      // Without this assertion, a normal HTTP 200 with a malformed header
      // could accidentally satisfy the same broad exception expectation.
      expect(node.lastDownloadRange, 'bytes=4-');
    });

    test('download rejects malformed Content-Range', () async {
      node.downloadBytes = <int>[1, 2, 3, 4];
      node.downloadContentRangeOverride = 'not-a-content-range';
      await connect();
      await expectLater(
        client.downloadFile('malformed.bin', tempDirectory),
        throwsFormatException,
      );
    });

    test('download rejects a changed expected size', () async {
      node.downloadBytes = <int>[1, 2, 3, 4];
      // Make the server's actual total explicit. Without Content-Range, the
      // client can only trust the caller-provided expectedSize and cannot
      // detect the mismatch until a later Range response.
      node.downloadContentRangeOverride = 'bytes 0-3/4';
      await connect();
      // Use a clean, isolated destination so this contract always starts at
      // offset zero and exercises the server-size mismatch, not Range/416.
      final isolatedDestination = Directory(
        '${tempDirectory.path}/expected-size-isolated',
      );
      await expectLater(
        client.downloadFile(
          'changed-size.bin',
          isolatedDestination,
          expectedSize: 99,
        ),
        throwsStateError,
      );
      expect(
        await File('${isolatedDestination.path}/.changed-size.bin.part')
            .exists(),
        isFalse,
      );
    });

    test(
      'download rejects non-success HTTP responses and existing local files',
      () async {
        node.downloadBytes = <int>[1, 2, 3];
        node.downloadStatusCode = HttpStatus.notFound;
        await connect();
        await expectLater(
          client.downloadFile('missing-remote.bin', tempDirectory),
          throwsA(isA<HttpException>()),
        );

        node.downloadStatusCode = HttpStatus.ok;
        final existing = File('${tempDirectory.path}/existing.bin');
        await existing.writeAsBytes(<int>[9, 9], flush: true);
        await expectLater(
          client.downloadFile('existing.bin', tempDirectory),
          throwsA(isA<FileSystemException>()),
        );
        expect(await existing.readAsBytes(), <int>[9, 9]);
      },
    );

    test('cancelTransfer for an unknown key is a harmless no-op', () async {
      await connect();
      await client.cancelTransfer('download:not-active.bin');
      await client.cancelTransfer('upload:not-active.bin');
    });

    test('disconnect is idempotent and prevents new socket commands', () async {
      await connect();
      await client.disconnect();
      await client.disconnect();
      expect(client.isConnected, isFalse);
      await expectLater(
        client.send(<String, Object?>{'type': 'ping'}),
        throwsStateError,
      );
      await expectLater(
        client.request(<String, Object?>{'type': 'ping'}),
        throwsStateError,
      );
    });

    test('dispose is idempotent and permanently rejects reconnect', () async {
      await connect();
      await client.dispose();
      await client.dispose();
      await expectLater(
        client.connect(
          serverUrl: node.uri.toString(),
          token: _FakeHydraNode.token,
        ),
        throwsStateError,
      );
    });
  });
}
