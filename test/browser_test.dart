import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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

    // Dismiss the finished bar: only the save location is left.
    await tester.tap(find.byTooltip('Dismiss'));
    await tester.pump();
    expect(find.textContaining('Done!'), findsNothing);
    expect(find.text('Open folder'), findsNothing);
    expect(find.textContaining('Saving to'), findsOneWidget);
    expect(File('$out/Tax return 2025.pdf').existsSync(), isTrue, reason: 'files stay');
  });

  Future<void> show(WidgetTester tester, Settings settings,
      {Future<String?> Function(String, String?)? pick}) async {
    tester.view.physicalSize = const Size(1000, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await tester.pumpWidget(MaterialApp(
        home: BrowserScreen(
          service: DriveService(fakeDrive()),
          settings: settings,
          onSignOut: () {},
          pickFolder: pick ?? (_, _) async => null,
        ),
      ));
    });
    await settle(tester);
  }

  Future<void> tapAndWait(WidgetTester tester, Finder f) async {
    await tester.runAsync(() async {
      await tester.tap(f);
      await Future<void>.delayed(const Duration(milliseconds: 500));
    });
    await settle(tester);
  }

  testWidgets('"Prompt me every time" asks for a folder on each download', (tester) async {
    final tmp = Directory.systemTemp.createTempSync('ask');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final settings = Settings.at(File('${tmp.path}/settings.json'));
    await tester.runAsync(settings.setAskEachTime);
    final asked = <String>[];
    var answer = '${tmp.path}/first';
    await show(tester, settings, pick: (title, _) async {
      asked.add(title);
      return answer;
    });
    expect(find.text('Asks where to save each time'), findsOneWidget);

    final rowButton = find.widgetWithText(OutlinedButton, 'Download');
    await tapAndWait(tester, rowButton.at(1)); // Tax return 2025.pdf
    expect(asked, ['Where should "Tax return 2025.pdf" be saved?']);
    expect(File('${tmp.path}/first/Tax return 2025.pdf').existsSync(), isTrue);

    answer = '${tmp.path}/second';
    await tapAndWait(tester, rowButton.at(2)); // Shopping list
    expect(asked.length, 2);
    expect(File('${tmp.path}/second/Shopping list.docx').existsSync(), isTrue);
    expect(settings.lastAskedFolder, '${tmp.path}/second');
  });

  testWidgets('cancelling the folder prompt downloads nothing', (tester) async {
    final tmp = Directory.systemTemp.createTempSync('ask');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final settings = Settings.at(File('${tmp.path}/settings.json'));
    await tester.runAsync(settings.setAskEachTime);
    await show(tester, settings); // the picker returns null = Cancel
    await tapAndWait(tester, find.text('Download everything here'));
    expect(find.textContaining('Done!'), findsNothing);
    expect(tmp.listSync().map((e) => e.path.split('/').last), ['settings.json']);
  });

  testWidgets('the first time, it asks where downloads should go', (tester) async {
    final tmp = Directory.systemTemp.createTempSync('first');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final settings = Settings.at(File('${tmp.path}/settings.json'));
    await show(tester, settings);
    expect(find.text('Where should downloads go?'), findsOneWidget);

    await tester.tap(find.text('Same location every time'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Prompt me every time').last);
    await tester.pumpAndSettle();
    await tapAndWait(tester, find.text('Save'));
    await tester.pumpAndSettle(); // let the dialog finish closing
    expect(find.text('Where should downloads go?'), findsNothing);
    expect(settings.askEachTime, isTrue);
    expect(find.text('Asks where to save each time'), findsOneWidget);
  });

  testWidgets('the sign-in link can be copied while waiting', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform,
        (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String;
      }
      return null;
    });
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SignInLinkButtons(url: 'https://accounts.google.com/o/oauth2/auth?x=1', onOpen: () {}),
      ),
    ));
    await tester.tap(find.byTooltip('More sign-in options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Copy sign-in link'));
    await tester.pumpAndSettle();
    expect(copied, 'https://accounts.google.com/o/oauth2/auth?x=1');
    expect(find.textContaining('Sign-in link copied'), findsOneWidget);
  });

  testWidgets('the account menu switches, adds and signs out', (tester) async {
    final tmp = Directory.systemTemp.createTempSync('acct');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final settings = Settings.at(File('${tmp.path}/settings.json'));
    await tester.runAsync(() => settings.setDownloadFolder(tmp.path));
    final events = <String>[];
    tester.view.physicalSize = const Size(1000, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await tester.pumpWidget(MaterialApp(
        home: BrowserScreen(
          service: DriveService(fakeDrive()),
          settings: settings,
          accounts: const ['mom@x.com', 'dad@x.com'],
          activeEmail: 'mom@x.com',
          onSwitchAccount: (e) => events.add('switch $e'),
          onAddAccount: () => events.add('add'),
          onSignOut: () => events.add('out'),
        ),
      ));
    });
    await settle(tester);

    Future<void> choose(String text) async {
      await tester.tap(find.byTooltip('Account: mom@x.com'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(text));
      await tester.pumpAndSettle();
    }

    await choose('dad@x.com');
    await choose('Add another account');
    await choose('Sign out of mom@x.com');
    expect(events, ['switch dad@x.com', 'add', 'out']);
  });
}
