# Settings Reference

Choose **File > Settings…** or press **Ctrl+Comma**. **Help > Set Up DownAudible…** opens the setup assistant with the same settings pages. Choose **OK** to apply changes.

## General

**App language** defaults to **Follow system language**. DownAudible uses the first supported language in your system preferences, or English (US) if none match. You can choose English (US), English (UK), Français, Español, Deutsch, Italiano, Português (Brasil), Português (Portugal), 日本語, Nederlands, Polski, Svenska, Dansk or Norsk bokmål. Choose **OK** in Settings or **Continue** in setup to save your choice.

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

Choose a profile in the account list before using a command. The available actions depend on the type of registration and whether the account is signed in.

| Account action | When to use it |
| --- | --- |
| **Switch to This Account** | Show the selected profile’s library and use it for account tools. Check the marketplace if you use the same address in several regions. |
| **Rename…** | Give a profile a name you can recognise in DownAudible. This leaves the name on your Amazon account unchanged. |
| **Sign Out** | Clear the sign-in on this computer. Reconnect to request new audio. |
| **Remove Account…** | Remove the profile from the account list. Check the name and marketplace before confirming. |
| **Reconnect as Android (Advanced)…** | Reconnect the existing profile using an Android registration for the same account. |
| **Add Separate Android Profile (Advanced)…** | Keep the current profile and add another registration. Select the new profile when configuring Widevine. |
| **Widevine Stereo…** | Review what the provider receives before enabling the optional format on the selected profile. |

