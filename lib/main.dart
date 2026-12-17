import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:googleapis/drive/v3.dart' as drive;
import 'package:googleapis_auth/auth_io.dart';
import 'package:url_launcher/url_launcher.dart';

import 'auth.dart';
import 'download_location.dart';
import 'downloads.dart';
import 'drive_service.dart';
import 'paste_link.dart';
import 'settings.dart';
import 'setup_wizard.dart';

/// Set GDRIVE_VERIFIED=true once Google has verified the app, to hide the
/// "Google hasn't verified this app" tip on the sign-in screen.
const _verified = bool.fromEnvironment('GDRIVE_VERIFIED');

void main() => runApp(const App());

class App extends StatelessWidget {
  const App({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Drive-Thru',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(colorSchemeSeed: Colors.blue, useMaterial3: true),
      darkTheme: ThemeData(
          colorSchemeSeed: Colors.blue, brightness: Brightness.dark, useMaterial3: true),
      home: const Root(),
    );
  }
}

/// Decides which screen to show: setup, sign-in, or the Drive browser.
class Root extends StatefulWidget {
  const Root({super.key});

  @override
  State<Root> createState() => _RootState();
}

class _RootState extends State<Root> {
  AuthStore? _store;
  Settings? _settings;
  ClientId? _clientId;
  bool _loading = true;
  bool _signingIn = false;
  String? _error;
  int _attempt = 0;
  String? _authUrl; // the Google sign-in link while waiting on the browser

  /// Downloads from every account share one list, so they keep going when
  /// you switch accounts.
  final _downloads = DownloadManager();
  final Map<String, AutoRefreshingAuthClient> _clients = {};
  final Map<String, DriveService> _services = {};
  List<String> _accounts = [];
  String? _active;
  bool _addingAccount = false; // sign-in screen opened from the account menu

  @override
  void initState() {
    super.initState();
    _init();
  }

  @override
  void dispose() {
    _downloads.dispose();
    for (final c in _clients.values) {
      c.close();
    }
    super.dispose();
  }

