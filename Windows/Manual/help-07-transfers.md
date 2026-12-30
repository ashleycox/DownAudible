# Downloads and Recovery

## Follow the current batch

During transfers, DownAudible estimates time remaining from elapsed time and job progress. Audio estimates use known durations and output bitrates, allowing 96 kbps for automatic quality. Actual sizes depend on the source and encoding.

In **General**, choose how often to hear progress or keep the app running in the system tray. Launch DownAudible again to show the hidden window. To stop the app completely, use **Quit DownAudible** on its icon. [Set up automatic transfers](help-12-settings.md).

Choose **Downloads** from the sidebar or press **Ctrl+2**. Each row names the title, job type, status, progress and details. **Cancel Batch** stops pending work and asks running jobs to stop. **Retry Incomplete** queues unfinished jobs again. A warning can appear when a job saves audio but fails to save a companion file.

![Current batch with a completed download, a running download, a waiting conversion and the progress bar.](images/transfers-active.png)

Read **Details** before retrying a job. A completed download can have a warning about a missing PDF. Check the saved audio first. To fetch only missing PDFs, choose **Audiobooks > Download > Download Missing PDFs…** in Library.

| Status | What to check |
| --- | --- |
| **Waiting** | Look for a scheduled start or retry time. Otherwise the job is waiting for a free slot. |
| **Running** | Leave DownAudible open. You can continue browsing your library. |
| **Completed** | Select the row and reveal the saved output. |
| **Warning** | Check which part succeeded before requesting another copy. |
| **Interrupted** or **Cancelled** | Retry the job when the destination is available. |
| **Failed** | Copy the error, address the cause and retry the affected job. |

The **Downloads** menu contains commands for the whole batch. To work on just one job, select its row and open **Selected Transfers**.

![Downloads menu with batch controls and the Selected Transfers submenu.](images/transfer-actions.png)

If a download was set to save somewhere else, DownAudible asks where to put it when you retry or restart. Choose **Use Current Folder** to use the folder in **Settings > Files**, or **Use Original Folder** to keep the location you chose for that download. The choice applies only to the downloads you retry.

![The folder choice shows the current destination and the folder saved for this download.](images/retry-folder.png)

Switching folders leaves the original partial audio in place. DownAudible resumes any partial audio in the new folder or starts a new download there. **Restart** asks for confirmation before removing partial audio for downloads that stay in their original folder.

![Downloads with sample jobs in completed, failed, and interrupted states, plus the batch progress bar.](images/transfers.png)

## Work with selected jobs

Select the affected rows first. To retry only a failed AAX conversion with a different activation value, choose **Retry with Activation Bytes…** and use the account that supplied the file.

![Retry with Activation Bytes shows a masked field and explains how to use the job’s saved Audible account.](images/retry-activation.png)

Open **Download Actions**, or press Shift+F10 with the transfers list focused to open its contextual menu.

![Actions for a failed job with Retry Selected Transfers and Copy Errors available.](images/transfer-recovery-menu.png)

| Command | What it does |
| --- | --- |
| **Cancel Selected Transfers** | Requests cancellation of the selected waiting or running jobs. |
| **Retry Selected Transfers** | Resumes incomplete jobs where possible and retries a failed player launch from the saved audio. |
| **Retry with Activation Bytes…** | Retries selected AAX conversions or edits with the entered activation bytes. Leave the field blank to use each job’s saved Audible account. |
| **Restart Selected Downloads…** | Removes saved partial audio and starts the selected downloads that have partial audio again. |
| **Show Output in File Explorer** | Reveals the available files saved by the selected jobs. |
| **Open in Player** | Opens saved audio in the application associated with the file type. |
| **Show Partial Files** | Opens the folders containing the selected incomplete downloads. |
| **Copy Errors** | Copies the selected errors and warnings as text. |
| **Clear Completed** | Removes successful rows from the batch you’re viewing. |
| **Remove from List** | Removes selected rows when the list is idle. Saved files stay on disk. |

To check a successful job, select it and open **Download Actions** again. The available commands depend on the files that still exist.

![Download Actions for a completed job with Show Output in File Explorer and Open in Player available.](images/transfer-output-menu.png)

## Remove jobs from the list

