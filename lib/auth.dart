import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:googleapis/drive/v3.dart' as drive;
import 'package:googleapis_auth/auth_io.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

/// Read-only access to the signed-in user's whole Drive.
const scopes = [drive.DriveApi.driveReadonlyScope];

/// Handles the OAuth client file, sign-in, and keeping the user signed in.
///
/// Everything secret lives in the app's support folder, never in the repo:
///   oauth_client.json  - the "Desktop app" client downloaded from Google Cloud
///   credentials.json   - the saved refresh token for the signed-in user
class AuthStore {
  AuthStore._(this._dir);

  /// For tests: a store in a given folder.
  AuthStore.at(this._dir);

  final Directory _dir;

  static Future<AuthStore> open() async {
    final dir = await getApplicationSupportDirectory();
    await dir.create(recursive: true);
    return AuthStore._(dir);
  }

  File get _clientFile => File(p.join(_dir.path, 'oauth_client.json'));
  File get _credsFile => File(p.join(_dir.path, 'credentials.json'));

  String get folderPath => _dir.path;

  /// A client compiled into the app from .env by scripts/flutter.sh,
  /// so people using that build never see the setup steps.
  static ClientId? get builtInClient {
    const id = String.fromEnvironment('GDRIVE_CLIENT_ID');
    const secret = String.fromEnvironment('GDRIVE_CLIENT_SECRET');
    return id.isEmpty ? null : ClientId(id, secret.isEmpty ? null : secret);
  }

  /// The client set up in the app, else the built-in one, else null.
  Future<ClientId?> loadClientId() async {
    if (await _clientFile.exists()) {
      try {
        return parseClientFile(await _clientFile.readAsString());
      } on FormatException {
        await _clientFile.delete();
      }
    }
    return builtInClient;
  }

  bool get hasSavedClient => _clientFile.existsSync();

  /// Saves a client ID and secret typed or pasted into the setup screen.
  Future<ClientId> saveClient(String id, String secret) async {
    id = id.trim();
    secret = secret.trim();
    if (!RegExp(r'^[\w-]+\.apps\.googleusercontent\.com$').hasMatch(id)) {
      throw const FormatException(
          'That does not look like a client ID. It ends in .apps.googleusercontent.com');
    }
    if (secret.isEmpty) throw const FormatException('Paste the client secret too.');
    await _clientFile.writeAsString(
        jsonEncode({
          'installed': {'client_id': id, 'client_secret': secret}
        }),
        flush: true);
    return ClientId(id, secret);
  }

  /// Removes the saved client (and the sign-in made with it).
  Future<void> forgetClient() async {
    await signOut();
    if (await _clientFile.exists()) await _clientFile.delete();
  }

  /// Validates and stores a client JSON file chosen by the user.
  Future<ClientId> importClientFile(String sourcePath) async {
    final text = await File(sourcePath).readAsString();
    final id = parseClientFile(text); // throws FormatException if wrong
    await _clientFile.writeAsString(text, flush: true);
    return id;
  }

  /// Accepts the JSON Google Cloud Console downloads for a Desktop client
  /// ({"installed": {...}}), or a plain {"client_id", "client_secret"} map.
  static ClientId parseClientFile(String text) {
    final Object? decoded;
    try {
      decoded = jsonDecode(text);
    } on FormatException {
      throw const FormatException('That file is not JSON.');
    }
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('That file is not an OAuth client file.');
    }
    final inner = decoded['installed'] ?? decoded['web'] ?? decoded;
    if (inner is! Map<String, dynamic> || inner['client_id'] is! String) {
      throw const FormatException(
          'No client_id found. Download the JSON for a "Desktop app" OAuth client.');
    }
    return ClientId(inner['client_id'] as String, inner['client_secret'] as String?);
  }

  /// Restores the last session without a browser round trip, if possible.
  ///
  /// An expired access token is refreshed right away, so a sign-in Google no
  /// longer accepts (revoked, or the 7-day limit for Testing projects) sends
  /// the user back to the sign-in screen instead of failing later. When
  /// Google can't be reached, the saved sign-in is kept and used anyway.
  Future<AutoRefreshingAuthClient?> restore(ClientId clientId, {http.Client? baseClient}) async {
    if (!await _credsFile.exists()) return null;
    AccessCredentials creds;
    try {
      final json = jsonDecode(await _credsFile.readAsString());
      creds = AccessCredentials.fromJson(json as Map<String, dynamic>);
    } catch (_) {
      await signOut();
      return null;
    }
    if (creds.refreshToken == null) {
      await signOut();
      return null;
    }
    final base = baseClient ?? http.Client();
    if (creds.accessToken.hasExpired) {
      try {
        creds = await refreshCredentials(clientId, creds, base);
        await _save(creds);
      } catch (e) {
        if (isSignInRejected(e)) {
          base.close();
          await signOut();
          return null;
        }
        // Offline or a hiccup: keep the sign-in; the next request retries.
      }
    }
    final client = autoRefreshingClient(clientId, creds, base);
    _persist(client);
    return client;
  }

  /// True when Google refused the saved sign-in, so the user must sign in
  /// again (as opposed to a network problem).
  static bool isSignInRejected(Object e) {
    if (e is AccessDeniedException) return true;
    if (e is ServerRequestFailedException) {
      return e.statusCode == 400 || e.statusCode == 401;
    }
    if (e is drive.DetailedApiRequestError) return e.status == 401;
    return false;
  }

  /// Opens the system browser for Google sign-in, listening on a loopback port.
  /// [onUrl] gets the sign-in link, so it can be opened again or copied.
  Future<AutoRefreshingAuthClient> signIn(ClientId clientId,
      {void Function(String url)? onUrl}) async {
    final client = await clientViaUserConsent(
      clientId,
      scopes,
      (url) async {
        onUrl?.call(url);
        // If no browser opens, the link can still be copied from the app.
        await openSignInLink(url);
      },
      customPostAuthPage: _doneHtml,
    );
    await _save(client.credentials);
    _persist(client);
    return client;
  }

  /// Opens a sign-in link in the default browser. False if none opened.
  static Future<bool> openSignInLink(String url) async {
    try {
      return await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    } catch (_) {
      return false;
    }
  }

  Future<void> signOut() async {
    if (await _credsFile.exists()) await _credsFile.delete();
  }

  void _persist(AutoRefreshingAuthClient client) {
    client.credentialUpdates.listen(_save);
  }

  Future<void> _save(AccessCredentials creds) async {
    await _credsFile.writeAsString(jsonEncode(creds.toJson()), flush: true);
    if (!Platform.isWindows) {
      await Process.run('chmod', ['600', _credsFile.path]);
    }
  }
}

const _doneHtml = '''<!DOCTYPE html><html><head><meta charset="utf-8">
<title>Signed in</title><style>body{font-family:system-ui,sans-serif;display:grid;
place-items:center;height:90vh;margin:0;color:#202124}div{text-align:center}</style>
</head><body><div><h1>&#10003; Signed in</h1>
<p>You can close this tab and go back to Drive-Thru.</p></div></body></html>''';
