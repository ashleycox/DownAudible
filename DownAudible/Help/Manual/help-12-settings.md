# Settings Reference

Choose **DownAudible > Settings…** or press Command–Comma. Select a page in the sidebar with the mouse or arrow keys. Open this chapter directly from **Help > Settings Reference**. The setup assistant uses the same settings. Choose **Help > Set Up DownAudible…** to open it again.

## General

**App language** defaults to **Follow system language**. DownAudible uses the first supported language in your system preferences, or English (US) if none match. You can choose English (US), English (UK), Français, Español, Deutsch, Italiano, Português (Brasil), Português (Portugal), 日本語, Nederlands, Polski, Svenska, Dansk or Norsk bokmål. Your choice is saved immediately.

Quit and reopen DownAudible to change languages. If it keeps running in the background, choose **Quit DownAudible** from its menu bar icon. Your choice applies across accounts and libraries. It does not change your Audible marketplace, book language or filenames. The manual and screenshots are in English.

![General settings with App language, automatic update options, Show Tooltips, and Reset Confirmations.](images/settings-general.png)

| Setting | What it does |
| --- | --- |
| Check for updates automatically | Checks for new DownAudible releases in the background. Your choice at the update prompt sets the initial value. |
| Install updates automatically | Downloads updates in the background and installs them when you quit DownAudible. Turn on automatic checking to use it. |
| Check for Updates… | Looks for a new release now. |
| Show Tooltips | Shows short descriptions when you point to supported controls. On by default. |
| Reset Confirmations | Restores the prompts for **Hide Book** and **Ignore Downloads** after you choose **Don’t ask again**. |

Turn on **Start DownAudible at login** to register the login helper. If approval is needed, choose **Allow in Login Items…**. Turn off **Start in the menu bar at login without opening a window** to show the window at login. **Always show DownAudible in the menu bar** keeps the icon available while the app is open.

With **Keep running in the menu bar when quitting**, Command–Q hides the window and leaves transfers and scheduled checks running.

Open the DownAudible icon in the menu bar to read the status. Choose **Open DownAudible** to return to the main window, **DownAudible Settings…** to change preferences or **Quit DownAudible** to stop the app.

Use **Speak transfer progress** to hear progress announcements. Choose how often to hear them. **Clear Cache…** clears file identities, saved checksums and dismissed file reviews. DownAudible keeps your books, transfers and accounts. Dismissed files can appear again on the next scan.

## Restore all settings

In **General**, choose **Restore All Settings…**. Choose **Cancel** to keep your settings or **Restore All Settings** to confirm.

This removes your custom download presets and extra conversions. It restores the built-in download and conversion options, naming rules, transfer limits, notifications, confirmations and display settings. Startup at login, automatic updates, scheduled jobs and automatic uploads turn off. Automatic library refresh turns on.

Your accounts, Audiobookshelf connection, library location, books, tags, saved views, matches and transfer history stay in place. Existing files keep their names and locations. You can’t undo the reset.

![Restore All Settings confirmation with Cancel selected.](images/reset-settings.png)

## Accounts

![Accounts settings with Demo Account selected and buttons to reconnect as Android or add a separate Android profile.](images/settings-accounts.png)

| Setting | What it does |
| --- | --- |
| Audible Accounts | Lists your saved accounts, their marketplaces and the status of the active account. Select an account to see its available actions. |
| Add Account… | Adds an Audible account. Choose its marketplace and sign-in method (**Web Browser**, **Enter Credentials** or **Android Browser (Advanced)**). You can also give the profile a name. |
| Import Account… | Adds a profile from Audible CLI, a saved auth file, or an OpenAudible credentials file. Enter the auth file’s password if it is encrypted. |
| Sign In… | Reconnects the active profile after signing out. |
| Sign Out | Clears the saved sign-in for the active profile. You can sign in to the profile again later. |
| Switch to This Account | Makes the selected profile active and opens its library when signed in. |
| Rename… | Changes how the selected account is named within DownAudible. |
| Widevine Stereo… | Shows the provisioning provider’s details and lets you enable or turn off Widevine stereo for the selected account. Off by default. |
| Reconnect as Android (Advanced)… | Signs in again as Android while keeping the selected profile, its file matches and saved transfers. |
| Add Separate Android Profile (Advanced)… | Signs in again to the same Audible account and creates a separate DownAudible profile. |
| Remove Account… | Removes the selected profile and its saved sign-in and file matches from DownAudible. The app asks for confirmation. |

See [Accounts and Sign-In](help-02-accounts.md) for sign-in methods, legacy usernames and Audible CLI imports.

See [Widevine Stereo](help-13-widevine.md) for Android sign-in, provider details and download requirements.

## Library

![Library settings showing podcast, request size, date range, and filter suggestion controls.](images/settings-library.png)

