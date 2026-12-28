# Troubleshooting

## Sign-in or account trouble

Check that the selected marketplace matches your Audible account. For browser sign-in, open the sign-in page, complete the prompts in your browser and paste the final address into **Browser address**. Keep that address private. Try **Import Account…** if you have an existing account file. See [Accounts and Sign-In](help-02-accounts.md).

![Web Browser sign-in showing the Open Sign-In Page button and the Browser Address field.](images/sign-in-browser.png)

If the browser attempt has expired, start a new attempt and use only the address from that attempt. If sign-in succeeds but your books are missing, check the active account and marketplace, clear the search and filters, then refresh. Check the purchase date range in [Library settings](help-12-settings.md#library).

## A book is unavailable

Open **View > Library Status…** and select **Unavailable** to inspect affected titles. Refresh the library after changing accounts or modifying your Audible library. The selected account and Audible’s current availability determine which audio files can be requested.

If Audible tells you a pre-order is ready, choose **Refresh Library**. DownAudible can download the book before its listed release date when Audible confirms that your account can play it and listen offline. Select the book in **Library** and choose **Download Selected**.

![Library Status shows one title in the Unavailable group and lists Demo Book 6 as Offline restricted.](images/library-status.png)

## Check a title

Open a book’s context menu in **Library** and choose **Check This Title…** to review AAX, AAXC, and Widevine stereo offers for its Audible account. The report shows the codec, bitrate, and channels when Audible supplies them. If DownAudible reports a refusal, check the title’s availability for the selected account. An offer marked **Not checked** shows the reason, such as Widevine being off for that account.

Choose **Copy Redacted Report** to copy the book’s ASIN, marketplace, and offer details for troubleshooting. Use **Retry** to check again after changing the account’s settings or after a temporary Audible limit clears.

![Check This Title showing one available audio offer, unavailable AAXC, and Widevine skipped because it is off. Copy Redacted Report and Retry are below the table.](images/audible-title-check.png)

## A local file cannot be converted

Check that the file is a supported AA, AAX, AAXC, M4A, M4B, or MP3 file. AAX may need the activation value of the account that downloaded it. For AAXC, keep the original account available when converting a title associated with the Audible library. Try an automatic bitrate and matching source channels and sample rate if the encoding settings are incompatible.

![Convert Files with a sample AAX file selected and the activation bytes masked.](images/converter-aax.png)

For a failed AAX conversion, open **Downloads**, select the failed conversion and use **Retry with Activation Bytes…**. If you already have a playable M4B or MP3 copy, try converting that copy instead. See [Activation bytes and AAXC licences](help-05-conversion.md#activation-bytes-and-aaxc-licences).

## Files are missing or a drive is disconnected

Reconnect the drive before retrying a transfer. In **Settings > Files**, check the selected archive destination. A complete copy at another location can be matched through **File > Import Audiobooks from Folder…**. Choose **Verify and Repair Archive…** to see which saved copies and matched files need attention.

![Destination with Save to, Re-scan Files for Changes and Keep library data with audiobooks.](images/files-destination.png)

## A download repeatedly fails

In **Downloads**, select the failed job and choose **Copy Errors** for the details. If the job has partial audio, **Show Partial Files** opens its staging folder. Try **Retry Selected Transfers** first. To discard saved partial audio, choose **Restart Selected Downloads…**.

![Downloads shows a failed job with its error details, an interrupted job that can resume, and the Retry Incomplete button.](images/transfers.png)

If **Details** gives a time for the next attempt, leave the app open until then. A daily limit and an Audible refusal can both delay a download. Check [download pacing](help-07-transfers.md#limits-feedback-and-logs) and the account named in the error before restarting.

![Actions for a failed job with Retry Selected Transfers and Copy Errors available.](images/transfer-recovery-menu.png)

## The transfer queue could not be restored

If DownAudible opens with **Could Not Restore Transfer Queue**, the message gives the location of the previous queue file. Use **Verify and Repair Archive…** to check saved audio. **Download Missing** checks for titles without a complete saved or matched copy and can resume partial downloads.

## Audio does not open in the player

Check the saved format and default app for that file extension. Use **Show Output in File Explorer** to find the file and try opening it directly. You can queue a local conversion to M4B, M4A or MP3 if your current player does not accept the original.

## The window or sidebar is missing

Launch DownAudible again to bring a hidden window to the front. If the app is running in the system tray, choose **Open DownAudible** from its icon. Choose **View > Show Sidebar** or use **Ctrl+1**, **Ctrl+2**, and **Ctrl+3** to open the main workspaces.

![View menu with the three workspaces, library commands, Show Sidebar and Show Status Bar.](images/view-menu.png)

## The interface language has not changed

Check **File > Settings… > General > App language**. Choose **OK** and quit completely. If DownAudible stays in the system tray, use **Quit DownAudible** there. Reopen the app. When following the system language, DownAudible uses the first supported language in your preferences. The manual and its screenshots stay in English.

[See all keyboard shortcuts](help-10-keyboard-shortcuts.md)

## Support DownAudible

If you like DownAudible and you’d like to support my work, you can [make a donation](https://www.paypal.com/donate/?hosted_button_id=WMLX4PLED9PRE). There’s no pressure or hard sell. DownAudible is and always will be free.
