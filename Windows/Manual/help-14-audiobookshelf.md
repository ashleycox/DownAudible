# Audiobookshelf

DownAudible can upload playable audiobooks to your Audiobookshelf server. You can send saved books yourself or turn on automatic uploads for new downloads. DownAudible keeps the local files.

## Connect to your server

1. Open **File > Settings… > Audiobookshelf**.
2. Enter the **Server URL** and an **API token** for a user who can access the destination library and upload files. Use HTTPS for a remote server.
3. Choose **Connect…**, select a book **Library** and **Folder**, and choose **OK** to save.

See the [Audiobookshelf API keys guide](https://audiobookshelf.org/docs/documentation/server-management/api-keys/) for help creating a key, or ask your server administrator for one. DownAudible protects the token in your account’s secure storage. To remove it from this computer, choose **Forget saved token** and save settings.

![Audiobookshelf settings showing a masked API token, a chosen book library and folder, and the automatic upload and companion PDF checkboxes.](images/settings-audiobookshelf.png)

## Choose a conversion

When a book has several configured outputs, choose **Conversion to upload** in **Settings > Audiobookshelf**. A complete set of chapters counts as one copy. Each [download preset](help-04-downloads.md) saves its own choice. In **Download As…**, you can choose a different conversion for just that batch. If you remove that conversion, select another before uploading. When sending saved books you can choose a conversion for that upload.

## Upload saved books

1. In **Library**, select the books to send, or leave the whole library available for a bulk upload.
2. Choose **Tools > Audiobookshelf Uploads…**.
3. Choose **Queue Selected Books…** or **Queue All Saved Books…** and confirm. DownAudible looks for complete playable audio in your archive and matched files.

![Tools menu with Audible Accounts, Audible Tools, Wish List, Listening Statistics, audio quality and Audiobookshelf commands.](images/tools-menu.png)

DownAudible uploads M4B, M4A or MP3 audio and available saved cover art. Turn on **Include companion PDFs** in Settings to include saved PDFs.

![Audiobookshelf Uploads window showing sample upload statuses and the Queue Selected Books, Queue All Saved Books, and Retry Failed Uploads buttons.](images/audiobookshelf-uploads.png)

## Compare a library

Open **File > Archive Completeness…** and choose **Compare Audiobookshelf**. DownAudible searches the selected server library by Audible identifier, title and author for the displayed books. Choose **Missing on Audiobookshelf** or **Different edition** to filter the results. Check the results before choosing **Upload Missing…**. A different edition is flagged for review and skipped. Set **Conversion to upload** in Audiobookshelf settings when you keep several formats.

## Upload new downloads automatically

After connecting to a library and folder, turn on **Upload new downloads automatically** in **Settings > Audiobookshelf**. When a download saves playable audio, DownAudible queues the upload. To turn on conversion for new downloads, see [Convert a download](help-05-conversion.md#convert-a-download).

## Check or retry uploads

Open **Tools > Audiobookshelf Uploads…** to check **Status** and **Details**. **Sent** means the server accepted the files. The book appears after Audiobookshelf scans the destination. **Already in library** means DownAudible found the book on the server and skipped the upload.

To retry, select failed rows and choose **Retry Failed Uploads**. With no rows selected, this retries all failed uploads for the current destination. Pending uploads stay tied to their original server, library and folder. Select that destination again in **Settings > Audiobookshelf** to resume them.

If an upload is missing from your player, start with **Status** and **Details**. For a sent book, check the library and folder on the server and allow time for a library scan. For a failed upload, check the connection, token and upload permissions before retrying. If an entry belongs to a different destination, select that destination again to inspect it.

If the expected conversion is missing, open **Manage Book Files…** for the book in Library. Check that all the chapters are present, and review **Conversion to upload** before queuing it again. A failed upload leaves the local book available.

## Related chapters

[Library and File Matching](help-03-library.md) · [Downloading Books](help-04-downloads.md) · [Downloads and Recovery](help-07-transfers.md)

## Support DownAudible

If you like DownAudible and you’d like to support my work, you can [make a donation](https://www.paypal.com/donate/?hosted_button_id=WMLX4PLED9PRE). There’s no pressure or hard sell. DownAudible is and always will be free.
