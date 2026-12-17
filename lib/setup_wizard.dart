import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:googleapis_auth/auth_io.dart';
import 'package:url_launcher/url_launcher.dart';

import 'auth.dart';

class _Step {
  const _Step(this.title, this.body, this.button, this.url);
  final String title;
  final String body;
  final String button;
  final String url;
}

const _steps = [
  _Step(
    'Create a Google Cloud project',
    'Sign in with the Google account whose Drive you want to download. '
        'Give the project any name (for example "Drive-Thru") and click Create.',
    'Open "New project"',
    'https://console.cloud.google.com/projectcreate',
  ),
  _Step(
    'Turn on the Google Drive API',
    'Make sure your new project is selected at the top of the page, then click Enable.',
    'Open "Google Drive API"',
    'https://console.cloud.google.com/apis/library/drive.googleapis.com',
  ),
  _Step(
    'Set up the sign-in screen',
    'Click Get started. App name: anything. Support email: yours. '
        'Audience: External. Contact email: yours. Agree and click Create.',
    'Open "Branding"',
    'https://console.cloud.google.com/auth/branding',
  ),
  _Step(
    'Add yourself as a test user',
    'Under Test users, click Add users, enter your own Gmail address, and save. '
        'Leave the app in Testing; that is fine for personal use.',
    'Open "Audience"',
    'https://console.cloud.google.com/auth/audience',
  ),
  _Step(
    'Create the app\'s client',
    'Application type: Desktop app. Name: anything. Click Create. '
        'A box shows a Client ID and a Client secret: copy them into the fields below.',
    'Open "Create client"',
    'https://console.cloud.google.com/auth/clients/create',
  ),
];

/// One screen that walks through creating the OAuth client, with buttons
/// that open each Google Cloud page and fields to paste the result into.
class SetupWizard extends StatefulWidget {
  const SetupWizard({super.key, required this.store, required this.onDone});

  final AuthStore store;
  final ValueChanged<ClientId> onDone;

  @override
  State<SetupWizard> createState() => _SetupWizardState();
}

class _SetupWizardState extends State<SetupWizard> {
  final _id = TextEditingController();
  final _secret = TextEditingController();
  int _step = 0;
  String? _error;

  @override
  void dispose() {
    _id.dispose();
    _secret.dispose();
    super.dispose();
  }

  Future<void> _open(String url) async {
    await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
  }

  Future<void> _paste(TextEditingController c) async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim();
    if (text == null || text.isEmpty) return;
    // Pasting the whole downloaded JSON into either box fills both.
    if (text.startsWith('{')) {
      try {
        final id = AuthStore.parseClientFile(text);
        setState(() {
          _id.text = id.identifier;
          _secret.text = id.secret ?? '';
        });
        return;
      } on FormatException {
        // fall through and paste as plain text
      }
    }
    setState(() => c.text = text);
  }

  Future<void> _importJson() async {
    final picked = await FilePicker.pickFiles(
      dialogTitle: 'Choose the downloaded client JSON',
      type: FileType.custom,
      allowedExtensions: ['json'],
    );
    final path = picked.isEmpty ? null : picked.single.path;
    if (path == null) return;
    try {
      widget.onDone(await widget.store.importClientFile(path));
    } on FormatException catch (e) {
      setState(() => _error = e.message);
    }
  }

  Future<void> _save() async {
    try {
      widget.onDone(await widget.store.saveClient(_id.text, _secret.text));
    } on FormatException catch (e) {
      setState(() => _error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: ListView(
            padding: const EdgeInsets.all(32),
            shrinkWrap: true,
            children: [
              Text('Set up Drive-Thru', style: theme.textTheme.headlineMedium),
              const SizedBox(height: 8),
              const Text(
                'Google only lets an app read your Drive through a "client" you create in '
                'your own Google Cloud account. It is free and takes about five minutes. '
                'You only do this once.',
              ),
              const SizedBox(height: 16),
              Stepper(
                physics: const NeverScrollableScrollPhysics(),
                currentStep: _step,
                onStepTapped: (i) => setState(() => _step = i),
                controlsBuilder: (context, details) => const SizedBox.shrink(),
                steps: [
                  for (var i = 0; i < _steps.length; i++)
                    Step(
                      title: Text(_steps[i].title),
                      isActive: _step >= i,
                      state: _step > i ? StepState.complete : StepState.indexed,
                      content: Align(
                        alignment: Alignment.centerLeft,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(_steps[i].body),
                            const SizedBox(height: 12),
                            Wrap(spacing: 8, runSpacing: 8, children: [
                              FilledButton.tonalIcon(
                                onPressed: () => _open(_steps[i].url),
                                icon: const Icon(Icons.open_in_new),
                                label: Text(_steps[i].button),
                              ),
                              if (i < _steps.length - 1)
                                TextButton(
                                  onPressed: () => setState(() => _step = i + 1),
                                  child: const Text('Done, next step'),
                                ),
                            ]),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Text('Paste your client here', style: theme.textTheme.titleMedium),
              const SizedBox(height: 12),
              TextField(
                controller: _id,
                decoration: InputDecoration(
                  labelText: 'Client ID',
                  hintText: '1234-abc.apps.googleusercontent.com',
                  border: const OutlineInputBorder(),
                  suffixIcon: IconButton(
                      tooltip: 'Paste', onPressed: () => _paste(_id), icon: const Icon(Icons.paste)),
                ),
                onChanged: (_) => setState(() => _error = null),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _secret,
                obscureText: true,
                decoration: InputDecoration(
                  labelText: 'Client secret',
                  border: const OutlineInputBorder(),
                  suffixIcon: IconButton(
                      tooltip: 'Paste',
                      onPressed: () => _paste(_secret),
                      icon: const Icon(Icons.paste)),
                ),
                onChanged: (_) => setState(() => _error = null),
                onSubmitted: (_) => _save(),
              ),
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
              ],
              const SizedBox(height: 16),
              Wrap(spacing: 12, runSpacing: 8, children: [
                FilledButton.icon(
                  onPressed: _id.text.trim().isEmpty || _secret.text.trim().isEmpty ? null : _save,
                  icon: const Icon(Icons.check),
                  label: const Text('Save and continue'),
                ),
                TextButton(
                    onPressed: _importJson, child: const Text('Or choose the downloaded JSON…')),
              ]),
            ],
          ),
        ),
      ),
    );
  }
}
