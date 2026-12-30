# Getting Started

DownAudible lets you save and organise audiobooks from your Audible library. You can also convert local files without connecting an account when the source audio can be read directly.

## Install DownAudible

Open the installer, choose the language for the installation wizard and select **OK**. This choice also applies to the uninstaller. DownAudible has its own language setting.

![Installer Language dialog with the language list and OK button.](images/installer-language.png)

Choose **Next**. Keep the suggested folder for your Windows account, or choose **Browse…** and pick a new or empty folder. If you are updating DownAudible, Setup uses the current installation folder.

![Choose Install Location with a custom Destination Folder and a Browse button.](images/installer-folder.png)

On **Shortcuts**, select **Create a desktop shortcut** if you want one. Setup always adds DownAudible to Start. Choose **Install**.

![Shortcuts page with Create a desktop shortcut checked above the Install button.](images/installer-shortcuts.png)

On the last page, select **Launch DownAudible** or **Open DownAudible Help** if you want either to open when you choose **Finish**. **DownAudible on GitHub** opens the project’s repository in your browser.

![Finish page with Launch DownAudible and Open DownAudible Help checkboxes and the DownAudible on GitHub link.](images/installer-finish.png)

If you downloaded the portable ZIP, extract the entire folder and open **DownAudible.exe** inside it.

## Set up DownAudible

1. Open **DownAudible**.
2. Choose **Continue** in setup. The pages use the same controls as **File > Settings…**. On **General**, use **App language** to follow the system language or choose another language. Quit and reopen DownAudible to apply your choice.
3. On **Accounts**, choose **Add Account…** to connect Audible, or **Import Account…** to bring in an existing account. See [Accounts and Sign-In](help-02-accounts.md).
4. On **Files**, choose your archive folder. Review **Downloads**, **Conversion**, **Jobs**, **Notifications** and **Audiobookshelf** as needed.
5. Choose **Open DownAudible** or **View DownAudible Help**.

![Setup welcome showing Skip Setup and Continue.](images/setup-welcome.png)

![Accounts setup step with Manage Audible Accounts, Add Account, and Import Account above the navigation buttons.](images/setup-accounts.png)

Choose **Skip Setup** to go to the final page with the default settings. From a settings page, **Skip Configuration** keeps your choices and goes to the final page. **Back** returns to the last page you visited. To return to the wizard later, choose **Help > Set Up DownAudible…**.

![Setup finish page with View DownAudible Help and Open DownAudible.](images/setup-finish.png)

Use **General** to start at login or keep DownAudible running in the background. **Restore All Settings…** asks for confirmation before removing custom presets and resetting preferences. Your accounts, books and library location stay in place. Choose **Automation** to schedule new downloads and missing conversions. **Storage** controls which files appear for cleanup. [Review the settings](help-12-settings.md).

In **Library**, choose whether to refresh automatically. **Downloads** uses **Auto** for the Audible source. Choose **Set Default Preset** for your usual downloads, or use **Manage Presets** to [save your own choices](help-04-downloads.md). Use **Add Conversion** in **Conversion** to make another copy of each book. In **Files**, choose **Save to** and whether to **Keep library data with audiobooks**. If you already have audiobooks there, select a loaded account and choose [Re-scan Files for Changes](help-06-files.md) to review matches. You can change these choices in Settings.

Under **Files > Convert Files**, you can turn on **Save output beside the source file** or **Keep the source filename** independently. To hear a sound after each book, set **Book Finished** to **Sound Only** in **Notifications**. All three options are off by default.

## Your first download

Open **Library** with **Ctrl+1**. If you have no account connected, choose **Sign In…** or **Import Account…**. Select your account and choose **Refresh Library**.

![Signed-out Library with Sign In and Import Account.](images/library-signed-out.png)

Select one book. To find a particular title, press **Ctrl+F**, enter part of the title and move to the list.

![Library with sample books, search, sorting, filters, and download controls.](images/library.png)

Choose **Audiobooks > Download > Download Selected As…** or press **Ctrl+Alt+D**. Use **Download Selected** on subsequent downloads to start with your saved options.

![Download menu with commands for selected books, visible results, missing files and the whole library.](images/download-menu.png)

Leave **Download audio** selected. To make a playable copy, choose **Apply Preset** and a format your player accepts. Check **Save to** and the example paths before choosing **Download**. The default destination is the **Audiobooks** folder in Documents.

![Download As showing one M4B, MP3 chapters, the conversion to upload, both example paths and Apply Defaults.](images/download-options.png)

Press **Ctrl+2** to follow the job in **Downloads**. Select the completed row and open **Download Actions**. Choose **Show Output in File Explorer** to find the files or **Open in Player** to play the converted book.

![Download Actions for a completed job with Show Output in File Explorer and Open in Player available.](images/transfer-output-menu.png)

## The workspaces

| Workspace | Use it to |
| --- | --- |
| **Library** | Browse, search, manage and download Audible books. |
| **Convert Files** | Queue local audio for conversion and open the book editor. |
| **Downloads** | Follow active jobs, see earlier batches and resume incomplete work. |

Choose a workspace in the sidebar or open it from **View**. **Show Sidebar** and **Show Status Bar** control which parts of the main window are shown.

![View menu with the three workspaces, library commands, Show Sidebar and Show Status Bar.](images/view-menu.png)

## Software updates

Choose **Help > Check for Updates…** to look for a newer Windows release. In a signed installation with a trusted publisher, choose **Download and Install** to verify the installer, finish any active transfers, and reopen DownAudible after installation. In a portable copy or an experimental unsigned build, choose **Open Release Page** to download the update.

![A sample Windows update with Download and Install and Later buttons.](images/update-available.png)

After setup, DownAudible asks whether to check for updates automatically the next time you open it. Choose **Check Automatically** or **Don’t Check**. If you also turn on **Install updates automatically** in a signed installation, DownAudible downloads verified updates and installs them when you exit with the transfer queue idle. Review your update preferences in [Settings Reference](help-12-settings.md).

![The automatic update prompt with Check Automatically and Don’t Check buttons.](images/update-choice.png)

## Help and keyboard navigation

Press **F1** or choose **Help > DownAudible Help**. The manual opens in your browser from files installed with the app. Use **Tab** to reach controls, the arrow keys to move in lists, and **Shift+F10** for the contextual menu where available.

The **Help** menu also opens [Widevine Stereo](help-13-widevine.md) and [Audiobookshelf](help-14-audiobookshelf.md) directly.

| Command | Shortcut |
| --- | --- |
| Settings | Ctrl+Comma |
| Library | Ctrl+1 |
| Downloads | Ctrl+2 |
| Convert Files | Ctrl+3 |
| Download Selected As… | Ctrl+Alt+D |
| DownAudible Help | F1 |

[See all keyboard shortcuts](help-10-keyboard-shortcuts.md)

## Support DownAudible

If you like DownAudible and you’d like to support my work, you can [make a donation](https://www.paypal.com/donate/?hosted_button_id=WMLX4PLED9PRE). There’s no pressure or hard sell. DownAudible is and always will be free.