  Future<void> _init() async {
    try {
      final store = await AuthStore.open();
      final settings = await Settings.open();
      final id = await store.loadClientId();
      _store = store;
      _settings = settings;
      _clientId = id;
      if (id != null) {
        // Open the active account; if Google turned it away, try the next.
        var active = await store.activeEmail();
        var dropped = false;
        while (active != null && !await _open(active)) {
          dropped = true;
          active = await store.activeEmail();
        }
        if (dropped && active == null) {
          _error = 'Please sign in again. Google asks for this from time to time.';
        }
      }
      await _refreshAccounts();
    } catch (e) {
      _error = '$e';
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// Makes sure [email] has a working connection. False if Google refused it
  /// (the account is then removed).
  Future<bool> _open(String email) async {
    if (_services.containsKey(email)) return true;
    final client = await _store!.restore(_clientId!, email: email);
    if (client == null) return false;
    _clients[email] = client;
    _services[email] = DriveService(client);
    return true;
  }

  Future<void> _refreshAccounts() async {
    final accounts = await _store!.accountEmails();
    final active = await _store!.activeEmail();
    if (mounted) {
      setState(() {
        _accounts = accounts;
        _active = active;
      });
    }
  }

  Future<void> _switchTo(String email) async {
    if (email == _active) return;
    if (!await _open(email)) {
      await _refreshAccounts();
      _showMessage('Google asked $email to sign in again. Use "Add another account".');
      return;
    }
    await _store!.setActive(email);
    await _refreshAccounts();
  }

  void _showMessage(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  Future<void> _changeClient() async {
    await _store!.forgetClient();
    final id = await _store!.loadClientId();
    setState(() {
      _clientId = id;
      _error = null;
    });
    await _refreshAccounts();
  }

  Future<void> _signIn() async {
    final attempt = ++_attempt;
    setState(() {
      _signingIn = true;
      _error = null;
      _authUrl = null;
    });
    try {
      final (client, email) = await _store!.signIn(_clientId!, onUrl: (url) {
        if (attempt == _attempt && mounted) setState(() => _authUrl = url);
      });
      if (attempt != _attempt) {
        client.close(); // the user pressed Cancel and maybe tried again
        return;
      }
      // Signing in to an account that is already here replaces its connection.
      final old = _services[email];
      if (old != null) _downloads.cancelFor(old);
      _clients.remove(email)?.close();
      _clients[email] = client;
      _services[email] = DriveService(client);
      _addingAccount = false;
      await _refreshAccounts();
    } catch (e) {
      if (attempt == _attempt) setState(() => _error = _describeSignInError(e));
    } finally {
      if (attempt == _attempt && mounted) setState(() => _signingIn = false);
    }
  }

  void _cancelSignIn() => setState(() {
        _attempt++;
        _signingIn = false;
        _authUrl = null;
      });

  /// Leaves the sign-in screen opened by "Add another account".
  void _backToDrive() => setState(() {
        _cancelSignIn();
        _addingAccount = false;
        _error = null;
      });

  /// Opens the same sign-in link again (the app is still waiting for it).
  Future<void> _reopenBrowser() async {
    final url = _authUrl;
    if (url == null) return _signIn();
    if (!await AuthStore.openSignInLink(url) && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('No browser opened. Use the arrow next to "Open the browser again" '
              'to copy the sign-in link, then paste it into your browser.')));
    }
  }

  static String _describeSignInError(Object e) {
    final s = '$e';
    if (s.contains('access_denied')) {
      return 'Sign-in was not finished. Click "Sign in with Google" to try again, '
          'and click Allow (or Continue) on every Google page.';
    }
    if (s.contains('invalid_client')) {
      return 'This copy of the app is not set up correctly. Please ask whoever gave it '
          'to you for a new copy.';
    }
    if (s.contains('SocketException') || s.contains('Failed host lookup')) {
      return 'Could not reach Google. Check your internet connection and try again.';
    }
    return 'Something went wrong while signing in. Please try again.\n($s)';
  }

  /// Signs one account out. Its downloads stop; another account takes over.
  Future<void> _signOut(String email, {bool expired = false}) async {
    final service = _services.remove(email);
    if (service != null) _downloads.cancelFor(service);
    _clients.remove(email)?.close();
    await _store!.signOut(email);
    var next = await _store!.activeEmail();
    while (next != null && !await _open(next)) {
      next = await _store!.activeEmail();
    }
    await _refreshAccounts();
    if (expired) {
      final text = 'Please sign in again${email.isEmpty ? '' : ' as $email'}. '
          'Google asks for this from time to time.';
      if (next == null) {
        setState(() => _error = text);
      } else {
        _showMessage(text);
      }
    }
  }

  /// An account carried over from an older version learns its email.
  Future<void> _emailKnown(String oldEmail, String email) async {
    if (oldEmail == email || email.isEmpty) return;
    await _store!.rememberEmail(oldEmail, email);
    final client = _clients.remove(oldEmail);
    final service = _services.remove(oldEmail);
    if (client != null) _clients[email] = client;
    if (service != null) _services[email] = service;
    await _refreshAccounts();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (_store == null || _settings == null) {
      return Scaffold(body: Center(child: Text(_error ?? 'Could not start.')));
    }
    if (_clientId == null) {
      // Only a build without a built-in client gets here.
      return SetupWizard(
        store: _store!,
        onDone: (id) => setState(() {
          _clientId = id;
          _error = null;
        }),
      );
    }
    final active = _active;
    final service = active == null ? null : _services[active];
    if (service != null && !_addingAccount) {
      return BrowserScreen(
        key: ValueKey(service),
        service: service,
        settings: _settings!,
        downloads: _downloads,
        accounts: _accounts,
        activeEmail: active,
        onSwitchAccount: _switchTo,
        onAddAccount: () => setState(() {
          _addingAccount = true;
          _error = null;
        }),
        onSignOut: () => _signOut(active!),
        onSignInExpired: () => _signOut(active!, expired: true),
        onEmailKnown: (email) => _emailKnown(active!, email),
      );
    }
    return _signInScreen(context);
  }

  Widget _signInScreen(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(32),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.cloud_download_rounded, size: 88, color: theme.colorScheme.primary),
                const SizedBox(height: 16),
                Text('Drive-Thru', style: theme.textTheme.headlineMedium),
                const SizedBox(height: 8),
                Text(
                    _addingAccount
                        ? 'Sign in with another Google account.'
                        : 'Save your Google Drive files to this computer.',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.titleMedium),
                const SizedBox(height: 32),
                if (!_signingIn) ...[
                  SizedBox(
                    width: double.infinity,
                    height: 56,
                    child: FilledButton.icon(
                      onPressed: _signIn,
                      icon: const Icon(Icons.login),
                      label: const Text('Sign in with Google', style: TextStyle(fontSize: 18)),
                    ),
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    'Your web browser will open. Choose your Google account and click Allow. '
                    'Then come back to this window.',
                    textAlign: TextAlign.center,
                  ),
                ] else ...[
                  const CircularProgressIndicator(),
                  const SizedBox(height: 16),
                  Text('Finish signing in in your web browser…',
                      style: theme.textTheme.titleMedium),
                  const SizedBox(height: 8),
                  const Text('When it says "Signed in", come back here.',
                      textAlign: TextAlign.center),
                  const SizedBox(height: 16),
                  Wrap(
                    spacing: 8,
                    alignment: WrapAlignment.center,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      SignInLinkButtons(url: _authUrl, onOpen: _reopenBrowser),
                      TextButton(onPressed: _cancelSignIn, child: const Text('Cancel')),
                    ],
                  ),
                ],
                if (!_verified) ...[
                  const SizedBox(height: 24),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Icon(Icons.info_outline, color: theme.colorScheme.primary),
                        const SizedBox(width: 12),
                        const Expanded(
                          child: Text(
                            'If Google says "Google hasn\'t verified this app", that is expected '
                            'for this app. Click "Continue" (or "Advanced", then "Go to '
                            'Drive-Thru") to carry on.',
                          ),
                        ),
                      ]),
                    ),
                  ),
                ],
                if (_error != null) ...[
                  const SizedBox(height: 16),
                  Text(_error!,
                      textAlign: TextAlign.center,
                      style: TextStyle(color: theme.colorScheme.error)),
                ],
                if (_addingAccount && _active != null) ...[
                  const SizedBox(height: 16),
                  TextButton.icon(
                    onPressed: _backToDrive,
                    icon: const Icon(Icons.arrow_back),
                    label: Text('Back to ${_active!.isEmpty ? 'my Drive' : _active}'),
                  ),
                ],
                if (_store!.hasSavedClient) ...[
                  const SizedBox(height: 24),
                  TextButton(
                      onPressed: _changeClient, child: const Text('Set up a different client')),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// "Open the browser again", with a menu to copy the sign-in link instead.
class SignInLinkButtons extends StatelessWidget {
  const SignInLinkButtons({super.key, required this.url, required this.onOpen});

  final String? url;
  final VoidCallback onOpen;

  Future<void> _copy(BuildContext context) async {
    await Clipboard.setData(ClipboardData(text: url!));
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Sign-in link copied. Paste it into a browser on this computer.')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final shape = StadiumBorder(side: BorderSide(color: scheme.outline));
    // One pill: the main action on the left, the menu arrow on the right.
    return Material(
      shape: shape,
      clipBehavior: Clip.antiAlias,
      color: Colors.transparent,
      child: IntrinsicHeight(
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          InkWell(
            onTap: onOpen,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 10, 16, 10),
              child: Text('Open the browser again',
                  style: TextStyle(color: scheme.primary, fontWeight: FontWeight.w500)),
            ),
          ),
          VerticalDivider(width: 1, thickness: 1, color: scheme.outline),
          PopupMenuButton<String>(
            tooltip: 'More sign-in options',
            enabled: url != null,
            padding: EdgeInsets.zero,
            position: PopupMenuPosition.under,
            itemBuilder: (context) => const [
              PopupMenuItem(
                value: 'copy',
                child: ListTile(
                  leading: Icon(Icons.copy),
                  title: Text('Copy sign-in link'),
                  subtitle: Text('Paste it into a browser on this computer'),
                ),
              ),
            ],
            onSelected: (v) {
              if (v == 'copy') _copy(context);
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Icon(Icons.arrow_drop_down,
                  color: url != null ? scheme.primary : scheme.onSurface.withValues(alpha: 0.38)),
            ),
          ),
        ]),
      ),
    );
  }
}

