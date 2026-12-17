import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:drive_thru/auth.dart';
import 'package:drive_thru/setup_wizard.dart';
import 'package:googleapis_auth/auth_io.dart';

void main() {
  testWidgets('setup saves a pasted client and rejects a bad one', (tester) async {
    tester.view.physicalSize = const Size(900, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final dir = Directory.systemTemp.createTempSync('gdd');
    addTearDown(() => dir.deleteSync(recursive: true));
    final store = AuthStore.at(dir);
    ClientId? saved;

    await tester.pumpWidget(MaterialApp(
        home: SetupWizard(store: store, onDone: (id) => saved = id)));
    expect(find.text('Create a Google Cloud project'), findsOneWidget);

    final idField = find.widgetWithText(TextField, 'Client ID');
    final secretField = find.widgetWithText(TextField, 'Client secret');
    final save = find.text('Save and continue');

    Future<void> submit(String id, String secret) async {
      await tester.enterText(idField, id);
      await tester.enterText(secretField, secret);
      await tester.pump();
      await tester.ensureVisible(save);
      await tester.pumpAndSettle();
      // Real file IO only completes outside the test's fake clock.
      await tester.runAsync(() async {
        await tester.tap(save);
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      await tester.pumpAndSettle();
    }

    await submit('nonsense', 'x');
    expect(find.textContaining('does not look like a client ID'), findsOneWidget);
    expect(saved, isNull);

    await submit(' 12-ab.apps.googleusercontent.com ', 'GOCSPX-s');
    expect(saved?.identifier, '12-ab.apps.googleusercontent.com');
    expect(saved?.secret, 'GOCSPX-s');
    final reloaded = await tester.runAsync(store.loadClientId);
    expect(reloaded?.identifier, '12-ab.apps.googleusercontent.com');
  });
}
