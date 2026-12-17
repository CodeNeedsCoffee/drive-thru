/// A file or folder named by a pasted Google Drive / Docs link.
class DriveLink {
  const DriveLink(this.id, {this.resourceKey});

  final String id;

  /// Older "anyone with the link" files need this key from the link too.
  final String? resourceKey;

  @override
  bool operator ==(Object other) =>
      other is DriveLink && other.id == id && other.resourceKey == resourceKey;

  @override
  int get hashCode => Object.hash(id, resourceKey);

  @override
  String toString() => 'DriveLink($id, $resourceKey)';
}

final _idPattern = RegExp(r'^[\w-]{10,}$');

/// Reads a Google Drive, Docs, Sheets, Slides or Drawings link. Returns null
/// if [text] isn't one. Understood shapes include:
///   drive.google.com/file/d/ID/view, drive.google.com/drive/folders/ID,
///   drive.google.com/open?id=ID, drive.google.com/uc?id=ID,
///   docs.google.com/document/d/ID/edit (and spreadsheets, presentation,
///   drawings), drive.usercontent.google.com/download?id=ID,
///   with or without https://, /u/0/ and a ?resourcekey=KEY.
DriveLink? parseDriveLink(String text) {
  var t = text.trim();
  if (t.isEmpty || t.contains(RegExp(r'\s'))) return null;
  if (!t.contains('://')) t = 'https://$t';
  final Uri uri;
  try {
    uri = Uri.parse(t);
  } on FormatException {
    return null;
  }
  const hosts = {'drive.google.com', 'docs.google.com', 'drive.usercontent.google.com'};
  if (!hosts.contains(uri.host.toLowerCase())) return null;

  final key = uri.queryParameters['resourcekey'];
  final segs = uri.pathSegments;
  String? id;
  for (var i = 0; i < segs.length - 1; i++) {
    if (segs[i] == 'd' || segs[i] == 'folders') {
      id = segs[i + 1];
      break;
    }
  }
  id ??= uri.queryParameters['id'];
  if (id == null || !_idPattern.hasMatch(id)) return null;
  return DriveLink(id, resourceKey: (key == null || key.isEmpty) ? null : key);
}
