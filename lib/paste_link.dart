import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:googleapis/drive/v3.dart' as drive;

import 'drive_link.dart';
import 'drive_service.dart';

/// Asks for a Google Drive link and looks it up. Returns the folder to open,
/// or the file to download, or null if the person cancels.
Future<drive.File?> showPasteLinkDialog(BuildContext context, DriveService service) =>
    showDialog<drive.File>(
      context: context,
      builder: (context) => PasteLinkDialog(service: service),
    );

class PasteLinkDialog extends StatefulWidget {
  const PasteLinkDialog({super.key, required this.service});

  final DriveService service;

  @override
  State<PasteLinkDialog> createState() => _PasteLinkDialogState();
}

class _PasteLinkDialogState extends State<PasteLinkDialog> {
  final _link = TextEditingController();
  String? _error;
  bool _looking = false;
  drive.File? _file; // a file found: shown with a Download button

  @override
  void initState() {
    super.initState();
    // A Drive link already copied? Put it in the box.
    Clipboard.getData(Clipboard.kTextPlain).then((data) {
      final text = data?.text?.trim() ?? '';
      if (mounted && _link.text.isEmpty && parseDriveLink(text) != null) {
        setState(() => _link.text = text);
      }
    }, onError: (_) {});
  }

  @override
  void dispose() {
    _link.dispose();
    super.dispose();
  }

  Future<void> _open() async {
    final link = parseDriveLink(_link.text);
    if (link == null) {
      setState(() => _error = 'That doesn\'t look like a Google Drive link. It usually starts '
          'with https://drive.google.com/ or https://docs.google.com/');
      return;
    }
    setState(() {
      _looking = true;
      _error = null;
    });
    try {
      final f = await widget.service.openLink(link);
      if (!mounted) return;
      if (isFolder(f)) {
        Navigator.pop(context, f); // the folder opens in the main window
      } else {
        setState(() => _file = f);
      }
    } on LinkNotFound {
      setState(() => _error = 'Drive-Thru can\'t open that link with this account. Check that '
          'it\'s shared with "Anyone with the link", or with this account.');
    } catch (e) {
      setState(() => _error = '$e'.contains('SocketException')
          ? 'Could not reach Google. Check your internet connection.'
          : 'Something went wrong opening that link.\n($e)');
    } finally {
      if (mounted) setState(() => _looking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final file = _file;
    if (file != null) {
      final canDownload = !isUnsupportedNative(file);
      return AlertDialog(
        title: const Text('Shared file'),
        content: SizedBox(
          width: 480,
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.insert_drive_file, size: 36),
            title: Text(file.name ?? ''),
            subtitle: Text(fileDetail(file)),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          if (canDownload)
            FilledButton.icon(
              onPressed: () => Navigator.pop(context, file),
              icon: const Icon(Icons.download),
              label: const Text('Download'),
            ),
        ],
      );
    }
    return AlertDialog(
      title: const Text('Open a shared link'),
      content: SizedBox(
        width: 480,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('Paste a Google Drive link someone shared with you. Folders open here so '
              'you can download from them; files can be downloaded right away.'),
          const SizedBox(height: 16),
          TextField(
            key: const ValueKey('link'),
            controller: _link,
            autofocus: true,
            decoration: InputDecoration(
              labelText: 'Link',
              hintText: 'https://drive.google.com/…',
              border: const OutlineInputBorder(),
              errorText: _error,
              errorMaxLines: 3,
              suffixIcon: IconButton(
                tooltip: 'Paste',
                icon: const Icon(Icons.content_paste),
                onPressed: () async {
                  final data = await Clipboard.getData(Clipboard.kTextPlain);
                  if (data?.text != null) setState(() => _link.text = data!.text!.trim());
                },
              ),
            ),
            onSubmitted: (_) => _open(),
          ),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          onPressed: _looking ? null : _open,
          child: _looking
              ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
              : const Text('Open'),
        ),
      ],
    );
  }
}
