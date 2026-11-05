import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:archangel/services/archangeld_connection.dart';
import 'package:archangel/services/files_service.dart';

import 'prefs_sync_fakes.dart';

/// The quiet reads the wallpaper uses: they say what happened (there, gone,
/// refused, no answer) and never touch what the Files screen shows.
void main() {
  Future<FilesService> service(http.Client client, {bool paired = true}) async {
    final backend = ArchangeldConnection(store: MemoryKvStore());
    if (paired) await backend.pair(host: '10.0.0.1:8443', token: 'tok');
    return FilesService(client: client)..attachBackend(backend);
  }

  String listing(String path) => jsonEncode({
    'path': path,
    'parent': '/',
    'entries': [
      {'name': 'dawn.png', 'path': '$path/dawn.png', 'kind': 'file', 'size_bytes': 12},
    ],
    'total_entries': 1,
    'readable': true,
  });

  group('peekDirectory', () {
    test('lists a folder with the token and leaves the Files screen alone', () async {
      Uri? asked;
      String? token;
      final files = await service(
        MockClient((r) async {
          asked = r.url;
          token = r.headers['X-Archangel-Token'];
          return http.Response(listing('/home/me'), 200);
        }),
      );
      final peek = await files.peekDirectory('/home/me');
      expect(peek.access, FileAccess.ok);
      expect(peek.listing!.entries.single.name, 'dawn.png');
      expect(asked!.path, '/api/v1/files/list');
      expect(asked!.queryParameters['path'], '/home/me');
      expect(token, 'tok');
      expect(files.listing, isNull);
      expect(files.currentPath, '');
    });

    test('each way it can go wrong has its own answer', () async {
      Future<FileAccess> code(int status) async =>
          (await (await service(MockClient((_) async => http.Response('', status)))).peekDirectory('/x')).access;
      expect(await code(404), FileAccess.notFound);
      expect(await code(400), FileAccess.notFound);
      expect(await code(403), FileAccess.denied);
      expect(await code(401), FileAccess.denied);
      expect(await code(500), FileAccess.unreachable);
      expect(await code(503), FileAccess.unreachable);
    });

    test('a listing the server marks unreadable is a refusal', () async {
      final files = await service(
        MockClient((_) async => http.Response(jsonEncode({'path': '/x', 'entries': [], 'readable': false}), 200)),
      );
      expect((await files.peekDirectory('/x')).access, FileAccess.denied);
    });

    test('no answer, bad JSON or no pairing never throws', () async {
      final down = await service(MockClient((_) async => throw http.ClientException('offline')));
      expect((await down.peekDirectory('/x')).access, FileAccess.unreachable);
      final junk = await service(MockClient((_) async => http.Response('not json', 200)));
      expect((await junk.peekDirectory('/x')).access, FileAccess.unreachable);
      final unpaired = await service(MockClient((_) async => http.Response('{}', 200)), paired: false);
      expect((await unpaired.peekDirectory('/x')).access, FileAccess.unreachable);
    });
  });

  group('fetchFileBytes', () {
    test('gets the file', () async {
      Uri? asked;
      final files = await service(
        MockClient.streaming((r, body) async {
          asked = r.url;
          return http.StreamedResponse(Stream.value([1, 2, 3]), 200, contentLength: 3);
        }),
      );
      final got = await files.fetchFileBytes('/home/me/dawn.png', maxBytes: 100);
      expect(got.access, FileAccess.ok);
      expect(got.tooLarge, isFalse);
      expect(got.bytes, Uint8List.fromList([1, 2, 3]));
      expect(asked!.path, '/api/v1/files/download');
    });

    test('a file the server says is bigger than the limit is not read', () async {
      var read = false;
      final files = await service(
        MockClient.streaming((r, body) async {
          return http.StreamedResponse(
            Stream.fromFuture(
              Future(() {
                read = true;
                return [1];
              }),
            ),
            200,
            contentLength: 5000,
          );
        }),
      );
      final got = await files.fetchFileBytes('/big.png', maxBytes: 1000);
      expect(got.tooLarge, isTrue);
      expect(got.bytes, isNull);
      expect(read, isFalse);
    });

    test('a file that turns out bigger than it said stops at the limit', () async {
      final files = await service(
        MockClient.streaming((r, body) async {
          return http.StreamedResponse(Stream.fromIterable([List.filled(600, 1), List.filled(600, 1), List.filled(600, 1)]), 200);
        }),
      );
      final got = await files.fetchFileBytes('/big.png', maxBytes: 1000);
      expect(got.tooLarge, isTrue);
      expect(got.bytes, isNull);
    });

    test('gone, refused and unreachable', () async {
      Future<FileAccess> code(int status) async => (await (await service(
        MockClient.streaming((r, b) async => http.StreamedResponse(const Stream.empty(), status)),
      )).fetchFileBytes('/x.png', maxBytes: 10)).access;
      expect(await code(404), FileAccess.notFound);
      expect(await code(403), FileAccess.denied);
      expect(await code(502), FileAccess.unreachable);
      final down = await service(MockClient.streaming((r, b) async => throw http.ClientException('offline')));
      expect((await down.fetchFileBytes('/x.png', maxBytes: 10)).access, FileAccess.unreachable);
      final unpaired = await service(MockClient.streaming((r, b) async => http.StreamedResponse(const Stream.empty(), 200)), paired: false);
      expect((await unpaired.fetchFileBytes('/x.png', maxBytes: 10)).access, FileAccess.unreachable);
    });
  });
}
