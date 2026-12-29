# Journals, tasks and plans

[Project home](../README.md) · [简体中文](Journal.zh-CN.md)

Try a local preview on a date with just one fictional note. [Connect a Mac](Mac.md) for a full journal, tasks and a proposed schedule. Review each event before saving it to Calendar.

## On-device summary preview

1. In **日志** (Journal), select a date and review **整理范围** (Sources). Use **核对原文** to inspect the text first.
2. Tap **本机摘要预览**. Apple's [on-device language model](https://developer.apple.com/documentation/foundationmodels/systemlanguagemodel) summarizes the selected notes and completed transcripts in time order. This works without a Mac and uses no Codex or API allowance. Long selections appear in sections. If the selection is too large, choose fewer records. Check important details against the originals.
3. Close the sheet to discard the preview. Changing the text, selection or date invalidates it. If Apple Intelligence or Simplified Chinese is unavailable, the model is still downloading, or generation fails, the app never uploads the text automatically.
4. To save a full journal with a paired Mac in one-time Codex mode, tap **用 Codex 整理原文…** and confirm **仅本次发送**. This sends the selected original text, timestamps and record IDs. The audio and local preview stay on the phone. Success updates the journal for that day.

**To approve each upload manually**, keep ongoing text access and cloud transcription off. Opening a preview leaves existing permissions intact. Previously authorized daily summaries, queued requests and cloud transcription run independently.

## Switching dates

Choose another day with the calendar, list or arrows to start at the top of its timeline and journal. Incoming clips, transcription updates and reselecting the same date leave the current position alone. Saving a new note still brings it into view.

The tab bar expands at the top of the page. At accessibility text sizes, all three tabs stay visible while you scroll.

On narrower iPhones the Journal date button can omit the weekday to keep the agenda, search and add buttons visible. Tap it to see the calendar. VoiceOver still has the full date and weekday. At accessibility sizes, the date list puts the year on its own line and search shows the selected type next to the filter icon.

## Choose which text to summarize

Suppose you recorded a class and wrote a personal note at lunch. Open **日志 → 整理范围** (Journal → Included records), search by keyword or time and deselect the lunch note. **核对原文** lets you review the selection offline.

- You can also change inclusion from the timeline context menu, in a record, when writing a note or when importing audio. Including a record still requires separate permission for text processing. Selecting or deselecting matches changes only the listed records. Future arrivals keep their defaults.
- Excluded text stays out of new summaries, queued requests, automatic summaries and bulk transcript exports. A change to the pending text cancels that one-time request. The app cannot recall a submitted request. It keeps earlier journals locally and hides the share button if they used a now-excluded record.
- Audio transcription has its own setting. To keep processing on your iPhone, turn off **使用 OpenAI 转写** and **允许 AI 整理文字** and avoid one-time submissions and manual sharing. Excluded records remain searchable and available for individual sharing and encrypted backups.

## Focus on one class

1. Choose a date in **日志** (Journal), open **整理范围** (Included records) and tap the clock in the top left. You can also enter a search term first.
2. Pick the start time and choose 45 minutes, 90 minutes or a custom end time. Tap **筛选** (Filter) to see matches. Your selection stays the same.
3. To review just this class, tap **本机预览匹配的 … 条** (Preview matches on iPhone). Only checked matches with text are included. You can inspect the source text. Closing the preview leaves the day’s selection and queued requests intact. This view has no send button. Previously authorized background tasks may still run independently.
4. To exclude other records from this day’s summaries, tap **只保留匹配项** (Keep matches only), review the count and confirm. Previously excluded notes stay excluded. Clearing the time filter with the × button keeps saved changes.

If you made a mistake, tap the undo arrow and confirm before leaving this screen. The option is available while the day’s records stay unchanged. It does not restore a canceled request.

A 45-minute class starting at 09:15 includes records that start at or after 09:15 and before 10:00. A recording that starts at 09:59 stays intact. One that starts at 10:00 belongs to the next class. Select each day separately for a course that crosses midnight. Review the selection again if new recordings arrive.

Generating another summary for the same day replaces the previous journal. Use the share button to keep a copy of earlier notes first.

<p align="center">
  <img src="../Screenshots/CourseTime.png" width="235" alt="Select a class duration and preview the match count">
  &nbsp;
  <img src="../Screenshots/CourseScope.png" width="235" alt="Included records showing how many selected records the filter hides">
