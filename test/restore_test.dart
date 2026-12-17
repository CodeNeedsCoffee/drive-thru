import 'dart:convert';
import 'dart:io';

import 'package:drive_thru/auth.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:googleapis_auth/auth_io.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

final clientId = ClientId('1-a.apps.googleusercontent.com', 'GOCSPX-x');

/// Saves credentials whose access token expired an hour ago.
Future<(AuthStore, File)> storeWithExpiredSignIn() async {
  final dir = Directory.systemTemp.createTempSync('restore');
  addTearDown(() => dir.deleteSync(recursive: true));
  final creds = AccessCredentials(
    AccessToken('Bearer', 'old', DateTime.now().toUtc().subtract(const Duration(hours: 1))),
    'refresh-me',
    const ['https://www.googleapis.com/auth/drive.readonly'],
  );
  final file = File('${dir.path}/credentials.json')..writeAsStringSync(jsonEncode(creds.toJson()));
  return (AuthStore.at(dir), file);
}

void main() {
  test('a sign-in Google rejects is cleared, so the app asks to sign in', () async {
    final (store, file) = await storeWithExpiredSignIn();
    final google = MockClient((_) async => http.Response(
        jsonEncode({'error': 'invalid_grant', 'error_description': 'Token has been expired or revoked.'}),
        400,
        headers: {'content-type': 'application/json'}));
    expect(await store.restore(clientId, baseClient: google), isNull);
    expect(file.existsSync(), isFalse);
  });

  test('offline keeps the saved sign-in', () async {
    final (store, file) = await storeWithExpiredSignIn();
    final offline = MockClient((_) async => throw const SocketException('Failed host lookup'));
    expect(await store.restore(clientId, baseClient: offline), isNotNull);
    expect(file.existsSync(), isTrue);
  });

  test('an expired access token is refreshed and saved', () async {
    final (store, file) = await storeWithExpiredSignIn();
    final google = MockClient((req) async {
      expect(req.url.host, 'oauth2.googleapis.com');
      return http.Response(
          jsonEncode({'access_token': 'fresh', 'expires_in': 3600, 'token_type': 'Bearer'}), 200,
          headers: {'content-type': 'application/json'});
    });
    final client = await store.restore(clientId, baseClient: google);
    expect(client?.credentials.accessToken.data, 'fresh');
    expect(file.readAsStringSync(), contains('fresh'));
    expect(file.readAsStringSync(), contains('refresh-me'));
  });
}