Wait until the queue is idle. Select the rows to remove and choose **Remove from List**, or use **Clear Completed** to remove successful rows in the displayed batch. Copy any error details you need before you remove a row. To review the files taking up space, use [Storage](help-12-settings.md#storage).

## Add more titles to a running batch

In **Library**, select more books from the account that started the downloads. Choose **Audiobooks > Download > Add Selected to Queue…** or **Add Visible Results to Queue…** and confirm the count. The added jobs use the running downloads’ destination and options. If the downloads use several folders, wait for them to finish before starting another batch. Each title appears once in the batch.

![Download menu with commands for selected books, visible results, missing files and the whole library.](images/download-menu.png)

## Earlier batches and quitting

Use **Show** to switch between the current batch and up to ten recent batches. You can reveal the files or copy an error from an earlier batch. After the current batch finishes, retry jobs in an earlier batch with their saved settings, clear successful rows, or remove selected jobs. Removing the last job removes the earlier batch from **Show**.

![Downloads showing an earlier batch selected by date and job count.](images/transfer-history.png)

## Resume after quitting

If a batch is running when you close the app, choose **Keep DownAudible Open** to let it finish or **Exit and Save Progress** to stop work and keep your place. When you reopen the app, choose **Retry Incomplete**. DownAudible resumes matching partial downloads and starts incomplete conversions again.

If **Could Not Save Progress** appears, check the available space on the drive containing your profile. **Try Saving Again** retries the save. **Keep DownAudible Open** returns to the app so you can investigate. Choose **Exit Without Saving** only if you accept losing the latest queue changes.

If you need to start a download from the beginning, use [Restart Incomplete Downloads](help-04-downloads.md#continue-an-interrupted-download) from Library. Check the destination and the selected book before confirming. The saved partial audio for that download will be discarded.

![Restart dialog with Download audio selected, the original destination and the Restart button.](images/download-restart.png)

## Limits, feedback and logs

In **File > Settings… > Jobs**, set the number of simultaneous downloads and conversions. **Bandwidth per download** applies to each download. Set it to zero for unlimited bandwidth. **Request timeout** is in seconds. Use zero to turn it off. Turn off **Continue after a job fails** to stop starting further jobs after a failure.

![Simultaneous downloads and conversions, per-download bandwidth and request timeout controls.](images/jobs-limits.png)

![Jobs settings showing simultaneous downloads, bandwidth, timeout, and the daily download limit set to Off.](images/settings-jobs.png)

Under **Download pacing**, set **Daily download limit** to **All titles** or **Audible Plus only**. The Plus setting applies to titles Audible identifies as part of Plus. Set **Download limit** and **Unit** to count books, MB, or GB within the last 24 hours. **Off** is the default.

![Jobs settings with a daily limit of ten books for all titles.](images/jobs-pacing.png)

At the limit, new audio downloads wait and the queue shows when they can resume. They resume automatically while DownAudible is open. Use **Retry Incomplete** after reopening the app. Downloads already receiving audio can finish, so the data used can go over the amount you chose. Companion-only downloads and local conversions can continue. The data limit counts newly received audio from successful requests, including the new bytes in a resumed download. Audio already saved locally is excluded.

![Downloads showing one completed book and one book waiting until the daily limit allows it to resume.](images/transfers-pacing.png)

## Retry after an Audible refusal

If Audible explicitly reports too many requests, a throttled licence, or temporary service unavailability, DownAudible pauses requests for that profile. The affected row shows **Next retry** with a time. DownAudible tries each affected job again once while open. After another refusal, review the failure in **Downloads** and use **Retry Incomplete** when ready. Account authorization and entitlement failures show the reason and wait for you to resolve it.

![Downloads showing a job waiting after an Audible request limit, with the next retry time in Details.](images/transfers-refusal.png)

## Set transfer sounds and notifications

To hear each book finish, open **Settings > Notifications**, select **Book Finished** and choose **Sound Only**. Pick a sound. DownAudible plays it once after the book’s last output, even if the job finishes with a warning. Failed, cancelled and waiting jobs stay silent for this event.

**Book Finished** is off by default. To hear only this sound, leave **Queue Finished** and the other event sounds off. If you enable them, you can hear additional sounds at the end of the batch.

In **Notifications**, choose the delivery and sound for each transfer event. **Send Test Notification** posts a sample notice. See [Notifications](help-12-settings.md#notifications) for desktop controls. Select **Custom Sound**, then **Choose Audio…** to use your own sound. DownAudible groups completed and failed jobs at the end of each batch. Clicking a transfer notification opens its batch.

![Notifications settings with choices for delivery, sounds and a test notification.](images/settings-notifications.png)

Choose the sound for each event separately. For example, choose a different sound for a failed conversion and a finished queue so you can tell them apart while working in another app.

![Transfer Events with Book Finished set to Sound Only and Bright Ping selected.](images/notifications-sound.png)

## Keep a log

In **Jobs**, set **Log** to **Errors only** to record warnings and failures, or **Transfer results** to include successful transfers. Choose a regular file in an existing folder for a custom log. **Use Default Location** returns the log to DownAudible’s per-user data folder.

![Log level, Log file, Browse and Use Default Location in Jobs settings.](images/jobs-log.png)

## Keyboard shortcuts

| Command | Shortcut |
| --- | --- |
| Show Downloads | Ctrl+2 |
| Cancel Batch | Ctrl+Period |
| Retry Incomplete | Ctrl+Alt+R |
| Open actions for selected rows | Shift+F10 in the transfer list |
| Copy Errors | Ctrl+Shift+E in the transfer list |

## Related chapters

- [Audiobookshelf](help-14-audiobookshelf.md) covers the separate queue for sending saved books to your server.
- [Downloading Books](help-04-downloads.md)
- [Troubleshooting](help-09-troubleshooting.md)
- [Keyboard Shortcuts](help-10-keyboard-shortcuts.md)

## Support DownAudible

If you like DownAudible and you’d like to support my work, you can [make a donation](https://www.paypal.com/donate/?hosted_button_id=WMLX4PLED9PRE). There’s no pressure or hard sell. DownAudible is and always will be free.