</p>

## Review the text before sending

In **日志** (Journal), tap **核对原文** (Review text). You can do this offline. The list contains only selected records with text for that day. Separate counts show excluded records and selected recordings still waiting for transcription. Search by time or keyword. Open a record to read its full text. A keyword match takes you to the passage in context.

- Search only filters this view. Export and summary actions still use the full selection for the day. Return to **整理范围** to change what is included.
- If the text changes during review, the old detail closes. Reopen the preview to review the new selection. Summary requests include the date, time and record identifiers. Audio transcription is handled separately.
- The character count covers the text alone. DayEcho flags requests that exceed 5,000 records or 3 MB. Identifiers and escaped characters also count toward request size. Text length alone cannot tell you how much subscription allowance a summary will use.

<p align="center">
  <img src="../Screenshots/SourceReview.png" width="235" alt="Review of included text and exclusion counts">
  &nbsp;
  <img src="../Screenshots/SourceSearch.png" width="235" alt="Finding a record by its start time">
</p>

## Summarize once without ongoing access

Choose a date in **日志** (Journal) and review **整理范围** (Included records). For a first connection, tap **配对 Mac**, verify the Mac and choose **仅保存配对** (Save pairing only).

1. With the paired Mac online and using Codex, tap **只整理这一次**. Check the date and number of selected transcripts and notes. **仅本次发送** sends that selection through the Mac to OpenAI. Long days may use several Codex calls. An existing journal is replaced only on success.
2. This action leaves text sharing off. It does not enable audio uploads, daily scheduling, paid API calls or offline retries. If the Mac goes offline, edit the selection or reconnect and confirm again. Text already sent cannot be recalled.
3. To use daily summaries or request a summary when the Mac reconnects, enable ongoing text permission in Settings.

[Journal actions](../Screenshots/SingleJournal.png) · [Review before sending](../Screenshots/SingleReview.png) · Sample data.

## Choose a daily time and date range

In **Settings → 云端处理**, allow text summaries, then open **汇总时间** to set a local time. The default is 9:30 PM. Saving a time does not turn on sharing or enable automatic summaries.

- **仅当天** runs only after that time on the current day. After midnight, use the journal to request a missed day manually.
- **最近三天** covers the three most recent dates whose start times have passed. At 8 AM with a 9:30 PM schedule, these are the previous three dates. After 9:30 PM the window shifts to today and the two preceding dates. Empty dates still count. Reopening DayEcho never expands the window.
- The newest eligible day goes first. An open app can check when the time arrives. iOS may delay background work. If the Mac was unavailable, reopen DayEcho when both devices are online. Check the date and use manual generation for older records.

<p align="center">
  <img src="../Screenshots/Schedule.png" width="240" alt="Choose a local time and an automatic date range">
  &nbsp;
  <img src="../Screenshots/Daily.png" width="240" alt="Confirm the time, scope and summary provider">
</p>

## Summarize when the Mac is back

If your paired Mac is offline and you have enabled Codex summaries, choose **连接后整理** in **日志**. Review the date and number of text entries, then confirm. DayEcho can send that text once within 24 hours when the app is open and the Mac is reachable. The request contains no audio. You can cancel it from the journal or **设置 → 等待 Mac 整理**. A change to the text or the sharing permission invalidates the request. If the request was sent and the response was lost, check the journal before retrying manually. Daily summaries have a separate setting.

Open a [queued day](../Screenshots/Reconnect.png) and choose **重连并继续** to check again now. Reconnecting continues only previously approved work. If a connection check fails, pending uploads stay on the phone as a batch and local transcription can continue. A request interrupted after submission is never silently repeated.

## Recover a journal from your Mac

If the Mac finished a summary but the phone disconnected before saving it, open **日志** (Journal), choose the original date and tap **从 Mac 取回** (Retrieve from Mac). This looks up a completed result by ID. It sends no text or audio and makes no model call, even if the Mac’s daily call limit is exhausted.

- **Missing button.** Update both the phone and Mac service to 1.41 or later. Keep the original pairing, provider, text permission and selected text. A one-time text grant has no recovery ID.
- **No result yet.** Try looking it up again later. A failed lookup leaves the journal and notes untouched. **重试整理…** (Retry) sends the text again after confirmation and may consume additional credit.
- **Availability.** The phone offers lookup for 24 hours after submission. The current Mac process keeps up to 24 recent results, 8 MB in total. A restart, a shorter cache lifetime or eviction may end availability sooner. After a Wi-Fi change you can try again if the same service is still running and reachable.