| Setting | What it does |
| --- | --- |
| Podcasts | **Hide podcasts** is the default. Choose **Show podcast series** to list series or **Show individual episodes** to list the episodes. |
| Library titles per request | Sets the maximum number of titles DownAudible asks Audible for in one library request. The default is 100. Enter a value from 10 through 1,000. |
| Refresh libraries automatically | **Refresh libraries automatically** is on by default. DownAudible checks Audible when you open a library or switch accounts and every 30 minutes while transfers are idle. Turn it off to use the saved catalogue until you choose **Refresh Library**. Local file checks continue. |
| Purchased on or after | Enables an inclusive start date for loading the library. Turn it off to omit the start date. Off by default. |
| Purchased on or before | Enables an inclusive end date for loading the library. Turn it off to omit the end date. Off by default. |
| Refresh Library | Reloads the active library after you change the podcast, request size or date settings. |
| Suggest filter values as you type | Uses the active library to suggest matches when you enter a table filter. On by default. |

DownAudible requests more batches automatically until it has loaded all titles that match the library settings. For example, DownAudible loads a library of 304 titles in two batches when the request size is 250. To control how many downloads run at once, use **Simultaneous downloads** in **Settings > Jobs**.

The purchase date settings affect which titles the library loads. Use **Filter Library** in the toolbar or **View** menu to narrow the loaded table. See [Library and File Matching](help-03-library.md).

## Downloads

Choose **Set Default Preset** for future downloads. **Manage Presets** lets you save the current download choices and all conversions, edit a saved preset, rename or remove it, or restore the app defaults. **Restore Defaults…** keeps your named presets and file locations. See [Downloading Books](help-04-downloads.md).

![Downloads settings showing Audible source format, Download quality, and Convert downloads to M4B.](images/settings-downloads.png)

![Downloads settings showing companion file options and cover sizes.](images/download-extras.png)

| Setting | What it does |
| --- | --- |
| Download audio | Fetches audio when you download a title. On by default. Turn it off to request companion files only. |
| Audible source format | **Auto** is the default. It compares available formats for each book at your chosen download quality. When the quality figures are comparable, it prefers the higher rate. Otherwise it tries enabled Widevine stereo, AAX and AAXC in that order. **AAX with fallback** tries Widevine stereo first when enabled for the account, then AAX and AAXC as available. **AAX only** requires AAX. **AAXC** requests AAXC directly. |
| Download quality | Requests **Best**, **High** or **Normal** from Audible. The default is **Best**. The available audio depends on the title and marketplace. |
| Prefer whole-book downloads | Tries to download the whole book in one file before requesting parts. On by default. Turn it off to request individual files for titles Audible lists as multipart. |
| Convert downloads to M4B, M4A or MP3 | Creates each output listed in **Conversion**. Off by default. The label shows the selected formats. |
| Keep the original after conversion | Saves the original download as well as the converted copy. On by default. This setting applies when both audio downloading and conversion are on. |
| Download companion PDFs | Saves PDFs supplied by Audible for the title. Off by default. |
| Save cover images | Saves artwork as separate image files. Off by default. |
| Save chapters as JSON | Writes Audible’s chapter list as a separate file. Off by default. |
| Chapter file layout | **Nested chapters** is the default. Choose **Flat chapter list** to write the chapter details as one list. Applies when saving chapters as JSON. |
| Save annotations as JSON | Writes bookmarks, notes and other annotations supplied by Audible as a separate file. Off by default. |
| Cover sizes | Requests one or more of the listed pixel sizes. All boxes start unchecked, which uses the largest cover available. **Use Largest Available** clears the selections. |
| Add after saving | Sends files to Apple Books. Choose **Off** (the default), **Original Audible file** or **M4B**. For M4B, turn conversion on and select **M4B** in **Conversion**. |

See [Downloading Books](help-04-downloads.md) and [Naming and Folders](help-06-files.md).

## Conversion

Enter a **Conversion name (optional)** to identify a copy in the conversion list and Audiobookshelf settings. Leave it blank to use the format and chapter settings. Changing the name keeps the same output choice.

![Conversion settings showing format, chapters, encoding, and audio options.](images/settings-conversion.png)