If you are moving computers, use [Export a saved account](help-08-audible-tools.md#export-a-saved-account) while you still have the original sign-in. Store the encrypted account file and its password separately.

For optional Widevine downloads and Android registration, see [Widevine Stereo](help-13-widevine.md).

![Accounts settings with the controls to manage, add or import Audible accounts.](images/settings-accounts.png)

## Library

Set **Items per request** from 10 to 1,000. Enter purchase dates in **YYYY-MM-DD** form. The range includes both days in your local time. Leave either field blank to omit that limit. Choose an end date on or after the start date.

| Library request | How to choose |
| --- | --- |
| **Hide podcasts** | Leave podcast entries out of the list. |
| **Show podcast series** | Browse series without expanding every episode. |
| **Show individual episodes** | Include episodes as separate entries. A large podcast collection can take longer to load. |
| **Items per request** | Adjust how many titles Audible returns at a time. DownAudible continues through the remaining pages. |
| **Purchased on or after** | For purchases from the start of 2026, enter `2026-01-01`. |
| **Purchased on or before** | To include January 2026 only, use that start date and enter `2026-01-31` here. |

These dates affect what the next refresh requests from Audible. To narrow the list temporarily while keeping all loaded titles available, use [library filters and saved views](help-03-library.md#browse-your-books).

Choose **OK**, then **Refresh Library** or press **Ctrl+R** to load books with the new settings. **Suggest values for library filters** uses metadata in the current library.

**Refresh libraries automatically** is on by default. DownAudible checks Audible when you open a library or switch accounts and every 30 minutes while transfers are idle. Turn it off to use the saved catalogue until you choose **Refresh Library**. Local file checks continue.

![Library settings showing podcast mode, items per request, purchase dates and filter suggestions.](images/settings-library.png)

## Downloads

Choose **Set Default Preset** for future downloads. **Manage Presets** lets you save the current download choices and all conversions, edit a saved preset, rename or remove it, or restore the app defaults. **Restore Defaults…** keeps your named presets and file locations. See [Downloading Books](help-04-downloads.md).

Use **Download audio** and the companion file checkboxes to choose what to save. **Convert downloads to M4B** enables automatic conversion and shows all the formats chosen in **Conversion**. **Keep the original after conversion** saves the Audible audio alongside the converted copy.

![Companion PDF, cover image, chapter JSON and annotation JSON options.](images/download-extras.png)

| File or action | What the option saves or opens |
| --- | --- |
| **Download companion PDFs** | Saves any booklet or other PDF that Audible supplies with the book. To fill gaps later, use **Audiobooks > Download > Download Missing PDFs…**. |
| **Save cover images** | Writes separate image files. The artwork inside converted audio is controlled by **Embed cover image** in Conversion. |
| **Cover sizes** | Select one or more sizes. **Use Largest Available** clears the size selection and requests the largest cover available for that title. |
| **Save chapters as JSON** | Writes a separate chapter list. Choose **Nested chapters** to preserve chapter groups or **Flat chapter list** for a single list. |
| **Save annotations as JSON** | Saves available bookmarks and notes. You can review them in [Annotations](help-08-audible-tools.md#browse-bookmarks-and-notes). |
| **Open after saving** | Leave this **Off**, or open the first original or converted audio file in its default player. Select an audio type that your current options save. |

For companion files alone, turn off **Download audio** and select the extras you need. **Download Missing** still asks for audio. To change just one batch, use **Download Selected As…** and leave **Use as download defaults** clear.

Choose **Best**, **High** or **Normal** for **Download quality**. The source and marketplace determine which versions Audible supplies. **Prefer whole-book downloads** asks for one complete file first. Leave it off to prefer the individual parts of multipart titles. Use **Chapters** in Conversion to decide how to split the playable files.

Under **Audible source format**, **Auto** is the default. It compares available formats for each book at your chosen download quality. When the quality figures are comparable, it prefers the higher rate. Otherwise it tries enabled Widevine stereo, AAX and AAXC in that order. **AAX with fallback** tries AAX and then AAXC. For profiles with [Widevine Stereo](help-13-widevine.md) enabled, DownAudible asks for that format first.

![Downloads settings showing the Convert downloads to M4B checkbox, Audible source format set to Auto, and Download quality set to Best.](images/settings-downloads.png)

## Conversion

Enter a **Conversion name (optional)** to identify a copy in the conversion list and Audiobookshelf settings. Leave it blank to use the format and chapter settings. Changing the name keeps the same output choice.

Use **Add Conversion** to make another copy. Select a conversion in the list to change its format and chapter settings or choose **Remove Conversion**.

**Output format** chooses M4B, M4A or MP3. **Chapters** chooses one file or a file per chapter. **Keep chapter markers** applies to a single output file. **Encoding** sets whether compatible audio can be reused. **Copy chapter audio when possible** applies to compatible sources and automatic audio parameters.

**MP3 bitrate mode** controls constant or variable bitrate. Select a **Bitrate**, **Channels**, or **Sample rate** when a player calls for specific settings. If the bitrate is too high for the sample rate, choose a lower bitrate or a higher sample rate before saving. **Keep book metadata** and **Embed cover image** include available tags and artwork. **Move converted local AAX files to the Recycle Bin** applies when the local MP3 export supports it.

![Conversion settings showing Output format, chapter, encoding and metadata controls.](images/settings-conversion.png)

| Conversion control | How to choose |
| --- | --- |
| **Output format** | Use **M4B** for a player with audiobook support, **M4A** for a general audio player or **MP3** for a device that requires it. |
| **Chapters** | Choose **One file** and **Keep chapter markers** for chapter navigation in a compatible player. Choose **Separate chapter files** for a player that advances by filename. |
| **Encoding** | **Copy audio when possible** keeps compatible audio without another encoding pass. **Always encode** creates a new audio stream. |
| **Copy chapter audio when possible** | Reuse compatible AAC audio while splitting chapters. Leave bitrate, channels and sample rate at their automatic or source settings for this option. |
| **MP3 bitrate mode** | Choose **Automatic** for normal use, **Constant (CBR)** for a fixed rate, or **Variable (VBR)** to vary the rate with the audio. |
| **Quality** | In variable mode, lower V numbers favour quality. Higher V numbers favour smaller files. |
| **Bitrate** | Start with **Automatic**. Use a specific rate if your device requires one. A higher rate cannot restore detail missing from the source. |
| **Channels** | Use **Match source** to preserve the channel count. Choose **Mono** or **Stereo** to request a particular layout. |
| **Sample rate** | Use **Match source** unless the player requires a particular frequency. |

For example, to keep both an M4B and MP3 chapters, configure the first conversion as M4B with **One file**. Choose **Add Conversion**, select the new conversion and change it to MP3 with **Separate chapter files**. Select each row again to check its settings. Removing a conversion affects future jobs. Files already saved stay on disk.

See [Converting Audio](help-05-conversion.md) for chapter repair and the conditions for moving a local AAX file to the Recycle Bin.

## Files

**Keep library data with audiobooks** stores the catalogue alongside your books. It is off by default. [Choose a library](help-06-files.md#choose-a-library)

**Save to** selects the archive folder. Separate folders in **Folder template** with a backslash (`\`). **Restore Default Template** restores `{format}\{author}\{title}`. Use **Template Preview…** to see an example. For tokens used by **Folder template**, **Filename template**, and **Chapter filename template**, see [Naming and Folders](help-06-files.md). **Name files by**, **Maximum filename length**, **Spaces**, **Letter case**, and **Use ASCII characters** adjust filenames.

**Re-scan Files for Changes** checks the **Save to** folder for the selected account. [Review suggested matches](help-06-files.md)

**Keep Audible’s AAX filename** preserves it when valid. **If a file is already saved** controls whether the app reuses a completed result or creates another copy.

| Filename control | How to choose |
| --- | --- |
| **Save output beside the source file** | In **Convert Files**, save each conversion in its source folder and skip the folder template. Off by default. |
| **Keep the source filename** | In **Convert Files**, use the source name with the output extension and a number for each separate chapter. Off by default. |
| **Filename template** | Leave blank to use **Name files by**. Enter a pattern such as `{author} - {title}` for a custom name. |
| **Chapter filename template** | Include `{chapterNumber}` to keep chapters in order. For example, use `{title} - {chapterNumber} - {chapter}`. |
| **Name files by** | Choose a title, an ASIN and title, or the ASIN alone. An ASIN distinguishes editions with the same title. ASCII title options help with older devices. |
| **Maximum filename length in bytes** | Choose a limit from 40 to 230. A character can take more than one byte, so two names of the same length can take different amounts of space. |
| **Spaces** | Keep spaces or replace them with hyphens or underscores. |
| **Letter case** | Keep the original case or change the name to lowercase or uppercase. |
| **Use ASCII characters** | Simplify characters for a device that has trouble displaying accented or other non-ASCII text. |
| **If a file is already saved** | Choose **Reuse completed files** to keep an existing result. Choose **Save another copy** for a separate file with a distinct name. |

Use **Template Preview…** to try the rules before saving. In **Download As**, check **Example paths** for the first selected book. Check that your chosen folder and filename distinguish multiple outputs. To apply a new layout to existing books, see [Reorganise existing files](help-06-files.md#reorganise-existing-files).

![Example paths for a single M4B and a numbered MP3 chapter under different format folders.](images/files-template-preview.png)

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

A scan gives you a review list. Check the full path and the reason for each suggestion before selecting it. A partial download can save time when you retry a title. An original copy from a metadata edit can help you restore the earlier tags. Leave these files in place if you still need them. Linked files and unmatched books are protected.

Choose **Review Storage and Clean Up…** to check file sizes and select eligible files. [Review cleanup and recovery](help-06-files.md).

![Storage settings with options for duplicates, partial downloads, conversion sources and original audio.](images/settings-storage.png)

## Jobs

![Jobs settings showing simultaneous downloads, bandwidth, timeout, and the daily download limit set to Off.](images/settings-jobs.png)

| Job control | How to choose |
| --- | --- |
| **Simultaneous downloads** | Choose 1 to 12. Reduce this if several downloads compete for your connection. |
| **Simultaneous conversions** | Choose 1 to 12 independently of downloads. Reduce this if encoding slows other work on your computer. |
| **Bandwidth preset** | Choose **Unlimited** or a listed rate. Use **Bandwidth per download (kbps)** for a custom value. Two downloads at 512 kbps each can use about 1,024 kbps together. |
| **Request timeout (seconds)** | Enter 0 to 600 seconds. A larger value gives a slow request more time. Zero disables the timeout. |
| **Continue after a job fails** | Leave this on to start other waiting jobs. Turn it off to investigate a failure before more jobs start. |
| **Show detailed transfer progress** | Show individual progress and the batch progress bar in Downloads. |
| **Log** | Choose **Off**, **Errors only** for failures and warnings, or **Transfer results** to include successful jobs. |
| **Log file** | Choose a regular file in an existing writable folder. **Use Default Location** returns to the app’s per-user data folder. |

**Daily download limit** is off by default. Set a limit for all titles or for titles Audible identifies as Plus, then choose a quantity in books, MB, or GB. The limit uses the last 24 hours and resumes waiting downloads as capacity returns. See [Downloads and Recovery](help-07-transfers.md#limits-feedback-and-logs).

Choose **All titles** or **Audible Plus only**, then set **Download limit** and **Unit**. For example, a limit of ten books allows another book when an earlier one drops out of the 24-hour window. Downloads already underway can finish. Companion files and conversions can continue while new audio waits. See [Downloads and Recovery](help-07-transfers.md) to distinguish pacing from an Audible retry.

## Notifications

Choose **Open Notification Settings** to check how Windows displays banners and notices. **Send Test Notification** posts a sample.

![Notifications settings with choices for delivery, sounds and a test notification.](images/settings-notifications.png)

| Transfer event | When it applies |
| --- | --- |
| **Download Completed** and **Conversion Completed** | Successful jobs of each type. |
| **Download Failed** and **Conversion Failed** | Jobs that need attention. Open **Downloads** to read the error. |
| **Book Finished** | Choose **Sound Only** to hear one sound as each book finishes, including jobs that finish with a warning. The default is **Off**. |
| **Queue Finished** | A single sound when the queue finishes. Choose **Off** for silence. |

For each download or conversion event, select **Off**, **Notification Only**, **Sound Only** or **Both**. The app groups notices at the end of a batch. Select a notification to open the corresponding batch. Automatic transfers use the same choices.

Choose a sound to hear a preview. Select **Custom Sound** and then **Choose Audio…** to import a WAV, AIFF, M4A, MP3, AAC or FLAC file. DownAudible keeps its own copy. You can choose a different sound for each event.

[Downloads and Recovery](help-07-transfers.md)

## Audiobookshelf

Use **Conversion to upload** to select a complete audio copy when there are multiple conversions.

Set a server, book library, and folder, then choose whether to upload new saved books automatically and include companion PDFs. See [Audiobookshelf](help-14-audiobookshelf.md) for connection, upload and recovery steps.

| Control | What to check |
| --- | --- |
| **Server URL** and **API token** | Use the address for your server and a token with access to the destination and permission to upload. Choose **Connect…** to load the available libraries. |
| **Library** and **Folder** | Select a book library and the folder on the server where the files should go. |
| **Conversion to upload** | Choose one complete copy. A set of separate chapters counts as one copy. Revisit this choice if you remove the conversion. |
| **Upload new downloads automatically** | Send new playable audio after it is saved. Use **Tools > Audiobookshelf Uploads…** for books you already have. |
| **Include companion PDFs** | Include saved companion PDFs with the book. |
| **Forget saved token** | Select this and save settings to remove the stored credential from this computer. |

## Support DownAudible

If you like DownAudible and you’d like to support my work, you can [make a donation](https://www.paypal.com/donate/?hosted_button_id=WMLX4PLED9PRE). There’s no pressure or hard sell. DownAudible is and always will be free.
