# Contributing to DownAudible

##Quick Start

### Build and run

#### macOS

To build from source, you’ll need an Apple silicon Mac with Xcode 27.2, uv, and Rosetta. The build produces a universal app for macOS 15 Sequoia or later. The first build downloads the Audible helper’s dependencies and compiles FFmpeg and LAME for both architectures. Later builds reuse the tools. [Xcode](https://developer.apple.com/xcode/) · [Install uv](https://docs.astral.sh/uv/getting-started/installation/) · [Install Rosetta](https://support.apple.com/en-gb/102527)

Xcode resolves the pinned Sparkle update framework through Swift Package Manager.

Open `DownAudible.xcodeproj`, choose the **DownAudible** scheme, and choose product>run or press Command-R. To build from Terminal, run

```sh
xcodebuild -scheme DownAudible \
  -configuration Debug \
  -derivedDataPath DerivedData build
open DerivedData/Build/Products/Debug/DownAudible.app
```

Automatic signing is enabled. The checked-in settings sign builds to run locally. To use your Apple development team, sign in under **Xcode > Settings > Accounts**, then create `Signing.local.xcconfig` beside `App.xcconfig` with your Team ID.

```xcconfig
DEVELOPMENT_TEAM = YOUR_TEAM_ID
CODE_SIGN_IDENTITY = Apple Development
```

Git ignores this file. Set the team here so Xcode leaves the shared project file free of team-specific settings. Xcode uses the signing identities in your Keychain or Apple’s signing service.

#### Checks

Run the archive checks and the Audible helper’s mocked network tests without signing in.

```sh
Scripts/check-archive.sh
PYTHONPATH=Scripts/Audible \
  UV_PROJECT_ENVIRONMENT=.build/audible-tests \
  uv run --project Scripts/Audible \
  --locked --python 3.13 \
  python -m unittest discover \
  -s Scripts/Audible/tests
```

#### Windows

Windows build instructions are in [Windows/BUILD.md](Windows/BUILD.md). It is possible to build windows assets on MacOS and an Apple SIlicon Mac, or on a Windows host. See that file for further instructions. The Windows packages are currently unsigned. Windows SmartScreen may show a warning, and some security policies may block them.

#### Linux

Follow the [Linux build guide](Linux/BUILD.md) to install wxGTK, set up the Audible helper, build the media tools and run the [offline checks](Linux/BUILD.md#offline-verification).

## Set up a local checkout

Fork DownAudible on GitHub and clone your fork. Replace `YOUR-USERNAME` with your GitHub username. [DownAudible on GitHub](https://github.com/ashleycox/DownAudible)

```sh
git clone https://github.com/YOUR-USERNAME/DownAudible.git
cd DownAudible
git switch -c fix/describe-your-change
```

- [macOS build and run](README.md#build-and-run) and [shared checks](README.md#checks)
- [Windows build guide](Windows/BUILD.md) and [Windows checks](Windows/BUILD.md#verify-changes)
- [Linux Setup Guide](Linux/BUILD.md) and [offline checks](Linux/BUILD.md#offline-verification)

## Develop on Linux

Windows and Linux share the Python desktop app in `Windows/downaudible_windows` and the tests in `Windows/tests`. The Linux launcher uses the system Python and wxGTK for the interface. It runs the Audible helper in a separate Python 3.13 environment with the dependencies locked in `Scripts/Audible/uv.lock`.

After installing the [Linux dependencies](Linux/BUILD.md#install-the-dependencies), run `Linux/downaudible --setup` from the repository root as your desktop user. Run `Linux/downaudible --demo` to try the app with sample books. Use a disposable Secret Service keyring for sign-in tests.

To run the same checks as the [Linux CI job](.github/workflows/offline.yml), install `ffmpeg`, `dbus-x11`, `xvfb` and `xauth` as well. After setup, run the following in a disposable test session.

```sh
dbus-run-session -- xvfb-run -a -s "-screen 0 1440x1000x24" Linux/check.sh
```

This runs the desktop tests and an offline download and conversion with synthetic audio. Check desktop integration separately in a graphical session, including startup at login, notifications and reopening the window. If the desktop has no compatible tray, the window should remain accessible.

## Keep the apps in step

Carry user-facing features and fixes through macOS, Windows and Linux in the same change. Check the equivalent workflow on each platform and use native controls that provide the same outcome. Describe any platform differences in the pull request.

Run the checks relevant to the change. Use sample media and accounts to exercise the affected workflows in the running apps. For interface changes, check visual layout at small and large window sizes, keyboard navigation, focus order, and control names and states. Accessibility checks should be carried out using VoiceOver or TUrnover on macOS, Narrator or NVDA on Windows and Orca, Gorca or Linda on Linux.

Update the affected help chapters and screenshots when a control, label, layout, default, or workflow changes. Use the labels shown in the app, capture screenshots with sample data, and give each screenshot descriptive alt text. Check the images and instructions in **Help > DownAudible Help** on each platform.

The [macOS manual](DownAudible/Help/Manual/README.md) has its own chapters. The [Windows manual](Windows/Manual/README.md) also supplies the shared text for Linux. To replace a section on Linux, use the same chapter filename and `##` heading in [Linux/Manual](Linux/Manual) and include the whole replacement section. The Linux manual uses only screenshots from `Linux/Manual/images`. Run `Linux/downaudible --capture-help <temporary-output-directory>` in a test desktop session and review each capture before adding it.

## Localisation

Both clients use the UTF-8 JSON files in [locales](Windows/downaudible_windows/locales). Use the English text as the key in `tr("Download {0} books", count)` in Swift and Python. Translate complete messages, including plural forms, tooltips, accessibility labels, notifications and errors. Keep numbered placeholders, filename tokens, Markdown, newlines and menu shortcuts intact. Translators can reorder arguments. Keep identifiers, stored values, account data, paths and book metadata separate from their display labels.

Update French, Spanish, German and Italian together. The two English files contain only regional spelling and wording differences. Add labels looked up by value to `DYNAMIC` in [the localisation check](Scripts/check-localizations.py). Run `python3 Scripts/check-localizations.py` and the desktop tests. Review each changed view in context, including longer translations, keyboard shortcuts and screen reader labels.

Both clients choose the first supported system language at launch and fall back to English (US). Test an explicit language and a return to **Follow system language** in both setup and Settings. Quit fully between tests. Check that accounts, saved queues, filenames and filters still work after switching.

When adding a language, update `AppLanguage` in Swift, `localization.py`, the macOS bundle languages and permission strings, the check and the README. The Windows installer has a separate selector. Keep the wizard and uninstaller strings in `Windows/packaging/languages.nsh` in step with `installer.nsi`. The English wizard serves both English regions. Maintain one complete English manual with native screenshots per platform. Identify English help in translated interfaces.

## Library format

### Location and access

All three platforms use version 1 of the catalogue at `DownAudible Library/Library.sqlite` under the selected library storage folder. When the library travels with the audiobooks, the storage folder is the audio root. Device-specific storage keeps a separate pointer to the audio root.

The library ID and revision are UUID strings. A writer holds the adjacent `Write.lock`, checks both values and starts a SQLite immediate transaction before changing the revision or records. An open reader sees one committed revision. A disconnected drive or unexpected revision blocks writes. Read-only access does not migrate data.

### Tables

| Table | Columns and meaning |
| --- | --- |
| catalogue | A single row with id 1, integer version 1, library UUID and revision UUID. |
| entries | Composite primary key of kind, owner and identifier. The integer position orders siblings from zero. The payload is a UTF-8 JSON object for one record. |

Kind 0 stores one profile with an empty owner and the profile UUID as identifier. Its payload omits books and groups. Kind 1 stores a title using the profile UUID as owner and the Audible identifier as key. Kind 2 stores a file group using the profile UUID and a group identifier. Current writers generate group identifiers from the SHA-256 digest of the ASIN, kind and relative paths separated by null bytes.

A profile includes a public name, marketplace, tags, hidden and ignored titles, pending downloads and excluded matches. Optional fields include saved views, retired titles with removal dates, local metadata edits and smart collections. A collection stores an array of conditions. All conditions must match. An output identifier means that conversion is missing. A local cover is a base64 JPEG in the artwork field.

File groups identify a title, kind, ordered paths, expected byte counts, ownership and completeness. The path and size arrays must have the same nonzero length. Paths are relative to the audio root and use forward slashes. Reject absolute paths, traversal, links outside the root, paths in the catalogue directory and extensions inconsistent with the group kind. A linked group is never managed. Output identifiers and recipes describe conversion choices. The shared archive helper reads both native recipe encodings.

[The shared fixture](Windows/tests/portable-catalogue.json) shows the logical document. Swift and Python both read it, persist it, update a profile and check the resulting contents. The Swift checks also open and modify a real SQLite library through the Python implementation shared by Windows and Linux.

### Migration

Libraries made with DownAudible V1.1.0 or earlier were ina. JSON format and are now considered legacy libraries. On the first writable open of a legacy library, validate the JSON document, populate a temporary database, check it, publish it and preserve the JSON under a unique name. The database takes precedence if both files exist. Opening another library preserves the original location and its local account mapping. Sign-in data, credentials and transfer queues stay on the device.

### Local data and checks

The device-specific offline snapshots have separate SQLite tables for account summaries and ordered book records. They can be rebuilt from a portable catalogue. Receipt caches and checksum indexes are disposable. Run `python3 Scripts/check-catalogue.py` to verify and time synthetic libraries with 1,000, 5,000 and 10,000 titles.

## Open a pull request

Keep commits focused and leave build output, credentials, and private account or library data out of Git. Push your branch to your fork and open a pull request against `ashleycox/DownAudible` on `main`. Describe the problem, what changed, how you tested it, and any checks you could not run.

DownAudible is licensed under the GNU Affero General Public License, version 3. [License](LICENSE)

## Support DownAudible

If you like DownAudible and you’d like to support my work, you can [make a donation](https://www.paypal.com/donate/?hosted_button_id=WMLX4PLED9PRE). There’s no pressure or hard sell. DownAudible is and always will be free.
