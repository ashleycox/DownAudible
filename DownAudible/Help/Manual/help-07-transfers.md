# Downloads and Recovery

## Follow a batch

During transfers, DownAudible estimates time remaining from elapsed time and job progress. Audio estimates use known durations and output bitrates, allowing 96 kbps for automatic quality. Actual sizes depend on the source and encoding.

In **General**, choose how often to hear progress or keep the app running in the menu bar. To stop the app completely, use **Quit DownAudible** on its icon. [Set up automatic transfers](help-12-settings.md).

Open **Downloads** to follow downloads and conversions. Each row shows whether the job is waiting, running, finished, or failed. A finished item can show a warning if a companion file or the Apple Books step failed. Click its folder button or choose **Show Output in Finder** from its contextual menu to see saved files. An error row explains what the app could not finish.

![Downloads batch with Demo Book 2 downloading audio, Demo Book 3 waiting, and Cancel Batch.](images/transfers-active.png)

**Cancel Batch** stops the current work. **Retry Incomplete** queues the unfinished items again. In the toolbar’s **Download Actions** menu, **Restart Incomplete Downloads…** discards saved partial audio and downloads those titles from the start. **Clear Completed** removes jobs that finished without warnings. The menu stays available when the list is empty, with unavailable actions dimmed.

If a download was set to save somewhere else, DownAudible asks where to put it when you retry or restart. Choose **Use Current Folder** to use the folder in **Settings > Files**, or **Use Original Folder** to keep the location you chose for that download. The choice applies only to the downloads you retry.

![The folder choice shows the current destination and the folder saved for this download.](images/retry-folder.png)

Switching folders leaves the original partial audio in place. DownAudible resumes any partial audio in the new folder or starts a new download there. **Restart** asks for confirmation before removing partial audio for downloads that stay in their original folder.

![Download Actions menu showing Restart Incomplete Downloads, Clear Completed, and Remove from List.](images/transfer-actions.png)

![Downloads batch with two books done, three unfinished, and the Retry Incomplete button.](images/transfers.png)

Control-click a row to see its available actions and shortcuts. From the menu, you can cancel, retry, or restart that transfer, show its partial files, copy its error, or open its saved audio with **Add to Apple Books**.

![Contextual menu for a failed demo transfer with Retry, Restart Download, Show Partial Files, and Copy Error.](images/transfer-recovery-menu.png)

![Contextual menu for a completed demo transfer highlighting Show Output in Finder and Add to Apple Books.](images/transfer-output-menu.png)

If a finished item warns that Books couldn’t open its files, use **Retry Incomplete** to try the Books step again with the saved audio.

## Remove jobs from the list

When no batch is running, click a row’s **Remove from List** button to remove that job. To remove one or more selected jobs, choose **Download Actions > Remove from List** or press Backspace or Forward Delete while the list has keyboard focus. Files already saved stay on disk.

![Demo transfer and its Remove from List button.](images/transfer-remove.png)

## Add books to the current batch

While downloads are running, select more titles from the same account in **Library**. Use **Add Selected to Queue…** from the **Download** toolbar menu or **Audiobooks > Download**. Use **Add Visible Results to Queue…** to add the books shown by your search and filters. Review the count before adding them. The added jobs use the running downloads’ destination and options. If the downloads use several folders, wait for them to finish before starting another batch. Each title can appear once in a batch.

![Library Download menu showing Add Selected to Queue and Add Visible Results to Queue.](images/download-queue.png)

## Find an earlier batch

In **Downloads**, use **Show** to switch between **Current Batch** and **Recent Batches**. DownAudible keeps up to ten earlier batches. Select a job to reveal its saved files or copy an error. When the current batch finishes, the retry commands can resume an earlier batch with its saved settings.

![Downloads with a dated demo batch selected in the Show menu.](images/transfer-history.png)

## Resume after quitting

DownAudible asks what to do if you quit while a batch is running. Choose **Keep DownAudible Open** to let it finish. Choose **Quit and Save Progress** to keep your place, then use **Retry Incomplete** in **Downloads** after reopening the app. DownAudible stores the job settings and the list of unfinished items. It resumes an audio download from a partial file when Audible confirms that the source still matches. Otherwise, it downloads that file from the start. A conversion that stopped partway through starts over.

![Quit DownAudible alert with Keep DownAudible Open and Quit and Save Progress.](images/quit-progress.png)

If DownAudible can’t save the queue, use **Keep DownAudible Open** to stay in the app or **Try Saving Again** after addressing the reported problem. **Quit Without Saving** closes the app and may leave the queue at its last saved state. Partial audio stays on disk.

![Queue save error alert with Try Saving Again and Quit Without Saving.](images/quit-save-failed.png)

## Set limits

![Jobs settings with separate download and conversion limits, request timeout and bandwidth per download.](images/jobs-limits.png)

Open **Settings > Jobs** to set simultaneous downloads and conversions. Lower these numbers if the Mac needs more room for other work. **Bandwidth per download (kbps)** applies to each running download. Choose a preset, choose **Custom** and enter a rate in **Custom bandwidth (kbps)**, or choose **Unlimited** to remove the limit. **Request timeout** sets how long DownAudible waits on a network request. Enter zero seconds to turn off the timeout.

