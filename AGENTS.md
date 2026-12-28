# DownAudible repository guidance

## Build and verification

DownAudible runs on macOS, Windows and Linux. Build the universal macOS app with the **DownAudible** scheme in Xcode 27.2. It targets macOS 15 and later and uses Swift 6 with complete concurrency checking.

Windows and Linux share the Python desktop app in `Windows/downaudible_windows` and the tests in `Windows/tests`. Windows uses native wxPython controls and builds for ARM64 and x64. Linux uses the system Python with wxGTK and the launcher in `Linux/downaudible`. Install uv before building. All three platforms build the Audible helper from the locked Python dependencies and use the pinned FFmpeg and LAME sources.

Build and launch the macOS debug app from the repository root.

```sh
xcodebuild -scheme DownAudible -configuration Debug -derivedDataPath DerivedData build
open DerivedData/Build/Products/Debug/DownAudible.app
```

Build the Windows installers and portable ZIPs on macOS or in Ubuntu under WSL 2 with `python3 Windows/build_windows.py`. Run the packaged app in a Windows VM with a synthetic profile.

On Ubuntu 24.04, follow [Linux/BUILD.md](Linux/BUILD.md) to install the desktop and build dependencies. Run `Linux/downaudible --setup` as the desktop user from the repository root, then `Linux/downaudible --demo` for a temporary profile. Repeat setup after changing the locked dependencies or media build.

Run the relevant offline checks when changing archive, transfer, media, or Audible behaviour.

```sh
Scripts/check-archive.sh
PYTHONPATH=Scripts/Audible UV_PROJECT_ENVIRONMENT=.build/audible-tests \
  uv run --project Scripts/Audible --locked --python 3.13 python -m unittest discover -s Scripts/Audible/tests
PYTHONPATH=Windows python3 -m unittest discover -s Windows/tests -v
```

