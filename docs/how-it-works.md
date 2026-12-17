# How Drive-Thru works

Drive-Thru is a [Flutter](https://flutter.dev) desktop app. It talks to
exactly one service, Google, using Google's own sign-in and the
[Drive API](https://developers.google.com/workspace/drive/api). There is no
Drive-Thru server, no account, and no analytics.

```mermaid
flowchart LR
    subgraph computer["Your computer"]
        app["Drive-Thru app"]
        browser["Web browser"]
        support["App folder<br/>(sign-in, settings)"]
        downloads["~/Downloads/Google Drive"]
    end
    google["Google<br/>(sign-in + Drive API)"]

    app -- "opens sign-in page" --> browser
    browser -- "sign in, Allow" --> google
    browser -- "hands back the code<br/>(on this computer only)" --> app
    app -- "lists and downloads files" --> google
    app --> support
    app --> downloads
```

## The Google client

Every app that reads Google Drive needs an OAuth **client** from a Google
Cloud project: it is how Google knows which app is asking. Drive-Thru
doesn't ship one. Whoever builds it makes their own and puts it in `.env`
(see the [setup guide](setup.md)).

At build time `scripts/flutter.sh` turns `.env` into Flutter
`--dart-define` values, fetching any `op://` references from 1Password
first. The client ID and secret are compiled into the app as constants
(`AuthStore.builtInClient` in `lib/auth.dart`).

That secret isn't really secret, and doesn't need to be. Anyone with a copy
of the app can pull it out, which is why Google treats Desktop-app secrets
as public. A client alone can't open anyone's Drive: every person still has
to sign in and click Allow themselves, and while the project is in Testing,
only the accounts on its test-user list can sign in at all.

A build without a client opens on the setup screen (`lib/setup_wizard.dart`)
instead. It links to each Google Cloud page and saves a pasted client to
`oauth_client.json` in the app folder.

## Signing in

Drive-Thru uses Google's standard flow for desktop apps: the OAuth
*authorization code* flow with a **loopback redirect**. Google doesn't
allow sign-in inside an app's own window, so it happens in the normal web
browser, where people can see it is really Google and use saved passwords.

```mermaid
sequenceDiagram
    actor You
    participant App as Drive-Thru
    participant Browser
    participant Google

    You->>App: Click "Sign in with Google"
    App->>App: Start a tiny web listener on 127.0.0.1 (random port)
    App->>Browser: Open Google's sign-in page
    You->>Browser: Choose account, click Allow
    Browser->>Google: Sign in and consent
    Google-->>Browser: Redirect to 127.0.0.1:port with a one-time code
    Browser->>App: Deliver the code (never leaves this computer)
    App->>Google: Swap code + client for tokens
    Google-->>App: Access token (1 hour) + refresh token
    App->>Browser: Show "Signed in, you can close this tab"
    App->>App: Save tokens to accounts.json
```

While it waits, **Open the browser again** reopens the same link (the
listener is still waiting for it), and the **▾** menu next to it copies the
link. The link only works in a browser on the same computer, because
Google sends the browser back to `127.0.0.1`.

- The app asks for a single permission (scope): `drive.readonly`, "see and
  download all your Google Drive files". It can't create, change, move,
  share or delete anything.
- The access token expires after an hour. The app quietly swaps the
  refresh token for a new one whenever it needs to, and saves it again.
- **Several accounts** can be signed in. Each one's tokens are saved in
  `accounts.json` with the account's email, plus which one is showing. The
  sign-in link asks Google for its account chooser
  (`prompt=select_account consent`), so **Add another account** can pick a
  different account, and the consent page makes Google hand out a refresh
  token every time. Signing in to an account that's already there just
  refreshes it.
- On the next launch, the app opens the account that was showing and goes
  straight to the Drive screen. If Google no longer accepts it (signed out,
  revoked, or the 7-day limit for Testing projects), that account is removed
  and the next one opens; with none left, the sign-in button shows again.
- Downloads from all accounts share one list, and each download remembers
  its account, so switching accounts doesn't stop anything.
- **Sign out** removes that one account from `accounts.json` and stops its
  downloads. Versions before multiple accounts kept a single sign-in in
  `credentials.json`; it's moved into `accounts.json` automatically. To
  also remove the app's access
  on Google's side, visit
  [Third-party connections](https://myaccount.google.com/connections) in the
  Google account.

The sign-in code uses
[`googleapis_auth`](https://pub.dev/packages/googleapis_auth)'s
`clientViaUserConsent` (`AuthStore.signIn`).

## What is stored where

| What | Where | Notes |
|---|---|---|
| Sign-in tokens | `accounts.json` in the app folder | One entry per signed-in account. Readable only by your user (file mode `600`). **Sign out** removes that account. |
| Pasted client (setup-screen builds only) | `oauth_client.json` in the app folder | Not used when a client is built in. |
| Download folder choice | `settings.json` in the app folder | "Same location" or "Prompt me", the folder, and the last folder picked. |
| Downloaded files | `~/Downloads/Google Drive` (or your choice) | Ordinary files; the app never deletes them. |

The app folder is:

- Linux: `~/.local/share/com.codeneedscoffee.drive_thru/`
- macOS: `~/Library/Application Support/com.codeneedscoffee.driveThru/`

## Browsing

`DriveService.list` (`lib/drive_service.dart`) asks the Drive API for the
contents of one place at a time:

- **My Drive**: children of the `root` folder.
- **A folder**: `'<folder id>' in parents`.
- **Shared with me**: `sharedWithMe = true`.

Trashed files are left out, folders come first, names sort naturally
(`2` before `10`), and long folders are fetched 1,000 items per page until
the list is complete.

## Downloading

```mermaid
flowchart TD
    start["Download / Download everything here"] --> expand["Walk folders:<br/>list every file inside,<br/>keep each one's sub-path"]
    expand --> queue["Queue, 3 files at a time"]
    queue --> kind{"Kind of file?"}
    kind -- "Ordinary file<br/>(PDF, photo, ...)" --> media["Download the bytes"]
    kind -- "Google Doc / Sheet /<br/>Slides / Drawing" --> export["Ask Google to export<br/>as .docx / .xlsx / .pptx / .png"]
    kind -- "Form, Site, ..." --> skip["Skipped, with a note"]
    media --> part["Write to name.part"]
    export --> part
    part --> done["Rename to the final name<br/>(name (1) if taken)"]
```

- **Folders** are expanded first (`DriveService.expand`), so the progress
  bar knows the total. Each file keeps its path, so `Holiday photos/beach.jpg`
  lands in a `Holiday photos` folder.
- **Google-made files** have no file of their own in Drive, so they are
  exported: Docs to Word, Sheets to Excel, Slides to PowerPoint, Drawings to
  PNG, Apps Script to JSON. Google only exports documents up to 10 MB.
- **Names** are cleaned of characters that files can't contain (`/ \ : * ?
  " < > |`), and an existing file is never overwritten: the new one gets
  ` (1)`, ` (2)`, ... added.
- **Shortcuts** are listed as the file or folder they point to, under the
  shortcut's name, so they open and download like the real thing. While
  walking folders, a folder already visited is skipped, so a shortcut that
  points back to a parent folder can't loop forever.
- **Partial files** are written as `name.part` and renamed only when
  complete. If a download fails or is stopped, the `.part` file is deleted.
- **The queue** (`DownloadManager`, `lib/downloads.dart`) downloads up to
  three files at once (`parallel`), a balance between speed and Google's
  rate limits. New downloads join the same queue while others run, each
  with its own folder. Files downloading at the same moment never get the
  same name: a name is reserved as soon as it's picked. **Stop** cancels
  everything, running files included; **Try again** re-queues only the
  files that failed.
- **Pasted links** (`lib/drive_link.dart`, `lib/paste_link.dart`) are read
  for the file ID: `/file/d/ID`, `/drive/folders/ID`, `?id=ID`, and the
  Docs, Sheets, Slides and Drawings `/d/ID` links, on drive.google.com,
  docs.google.com and drive.usercontent.google.com only. The app looks the ID
  up with the signed-in account (`files.get`), so it opens anything that
  account can see, including "Anyone with the link" files. Files shared by
  link before 2021 need the link's `resourcekey`; the app sends it (and the
  keys of files listed inside such a folder) in the
  `X-Goog-Drive-Resource-Keys` header, only on requests about that file.
- **Where files go** is chosen once, after the first sign-in
  (`lib/download_location.dart`). **Same location every time** saves to one
  folder. **Prompt me every time** opens the folder chooser on every
  download, starting in the folder picked last time; cancelling it
  downloads nothing.

## Privacy, in short

- The app connects only to Google: `accounts.google.com`,
  `oauth2.googleapis.com` and `www.googleapis.com`.
- Your files go straight from Google to your computer.
- Each person's sign-in stays on their own computer. The person who built
  the app can't see anyone's files or tokens.
- Read-only access: the app can't change your Drive.

## The code

```
lib/
  main.dart            App, sign-in screen, Drive screen, download bar
  auth.dart            Built-in/saved client, browser sign-in, saved tokens
  drive_service.dart   Listing, folder expansion, download and export
  downloads.dart       Download queue: progress, stop, retry
  settings.dart        Where downloads go (same folder, or ask each time)
  download_location.dart  "Where should downloads go?" dialog
  drive_link.dart      Reads pasted Drive/Docs links
  paste_link.dart      "Open a shared link" dialog
  setup_wizard.dart    Setup screen for builds without a client
scripts/
  flutter.sh           Runs flutter with the client from .env (plain or 1Password)
  build.sh             Release build for this computer
  screenshots.sh       Re-renders docs/images from the real screens
test/                  Unit and widget tests, including a fake Drive
tool/                  Screenshot generator used by scripts/screenshots.sh
```

Main packages: [`googleapis`](https://pub.dev/packages/googleapis) (Drive
API), [`googleapis_auth`](https://pub.dev/packages/googleapis_auth)
(sign-in), [`file_picker`](https://pub.dev/packages/file_picker) (folder
picker), [`url_launcher`](https://pub.dev/packages/url_launcher) (opening
the browser and folders), and
[`path_provider`](https://pub.dev/packages/path_provider) (app and
Downloads folders).

### Tests

```bash
flutter test
```

The widget tests run the real screens against a fake Drive (an HTTP mock),
so they need no Google account: they check the setup screen, browsing,
exporting a Google Doc, downloading a folder, skipping a Google Form, the
download-location choice, asking for a folder on each download, copying the
sign-in link, running three downloads at once, and never giving two
parallel downloads the same name.
