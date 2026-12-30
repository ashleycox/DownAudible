# Naming and Folders

## Destination

![The Save to row with the current folder and Choose button.](images/files-destination.png)

Choose **Settings > Files > Save to** to set the destination. If DownAudible knows about files there, changing folders offers **Move Files**, **Use for New Files Only** or **Cancel**. Check the file count and space needed. A move keeps the folder layout and checks the copies before removing managed originals. Linked files stay where they are. For new files only, keep the old drive connected to use existing books.

If the **Save to** folder already contains audiobooks, choose **Re-scan Files for Changes** below the folder name. DownAudible checks saved files and looks for unrecognised audio. Review the suggested matches before you copy, move or link any files. You can run the same scan from the **File** menu.

To use books from another folder, choose **File > Import Audiobooks from Folder…**. [Review matches](help-03-library.md)

![Files settings with Re-scan Files for Changes below Save to.](images/settings-files.png)

## Keep the library with your audiobooks

Turn on **Keep library data with audiobooks** to store the catalogue and relative file records in **DownAudible Library** inside the destination. Keep that folder together with the audio. Sign-ins, access credentials and transfer queues stay on this computer. Turn the option off to store library data locally.

If a saved file path is unsafe, DownAudible opens the library with the other copies and companion files. It skips a multipart copy if any part has an unsafe path. When the library is writable, DownAudible keeps a backup in **DownAudible Library** before saving the repaired catalogue. Your audio files stay in place.

## Choose a library

Hold **Shift** when opening DownAudible or choose **File > Choose Library…**. Choose **Open Library…** and select the folder containing **DownAudible Library**. Choose **Create Library…** for a separate library or **Open Local Library** if you have a library stored on this computer. You can browse saved titles on a different computer before connecting an Audible account.

If the saved library is unavailable, reconnect the drive and choose **Retry**. Use **Locate…** if the same library has moved, or **Choose Library…** to open another one. Close the library on other computers before changing it. Finish transfers and uploads before moving the files.

## Verify and repair the archive

Choose **Audiobooks > Library > Verify and Repair Archive…** or use the same command in **Library Actions**. DownAudible checks the current account’s archive destination and matched audio for a complete copy of each book. It decodes MP3, M4A, and M4B audio to check playback. For protected Audible files, it checks the file structure and any recorded size. Choose **Cancel** to stop the check.

The report lists titles with missing, incomplete, or unreadable audio. Select titles in the report or choose **Select All Repairable**. Choose **Repair Selected** or **Repair … Titles** to add just those titles to **Downloads**. Repair resumes valid partial audio when possible and uses your current audio download and conversion settings. DownAudible saves replacement audio alongside existing files. If Audible no longer offers a title for download, the report shows it as unavailable.

