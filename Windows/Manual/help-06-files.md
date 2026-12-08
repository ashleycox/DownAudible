# Naming and Folders

## Destination and matching

Choose the archive destination under **Settings > Files**. The Library uses saved audio from that destination when it shows which books are downloaded. To link files from another archive, open **Library Actions > Match Existing Folder…** and choose the folder. You can also select a single book and choose **Match to Audio Files…** from its context menu. When you match the parts of one book, keep all its parts available.

**Library folder** shows the folder Library matches against to find audiobooks you already have, and whether it is the same as **Save to**. If they differ, books already in the **Save to** folder show as not downloaded. Click **Use Save To Folder** to scan that folder once and mark the books it holds as matched, so they aren’t downloaded again. When the folders are the same, click **Rescan Folder** after adding, changing, or removing books in the folder.

DownAudible uses available book identifiers, titles, authors and audio duration to match a folder. You can match a file manually if its tags are missing or if there are multiple candidates.

![Files settings with the archive destination, folder template, and filename rules.](images/settings-files.png)

## Verify and repair the archive

Choose **Audiobooks > Verify and Repair Archive…**. DownAudible checks the current account’s saved audio for the destination set in **Settings > Files**. It also checks matched files and identifies partial downloads for that destination. It decodes M4B, M4A and MP3 audio to check playback. For Audible originals, it checks the file structure and the recorded size when available. Select **Cancel** to stop the check.

The report lists titles with missing, incomplete, or unreadable audio. If a saved or partial copy needs attention and Audible no longer offers that title for download, the report shows repair as **Unavailable**. Check the titles to repair. To select repairable rows using the keyboard, highlight the rows and press Space, or choose **Select All Repairable**. Choose **Repair Selected** to queue replacement audio in **Downloads**. Repair uses your saved conversion options and adds replacement audio alongside existing files.

Use [Repair from a backup](#repair-from-a-backup) to restore checked files from a local second copy.

![Archive verification report with missing audio, repair availability and the Repair Selected button.](images/archive-verification.png)

## Open an archive on another computer

1. Choose **Audiobooks > Export Archive Index…** or use the same command in **Library Actions**. Select **Include Checksums** to record a SHA-256 checksum for each file being indexed. This reads each file and helps identify changes that leave its size unchanged. Choose **Skip Checksums** to record file sizes alone.
2. Copy the whole archive folder, including `DownAudible Archive.json`, to the other computer or an external drive. Keep the files in their relative locations. Export again after adding books or changing files. Each export adds or updates records for the selected account in the same index. Paths in the index use names supported on both macOS and Windows.
3. On either platform, choose **Open Archive…** and select the folder with the index. Select a title to see its indexed files. **Open Audio** sends the first file of a complete M4B, M4A or MP3 copy to the default player. For a multipart book, play the rest of its files in the listed order.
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

## Templates

Use a backslash (`\`) in **Folder template** to start another folder. Enter one separator between folder names. The default `{format}\{author}\{title}` puts an Audible original and its converted copy in different folders. A book named *Sample Book* by *Example Author* can yield these files.

```text
aax\Example Author\Sample Book\Sample Book.aax
m4b\Example Author\Sample Book\Sample Book.m4b
```

DownAudible replaces tokens in braces with details about the book or file. You can use `{title}`, `{subtitle}`, `{author}`, `{authors}`, `{narrator}`, `{narrators}`, `{series}`, `{seriesNumber}`, `{publisher}`, `{year}`, `{language}`, `{asin}` and `{format}`. Use `{chapter}` and `{chapterNumber}` for chapter files and `{partNumber}` for a multipart download. A token can be blank when the book has no value for it.

Use `{?field|text}` to include text only when that field has a value. For example, `{?series|{series} - }{title}` includes the series and the dash when the book belongs to a series. A template such as `{author}\{?series|{series}}\{title}` skips the series folder when the series is blank. A segment can contain tokens and literal text. Keep each segment within one folder component and outside other conditional segments.

Choose **Template Preview…** to see the result for a sample title. Choose **Restore Default Template** to restore the folder template.

DownAudible also accepts forward slashes in folder templates and saves them as backslashes.

## Filename rules

Use **Filename template** to name files or leave it blank to use **Name files by**. **Chapter filename template** names separate chapter files. DownAudible adds the correct extension. Set **Spaces**, **Letter case**, or **Use ASCII characters** to suit your player. The **Maximum filename length in bytes** includes the extension. DownAudible substitutes safe characters and shortens generated names when Windows requires it. If your destination path is too long, choose a folder closer to the drive root.

Select **Keep Audible’s AAX filename** to keep a usable name supplied by Audible. The folder template still controls the folder. If the name cannot be used, DownAudible uses your filename rules. When a name is already taken, a new copy gets a numbered suffix. **If a file is already saved** controls whether a completed transfer can reuse its files.

## Related chapters

- [Downloading Books](help-04-downloads.md)
- [Converting Audio](help-05-conversion.md)
- [Downloads and Recovery](help-07-transfers.md)

## Support DownAudible

If you like DownAudible and you’d like to support my work, you can [make a donation](https://www.paypal.com/donate/?hosted_button_id=WMLX4PLED9PRE). There’s no pressure or hard sell. DownAudible is and always will be free.
