# Replay, transcribe and back up

[Project home](../README.md) · [简体中文](Review.zh-CN.md)

Start on **时间线** (Timeline). Notes and recordings stay on the iPhone unless you choose to share them or authorize remote processing. The encrypted text backup does not contain audio.

## Find and replay a passage

Exit the demo and open a recording in **时间线**. Tap the waveform or drag the slider to seek, skip 10 seconds in either direction, or choose a playback speed from 0.75× to 2×. Tap the star to save the recording to **收藏** (Favorites).

Use the magnifying glass to search across dates. Separate keywords with spaces to match all of them, for example `天文学 14:30`. Narrow the results to favorites, marked recordings, all recordings, written notes, recordings awaiting transcription or recordings with a resume point. Tap a result to open it directly.

Chinese keyboards can also use full-width times such as `１４：３０` and dates such as `2026年12月26日`.

DayEcho saves a single unfinished note on your iPhone. After **草稿已存到本机** appears, you can leave the editor and choose **继续写手记** to resume. A draft stays out of search, exports and summaries until you tap **保存**.

In **日志**, tap **导出当天原文** to share the selected text for that day. This works offline, with or without an AI summary.

## Find the words behind a question

Open the magnifying glass and tap **问记录**. For example, ask “离散数学作业什么时候交” to look for a discrete math assignment deadline. Your iPhone searches original transcripts and notes selected for journal use. It shows up to eight sources with a contiguous excerpt of up to 180 characters each. Regular search still shows excluded records.

- The date filter uses the recording or note date. A retrospective question starting with “昨天” can select yesterday automatically. Choose another range or the timeline date from the menu. A future meeting may have been discussed on an earlier day.
- Open **部分匹配** to see partial matches and missing keywords. Check who spoke and whether a later decision changed the original plan.
- Tap **定位回听** to open a timed passage. When timing is unavailable, open the recording or note directly. Typing a question and browsing these sources works offline without invoking a model or saving question history.

### Ask Codex about selected excerpts

1. [Pair your Mac](Mac.md), then tap **选原文问 Codex** in the local results. Select up to five excerpts. Nothing is preselected. Include later changes if an arrangement has moved. The review button checks the Mac service without sending your question.
2. Read the question, times and exact excerpts. Return to adjust them or tap **仅本次发送** to send this selection to OpenAI via your Mac. The app leaves audio, journals, automatic summaries and ongoing permissions unchanged. It never switches to a paid API for questions.
3. Tap each quote to read its context. DayEcho verifies the wording against the selected text. The interpretation can still be wrong. An ambiguous quote or missing timing opens the original without seeking. Insufficient evidence may produce no answer.

Use the updated Mac service with a signed-in Codex subscription. A new question shares the daily limit with journal generation. Closing the view stops waiting. A submitted request can still consume quota. DayEcho keeps no question history. The Mac can reuse an identical answer in memory for up to ten minutes. A restart, eviction or failure can mean another call on resubmission.

## Find a recording from a busy day

When the timeline has more than one item, tap **全天** to choose a time of day or **类型** to filter by bookmarks, favorites, notes or transcription status. Tap **从早到晚** to put recent items first. DayEcho remembers this order.

- Tap **续听** to find recordings with a saved playback position. The search sheet offers the same filter across dates.
- Filtering only changes what is displayed. It does not authorize transcription or change the text included in a summary. Changing dates clears both filters.
- A manually added note or imported recording is revealed after saving, even if the current filter would hide it. Incoming Watch transfers do not reset your filters.

[Morning recordings](../Screenshots/TimelineResume.png) · [Resume across dates](../Screenshots/SearchResume.png) · Sample data.

## Listen across the parts of a class

On Apple Watch, DayEcho splits long recordings into files of up to about five minutes. On iPhone, open a linked recording and tap **连续片段** to see the parts in order, with transcript previews, bookmarks and resume positions. Pick a part, then tap play in the detail screen.

- Enable **播完接下一段** to continue at the start of the next part when the current one finishes. This switch is off by default. Closing the detail screen, editing the transcript or an audio interruption turns it off. New arrivals stay outside the current playback queue.
- Only new recordings with explicit split information can link. A silence that closes the recording, a date boundary, a missing part or a separate recording breaks the sequence. Earlier recordings and imported files stay separate. Each recording keeps its own sharing preferences.

[All parts](../Screenshots/LessonParts.png) · [Resume a part](../Screenshots/LessonResume.png) · Sample data.

## Find a sentence in a long recording

Open a linked recording, tap **连续片段 → 全文** and enter a phrase or the clock time of the recording, such as `09:12`. Tap the play icon beside a passage to hear it. If timestamps are unavailable or you have edited the transcript, playback starts at the beginning of that part. Search can follow a word across two neighboring passages. It stops at a missing transcript.

- Clear the search to export text. The button shows the number of included, transcribed parts. The exported text retains part numbers and recording times. It contains no audio, favorites, bookmarks or playback positions.
- Excluded text is searchable on this phone and labeled **不导出**. Open the reader again to include parts that arrived while you were reading. Review the text before sharing.