class BrowserScreen extends StatefulWidget {
  const BrowserScreen({
    super.key,
    required this.service,
    required this.settings,
    required this.onSignOut,
    this.onSignInExpired,
    this.pickFolder = pickFolderWithDialog,
    this.downloads,
    this.accounts = const [],
    this.activeEmail,
    this.onSwitchAccount,
    this.onAddAccount,
    this.onEmailKnown,
  });

  final DriveService service;

  /// The shared download list; the screen makes its own if none is given.
  final DownloadManager? downloads;

  /// Every signed-in account, and the one shown.
  final List<String> accounts;
  final String? activeEmail;
  final void Function(String email)? onSwitchAccount;
  final VoidCallback? onAddAccount;

  /// Tells the app this account's email, when it didn't know it yet.
  final void Function(String email)? onEmailKnown;
  /// Shows the system folder chooser; replaced in tests.
  final FolderPicker pickFolder;
  final Settings settings;
  final VoidCallback onSignOut;

  /// Called when Google no longer accepts the saved sign-in.
  final VoidCallback? onSignInExpired;

  @override
  State<BrowserScreen> createState() => _BrowserScreenState();
}

class _BrowserScreenState extends State<BrowserScreen> {
  late final DownloadManager _downloads = widget.downloads ?? DownloadManager();
  List<Location> _path = [const FolderLocation('root', 'My Drive')];
  List<drive.File> _files = [];
  bool _loading = false;
  String? _error;
  String _email = '';
  String _dest = '';
  bool _picking = false; // a folder chooser is open

