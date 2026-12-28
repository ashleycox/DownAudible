# Library and File Matching

Use **Audiobooks** to refresh, work with selected books, review changes, and download or export the results. **View** controls how the list is displayed.

![Audiobooks menu with Saved Views, Download, Selected Books and export commands.](images/library-actions.png)

## Browse your books

Choose **Library** in the sidebar or press Control+1. If the Library is signed out, choose **Sign In…** or **Import Account…**. **Refresh Library** loads the active Audible account’s titles. If the library could not load, read the message and choose **Retry**. If your existing titles are still visible, choose **Refresh Library** to try again.

DownAudible keeps the last successful library refresh for each signed-in account. You can browse, search, and export those titles while offline. The status line shows the refresh time in a single-account view. Choose **All Accounts** in the Library account list to browse saved titles together. The **Account** column identifies each title’s profile. Downloads use the account on each row. Choose an individual profile for its folder matching and archive verification.

![Library with All Accounts selected and sample title rows carrying the names of their Audible profiles.](images/library-all-accounts.png)

Choose **Audiobooks > Refresh All Accounts** to refresh every signed-in profile. Choose **Audiobooks > Library Changes…** to see added and no-longer-listed titles since the last successful refresh with the same request settings.

In **Settings > Library**, **Refresh libraries automatically** is on by default. DownAudible checks Audible when you open a library or switch accounts and every 30 minutes while transfers are idle. Turn it off to use the saved catalogue until you choose **Refresh Library**. Local file checks continue.

![Library Changes report with one added title, one title no longer listed, and Download New Titles.](images/library-changes.png)

Choose **Download New Titles…** from this report or **Audiobooks > Download**. The first successful refresh establishes the starting list. Later comparable refreshes add newly listed titles to the pending list, which keeps them until DownAudible finds a complete saved or matched copy or you choose **Dismiss Selected**. Review the selected titles and choose **Download Selected** to back up their audio. The preview selects titles ready to download. Ignored, unavailable, and already queued titles are marked with their status.

![Download New Titles shows sample pending books with their account and download status.](images/library-pending-backups.png)

![Signed-out Library showing the Sign In and Import Account buttons.](images/library-signed-out.png)

![Library shows the Could Not Load Library heading, a connection error, and a Retry button.](images/library-load-error.png)

![Library of sample audiobooks with the search field, library actions, download controls, and download status column.](images/library.png)

Select **Sort Library** and choose a field and direction. You can also select a column header and select it again to reverse the sort. Books with no value for the sort field appear last. DownAudible remembers the sort for each account.

![Sort Library menu showing the available columns and the current sort field.](images/library-sort-menu.png)

Drag a column header to move that column. DownAudible remembers the column order across accounts and app launches.

Select **Filter Library** to filter by title, author, series, narrator, genre, language, release year, tag, access, listening progress, download status, or visibility. Use **Access** to show **Audible Plus**, **Indefinite Access**, **Other Titles**, or **Unknown**. Use **Listening Progress** to show **Not Started**, **In Progress**, **Finished**, or **Unknown**. Enter a year from 1 through 9999 for **Release Year**. Several filters can apply at once, and the Library lists them above the table. Choose **Clear Filters** to return to visible titles that match the search.

![The Filter by Author dialog shows suggested authors for the text entered.](images/library-filter.png)

As you type, DownAudible suggests values from books that match your search and other filters. Press Up or Down Arrow to move to the suggestions, then press Enter to apply the selected value. In **Settings > Library**, turn off **Suggest values for library filters** to hide suggestions.

Press Control+F or focus **Find in Library** to search by title, author, narrator, series, or ASIN. Search applies within the current filters. Press Enter to move from the search field to the results. Hold Control to select individual books or Shift to select a range. Press Control+A in the results to select all visible books, or Shift+F10 to open the selected book's context menu. In **File > Settings > Library**, choose a podcast option, set the purchase date range, or change **Items per request**. Refresh the library after changing request options.

![Find in Library narrowed to a single sample title.](images/library-search.png)