[Read the transcript](../Screenshots/ClassTranscript.png) · [Find a phrase](../Screenshots/ClassFind.png) · Fictional astronomy class.

## On-device transcription and replay

DayEcho checks for locally available Mandarin speech models. It prefers the long-form model when both are installed. It can use Apple's [on-device dictation module](https://developer.apple.com/documentation/speech/dictationtranscriber) when the long-form model is unavailable. Support varies by device and locale.

- **Waiting for a model.** In Settings, tap **准备本地中文模型** to [start the download](../Screenshots/Model.png). You can cancel it without deleting recordings. When the model is ready, the queue resumes on iPhone. The app never switches to the paid transcription service on its own.
- **Find the right moment.** For a newly transcribed recording with timing data, open **按段回听**. Search for a phrase or time, then tap a passage to play from its start. A matching word from a timeline search carries over to **定位搜索结果** in the recording.
- **After an edit.** Saving corrected text clears transcript timing but keeps your bookmarks. Removing the audio clears both. Older recordings and transcripts without usable timing still have the waveform and playback slider while audio is present. Time markers stay on the device and are excluded from summaries and text backups.

<p align="center">
  <img src="../Screenshots/Sections.png" width="245" alt="A list of six timed passages on an iPhone">
  &nbsp;
  <img src="../Screenshots/Jump.png" width="245" alt="Searching for M42 locates a passage at 06:09">
</p>
<p align="center">Simulated timings and a fictional astronomy lesson</p>

## Resume interrupted transcription

When you leave the example journal or return to the app, DayEcho resumes pending on-device transcription. If the previous recognizer is still stopping, new requests wait for it and start a single replacement.

- With uploads off, audio stays on iPhone. You can save notes while a transcript is being prepared. DayEcho checks for edits, deletions and changes to the summary selection before committing the result.
- With cloud transcription enabled, a failed connection check leaves the recording on iPhone until the Mac reconnects. If cancellation interrupts a submission and the result is unknown, open that clip and review it before choosing **重试转写**. Retrying may use additional API credit.

On iPhone, a long journal can reuse unchanged history across consecutive transcription saves. Each finished recording still gets a complete, atomic save. An edit, deletion, new note or memory warning clears the temporary cache. The journal format stays the same.

## Retry selected recordings

On the timeline, choose a date and optionally filter by time or type, then tap **选择重试**. Only failed recordings in the filtered results appear. For multiple dates, open **设置 → 重新转写**. A list spanning multiple dates starts with nothing selected. Use **选当天** for one date or select individual clips.

- **On iPhone.** Review the clips and duration, then tap the blue **在 iPhone 转写** button. With larger accessibility text, look for **本机转写** and scroll to the end if needed. This attempt stays on the phone even if uploads are enabled. If the Mac is offline, use **改为本机转写** on the timeline to move selected waiting clips to the phone.
- **Cloud.** This choice requires an existing upload grant and at least one eligible recording. Check the number of clips and the duration before confirming. Audio marked device-only and recordings over 15 minutes stay on iPhone. Sending audio to OpenAI can use API credit. Summary participation is a separate choice.
- New failures do not join a selection already on screen. If a selected clip has been corrected, deleted or started processing, close the list and choose again.

<p align="center">
  <img src="../Screenshots/RetrySelection.png" width="29%" alt="Review selected recordings on iPhone">
  &nbsp;&nbsp;
  <img src="../Screenshots/RetryDays.png" width="29%" alt="Select recordings across dates">
</p>

<p align="center">Synthetic clips on the iPhone simulator</p>

## Transcribe one recording on your paired Mac

