# Record and sync with Apple Watch

[Project home](../README.md) · [简体中文](Recording.zh-CN.md)

The Watch starts recording only after you confirm. Test a short clip with your own voice first. Speech detection keeps the microphone active, including during quiet periods.

In speech mode the Watch briefly holds about four seconds of recent sound in memory. It normally saves about two seconds before a trigger. A late classification can reach back to the start of the one-second speech window so the first word survives. A missed detection or a delay over three seconds can still lose speech. Choose continuous recording for important classes.

## Is the Watch recording?

| Watch label | What is happening |
| --- | --- |
| 收音中 · 等待人声 | The microphone is active and listening for speech. During quiet periods only the short buffer above is kept. |
| 正在保存片段 | The Watch detected speech and is writing audio. It keeps about five seconds after speech ends. |
| 完整录音中 | Continuous recording keeps all audio, including quiet periods. |

The large timer counts the whole session, including quiet periods. **已保存** counts only audio kept, with **不足 1 秒** for less than a second. With a time limit the footer shows time remaining. Use **记录与同步** on the right to see durations and pending transfers separately.

## Cancel before recording starts

Tap the center **×** while the Watch shows **正在准备** (Preparing). Once you see **已取消** (Cancelled), a late permission or storage check cannot start that recording. A system permission dialog may still require a separate response.

Once recording starts, tap the red square to stop. While the Watch shows **正在保存** (Saving), wait for the current clip to finish. Earlier recordings and pending transfers stay intact.

To prevent accidental stops, turn on **录音设置 → 长按停止** before recording. Hold the red square with a lock for one second to stop, or release early to cancel. VoiceOver can activate **停止录音** directly. A tap still cancels preparation. Time limits and low battery protection work as usual.

Developers can run `python3 -B Verification/stop_check.py` to exercise the SwiftUI control in a temporary iPhone simulator. Check fit, haptics and VoiceOver separately on a Watch.

[Cancel during preparation](../Screenshots/WatchPreparing.png) · Layout preview rendered with sample data.

## Stop after one class

On the Watch, open **录音设置 → 本次时长** (Recording settings → Duration). Choose 30, 45, 60, 90 or 120 minutes. Start the recording yourself after getting everyone's permission. The next recording returns to manual stop after this one starts.

- The countdown measures captured microphone audio, including silence in both modes. It starts when capture begins. The app stops accepting new samples at the limit and finishes the current file. You can still stop early.
- Continuous audio splits every five minutes by sample count. A full 90-minute recording on the same day gives 18 parts. Local midnight starts a separate file for the new day.
- An interruption or battery protection can end a session sooner. This is not a wall-clock alarm. Starting a new session always needs confirmation.

[Time left](../Screenshots/WatchTimed.png) · [Last second](../Screenshots/WatchEnding.png) · Layout previews rendered with sample data.

## Mark a passage during class

Tap the orange bookmark on the Watch as soon as you hear something important. When **正在确认重点** appears, the Watch is still determining whether it will keep that part of the recording.

- If the audio at the instant you tapped is saved, the mark belongs to that position. The bookmark count increases on confirmation.
- By default, a pending mark expires with discarded audio. A bookmark does not extend the recording or force silence to be saved.
- If you expect a quiet question, turn off **完整录音** and enable **标记时保留原声** in Watch recording settings before recording. The start confirmation will mention this choice. It resets after starting and is off by default for the next session.
- With this option, a tap keeps up to about four seconds of audio already in the buffer plus about five seconds afterward, even without detected speech. Less may be available near the start or end. Untapped intervals still use speech detection. Get permission to retain these sounds, including background activity. The usual transcription and upload settings apply, including automatic audio upload for eligible clips if already authorized.


- On the iPhone waveform, orange lines show the marked points. Tap the bookmark during playback to add another one.
- Open **录音重点** and select a time. Playback starts five seconds before the mark, or at the start of the clip. Swipe left on a mark to remove it. Use the **重点** filter in search to find marked recordings across dates.
- Each file holds up to 60 marks, one per second. Marks survive text corrections, disappear with the audio, and stay out of text backups and summaries.