<p align="center">
  <img src="../Screenshots/RecoverJournal.png" width="29%" alt="Retrieve a completed journal">
  &nbsp;&nbsp;
  <img src="../Screenshots/RecoverDark.png" width="29%" alt="Dark appearance">
</p>

<p align="center">Synthetic notes on the iPhone simulator</p>

## Interrupted summaries

With daily summaries enabled, an interrupted submission can leave the phone without a saved result. Check **日志** (Journal) for the status of the affected date.

- **Insufficient budget at the first check.** If the Mac confirms that it made no model call, the phone keeps the daily attempt limit. When you next open the app on a later day, eligible dates in **最近三天** (Recent three days) can run again. With **仅当天** (Today only), summarize earlier days manually. Update both the iPhone app and Mac service. Earlier unresolved submissions still require review.
- **Manual retry.** Review the date and selected text before confirming. The Mac or model may have received the earlier request. Retrying may use additional credit. A previous journal stays in place until a new result is saved.
- **Uncertain outcome.** After a timeout, provider rate limit or failure partway through a grouped summary, the phone pauses the affected date for 24 hours, even across midnight. Identical text still requires a manual retry after that. Changed text follows the configured schedule and date range. A successful save clears the pause. The daily automatic attempt limit still applies.
- **Failed connection check.** No text was submitted. The phone can try again when it reconnects. It also checks for new recordings awaiting transcription before sending an automatic summary.

The phone stores a timestamp and a content hash. When recovery is available, it also stores a random ID and a pairing check value. Encrypted text backups omit these markers. An explicit **连接后整理** request remains a separate, one-time approval.

<p align="center">
  <img src="../Screenshots/SummaryHold.png" width="29%" alt="Automatic summaries paused">
  &nbsp;&nbsp;
  <img src="../Screenshots/SummaryRepeat.png" width="29%" alt="Review a manual retry">
</p>

<p align="center">Synthetic notes on the iPhone simulator</p>

## Share one class note

Tap the share icon beside a title in **课程与对话** (Classes and conversations). The preview starts with just that note. The **分享** button below the journal starts with just the journal text.

- Expand **分享内容** to choose individual notes, tasks and calendar drafts. Select **全选** for the full entry. Check the exact text in **文字预览**. Choose plain text for a message or Markdown for headings and checkboxes, then tap **分享所选文字** to open the system share sheet.
- The app adds no recordings, raw transcripts or source IDs. A generated note may itself mention private details. If its sources change during review, reopen the preview. Journals using excluded text cannot be shared through this menu until regenerated with the new scope.

[A single note](../Screenshots/NoteOnly.png) · [Choose what to include](../Screenshots/SelectNotes.png) · Sample data.

## Search summaries and manage tasks

In **查找记录** (Search), choose **全部** (All) to include journal entries and tasks. Open **日志与纪要** to find a phrase from a class summary or a proposed plan. **待办事项** shows unfinished tasks in order of due date, followed by undated and completed items. Tap the circle to change a task's status or the title to open its source journal.

## See tasks and plans across journals

On today's timeline, **近期安排** shows the next pending item for today and tomorrow. If both days are empty, it shows the next later item. Tap the card for the full list. Saved, outdated and expired drafts stay out of this preview.

In **日志** (Journal), tap the checklist in the top bar. **待办与日程** combines tasks from all journals with draft plans starting today. A plan written last night for this morning appears under **今天**, even when today's journal is still empty.

