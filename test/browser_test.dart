import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:drive_thru/drive_service.dart';
import 'package:drive_thru/main.dart';
import 'package:drive_thru/settings.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// A fake Drive: one folder with a PDF, a Google Doc, a form, and a subfolder.
http.Client fakeDrive() => MockClient((req) async {
      final path = req.url.path;
      if (path.endsWith('/about')) {
        return http.Response(jsonEncode({'user': {'emailAddress': 'me@example.com'}}), 200,
            headers: {'content-type': 'application/json'});
      }
      if (path.endsWith('/export')) {
        return http.Response('DOCX', 200, headers: {'content-type': 'application/octet-stream'});
      }
      if (req.url.queryParameters['alt'] == 'media') {
        return http.Response('PDFDATA', 200, headers: {'content-type': 'application/pdf'});
      }
      if (path.endsWith('/files')) {
        final q = req.url.queryParameters['q'] ?? '';
        final files = q.contains("'root'")
            ? [
                {'id': 'f1', 'name': 'Holiday photos', 'mimeType': folderMime},
                {'id': 'p1', 'name': 'Tax return 2025.pdf', 'mimeType': 'application/pdf', 'size': '7'},
                {'id': 'd1', 'name': 'Shopping list', 'mimeType': 'application/vnd.google-apps.document'},
                {'id': 'x1', 'name': 'Party RSVP', 'mimeType': 'application/vnd.google-apps.form'},
              ]
            : [
                {'id': 'p2', 'name': 'beach.pdf', 'mimeType': 'application/pdf', 'size': '7'},
              ];
        return http.Response(jsonEncode({'files': files}), 200,
            headers: {'content-type': 'application/json'});
      }
      return http.Response('not found: $path', 404);
    });

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await tester.pump();
  }
}

void main() {
  testWidgets('browse and download everything into the save folder', (tester) async {
    tester.view.physicalSize = const Size(1000, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final tmp = Directory.systemTemp.createTempSync('gdd');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final settings = Settings.at(File('${tmp.path}/settings.json'));
    await tester.runAsync(() => settings.setDownloadFolder('${tmp.path}/out'));

    await tester.runAsync(() async {
      await tester.pumpWidget(MaterialApp(
        home: BrowserScreen(
            service: DriveService(fakeDrive()), settings: settings, onSignOut: () {}),
      ));
    });
    await settle(tester);

    expect(find.text('Tax return 2025.pdf'), findsOneWidget);
    expect(find.text('This kind of Google file cannot be downloaded'), findsOneWidget);
    expect(find.textContaining('Saving to'), findsOneWidget);
    // The form has no Download button: 3 rows can be downloaded.
    expect(find.widgetWithText(OutlinedButton, 'Download'), findsNWidgets(3));

    await tester.runAsync(() async {
      await tester.tap(find.text('Download everything here'));
      await Future<void>.delayed(const Duration(milliseconds: 500));
    });
    await settle(tester);

    expect(find.text('Done! 3 files saved.'), findsOneWidget);
    expect(find.text('Open folder'), findsOneWidget);
    final out = '${tmp.path}/out';
    expect(File('$out/Tax return 2025.pdf').readAsStringSync(), 'PDFDATA');
    expect(File('$out/Shopping list.docx').readAsStringSync(), 'DOCX');
    expect(File('$out/Holiday photos/beach.pdf').existsSync(), isTrue);
    expect(File('$out/Party RSVP').existsSync(), isFalse);
  });
}
