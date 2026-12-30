# DownAudible

<img src="AppAssets/DownAudible.png" alt="DownAudible icon showing a mint-green arrow pointing into an open book" width="80" height="80" align="right">

DownAudible backs up your Audible library on macOS, Windows and Linux. Keep the original DRM-protected Audible files, which can still be played in Apple's Books app, or convert them to M4B, M4A, or MP3 and play them on any device, with support for embedded and split chapters and embedded cover art.

## Why I built DownAudible

I built DownAudible one morning after discovering Audible had removed the download button from their website, removing access to the books we bought and paid for. I have been an Audible user for years and have amassed a library of thousands of books.

I refuse to use the Audible app. It is an atrocity, especially on macOS. We must all fight against our right to ownership being stripped from us. I have spent thousands of pounds over many years building a library of books, and I will do with them as I please within the remit of legal personal use. If you pay for something without the explicit knowledge that you are renting it, you should own access to it, even if the product is digital.

## Download

### macOS

[**Download DownAudible for Mac (.zip)**](https://github.com/ashleycox/DownAudible/releases/latest/download/DownAudible.zip)

DownAudible requires macOS 15 Sequoia or later. The same download works on Apple silicon and Intel Macs. Unzip the download and drag DownAudible to your Applications folder.

Choose **DownAudible → Check for Updates…** to check for a new release. Enable automatic updates in **Settings → General** or on the General page during setup.

### Windows

Choose the latest installer or portable ZIP for your PC architecture.

| Windows PC | Installer | Portable ZIP |
| --- | --- | --- |
| ARM64 | [Download ARM64 installer](https://github.com/ashleycox/DownAudible/releases/latest/download/DownAudible-Windows-ARM64-Installer.exe) | [Download ARM64 ZIP](https://github.com/ashleycox/DownAudible/releases/latest/download/DownAudible-Windows-ARM64-Portable.zip) |
| x64 (Intel or AMD) | [Download x64 installer](https://github.com/ashleycox/DownAudible/releases/latest/download/DownAudible-Windows-x64-Installer.exe) | [Download x64 ZIP](https://github.com/ashleycox/DownAudible/releases/latest/download/DownAudible-Windows-x64-Portable.zip) |

See the [Windows README](Windows/README.md) for setup and help related to the Windows version.

### Linux

Choose the package for your Linux distribution and processor. If you’re unsure which processor you have, run `uname -m` in a terminal. Choose **x64** for `x86_64` or **ARM64** for `aarch64`.

| Linux computer | Debian, Ubuntu and Linux Mint | Fedora | AppImage | Portable archive |
| --- | --- | --- | --- | --- |
| ARM64 | [Download ARM64 DEB](https://github.com/ashleycox/DownAudible/releases/latest/download/DownAudible-Linux-ARM64.deb) | [Download ARM64 RPM](https://github.com/ashleycox/DownAudible/releases/latest/download/DownAudible-Linux-ARM64.rpm) | [Download ARM64 AppImage](https://github.com/ashleycox/DownAudible/releases/latest/download/DownAudible-Linux-ARM64.AppImage) | [Download ARM64 tar.gz](https://github.com/ashleycox/DownAudible/releases/latest/download/DownAudible-Linux-ARM64.tar.gz) |
| x64 (Intel or AMD) | [Download x64 DEB](https://github.com/ashleycox/DownAudible/releases/latest/download/DownAudible-Linux-x64.deb) | [Download x64 RPM](https://github.com/ashleycox/DownAudible/releases/latest/download/DownAudible-Linux-x64.rpm) | [Download x64 AppImage](https://github.com/ashleycox/DownAudible/releases/latest/download/DownAudible-Linux-x64.AppImage) | [Download x64 tar.gz](https://github.com/ashleycox/DownAudible/releases/latest/download/DownAudible-Linux-x64.tar.gz) |

- **DEB or RPM** — Open the file with your software installer, then launch DownAudible from the applications menu.
- **AppImage** — Save the file where you want to keep it. In its properties, allow it to run as a program, then double-click it.
- **Portable archive** — Extract the `.tar.gz` file and run `DownAudible` inside the extracted folder. Keep the folder together.

Choose **Help → View Releases…** to check for updates. Close DownAudible before installing a new package or replacing the AppImage or portable folder.

## Features

### Accounts

- Multiple Audible accounts and marketplaces
- Audible CLI and OpenAudible account import, password-protected account export, browser-based or in-app authentication with 2FA support
- Advanced Android browser sign-in, with options to reconnect an existing profile or add a separate profile for the same Audible account
- Browse and search Audible bookmarks and notes, and export them as Markdown or CSV
- Audible catalogue search and wish list management
- Read-only title diagnostics and confirmed deregistration of a saved Audible device

### Library

- Library search, sorting and filters
- Smart collections for missing formats and a No Longer Listed view with removal dates
- Archive completeness checks for originals, conversions, companion PDFs and Audiobookshelf editions
- Saved library views, local book tags, and filters for access type and listening progress
- Hide books from the library or skip their audio in future downloads with hidden and ignored library filters and simple restoration
- Browse the last saved library offline, see titles from all accounts together, review changes, and optionally refresh accounts in the background
- Automatic and manual matching for audio files you already have
- Library and wish list export as JSON, CSV, TSV or Excel (`.xlsx`)
- Goodreads CSV export for selected or filtered library titles, with an edition preview
- Monthly listening statistics with account, year and month filters and JSON, CSV, TSV or Excel export

### Downloads

- Choose when DownAudible downloads new purchases and converts saved books to formats you’re missing. You can include new Audible Plus titles and set how much disk space must be free before either task starts.
- Start at login and check progress, open settings or quit from the macOS menu bar, the Windows system tray or a supported Linux desktop tray
- Download selected books, new titles, missing books or the entire library
- Create download and conversion presets. Defaults are M4B only, Original + M4B, MP3 by chapter, or a custom preset
- Save, rename or remove custom download presets, and restore the default download and conversion settings
- Save original AAX or AAXC files
- AAX with fallback by default and optional, per-account Widevine stereo for eligible titles. [macOS guide](DownAudible/Help/Manual/help-13-widevine.md) · [Windows guide](Windows/Manual/help-13-widevine.md)
- Request whole-book downloads first, with a fallback to individual parts
- Save companion PDFs, covers, chapter lists and annotations where available
- Find and download missing companion PDFs for books already in the archive
- Resume interrupted downloads and revisit earlier batches
- Show when Audible-refused titles can be retried and defer repeated bulk attempts
- Set limits for simultaneous downloads, conversions and bandwidth per download
- Optional rolling 24-hour download limits by book count or data size for all titles or Audible Plus only
- Transfer sounds and desktop notifications

### Conversion and editing

- Convert downloads or local audio to M4B, M4A or MP3, including local audio without signing in to Audible
- Convert books to several formats at once and select the conversion to upload to Audiobookshelf
- Edit book information and artwork locally and optionally apply changes to existing saved conversions
- Look up and copy Audible activation bytes for AAX conversions
- Save one file with chapter markers or separate files with chapter titles and track numbers
- Repair chapter markers from Audible chapter data and separate Audible’s intro and outro when identified in the metadata
- Export CUE sheets from saved M4B, M4A or MP3 files with chapter markers
- Join multipart books into one file
- Copy compatible AAC audio directly without re-encoding, including separate M4A or M4B chapter files
- Preview parts and chapters and choose which sections to include in a new M4B while keeping the source files intact
- Find all versions of a book under one library entry, including edited copies, a single M4B file and a separate MP3 for each chapter
- Include the book’s title, author, narrator and cover art in converted files when available

### Files

- Review DownAudible storage by format, check duplicates and clean up abandoned partial downloads
- After changing your folder or filename template, preview which files DownAudible will move or rename. You can undo the last reorganisation.
- Custom folder and filename templates with optional sections for details such as series names
- Manage book files showing originals, converted and edited copies, linked files and companions for one book, including files saved in earlier archive folders. Open, reveal, edit, convert or repair a selected copy from the same window.
- Unlink external files or confirm moving app-managed copies to the Trash or Recycle Bin
- Export an archive index with optional SHA-256 checksums and reopen a copied or moved archive on macOS, Windows or Linux
- Find missing or damaged files and repair the archive. Restore from an indexed backup and keep any files the repair replaces.
- Preview and copy the selected playable version of a book to a USB device, drive or folder. Chapter files stay in order and identical files are skipped.
- Compare saved audio with Audible’s available quality and queue selected upgrades as new copies
- Import original Audible files or M4Bs into Apple Books on macOS
- Send saved books to Audiobookshelf or upload new playable downloads automatically, with saved cover art and optional companion PDFs. [macOS guide](DownAudible/Help/Manual/help-14-audiobookshelf.md) · [Windows guide](Windows/Manual/help-14-audiobookshelf.md)

## Manual and keyboard shortcuts

Read the [macOS manual](DownAudible/Help/Manual/README.md) or the [Windows manual](Windows/Manual/README.md) online. On Windows or Linux, press **F1** in DownAudible to open the offline manual for your desktop. The Linux and Windows manuals are mostly the same.

Open **Help → DownAudible Help** for the manual, or choose **Settings Reference**, **Keyboard Shortcuts**, **Widevine Stereo**, or **Audiobookshelf** to go straight to that chapter. **Settings → General → Show Tooltips** controls the tips shown when you point to DownAudible controls. [Settings reference](DownAudible/Help/Manual/help-12-settings.md) · [Keyboard shortcuts](DownAudible/Help/Manual/help-10-keyboard-shortcuts.md) · [Windows Settings reference](Windows/Manual/help-12-settings.md) · [Windows Keyboard shortcuts](Windows/Manual/help-10-keyboard-shortcuts.md)

## Languages

The DownAudible interface is available in the following languages on macOS, Windows and Linux.

- English (US)
- English (UK)
- Danish (Dansk)
- Dutch (Nederlands)
- French (Français)
- German (Deutsch)
- Italian (Italiano)
- Japanese (日本語)
- Norwegian Bokmål (Norsk bokmål)
- Polish (Polski)
- Portuguese (Brazil) — Português (Brasil)
- Portuguese (Portugal) — Português (Portugal)
- Spanish (Español)
- Swedish (Svenska)

The translations are machine-generated, with human corrections in some cases. Thank you to Mathieu for [reviewing and correcting the French translation](https://github.com/ashleycox/DownAudible/pull/4), including the accessibility labels and screen reader announcements. I welcome corrections and additional languages by pull request.

DownAudible follows your system language by default. To choose a language, open **General > App language** in setup or Settings, then quit and reopen the app. The Windows installer has its own language selector. The manual and screenshots are in English.

## Build and run

### macOS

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

### Checks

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

### Windows

Windows build instructions are in [Windows/BUILD.md](Windows/BUILD.md). It is possible to build windows assets on MacOS and an Apple SIlicon Mac, or on a Windows host. See that file for further instructions. The Windows packages are currently unsigned. Windows SmartScreen may show a warning, and some security policies may block them.

### Linux

Follow the [Linux build guide](Linux/BUILD.md) to install wxGTK, set up the Audible helper, build the media tools and run the [offline checks](Linux/BUILD.md#offline-verification).

### Contributing

I welcome contributions to any of my open source projects. For guidance, see [CONTRIBUTING.md](CONTRIBUTING.md)

## Credits

DownAudible is developed by [Ashley Cox](https://ashleycox.co.uk). The source is licensed under the GNU Affero General Public License, version 3. [Licence](LICENSE)

The Audible helper uses mkb79’s Audible and Audible CLI libraries. Libation and AAX Audio Converter were references for the download and conversion workflow. [Audible](https://github.com/mkb79/Audible) · [Audible CLI](https://github.com/mkb79/audible-cli) · [Libation](https://github.com/rmcrackan/Libation) · [AAX Audio Converter](https://github.com/audiamus/AaxAudioConverter)

The build script pins and builds the bundled FFmpeg and LAME sources. [FFmpeg](https://ffmpeg.org/) · [LAME](https://lame.sourceforge.io/) · [Build script](Scripts/prepare-media.sh)

[Credits and licences](DownAudible/Help/Manual/help-11-credits.md)

## Support DownAudible

If you like DownAudible and you’d like to support my work, you can [make a donation](https://www.paypal.com/donate/?hosted_button_id=WMLX4PLED9PRE). There’s no pressure or hard sell. DownAudible is and always will be free.