  @override
  void initState() {
    super.initState();
    _email = widget.activeEmail ?? '';
    if (_email.isEmpty) {
      widget.service.userEmail().then((e) {
        if (!mounted) return;
        setState(() => _email = e);
        widget.onEmailKnown?.call(e);
      }, onError: (_) {});
    }
    _refreshDest();
    _load();
    if (!widget.settings.hasDownloadChoice) {
      // Right after the first sign-in: ask where downloads should go.
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted) return;
        await showDownloadLocationDialog(context,
            settings: widget.settings, pickFolder: widget.pickFolder, firstTime: true);
        _refreshDest();
      });
    }
  }

  Future<void> _refreshDest() async {
    final d = await widget.settings.downloadFolder();
    if (mounted) setState(() => _dest = d);
  }

  @override
  void dispose() {
    if (widget.downloads == null) _downloads.dispose(); // only if it's ours
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final files = await widget.service.list(_path.last);
      if (mounted) setState(() => _files = files);
    } catch (e) {
      if (AuthStore.isSignInRejected(e) && widget.onSignInExpired != null) {
        widget.onSignInExpired!();
        return;
      }
      if (mounted) {
        setState(() => _error = '$e'.contains('SocketException')
            ? 'Could not reach Google. Check your internet connection.'
            : 'Could not open this folder.\n($e)');
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _goTo(List<Location> path) {
    _path = path;
    _load();
  }

  Future<void> _changeDest() async {
    await showDownloadLocationDialog(context,
        settings: widget.settings, pickFolder: widget.pickFolder);
    await _refreshDest();
  }

  /// The folder for this download: the saved one, or ask (null = cancelled).
  Future<String?> _folderFor(List<drive.File> items) async {
    if (!widget.settings.askEachTime) return _dest.isEmpty ? null : _dest;
    if (_picking) return null; // one chooser at a time
    _picking = true;
    try {
      final what = items.length == 1 ? '"${items.first.name}"' : '${items.length} items';
      final picked = await widget.pickFolder(
          'Where should $what be saved?', widget.settings.lastAskedFolder ?? _dest);
      if (picked != null) await widget.settings.setLastAskedFolder(picked);
      return picked;
    } finally {
      _picking = false;
    }
  }

  Future<void> _downloadItems(List<drive.File> items) async {
    if (items.isEmpty) return;
    final folder = await _folderFor(items);
    if (folder == null || !mounted) return;
    try {
      await _downloads.enqueue(widget.service, items, folder);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Could not start the download. Please try again.\n($e)')));
      }
    }
  }

  /// Opens a shared link: a folder opens here, a file downloads.
  Future<void> _pasteLink() async {
    final f = await showPasteLinkDialog(context, widget.service);
    if (f == null || !mounted) return;
    if (isFolder(f)) {
      _goTo([FolderLocation(f.id!, f.name ?? 'Shared folder')]);
    } else {
      await _downloadItems([f]);
    }
  }

  List<drive.File> get _downloadable => _files.where((f) => !isUnsupportedNative(f)).toList();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final first = _path.first;
    final inShared = first is SharedWithMe;
    final inMyDrive = first is FolderLocation && first.id == 'root';
    return Scaffold(
      appBar: AppBar(
        title: SegmentedButton<bool>(
          showSelectedIcon: false,
          segments: const [
            ButtonSegment(value: false, icon: Icon(Icons.folder), label: Text('My Drive')),
            ButtonSegment(value: true, icon: Icon(Icons.people), label: Text('Shared with me')),
          ],
          // Neither is selected while showing a folder opened from a link.
          emptySelectionAllowed: true,
          selected: {if (inShared) true, if (inMyDrive) false},
          onSelectionChanged: (s) {
            if (s.isEmpty) return;
            _goTo([s.first ? const SharedWithMe() : const FolderLocation('root', 'My Drive')]);
          },
        ),
        actions: [
          TextButton.icon(
            onPressed: _pasteLink,
            icon: const Icon(Icons.link),
            label: const Text('Paste link'),
          ),
          IconButton(tooltip: 'Refresh', onPressed: _load, icon: const Icon(Icons.refresh)),
          _accountMenu(),
          const SizedBox(width: 8),
        ],
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Where we are, with a Back button and "download everything here".
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 16, 8),
            child: Row(children: [
              IconButton(
                tooltip: 'Back',
                onPressed: _path.length > 1 ? () => _goTo(_path.sublist(0, _path.length - 1)) : null,
                icon: const Icon(Icons.arrow_back),
              ),
              Expanded(
                child: Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    for (var i = 0; i < _path.length; i++) ...[
                      if (i > 0) const Icon(Icons.chevron_right, size: 18),
                      TextButton(
                        onPressed:
                            i == _path.length - 1 ? null : () => _goTo(_path.sublist(0, i + 1)),
                        child: Text(_path[i].name, style: const TextStyle(fontSize: 16)),
                      ),
                    ],
                  ],
                ),
              ),
              if (_downloadable.isNotEmpty)
                FilledButton.icon(
                  onPressed: () => _downloadItems(_downloadable),
                  icon: const Icon(Icons.download),
                  label: const Text('Download everything here'),
                ),
            ]),
          ),
          const Divider(height: 1),
          if (_loading) const LinearProgressIndicator(),
          Expanded(child: _buildList(theme)),
          _DownloadBar(
            manager: _downloads,
            dest: _dest,
            askEachTime: widget.settings.askEachTime,
            onChangeDest: _changeDest,
          ),
        ],
      ),
    );
  }

  /// Top right: who is signed in, switch account, add one, sign out.
  Widget _accountMenu() {
    final others = widget.accounts.where((a) => a != _email && a.isNotEmpty).toList();
    return PopupMenuButton<String>(
      tooltip: _email.isEmpty ? 'Account' : 'Account: $_email',
      icon: const Icon(Icons.account_circle),
      itemBuilder: (context) => [
        if (_email.isNotEmpty)
          PopupMenuItem(
            enabled: false,
            child: ListTile(
              leading: const Icon(Icons.check),
              title: Text(_email),
              subtitle: const Text('Showing this account'),
            ),
          ),
        for (final a in others)
          PopupMenuItem(
            value: 'switch:$a',
            child: ListTile(
              leading: const Icon(Icons.swap_horiz),
              title: Text(a),
              subtitle: const Text('Switch to this account'),
            ),
          ),
        const PopupMenuDivider(),
        if (widget.onAddAccount != null)
          const PopupMenuItem(
            value: 'add',
            child: ListTile(leading: Icon(Icons.person_add), title: Text('Add another account')),
          ),
        PopupMenuItem(
          value: 'out',
          child: ListTile(
            leading: const Icon(Icons.logout),
            title: Text(_email.isEmpty ? 'Sign out' : 'Sign out of $_email'),
          ),
        ),
      ],
      onSelected: (v) {
        if (v == 'out') widget.onSignOut();
        if (v == 'add') widget.onAddAccount?.call();
        if (v.startsWith('switch:')) widget.onSwitchAccount?.call(v.substring(7));
      },
    );
  }

  Widget _buildList(ThemeData theme) {
    if (_error != null) {
      return Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(_error!, textAlign: TextAlign.center, style: TextStyle(color: theme.colorScheme.error)),
          const SizedBox(height: 12),
          OutlinedButton(onPressed: _load, child: const Text('Try again')),
        ]),
      );
    }
    if (!_loading && _files.isEmpty) {
      return const Center(child: Text('Nothing here'));
    }
    return ListView.separated(
      itemCount: _files.length,
      separatorBuilder: (_, _) => const Divider(height: 1, indent: 72),
      itemBuilder: (context, i) {
        final f = _files[i];
        final folder = isFolder(f);
        final unsupported = isUnsupportedNative(f);
        final detail = folder ? 'Folder · click to open' : fileDetail(f);
        return ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 4),
          leading: Icon(_iconFor(f), size: 32, color: folder ? theme.colorScheme.primary : null),
          title: Text(f.name ?? '', overflow: TextOverflow.ellipsis),
          subtitle: Text(detail),
          onTap: folder ? () => _goTo([..._path, FolderLocation(f.id!, f.name ?? '')]) : null,
          trailing: unsupported
              ? null
              : OutlinedButton.icon(
                  onPressed: () => _downloadItems([f]),
                  icon: const Icon(Icons.download, size: 18),
                  label: const Text('Download'),
                ),
        );
      },
    );
  }

  static IconData _iconFor(drive.File f) {
    final m = f.mimeType ?? '';
    if (m == folderMime) return Icons.folder;
    if (m.endsWith('.document')) return Icons.description;
    if (m.endsWith('.spreadsheet')) return Icons.table_chart;
    if (m.endsWith('.presentation')) return Icons.slideshow;
    if (m.startsWith('image/')) return Icons.image;
    if (m.startsWith('video/')) return Icons.movie;
    if (m.startsWith('audio/')) return Icons.audiotrack;
    if (m == 'application/pdf') return Icons.picture_as_pdf;
    return Icons.insert_drive_file;
  }
}

