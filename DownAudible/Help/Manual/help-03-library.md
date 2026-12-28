# Library and File Matching

## Browse your books

Choose **Sort Library** in the toolbar or **View > Sort Library**. Pick a field and an order. Sort by title, author, narrator, series, purchase date, release year, length, or download status. Books with no value for the chosen field appear last. Click any column header to sort by that column. Click it again to reverse the order. The header and **Sort Library** reflect the same sort, and DownAudible remembers each account’s choice.

![Sort Library menu with Title selected and A to Z and Z to A order choices.](images/library-sort-menu.png)

Drag a column header left or right to move that column. DownAudible remembers the column layout across accounts and app launches.

![Highlighted Title, Author, Narrator, and Download Status column headers in the demo library.](images/library-columns.png)

Choose **Filter Library** in the toolbar or **View > Filter Library** to narrow the table by title, author, series, narrator, genre, language, release year, or download status. You can apply several filters together. Choose the same field again to edit it or choose **Remove Filter**. Under **Download Status**, choose **Any Status** to remove that filter. Choose **Clear Filters** to start over. Filters clear when you switch accounts, sign out, or quit DownAudible.

![Filter Library menu showing book details, Download Status, Visibility, Tags, and Saved Views.](images/library-filter-menu.png)

Press Shift–Command–S to open the sort menu or Shift–Command–F to open the filter menu. Use the arrow keys and Return to choose an item. Use Option–Shift–Command–S to reverse the current sort or Option–Shift–Command–F to clear the filters.

When you type a filter, DownAudible suggests values from books that match your search, download status, and other filters. Click a suggestion or use the Up and Down Arrow keys and press Return. You can also enter your own value. To hide suggestions, turn off **Suggest filter values as you type** in **Settings > Library**.

![Filter by Author with Demo Au entered and Demo Author 2 and Demo Author 1 suggested.](images/library-filter.png)

Use **Filter Library > Access** to find Audible Plus titles, titles Audible identifies as available indefinitely, other titles, or titles with unknown access. **Listening Progress** uses the information Audible supplies to filter by **Not Started**, **In Progress**, **Finished**, or **Unknown**.

To return to the same list later, choose **View > Saved Views > Save Current View…**. Enter a name to keep the search, filters, and sort for this account. Choose its name from **Saved Views** to reopen it. **Manage Saved Views…** lets you rename or remove entries.

![Save Current View sheet with the View name field and Save View button.](images/library-saved-view.png)

Control-click one or more books and choose **Tags…**. Enter comma-separated names and choose **Add Tags** or **Remove Tags**. Tags belong to the current DownAudible account and apply to the selected books. Choose **Filter Library > Tags** to show books that have a particular tag.

![Tags sheet for Demo Book 3 showing its current tag, the Action picker, and a field for new tags.](images/library-tags.png)

Press Command–F to search by title, author, narrator, series, or ASIN. Search works within your active filters. Click one book, then Command-click to add individual books to the selection. Shift-click selects a range.

![Library search for Demo Book 3 with its single matching row.](images/library-search.png)

