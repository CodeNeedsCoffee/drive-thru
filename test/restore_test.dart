import 'dart:convert';
import 'dart:io';

import 'package:drive_thru/auth.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:googleapis_auth/auth_io.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

final clientId = ClientId('1-a.apps.googleusercontent.com', 'GOCSPX-x');

Map<String, dynamic> credsJson(String token, {bool expired = true, String refresh = 'refresh-me'}) =>
    AccessCredentials(
      AccessToken('Bearer', token,
          DateTime.now().toUtc().add(Duration(hours: expired ? -1 : 1))),
      refresh,
      const ['https://www.googleapis.com/auth/drive.readonly'],
    ).toJson();

/// A store holding [accounts] (email -> access token), all expired.
(AuthStore, File) storeWith(Map<String, String> accounts, {String? active}) {
  final dir = Directory.systemTemp.createTempSync('accounts');
  addTearDown(() => dir.deleteSync(recursive: true));
  final file = File('${dir.path}/accounts.json')
    ..writeAsStringSync(jsonEncode({
      'active': active ?? accounts.keys.first,
      'accounts': [
        for (final e in accounts.entries) {'email': e.key, 'credentials': credsJson(e.value)}
      ],
    }));
  return (AuthStore.at(dir), file);
}

http.Response tokenResponse(String token) => http.Response(
    jsonEncode({'access_token': token, 'expires_in': 3600, 'token_type': 'Bearer'}), 200,
    headers: {'content-type': 'application/json'});

final rejecting = MockClient((_) async => http.Response(
    jsonEncode({'error': 'invalid_grant', 'error_description': 'Token has been expired or revoked.'}),
    400,
    headers: {'content-type': 'application/json'}));

void main() {
  test('a sign-in Google rejects is removed; the next account becomes active', () async {
    final (store, _) = storeWith({'mom@x.com': 'a', 'dad@x.com': 'b'});
    expect(await store.restore(clientId, baseClient: rejecting), isNull);
    expect(await store.accountEmails(), ['dad@x.com']);
    expect(await store.activeEmail(), 'dad@x.com');
  });

  test('offline keeps the saved sign-in', () async {
    final (store, _) = storeWith({'mom@x.com': 'a'});
    final offline = MockClient((_) async => throw const SocketException('Failed host lookup'));
    expect(await store.restore(clientId, baseClient: offline), isNotNull);
    expect(await store.accountEmails(), ['mom@x.com']);
  });

  test('an expired access token is refreshed and saved for that account only', () async {
    final (store, file) = storeWith({'mom@x.com': 'a', 'dad@x.com': 'b'});
    final google = MockClient((req) async {
      expect(req.url.host, 'oauth2.googleapis.com');
      return tokenResponse('fresh');
    });
    final client = await store.restore(clientId, email: 'dad@x.com', baseClient: google);
    expect(client?.credentials.accessToken.data, 'fresh');
    await Future<void>.delayed(const Duration(milliseconds: 50)); // let the write land
    final saved = jsonDecode(file.readAsStringSync())['accounts'] as List;
    String tokenOf(String email) =>
        saved.firstWhere((a) => a['email'] == email)['credentials']['accessToken']['data'];
    expect(tokenOf('dad@x.com'), 'fresh');
    expect(tokenOf('mom@x.com'), 'a');
  });

  test('switching and signing out', () async {
    final (store, _) = storeWith({'mom@x.com': 'a', 'dad@x.com': 'b', 'kid@x.com': 'c'});
    await store.setActive('kid@x.com');
    expect(await store.activeEmail(), 'kid@x.com');
    await store.setActive('nobody@x.com'); // not an account: ignored
    expect(await store.activeEmail(), 'kid@x.com');

    await store.signOut('mom@x.com'); // not the active one
    expect(await store.activeEmail(), 'kid@x.com');
    await store.signOut('kid@x.com');
    expect(await store.activeEmail(), 'dad@x.com');
    await store.signOut('dad@x.com');
    expect(await store.activeEmail(), isNull);
    expect(await store.accountEmails(), isEmpty);
  });

  test('accounts are saved, so a fresh start finds them', () async {
    final (store, file) = storeWith({'mom@x.com': 'a', 'dad@x.com': 'b'});
    await store.setActive('dad@x.com');
    await Future<void>.delayed(const Duration(milliseconds: 50));
    final again = AuthStore.at(file.parent);
    expect(await again.accountEmails(), ['mom@x.com', 'dad@x.com']);
    expect(await again.activeEmail(), 'dad@x.com');
    if (!Platform.isWindows) {
      expect(file.statSync().modeString(), 'rw-------');
    }
  });

  test('a sign-in from an older version is carried over, then gets its email', () async {
    final dir = Directory.systemTemp.createTempSync('legacy');
    addTearDown(() => dir.deleteSync(recursive: true));
    final legacy = File('${dir.path}/credentials.json')
      ..writeAsStringSync(jsonEncode(credsJson('old', expired: false)));
    final store = AuthStore.at(dir);
    expect(await store.accountEmails(), ['']);
    expect(await store.activeEmail(), '');
    expect(legacy.existsSync(), isFalse);
    expect(await store.restore(clientId), isNotNull);

    await store.rememberEmail('', 'me@x.com');
    expect(await store.accountEmails(), ['me@x.com']);
    expect(await store.activeEmail(), 'me@x.com');
  });

  test('the sign-in link asks Google for the account chooser', () {
    final url = AuthStore.withAccountChooser(
        'https://accounts.google.com/o/oauth2/v2/auth?client_id=1&access_type=offline&state=s');
    final q = Uri.parse(url).queryParameters;
    expect(q['prompt'], 'select_account consent');
    expect(q['client_id'], '1');
    expect(q['access_type'], 'offline');
    expect(q['state'], 's');
  });
}
