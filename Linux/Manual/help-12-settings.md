# Settings Reference

## General

**App language** defaults to **Follow system language**. DownAudible uses the first supported language in your system preferences, or English (US) if none match. You can choose English (US), English (UK), Français, Español, Deutsch, Italiano, Português (Brasil), Português (Portugal), 日本語, Nederlands, Polski, Svenska, Dansk or Norsk bokmål. Choose **OK** in Settings or **Continue** in setup to save your choice.

Quit and reopen DownAudible to change languages. If it keeps running in the background, choose **Quit DownAudible** from its system tray icon. Your choice applies across accounts and libraries. It does not change your Audible marketplace, book language or filenames. The manual and screenshots are in English.

Choose **View Releases…** to see available versions on GitHub. See [Getting Started](help-01-getting-started.md) for update instructions.

![General settings with App language, startup, tray, speech, cache and reset controls.](images/settings-general.png)

**Start DownAudible at login** opens the app when you sign in to your desktop. If your desktop has a compatible system tray, **Start in the system tray without opening a window** hides the window at login. **Keep running in the system tray on close or Exit** leaves transfers and scheduled checks running. If the tray is unavailable, the app opens in a window.

Launch DownAudible again to bring the window back. The tray menu shows the current status and offers **Open DownAudible**, **DownAudible Settings…** and **Quit DownAudible**.

Use **Speak transfer progress** to hear progress announcements and choose the interval in seconds. **Clear Cache…** removes saved file checksums, file identities and dismissed scans. Dismissed files can appear again.

**Show Tooltips** displays descriptions when you point to controls. **Reset Confirmations** asks again before hiding a book or ignoring its downloads.

## Notifications

Choose the events you want to hear or see, including automatic transfers. **Send Test Notification** checks whether your desktop can show notifications. If you don’t see a notification, check your desktop’s notification settings.

![Desktop notifications with a test button and delivery and sound choices for each event.](images/settings-notifications.png)

| Transfer event | When it applies |
| --- | --- |
| **Download Completed** and **Conversion Completed** | Successful jobs of each type. |
| **Download Failed** and **Conversion Failed** | Jobs that need attention. Open **Downloads** to read the error. |
| **Book Finished** | Choose **Sound Only** to hear one sound as each book finishes, including jobs that finish with a warning. The default is **Off**. |
| **Queue Finished** | A single sound when the queue finishes. Choose **Off** for silence. |

For each download or conversion event, select **Off**, **Notification Only**, **Sound Only** or **Both**. The app groups notices at the end of a batch. Select a notification to open the corresponding batch. Automatic transfers use the same choices.

Choose a sound to hear a preview. Select **Custom Sound** and then **Choose Audio…** to import a WAV, AIFF, M4A, MP3, AAC or FLAC file. DownAudible keeps its own copy. You can choose a different sound for each event.

[Downloads and Recovery](help-07-transfers.md)
