# Getting Started

## Install DownAudible

Open a terminal in your DownAudible source folder. Follow the dependency list in **Linux/BUILD.md** and run `Linux/downaudible --setup` once. Start the app with `Linux/downaudible`. Keep the source folder in place if you enable startup at login.

Use a desktop session with a Secret Service keyring. Unlock it when asked so DownAudible can save and reuse your sign-in. To try the app without an account, run `Linux/downaudible --demo` for a temporary library with sample books.

## Set up DownAudible

When you first run `Linux/downaudible`, choose **Continue**. The wizard uses the same pages as **File > Settings…**. To go directly to the finish page, choose **Skip Setup**. On a settings page, **Skip Configuration** keeps your choices and takes you to the finish. **Back** returns to the previous page.

![Setup welcome showing Skip Setup and Continue.](images/setup-welcome.png)

On **General**, use **App language** to follow your desktop language or choose a language. Choose **Continue**, then quit and reopen the app to apply a language change. If you turn on **Start DownAudible at login**, the app creates a desktop startup entry. Turn this off before moving the source folder and enable it again from its new location.

![General page with the language, View Releases, login, tray and speech controls.](images/setup-general.png)

On **Accounts**, choose **Add Account…** to sign in or **Import Account…** to use an existing registration. Keep the keyring unlocked when saving the account. You can continue without signing in to convert local audio. See [Accounts and Sign-In](help-02-accounts.md).

![Accounts setup step with Manage Audible Accounts, Add Account, and Import Account above the navigation buttons.](images/setup-accounts.png)

On **Library**, leave the date fields blank to include purchases from any date. Choose whether to refresh automatically. When you work offline, you can browse the last saved catalogue.

![Library setup with podcast, date range and refresh options.](images/setup-library.png)

On **Downloads**, leave **Audible source format** on **Auto** to compare available formats. Choose **Set Default Preset** for your usual combination of audio, conversions and companion files. Use **Manage Presets** to [save your own choices](help-04-downloads.md).

![Downloads setup showing the default preset and the files to save.](images/setup-downloads.png)

On **Conversion**, choose an output your player accepts. Use **Add Conversion** for another copy, such as MP3 chapters alongside an M4B.

![Conversion setup showing output formats and chapter choices.](images/setup-conversion.png)

On **Files**, choose **Save to**. The default is `~/Documents/Audiobooks`. Check that you can write to the folder. If you use a removable drive, mount it before starting a transfer. To include books you already have, load an account and [review matches](help-06-files.md) with **Re-scan Files for Changes**.

Under **Files > Convert Files**, you can turn on **Save output beside the source file** or **Keep the source filename** independently. To hear a sound after each book, set **Book Finished** to **Sound Only** in **Notifications**. All three options are off by default.

![Files setup with a sample destination, folder template and naming options.](images/setup-files.png)

On **Jobs**, choose how many downloads and conversions can run at once. **Bandwidth per download** limits each download separately. Leave it at zero for unlimited bandwidth.

![Jobs setup with simultaneous transfer limits and download pacing.](images/setup-jobs.png)

Review **Notifications**, **Audiobookshelf**, **Automation** and **Storage**. Choose **Open DownAudible** or **View DownAudible Help** to finish. To come back, choose **Help > Set Up DownAudible…**. See the [Settings Reference](help-12-settings.md) for all the options, including **Restore All Settings…**.

![Setup finish page with View DownAudible Help and Open DownAudible.](images/setup-finish.png)

## Software updates

Choose **Help > About DownAudible** to check your installed version. Choose **Help > View Releases…** or **View Releases…** on the General page to see available versions on GitHub.

1. Let transfers finish. If the app stays in the tray, choose **Quit DownAudible** from its icon.
2. Update your source folder. In a terminal at the top of that folder, run `Linux/downaudible --setup` as your desktop user. Keep the terminal open while it builds the media tools.
3. Start `Linux/downaudible` and check the version again. Your profile stays in `~/.local/share/downaudible` by default. If you clear the helper and tools from `~/.cache/downaudible`, run setup again before launching.
