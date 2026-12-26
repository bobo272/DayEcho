# DayEcho · 拾声

**English** · [简体中文](README.zh-CN.md)

Record a class or conversation on Apple Watch with everyone's permission. Play it back, transcribe it, and correct the transcript on your iPhone. When you want a recap, a paired Mac can use Codex to turn the day's text into a journal entry, notes with links to the original passages, a task list, and a plan for tomorrow.

<p align="center">
  <img src="Screenshots/Timeline.png" width="31%" alt="Timeline with the day's recording duration">
  &nbsp;&nbsp;
  <img src="Screenshots/Journal-Dark.png" width="31%" alt="Journal in dark mode with links to the original passages">
</p>

<p align="center">Fictional class notes in the iPhone simulator</p>

## How it works

| Device | What you can do | Where the data goes |
| --- | --- | --- |
| Apple Watch | Start and stop recording manually. Choose speech detection or continuous recording. | The watch sends clips to the paired iPhone and removes each local copy after the phone confirms receipt. |
| iPhone | Transcribe Mandarin on the device, play audio with a waveform, edit and search transcripts, write notes, and export text. | Records stay on the phone by default. Text summaries and cloud transcription have separate opt-in controls. |
| Mac (optional) | Receive authorized requests over HTTPS and process them with the Codex CLI or a separately configured API. | The recommended setup, Plan A, rejects audio uploads and sends only the text you authorize to Codex. |

**Get everyone's consent before recording.** Speech detection keeps the microphone active during silence. It can reduce the amount of saved audio, but battery savings vary. watchOS can interrupt background recording. Before an important session, record a short clip, let it sync, and play it back. Stop recording when you're done.

## Try the demo

Use a Mac with Xcode 27, the iOS and watchOS SDKs, and Python 3.9 or later. In Xcode, install an iOS 26 or newer simulator runtime and create a simulated iPhone.

Run this command from the repository root. The demo works without a development team, Codex account, or API key.

```sh
./Preview.command
```

The app interface is in Simplified Chinese. Open **时间线** (Timeline), switch to **日志** (Journal), then tap **原文** (Source) to read the passage behind a note. Use physical devices to test the microphone, watch sync, speech model availability, and battery life.

## Install on your devices

You'll need an iPhone running iOS 26 or later and a paired Apple Watch running watchOS 11 or later. This repository distributes source code. Build and sign your own copy on your Mac.

1. Copy the local configuration template. Set `DAYECHO_ID` to a unique reverse-DNS bundle identifier. Uncomment `DEVELOPMENT_TEAM` and enter your team ID, or select the team in Xcode. The project derives the watch app's bundle identifier automatically.

   ```sh
   cp Config/Local.xcconfig.example Config/Local.xcconfig
   ```

2. Open [DayEcho.xcodeproj](DayEcho.xcodeproj) and sign in to Xcode with your Apple Account. Use the same team and automatic signing for both `DayEcho` and `DayEchoWatch`. Follow the prompts to pair and trust your devices and enable Developer Mode.
3. Run the `DayEcho` scheme on your iPhone. If the companion app doesn't install automatically, run `DayEchoWatch` on the paired watch. Open both apps and check **设置 → Apple Watch** (Settings → Apple Watch) on the phone.
4. In **设置**, check whether the on-device Mandarin model is available. Tap **准备本地中文模型** to download it if needed. Record a short test on the watch, stop, and wait for the clip to sync. Play it back and edit the transcript on the phone.

Provisioning profiles for a free Personal Team expire after seven days. Keep the same team and bundle identifiers when you renew. Export important records before installing the new build over the existing one. See Apple's [developer account overview](https://developer.apple.com/help/account/basics/about-your-developer-account/) and [device pairing guide](https://developer.apple.com/documentation/xcode/managing-your-simulated-and-physical-devices-in-device-hub/).

### First use

Open **使用前检查** on an empty timeline or in Settings. You can start with a typed note or import a recording on iPhone alone.

