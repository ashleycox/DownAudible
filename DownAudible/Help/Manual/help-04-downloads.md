# Downloading Books

## Choose what to save

Use **Download Selected**, **Download Missing**, or **Download Entire Library** from the toolbar’s **Download** menu or **Audiobooks > Download** to start with the saved options. Control-click a book and choose **Download** to do the same for that book.

![Library Download menu with commands for selected books, missing books and PDFs, and the entire library.](images/download-menu.png)

Choose **Download Selected As…**, **Download Missing As…**, or **Download Entire Library As…** to review what to save, choose a destination, and see example paths before starting. The contextual menu offers **Download As…** for the books you choose there.

Use **Apply Preset** to choose **M4B only**, **Original + M4B**, or **MP3 by chapter**. These presets change the audio options and keep your companion-file selections. Use **Manage Presets > Save as Preset…** to keep your own choices. Choose **Rename Preset…** to change the name or **Remove Preset** to delete a preset you saved.

![Manage Presets menu showing Save as Preset, Rename Preset, Remove Preset, and Restore Defaults.](images/download-manage-presets-menu.png)

Choose **Manage Presets > Restore Defaults…**, then **Restore Defaults** to reset the current and future audio, companion-file, and conversion options. The defaults save original Audible audio with automatic conversion off. Your named presets, destination, and folder template stay in place.

![Restore Download Defaults confirmation with Cancel and Restore Defaults buttons.](images/download-restore-defaults.png)

Choose **Download Missing PDFs…** to check the loaded library for unsaved companion PDFs in the current archive. Review the number of missing PDFs and choose **Download PDFs**. This works for books with audio you’ve already saved and keeps those audio files in place.

**Download audio** saves the audiobook. Leave it unchecked if you only want companion material. **Download companion PDFs when available** adds the PDFs Audible supplies for those books. **Save cover images as separate files** saves artwork beside the audio or other extras.

**Save chapters as JSON** keeps Audible’s chapter list in its own file. **Save annotations as JSON** saves the bookmarks, notes, and other annotations Audible makes available. Chapter JSON is separate from the chapters embedded in converted audio.

![Download sheet showing Apply Preset, file and destination options, and Use as download defaults.](images/download-options.png)

To save only converted audio from a new download, turn off **Keep the original after conversion**. To move a previously saved AAX file to Trash after a new MP3 conversion, also turn on **Move converted AAX files to Trash** in **Settings > Conversion**.

## Choose a format, quality and download layout

In **Settings > Downloads**, **Audible source format** controls which file DownAudible requests. **Auto** is the default. It compares available formats for each book at your chosen download quality. When the quality figures are comparable, it prefers the higher rate. Otherwise it tries enabled Widevine stereo, AAX and AAXC in that order.

**AAX with fallback** tries AAX, then AAXC if needed. When conversion is on, it also requests AAXC if DownAudible can’t unlock the AAX after trying to refresh the activation bytes. **AAX only** requires an AAX download and needs the account’s activation bytes for conversion. **AAXC** requests AAXC directly.

If you enable Widevine for the account, **AAX with fallback** requests Widevine stereo before trying the usual formats. See [Widevine Stereo](help-13-widevine.md) for when to use it and how to enable it.

**Prefer whole-book downloads** is on by default. DownAudible tries to download one file for the title before requesting individual parts, using the formats allowed by **Audible source format**. Turn the setting off to request individual files for titles Audible lists as multipart. DownAudible can keep those parts and combine them during conversion. Where available, cover and annotation files can also be downloaded separately.

![Downloads settings showing the source format, quality, and whole-book controls.](images/settings-downloads.png)

## Set defaults for later

Automatic conversion is off by default. To turn it on for future downloads, choose **Output format** in **Settings > Conversion**. **M4B** is the default output format. In **Settings > Downloads**, leave **Download audio** on and turn on **Convert downloads to M4B**, or the option for your chosen format. DownAudible remembers both settings.

Under **Settings > Downloads**, choose which companion files and cover sizes to save and whether chapter JSON uses a nested or flat list. Leave all cover sizes unchecked to use the largest image Audible provides. On an **As…** sheet, select **Use as download defaults** before choosing **Download** to save the displayed options, destination, and folder template for future downloads. Leave it clear to use the options for the current batch.

![Downloads settings showing companion file options and cover sizes.](images/download-extras.png)

**Download Missing** includes audio even if your saved options only include companion material. Set your default destination and folder template under **Settings > Files**.

To start a partial download from the beginning, Control-click the book and choose **Restart Incomplete Downloads…**. The restart keeps audio selected and uses the destination that holds the partial download.

![Restart Download sheet for Demo Book 4 with a locked destination and a Restart button.](images/download-restart.png)

## Back up new titles

After refreshing the library, choose **Library Actions > Library Changes… > Download New Titles…**. DownAudible remembers added titles across refreshes and app launches until they are backed up or dismissed. The first refresh with a set of library filters establishes the list used for later comparisons.

Select titles marked **Ready to download** or click **Select All Ready**, then choose **Download Selected** to queue the audio with your saved download options. DownAudible checks the archive and matched files before queuing new audio. Ignored or unavailable titles remain in the list so you can review them later.

Use **Dismiss Selected** to remove titles from the backup list and keep them in the library.

![Download New Titles listing ready, ignored, and unavailable demo books.](images/library-new-titles.png)

## Related chapters

[Converting Audio](help-05-conversion.md)

[Naming and Folders](help-06-files.md)

[Downloads and Recovery](help-07-transfers.md)

## Keyboard Shortcuts

| Command | Shortcut |
| --- | --- |
| Download Selected | Command–D |
| Download Selected As… | Option–Command–D |
| Download Missing | Shift–Command–D |
| Download Missing As… | Option–Shift–Command–D |
| Download Entire Library | Shift–Command–L |
| Download Entire Library As… | Option–Shift–Command–L |
| Download or Restart from the sheet | Return |

[See all keyboard shortcuts](help-10-keyboard-shortcuts.md)

---

## Support DownAudible

If you like DownAudible, a donation is one way to support my work. There’s no pressure or hard sell. DownAudible is and always will be free.

[Make a donation](https://www.paypal.com/donate/?hosted_button_id=WMLX4PLED9PRE)
