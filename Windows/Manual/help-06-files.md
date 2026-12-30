# Naming and Folders

## Destination and matching

Choose **Settings > Files > Save to** to set the destination. If DownAudible knows about files there, changing folders offers **Move Files**, **Use for New Files Only** or **Cancel**. Check the file count and space needed. A move keeps the folder layout and checks the copies before removing managed originals. Linked files stay where they are. For new files only, keep the old drive connected to use existing books.

![Destination with Save to, Re-scan Files for Changes and Keep library data with audiobooks.](images/files-destination.png)

If the **Save to** folder already contains audiobooks, choose **Re-scan Files for Changes** below the folder name. If you edited the Files page, confirm that you want to save those settings before scanning. Other settings stay untouched. DownAudible checks saved files and looks for unrecognised audio. Review the suggested matches before you copy, move or link any files. You can run the same scan from the **File** menu.

To use books from another folder, choose **File > Import Audiobooks from Folder…**. [Review matches](help-03-library.md)

DownAudible uses available book identifiers, titles, authors and audio duration to match a folder. You can match a file manually if its tags are missing or if there are multiple candidates.

![Files settings with Re-scan Files for Changes below Save to.](images/settings-files.png)

## Keep the library with your audiobooks

Turn on **Keep library data with audiobooks** to store the catalogue and relative file records in **DownAudible Library** inside the destination. Keep that folder together with the audio. Sign-ins, access credentials and transfer queues stay on this computer. Turn the option off to store library data locally.

If a saved file path is unsafe, DownAudible opens the library with the other copies and companion files. It skips a multipart copy if any part has an unsafe path. When the library is writable, DownAudible keeps a backup in **DownAudible Library** before saving the repaired catalogue. Your audio files stay in place.

## Choose a library

Hold **Shift** when opening DownAudible or choose **File > Choose Library…**. Choose **Open Library…** and select the folder containing **DownAudible Library**. Choose **Create Library…** for a separate library or **Open Local Library** if you have a library stored on this computer. You can browse saved titles on a different computer before connecting an Audible account.

![File menu with library, archive, matching and local conversion commands.](images/file-menu.png)

If the saved library is unavailable, reconnect the drive and choose **Retry**. Use **Locate…** if the same library has moved, or **Choose Library…** to open another one. Close the library on other computers before changing it. Finish transfers and uploads before moving the files.

## Verify and repair the archive

Choose **Audiobooks > Verify and Repair Archive…**. DownAudible checks the current account’s saved audio for the destination set in **Settings > Files**. It also checks matched files and identifies partial downloads for that destination. It decodes M4B, M4A and MP3 audio to check playback. For Audible originals, it checks the file structure and the recorded size when available. Select **Cancel** to stop the check.

The report lists titles with missing, incomplete, or unreadable audio. If a saved or partial copy needs attention and Audible no longer offers that title for download, the report shows repair as **Unavailable**. Check the titles to repair. To select repairable rows using the keyboard, highlight the rows and press Space, or choose **Select All Repairable**. Choose **Repair Selected** to queue replacement audio in **Downloads**. Repair uses your saved conversion options and adds replacement audio alongside existing files.