/// The strip at the bottom: where files go, progress, and "Open folder".
class _DownloadBar extends StatelessWidget {
  const _DownloadBar({
    required this.manager,
    required this.dest,
    required this.askEachTime,
    required this.onChangeDest,
  });

  final DownloadManager manager;
  final String dest;
  final bool askEachTime;
  final VoidCallback onChangeDest;

  Future<void> _openFolder(String path) async {
    await launchUrl(Uri.file(path));
  }

  void _showDetails(BuildContext context) => showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Download details'),
          content: SizedBox(width: 520, height: 420, child: DownloadsPanel(manager: manager)),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close')),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: manager,
      builder: (context, _) {
        final total = manager.tasks.length;
        final Widget status;
        if (manager.scanning != null) {
          status = const _Status(
            icon: SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2)),
            text: 'Getting ready…',
          );
        } else if (manager.busy) {
          final running = manager.running;
          final text = running.length == 1
              ? 'Downloading ${manager.finishedCount + 1} of $total: ${running.first.file.name}'
              : running.isEmpty
                  ? 'Getting ready…'
                  : 'Downloading ${running.length} files at once · '
                      '${manager.finishedCount} of $total done';
          status = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _Status(
              icon: const Icon(Icons.downloading),
              text: text,
              action: Wrap(spacing: 8, children: [
                TextButton(onPressed: () => _showDetails(context), child: const Text('Details')),
                TextButton(onPressed: manager.cancelAll, child: const Text('Stop')),
              ]),
            ),
            const SizedBox(height: 6),
            LinearProgressIndicator(value: manager.fraction),
          ]);
        } else if (total > 0) {
          final failed = manager.failedCount;
          status = _Status(
            icon: Icon(failed == 0 ? Icons.check_circle : Icons.warning_amber,
                color: failed == 0 ? Colors.green : theme.colorScheme.error),
            text: failed == 0
                ? 'Done! ${manager.doneCount} file${manager.doneCount == 1 ? '' : 's'} saved.'
                : '${manager.doneCount} saved, $failed could not be downloaded.',
            action: Wrap(spacing: 8, children: [
              if (failed > 0)
                TextButton(onPressed: manager.retryFailed, child: const Text('Try again')),
              TextButton(onPressed: () => _showDetails(context), child: const Text('Details')),
              FilledButton.icon(
                onPressed: () => _openFolder(manager.lastFolder ?? dest),
                icon: const Icon(Icons.folder_open),
                label: const Text('Open folder'),
              ),
              IconButton(
                tooltip: 'Dismiss',
                onPressed: manager.clearFinished,
                icon: const Icon(Icons.close),
              ),
            ]),
          );
        } else {
          status = const SizedBox.shrink();
        }
        return Material(
          color: theme.colorScheme.surfaceContainerHigh,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 12, 16, 12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (total > 0 || manager.busy) ...[status, const SizedBox(height: 8)],
              Row(children: [
                const Icon(Icons.save_alt, size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                      askEachTime
                          ? 'Asks where to save each time'
                          : 'Saving to ${prettyPath(dest)}',
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium),
                ),
                TextButton(onPressed: onChangeDest, child: const Text('Change')),
              ]),
            ]),
          ),
        );
      },
    );
  }
}

