# Settings Reference

Choose **File > Settings…** or press **Ctrl+Comma**. **Help > Set Up DownAudible…** opens the setup assistant with the same settings pages. Choose **OK** to apply changes.

## General

**App language** defaults to **Follow system language**. DownAudible uses the first supported language in your system preferences, or English (US) if none match. You can choose English (US), English (UK), Français, Español, Deutsch or Italiano. Choose **OK** in Settings or **Continue** in setup to save your choice.

Quit and reopen DownAudible to change languages. If it keeps running in the background, choose **Quit DownAudible** from its system tray icon. Your choice applies across accounts and libraries. It does not change your Audible marketplace, book language or filenames. The manual and screenshots are in English.

**Check for updates automatically** checks for newer Windows releases. **Install updates automatically** downloads a verified update and installs it when you exit with the transfer queue idle. Installation through the app requires an installed copy configured with a trusted Windows publisher. **Check for Updates…** runs the check immediately. **Show Tooltips** displays short descriptions when you point to supported controls.

Choose **Reset Confirmations** to ask again before hiding books or ignoring their downloads. This takes effect immediately.

![General settings showing App language, update options, Show Tooltips, and Reset Confirmations.](images/settings-general.png)

Turn on **Start DownAudible at login** to open the app when you sign in. **Start in the system tray without opening a window** starts DownAudible hidden. With **Keep running in the system tray on close or Exit**, closing the window or choosing Exit leaves transfers and scheduled checks running. Double-click the icon or launch DownAudible again to show the existing window.

Open the DownAudible icon in the system tray to read the status. Choose **Open DownAudible** to return to the main window, **DownAudible Settings…** to change preferences or **Quit DownAudible** to stop the app.

Use **Speak transfer progress** to hear progress announcements. Choose how often to hear them. **Clear Cache…** clears file identities, saved checksums and dismissed file reviews. DownAudible keeps your books, transfers and accounts. Dismissed files can appear again on the next scan.

## Restore all settings

In **General**, choose **Restore All Settings…**. Choose **Cancel** to keep your settings or **Restore All Settings** to confirm. On confirmation, DownAudible closes Settings and discards unsaved changes. In setup, you stay on the General page.

This removes your custom download presets and extra conversions. It restores the built-in download and conversion options, naming rules, transfer limits, notifications, confirmations and display settings. Startup at login, automatic updates, scheduled jobs and automatic uploads turn off. Automatic library refresh turns on.

Your accounts, Audiobookshelf connection, library location, books, tags, saved views, matches and transfer history stay in place. Existing files keep their names and locations. You can’t undo the reset.

![Restore All Settings confirmation with Cancel selected.](images/reset-settings.png)

## Accounts

**Manage Audible Accounts…** opens the saved account list. **Add Account…** offers **Web Browser**, **Enter Credentials**, and **Android Browser (Advanced)**. **Import Account…** imports an Audible CLI profile, a saved auth file, or an OpenAudible credentials file. See [Accounts and Sign-In](help-02-accounts.md).

For optional Widevine downloads and Android registration, see [Widevine Stereo](help-13-widevine.md).

![Accounts settings with the controls to manage, add or import Audible accounts.](images/settings-accounts.png)

## Library

**Podcasts** can hide podcasts, show series, or load individual episodes. **Items per request** sets the request page size from 10 to 1,000. Enter purchase dates in **YYYY-MM-DD** form. The range includes both days in your local time. Leave either field blank to omit that limit. Choose an end date on or after the start date.

Choose **OK**, then **Refresh Library** or press **Ctrl+R** to load books with the new settings. **Suggest values for library filters** uses metadata in the current library.

**Refresh libraries automatically** is on by default. DownAudible checks Audible when you open a library or switch accounts and every 30 minutes while transfers are idle. Turn it off to use the saved catalogue until you choose **Refresh Library**. Local file checks continue.

![Library settings showing podcast mode, items per request, purchase dates and filter suggestions.](images/settings-library.png)

## Downloads

Choose **Set Default Preset** for future downloads. **Manage Presets** lets you save the current download choices and all conversions, edit a saved preset, rename or remove it, or restore the app defaults. **Restore Defaults…** keeps your named presets and file locations. See [Downloading Books](help-04-downloads.md).

Use **Download audio** and the companion file switches to choose what to save. **Convert downloads to M4B** enables automatic conversion and shows all the formats chosen in **Conversion**. **Keep the original after conversion** saves the Audible audio alongside the converted copy.

**Audible source format**, **Download quality**, and **Prefer whole-book downloads** control what DownAudible requests from Audible. **Chapter file layout** applies to saved chapter JSON. **Cover sizes** controls separate artwork. **Open after saving** can open original or converted audio using the app associated with its file format.

Under **Audible source format**, **Auto** is the default. It compares available formats for each book at your chosen download quality. When the quality figures are comparable, it prefers the higher rate. Otherwise it tries enabled Widevine stereo, AAX and AAXC in that order. **AAX with fallback** tries AAX and then AAXC. For profiles with [Widevine Stereo](help-13-widevine.md) enabled, DownAudible asks for that format first.

![Downloads settings showing the Convert downloads to M4B checkbox, Audible source format set to Auto, and Download quality set to Best.](images/settings-downloads.png)

## Conversion

Enter a **Conversion name (optional)** to identify a copy in the conversion list and Audiobookshelf settings. Leave it blank to use the format and chapter settings. Changing the name keeps the same output choice.

