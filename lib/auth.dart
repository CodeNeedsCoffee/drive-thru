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
///   accounts.json      - the signed-in accounts and their saved tokens
///                        (older versions kept one in credentials.json)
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
  File get _legacyCredsFile => File(p.join(_dir.path, 'credentials.json'));
  File get _accountsFile => File(p.join(_dir.path, 'accounts.json'));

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

  /// Removes the saved client (and the sign-ins made with it).
  Future<void> forgetClient() async {
    await _load();
    _accounts.clear();
    _active = null;
    await _write();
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

  // ---- Accounts ----------------------------------------------------------

  final List<Account> _accounts = [];
  String? _active;
  bool _loaded = false;
  Future<void> _writing = Future.value();

  /// Signed-in accounts, in the order they were added.
  Future<List<String>> accountEmails() async {
    await _load();
    return [for (final a in _accounts) a.email];
  }

  /// The account the app shows, or null if nobody is signed in.
  Future<String?> activeEmail() async {
    await _load();
    return _active;
  }

  Future<void> setActive(String email) async {
    await _load();
    if (_find(email) == null) return;
    _active = email;
    await _write();
  }

  /// Fills in the email of an account carried over from an older version.
  Future<void> rememberEmail(String oldEmail, String email) async {
    await _load();
    final a = _find(oldEmail);
    if (a == null || oldEmail == email || email.isEmpty) return;
    _accounts.removeWhere((x) => x.email == email && x != a);
    if (_active == oldEmail) _active = email;
    a.email = email;
    await _write();
  }

  Account? _find(String email) => _accounts.where((a) => a.email == email).firstOrNull;

  Future<void> _load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      if (await _accountsFile.exists()) {
        final json = jsonDecode(await _accountsFile.readAsString()) as Map<String, dynamic>;
        for (final a in json['accounts'] as List) {
          final m = a as Map<String, dynamic>;
          _accounts.add(Account(m['email'] as String,
              AccessCredentials.fromJson(m['credentials'] as Map<String, dynamic>)));
        }
        _active = json['active'] as String?;
      } else if (await _legacyCredsFile.exists()) {
        // One sign-in from before accounts existed; its email is filled in later.
        final json = jsonDecode(await _legacyCredsFile.readAsString());
        _accounts.add(Account('', AccessCredentials.fromJson(json as Map<String, dynamic>)));
        _active = '';
        await _write();
        await _legacyCredsFile.delete();
      }
    } catch (_) {
      _accounts.clear(); // unreadable: start signed out
      _active = null;
    }
    if (_active != null && _find(_active!) == null) _active = _accounts.firstOrNull?.email;
  }

  /// Writes accounts.json, one write at a time, readable only by this user.
  Future<void> _write() {
    final json = jsonEncode({
      'active': _active,
      'accounts': [
        for (final a in _accounts) {'email': a.email, 'credentials': a.creds.toJson()}
      ],
    });
    return _writing = _writing.then((_) async {
      await _accountsFile.writeAsString(json, flush: true);
      if (!Platform.isWindows) await Process.run('chmod', ['600', _accountsFile.path]);
    });
  }

  /// Restores a saved account (the active one by default) without a browser
  /// round trip, if possible.
  ///
  /// An expired access token is refreshed right away, so a sign-in Google no
  /// longer accepts (revoked, or the 7-day limit for Testing projects) is
  /// removed and the app asks to sign in again, instead of failing later.
  /// When Google can't be reached, the saved sign-in is kept and used anyway.
  Future<AutoRefreshingAuthClient?> restore(ClientId clientId,
      {String? email, http.Client? baseClient}) async {
    await _load();
    final key = email ?? _active;
    final account = key == null ? null : _find(key);
    if (account == null) return null;
    if (account.creds.refreshToken == null) {
      await signOut(account.email);
      return null;
    }
    final base = baseClient ?? http.Client();
    if (account.creds.accessToken.hasExpired) {
      try {
        account.creds = await refreshCredentials(clientId, account.creds, base);
        await _write();
      } catch (e) {
        if (isSignInRejected(e)) {
          base.close();
          await signOut(account.email);
          return null;
        }
        // Offline or a hiccup: keep the sign-in; the next request retries.
      }
    }
    final client = autoRefreshingClient(clientId, account.creds, base);
    _persist(client, account);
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

  /// Opens the system browser for Google sign-in, listening on a loopback
  /// port, and adds (or refreshes) that account and makes it the active one.
  /// [onUrl] gets the sign-in link, so it can be opened again or copied.
  Future<(AutoRefreshingAuthClient, String)> signIn(ClientId clientId,
      {void Function(String url)? onUrl}) async {
    await _load();
    final client = await clientViaUserConsent(
      clientId,
      scopes,
      (url) async {
        url = withAccountChooser(url);
        onUrl?.call(url);
        // If no browser opens, the link can still be copied from the app.
        await openSignInLink(url);
      },
      customPostAuthPage: _doneHtml,
    );
    String email;
    try {
      final about = await drive.DriveApi(client).about.get($fields: 'user(emailAddress)');
      email = about.user?.emailAddress ?? '';
    } catch (_) {
      email = ''; // filled in later by rememberEmail
    }
    final existing = _find(email);
    final account = existing ?? Account(email, client.credentials);
    account.creds = client.credentials;
    if (existing == null) _accounts.add(account);
    _active = email;
    await _write();
    _persist(client, account);
    return (client, email);
  }

  /// Makes Google show its account chooser (so another account can be
  /// added) and the consent page (so it always hands out a refresh token).
  static String withAccountChooser(String url) {
    final uri = Uri.parse(url);
    return uri.replace(queryParameters: {
      ...uri.queryParameters,
      'prompt': 'select_account consent',
    }).toString();
  }

  /// Opens a sign-in link in the default browser. False if none opened.
  static Future<bool> openSignInLink(String url) async {
    try {
      return await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    } catch (_) {
      return false;
    }
  }

  /// Forgets one account. Another one becomes active, if there is one.
  Future<void> signOut(String email) async {
    await _load();
    _accounts.removeWhere((a) => a.email == email);
    if (_active == email) _active = _accounts.firstOrNull?.email;
    await _write();
  }

  void _persist(AutoRefreshingAuthClient client, Account account) {
    client.credentialUpdates.listen((c) {
      account.creds = c;
      if (_accounts.contains(account)) _write();
    });
  }
}

/// A signed-in Google account and its saved tokens.
class Account {
  Account(this.email, this.creds);

  String email;
  AccessCredentials creds;
}

const _doneHtml = '''<!DOCTYPE html><html><head><meta charset="utf-8">
<title>Signed in</title><style>body{font-family:system-ui,sans-serif;display:grid;
place-items:center;height:90vh;margin:0;color:#202124}div{text-align:center}</style>
</head><body><div><h1>&#10003; Signed in</h1>
<p>You can close this tab and go back to Drive-Thru.</p></div></body></html>''';
