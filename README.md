<p align="center"><img src="assets/logo.svg" alt="Drive-Thru logo" width="128"></p>

# Drive-Thru

**Grab your Google Drive files to go.** Drive-Thru is a simple desktop app for
Linux and macOS that downloads files and whole folders from your Google Drive
to your computer. It is made for non-technical people: sign in once, then
click **Download**.

![The Drive-Thru window after downloading a folder](docs/images/done.png)

## What it does

- **One-button sign-in** with Google, in your normal web browser. The app only
  asks for read-only access, so it can't change or delete anything in Drive.
- **Browse My Drive and Shared with me.** Every file and folder has a
  **Download** button, and **Download everything here** saves the whole
  folder you are looking at.
- **Folders come down whole**, subfolders included, in the same structure.
  Shortcuts download what they point to.
- **Google Docs, Sheets, Slides and Drawings** are saved as Word (.docx),
  Excel (.xlsx), PowerPoint (.pptx) and .png files. Forms, Sites and similar
  can't be downloaded, and the app says so.
- **Safe saving:** after the first sign-in it asks whether to save to the
  same folder every time (starting at `~/Downloads/Google Drive`) or to ask
  on every download. Nothing is ever overwritten, and **Open folder** shows
  the files when it is done.
- **Shared links:** paste a Google Drive link someone sent you; a folder
  opens in the app, a file downloads.
- **Several accounts:** stay signed in to more than one Google account and
  switch between them from the account menu.
- **Several at once:** three files download at the same time, and new
  downloads can start while others are still going.
- **Sign-in link:** if the browser doesn't open, the sign-in link can be
  copied from the app.

## Getting started

Drive-Thru has no shared Google account behind it. Whoever builds it brings
their own free Google Cloud project, then hands the finished app to their
family or friends.

1. **Make a Google project and client** (about five minutes). Follow
   [the setup guide](docs/setup.md#1-make-your-google-project).
2. **Put the client in `.env`**, as plain values or as 1Password
   references:

   ```bash
   cp .env.example .env
   ```

3. **Build the app:**

   ```bash
   scripts/build.sh
   ```

4. **Give it to your family** and add their Google accounts as test users.
   [The family guide](docs/family-guide.md) is written for them.

## Documentation

| Guide | For | What's in it |
|---|---|---|
| [Setup guide](docs/setup.md) | You, the person building it | Google Cloud project, `.env` and 1Password, building on Linux and macOS, sharing the app, troubleshooting |
| [Family guide](docs/family-guide.md) | The people using it | Signing in, downloading, where files go, what the messages mean |
| [How it works](docs/how-it-works.md) | The curious, and contributors | Sign-in flow, what is stored where, how downloads work, privacy, the code |

## Requirements

- [Flutter](https://docs.flutter.dev/get-started/install) 3.44 or newer (Dart 3.12), with
  desktop support for the system you build on.
- **Linux:** GTK 3, clang, cmake, ninja, pkg-config (the usual Flutter
  desktop packages), and `zenity` for the folder picker.
- **macOS:** Xcode. Build on a Mac to get a Mac app.
- **Optional:** the [1Password CLI](https://developer.1password.com/docs/cli/get-started/)
  (`op`) if you keep the client in 1Password.

## License

[MIT](LICENSE). Drive-Thru isn't made by or affiliated with Google; Google
Drive is a trademark of Google LLC.
