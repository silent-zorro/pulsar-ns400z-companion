import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pulsar_ns400z_companion/core/cloud/drive_api.dart';

void main() {
  test('finds-or-creates a folder and uploads multipart with the token', () async {
    final seen = <http.Request>[];
    final api = HttpDriveApi(() async => 'tok123', client: MockClient((r) async {
      seen.add(r);
      expect(r.headers['Authorization'], 'Bearer tok123');
      if (r.method == 'GET') return http.Response('{"files":[]}', 200);
      if (r.url.path == '/drive/v3/files') return http.Response('{"id":"folder1"}', 200);
      return http.Response('{"id":"file1"}', 200);
    }));
    expect(await api.folder("Rider's rides", 'root'), 'folder1');
    expect(seen[0].url.queryParameters['q'], contains(r"name = 'Rider\'s rides'"));
    expect(jsonDecode(seen[1].body)['mimeType'], 'application/vnd.google-apps.folder');

    final id = await api.put('a.json', 'folder1', Uint8List.fromList(utf8.encode('{"x":1}')));
    expect(id, 'file1');
    final up = seen.last;
    expect(up.url.queryParameters['uploadType'], 'multipart');
    expect(up.headers['Content-Type'], startsWith('multipart/related; boundary='));
    expect(up.body, contains('"parents":["folder1"]'));
    expect(up.body, contains('{"x":1}'));
  });

  test('401 becomes a token error so the app can refresh it', () async {
    final api = HttpDriveApi(() async => 't', client: MockClient((_) async => http.Response('', 401)));
    expect(() => api.list('f'), throwsA(isA<DriveAuthError>()));
  });

  test('replacing a file deleted in Drive creates it again', () async {
    final methods = <String>[];
    final api = HttpDriveApi(() async => 't', client: MockClient((r) async {
      methods.add(r.method);
      if (r.method == 'PATCH') return http.Response('', 404);
      return http.Response('{"id":"new"}', 200);
    }));
    expect(await api.put('b.json', 'f', Uint8List(0), existingId: 'gone'), 'new');
    expect(methods, ['PATCH', 'POST']);
  });
}