- **Watch.** If installation is pending, use the paired iPhone’s [Watch app](https://support.apple.com/en-us/109023). Check **My Watch → Apps → Available Apps**, then tap **Install** beside DayEcho. Once installed, try a short recording with consent. Stop it and play it back on iPhone to verify the transfer.
- **Transcription.** Check the Mandarin model and download it if offered. You can keep the audio and enter text manually if the model is unavailable.
- **Journal.** Check the Mac connection and the processing method before sending text. The checklist distinguishes a single Codex request, ongoing access and metered API processing. Opening the checklist does not start recording or grant upload permission.

[Pending installation](Screenshots/SetupGuide.png) · [Ready for one Codex request](Screenshots/SetupReady.png) · Simulated states.

## Find and replay a passage

Exit the demo and open a recording in **时间线**. Tap the waveform or drag the slider to seek, skip 10 seconds in either direction, or choose a playback speed from 0.75× to 2×. Tap the star to save the recording to **收藏** (Favorites).

Use the magnifying glass to search across dates. Separate keywords with spaces to match all of them, for example `天文学 14:30`. Narrow the results to favorites, marked recordings, all recordings, written notes, recordings awaiting transcription or recordings with a resume point. Tap a result to open it directly.

Chinese keyboards can also use full-width times such as `１４：３０` and dates such as `2026年12月26日`.

DayEcho saves a single unfinished note on your iPhone. After **草稿已存到本机** appears, you can leave the editor and choose **继续写手记** to resume. A draft stays out of search, exports and summaries until you tap **保存**.

In **日志**, tap **导出当天原文** to share the selected text for that day. This works offline, with or without an AI summary.

### Find a recording from a busy day

When the timeline has more than one item, tap **全天** to choose a time of day or **类型** to filter by bookmarks, favorites, notes or transcription status. Tap **从早到晚** to put recent items first. DayEcho remembers this order.

- Tap **续听** to find recordings with a saved playback position. The search sheet offers the same filter across dates.
- Filtering only changes what is displayed. It does not authorize transcription or change the text included in a summary. Changing dates clears both filters.
- A manually added note or imported recording is revealed after saving, even if the current filter would hide it. Incoming Watch transfers do not reset your filters.

[Morning recordings](Screenshots/TimelineResume.png) · [Resume across dates](Screenshots/SearchResume.png) · Sample data.

### Listen across the parts of a class

On Apple Watch, DayEcho splits long recordings into files of up to about five minutes. On iPhone, open a linked recording and tap **连续片段** to see the parts in order, with transcript previews, bookmarks and resume positions. Pick a part, then tap play in the detail screen.

- Enable **播完接下一段** to continue at the start of the next part when the current one finishes. This switch is off by default. Closing the detail screen, editing the transcript or an audio interruption turns it off. New arrivals stay outside the current playback queue.
- Only new recordings with explicit split information can link. A silence that closes the recording, a date boundary, a missing part or a separate recording breaks the sequence. Earlier recordings and imported files stay separate. Each recording keeps its own sharing preferences.

[All parts](Screenshots/LessonParts.png) · [Resume a part](Screenshots/LessonResume.png) · Sample data.

### Find a sentence in a long recording

Open a linked recording, tap **连续片段 → 全文** and enter a phrase or the clock time of the recording, such as `09:12`. Tap the play icon beside a passage to hear it. If timestamps are unavailable or you have edited the transcript, playback starts at the beginning of that part. Search can follow a word across two neighboring passages. It stops at a missing transcript.

- Clear the search to export text. The button shows the number of included, transcribed parts. The exported text retains part numbers and recording times. It contains no audio, favorites, bookmarks or playback positions.
- Excluded text is searchable on this phone and labeled **不导出**. Open the reader again to include parts that arrived while you were reading. Review the text before sharing.

[Read the transcript](Screenshots/ClassTranscript.png) · [Find a phrase](Screenshots/ClassFind.png) · Fictional astronomy class.

### Stop after one class

On the Watch, open **录音设置 → 本次时长** (Recording settings → Duration). Choose 30, 45, 60, 90 or 120 minutes. Start the recording yourself after getting everyone's permission. The next recording returns to manual stop after this one starts.

- The countdown measures captured microphone audio, including silence in both modes. It starts when capture begins. The app stops accepting new samples at the limit and finishes the current file. You can still stop early.
- An interruption or battery protection can end a session sooner. This is not a wall-clock alarm. Starting a new session always needs confirmation.

[Time left](Screenshots/WatchTimed.png) · [Last second](Screenshots/WatchEnding.png) · Layout previews rendered with sample data.

### Mark a passage during class

Tap the orange bookmark on the Watch while audio is being saved. The Watch marks the most recent audio in that clip. A tap during silence in speech mode leaves the microphone mode and the saved audio unchanged. If no audio is being saved yet, wait until you see **正在保存人声**.

- On the iPhone waveform, orange lines show the marked points. Tap the bookmark during playback to add another one.
- Open **录音重点** and select a time. Playback starts five seconds before the mark, or at the start of the clip. Swipe left on a mark to remove it. Use the **重点** filter in search to find marked recordings across dates.
- Each file holds up to 60 marks, one per second. Marks survive text corrections, disappear with the audio, and stay out of text backups and summaries.

<p align="center">
  <img src="Screenshots/MarksWave.png" width="240" alt="Orange bookmarks on the waveform">
  &nbsp;
  <img src="Screenshots/MarksList.png" width="240" alt="A lecture bookmark list with text and time">
  &nbsp;
  <img src="Screenshots/Watch-Recording-Layout.png" width="165" alt="Watch layout with the bookmark button on the left">
</p>
<p align="center">Synthetic lecture and waveform on iPhone Simulator. Watch layout rendered on Mac.</p>

### On-device transcription and replay

DayEcho checks for locally available Mandarin speech models. It prefers the long-form model when both are installed. It can use Apple's [on-device dictation module](https://developer.apple.com/documentation/speech/dictationtranscriber) when the long-form model is unavailable. Support varies by device and locale.

- **Waiting for a model.** In Settings, tap **准备本地中文模型** to [start the download](Screenshots/Model.png). You can cancel it without deleting recordings. When the model is ready, the queue resumes on iPhone. The app never switches to the paid transcription service on its own.
- **Find the right moment.** For a newly transcribed recording with timing data, open **按段回听**. Search for a phrase or time, then tap a passage to play from its start. A matching word from a timeline search carries over to **定位搜索结果** in the recording.
- **After an edit.** Saving corrected text clears transcript timing but keeps your bookmarks. Removing the audio clears both. Older recordings and transcripts without usable timing still have the waveform and playback slider while audio is present. Time markers stay on the device and are excluded from summaries and text backups.

<p align="center">
  <img src="Screenshots/Sections.png" width="245" alt="A list of six timed passages on an iPhone">
  &nbsp;
  <img src="Screenshots/Jump.png" width="245" alt="Searching for M42 locates a passage at 06:09">
</p>
<p align="center">Simulated timings and a fictional astronomy lesson</p>

### Choose which text to summarize

Suppose you recorded a class and wrote a personal note at lunch. Open **日志 → 整理范围** (Journal → Included records), search by keyword or time and deselect the lunch note. **导出所选原文** exports the selected text offline so you can review it before requesting a summary.

- You can also change inclusion from the timeline context menu, in a record, when writing a note or when importing audio. Including a record still requires separate permission for text processing. Bulk changes affect only the listed records. Future arrivals keep their defaults.
- Excluded text stays out of new summaries, queued requests, automatic summaries and bulk transcript exports. A change to the pending text cancels that one-time request. The app cannot recall a submitted request. It keeps earlier journals locally and hides the share button if they used a now-excluded record.
- Audio transcription has its own setting. To keep processing on your iPhone, turn off **使用 OpenAI 转写** and **允许 AI 整理文字** and avoid one-time submissions and manual sharing. Excluded records remain searchable and available for individual sharing and encrypted backups.

### Share one class note

Tap the share icon beside a title in **课程与对话** (Classes and conversations). The preview starts with just that note. The **分享** button below the journal starts with just the journal text.

- Expand **分享内容** to choose individual notes, tasks and calendar drafts. Select **全选** for the full entry. Check the exact text in **文字预览**. Choose plain text for a message or Markdown for headings and checkboxes, then tap **分享所选文字** to open the system share sheet.
- The app adds no recordings, raw transcripts or source IDs. A generated note may itself mention private details. If its sources change during review, reopen the preview. Journals using excluded text cannot be shared through this menu until regenerated with the new scope.

[A single note](Screenshots/NoteOnly.png) · [Choose what to include](Screenshots/SelectNotes.png) · Sample data.

### See tasks and plans across journals

In **日志** (Journal), tap the checklist in the top bar. **待办与日程** combines tasks from all journals with draft plans starting today. A plan written last night for this morning appears under **今天**, even when today's journal is still empty.

- Groups follow deadlines and planned start times in your local time zone. Tasks without a deadline stay under **未定时间**. Tap a circle to check off a task. Expand **已完成** to undo it. Tap a title to open the source journal.
- Use the calendar button on a future draft, review the event, and confirm in the system editor. Cancelling leaves the draft untouched. DayEcho remembers that you saved it and shows the original draft time. It cannot see later edits or deletions in Calendar.
- If you excluded a source after summarizing it, that journal stays out of this view until you regenerate it with the new selection. The checklist works offline and sends no requests.

<p align="center">
  <img src="Screenshots/Agenda.png" width="240" alt="Upcoming tasks and draft events">
  &nbsp;
  <img src="Screenshots/Agenda-Dark.png" width="240" alt="Dark appearance with larger text">
</p>

### Reschedule a draft

Use **改期** in the journal or agenda when a draft's start time has passed. Pick a new date and time, then select **在日历中确认** to review it in the system editor. You can cancel at either step. The suggested time is the next quarter hour. DayEcho does not check your availability or read existing events.

- Future drafts still open the system editor directly. If a source was corrected or excluded, regenerate the journal before adding the draft.
- After a confirmed save, DayEcho keeps the original draft time and marks it **已加入日历**. Check Calendar for the actual time.

[Choose a new time](Screenshots/ChangeTime.png) · [Draft states](Screenshots/PlanStatus.png) · Sample data.

### Search summaries and manage tasks

In **查找记录** (Search), choose **全部** (All) to include journal entries and tasks. Open **日志与纪要** to find a phrase from a class summary or a proposed plan. **待办事项** shows unfinished tasks in order of due date, followed by undated and completed items. Tap the circle to change a task's status or the title to open its source journal.

### Save a recording to Files

Open a recording on the timeline and tap **导出录音**. Select a destination in Files and tap **保存**. Choose **On My iPhone** for a local copy. A cloud folder may sync the copy to another service.

- The copy contains the M4A audio and any metadata already embedded in the file. DayEcho does not add your transcript, journal, bookmarks or playback position to it. The suggested filename uses the recording date and time.
- Verify the copy before deleting the original. To use it again in DayEcho, import it as a new recording. The text backup does not contain this audio.
- While editing text, a late transcription is shown separately for review. Adding spaces or blank lines only at the beginning or end keeps the current journal and queued summary unchanged.

[Recording details](Screenshots/RecordingExport.png) · [Reimport a copy](Screenshots/RecordingReimport.png) · Sample data.

### Review audio storage

Open **设置 → 数据与隐私 → 录音空间**. The total covers recordings currently attached to this iPhone's timeline. Files are listed largest first. The default date range shows recordings older than 30 calendar days, with nothing preselected.

- Change the date range to see other recordings. This clears your selection. Favorites, bookmarked clips, recordings with a resume point, and clips without a finished transcript stay out of bulk cleanup.
- Review the size, timestamp and text before confirming. Only the selected audio and playback timing are removed. The text, journal, tasks and privacy choices are preserved. There is no scheduled deletion.
- A text backup cannot restore audio. Keep a separate copy of any recording you want to keep.

[Storage overview](Screenshots/Storage.png) · [Review and cancel](Screenshots/StorageConfirm.png) · Sample data.

### If your journal cannot open

DayEcho pauses transfers, cleanup and summaries when the local index is unreadable, or when a recording is both active and marked for deletion. Keep the app installed. Unlock your iPhone, check available storage and tap **重新读取** (Read again). A retry reopens the original file if it is available again. It cannot reconstruct damaged data.

A batch containing several copies of the same Watch clip now writes one verified audio file. The iPhone acknowledges the clip only after the file and the journal are saved. At larger accessibility text sizes, the draft button places the date below the title.

### Back up and restore text

Backups preserve the inclusion setting. If identical records have different settings, the preview counts existing records that will be excluded. Restoring never re-enables excluded records. Files with exclusions require DayEcho 1.7 or later. Other files stay compatible with 1.6.

Before reinstalling or changing phones, open **设置 → 文字备份与恢复** (Settings → Text Backup and Restore). Choose **创建加密备份**, set a password of at least ten characters, and save the `.dayecho` file in Files. A local folder on the same phone will not help if the phone is lost. Keep a separate copy in a trusted location and keep the password separately. DayEcho cannot recover a lost password.

- Backups include saved notes, transcripts, favorites, journals, task progress, and calendar status markers. Audio, untranscribed clips, drafts, pairing credentials, and pending requests stay out of the file.
- Choose **从文件恢复** (Restore from Files) and enter the password. Check the preview before confirming. The app keeps existing edits and journals and skips IDs marked as deleted on this device. An older backup on a clean install may contain records deleted since the backup was made.
- Restoring does not create calendar events. The app cancels waiting requests affected by newly restored text. Days containing restored text are excluded from automatic summaries. You can still request a summary for a particular day.
- Backup files have a 32 MB limit. The implementation uses [Apple CryptoKit AES-GCM](https://developer.apple.com/documentation/cryptokit/aes/gcm) and PBKDF2-HMAC-SHA256 with a random salt and 600,000 iterations. See the [OWASP work factor guidance](https://cheatsheetseries.owasp.org/cheatsheets/Password_Storage_Cheat_Sheet.html#pbkdf2).

<p align="center">
  <img src="Screenshots/Scope.png" width="29%" alt="Class notes selected and a personal entry excluded">
  &nbsp;&nbsp;
  <img src="Screenshots/Tasks.png" width="29%" alt="Tasks across several days">
  &nbsp;&nbsp;
  <img src="Screenshots/Restore.png" width="29%" alt="Preview of records to restore">
</p>

<p align="center">Fictional records in the simulator</p>

### Dates and long recordings

Tap the date above the timeline. Dots mark days with entries. Choose **有记录** (Recorded days) to jump to an earlier day and see which journals need an update. Demo mode hides your personal dates.

Choose **导入录音** (Import Recording) from the plus menu or the empty timeline. Pick a file, check the date and time, and choose whether the transcript can be used in a journal. The file's modification time can differ from the recording time.

| Input | Saved on iPhone | Transcription |
| --- | --- | --- |
| M4A | A copy of the original file | On-device by default. The separate API option requires prior authorization, AAC audio, at most 15 minutes and at most 24 MB. |
| MP3, WAV, CAF | An AAC-encoded M4A copy | On-device only, including retries. Text summaries have a separate setting. |

Conversion supports mono and stereo recordings at common rates from 8 to 48 kHz. Keep the source if you need the original format. You can cancel a long conversion before it finishes. A recording appears only after the whole copy is ready. Renaming a video or another format to M4A does not convert it.

[Import preview](Screenshots/Convert.png) · [Conversion progress](Screenshots/ConversionProgress.png) · Sample recordings.

Recordings lasting at least a minute remember the playback position when you leave the detail screen or pause away from either end. Choose **回到开头** (Start over) to clear it.

### Interrupted transfers and upload permission

- **Audio.** When iPhone restarts DayEcho, it checks for recordings interrupted after the file was copied. It verifies the playable duration and saves the journal before confirming receipt to the Watch. A partial transfer can be retried from the Watch.
- **Cloud transcription.** Plan A keeps recordings on your devices. With the optional API service, a Watch clip qualifies for automatic upload only if recording began and delivery completed during the same opt-in. Turning uploads off and back on leaves older and unverified transfers local. Check the clip before explicitly retrying cloud transcription.
- **Battery history.** Once a compatible phone advertises receipt support, the Watch keeps up to 60 pending reports until confirmed. A missing receipt can trigger another attempt on a later wake after 15 minutes. Choose **重试同步统计** on the Watch to retry sooner. Older phones use the system transfer result.

### Resume a transfer after a disconnection

Open **记录与同步** (Recordings & Sync) on Apple Watch. A temporary connection failure appears here so it won't cover a microphone warning. During startup, the Watch distinguishes files being checked from recordings that could not be reopened. It keeps unreadable originals.

- DayEcho sends up to eight audio files and four battery reports at a time. A failed item frees its slot. Repeated failures on the same item increase the retry delay from 2 to 30 minutes. Each queue pauses after two consecutive failed batches.
- The Watch keeps audio until the phone confirms it was saved. If a receipt is missing, the Watch can retry after 15 minutes. The actual time depends on watchOS. Reopening the app checks pending transfers.
- To try sooner, bring the devices together and tap **重试同步**. DayEcho skips items still in the system transfer queue.

### Read the latest Watch report

The timeline shows today's last report if the Watch was recording or awaiting receipts. Tap the report or go to **设置 → 录音与耗电** to see the time recorded, audio retained and clips awaiting confirmation. Pending clips may have reached the phone while their receipts are still in transit. To retry, keep the devices nearby, open DayEcho on both and choose **记录与同步 → 重试同步** on the Watch.

- [WatchConnectivity](https://developer.apple.com/documentation/watchconnectivity/wcsession/updateapplicationcontext%28_%3A%29/) can delay delivery. The Watch tries to update the report on start and stop and about every ten minutes while recording, using existing checks. Reports expire after one day. Check the Watch itself for the current state. The phone cannot start the microphone remotely.
- DayEcho requires 24 MB of available storage to start. It checks about once a minute and attempts to finalize the current clip if space falls below 16 MB. These are app thresholds. If the estimate is unavailable, the recorder still handles write failures. It retains unacknowledged clips.
- Storage checks stay on the Watch. If low space ends a session, that session's battery report is omitted. Both app bundles include privacy manifests for [Apple's required reason APIs](https://developer.apple.com/documentation/bundleresources/app-privacy-configuration/nsprivacyaccessedapitypes/nsprivacyaccessedapitypereasons). Review privacy disclosures for your deployment before distribution.

<p align="center">
  <img src="Screenshots/Status.png" width="29%" alt="Waiting for clips on iPhone">
  &nbsp;&nbsp;
  <img src="Screenshots/WatchReport.png" width="29%" alt="Latest Apple Watch report">
</p>

<p align="center">Simulated Watch data in the iPhone simulator</p>

### When you stop after a short word

In speech mode, the last word can end before the classifier has enough input for a decision. DayEcho now gives the classifier one final window when samples are still waiting. The encoder receives only the recorded audio. Recordings under one second are labeled **<1 秒** on the timeline header. Speech detection can still miss a word, particularly in noise. Choose continuous recording when every word matters.

### Fewer updates while the Watch display rests

- The recorder measures the waveform only when it is visible. When the screen dims or the app leaves the foreground, it updates the progress display about once every four seconds. Raising your wrist brings back the live display on the next audio packet.
- The input stream, speech classifier, markers, duration limit and final file save keep working independently. Detecting speech still uses the microphone in quiet moments. Fewer display updates alone cannot predict battery life.

### Battery readings

**设置 → 录音与耗电** (Settings → Recording and Battery) shows the latest 60 sessions and a seven-day breakdown by mode. The average is weighted by session length and includes sessions of 30 minutes or more with valid readings and no observed charging. These figures cover the entire watch. Skipped audio duration does not measure battery savings. At local midnight the watch starts a separate clip for the next day.

## Summarize your day with Codex

Recording, on-device transcription, editing, and export work without a Mac service. For summaries, install the Codex CLI on your Mac and sign in with your ChatGPT account. Plan A uses that account's Codex allowance. It requires no OpenAI API key and never switches to paid API calls when you reach your limit.

1. Connect your Mac and iPhone to the same trusted local network. From the repository root, run the first command and press Return to leave the service running under your Mac account. The second command opens a private QR code on the Mac for 60 seconds.

   ```sh
   ./Server/PlanA.command
   ./Server/ShowPairing.command
   ```

2. Exit the demo and go to **拾声 → 设置 → 配对 Mac 服务** (Settings → Pair Mac Service) on your iPhone. Allow local network access. Tap **扫描 Mac 配对码** (Scan Mac Code) and allow camera access. If you prefer to paste the details, run `./Server/Pair.command` on the Mac and use Universal Clipboard in **粘贴配对信息**. Copy ordinary text afterward to replace the clipboard contents.
3. Compare the certificate fingerprint shown on both screens. If it matches, tap **验证并保存** (Verify and Save). Choose **仅保存配对** (Save pairing only) to keep sharing off. If you have permission to share the day’s text with OpenAI, you can choose **允许用 Codex 整理文字** instead. Both options leave audio uploads and automatic summaries off.
4. Check for **已连接** (Connected) and **汇总方式 → Codex 订阅** (Codex subscription) in Settings. You can change text sharing later under **允许 AI 整理文字**. First try a day containing only a fictional note. In **日志**, choose **只整理这一次** for one-time access or **生成日记和计划** if you enabled ongoing sharing. Review suggested events before adding them to your calendar.
5. Optionally enable **每日自动汇总** (Daily summaries). Set your time and date range first. The Mac can sleep while you record. It must be awake, signed in, online, and reachable for summaries.

### Summarize once without ongoing access

Choose a date in **日志** (Journal) and review **整理范围** (Included records). For a first connection, tap **配对 Mac**, verify the Mac and choose **仅保存配对** (Save pairing only).

1. With the paired Mac online and using Codex, tap **只整理这一次**. Check the date and number of selected transcripts and notes. **仅本次发送** sends that selection through the Mac to OpenAI. Long days may use several Codex calls. An existing journal is replaced only on success.
2. This action leaves text sharing off. It does not enable audio uploads, daily scheduling, paid API calls or offline retries. If the Mac goes offline, edit the selection or reconnect and confirm again. Text already sent cannot be recalled.
3. To use daily summaries or request a summary when the Mac reconnects, enable ongoing text permission in Settings.

[Journal actions](Screenshots/SingleJournal.png) · [Review before sending](Screenshots/SingleReview.png) · Sample data.

### Choose a daily time and date range

In **Settings → 云端处理**, allow text summaries, then open **汇总时间** to set a local time. The default is 9:30 PM. Saving a time does not turn on sharing or enable automatic summaries.

- **仅当天** runs only after that time on the current day. After midnight, use the journal to request a missed day manually.
- **最近三天** covers the three most recent dates whose start times have passed. At 8 AM with a 9:30 PM schedule, these are the previous three dates. After 9:30 PM the window shifts to today and the two preceding dates. Empty dates still count. Reopening DayEcho never expands the window.
- The newest eligible day goes first. An open app can check when the time arrives. iOS may delay background work. If the Mac was unavailable, reopen DayEcho when both devices are online. Check the date and use manual generation for older records.

<p align="center">
  <img src="Screenshots/Schedule.png" width="240" alt="Choose a local time and an automatic date range">
  &nbsp;
  <img src="Screenshots/Daily.png" width="240" alt="Confirm the time, scope and summary provider">
</p>

### What counts as one call?

On your iPhone, [Mac service settings](Screenshots/Budget.png) show how many summary calls DayEcho recorded on that Mac today. You can also run [CheckMac.command](Server/CheckMac.command). The counter resets at midnight on the Mac. It cannot tell you how much of a Codex subscription or API credit balance remains.

- A short journal usually takes one call. A long lecture may take several calls plus a final merge. Before each round, the service checks for cached results and estimates how many new calls it needs. It stops early if that estimate exceeds the remaining allowance. Further rounds depend on the length of the intermediate summaries.
- The default limit is 24 model calls per day. Failed calls count. At the [daily limit](Screenshots/BudgetLimit.png), you can still try to retrieve a cached result, narrow the selection or export the selected text. Requests are limited to 5,000 records and 3 MB of encoded JSON.
- With automatic summaries enabled, the phone makes at most one automatic submission per source date each day. A queued submission on that day also prevents a duplicate automatic submission. A failed connection check does not count. Manual retries remain available.

### Fewer model calls for short clips

The Mac replaces each clip identifier with a short label for that model request and maps citations back before returning the journal. A day with many short recordings can now fit into fewer batches. This does not redact the transcript. Always check the selected text before sharing it.

- Previously completed batches can still be read from the local cache until they expire. A complete older journal can be reused even when the new batch boundaries differ.
- If a task has an invalid deadline, it stays undated. Unknown citations are rejected. The Mac does not automatically retry a failed provider request or switch to a paid API.
- Update the Mac service to get this change. For Plan A, run **PlanA.command** again from the updated source. No new iPhone or Watch permissions are needed.

### Summarize when the Mac is back

If your paired Mac is offline and you have enabled Codex summaries, choose **连接后整理** in **日志**. Review the date and number of text entries, then confirm. DayEcho can send that text once within 24 hours when the app is open and the Mac is reachable. The request contains no audio. You can cancel it from the journal or **设置 → 等待 Mac 整理**. A change to the text or the sharing permission invalidates the request. If the request was sent and the response was lost, check the journal before retrying manually. Daily summaries have a separate setting.

DayEcho orders suggested events by start time and keeps non-overlapping slots within the next day. It cannot check your existing appointments. Review each time in the system calendar editor before saving.

Open a [queued day](Screenshots/Reconnect.png) and choose **重连并继续** to check again now. Reconnecting continues only previously approved work. If a connection check fails, pending uploads stay on the phone as a batch and local transcription can continue. A request interrupted after submission is never silently repeated.

### Reconnect after a network change

Connect both devices to the same trusted local network and open DayEcho. Plan A looks for an active Ethernet or Wi-Fi adapter with a private IPv4 address, even when a VPN owns the default route. It can respond to macOS network notifications while waiting for an address.

DayEcho checks the paired Mac when the network changes in the foreground. If the Mac is offline, retries start after four seconds and gradually slow to once every two minutes. A pending request can shorten the wait. If local network access is denied, enable it in Settings. DayEcho still needs a route to the original Mac and verifies its certificate before sending any content.

### Keep existing permissions after a Wi-Fi change

Open DayEcho while the iPhone and Mac are on the same network. If discovery fails but the devices can reach each other, open `Server/ShowPairing.command` on the Mac. In **设置 → 更新配对**, scan the new code or use `Pair.command` to paste it.

- **仅更新连接地址** keeps your permissions, daily schedule and waiting requests. It appears when there are settings or requests to preserve and the certificate fingerprint, token and port match. DayEcho checks the live service and enabled features before saving. Previously approved work can resume immediately.
- **重新配对并关闭授权** clears sharing permissions, daily scheduling and pending requests after verification succeeds. DayEcho asks before replacing an existing setup with active permissions or waiting requests. Original recordings, transcripts and journals stay on the phone.
- After a network error, tap **检查系统权限** and check Local Network. Returning within three minutes to an unchanged first pairing or address update retries verification once. Replacing a setup always requires a separate tap. If camera access is off, open Settings from the scanner or return to paste.

[Address updated](Screenshots/MacReconnected.png) · [Camera access](Screenshots/CameraAccess.png) · Simulated screens.

### Connection problems

Run [CheckMac.command](Server/CheckMac.command) on your Mac for a read-only check of the login service, network, HTTPS pairing, Bonjour and Codex sign-in. It never calls a model. A successful local check cannot verify the iPhone’s network permission.

- **Pairing fails.** Check Local Network access for DayEcho on the iPhone, the Mac firewall prompt, and whether the network allows devices to communicate. During setup, tap **重新查找**. Once paired, use **立即重连** (Reconnect Now) when offline or **检查连接** (Check Connection) when connected. **上次连通** shows the last successful check during this session. If iOS reports that access is blocked, tap **打开系统设置** to review Local Network access.
- **Wi-Fi changed.** Open DayEcho on the new network. Plan A updates the Mac's address. The iPhone uses Bonjour to find it and verifies the full certificate fingerprint. If multicast is blocked but direct connections work, choose **更新配对** (Update Pairing) and scan or paste the latest details.
- **Cloud controls are unavailable.** Exit the demo and check for a live connection to Plan A. Pair again if you change Macs, replace the certificate, or reset the token. Review your permissions after replacing the Mac, changing credentials or switching summary providers. Plan A disables audio uploads.

To stop the service and remove its login item, run the following command.

```sh
./Server/PlanA.command stop
```

Cloud audio transcription and API-based summaries require your own API key and may incur charges. For API summaries, update the phone and server to 1.3 or later. The server checks the selected provider before starting a paid summary. Read the [Mac service, caching, and usage guide](Server/README.md) (in Chinese) before enabling either option.

## Privacy and maintenance

- The QR code and clipboard data contain an access token. Closing the window does not revoke it. Keep pairing details, recordings, journals, credentials, and signing files out of commits, issues, and screenshots.
- Plan A sends text to OpenAI over the network. By default, the Mac caches successful results locally for 24 hours to avoid duplicate requests. Stop the service before joining an untrusted network. Keep the service port off the public internet.
- Git ignores `Config/Local.xcconfig`. If you select a team directly in Xcode, check the project file for local signing changes before committing.

### Hide the app preview

By default, DayEcho covers its window when you switch apps. This keeps notes, transcripts and open sheets out of the app preview. You can change this in **设置 → 数据与隐私 → 隐藏多任务预览**. It does not lock the app or block screenshots. System surfaces such as a keyboard may still appear, especially when composing text. Anyone who can reopen DayEcho can read your notes.

## Build and test

Run these checks on macOS. They use temporary certificates, mock responses, and loopback networking. They require no personal data or paid model calls.

```sh
swift test --scratch-path "$(mktemp -d)"
(cd Server && python3 -B -m unittest -v)
./Server/ShowPairing.command --self-test
python3 -B Verification/check.py
python3 -B Verification/audio_check.py
xcodebuild -project DayEcho.xcodeproj -scheme DayEcho -configuration Release \
  -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
```

The audio check feeds synthetic PCM into a temporary copy of the Watch pipeline on macOS. It checks the final classification window, injects a positive decision in one case, and verifies AAC duration across midnight. It uses no microphone or downloaded voices.

[GitHub Actions](.github/workflows/checks.yml) checks tracked files, runs the Swift and Python tests, verifies HTTPS communication between the client and server, and builds both apps without signing. Explore the implementation in [Phone](Phone), [Watch](Watch), [Shared](Shared), and [Server](Server).

## Third-party software

DayEcho renders waveforms with [DSWaveformImage 14.5.0](https://github.com/dmrschmidt/DSWaveformImage/tree/14.5.0). The bundled copy includes its [MIT license](Vendor/DSWaveformImage/LICENSE) and [third-party notice](Phone/ThirdPartyNotices.txt).