Use **Add Conversion** to make another copy. Select a conversion in the list to change its format and chapter settings or choose **Remove Conversion**.

**Output format** chooses M4B, M4A or MP3. **Chapters** chooses one file or a file per chapter. **Keep chapter markers** applies to a single output file. **Encoding** sets whether compatible audio can be reused. **Copy chapter audio when possible** applies to compatible sources and automatic audio parameters.

**MP3 bitrate mode** controls constant or variable bitrate. Select a **Bitrate**, **Channels**, or **Sample rate** when a player calls for specific settings. If the bitrate is too high for the sample rate, choose a lower bitrate or a higher sample rate before saving. **Keep book metadata** and **Embed cover image** include available tags and artwork. **Move converted local AAX files to the Recycle Bin** applies when the local MP3 export supports it.

![Conversion settings showing Output format, chapter, encoding and metadata controls.](images/settings-conversion.png)

## Files

**Keep library data with audiobooks** stores the catalogue alongside your books. It is off by default. [Choose a library](help-06-files.md#choose-a-library)

**Save to** selects the archive folder. Separate folders in **Folder template** with a backslash (`\`). **Restore Default Template** restores `{format}\{author}\{title}`. Use **Template Preview…** to see an example. For tokens used by **Folder template**, **Filename template**, and **Chapter filename template**, see [Naming and Folders](help-06-files.md). **Name files by**, **Maximum filename length**, **Spaces**, **Letter case**, and **Use ASCII characters** adjust filenames.

**Re-scan Files for Changes** checks the **Save to** folder for the selected account. [Review suggested matches](help-06-files.md)

**Keep Audible’s AAX filename** preserves it when valid. **If a file is already saved** controls whether the app reuses a completed result or creates another copy.

![Files settings with a sample destination, templates and naming controls.](images/settings-files.png)

## Automation

Select **Download newly purchased books** to process new titles in the active account’s pending list. **Include new Audible Plus titles** also includes new Plus loans. Enable **Refresh libraries automatically** in Library to discover additions, or refresh manually. The first library load establishes which titles you already have.

Select **Create missing conversions from saved audio** to fill gaps in your configured conversions using local files. Ignored titles and titles no longer listed are skipped. These options are off by default.

Select **Restrict automatic jobs to these hours** and enter start and end hours in local time from 0 to 23. For example, 22 to 6 runs overnight. Equal hours allow all day. **Pause below free space** reserves space on the destination drive. Changes to the schedule and free space limit apply to waiting jobs. Turning off an automation stops its waiting jobs. A job already in progress can finish. You can retry stopped jobs manually from **Downloads**. Automatic transfers follow the same limits and **Notifications** settings as manual transfers.

Keep DownAudible running for scheduled checks. It checks the active account after refresh and about every 30 minutes when idle. Choose **Check Now** to check the active account between scheduled checks. If you changed the automation settings, confirm whether to save them before checking. Read the result under **Status**. Open **Downloads** to review results or retry interrupted jobs.

![Automation settings with download options, the schedule, status and Check Now.](images/settings-automation.png)

## Storage

Choose **Find identical audio files by checksum** to include duplicate audio in a scan. **Include abandoned partial downloads** shows unfinished files. **Include abandoned downloads and conversion sources** shows audio left in temporary download folders. **Include original audio from metadata edits** shows the recovery copies saved when you change audio tags. Both options are off by default.

Set **Minimum age of temporary and recovery files** in days. The default is 30 days. The age limit applies to temporary files and recovery copies. Duplicate conversions are checked separately.

Choose **Review Storage and Clean Up…** to check file sizes and select eligible files. [Review cleanup and recovery](help-06-files.md).

![Storage settings with options for duplicates, partial downloads, conversion sources and original audio.](images/settings-storage.png)

## Jobs

**Simultaneous downloads** and **Simultaneous conversions** set work limits. Enter 0 in **Bandwidth per download (kbps)** for unlimited bandwidth, or in **Request timeout (seconds)** to disable the timeout. **Continue after a job fails** controls whether the remaining jobs start. **Show detailed transfer progress** shows or hides progress details. **Log**, **Log file**, and **Use Default Location** control the transfer log.

**Daily download limit** is off by default. Set a limit for all titles or for titles Audible identifies as Plus, then choose a quantity in books, MB, or GB. The limit uses the last 24 hours and resumes waiting downloads as capacity returns. See [Downloads and Recovery](help-07-transfers.md#limits-feedback-and-logs).

## Notifications

On Windows, **Open Notification Settings** opens system notification settings. **Send Test Notification** posts a sample. For each transfer event, choose a delivery mode and sound. **Queue Finished** supports a sound. To use your own sound for an event, select **Custom Sound**, then **Choose Audio…**. DownAudible accepts WAV, AIFF, M4A, MP3, AAC and FLAC and keeps a copy. Selecting a sound plays a preview.

[Downloads and Recovery](help-07-transfers.md)

## Audiobookshelf

Use **Conversion to upload** to select a complete audio copy when there are multiple conversions.

Set a server, book library, and folder, then choose whether to upload new saved books automatically and include companion PDFs. See [Audiobookshelf](help-14-audiobookshelf.md) for connection, upload and recovery steps.

## Support DownAudible

If you like DownAudible and you’d like to support my work, you can [make a donation](https://www.paypal.com/donate/?hosted_button_id=WMLX4PLED9PRE). There’s no pressure or hard sell. DownAudible is and always will be free.
