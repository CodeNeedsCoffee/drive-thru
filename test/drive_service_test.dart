import 'package:flutter_test/flutter_test.dart';
import 'package:drive_thru/auth.dart';
import 'package:drive_thru/drive_service.dart';
import 'package:googleapis/drive/v3.dart' as drive;

void main() {
  test('safeName strips characters file systems reject', () {
    expect(safeName('a/b:c?.txt'), 'a_b_c_.txt');
    expect(safeName('..'), '_');
    expect(safeName('  ok  '), 'ok');
  });

  test('formatBytes', () {
    expect(formatBytes(512), '512 B');
    expect(formatBytes(1536), '1.5 KB');
    expect(formatBytes(null), '');
  });

  test('native Google types are exported or marked unsupported', () {
    final doc = drive.File(mimeType: 'application/vnd.google-apps.document');
    final form = drive.File(mimeType: 'application/vnd.google-apps.form');
    final pdf = drive.File(mimeType: 'application/pdf');
    final folder = drive.File(mimeType: folderMime);
    expect(exportFormats[doc.mimeType]!.$2, '.docx');
    expect(isUnsupportedNative(form), isTrue);
    expect(isUnsupportedNative(pdf), isFalse);
    expect(isUnsupportedNative(folder), isFalse);
  });

  test('parseClientFile reads the Google Cloud desktop client JSON', () {
    final id = AuthStore.parseClientFile(
        '{"installed":{"client_id":"abc.apps.googleusercontent.com","client_secret":"s"}}');
    expect(id.identifier, 'abc.apps.googleusercontent.com');
    expect(id.secret, 's');
    expect(() => AuthStore.parseClientFile('{"nope":1}'), throwsFormatException);
    expect(() => AuthStore.parseClientFile('not json'), throwsFormatException);
  });
}
