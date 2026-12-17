import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Small saved preferences (just the download folder for now).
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
    final downloads = await getDownloadsDirectory() ??
        Directory(p.join(Platform.environment['HOME'] ?? '.', 'Downloads'));
    return p.join(downloads.path, 'Google Drive');
  }

  Future<void> setDownloadFolder(String path) async {
    _data['downloadFolder'] = path;
    await _file.writeAsString(jsonEncode(_data), flush: true);
  }
}

/// "/home/me/Downloads/x" -> "~/Downloads/x" for display.
String prettyPath(String path) {
  final home = Platform.environment['HOME'];
  if (home != null && path.startsWith(home)) return '~${path.substring(home.length)}';
  return path;
}
