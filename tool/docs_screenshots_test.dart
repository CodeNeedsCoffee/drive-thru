// Renders the screenshots in docs/images. Run with scripts/screenshots.sh,
// not `flutter test` (it lives outside test/ on purpose).
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:drive_thru/auth.dart';
import 'package:drive_thru/drive_service.dart';
import 'package:drive_thru/main.dart';
import 'package:drive_thru/settings.dart';
import 'package:drive_thru/setup_wizard.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import '../test/browser_test.dart' show fakeDrive, settle;

class FakePaths extends PathProviderPlatform {
  FakePaths(this.dir);
  final String dir;
  @override
  Future<String?> getApplicationSupportPath() async => dir;
  @override
  Future<String?> getDownloadsPath() async => '${Platform.environment['HOME']}/Downloads';
}

Future<void> fonts() async {
  const fontDir = String.fromEnvironment('FONT_DIR');
  const iconFont = String.fromEnvironment('ICON_FONT');
  for (final (fam, path) in [('Roboto', '$fontDir/Roboto-Regular.ttf'), ('Roboto', '$fontDir/Roboto-Medium.ttf'), ('MaterialIcons', iconFont)]) {
    final l = FontLoader(fam)..addFont(Future.value(ByteData.sublistView(File(path).readAsBytesSync())));
    await l.load();
  }
}

Widget app(Widget home) => MaterialApp(debugShowCheckedModeBanner: false,
    theme: ThemeData(colorSchemeSeed: Colors.blue, useMaterial3: true), home: home);

void main() {
  testWidgets('docs shots', (tester) async {
    tester.view.physicalSize = const Size(2000, 1400);
    tester.view.devicePixelRatio = 2;
    final tmp = Directory.systemTemp.createTempSync('shots');
    PathProviderPlatform.instance = FakePaths(tmp.path);
    await tester.runAsync(fonts);

    await tester.runAsync(() async => tester.pumpWidget(const App()));
    await settle(tester);
    await expectLater(find.byType(App), matchesGoldenFile('../docs/images/sign-in.png'));

    final settings = Settings.at(File('${tmp.path}/s.json'));
    await tester.runAsync(() => settings.setDownloadFolder('${Platform.environment['HOME']}/Downloads/Google Drive'));
    await tester.runAsync(() async => tester.pumpWidget(app(
        BrowserScreen(service: DriveService(fakeDrive()), settings: settings, onSignOut: () {}))));
    await settle(tester);
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('../docs/images/drive.png'));
    await tester.runAsync(() async {
      await tester.tap(find.text('Download everything here'));
      await Future<void>.delayed(const Duration(milliseconds: 500));
    });
    await settle(tester);
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('../docs/images/done.png'));

    // Right after the first sign-in: "Where should downloads go?"
    final fresh = Settings.at(File('${tmp.path}/fresh.json'));
    await tester.runAsync(() async => tester.pumpWidget(app(
        BrowserScreen(key: UniqueKey(), service: DriveService(fakeDrive()), settings: fresh, onSignOut: () {}))));
    await settle(tester);
    await tester.pumpAndSettle();
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('../docs/images/download-location.png'));

    tester.view.physicalSize = const Size(1600, 2200);
    await tester.runAsync(() async => tester.pumpWidget(app(
        SetupWizard(store: AuthStore.at(tmp), onDone: (_) {}))));
    await settle(tester);
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('../docs/images/setup-screen.png'));
  });
}
