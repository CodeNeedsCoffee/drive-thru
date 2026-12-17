import 'dart:io';

import 'package:drive_thru/download_location.dart';
import 'package:drive_thru/settings.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory tmp;
  late Settings settings;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('loc');
    settings = Settings.at(File('${tmp.path}/settings.json'));
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  Future<void> open(WidgetTester tester, {bool firstTime = true, String? browseTo}) async {
    await tester.runAsync(() async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: DownloadLocationDialog(
            settings: settings,
            firstTime: firstTime,
            pickFolder: (_, _) async => browseTo,
          ),
        ),
      ));
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pumpAndSettle();
  }

  Future<void> save(WidgetTester tester) async {
    await tester.runAsync(() async {
      await tester.tap(find.text('Save'));
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pumpAndSettle();
  }

  testWidgets('first time has no Cancel; "Prompt me every time" is saved', (tester) async {
    await open(tester);
    expect(find.text('Where should downloads go?'), findsOneWidget);
    expect(find.text('Cancel'), findsNothing);
    expect(find.text('Same location every time'), findsOneWidget);
    await tester.tap(find.text('Same location every time'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Prompt me every time').last);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('folder')), findsNothing);
    await save(tester);
    expect(settings.hasDownloadChoice, isTrue);
    expect(settings.askEachTime, isTrue);
  });

  testWidgets('"Same location every time" saves a typed folder and creates it', (tester) async {
    await open(tester);
    final dest = '${tmp.path}/My Drive files';
    await tester.enterText(find.byKey(const ValueKey('folder')), dest);
    await save(tester);
    expect(settings.askEachTime, isFalse);
    expect(await tester.runAsync(settings.downloadFolder), dest);
    expect(Directory(dest).existsSync(), isTrue);
  });

  testWidgets('Browse… fills in the folder', (tester) async {
    await open(tester, browseTo: '${tmp.path}/picked');
    await tester.tap(find.text('Browse…'));
    await tester.pumpAndSettle();
    await save(tester);
    expect(await tester.runAsync(settings.downloadFolder), '${tmp.path}/picked');
  });

  testWidgets('a folder that is not a full location is refused', (tester) async {
    await open(tester);
    await tester.enterText(find.byKey(const ValueKey('folder')), 'Downloads');
    await save(tester);
    expect(find.textContaining('full location'), findsOneWidget);
    expect(settings.hasDownloadChoice, isFalse);
  });
}