Use **Audiobooks > Library > Refresh Library** to fetch changes. If the library can’t load, read the error in the library and choose **Retry**. In **Settings > Library**, choose whether to show podcast series or individual episodes, set a purchase date range, and set **Library titles per request**. DownAudible loads all matching titles in batches. Refresh after changing these options. [Library settings](help-12-settings.md#library)

**Last refreshed** shows when DownAudible last loaded the library. The last-saved list remains available if a refresh fails while your profile is connected. Open **Library Actions > Library Changes…** to see titles that were added, removed, or updated since the previous successful refresh with the same library settings. [Back up new titles](help-04-downloads.md#back-up-new-titles)

![Library Changes showing added and removed titles and the Download New Titles button.](images/library-changes.png)

Choose **All Accounts…** from the Audible Accounts menu to search the saved libraries together. Each row shows its account and marketplace. Select a result and choose **Open Account** before working with its files or starting a download. Use **Refresh All Accounts** to fetch changes across signed-in profiles.

In **Settings > Library**, **Refresh libraries automatically** is on by default. DownAudible checks Audible when you open a library or switch accounts and every 30 minutes while transfers are idle. Turn it off to use the saved catalogue until you choose **Refresh Library**. Local file checks continue.

![All Accounts lists books from both demo profiles and shows the source account and marketplace for each row.](images/library-all-accounts.png)

**Audiobooks > Library > Export Library** saves the loaded library as JSON, CSV, TSV, or an Excel workbook (`.xlsx`). Choose **Export Visible Results** there or in the **Library Actions** toolbar menu to export the books shown by your search and filters in their current order.

![Library Actions menu with import, re-scan and Export Visible Results.](images/library-actions.png)

## Hide titles or ignore downloads

Select one or more books and Control-click the selection. The same commands are available under **Audiobooks > Library > Selected Books**. When an action applies to several books, its name gives the number, for example **Hide 3 Books**.

Choose **Hide Book** to remove a title from the default view. Hidden books stay eligible for whole-library downloads. Choose **Filter Library > Visibility > Hidden Titles** and click **Unhide** beside a book to show it in the library again. For several books, select them and choose **Unhide Selected** above the table or use the numbered **Unhide** command in the book menus.

![Hidden Titles filter showing Unhide beside two books and Unhide Selected above the table.](images/library-hidden-titles.png)

Tick **Ignore Downloads** for one book or **Ignore** followed by the number of books for a selection. Their **Download Status** displays **Ignored**. A title can be hidden and ignored at the same time. Untick the menu item to include the books in future audio downloads. You can also choose **Filter Library > Visibility > Ignored Titles** and click **Include** beside a book, or select several books and click **Include Selected** above the table.

![Ignored Titles filter showing Ignored in Download Status and Include beside each book.](images/library-ignored-titles.png)

Select **Don’t ask again** in a confirmation to skip that prompt in future. Choose **Settings > General > Reset Confirmations** to restore both prompts.

![Hide Book confirmation naming the book, with Don’t ask again and Cancel.](images/library-title-confirmation.png)

## Export to Goodreads

Choose **Export Visible Results > Goodreads CSV…** from **Library Actions** or **Audiobooks > Library** to use the current search and filters. To export just a selection, Control-click it and choose **Export Selected to Goodreads…**. Review the list, then click **Export CSV…**. The preview marks duplicate editions and titles without a valid identifier as skipped.

The CSV uses the book’s ISBN when available or its Audible ASIN. DownAudible uses listening progress to choose the shelf when Audible provides it and leaves the read date blank. Sign in to Goodreads and upload the file from [Import and Export Library](https://www.goodreads.com/review/import). Review any editions Goodreads could not match after import.

![Goodreads preview with two titles ready, one duplicate edition skipped, and the Export CSV button.](images/library-goodreads-export.png)

## Check library status

The status bar at the bottom of the Library shows the number of books, how many are selected, and how many are eligible for **Download Missing**. When you search or filter, the first count shows the number of visible books out of the library total. Use **View > Hide Status Bar** or **Show Status Bar** to control it.

![Library status bar showing six audiobooks, one selected, and three to download.](images/library-status-bar.png)

Choose **View > Library Status**, or click the info button in the status bar, to see a breakdown for the active account. Select **To Download**, **Ignored**, **Downloaded**, **Matched**, or **Unavailable** to see the titles in that group. The table shows each book’s local audio status and whether Audible offers it for download. Queued and running audio transfers are shown while a batch is active.

![Library Status with All Audiobooks selected, an Ignored category, and six demo titles listed by local audio status and Audible availability.](images/library-status.png)

The count covers the loaded library, including any filters from **Settings > Library**. View Wish List entries separately in **Audiobooks > Audible Tools… > Wish List**.

## Match files you already have

Select the account whose books you want to match. Choose **File > Import Audiobooks from Folder…** and select a folder. DownAudible checks AA, AAX, AAXC, M4A, M4B and MP3 files, including subfolders.

1. Review each suggestion and its reason. Check the selected book and the number of files. Use **Match** to correct a suggestion or choose **Skip**. Edited or incomplete sets need separate review in **Manage Book Files…**.
2. Choose **Copy** to keep the originals, **Move** to retire verified originals after import, or **Link in Place** to use files where they are. Files already in their destination folder stay there.
3. Check the destinations and select **Import Selected**. Unchecked files stay untouched.

![Review Audiobooks showing a suggested book, destination and the Copy, Move and Link in Place choices.](images/library-import.png)

DownAudible also checks the library folder for new audio while the app is open and when you reopen it. If a previously scanned copy moves or changes name on the same drive, DownAudible can recognise it by its file identity. Check the suggested book and select the copy to confirm the match. If you dismiss the review, unchanged files stay dismissed. Choose **File > Re-scan Files for Changes** to check saved files and review unrecognised audio again. Use **Match to Audio Files…** on a single book to correct a match or select several parts together.

You can also start the scan from **Settings > Files**. Check the folder beside **Save to**, then choose **Re-scan Files for Changes**.

![Files settings with Re-scan Files for Changes below Save to.](images/settings-files.png)

DownAudible compares Audible identifiers, tags, filenames, and title and author folders. It also checks the book’s length when available. Control-click a book and choose **Match to Audio Files…** when the match is ambiguous or the book is split into parts or chapters. For a split book, select its files together.

![Demo book contextual menu showing Edit Book, Match to Audio Files, Hide Book, and a tick beside Ignore Downloads.](images/library-book-menu.png)

For a connected folder, **Show Matched Folder in Finder** opens it. **Stop Matching This Folder** clears the automatic links to that folder. To change a single book, use **Change Matched Files…** or **Remove File Match** in its contextual menu.

## Edit a book

Control-click one book and choose **Edit Book…** to preview its audio and choose which parts or chapters to include in a separate M4B. If the book needs an original download, click **Download Original** in the editor. [Editing a book before conversion](help-05-conversion.md#edit-a-book-before-conversion)

![Edit Book for Demo Book 3 with Opening Credits unchecked and preview buttons for each section.](images/book-editor.png)

## Check archive completeness

Choose one account. Open **File > Archive Completeness…** or press **Shift–Command–K**. Check the original audio, each conversion and the companion PDF for each title. The space estimate uses known durations and estimated bitrates.

![Archive Completeness showing saved and missing audio, PDF availability and the Audiobookshelf column.](images/archive-completeness.png)

Choose **New Smart Collection…** to combine conditions. For example, select **Purchased** and the missing MP3 conversion. Enter a name and select the saved collection to see matching books whenever you review the archive. **Remove Collection** keeps all books and files.

Select rows and choose **Complete Selected**, or choose **Complete Archive…** for the displayed list. DownAudible fills missing conversions using available audio first. It requests missing originals and companion PDFs according to Downloads settings. Ignored books and titles no longer listed are skipped. Choose **Compare Audiobookshelf** to check the server, then filter by **Missing on Audiobookshelf** or **Different edition**. [Review uploads and editions](help-14-audiobookshelf.md).

Select **No Longer Listed** to find titles removed during a refresh using the same library filters. The date shows when DownAudible first noticed the removal. Select one book and choose **Book Files…** to work with saved files.

## Edit local book information

Select one book in the library and choose **File > Edit Metadata…**. Enter a title, authors, narrators, series and series number. Separate multiple names with a semicolon. Use **Choose Artwork…** to select an image. DownAudible keeps your changes locally when Audible refreshes.

To update existing managed conversions, select **Also update saved conversions and keep the original files for recovery**. DownAudible copies the audio without re-encoding it and saves the previous files under **DownAudible Library > Original Tags** in the audio folder. Separate chapters keep their individual titles. Players vary in how they display series information.

![Edit Metadata with the book’s title, authors, narrators, series and artwork controls.](images/metadata.png)

## Manage a book’s files

Select one book and choose **Manage Book Files…** from its contextual menu or **Audiobooks > Library > Selected Books**. The window shows the copies DownAudible knows about across your archive folders, along with linked audio and companions such as PDFs, covers, chapters, and annotations. An ordered set of audio parts or chapters appears as one copy. Select it to see each path and the conversion date when available.

![Manage Book Files for a demo book with the original, separate MP3 chapters, a single M4B, edited and linked copies, and a missing companion PDF.](images/library-book-files.png)

Use **File Actions** to open the selected copy, show it in Finder, or copy its paths. Use **Edit This Copy…** to start the book editor with those files. Choose **Convert…** to pick a format and whether to save one file or separate chapter files. Each new output appears alongside the other tracked copies in **Manage Book Files**. Conversions of shortened edits and individual parts appear as **Edited Audio** and stay out of the complete-copy count.

![Convert Book Copy dialog with Output format and Chapters choices.](images/library-convert-book-copy.png)

Choose **Link Audio Files…** to add a copy you already have. Select all parts together. If you move a file in Finder, the manager offers to resolve it when you open the window or recheck. Use **Locate Files…** to choose the new location, **Remove Missing Entries** to clear the missing references while keeping files on disk, or **Keep for Later** to review them later. You can reopen the prompt from **File Actions > Resolve Missing Files…**. For multipart audio, choose every missing file and keep the original filenames. When you remove missing entries from a set, the files still on disk appear under **Incomplete Audio**.

![Book Files Missing offers Locate Files, Remove Missing Entries, or Keep for Later.](images/library-book-files-missing.png)

Use **File Actions > Repair from Backup…** to restore the selected missing or changed copy from an indexed backup.

Use **Copy to Device or Drive…** to preview and copy a playable version to a USB device, drive, or folder. Select the version you want first. **Unlink** removes a linked copy from this list and keeps its files on disk. **Move to Trash…** asks for confirmation before removing app-saved files and warns you before removing the last complete audio copy.

## Downloads and missing files

In the **Download Status** column, **Downloaded** means at least one complete audio copy is in the archive. **Matched** means DownAudible can read the source you linked. **Incomplete** means part of the transfer is saved. **Files missing** means a recorded copy went away. **Not downloaded** means the book has yet to be saved. **Unavailable** means Audible is withholding the download. **Ignored** means DownAudible skips the book for new audio downloads.

![Library table with demo books and their download status.](images/library.png)

After moving or deleting a file, choose **File > Re-scan Files for Changes** to refresh the status straight away. A warning beside a downloaded book can mean there is a missing companion file or another saved audio copy. To find out which files are missing, hover over the warning or navigate to the **Download Status** cell with VoiceOver. Use **Download Selected As…** with the corresponding option to get that file back.

Choose **Verify and Repair Archive…** from **Audiobooks > Library** for a deeper check of saved books. See [Naming and Folders](help-06-files.md) for how to check and repair the archive.

**Download Missing** queues eligible books whose audio is missing, incomplete, or unsaved. **Download Entire Library** queues all eligible titles in the loaded library. Both commands cover the whole loaded library while you search or filter the table. **Download Visible Results…** queues just the visible books. Choose **Download Selected** to queue just the selected titles. Review the number of books and confirm before starting a bulk download. Use a **Download As…** command to review what to save as well as the number of titles.

![Library Download menu with commands for selected books, missing books, and the entire library.](images/download-menu.png)

While a download batch is running for the active account, use **Add Selected to Queue…** or **Add Visible Results to Queue…** in the **Download** menu. DownAudible shows the number of books it can add and uses the running batch’s destination and options. When a transfer repeatedly fails partway, Control-click its book and choose **Restart Incomplete Downloads…**.

![Library Download menu showing Add Selected to Queue and Add Visible Results to Queue.](images/download-queue.png)

Use **Show Audio in Finder** to locate a selected book’s files. **Add to Apple Books** lets you send original files, M4Bs, or other supported audio already on disk. **Copy Title** and **Copy ASIN** put book details on the clipboard.

## Related chapters

[Downloading Books](help-04-downloads.md)

[Downloads and Recovery](help-07-transfers.md)

[Audible Tools](help-08-audible-tools.md)

[Audiobookshelf](help-14-audiobookshelf.md)

## Keyboard Shortcuts

| Command | Shortcut |
| --- | --- |
| Refresh Library | Command–R |
| Re-scan Files for Changes | Shift–Command–R |
| Find in Library | Command–F |
| Library Status | Command–4 |
| Import Audiobooks from Folder… | Control–Shift–F |
| Match to Audio Files… / Change Matched Files… | Control–Shift–M |

[See all keyboard shortcuts](help-10-keyboard-shortcuts.md)

---

## Support DownAudible

If you like DownAudible, a donation is one way to support my work. There’s no pressure or hard sell. DownAudible is and always will be free.

[Make a donation](https://www.paypal.com/donate/?hosted_button_id=WMLX4PLED9PRE)
