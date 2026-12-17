import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import 'settings.dart';

/// Picks a folder; returns null if the person cancels.
typedef FolderPicker = Future<String?> Function(String title, String? initial);

enum DownloadMode { ask, fixed }

/// Asks "Where should downloads go?" and saves the answer.
/// Returns true if something was saved.
Future<bool> showDownloadLocationDialog(
  BuildContext context, {
  required Settings settings,
  required FolderPicker pickFolder,
  bool firstTime = false,
}) async {
  final saved = await showDialog<bool>(
    context: context,
    barrierDismissible: !firstTime,
    builder: (context) => DownloadLocationDialog(
      settings: settings,
      pickFolder: pickFolder,
      firstTime: firstTime,
    ),
  );
  return saved ?? false;
}

class DownloadLocationDialog extends StatefulWidget {
  const DownloadLocationDialog({
    super.key,
    required this.settings,
    required this.pickFolder,
    this.firstTime = false,
  });

  final Settings settings;
  final FolderPicker pickFolder;

  /// The first time there is no Cancel: a choice has to be made.
  final bool firstTime;

  @override
  State<DownloadLocationDialog> createState() => _DownloadLocationDialogState();
}

class _DownloadLocationDialogState extends State<DownloadLocationDialog> {
  late DownloadMode _mode =
      widget.settings.askEachTime ? DownloadMode.ask : DownloadMode.fixed;
  final _folder = TextEditingController();
  String? _error;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    widget.settings.downloadFolder().then((f) {
      if (mounted && _folder.text.isEmpty) _folder.text = prettyPath(f);
    });
  }

  @override
  void dispose() {
    _folder.dispose();
    super.dispose();
  }

  Future<void> _browse() async {
    final picked = await widget.pickFolder(
        'Where should downloads be saved?', expandHome(_folder.text.trim()));
    if (picked != null && mounted) {
      setState(() {
        _folder.text = prettyPath(picked);
        _error = null;
      });
    }
  }

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      if (_mode == DownloadMode.ask) {
        await widget.settings.setAskEachTime();
      } else {
        final path = expandHome(_folder.text.trim());
        if (path.isEmpty || !p.isAbsolute(path)) {
          setState(() => _error = 'Choose a folder, or type its full location.');
          return;
        }
        try {
          await Directory(path).create(recursive: true);
        } on FileSystemException {
          setState(() => _error = 'Drive-Thru can\'t save files there. Choose another folder.');
          return;
        }
        await widget.settings.setDownloadFolder(path);
      }
      if (mounted) Navigator.pop(context, true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final fixed = _mode == DownloadMode.fixed;
    return AlertDialog(
      title: const Text('Where should downloads go?'),
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('You can change this later with "Change" at the bottom of the window.'),
            const SizedBox(height: 16),
            DropdownButtonFormField<DownloadMode>(
              initialValue: _mode,
              decoration: const InputDecoration(
                  labelText: 'When I download', border: OutlineInputBorder()),
              items: const [
                DropdownMenuItem(value: DownloadMode.ask, child: Text('Prompt me every time')),
                DropdownMenuItem(
                    value: DownloadMode.fixed, child: Text('Same location every time')),
              ],
              onChanged: (m) => setState(() {
                _mode = m!;
                _error = null;
              }),
            ),
            if (fixed) ...[
              const SizedBox(height: 16),
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(
                  child: TextField(
                    key: const ValueKey('folder'),
                    controller: _folder,
                    decoration: InputDecoration(
                      labelText: 'Save files in',
                      border: const OutlineInputBorder(),
                      errorText: _error,
                      errorMaxLines: 2,
                    ),
                    onSubmitted: (_) => _save(),
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  height: 56,
                  child: OutlinedButton.icon(
                    onPressed: _browse,
                    icon: const Icon(Icons.folder_open),
                    label: const Text('Browse…'),
                  ),
                ),
              ]),
            ] else ...[
              const SizedBox(height: 12),
              const Text('Each time you click Download, Drive-Thru will ask which folder to use.'),
            ],
          ],
        ),
      ),
      actions: [
        if (!widget.firstTime)
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
        FilledButton(onPressed: _saving ? null : _save, child: const Text('Save')),
      ],
    );
  }
}

/// "~/x" -> "/home/me/x".
String expandHome(String path) {
  final home = Platform.environment['HOME'];
  if (home != null && (path == '~' || path.startsWith('~/'))) {
    return home + path.substring(1);
  }
  return path;
}