<p align="center">
  <img src="../Screenshots/MarksWave.png" width="240" alt="Orange bookmarks on the waveform">
  &nbsp;
  <img src="../Screenshots/MarksList.png" width="240" alt="A lecture bookmark list with text and time">
  &nbsp;
  <img src="../Screenshots/Watch-Recording-Layout.png" width="165" alt="Watch layout with the bookmark button on the left">
</p>
<p align="center">Synthetic lecture and waveform on iPhone Simulator. Watch layout rendered on Mac.</p>

## When you stop after a short word

In speech mode, the last word can end before the classifier has enough input for a decision. DayEcho now gives the classifier one final window when samples are still waiting. The encoder receives only the recorded audio. Recordings under one second are labeled **<1 秒** on the timeline header. Speech detection can still miss a word, particularly in noise. Choose continuous recording when every word matters.

## Interrupted transfers and upload permission

After a system interruption, stalled input, recording error or low battery stop, the Watch keeps the reason and the time it detected the problem on screen after saving. Check your time limit and confirm again to start a new recording.

When the report arrives, expand **录音中断** on the iPhone timeline for the day the Watch detected the stop. Older reports give an approximate time based on start and capture duration. A stall can precede detection. Reports can be delayed or missing, so the interval between reports cannot measure lost speech. Gaps from speech filtering alone never trigger a notice.

Choose **在此时补写手记** to add a note at this time. You can edit the time. Participation in summaries starts off. Finish any existing draft first.

- **Watch input.** If the microphone format changes or the audio queue fills, the Watch stops capture and tries to finish the audio it already received. Check the last clip and start recording again manually. Speech mode can still discard audio that the classifier does not recognize.
- **Audio.** When iPhone restarts DayEcho, it checks for recordings interrupted after the file was copied. It verifies the playable duration and saves the journal before confirming receipt to the Watch. A partial transfer can be retried from the Watch.
- **Cloud transcription.** Plan A keeps recordings on your devices. With the optional API service, a Watch clip qualifies for automatic upload only if recording began and delivery completed during the same opt-in. Turning uploads off and back on leaves older and unverified transfers local. Check the clip before explicitly retrying cloud transcription.
- **Battery history.** Once a compatible phone advertises receipt support, the Watch keeps up to 60 pending reports until confirmed. A missing receipt can trigger another attempt on a later wake after 15 minutes. Choose **重试同步统计** on the Watch to retry sooner. Older phones use the system transfer result.

## Resume a transfer after a disconnection

Open **记录与同步** (Recordings & Sync) on Apple Watch. A temporary connection failure appears here so it won't cover a microphone warning. During startup, the Watch distinguishes files being checked from recordings that could not be reopened. It keeps unreadable originals.

- DayEcho sends up to eight audio files and four battery reports at a time. A failed item frees its slot. Repeated failures on the same item increase the retry delay from 2 to 30 minutes. Each queue pauses after two consecutive failed batches.
- The Watch keeps audio until the phone confirms it was saved. If a receipt is missing, the Watch can retry after 15 minutes. The actual time depends on watchOS. Reopening the app checks pending transfers.
- To try sooner, bring the devices together and tap **重试同步**. DayEcho skips items still in the system transfer queue.

## Check what reached the iPhone

If the Watch is waiting for confirmation and a clip is missing, open **Settings → Recording & battery** in DayEcho. A notice also appears on today’s timeline when the iPhone needs attention. The **iPhone 接收** section covers files the phone can see. Its counts can differ from the last Watch report.

- If the recording is **incomplete** or its transfer details are **unreadable**, keep both devices nearby, open DayEcho on each and tap **重新检查接收** on iPhone. If a clip is still missing, tap **重试同步** under **记录与同步** on the Watch. Keep both apps and the originals until you can play the recording.
- When a **receipt is pending**, the iPhone has handled the clip and still needs to notify the Watch. Even if several copies arrive, the phone attempts one receipt per clip on each scan.
- For a **storage warning**, check free space on the iPhone, make room if needed and retry. If a problem persists, the screen shows when you last checked.

A clear result means there is nothing pending on the phone at the time of the scan. Check the Watch for recordings that have yet to arrive.

<p align="center"><img src="../Screenshots/TransferReview.png" width="245" alt="Receipt and file status with the iPhone recheck button"></p>

