# Setup guide

This guide is for the person who builds Drive-Thru and hands it to others.
It takes about fifteen minutes the first time: five in Google Cloud, the
rest building the app.

1. [Make your Google project](#1-make-your-google-project)
2. [Put the client in `.env`](#2-put-the-client-in-env) (or [in 1Password](#keeping-the-client-in-1password))
3. [Build the app](#3-build-the-app)
4. [Share it with your family](#4-share-it-with-your-family)
5. [Troubleshooting](#troubleshooting)

## Why you need your own Google project

Google only lets an app read someone's Drive through an OAuth **client**,
which lives in a Google Cloud project. Drive-Thru doesn't come with one:
each person who builds it makes their own, so no stranger's project ever
sits between your family and their files. It is free, and you only do it
once.

## 1. Make your Google project

Sign in to Google Cloud with your own Google account. The pages below are
direct links; make sure your new project is the one selected at the top of
each page.

1. **Create a project.** Open
   [New project](https://console.cloud.google.com/projectcreate), name it
   anything (for example `Drive-Thru`), and click **Create**.
2. **Turn on the Drive API.** Open
   [Google Drive API](https://console.cloud.google.com/apis/library/drive.googleapis.com)
   and click **Enable**.
3. **Set up the sign-in screen.** Open
   [Branding](https://console.cloud.google.com/auth/branding) and click
   **Get started**:
   - App name: `Drive-Thru` (this is what your family sees on Google's
     sign-in page).
   - User support email: yours.
   - Audience: **External**.
   - Contact email: yours. Agree to the policy and click **Create**.
4. **Add the people who will use it.** Open
   [Audience](https://console.cloud.google.com/auth/audience). Under
   **Test users**, click **Add users** and enter every Google account that
   will use the app: yours and your family's. Leave the app in **Testing**.
5. **Create the client.** Open
   [Create client](https://console.cloud.google.com/auth/clients/create):
   - Application type: **Desktop app**.
   - Name: anything.
   - Click **Create**. A box shows the **Client ID** (ends in
     `.apps.googleusercontent.com`) and **Client secret** (starts with
     `GOCSPX-`). Keep this box open for the next step, or download the JSON.

Leave billing off. Drive-Thru uses only the free Drive API.

### Testing or production?

Stay in **Testing**. Drive-Thru reads your whole Drive, which Google counts
as a *restricted* permission, and that limits the choices:

| Mode | Who can sign in | What they see |
|---|---|---|
| **Testing** (recommended) | Only the test users you list, up to 100 | A "Google hasn't verified this app" page with a **Continue** button; Google asks them to sign in again every 7 days |
| **In production, unverified** | Nobody | **"This app is blocked"**, with no way to continue. Google blocks unverified apps that ask for restricted permissions like Drive access |
| **Verified by Google** | Anyone | No warning; needs Google's review and a yearly paid security assessment, because the app reads the whole Drive |

So **don't click Publish app** unless you're getting the app verified. If
you already did and people see "This app is blocked", click **Back to
testing** on the Audience page and make sure each person is a test user.

The app works the same either way; only Google's side changes. Its sign-in
screen already tells people what to do on the warning page, and when
Testing's 7-day limit runs out it sends them back to **Sign in with Google**
with a short note.

Verification needs a complete **Branding** page (an application home page
and a privacy policy, on a domain listed under **Authorized domains**; this
repo's `site/` folder has both, published with GitHub Pages) plus Google's
review and a paid yearly security assessment for the Drive permission. If
you ever get the app verified, build with `--dart-define=GDRIVE_VERIFIED=true`
to hide the unverified-app tip.

## 2. Put the client in `.env`

In the Drive-Thru folder, copy the example file:

```bash
cp .env.example .env
```

Then fill in the two values from step 5:

```dotenv
GDRIVE_CLIENT_ID=1234567890-abc123.apps.googleusercontent.com
GDRIVE_CLIENT_SECRET=GOCSPX-xxxxxxxxxxxxxxxxxxxx
```

`.env` is in `.gitignore`, so it never gets committed.

### Keeping the client in 1Password

If you use 1Password, you can keep the values there and put **secret
references** in `.env` instead. The build reads them with the 1Password CLI,
so the real values never sit in the project folder.

1. Install the [1Password CLI](https://developer.1password.com/docs/cli/get-started/)
   and turn on **Settings > Developer > Integrate with 1Password CLI** in
   the 1Password app, so `op` can sign in with the app.
2. In 1Password, create an item, for example an **API Credential** named
   `Drive-Thru Google client`, with two fields: `client_id` and
   `client_secret`.
3. For each field, open its menu and choose **Copy Secret Reference**, then
   paste it into `.env`:

   ```dotenv
   GDRIVE_CLIENT_ID=op://Private/Drive-Thru Google client/client_id
   GDRIVE_CLIENT_SECRET=op://Private/Drive-Thru Google client/client_secret
   ```

When you build, 1Password asks you to approve access (Touch ID, system
authentication or your password). You can mix the two styles: plain text
for one value and a reference for the other.

### Other ways to supply the values

Values already set in your shell win over `.env`. That means these work
too:

```bash
op run --env-file=.env -- scripts/build.sh
```

```bash
GDRIVE_CLIENT_ID=... GDRIVE_CLIENT_SECRET=... scripts/build.sh
```

## 3. Build the app

Build on the kind of computer the app is for: a Linux build on Linux, a Mac
build on a Mac.

```bash
scripts/build.sh
```

| System | Result |
|---|---|
| Linux | `build/linux/x64/release/bundle/` (the program is `drive_thru` inside it) |
| macOS | `build/macos/Build/Products/Release/Drive-Thru.app` |

`scripts/build.sh` uses `scripts/flutter.sh`, which reads `.env`, fetches
any 1Password values, and passes them to Flutter. The values exist on disk
only in a temporary file readable by you alone, deleted as soon as Flutter
finishes. You can use the same wrapper for any other Flutter command:

```bash
scripts/flutter.sh run -d linux
```

If `.env` is missing or empty, the app still builds, but without a client:
it then opens on a **setup screen** that walks through step 1 and lets you
paste the client into the app. That is handy for trying it yourself, not
for handing to family.

![The setup screen shown by a build without a client](images/setup-screen.png)

### Before your first build

- **Linux:** install Flutter's desktop packages (on Fedora:
  `sudo dnf install clang cmake ninja-build pkgconf-pkg-config gtk3-devel`,
  on Debian or Ubuntu:
  `sudo apt install clang cmake ninja-build pkg-config libgtk-3-dev`) and
  `zenity`.
- **macOS:** install Xcode and run `flutter doctor` until the macOS line is
  green.

## 4. Share it with your family

1. **Make sure each person is a test user** (step 1.4). Someone who isn't
   on the list gets an "Access blocked" page from Google.
2. **Give them the app:**
   - **Linux:** copy the whole `bundle` folder (the program needs the `lib`
     and `data` folders next to it), for example to
     `~/Applications/Drive-Thru/`. They start `drive_thru` from there. You
     can add a desktop shortcut that points at it.
   - **Mac:** copy `Drive-Thru.app` into their **Applications** folder. The
     app isn't signed with an Apple Developer ID, so the first time macOS
     may refuse to open it. Open **System Settings > Privacy & Security**,
     scroll down, and click **Open Anyway** next to Drive-Thru. If macOS
     says the app "is damaged", run this once in Terminal:

     ```bash
     xattr -dr com.apple.quarantine /Applications/Drive-Thru.app
     ```

3. **Send them [the family guide](family-guide.md).**

Each person signs in with their own Google account and only ever sees their
own Drive. Nothing is shared between them, or with you.

## Troubleshooting

| What you see | Why | What to do |
|---|---|---|
| Google: **"Access blocked: Drive-Thru has not completed the Google verification process"** | That account isn't a test user | Add it under [Audience](https://console.cloud.google.com/auth/audience) > Test users |
| Google: **"Google hasn't verified this app"** | Normal for a personal project | Click **Continue** (or **Advanced** > **Go to Drive-Thru**) |
| Google: **"This app is blocked"** (only **Back to safety**) | The project was published to production without verification; Google blocks the Drive permission then | Click **Back to testing** under [Audience](https://console.cloud.google.com/auth/audience), and add the person as a test user |
| App: **"This copy of the app is not set up correctly"** | Google doesn't recognise the client (`invalid_client`): wrong values, or the client was deleted | Check `.env`, then rebuild |
| App: **"Sign-in was not finished"** | They clicked Cancel, or closed the tab before Allow | Click **Sign in with Google** again |
| The app asks everyone to sign in again every week | Testing mode expires sign-ins after 7 days | Expected in Testing; see [Testing or production?](#testing-or-production) |
| A Google Doc fails with **"Too large for Google to export (10 MB limit)"** | Google only converts documents up to 10 MB | Download that one from the Drive website with **File > Download** |
| Build: **"1Password could not read GDRIVE_CLIENT_ID"** | Wrong `op://` path, or `op` isn't signed in | Run `op read "op://..."` by hand to check the path |
| Build: **"Missing in .env: GDRIVE_CLIENT_SECRET"** | Only one of the two values is filled in | Fill in both |
| Linux: **Change** (folder picker) does nothing | `zenity` isn't installed | Install `zenity` |
| A G Suite / Workspace account can't sign in | Its admin blocks unverified apps | Ask the admin to allow the client ID, or use a personal account |

### Starting over on a computer

Signing out (the account menu, top right) removes the saved sign-in. To
reset the app completely, delete its folder:

- Linux: `~/.local/share/com.codeneedscoffee.drive_thru/`
- macOS: `~/Library/Application Support/com.codeneedscoffee.driveThru/`

### If the client secret leaks

The secret is inside every copy of the app you build, so treat it as
semi-public: on its own it can't open anyone's Drive. If you still want to
replace it, open your client under
[Clients](https://console.cloud.google.com/auth/clients), add a new secret,
disable the old one, update `.env`, rebuild, and give your family the new
build.

### Updating screenshots

The images in `docs/images` are rendered from the real app screens with a
fake Drive:

```bash
scripts/screenshots.sh
```
