import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

class DriveFile {
  final String id;
  final String name;
  const DriveFile(this.id, this.name);
}

/// The few Google Drive operations the backup needs.
abstract class DriveApi {
  /// Finds (or creates) a folder by name under [parentId] ('root' = My Drive).
  Future<String> folder(String name, String parentId);

  /// Files directly inside a folder.
  Future<List<DriveFile>> list(String folderId);

  /// Creates a file, or replaces the contents of [existingId]. Returns the id.
  Future<String> put(String name, String parentId, Uint8List bytes,
      {String? existingId, String mime = 'application/json'});

  Future<Uint8List> download(String fileId);
}

class DriveAuthError implements Exception {
  @override
  String toString() => 'Google rejected the sign-in token';
}

/// Drive REST v3 over plain HTTPS, with a token from [token].
class HttpDriveApi implements DriveApi {
  final Future<String> Function() token;
  final http.Client _http;
  HttpDriveApi(this.token, {http.Client? client}) : _http = client ?? http.Client();

  static const _api = 'https://www.googleapis.com/drive/v3/files';
  static const _upload = 'https://www.googleapis.com/upload/drive/v3/files';
  static const _folderMime = 'application/vnd.google-apps.folder';

  Future<Map<String, String>> _h([Map<String, String>? more]) async =>
      {'Authorization': 'Bearer ${await token()}', ...?more};

  void _check(http.Response r) {
    if (r.statusCode == 401) throw DriveAuthError();
    if (r.statusCode >= 300) {
      throw Exception('Drive ${r.request?.method} failed (${r.statusCode}): '
          '${r.body.length > 200 ? r.body.substring(0, 200) : r.body}');
    }
  }

  static String _q(String s) => s.replaceAll('\\', '\\\\').replaceAll("'", "\\'");

  @override
  Future<String> folder(String name, String parentId) async {
    final q = "name = '${_q(name)}' and mimeType = '$_folderMime' "
        "and '$parentId' in parents and trashed = false";
    final r = await _http.get(
        Uri.parse(_api).replace(queryParameters: {'q': q, 'fields': 'files(id,name)', 'spaces': 'drive'}),
        headers: await _h());
    _check(r);
    final files = (jsonDecode(r.body)['files'] as List);
    if (files.isNotEmpty) return files.first['id'] as String;
    final c = await _http.post(Uri.parse('$_api?fields=id'),
        headers: await _h({'Content-Type': 'application/json'}),
        body: jsonEncode({'name': name, 'mimeType': _folderMime, 'parents': [parentId]}));
    _check(c);
    return jsonDecode(c.body)['id'] as String;
  }

  @override
  Future<List<DriveFile>> list(String folderId) async {
    final out = <DriveFile>[];
    String? page;
    do {
      final r = await _http.get(
          Uri.parse(_api).replace(queryParameters: {
            'q': "'$folderId' in parents and trashed = false",
            'fields': 'nextPageToken,files(id,name)',
            'pageSize': '1000',
            if (page != null) 'pageToken': page,
          }),
          headers: await _h());
      _check(r);
      final j = jsonDecode(r.body) as Map<String, dynamic>;
      for (final f in j['files'] as List) {
        out.add(DriveFile(f['id'] as String, f['name'] as String));
      }
      page = j['nextPageToken'] as String?;
    } while (page != null);
    return out;
  }

  @override
  Future<String> put(String name, String parentId, Uint8List bytes,
      {String? existingId, String mime = 'application/json'}) async {
    if (existingId != null) {
      final r = await _http.patch(Uri.parse('$_upload/$existingId?uploadType=media&fields=id'),
          headers: await _h({'Content-Type': mime}), body: bytes);
      if (r.statusCode != 404) {
        _check(r);
        return existingId;
      }
      // Deleted in Drive meanwhile: create it again below.
    }
    const b = 'ns400z-boundary-7f3a';
    final meta = jsonEncode({'name': name, 'parents': [parentId]});
    final body = BytesBuilder()
      ..add(utf8.encode('--$b\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n$meta\r\n'
          '--$b\r\nContent-Type: $mime\r\n\r\n'))
      ..add(bytes)
      ..add(utf8.encode('\r\n--$b--'));
    final r = await _http.post(Uri.parse('$_upload?uploadType=multipart&fields=id'),
        headers: await _h({'Content-Type': 'multipart/related; boundary=$b'}), body: body.toBytes());
    _check(r);
    return jsonDecode(r.body)['id'] as String;
  }

  @override
  Future<Uint8List> download(String fileId) async {
    final r = await _http.get(Uri.parse('$_api/$fileId?alt=media'), headers: await _h());
    _check(r);
    return r.bodyBytes;
  }
}
