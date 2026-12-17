import 'dart:async';
import 'dart:io';

import 'package:googleapis/drive/v3.dart' as drive;
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import 'drive_link.dart';

const folderMime = 'application/vnd.google-apps.folder';
const shortcutMime = 'application/vnd.google-apps.shortcut';

/// Google-native files have no bytes of their own; they must be exported.
/// Maps each native type to the format we export it as, and the extension.
const exportFormats = <String, (String, String)>{
  'application/vnd.google-apps.document': (
    'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    '.docx'
  ),
  'application/vnd.google-apps.spreadsheet': (
    'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    '.xlsx'
  ),
  'application/vnd.google-apps.presentation': (
    'application/vnd.openxmlformats-officedocument.presentationml.presentation',
    '.pptx'
  ),
  'application/vnd.google-apps.drawing': ('image/png', '.png'),
  'application/vnd.google-apps.script': ('application/vnd.google-apps.script+json', '.json'),
};

bool isFolder(drive.File f) => f.mimeType == folderMime;

/// Native types we cannot export at all (forms, sites, maps...).
bool isUnsupportedNative(drive.File f) =>
    (f.mimeType ?? '').startsWith('application/vnd.google-apps.') &&
    !isFolder(f) &&
    !exportFormats.containsKey(f.mimeType);

/// One line about a file for people: its size, or what it's saved as.
String fileDetail(drive.File f) {
  if (isFolder(f)) return 'Folder';
  if (isUnsupportedNative(f)) return 'This kind of Google file cannot be downloaded';
  final export = exportFormats[f.mimeType];
  if (export != null) return 'Saved as a ${export.$2.substring(1).toUpperCase()} file';
  return formatBytes(int.tryParse(f.size ?? ''));
}

/// Where to list from: a folder id, or the special "shared with me" view.
sealed class Location {
  const Location(this.name);
  final String name;
}

class FolderLocation extends Location {
  const FolderLocation(this.id, super.name);
  final String id;
}

class SharedWithMe extends Location {
  const SharedWithMe() : super('Shared with me');
}

class DriveService {
  DriveService(http.Client client) : this._(_ResourceKeyClient(client));
  DriveService._(this._keys) : api = drive.DriveApi(_keys);

  final _ResourceKeyClient _keys;
  final drive.DriveApi api;

  static const _fileFields = 'id, name, mimeType, size, modifiedTime, resourceKey, '
      'shortcutDetails(targetId, targetMimeType, targetResourceKey)';
  static const _fields = 'nextPageToken, files($_fileFields)';

  /// Remembers the resource key of a file, if it has one.
  void _learnKey(drive.File f) {
    final key = f.resourceKey;
    if (f.id != null && key != null && key.isNotEmpty) _keys.keys[f.id!] = key;
  }

  /// Looks up the file or folder a pasted link points to. Throws
  /// [LinkNotFound] if this account can't see it.
  Future<drive.File> openLink(DriveLink link) async {
    if (link.resourceKey != null) _keys.keys[link.id] = link.resourceKey!;
    try {
      final f = await api.files.get(link.id, $fields: _fileFields, supportsAllDrives: true)
          as drive.File;
      _learnKey(f);
      final resolved = resolveShortcut(f);
      _learnKey(resolved);
      return resolved;
    } on drive.DetailedApiRequestError catch (e) {
      if (e.status == 404 || e.status == 403) throw const LinkNotFound();
      rethrow;
    }
  }

  /// A shortcut stands in for the file or folder it points to, under the
  /// shortcut's own name. Everything else is returned as it is.
  static drive.File resolveShortcut(drive.File f) {
    final target = f.shortcutDetails;
    if (f.mimeType != shortcutMime || target?.targetId == null) return f;
    return drive.File(
      id: target!.targetId,
      name: f.name,
      mimeType: target.targetMimeType,
      modifiedTime: f.modifiedTime,
      resourceKey: target.targetResourceKey,
    );
  }

  Future<String> userEmail() async {
    final about = await api.about.get($fields: 'user(emailAddress)');
    return about.user?.emailAddress ?? '';
  }

  Future<List<drive.File>> list(Location loc) async {
    final q = switch (loc) {
      FolderLocation(:final id) => "'$id' in parents and trashed = false",
      SharedWithMe() => 'sharedWithMe = true and trashed = false',
    };
    final out = <drive.File>[];
    String? token;
    do {
      final page = await api.files.list(
        q: q,
        $fields: _fields,
        orderBy: 'folder,name_natural',
        pageSize: 1000,
        pageToken: token,
        supportsAllDrives: true,
        includeItemsFromAllDrives: true,
      );
      for (final f in page.files ?? const <drive.File>[]) {
        _learnKey(f);
        final resolved = resolveShortcut(f);
        _learnKey(resolved);
        out.add(resolved);
      }
      token = page.nextPageToken;
    } while (token != null);
    return out;
  }

