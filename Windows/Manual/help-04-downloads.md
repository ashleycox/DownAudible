# Downloading Books

## Choose books and files

In **Library**, select one or more books. Choose **Download Selected** to use your saved options. When several books are selected, confirm the count first. Choose **Download Selected As…** to review the options. **Download Entire Library** covers the loaded library, including books outside the current search. **Download Visible Results…** includes only the titles shown by the current search and filters. Confirm the count to use your saved options, or choose **Download Entire Library As…** to review the options first.

![Download menu with commands for selected books, visible results, missing files and the whole library.](images/download-menu.png)

**Download Missing** rechecks saved and matched files for eligible titles whose audio is unsaved, incomplete, or missing. It requests audio even when your saved options only include companion files. **Download Missing As…** opens the options with **Download audio** checked.

Check **Ignore Downloads** in a book’s context menu to skip it in new audio downloads. Clear the check mark or use **Include** in the **Ignored Titles** view to restore eligibility. Hidden titles remain eligible for library-wide downloads. See [Hide titles or ignore their downloads](help-03-library.md#hide-titles-or-ignore-their-downloads).

![Download As showing one M4B, MP3 chapters, the conversion to upload, both example paths and Apply Defaults.](images/download-options.png)

In **Download As…**, choose **Apply Preset** to use a preset for this batch. **Apply Defaults** puts back your current download options, conversions, destination and folder template. It leaves your saved settings and presets intact.

To return to the original app settings, choose **Manage Presets > Restore Defaults…**, then **Restore Defaults**. This resets audio, companion files and conversions for this batch and future downloads. The defaults save original Audible audio with automatic conversion off. Your named presets, destination, and folder template stay in place.

![Restore Download Defaults confirmation with Cancel and Restore Defaults buttons.](images/download-restore-defaults.png)

Choose any combination of audio, available PDFs, cover images, chapter JSON and annotation JSON. For companion files only, clear **Download audio**. Select **Convert to M4B** or the option for your current output format to convert the audio, then use **Output format** and **Chapters** to choose what to save. When the preset makes several copies, **Conversions** lists them all. Choose **Conversion Options…** to change the list. With conversion on, **Keep the original after conversion** saves the Audible audio alongside the converted copy. **Open after saving** can open the first original audio file or the first converted file in the app associated with that format.

![Companion PDF, cover image, chapter JSON and annotation JSON options.](images/download-extras.png)

Choose **Audiobooks > Download > Download Missing PDFs…** to find titles in the current account view with a PDF available and no complete PDF recorded in the selected archive. Confirm **Download PDFs** to queue only the missing companion PDFs. This also checks titles with saved audio. The audio stays in place.

Use **Save to** and **Folder template** to choose where the files go. **Example paths** shows where DownAudible expects to save the first title. Select **Use as download defaults** before choosing **Download** to save the displayed options, destination, and folder template for future downloads. Leave it clear to use the options for the current batch.

## Save and reuse download presets

In **Settings > Downloads**, choose **Set Default Preset** to use a preset for future downloads. Choose **M4B only**, **Original + M4B**, **MP3 by chapter** or **M4B + MP3 by chapter**. These built-in presets keep your companion file choices. You can also choose a preset you saved.

To make your own preset for two players, follow these steps.

1. In **Downloads**, choose **Set Default Preset > M4B + MP3 by chapter**. Select the companion files you want to save.
2. In **Conversion**, select each output to change its name, audio quality or chapter layout. Use **Add Conversion** for another copy.
3. In **Audiobookshelf**, choose **Conversion to upload**. For example, send the M4B to your server and keep the MP3 chapters for your player.
4. Return to **Downloads** and choose **Manage Presets > Save as Preset…**. Enter a unique name and choose **OK**.
5. Choose the saved name under **Set Default Preset**. Choose **OK** to save your changes. **Cancel** discards the changes you made in Settings.

You can also save a preset from **Download As…**. Presets include all conversions and the Audiobookshelf choice. Your destination, folder template and Audible source settings stay separate.

![Manage Presets menu showing Save as Preset, Edit Preset, Rename Preset, Remove Preset and Restore Defaults.](images/download-manage-presets-menu.png)

Choose **Manage Presets > Edit Preset…** and the preset name. Select an output under **Conversions** to edit it. Use **Add Conversion** or **Remove Conversion** to change the list. Choose **Conversion to upload** for Audiobookshelf. Choose **Save** when you finish. Editing the default preset also changes future downloads. Editing another preset leaves your defaults alone.

![Edit Preset showing one M4B, separate MP3 chapters and the choice of conversion to upload.](images/download-preset-editor.png)

Use **Rename Preset…** to change a name or **Remove Preset** to delete a saved preset. Removing a default preset keeps its settings and your files. If you change settings directly, **Custom settings** appears when they differ from the preset. Choose the preset again to reapply it.

## Format and quality

Open **File > Settings… > Downloads** to choose defaults and the format requested from Audible.

![Audible source format, Download quality and Prefer whole-book downloads.](images/download-format.png)

| Setting | Choices |
| --- | --- |
| **Audible source format** | **Auto** is the default. It compares available formats for each book at your chosen download quality. When the quality figures are comparable, it prefers the higher rate. Otherwise it tries enabled Widevine stereo, AAX and AAXC in that order. **AAX with fallback** tries AAX and requests AAXC if needed. **AAX only** requires AAX. **AAXC** requests AAXC directly. |
| **Download quality** | **Best**, **High**, or **Normal**. The title and marketplace determine the files Audible can supply. |
| **Prefer whole-book downloads** | Request a single file before trying parts. Turn it off to prefer individual parts for titles that Audible lists as multipart. |
| **Chapter file layout** | Save nested chapters or a flat list when saving chapter JSON. |
| **Cover sizes** | Check one or more sizes. **Use Largest Available** clears the choices and uses Audible’s largest available cover. |

![Downloads settings showing Convert downloads to M4B, Audible source format, and the companion file and quality choices.](images/settings-downloads.png)

With **AAX with fallback**, you can also enable [Widevine Stereo](help-13-widevine.md) for a compatible Android Audible sign-in. Available quality depends on what Audible supplies for the title and account.

## Continue an interrupted download

In **Downloads**, choose **Retry Incomplete** to resume eligible partial audio. DownAudible resumes when Audible confirms that the source matches the partial file. Use **Restart Incomplete Downloads…** to discard partial audio and start at the beginning. See [Downloads and Recovery](help-07-transfers.md) for retry and recovery controls.

To restart a title from **Library**, open its contextual menu and choose **Restart Incomplete Downloads…**. The dialog keeps audio selected and uses the destination that holds the partial download. Choose **Restart** to discard the partial audio and download the title again.

![Restart dialog with Download audio selected, the original destination and the Restart button.](images/download-restart.png)

## Back up new titles

Choose **Audiobooks > Download > Download New Titles…**. Your first refresh establishes the starting list. After another refresh, review the books that have appeared since then. The preview selects titles that are ready to download.

![Download New Titles shows sample pending books with their account and download status.](images/library-pending-backups.png)

Clear the selection for any book you want to leave for later. Choose **Download Selected** to queue the remaining selection. To stop seeing a title in the pending list, select it and choose **Dismiss Selected**. You can still find the title in Library.

To handle new purchases automatically, open [Automation](help-12-settings.md#automation). For more control over when the app checks for additions, see [Library settings](help-12-settings.md#library).

## Keyboard shortcuts

| Command | Shortcut |
| --- | --- |
| Download Selected | Ctrl+D |
| Download Selected As… | Ctrl+Alt+D |
| Download Missing | Ctrl+Shift+D |
| Follow the batch | Ctrl+2 |

## Related chapters

- [Converting Audio](help-05-conversion.md)
- [Naming and Folders](help-06-files.md)
- [Settings Reference](help-12-settings.md)

## Support DownAudible

If you like DownAudible and you’d like to support my work, you can [make a donation](https://www.paypal.com/donate/?hosted_button_id=WMLX4PLED9PRE). There’s no pressure or hard sell. DownAudible is and always will be free.