class _Status extends StatelessWidget {
  const _Status({required this.icon, required this.text, this.action});

  final Widget icon;
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Row(children: [
      icon,
      const SizedBox(width: 12),
      Expanded(
          child: Text(text,
              overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.titleSmall)),
      ?action,
    ]);
  }
}

/// Per-file list, shown from the "Details" button.
class DownloadsPanel extends StatelessWidget {
  const DownloadsPanel({super.key, required this.manager});

  final DownloadManager manager;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: manager,
      builder: (context, _) => ListView.builder(
        itemCount: manager.tasks.length,
        itemBuilder: (context, i) {
          final t = manager.tasks[i];
          return ListTile(
            dense: true,
            leading: switch (t.state) {
              TaskState.queued => const Icon(Icons.schedule),
              TaskState.running => const Icon(Icons.downloading),
              TaskState.done => const Icon(Icons.check_circle, color: Colors.green),
              TaskState.failed => Icon(Icons.error, color: theme.colorScheme.error),
              TaskState.cancelled => const Icon(Icons.cancel),
              TaskState.skipped => const Icon(Icons.block),
            },
            title: Text(t.label, overflow: TextOverflow.ellipsis),
            subtitle: t.state == TaskState.running
                ? LinearProgressIndicator(value: t.fraction)
                : t.message != null
                    ? Text(t.message!, maxLines: 2, overflow: TextOverflow.ellipsis)
                    : null,
          );
        },
      ),
    );
  }
}

/// The system folder chooser.
Future<String?> pickFolderWithDialog(String title, String? initial) =>
    FilePicker.getDirectoryPath(dialogTitle: title, initialDirectory: initial);
