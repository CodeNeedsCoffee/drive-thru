import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Small saved preferences: where downloads go.
class Settings {
  Settings._(this._file, this._data);

  /// For tests: settings kept in a given file.
  Settings.at(this._file) : _data = {};

  final File _file;
  final Map<String, dynamic> _data;

  static Future<Settings> open() async {
    final dir = await getApplicationSupportDirectory();
    await dir.create(recursive: true);
    final file = File(p.join(dir.path, 'settings.json'));
    var data = <String, dynamic>{};
    try {
      if (await file.exists()) {
        data = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      }
    } catch (_) {}
    return Settings._(file, data);
  }

  /// Where downloads go: the chosen folder, else ~/Downloads/Google Drive.
  Future<String> downloadFolder() async {
    final saved = _data['downloadFolder'];
    if (saved is String && saved.isNotEmpty) return saved;
    Directory? downloads;
    try {
      downloads = await getDownloadsDirectory();
    } catch (_) {} // no answer from the system: fall back to ~/Downloads
    downloads ??= Directory(p.join(Platform.environment['HOME'] ?? '.', 'Downloads'));
    return p.join(downloads.path, 'Google Drive');
  }

  /// True once the person has answered "Where should downloads go?".
  bool get hasDownloadChoice => _data['downloadMode'] is String;

  /// True when every download asks for a folder.
  bool get askEachTime => _data['downloadMode'] == 'ask';

  /// Save to [path] every time.
  Future<void> setDownloadFolder(String path) async {
    _data['downloadMode'] = 'fixed';
    _data['downloadFolder'] = path;
    await _write();
  }

  /// Ask for a folder on every download.
  Future<void> setAskEachTime() async {
    _data['downloadMode'] = 'ask';
    await _write();
  }

  /// The folder picked the last time we asked, to start the next ask there.
  String? get lastAskedFolder => _data['lastAskedFolder'] as String?;

  Future<void> setLastAskedFolder(String path) async {
    _data['lastAskedFolder'] = path;
    await _write();
  }

  Future<void> _write() => _file.writeAsString(jsonEncode(_data), flush: true);
}

/// "/home/me/Downloads/x" -> "~/Downloads/x" for display.
String prettyPath(String path) {
  final home = Platform.environment['HOME'];
  if (home != null && path.startsWith(home)) return '~${path.substring(home.length)}';
  return path;
}