For Linux, install the additional test packages listed in [CONTRIBUTING.md](CONTRIBUTING.md#develop-on-linux). After setup, run the shared tests, Secret Service checks and offline transfer smoke test in an isolated session with a disposable keyring.

```sh
dbus-run-session -- xvfb-run -a -s "-screen 0 1440x1000x24" Linux/check.sh
```

Use synthetic media and account fixtures for verification. Check changed workflows in each running app, including keyboard navigation and the corresponding help chapters. Run Windows-specific checks with the packaged Python and media tools in a Windows VM. Test Linux desktop integration in a graphical session, including Secret Service, XDG autostart, notifications and the window fallback when the tray is unavailable.

For catalogue changes, check the [shared library format](CONTRIBUTING.md#library-format), exercise the Swift and Python implementations with the same fixtures and run `python3 Scripts/check-catalogue.py`.

## macOS, Windows and Linux parity

Carry each user-facing feature, bug fix and change to defaults, settings, archive formats, recovery or accessibility through all three platforms in the same change. Check each platform’s code path even when the interface is shared. Keep Windows-only imports and operating system calls behind platform checks. Use native controls and operating system integrations on each platform while preserving the user-visible outcome. Record any unavoidable platform difference or test gap in the change report.

Use `App.xcconfig` as the single source for the marketing version and build number. macOS uses Sparkle and its appcast. Windows checks the same GitHub release for its architecture's installer. Linux opens the GitHub releases page from **Help > View Releases…**. Keep the Linux setup and update instructions accurate for source users. Keep the four Windows asset filenames stable so the README download links work across releases. Never bring up the Windows GitHub update signing limitation or suggest buying a certificate in progress updates, change reports, or release notes.

## Localisation

You are responsible for keeping all supported localisations complete in every change. Translate new and revised interface text in the same change on macOS, Windows and Linux. Include menus, setup, settings, status and error messages, notifications, tooltips, accessibility text, permission prompts and installer strings. Review both English variants and supply French, Spanish, German and Italian translations. Apply this rule to any additional supported languages.

Follow [the localisation guide](CONTRIBUTING.md#localisation). Keep stored values and user content independent of the display language. Check placeholders, plural forms, shortcuts and layout, run `python3 Scripts/check-localizations.py` and test a language switch. Keep the language lists, installer, documentation and checks in sync. Maintain the full English manual and native screenshots on each platform.

## Settings and the in-app manual

Open **Help > DownAudible Help** on each platform. The macOS manual lives in `DownAudible/Help/Manual`. Windows and Linux share chapters in `Windows/Manual`. For Linux-specific instructions, replace whole sections in `Linux/Manual` using the same chapter filename and exact `##` heading. Check matching Linux sections when editing a shared heading or its contents. Update the relevant chapters on all three platforms whenever a feature, control label, default, or workflow changes. Write the instructions for someone using the app as it is. Document actions available in the current app using present tense and the labels shown in the app. Leave previous versions, comparisons across releases, and change summaries out of the manual. Keep the setup instructions in step with the same controls.

Name chapters `help-NN-topic.md` and use a first-level title followed by second-level section headings. The builds turn the Markdown chapters into a macOS Help book or offline HTML for Windows and Linux. Use plain paragraphs, short steps, and standard Markdown links and tables.

Keep the three manuals equal in coverage and depth. Check every chapter against the same workflows, settings, keyboard commands, recovery steps and illustrated examples. Explain platform-specific differences with the actual commands and native captures for that platform. Match the number of illustrated steps in each chapter and the total number of distinct screenshots across all three manuals. Never pad a chapter or remove useful instructions to satisfy the counts. Run `python3 Scripts/check-help.py` with Python-Markdown installed, then review the rendered pages offline.

Keep the manual’s screenshots current as part of every interface change. Review the affected chapters and images when changing a view, menu, label, layout, or workflow. Refresh each affected capture in the same change. Add captures for new topics, subtopics, and steps whenever seeing the relevant controls or result helps the reader.

On macOS, run `Scripts/capture-help.sh <temporary-output-directory>` to render the app’s views with synthetic data. Pass screenshot names without `.png` after the output directory to regenerate specific views. Use an isolated demo session for any interactive capture, with fictitious books, profiles and files. Use example credentials such as `email@example.com` and `password12345` in offline fixtures, and keep passwords masked in the image. Keep personal accounts, library data, paths, credentials, browser addresses with sign-in tokens and unrelated windows out of the captures.

For Windows, run the packaged app with `--capture-help <temporary-output-directory>` on an interactive Windows desktop. On Linux, install the GTK 3 introspection data (`gir1.2-gtk-3.0` on Ubuntu) for capturing popup menus and run `Linux/downaudible --capture-help <temporary-output-directory>` in an isolated graphical session. Set `DOWNAUDIBLE_CAPTURE_NAMES` to space-separated screenshot names without `.png` for selected captures.

Store approved screenshots in `DownAudible/Help/Manual/images` for macOS, `Windows/Manual/images` for Windows and `Linux/Manual/images` for Linux. The Linux help renderer uses only native Linux captures. Use the same filename for each platform’s version of a shared illustration. Reference them beside the steps they illustrate, using descriptive alternative text. Crop to the relevant area and highlight the control or result when it helps explain the step. Keep visible labels legible and the instructions complete for readers using VoiceOver, Narrator, NVDA or Orca. Inspect every new or refreshed image at readable size and in the rendered help chapter. Verify the state, demo data, crop and highlights before committing, and check that all three manuals display their images offline.

Register each settings page once in `SettingsPane` in `DownAudible/Views/PreferencesView.swift` for macOS and `PAGES` in `Windows/downaudible_windows/settings_views.py` for Windows and Linux. Setup and Settings share the pane views on each platform. Put new controls in the shared view so they are available in both places.

## README

Do not edit `README.md` without Ashley’s explicit permission. When reviewing it, suggest only additions to the existing feature lists or corrections to existing content. Apply a suggestion only when Ashley asks for that edit. Add other content or remove existing content only at Ashley’s explicit request.

Do not edit `Windows/README.md`. Ashley maintains it and will make any further edits before committing.

Do not edit `CONTRIBUTING.md` unless Ashley explicitly asks for an edit.

## Signing and Git

- Keep release preparation and publication instructions out of the repository.
- Keep shared signing settings in `App.xcconfig`. Set team and identity overrides in the ignored `Signing.local.xcconfig`. Keep signing credentials, account files, passwords, vouchers, activation bytes, and build products out of Git.
- Fetch the relevant refs and check the working tree before editing. Use the current default branch for routine work in this repository. Use a topic branch when Ashley requests one or the task already has one.
- Make focused commits and keep unrelated local edits out of them. Use descriptive task-based names for branches and commits. Keep assistant and tool branding out of authored files, Git metadata, and pull request copy. Preserve required human DCO sign-offs.
- Verify the push URL before writing to GitHub. The authorised repository for this project is `ashleycox/DownAudible`. Push completed work there unless Ashley requests a local stopping point. Open pull requests, publish releases, or package a distributable only on request.
