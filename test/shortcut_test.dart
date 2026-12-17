import 'dart:convert';
import 'dart:io';

import 'package:drive_thru/drive_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response json(Object o) =>
    http.Response(jsonEncode(o), 200, headers: {'content-type': 'application/json'});

/// Root holds a shortcut to a Sheet and a shortcut to a folder. That folder
/// holds a file and a shortcut back to itself.
http.Client driveWithShortcuts() => MockClient((req) async {
      final path = req.url.path;
      if (path.endsWith('/export')) {
        expect(path, contains('sheet-target'));
        return http.Response('XLSX', 200, headers: {'content-type': 'application/octet-stream'});
      }
      if (req.url.queryParameters['alt'] == 'media') {
        return http.Response('MP3', 200, headers: {'content-type': 'audio/mpeg'});
      }
      final q = req.url.queryParameters['q'] ?? '';
      if (q.contains("'root'")) {
        return json({
          'files': [
            {
              'id': 'sc1',
              'name': 'All Your Pain In One Video!',
              'mimeType': shortcutMime,
              'shortcutDetails': {
                'targetId': 'sheet-target',
                'targetMimeType': 'application/vnd.google-apps.spreadsheet'
              },
            },
            {
              'id': 'sc2',
              'name': 'Music',
              'mimeType': shortcutMime,
              'shortcutDetails': {'targetId': 'music', 'targetMimeType': folderMime},
            },
          ]
        });
      }
      if (q.contains("'music'")) {
        return json({
          'files': [
            {'id': 'song', 'name': 'song.mp3', 'mimeType': 'audio/mpeg', 'size': '3'},
            {
              'id': 'sc3',
              'name': 'Music again',
              'mimeType': shortcutMime,
              'shortcutDetails': {'targetId': 'music', 'targetMimeType': folderMime},
            },
          ]
        });
      }
      return http.Response('not found: $path $q', 404);
    });

void main() {
  test('shortcuts are listed as what they point to', () async {
    final files = await DriveService(driveWithShortcuts()).list(const FolderLocation('root', 'My Drive'));
    expect(files.map((f) => (f.id, f.name, f.mimeType)), [
      ('sheet-target', 'All Your Pain In One Video!', 'application/vnd.google-apps.spreadsheet'),
      ('music', 'Music', folderMime),
    ]);
    expect(files.where(isUnsupportedNative), isEmpty);
  });

  test('a folder shortcut is followed, and a loop back to it stops', () async {
    final service = DriveService(driveWithShortcuts());
    final top = await service.list(const FolderLocation('root', 'My Drive'));
    final out = await service.expand(top);
    expect(out.map((e) => '${e.$2}|${e.$1.name}'),
        ['|All Your Pain In One Video!', 'Music|song.mp3']);
  });

  test('a shortcut to a Google Sheet downloads the Sheet as Excel', () async {
    final tmp = Directory.systemTemp.createTempSync('sc');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final service = DriveService(driveWithShortcuts());
    final sheet = (await service.list(const FolderLocation('root', 'My Drive'))).first;
    final saved = await service.download(sheet, tmp.path, '');
    expect(saved, endsWith('All Your Pain In One Video!.xlsx'));
    expect(File(saved).readAsStringSync(), 'XLSX');
  });
}