**Continue after a job fails** lets other books in the batch run. If you turn it off, DownAudible stops starting new items after a failure. **Show detailed transfer progress** controls the progress bars and detail in **Downloads**.

![Jobs settings showing simultaneous downloads and conversions, request timeout, and bandwidth per download.](images/settings-jobs.png)

**Daily download limit** is off by default. Choose **All titles** or **Audible Plus only**, then set a **Download limit** in books, MB or GB over a rolling 24 hours. Data limits count the audio bytes fetched by successful requests. The last title can take the total over the limit because Audible may only supply its size during the download.

When a download reaches the limit, its row shows when it will check again. Waiting downloads resume automatically while DownAudible is open. To continue a saved batch after quitting, choose **Retry Incomplete**. Using an existing audio file and saving companion files do not use the limit.

![Daily download limit set to 25 books over a rolling 24 hours.](images/settings-jobs-pacing.png)

## Retry after an Audible refusal

When Audible reports a request limit, license throttle, or temporary server error, **Downloads** shows the reason and the earliest retry time. DownAudible makes one automatic retry while it remains open. Authorization and download-rights refusals need attention before you retry. Use **Retry Incomplete** to resume waiting jobs after reopening the app.

![Downloads showing an Audible request limit and the scheduled retry time for Demo Book 2.](images/transfers-audible-retry.png)

## Upload to Audiobookshelf

Audiobookshelf uploads run in a separate queue. To see their status or retry failed uploads, choose **Downloads > Audiobookshelf Uploads…**. See [Audiobookshelf](help-14-audiobookshelf.md) for connecting a server and sending new or saved books.

## Set transfer sounds and notifications

To hear each book finish, open **Settings > Notifications**, select **Book Finished** and choose **Sound Only**. Pick a sound. DownAudible plays it once after the book’s last output, even if the job finishes with a warning. Failed, cancelled and waiting jobs stay silent for this event.

**Book Finished** is off by default. To hear only this sound, leave **Queue Finished** and the other event sounds off. If you enable them, you can hear additional sounds at the end of the batch.

Open **Settings > Notifications**. Under **Transfer Events**, select **Download Completed**, **Conversion Completed**, **Download Failed**, **Conversion Failed**, **Book Finished**, or **Queue Finished**. The list shows each event’s current delivery mode. Set **Delivery** to **Off**, **Notification Only**, **Sound Only**, or **Both**. **Book Finished** and **Queue Finished** offer **Off** or **Sound Only**.

Check **macOS Notifications** at the top of the pane. Choose **Enable Notifications** to ask macOS for permission. If macOS blocks alerts or has turned off Notification Center entries, choose **Open Notification Settings** and review DownAudible’s settings there. The status updates when you return to the app. Use **Send Test Notification** to check Notification Center delivery silently. **Sound Only** works independently of macOS notification permission.

![Notifications settings with macOS permission status, transfer events, and delivery controls.](images/settings-notifications.png)

When delivery includes sound, focus the **Sound** list and use Up or Down Arrow to move between built-in chimes and macOS sounds. Each sound plays as you select it. Use **Choose Sound File…** to add or replace your own sound, then find it in the list under **Custom Sound**. Use **Play Sound** to hear the selected sound again.

![Notifications with Book Finished set to Sound Only and the sound preview controls visible.](images/notifications-sound.png)

At the end of a batch, DownAudible groups jobs by outcome and reports each outcome once. A title can finish downloading and then fail conversion. Click a transfer notification to open **Downloads** and select its jobs in the current or an earlier batch. **Queue Finished** plays after the separate event sounds. Cancelling the whole batch or reopening the app with a saved queue stays silent.

## Keep a log

In **Settings > Jobs**, choose **Errors only** to keep warnings and errors or **Transfer results** to include completed jobs. Click **Choose…** to write the log somewhere else. **Use Default Location** returns the log to DownAudible’s folder in Application Support.

![Jobs settings with Errors only selected and controls for choosing or restoring the log file.](images/jobs-log.png)

## Related chapters

[Downloading Books](help-04-downloads.md)

[Troubleshooting](help-09-troubleshooting.md)

[Settings Reference](help-12-settings.md)

## Keyboard Shortcuts

| Command | Shortcut |
| --- | --- |
| Downloads | Command–2 |
| Cancel Batch | Control–Command–Period |
| Retry Incomplete | Option–Command–R |
| Restart Incomplete Downloads… | Control–Command–R |
| Retry Selected Transfers | Control–Shift–R |
| Restart Selected Downloads… | Control–Shift–D |
| Show Output in Finder | Control–Shift–F |
| Show Partial Files | Control–Shift–P |
| Copy Error / Copy Errors | Control–Shift–E |
| Clear Completed | Control–Command–K |
| Remove from List | Control–Shift–Delete |
| Remove selected jobs when the list has focus | Backspace or Forward Delete |

[See all keyboard shortcuts](help-10-keyboard-shortcuts.md)

---

## Support DownAudible

If you like DownAudible, a donation is one way to support my work. There’s no pressure or hard sell. DownAudible is and always will be free.

[Make a donation](https://www.paypal.com/donate/?hosted_button_id=WMLX4PLED9PRE)