| Setting | What it does |
| --- | --- |
| Add Conversion | Make an additional copy of each book. Select a conversion to edit it or use **Remove Conversion**. |
| Output format | **M4B** is the default conversion format. Choose **M4A** for AAC audio or **MP3** for players that require it. DownAudible remembers this choice. |
| Chapters | **One file** is the default. Choose **Separate chapter files** to export one file for each chapter. |
| Keep chapter markers | Embeds chapter markers when exporting one file. On by default. |
| Encoding | With one file, **Copy audio when possible** keeps a compatible audio stream. **Always encode** writes a new stream. Choosing specific audio parameters can require encoding. |
| Copy chapter audio when possible | Copies compatible AAC into separate M4B or M4A chapter files without encoding. Off by default. Set **Bitrate** to **Automatic** and **Channels** and **Sample rate** to **Match source** to use it. Some players may play extra audio at the edge of a copied chapter. |
| Bitrate mode | For MP3, **Automatic** is the default. **Constant (CBR)** keeps the same bitrate throughout the file. **Variable (VBR)** adjusts the bitrate and uses **Quality**. |
| Quality | For variable bitrate MP3, choose from **Highest quality (V0)** through **Smallest file (V8)**. The default is **High quality (V2)**. |
| Bitrate | **Automatic** is the default. You can choose a listed bitrate between 32 and 320 kbps. The supported rate depends on file format, sample rate and channels. With MP3 variable bitrate, choose **Quality** instead. |
| Channels | **Match source** is the default. Choose **Mono** or **Stereo** if your player requires it. |
| Sample rate | **Match source** is the default. Choose a listed rate from 8 through 48 kHz when a player requires a particular rate. |
| Keep book metadata | Includes available title, author, narrator and other book tags. On by default. |
| Embed cover image | Includes available artwork inside the converted audio file. On by default. |
| Move converted AAX files to Trash | Applies to MP3 exports only. Off by default. After a complete export, moves an AAX you queued in **Convert Files** or an eligible DownAudible archive original to the Mac’s Trash. For archive originals, turn off **Keep the original after conversion**. Library jobs leave matched files where they are. |

See [Converting Audio](help-05-conversion.md) for chapter layouts, source credentials and choosing formats for different players.

## Files

![Files settings showing the demo archive destination, folder template, and filename controls.](images/settings-files.png)

![Template preview showing the example path and available tokens.](images/files-template-preview.png)

