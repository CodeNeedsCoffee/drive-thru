import 'dart:convert';
import 'dart:io';

import 'package:drive_thru/drive_link.dart';
import 'package:drive_thru/drive_service.dart';
import 'package:drive_thru/main.dart';
import 'package:drive_thru/settings.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'browser_test.dart' show settle;

const folderId = 'FOLDER-shared-0123456789';
const fileId = 'FILE-public-0123456789';
const oldFileId = 'OLDFILE-public-0123456789';

http.Response json(Object o) =>
    http.Response(jsonEncode(o), 200, headers: {'content-type': 'application/json'});

/// A Drive where someone shared a folder (needing a resource key) and a
/// file. Records the resource-key header of every request.
class SharedDrive {
  final keyHeaders = <String, String?>{}; // request -> X-Goog-Drive-Resource-Keys

  http.Client get client => MockClient((req) async {
        final path = req.url.path;
        final q = req.url.queryParameters['q'] ?? '';
        keyHeaders['${req.url.path}?q=$q'] = req.headers['X-Goog-Drive-Resource-Keys'];
        if (req.url.queryParameters['alt'] == 'media') {
          return http.Response('BYTES', 200, headers: {'content-type': 'application/pdf'});
        }
        if (path.endsWith('/files/$folderId')) {
          if (req.headers['X-Goog-Drive-Resource-Keys'] != '$folderId/0-key') {
            return http.Response('{"error":{"code":404,"message":"File not found"}}', 404,
                headers: {'content-type': 'application/json'});
          }
          return json({'id': folderId, 'name': 'Cousins photos', 'mimeType': folderMime,
              'resourceKey': '0-key'});
        }
        if (path.endsWith('/files/$fileId')) {
          return json({'id': fileId, 'name': 'Recipe.pdf', 'mimeType': 'application/pdf', 'size': '5'});
        }
        if (path.endsWith('/files') && q.contains("'$folderId' in parents")) {
          return json({
            'files': [
              {'id': oldFileId, 'name': 'beach.pdf', 'mimeType': 'application/pdf', 'size': '5',
                'resourceKey': '0-old'},
            ]
          });
        }
        if (path.endsWith('/files')) return json({'files': []}); // My Drive is empty
        if (path.endsWith('/about')) return json({'user': {'emailAddress': 'me@x.com'}});
        return http.Response('{"error":{"code":404,"message":"File not found"}}', 404,
            headers: {'content-type': 'application/json'});
      });
}

void main() {
  test('a folder link with a resource key opens, lists and downloads', () async {
    final drive = SharedDrive();
    final service = DriveService(drive.client);
    final folder = await service
        .openLink(parseDriveLink('https://drive.google.com/drive/folders/$folderId?resourcekey=0-key')!);
    expect(folder.name, 'Cousins photos');

    final files = await service.expand([folder]);
    expect(files.single.$1.name, 'beach.pdf');
    final tmp = Directory.systemTemp.createTempSync('link');
    addTearDown(() => tmp.deleteSync(recursive: true));
    await service.download(files.single.$1, tmp.path, files.single.$2);
    expect(File('${tmp.path}/Cousins photos/beach.pdf').readAsStringSync(), 'BYTES');

    // Each request carried the key of the file or folder it was about.
    expect(drive.keyHeaders.entries.where((e) => e.key.contains("'$folderId' in parents")).single.value,
        '$folderId/0-key');
    expect(drive.keyHeaders.entries.where((e) => e.key.endsWith('/files/$oldFileId?q=')).single.value,
        '$oldFileId/0-old');
  });

  test('a link this account cannot see says so', () async {
    final service = DriveService(SharedDrive().client);
    await expectLater(service.openLink(const DriveLink('NOPE-0123456789abc')),
        throwsA(isA<LinkNotFound>()));
    // Same folder without its resource key: Google answers "not found".
    await expectLater(service.openLink(const DriveLink(folderId)), throwsA(isA<LinkNotFound>()));
  });

  Future<(Directory, Settings)> screen(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1100, 750);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final tmp = Directory.systemTemp.createTempSync('linkui');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final settings = Settings.at(File('${tmp.path}/settings.json'));
    await tester.runAsync(() => settings.setDownloadFolder('${tmp.path}/out'));
    await tester.runAsync(() async {
      await tester.pumpWidget(MaterialApp(
        home: BrowserScreen(
            service: DriveService(SharedDrive().client), settings: settings, onSignOut: () {}),
      ));
    });
    await settle(tester);
    return (tmp, settings);
  }

  Future<void> pasteAndOpen(WidgetTester tester, String link) async {
    await tester.tap(find.text('Paste link'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('link')), link);
    await tester.runAsync(() async {
      await tester.tap(find.text('Open'));
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await settle(tester);
    await tester.pumpAndSettle();
  }

  testWidgets('pasting a folder link opens the folder to download from', (tester) async {
    final (tmp, _) = await screen(tester);
    await pasteAndOpen(tester, 'https://drive.google.com/drive/folders/$folderId?resourcekey=0-key');
    expect(find.text('Cousins photos'), findsOneWidget); // where we are
    expect(find.text('beach.pdf'), findsOneWidget);

    await tester.runAsync(() async {
      await tester.tap(find.text('Download everything here'));
      await Future<void>.delayed(const Duration(milliseconds: 500));
    });
    await settle(tester);
    expect(File('${tmp.path}/out/beach.pdf').readAsStringSync(), 'BYTES');

    await tester.tap(find.text('My Drive').first); // back to your own Drive
    await settle(tester);
    expect(find.text('beach.pdf'), findsNothing);
  });

  testWidgets('pasting a file link offers to download it', (tester) async {
    final (tmp, _) = await screen(tester);
    await pasteAndOpen(tester, 'https://drive.google.com/file/d/$fileId/view?usp=sharing');
    expect(find.text('Recipe.pdf'), findsOneWidget);
    expect(find.text('5 B'), findsOneWidget);
    await tester.runAsync(() async {
      await tester.tap(find.widgetWithText(FilledButton, 'Download'));
      await Future<void>.delayed(const Duration(milliseconds: 500));
    });
    await settle(tester);
    await tester.pumpAndSettle(); // the dialog closes
    await settle(tester);
    expect(find.text('Done! 1 file saved.'), findsOneWidget);
    expect(File('${tmp.path}/out/Recipe.pdf').readAsStringSync(), 'BYTES');
  });

  testWidgets('something that is not a Drive link is explained', (tester) async {
    await screen(tester);
    await pasteAndOpen(tester, 'https://example.com/photos');
    expect(find.textContaining("doesn't look like a Google Drive link"), findsOneWidget);
  });
}