Use [Repair from a backup](#repair-from-a-backup) to restore checked files from a local second copy.

![Verify and Repair Archive reports missing or incomplete audio for three of six demo titles and offers Repair Selected.](images/archive-verification.png)

## Open an archive on another computer

DownAudible skips copies and companion files with unsafe paths when you open an archive or repair from a backup. Opening the archive leaves the index unchanged. If you export again, DownAudible saves the original index beside the repaired one.

1. Choose **Audiobooks > Library > Export Archive Index…** or use the same command in **Library Actions**. Select **Include Checksums** to record a SHA-256 checksum for each file being indexed. This reads each file and helps identify changes that leave its size unchanged. Choose **Skip Checksums** to record file sizes alone.
2. Copy the whole archive folder, including `DownAudible Archive.json`, to the other computer or an external drive. Keep the files in their relative locations. Export again after adding books or changing files. Each export adds or updates records for the selected account in the same index. Paths in the index use names supported on both macOS and Windows.
3. On either platform, choose **Open Archive…** and select the folder with the index. Select a title to see its indexed files. **Open Audio** sends the first file of a complete M4B, M4A or MP3 copy to the default player. For a multipart book, play the rest of its files in the listed order.
4. To use the folder as the download destination and link saved files to a signed-in account, choose **Use With Library…**. DownAudible checks complete audio copies and companion files for the account’s marketplace before linking them.

![Open Archive shows the indexed audiobooks, paths for the selected title, and actions to open audio or use the archive with the Library.](images/archive-open.png)

## Repair from a backup

1. In **Settings > Files**, set the destination to the archive you want to repair. Keep the separate backup folder and its `DownAudible Archive.json` available.
2. Choose **Audiobooks > Library > Repair from Backup…** and select the backup folder. The preview compares backup and destination files and shows which files can be copied or need a valid backup copy. DownAudible checks backup file sizes and any recorded checksums.
3. Choose **Restore Files** to copy the files in the preview. If an existing file differs from the backup, DownAudible keeps it beside the restored file with a suffix such as `.damaged-1`.

## Copy to a device or drive

1. Select one or more books in the Library. Open the selection’s context menu and choose **Copy to Device or Drive…**. To choose a particular M4B, M4A or MP3 copy, open **Manage Book Files…**, select that copy and use the same command.
2. Choose a folder on your computer, player, USB drive, or SD card. DownAudible prepares author and title folders and numbers files in multipart books to preserve their order.
3. Review the preview and choose **Copy Files**. Identical destination files are reused. If a different file occupies one of a book’s paths, DownAudible skips that book. Run the same copy again to finish an interrupted transfer.

![Copy to Device or Drive previews the ordered audio paths before copying them to the destination.](images/archive-copy-preview.png)

## Reorganise existing files

Set the new naming rules in **Files** and choose **File > Reorganise Library…**. Review the proposed source and destination paths. Linked files and conflicts stay in place. When a filename needs a chapter title, DownAudible keeps the existing chapter filename and applies the new folder rules. Allow enough free space for the new copies. Choose **Move Files** to copy and verify the files before the old copies go to the Trash.

Choose **File > Undo Reorganisation…** to preview reversing the latest move on this computer. Check for conflicts and make sure the files have not changed since the move.

If DownAudible closes during a move, cleanup or metadata edit, reconnect the library drive and open the same library on this computer. DownAudible checks the saved catalogue before it restores or finishes the file changes. If a file has changed again, keep both copies and review the path in the message.

## Review storage and clean up

Open **File > Storage and Cleanup…**. Review space by format, free space and unmatched audio. Use **File > Re-scan Files for Changes** to match files added outside the app.

Wait for transfers and uploads to finish. Select the temporary files, original audio from metadata edits or duplicate conversions you want to remove. Removing staged audio can make a download start again. Removing an original tag backup discards the copy from before the edit.

For each duplicate, check the copy marked **Keep**. DownAudible requires a complete, managed copy for the same account, book, format and conversion settings. Choose **Review Cleanup…** and confirm to move the selected files to the Trash. A removed partial file must download again. Unmatched audio, linked files and protected copies stay in place. Change the scan options in [Storage settings](help-12-settings.md).

## Templates

Use a slash to start another folder. With the default template `{format}/{author}/{title}`, an AAX and its M4B copy go into separate folders.

`aax/Me/My Great Book/My Great Book.aax`  
`m4b/Me/My Great Book/My Great Book.m4b`

Tokens in braces are replaced with information about the book or file. For example, `{format}` becomes `aax`, `aaxc`, `m4b`, or another actual format, and `{asin}` is Audible’s book identifier. Use `{author}` and `{title}` to arrange an archive for browsing.

Use `{title}`, `{subtitle}`, `{author}`, `{authors}`, `{narrator}`, `{narrators}`, `{series}`, `{seriesNumber}`, `{publisher}`, `{year}`, `{language}`, `{asin}`, and `{format}` for book and format details. The chapter tokens `{chapter}` and `{chapterNumber}` apply to the separate chapter files. Use `{partNumber}` for a multipart original. A field may be blank if the book lacks that detail. The preview shows the result for a sample title. Click **Restore Default Template** to return the folder template to `{format}/{author}/{title}`.

Use `{?field|text}` to include text only when that field has a value. For example, `{?series|{series} - }{title}` includes the series and the dash when the book belongs to a series. A template such as `{author}/{?series|{series}}/{title}` skips the series folder when the series is blank. A segment can contain tokens and literal text. Keep each segment within one folder component and outside other conditional segments.

![Files settings showing Folder template and Restore Default Template.](images/files-template.png)

![Template preview showing the example path and available tokens.](images/files-template-preview.png)

## Filename rules

For local audio, open **Settings > Files** and look under **Convert Files**. **Save output beside the source file** skips the folder template. **Keep the source filename** skips the filename templates, spacing, letter case and ASCII settings for the filename. DownAudible still replaces unsafe characters, limits the length and chooses an unused name. See [Use the source folder or filename](help-05-conversion.md#use-the-source-folder-or-filename) for examples.

DownAudible replaces characters such as `?` and `*` with hyphens in new file and folder names. It adds an underscore before reserved names such as `CON`. Existing copies with names that cannot travel between computers stay out of the shared catalogue and archive index.

Use **Filename template** to name the files themselves. Leave it blank to use **Name files by**. **Chapter filename template** controls names when conversion creates separate chapter files. Put slashes only in **Folder template**. DownAudible adds the extension from the actual file format.

Choose how to handle spaces and letter case. Leave them alone to keep the source spelling, or use hyphens, underscores, lowercase, or uppercase. **Use ASCII characters** can help with older players. The filename length limit is measured in bytes and includes the extension. **If a file is already saved** controls whether DownAudible reuses it or saves another copy.

Turn on **Keep Audible’s AAX filename** in **Settings > Files** to use the filename Audible supplies for newly saved AAX downloads. The name comes from the download response or its URL. If the name is missing, is unsafe on any supported platform, or exceeds your length limit, DownAudible uses your filename rules. When a name is already taken, DownAudible adds a suffix to save the new file. The folder template still determines where the AAX goes. Converted audio uses your filename rules.

![Files settings showing filename templates and rules for spaces, letter case, and character limits.](images/files-naming.png)

## Apple Books

Choose **Settings > Downloads > Apple Books** to send newly saved files to the Books app after a transfer. Select **Original Audible file** or **M4B**. For M4B, enable conversion and select M4B in **Settings > Conversion**. Books may ask you to authorise an original Audible file. Check the transfer result if Books cannot open it.

![Apple Books section in Downloads settings with the Add after saving menu.](images/apple-books.png)

## Related chapters

[Downloading Books](help-04-downloads.md)

[Converting Audio](help-05-conversion.md)

[Downloads and Recovery](help-07-transfers.md)

## Keyboard Shortcuts

| Command | Shortcut |
| --- | --- |
| Settings… | Command–Comma |
| Choose a destination folder in Files settings | Control–Shift–Y |
| Restore Default Template | Control–Shift–D |
| Show Output in Finder from Downloads | Control–Shift–F |
| Add to Apple Books from Downloads | Control–Shift–B |

[See all keyboard shortcuts](help-10-keyboard-shortcuts.md)

---

## Support DownAudible

If you like DownAudible, a donation is one way to support my work. There’s no pressure or hard sell. DownAudible is and always will be free.

[Make a donation](https://www.paypal.com/donate/?hosted_button_id=WMLX4PLED9PRE)