- Update both the Mac service and the iPhone app to extract dated events from the recording day onward. Both check that the quoted text appears in the selected source. Tap the quote to open the original. A unique match with valid timing also positions playback at the relevant passage. The time by the quote is the source time. Check the proposed event time, duration and any cancellations before saving.
- Suggestions without a quote remain limited to the next day. Within one summary, cited drafts take priority and slots cannot overlap. Older journals and cache hits may have no quotes.
- **时间待核对** flags a possible time mismatch. On Tuesday, December 29, “下周三下午三点” means January 6 at 15:00. A draft for December 30 prompts a check next to the quote and again before opening Calendar. Review the source or adjust the time in the system editor. DayEcho keeps the original draft.
- The phone checks a narrow set of adjacent Mandarin date and time phrases such as “明天 15:00” or “下周三下午三点半”. Weeks start on Monday. A bare weekday only checks the weekday and clock time. Ambiguous phrasing, alternatives, changes and time ranges can be skipped. Always check the source.
- Different journals may mention the same event. Before opening Calendar, including after rescheduling, DayEcho flags one overlapping local draft, preferring an exact match in title, start and duration. Adjacent appointments are fine. Cancel to check the source or continue to the editor.
- This check skips stale journals and missing or excluded sources. Previously saved plans keep their original draft times here. DayEcho never reads Calendar or automatically combines appointments. Check the actual time in Calendar.
- Groups follow deadlines and planned start times in your local time zone. Tasks without a deadline stay under **未定时间**. Tap a circle to check off a task. Expand **已完成** to undo it. Tap a title to open the source journal.
- Tap **加入日历** under a future draft. Confirm in the system editor or cancel to leave the draft untouched. DayEcho remembers that you saved it and shows the original draft time. It cannot see later edits or deletions in Calendar.
- When the quoted words include a proposed venue, check it before choosing **带上地点** to prefill the location field or **仅标题和时间** to leave it blank. This choice applies to one event, including when rescheduling. Older drafts without a venue open the editor directly.
- DayEcho uses a literal excerpt from the citation without requesting GPS or looking up an address. An exact match can still be the wrong venue, especially after a change of plans. Edit or clear the location in Calendar before saving.
- If you excluded a source after summarizing it, that journal stays out of this view until you regenerate it with the new selection. The checklist works offline and sends no requests.

<p align="center">
  <img src="../Screenshots/Agenda.png" width="240" alt="Upcoming tasks and draft events">
  &nbsp;
  <img src="../Screenshots/Agenda-Dark.png" width="240" alt="Dark appearance with larger text">
</p>

## Reschedule a draft

Use **改期** in the journal or agenda when a draft's start time has passed. Pick a new date and time, then select **在日历中确认** to review it in the system editor. You can cancel at either step. The suggested time is the next quarter hour. DayEcho does not check your availability or read existing events.

- Future drafts still open the system editor directly. If a source was corrected or excluded, regenerate the journal before adding the draft.
- After a confirmed save, DayEcho keeps the original draft time and marks it **已加入日历**. Check Calendar for the actual time.

[Choose a new time](../Screenshots/ChangeTime.png) · [Draft states](../Screenshots/PlanStatus.png) · Sample data.

## What counts as one call?

On your iPhone, [Mac service settings](../Screenshots/Budget.png) show how many summary calls DayEcho recorded on that Mac today. You can also run [CheckMac.command](../Server/CheckMac.command). The counter resets at midnight on the Mac. It cannot tell you how much of a Codex subscription or API credit balance remains.

- A short journal usually takes one call. A long lecture may take several calls plus a final merge. Before each round, the service checks for cached results and estimates how many new calls it needs. It stops early if that estimate exceeds the remaining allowance. Further rounds depend on the length of the intermediate summaries.
- The default limit is 24 model calls per day. Failed calls count. At the [daily limit](../Screenshots/BudgetLimit.png), you can still try to retrieve a cached result, narrow the selection or export the selected text. Requests are limited to 5,000 records and 3 MB of encoded JSON.
- With automatic summaries enabled, the phone makes at most one automatic submission per source date each day. A queued submission on that day also prevents a duplicate automatic submission. A failed connection check does not count. Manual retries remain available.

## Fewer model calls for short clips

The Mac replaces each clip identifier with a short label for that model request and maps citations back before returning the journal. A day with many short recordings can now fit into fewer batches. This does not redact the transcript. Always check the selected text before sharing it.

- Previously completed batches can still be read from the local cache until they expire. A complete older journal can be reused even when the new batch boundaries differ.
- If a task has an invalid deadline, it stays undated. Unknown citations are rejected. The Mac does not automatically retry a failed provider request or switch to a paid API.
- Update the Mac service to get this change. For Plan A, run **PlanA.command** again from the updated source. No new iPhone or Watch permissions are needed.

---

[Record and sync with Apple Watch](Recording.md) · [Replay, transcribe and back up](Review.md) · [Connect a Mac](Mac.md)
