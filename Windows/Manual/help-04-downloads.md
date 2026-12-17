# Downloading Books

## Choose books and files

In **Library**, select one or more books. Choose **Download Selected** to use your saved options. When several books are selected, confirm the count first. Choose **Download Selected As…** to review the options. **Download Entire Library** covers the loaded library, including books outside the current search. **Download Visible Results…** includes only the titles shown by the current search and filters. Confirm the count to use your saved options, or choose **Download Entire Library As…** to review the options first.

**Download Missing** rechecks saved and matched files for eligible titles whose audio is unsaved, incomplete, or missing. It requests audio even when your saved options only include companion files. **Download Missing As…** opens the options with **Download audio** checked.

Check **Ignore Downloads** in a book’s context menu to skip it in new audio downloads. Clear the check mark or use **Include** in the **Ignored Titles** view to restore eligibility. Hidden titles remain eligible for library-wide downloads. See [Hide titles or ignore their downloads](help-03-library.md#hide-titles-or-ignore-their-downloads).

![Download As showing Apply Preset, file and destination options, example paths, and Use as download defaults.](images/download-options.png)

Use **Apply Preset** to choose **M4B only**, **Original + M4B**, or **MP3 by chapter**. These presets change the audio options and keep your companion-file selections. Use **Manage Presets > Save as Preset…** to keep your own choices. Choose **Rename Preset…** to change the name or **Remove Preset** to delete a preset you saved.

![Manage Presets menu showing Save as Preset, Rename Preset, Remove Preset, and Restore Defaults.](images/download-manage-presets-menu.png)

Choose **Manage Presets > Restore Defaults…**, then **Restore Defaults** to reset the current and future audio, companion-file, and conversion options. The defaults save original Audible audio with automatic conversion off. Your named presets, destination, and folder template stay in place.

![Restore Download Defaults confirmation with Cancel and Restore Defaults buttons.](images/download-restore-defaults.png)

Choose any combination of audio, available PDFs, cover images, chapter JSON and annotation JSON. For companion files only, clear **Download audio**. Select **Convert to M4B** or the option for your current output format to convert the audio, then use **Output format** and **Chapters** to choose what to save. With conversion on, **Keep the original after conversion** saves the Audible audio alongside the converted copy. **Open after saving** can open the first original audio file or the first converted file in the Windows app associated with that format.

Choose **Audiobooks > Download > Download Missing PDFs…** to find titles in the current account view with a PDF available and no complete PDF recorded in the selected archive. Confirm **Download PDFs** to queue only the missing companion PDFs. This also checks titles with saved audio. The audio stays in place.

Use **Save to** and **Folder template** to choose where the files go. **Example paths** shows where DownAudible expects to save the first title. Select **Use as download defaults** before choosing **Download** to save the displayed options, destination, and folder template for future downloads. Leave it clear to use the options for the current batch.

## Format and quality

Open **File > Settings… > Downloads** to choose defaults and the format requested from Audible.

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

- [Converting Audio](help-05-conversion.md)
- [Naming and Folders](help-06-files.md)
- [Settings Reference](help-12-settings.md)

## Support DownAudible

If you like DownAudible and you’d like to support my work, you can [make a donation](https://www.paypal.com/donate/?hosted_button_id=WMLX4PLED9PRE). There’s no pressure or hard sell. DownAudible is and always will be free.