Use [Repair from a backup](#repair-from-a-backup) to restore checked files from a local second copy.

![Archive verification report with missing audio, repair availability and the Repair Selected button.](images/archive-verification.png)

## Open an archive on another computer

DownAudible skips copies and companion files with unsafe paths when you open an archive or repair from a backup. Opening the archive leaves the index unchanged. If you export again, DownAudible saves the original index beside the repaired one.

1. Choose **Audiobooks > Export Archive Index…** or use the same command in **Library Actions**. Select **Include Checksums** to record a SHA-256 checksum for each file being indexed. This reads each file and helps identify changes that leave its size unchanged. Choose **Skip Checksums** to record file sizes alone.
2. Copy the whole archive folder, including `DownAudible Archive.json`, to the other computer or an external drive. Keep the files in their relative locations. Export again after adding books or changing files. Each export adds or updates records for the selected account in the same index. Paths in the index use names supported on macOS, Windows and Linux.
3. On the other computer, choose **Open Archive…** and select the folder with the index. Select a title to see its indexed files. **Open Audio** sends the first file of a complete M4B, M4A or MP3 copy to the default player. For a multipart book, play the rest of its files in the listed order.
4. To use the folder as the download destination and link saved files to a signed-in account, choose **Use With Library…**. DownAudible checks complete audio copies and companion files for the account’s marketplace before linking them.

![Open Archive shows the indexed audiobooks, paths for the selected title, and actions to open audio or use the archive with the Library.](images/archive-open.png)

## Repair from a backup

1. In **Settings > Files**, set the destination to the archive you want to repair. Keep the separate backup folder and its `DownAudible Archive.json` available.
2. Choose **Audiobooks > Repair from Backup…** and select the backup folder. The preview compares backup and destination files and shows which files can be copied or need a valid backup copy. DownAudible checks backup file sizes and any recorded checksums.
3. Choose **Restore Files** to copy the files in the preview. If an existing file differs from the backup, DownAudible keeps it beside the restored file with a suffix such as `.damaged-1`.

## Copy to a device or drive

1. Select one or more books in the Library. Open the selection’s context menu and choose **Copy to Device or Drive…**. To choose a particular audio copy, select it in [Manage Book Files](help-03-library.md#manage-the-files-for-a-book) and use **Copy to Device or Drive…** there.
2. Choose a destination folder on your device, drive, or computer. DownAudible uses the selected playable copy or finds a complete M4B, M4A or MP3 copy for each selected title. It prepares author and title folders and numbers files in multipart books to preserve their order.
3. Review the preview and choose **Copy Files**. Identical destination files are reused. If a different file occupies one of a book’s paths, DownAudible skips that book. Run the same copy again to finish an interrupted transfer.

![Copy to Device or Drive previews the ordered audio paths before copying them to the destination.](images/archive-copy-preview.png)

## Reorganise existing files

Set the new naming rules in **Files** and choose **File > Reorganise Library…**. Review the proposed source and destination paths. Linked files and conflicts stay in place. When a filename needs a chapter title, DownAudible keeps the existing chapter filename and applies the new folder rules. Allow enough free space for the new copies. Choose **Move Files** to copy and verify the files before the old copies go to the Recycle Bin.

Choose **File > Undo Reorganisation…** to preview reversing the latest move on this computer. Check for conflicts and make sure the files have not changed since the move.

If DownAudible closes during a move, cleanup or metadata edit, reconnect the library drive and open the same library on this computer. DownAudible checks the saved catalogue before it restores or finishes the file changes. If a file has changed again, keep both copies and review the path in the message.

## Review storage and clean up

Open **File > Storage and Cleanup…**. Review space by format, free space and unmatched audio. Use **File > Re-scan Files for Changes** to match files added outside the app.

Wait for transfers and uploads to finish. Select the temporary files, original audio from metadata edits or duplicate conversions you want to remove. Removing staged audio can make a download start again. Removing an original tag backup discards the copy from before the edit.

For each duplicate, check the copy marked **Keep**. DownAudible requires a complete, managed copy for the same account, book, format and conversion settings. Choose **Review Cleanup…** and confirm to move the selected files to the Recycle Bin. A removed partial file must download again. Unmatched audio, linked files and protected copies stay in place. Change the scan options in [Storage settings](help-12-settings.md).

## Templates

Use a backslash (`\`) in **Folder template** to start another folder. Enter one separator between folder names. The default `{format}\{author}\{title}` puts an Audible original and its converted copy in different folders. A book named *Sample Book* by *Example Author* can yield these files.

```text
aax\Example Author\Sample Book\Sample Book.aax
m4b\Example Author\Sample Book\Sample Book.m4b
```

DownAudible replaces tokens in braces with details about the book or file. You can use `{title}`, `{subtitle}`, `{author}`, `{authors}`, `{narrator}`, `{narrators}`, `{series}`, `{seriesNumber}`, `{publisher}`, `{year}`, `{language}`, `{asin}` and `{format}`. Use `{chapter}` and `{chapterNumber}` for chapter files and `{partNumber}` for a multipart download. A token can be blank when the book has no value for it.

Use `{?field|text}` to include text only when that field has a value. For example, `{?series|{series} - }{title}` includes the series and the dash when the book belongs to a series. A template such as `{author}\{?series|{series}}\{title}` skips the series folder when the series is blank. A segment can contain tokens and literal text. Keep each segment within one folder component and outside other conditional segments.

Choose **Template Preview…** to see the result for a sample title. Choose **Restore Default Template** to restore the folder template.

![Folder template with format, author and title, above Restore Default Template.](images/files-template.png)

For an example using the selected book, open **Download Selected As…** and check **Example paths**. With more than one output, check the destination for each. Choose **Cancel** to close the dialog without downloading.

![Example paths for a single M4B and a numbered MP3 chapter under different format folders.](images/files-template-preview.png)

You can paste templates with either kind of slash. DownAudible uses the folder separator for your system.

## Filename rules

For local audio, open **Settings > Files** and look under **Convert Files**. **Save output beside the source file** skips the folder template. **Keep the source filename** skips the filename templates, spacing, letter case and ASCII settings for the filename. DownAudible still replaces unsafe characters, limits the length and chooses an unused name. See [Use the source folder or filename](help-05-conversion.md#use-the-source-folder-or-filename) for examples.

DownAudible replaces characters such as `?` and `*` with hyphens in new file and folder names. It adds an underscore before reserved names such as `CON`. Existing copies with names that cannot travel between computers stay out of the shared catalogue and archive index.

Use **Filename template** to name files or leave it blank to use **Name files by**. **Chapter filename template** names separate chapter files. DownAudible adds the correct extension. Set **Spaces**, **Letter case**, or **Use ASCII characters** to suit your player. The **Maximum filename length in bytes** includes the extension. DownAudible substitutes safe characters and shortens generated names when the file system requires it. If your destination path is too long, choose a folder closer to the drive root.

![Filename rules with separate file and chapter templates, length, spacing, case and existing file options.](images/files-naming.png)

Select **Keep Audible’s AAX filename** to keep a usable name supplied by Audible. The folder template still controls the folder. If the name cannot be used, DownAudible uses your filename rules. When a name is already taken, a new copy gets a numbered suffix. **If a file is already saved** controls whether a completed transfer can reuse its files.

## Open a saved copy

In **Downloads**, select a completed row and choose **Download Actions > Show Output in File Explorer**. To play the audio, choose **Open in Player**. In **Library**, select the book and use **Audiobooks > Selected Books > Open Audio in Default Player**. If the wrong player opens, change the default application for that file type in your system settings.

## Keyboard shortcuts

| Command | Shortcut |
| --- | --- |
| Choose a library at launch | Hold Shift while opening DownAudible |
| Import Audiobooks from Folder… | Ctrl+Shift+F from Library |
| Re-scan Files for Changes | Ctrl+Shift+R from Library |
| Archive Completeness… | Ctrl+Shift+K |

## Related chapters

- [Downloading Books](help-04-downloads.md)
- [Converting Audio](help-05-conversion.md)
- [Downloads and Recovery](help-07-transfers.md)

## Support DownAudible

If you like DownAudible and you’d like to support my work, you can [make a donation](https://www.paypal.com/donate/?hosted_button_id=WMLX4PLED9PRE). There’s no pressure or hard sell. DownAudible is and always will be free.