  /// Expands a selection into (file, relative path) pairs, walking folders.
  Future<List<(drive.File, String)>> expand(
    List<drive.File> selection, {
    void Function(String folder)? onScan,
  }) async {
    final out = <(drive.File, String)>[];
    final seen = <String>{}; // shortcuts can loop back to a parent folder
    Future<void> walk(drive.File f, String rel) async {
      final name = safeName(f.name ?? f.id!);
      if (isFolder(f)) {
        if (!seen.add(f.id!)) return;
        onScan?.call(p.join(rel, name));
        for (final child in await list(FolderLocation(f.id!, name))) {
          await walk(child, p.join(rel, name));
        }
      } else {
        out.add((f, rel));
      }
    }

    for (final f in selection) {
      await walk(f, '');
    }
    return out;
  }

  /// Downloads (or exports) one file into [destDir]/[rel]. Returns the path.
  /// [onBytes] gets (received, total-or-null) as data arrives.
  Future<String> download(
    drive.File f,
    String destDir,
    String rel, {
    void Function(int received, int? total)? onBytes,
    bool Function()? cancelled,
  }) async {
    final export = exportFormats[f.mimeType];
    var name = safeName(f.name ?? f.id!);
    if (export != null && p.extension(name).toLowerCase() != export.$2) {
      name += export.$2;
    }
    final dir = Directory(p.join(destDir, rel));
    await dir.create(recursive: true);
    final target = _unique(p.join(dir.path, name));
    _reserved.add(target);
    try {
      return await _fetch(f, export, target, onBytes, cancelled);
    } finally {
      _reserved.remove(target);
    }
  }

  Future<String> _fetch(
    drive.File f,
    (String, String)? export,
    String target,
    void Function(int received, int? total)? onBytes,
    bool Function()? cancelled,
  ) async {
    final media = export != null
        ? await api.files.export(f.id!, export.$1,
            downloadOptions: drive.DownloadOptions.fullMedia)
        : await api.files.get(f.id!,
            supportsAllDrives: true,
            downloadOptions: drive.DownloadOptions.fullMedia) as drive.Media;
    if (media is! drive.Media) throw StateError('No data returned for ${f.name}');

    final total = media.length ?? int.tryParse(f.size ?? '');
    final part = File('$target.part');
    final sink = part.openWrite();
    var received = 0;
    try {
      await for (final chunk in media.stream) {
        if (cancelled?.call() ?? false) throw const DownloadCancelled();
        sink.add(chunk);
        received += chunk.length;
        onBytes?.call(received, total);
      }
      await sink.close();
      await part.rename(target);
    } catch (_) {
      await sink.close();
      if (await part.exists()) await part.delete();
      rethrow;
    }
    return target;
  }

  /// Names being downloaded right now, so two parallel downloads of the
  /// same name don't pick the same file.
  static final Set<String> _reserved = {};

  static bool _taken(String path) => _reserved.contains(path) || File(path).existsSync();

  /// Never overwrite: "a.txt" -> "a (1).txt" if it exists.
  static String _unique(String path) {
    if (!_taken(path)) return path;
    final ext = p.extension(path);
    final base = path.substring(0, path.length - ext.length);
    for (var i = 1;; i++) {
      final candidate = '$base ($i)$ext';
      if (!_taken(candidate)) return candidate;
    }
  }
}

/// A pasted link this account can't open: it doesn't exist, or it isn't
/// shared with this account or with "anyone with the link".
class LinkNotFound implements Exception {
  const LinkNotFound();
}

/// Adds the header Google needs for older link-shared files: their resource
/// key, sent with requests about that file or about a folder's contents.
class _ResourceKeyClient extends http.BaseClient {
  _ResourceKeyClient(this._inner);

  final http.Client _inner;
  final Map<String, String> keys = {}; // file id -> resource key

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    if (keys.isNotEmpty) {
      final url = request.url;
      final ids = <String>{};
      final segs = url.pathSegments;
      final i = segs.indexOf('files');
      if (i >= 0 && i + 1 < segs.length) ids.add(segs[i + 1]);
      final q = url.queryParameters['q'];
      if (q != null) {
        for (final m in RegExp(r"'([\w-]+)' in parents").allMatches(q)) {
          ids.add(m.group(1)!);
        }
      }
      final header = [for (final id in ids) if (keys[id] != null) '$id/${keys[id]}'].join(',');
      if (header.isNotEmpty) request.headers['X-Goog-Drive-Resource-Keys'] = header;
    }
    return _inner.send(request);
  }

  @override
  void close() => _inner.close();
}

class DownloadCancelled implements Exception {
  const DownloadCancelled();
  @override
  String toString() => 'Cancelled';
}

/// Drive allows "/" and other characters that file systems do not.
String safeName(String name) {
  var s = name.replaceAll(RegExp(r'[/\\:*?"<>|\x00-\x1f]'), '_').trim();
  if (s.isEmpty || s == '.' || s == '..') s = '_';
  return s;
}

String formatBytes(int? n) {
  if (n == null) return '';
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  var v = n.toDouble();
  var i = 0;
  while (v >= 1024 && i < units.length - 1) {
    v /= 1024;
    i++;
  }
  return i == 0 ? '$n B' : '${v.toStringAsFixed(1)} ${units[i]}';
}