| Setting | What it does |
| --- | --- |
| Keep library data with audiobooks | Save library records alongside the audio. Off by default. [Choose a library](help-06-files.md#choose-a-library) |
| Re-scan Files for Changes | Check saved files and [review suggested matches](help-06-files.md) in the destination for the selected account. |
| Save to | Shows the archive’s destination. Use **Choose…** to change it. The default is the **Audiobooks** folder in your Documents folder. |
| Folder template | Controls the subfolders for saved files. Use slash-separated folder names and tokens. The default is `{format}/{author}/{title}`. **Restore Default Template** restores the default. |
| Save output beside the source file | Save each local conversion in its source folder, skipping the folder template. Off by default. |
| Keep the source filename | Use the source name with the output extension and a number for each separate chapter. Off by default. |
| Keep Audible’s AAX filename | Uses the filename supplied by Audible for a newly saved AAX if it fits the filename rules. Off by default. |
| Filename template | Controls the name of each file. Leave it blank to use **Name files by**. The format determines the extension. |
| Chapter filename template | Controls each separate chapter’s filename. The default is `{title} - {chapterNumber} - {chapter}`. |
| Name files by | **Title** is the default. Choose **Title (ASCII)**, **ASIN and title**, **ASIN and title (ASCII)** or **ASIN only** to change naming when **Filename template** is blank. |
| Maximum filename length | Limits filenames, including the extension, to 40 through 230 bytes. The default is 230 bytes. |
| Spaces | **Keep spaces** is the default. Choose **Use hyphens** or **Use underscores** to replace spaces in names. |
| Letter case | **Keep original case** is the default. Choose **Lowercase** or **Uppercase** to change the case of names. |
| Use ASCII characters | Converts names to ASCII characters for older players. Off by default. |
| If a file is already saved | **Reuse completed files** is the default. Choose **Save another copy** to save a new output with a unique name. |
| Template preview | Shows an example path, lists the available tokens and flags invalid templates. |

See [Naming and Folders](help-06-files.md) for the full list of tokens and file naming examples.

## Automation

Select **Download newly purchased books** to process new titles in the active account’s pending list. **Include new Audible Plus titles** also includes new Plus loans. Enable **Refresh libraries automatically** in Library to discover additions, or refresh manually. The first library load establishes which titles you already have.

Select **Create missing conversions from saved audio** to fill gaps in your configured conversions using local files. Ignored titles and titles no longer listed are skipped. These options are off by default.

Enter start and end hours in local time from 0 to 23. For example, 22 to 6 runs overnight. Equal hours allow all day. **Pause below free space** reserves space on the destination drive. Changes to the schedule and free space limit apply to waiting jobs. Turning off an automation stops its waiting jobs. A job already in progress can finish. You can retry stopped jobs manually from **Downloads**. Automatic transfers follow the same limits and **Notifications** settings as manual transfers.

Keep DownAudible running for scheduled checks. It checks the active account after refresh and about every 30 minutes when idle. Choose **Check Now** to check the active account between scheduled checks. Open **Downloads** to review results or retry interrupted jobs.

![Automation settings for purchases, Plus, missing conversions, hours and free space.](images/settings-automation.png)

## Storage

Choose **Find identical audio files by checksum** to include duplicate audio in a scan. **Include abandoned partial downloads** shows unfinished files. **Include abandoned downloads and conversion sources** shows audio left in temporary download folders. **Include original audio from metadata edits** shows the recovery copies saved when you change audio tags. Both options are off by default.

Set **Minimum age of temporary and recovery files** in days. The default is 30 days. The age limit applies to temporary files and recovery copies. Duplicate conversions are checked separately.

Choose **Review Storage and Clean Up…** to check file sizes and select eligible files. [Review cleanup and recovery](help-06-files.md).

![Storage settings with options for duplicates, partial downloads, conversion sources and original audio.](images/settings-storage.png)

## Jobs

![Jobs settings for transfer limits, progress, and logging.](images/settings-jobs.png)

| Setting | What it does |
| --- | --- |
| Simultaneous downloads | Sets how many downloads can run at once, from 1 through 12. The default is 3. |
| Simultaneous conversions | Sets how many conversions can run at once, from 1 through 12. The default is 2. |
| Request timeout | Limits how long DownAudible waits for a request, from 0 through 600 seconds. The default is 45 seconds. Enter 0 to turn off the timeout. |
| Bandwidth per download (kbps) | Caps each running download’s bandwidth. **Unlimited** is the default. Choose a preset or **Custom** and enter **Custom bandwidth (kbps)**. |
| Daily download limit | **Off** by default. Choose **All titles** or **Audible Plus only** to limit downloads by book count or audio data over a rolling 24 hours. |
| Continue after a job fails | Lets other jobs run after a failure. On by default. Turn it off to stop waiting jobs after an error. |
| Show detailed transfer progress | Shows progress for active transfers and the queue. On by default. |
| Log | **Off** is the default. Choose **Errors only** to record failures or **Transfer results** to record outcomes. |
| Log file | Shows the log location when logging is on. Use **Choose…** to set a location or **Use Default Location** to return to `~/Library/Application Support/DownAudible/Transfers.log`. |

See [Downloads and Recovery](help-07-transfers.md) for queue controls.

## Notifications

![Notifications settings with macOS permission status, transfer events, and delivery controls.](images/settings-notifications.png)

| Setting | What it does |
| --- | --- |
| Permission | Shows whether DownAudible can post macOS notifications. Opening the pane checks the current permission without prompting. |
| Notification Center | Shows whether macOS displays DownAudible notifications in Notification Center. |
| Banners and Alerts | Shows whether macOS lets DownAudible display banners or alerts. |
| Enable Notifications | Asks macOS to allow notifications for DownAudible. |
| Open Notification Settings | Opens Notifications in macOS System Settings. The status updates when you return to DownAudible. |
| Send Test Notification | Posts a silent test when Notification Center delivery is available. |
| Transfer Events | Select **Download Completed**, **Conversion Completed**, **Download Failed**, **Conversion Failed**, **Book Finished**, or **Queue Finished**. Each row shows the event name and its current delivery mode. |
| Delivery | **Off** is the default. Choose **Notification Only** for a silent macOS notification, **Sound Only** for a sound, or **Both**. macOS controls whether alerts appear in Notification Center or as banners. **Book Finished** and **Queue Finished** offer **Off** and **Sound Only**. |
| Sound | Shows built-in chimes and macOS sounds together. Focus the list and use Up or Down Arrow to select and preview a sound. **Soft Bell** is the initial selection. |
| Choose Sound File… | Imports and previews an audio file. The file appears under **Custom Sound** in the list. Use the same button to replace it. The current sound stays selected until the new file is ready. |
| Play Sound | Plays the selected sound again. |

**Book Finished** plays once as each book finishes, including jobs that finish with a warning. DownAudible groups each outcome into one alert when an active queue or retry finishes. Click a transfer notification to go to its jobs in **Downloads**. If enabled, **Queue Finished** plays after the outcome sounds, including for retries that only send saved audio to Books. Cancelled queues and restored history are quiet.

## Audiobookshelf

| Setting | What it does |
| --- | --- |
| Server URL and API token | Connect to your Audiobookshelf server. DownAudible saves the token in Keychain. Choose **Forget Saved Token** to disconnect. |
| Conversion to upload | Select the complete audio copy to send when there are multiple conversions. |
| Book library and Server folder | Choose where DownAudible sends your audio files. |
| Upload new downloads automatically | Adds newly saved playable audio to the upload queue. Off by default. |
| Include companion PDFs | Sends a saved companion PDF with the audio when available. Off by default. |

See [Audiobookshelf](help-14-audiobookshelf.md) for connecting a server, uploading saved books and retrying failed uploads.