In **Audiobooks > Saved Views**, choose **Save Current View…** and name a reusable search, filter and sort combination. Each profile has its own saved views. **All Accounts** has its own saved views too. Choose a name from the menu to apply it. **Manage Saved Views…** renames or deletes saved views. To tag selected books, open their context menu and choose **Tags…**. Enter comma-separated names, or clear the field to remove the tags. Tags stay in DownAudible and work with **Find in Library** and the **Tag** filter.

![Save Current View with the name Books for the journey.](images/library-saved-view.png)

## Tag books

Select one or more titles and choose **Audiobooks > Selected Books > Tags…**. Enter the tags separated by commas and choose **OK**. For example, enter `Travel, Fiction` to find the books under either tag. Editing a selection replaces the tags for every selected book. Clear the field to remove them.

![Tags dialog with Travel and Fiction separated by a comma.](images/library-tags.png)

Open **View > Filter Library** and choose the tag filter to see those books. Save the view if you want to return to it after clearing the filters. Tags belong to the book in its account. They leave the audio files and Audible’s catalogue unchanged.

## Hide titles or ignore their downloads

Select one or more books and open their context menu or **Audiobooks > Selected Books**.

Choose **Hide Book** to remove a book from the normal list and search results. When the action applies to several books, the menu shows the count, such as **Hide 3 Books**. Hidden books stay eligible for a whole-library or missing-audio batch. Choose **Filter Library > Visibility > Hidden Titles** or **View > Show Hidden Titles** to see hidden books. Select the books, then choose **Unhide** above the table, in the context menu, or under **Audiobooks > Selected Books**.

![Hidden Titles filter showing two selected books and the Unhide button above the table.](images/library-hidden-filter.png)

Check **Ignore Downloads** to skip a book when starting new audio downloads. For several books the command shows a count, such as **Ignore 3 Books**. The menu item is checked when all selected books are ignored, and the **Download Status** column shows **Ignored** for each one. Clear the check mark to include the books again. You can also choose **Filter Library > Visibility > Ignored Titles** or **View > Show Ignored Titles**, select books and click **Include** above the table.

![Book menu with a check mark beside the command to ignore downloads for the selected titles.](images/library-ignored-menu.png)

![Ignored Titles filter showing Ignored in the Download Status column and the Include button above the table.](images/library-ignored-filter.png)

Hiding and ignoring apply independently to each book and account. The **Ignored Titles** filter includes books that are also hidden. You can still download companion files and keep existing audio and queued transfers.

DownAudible asks before hiding books or ignoring their downloads. The confirmation names a single book or shows how many books the change applies to. Select **Don't ask again** in either confirmation to skip that prompt in the future. Choose **File > Settings… > General > Reset Confirmations** to restore both prompts.