1. Follow the [Mac setup guide](../Server/README.md#在-mac-本机用-whisper-转写) to install open-source Whisper and the multilingual small model. Choose option 5 in `Server/Start.command`, confirm, and leave it running. Check the pairing in iPhone settings.
2. If iPhone transcription failed or the Mandarin model is unavailable, open a recording without text and choose **在 Mac 本机转写…**. Recordings restricted to the phone, restored from backup, in progress or already transcribed are ineligible. Each request accepts one AAC M4A up to 15 minutes and 24 MB.
3. Get permission from everyone recorded. Tap **仅发送这一段** to send this audio over the encrypted connection to your Mac. Keep the sheet open. Stopping the wait cannot retract audio already sent.
4. Review the preview. Tap **采用这份转写** to save the Simplified Chinese text, or close it to discard the result. Multiple valid time points enable replay by passage. Check names, dates and places against the audio.

This action leaves cloud transcription and automatic summaries off if they were off. Accepting preserves audio, bookmarks and existing summary choices. If text processing was already authorized, its settings still apply. Exclude the recording from summaries first to keep its text on the phone.

## Dates and long recordings

Tap the date above the timeline. Dots mark days with entries. Choose **有记录** (Recorded days) to jump to an earlier day and see which journals need an update. Demo mode hides your personal dates.

Choose **导入录音** (Import Recording) from the plus menu or the empty timeline. Pick a file, check the date and time, and choose whether the transcript can be used in a journal. The file's modification time can differ from the recording time.

| Input | Saved on iPhone | Transcription |
| --- | --- | --- |
| M4A | A copy of the original file | On-device by default. The separate API option requires prior authorization, AAC audio, at most 15 minutes and at most 24 MB. |
| MP3, WAV, CAF | An AAC-encoded M4A copy | On-device only, including retries. Text summaries have a separate setting. |

Conversion supports mono and stereo recordings at common rates from 8 to 48 kHz. Keep the source if you need the original format. You can cancel a long conversion before it finishes. A recording appears only after the whole copy is ready. Renaming a video or another format to M4A does not convert it.

[Import preview](../Screenshots/Convert.png) · [Conversion progress](../Screenshots/ConversionProgress.png) · Sample recordings.

Recordings lasting at least a minute remember the playback position when you leave the detail screen or pause away from either end. Choose **回到开头** (Start over) to clear it.

## Save a recording to Files

Open a recording on the timeline and tap **导出录音**. Select a destination in Files and tap **保存**. Choose **On My iPhone** for a local copy. A cloud folder may sync the copy to another service.

- The copy contains the M4A audio and any metadata already embedded in the file. DayEcho does not add your transcript, journal, bookmarks or playback position to it. The suggested filename uses the recording date and time.
- Verify the copy before deleting the original. To use it again in DayEcho, import it as a new recording. The text backup does not contain this audio.
- While editing text, a late transcription is shown separately for review. Adding spaces or blank lines only at the beginning or end keeps the current journal and queued summary unchanged.

[Recording details](../Screenshots/RecordingExport.png) · [Reimport a copy](../Screenshots/RecordingReimport.png) · Sample data.

## Review audio storage

Open **设置 → 数据与隐私 → 录音空间**. The total covers recordings currently attached to this iPhone's timeline. Files are listed largest first. The default date range shows recordings older than 30 calendar days, with nothing preselected.

- Change the date range to see other recordings. This clears your selection. Favorites, bookmarked clips, recordings with a resume point, and clips without a finished transcript stay out of bulk cleanup.
- Review the size, timestamp and text before confirming. Only the selected audio and playback timing are removed. The text, journal, tasks and privacy choices are preserved. There is no scheduled deletion.
- A text backup cannot restore audio. Keep a separate copy of any recording you want to keep.

[Storage overview](../Screenshots/Storage.png) · [Review and cancel](../Screenshots/StorageConfirm.png) · Sample data.

## If your journal cannot open

DayEcho pauses transfers, cleanup and summaries when the local index is unreadable, or when a recording is both active and marked for deletion. Keep the app installed. Unlock your iPhone, check available storage and tap **重新读取** (Read again). A retry reopens the original file if it is available again. It cannot reconstruct damaged data.

A batch containing several copies of the same Watch clip now writes one verified audio file. The iPhone acknowledges the clip only after the file and the journal are saved. At larger accessibility text sizes, the draft button places the date below the title.

## Back up and restore text

Backups preserve the inclusion setting. If identical records have different settings, the preview counts existing records that will be excluded. Restoring never re-enables excluded records. Files with exclusions require DayEcho 1.7 or later. Other files stay compatible with 1.6.

Before reinstalling or changing phones, open **设置 → 文字备份与恢复** (Settings → Text Backup and Restore). Choose **创建加密备份**, set a password of at least ten characters, and save the `.dayecho` file in Files. A local folder on the same phone will not help if the phone is lost. Keep a separate copy in a trusted location and keep the password separately. DayEcho cannot recover a lost password.

- Backups include saved notes, transcripts, favorites, journals, task progress, and calendar status markers. Audio, untranscribed clips, drafts, pairing credentials, and pending requests stay out of the file.
- Choose **从文件恢复** (Restore from Files) and enter the password. Check the preview before confirming. The app keeps existing edits and journals and skips IDs marked as deleted on this device. An older backup on a clean install may contain records deleted since the backup was made.
- Restoring does not create calendar events. The app cancels waiting requests affected by newly restored text. Days containing restored text are excluded from automatic summaries. You can still request a summary for a particular day.
- Backup files have a 32 MB limit. The implementation uses [Apple CryptoKit AES-GCM](https://developer.apple.com/documentation/cryptokit/aes/gcm) and PBKDF2-HMAC-SHA256 with a random salt and 600,000 iterations. See the [OWASP work factor guidance](https://cheatsheetseries.owasp.org/cheatsheets/Password_Storage_Cheat_Sheet.html#pbkdf2).

<p align="center">
  <img src="../Screenshots/Scope.png" width="29%" alt="Class notes selected and a personal entry excluded">
  &nbsp;&nbsp;
  <img src="../Screenshots/Tasks.png" width="29%" alt="Tasks across several days">
  &nbsp;&nbsp;
  <img src="../Screenshots/Restore.png" width="29%" alt="Preview of records to restore">
</p>

<p align="center">Fictional records in the simulator</p>

---

[Record and sync with Apple Watch](Recording.md) · [Journals, tasks and plans](Journal.md) · [Connect a Mac](Mac.md)