## Receiving a backlog

After time away from the phone, the Watch may deliver many clips together. Keep both apps installed until you can play the recordings on iPhone. Older clips can appear under the previous date. Tap the date at the top to check.

The iPhone groups up to 32 clips, normally within 8 MiB of audio. Larger clips are handled individually. The phone saves the audio and a complete index before sending receipts. An edit, deletion, restored recording or memory warning invalidates any affected cache. Existing journals need no migration.

## Recheck recordings on Apple Watch

If the sync button shows a yellow exclamation mark, open **记录与同步 → 重新检查** (Recordings & Sync → Recheck) on the Watch. DayEcho tries to open only the flagged clips again. If the whole folder was unavailable, check free space on the Watch and retry. DayEcho checks the folder before it starts another recording.

- A readable clip rejoins the transfer queue with its saved marks. Rechecking leaves active transfers and receipt deadlines alone. The Watch keeps the original until iPhone confirms receipt.
- An unreadable clip stays on the Watch. Rechecking cannot reconstruct a damaged file. The iPhone report can show the count separately from clips awaiting confirmation. This status contains no filenames or audio.
- A new recording can arrive while older clips are being restored. DayEcho now reuses the order of the queue between receipts and puts older clips first when a late file appears.

<p align="center">
  <img src="../Screenshots/RecheckClips.png" width="29%" alt="Previous evening’s report on the timeline">
  &nbsp;&nbsp;
  <img src="../Screenshots/RecheckReport.png" width="29%" alt="Counts and instructions on iPhone">
</p>

<p align="center">Sample reports in the iPhone simulator</p>

## Read the latest Watch report

The timeline shows today's last report if the Watch was recording or awaiting receipts. Tap the report or go to **设置 → 录音与耗电** to see the time recorded, audio retained and clips awaiting confirmation. Pending clips may have reached the phone while their receipts are still in transit. To retry, keep the devices nearby, open DayEcho on both and choose **记录与同步 → 重试同步** on the Watch.

- [WatchConnectivity](https://developer.apple.com/documentation/watchconnectivity/wcsession/updateapplicationcontext%28_%3A%29/) can delay delivery. The Watch tries to update the report on start and stop and about every ten minutes while recording, using existing checks. Reports expire after one day. Check the Watch itself for the current state. The phone cannot start the microphone remotely.
- DayEcho requires 24 MB of available storage to start. It checks about once a minute and attempts to finalize the current clip if space falls below 16 MB. These are app thresholds. If the estimate is unavailable, the recorder still handles write failures. It retains unacknowledged clips.
- Storage checks stay on the Watch. If low space ends a session, that session's battery report is omitted. Both app bundles include privacy manifests for [Apple's required reason APIs](https://developer.apple.com/documentation/bundleresources/app-privacy-configuration/nsprivacyaccessedapitypes/nsprivacyaccessedapitypereasons). Review privacy disclosures for your deployment before distribution.

<p align="center">
  <img src="../Screenshots/Status.png" width="29%" alt="Waiting for clips on iPhone">
  &nbsp;&nbsp;
  <img src="../Screenshots/WatchReport.png" width="29%" alt="Latest Apple Watch report">
</p>

<p align="center">Simulated Watch data in the iPhone simulator</p>

## Fewer updates while the Watch display rests

- The recorder measures the waveform only when it is visible. When the screen dims or the app leaves the foreground, it updates the progress display about once every four seconds. Raising your wrist brings back the live display on the next audio packet.
- The input stream, speech classifier, markers, duration limit and final file save keep working independently. Detecting speech still uses the microphone in quiet moments. Fewer display updates alone cannot predict battery life.

## Battery readings

**设置 → 录音与耗电** (Settings → Recording and Battery) shows the latest 60 sessions and a seven-day breakdown by mode. The average is weighted by session length and includes sessions of 30 minutes or more with valid readings and no observed charging. These figures cover the entire watch. Skipped audio duration does not measure battery savings. At local midnight the watch starts a separate clip for the next day.

---

[Replay, transcribe and back up](Review.md) · [Journals, tasks and plans](Journal.md) · [Connect a Mac](Mac.md)