![Hide Book confirmation naming a sample book, with Don't ask again, Hide Book, and Cancel.](images/library-title-confirmation.png)

![Ignore 3 Books confirmation asking whether to skip audio downloads for three books.](images/library-ignore-confirmation.png)

## Check library status

The bottom of the Library shows how many titles are visible, selected, and eligible for **Download Missing**. Choose **View > Library Status…** or select **Library Status…** from **Library Actions**. Choose **To Download**, **Downloaded**, **Matched**, **Unavailable**, or **Ignored** to see the titles in that group. The table shows the state of your saved audio, whether Audible offers a download, and any transfer in progress. Select a heading to sort the report. When saved files are missing, the status names the files. **Show Status Bar** in the **View** menu controls the Library counts.

![Library Status window showing category counts, local audio, Audible download availability, and transfer status.](images/library-status.png)

| Status | Meaning |
| --- | --- |
| Not downloaded | Audio has not been saved. |
| Incomplete | Part of the download is saved. |
| Files missing | A recorded copy is missing from disk. |
| Downloaded | Audio is saved in the archive. |
| Matched | A linked local audio file is available. |
| Unavailable | Audible does not offer a download for this title. |

After moving or deleting files, choose **File > Re-scan Files for Changes** to update the Library.

## Match audio files

Select the account whose books you want to match. Choose **File > Import Audiobooks from Folder…** and select a folder. DownAudible checks AA, AAX, AAXC, M4A, M4B and MP3 files, including subfolders.

1. Review each suggestion and its reason. Check the selected book and the number of files. Use **Match** to correct a suggestion or choose **Skip**. Edited or incomplete sets need separate review in **Manage Book Files…**.
2. Choose **Copy** to keep the originals, **Move** to retire verified originals after import, or **Link in Place** to use files where they are. Files already in their destination folder stay there.
3. Check the destinations and select **Import Selected**. Unchecked files stay untouched.

![Review Audiobooks showing a suggested book, destination and the Copy, Move and Link in Place choices.](images/library-import.png)

DownAudible also checks the library folder for new audio while the app is open and when you reopen it. If a previously scanned copy moves or changes name on the same drive, DownAudible can recognise it by its file identity. Check the suggested book and select the copy to confirm the match. If you dismiss the review, unchanged files stay dismissed. Choose **File > Re-scan Files for Changes** to check saved files and review unrecognised audio again. Use **Match to Audio Files…** on a single book to correct a match or select several parts together.

For a connected folder, choose **Show Matched Folder in File Explorer** to open the folder. **Stop Matching This Folder** disconnects its automatic matches and keeps the audio files and individual matches.

For a particular book, open its context menu and choose **Match to Audio Files…** or **Change Matched Files…**. Select all the files that belong to the title if it spans more than one file. To unlink a selection, choose **Remove File Match**. To check saved and matched audio, choose **Library Actions > Verify and Repair Archive…**.

Open a book’s context menu or **Library Actions > Selected Books**, then choose **Edit Book…** to work with its audio in the editor. For books with saved files, choose **Show Audio in File Explorer** to find the files or **Open Audio in Default Player** to open them with the default app for each file type. Choose **Copy Title** or **Copy ASIN** to copy book information.

## Check archive completeness

Choose one account. Open **File > Archive Completeness…** or press **Ctrl+Shift+K**. Check the original audio, each conversion and the companion PDF for each title. The space estimate uses known durations and estimated bitrates.

![Archive Completeness showing saved and missing audio, PDF availability and the Audiobookshelf column.](images/archive-completeness.png)

Choose **New Smart Collection…** to combine conditions. For example, select **Purchased** and the missing MP3 conversion. Enter a name and select the saved collection to see matching books whenever you review the archive. **Remove Collection** keeps all books and files.

Select rows and choose **Complete Selected**, or choose **Complete Archive…** for the displayed list. DownAudible fills missing conversions using available audio first. It requests missing originals and companion PDFs according to Downloads settings. Ignored books and titles no longer listed are skipped. Choose **Compare Audiobookshelf** to check the server, then filter by **Missing on Audiobookshelf** or **Different edition**. [Review uploads and editions](help-14-audiobookshelf.md).

Select **No Longer Listed** to find titles removed during a refresh using the same library filters. The date shows when DownAudible first noticed the removal. Select one book and choose **Manage Files…** to work with saved files.

## Edit local book information

Select one book in the library and choose **File > Edit Metadata…**. Enter a title, authors, narrators, series and series number. Separate multiple names with a semicolon. Use **Choose Artwork…** to select an image. DownAudible keeps your changes locally when Audible refreshes.

To update existing managed conversions, select **Also update saved conversions and keep the original files for recovery**. DownAudible copies the audio without re-encoding it and saves the previous files under **DownAudible Library > Original Tags** in the audio folder. Separate chapters keep their individual titles. Players vary in how they display series information.

![Edit Metadata with the book’s title, authors, narrators, series and artwork controls.](images/metadata.png)

## Manage the files for a book

Select one book. Open its context menu or **Audiobooks > Selected Books**, then choose **Manage Book Files…**. The list groups original audio, converted and edited copies, local matches, and companions. It includes known files in other save folders. Select a copy to see its files in playback order, with their status, size, and modification date when available.

![Actions for one library book showing Manage Book Files.](images/library-book-files-menu.png)

![Manage Book Files showing original and converted copies, an edited copy, a local match, and the ordered files in a selected MP3 copy.](images/library-manage-book-files.png)

Choose **Open File** or **Show in File Explorer** for the selected file. In **File Actions**, use **Copy Path**, **Play This Copy**, **Edit This Copy…**, or **Convert This Copy…**. Choose the output format and chapter layout when converting. For example, you can keep an original, a single M4B, and a separate set of MP3 chapter files. New conversions and edits started from a library book appear with that book. An edited copy is labelled separately from the complete audio backups.

![Convert Book Copy with MP3 and Separate chapter files selected.](images/library-book-files-conversion.png)

Use **Link Files…** to add existing audio or companion files. Select all parts of a single audio copy together. **Remove File Link** keeps the files on disk.

When a file is absent from its saved location, **Book Files Are Missing** appears when you open the manager or refresh it. Choose a copy and select **Locate Files…** to browse for its files, **Remove Missing Entries** to clear the missing paths, or **Keep for Later** to leave them listed. Removing entries leaves the disk contents alone. If some parts remain, the manager keeps them together as **Incomplete Audio**. To reopen the prompt for a particular copy, use **File Actions > Review Missing Files…**.

![Book Files Are Missing offers Locate Files, Remove Missing Entries, and Keep for Later for a converted copy.](images/library-book-files-missing.png)

If you have an indexed backup, **Restore from Backup…** restores the selected copy to its original archive path.

**Move to Recycle Bin…** asks you to confirm moving an available copy saved by DownAudible. The confirmation warns if it is the book’s last complete audio copy. Use **Copy to Device or Drive…** to copy the selected playable set, or leave the copy selection empty to use DownAudible’s preferred complete playable copy.

## Download or export books

In **Audiobooks > Download**, choose **Download Selected** to use the saved settings or **Download Selected As…** to review the options. **Download Missing** and **Download Entire Library** work across the loaded library. **Download Visible Results…** includes the current search and filter results only. Review the count before starting a bulk download, or choose one of the **As…** commands to review the options too.

![Download menu with commands for selected books, visible results, missing files and the whole library.](images/download-menu.png)

![Download Visible Results asks whether to download three books using saved options and offers Download and Cancel.](images/download-visible-results.png)

During a download, use **Add Selected to Queue…** or **Add Visible Results to Queue…** to include more books from the current account using the batch’s destination and options.

If a partial download repeatedly fails, select its title and choose **Restart Incomplete Downloads…** from the context menu to start it from the beginning.

Choose **Library Actions > Export Library…** to save the loaded library as JSON, CSV, TSV, or an Excel workbook (`.xlsx`). Choose **Export Visible Results…** to save the search and filter results in their displayed order.

## Export to Goodreads

Choose **Audiobooks > Export Visible Results to Goodreads…** to export the current search and filter results. To export a selection, open its context menu and choose **Export Selected to Goodreads…**. Review the preview and choose **Export CSV…**. The preview shows titles skipped for missing identifiers or duplicate editions.

The CSV uses the book’s ISBN when available and its Audible ASIN otherwise. DownAudible uses Audible’s listening progress to choose the shelf when that progress is available and leaves the read date blank. Sign in to Goodreads and use its [Import and Export Library](https://www.goodreads.com/review/import) page to upload the CSV. Review any editions Goodreads could not match after import.

![Goodreads export preview with two titles ready and one skipped, and the Export CSV button.](images/library-goodreads-export.png)

## Keyboard shortcuts

| Command | Shortcut |
| --- | --- |
| Library | Control+1 |
| Find in Library | Control+F |
| Refresh Library | Control+R |
| Select All Books | Control+Shift+A |
| Library Status | Control+Shift+S |
| Edit Book | Control+E |

[Downloading Books](help-04-downloads.md) · [Downloads and Recovery](help-07-transfers.md) · [Audible Tools](help-08-audible-tools.md)

## Support DownAudible

If you like DownAudible and you’d like to support my work, you can [make a donation](https://www.paypal.com/donate/?hosted_button_id=WMLX4PLED9PRE). There’s no pressure or hard sell. DownAudible is and always will be free.
