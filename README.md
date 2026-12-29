# DayEcho · 拾声

**English** · [简体中文](README.zh-CN.md)

Record a class or conversation on Apple Watch with everyone's permission. Play it back, transcribe it, and correct the transcript on your iPhone. When you want a recap, a paired Mac can use Codex to turn the day's text into a journal entry, notes with links to the original passages, a task list, and a plan for tomorrow.

**Source distribution** · iOS 26+ · watchOS 11+ · Simplified Chinese interface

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

Optional [My Conversations](Docs/Review.md#my-conversations-experimental) matches your voice on the iPhone and shows nearby turns for replay. Recordings and journal selection stay intact.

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
   cp -n Config/Local.xcconfig.example Config/Local.xcconfig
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

## Preview a summary on iPhone

In **日志** (Journal), review **整理范围** (Sources) and tap **本机摘要预览** (On-device preview). If the Apple Intelligence model is ready and supports Simplified Chinese, your iPhone summarizes the selected text without a Mac. Closing the preview leaves the journal unchanged. If the model is unavailable, DayEcho explains why and never switches to cloud processing automatically.

To decide each time whether to send the originals, choose **仅保存配对** (Save pairing only) and keep ongoing text access and cloud transcription off. [Learn about previews, existing permissions and one-time summaries](Docs/Journal.md).

## Optional summaries with Codex

The watch and iPhone can record, transcribe, search and export while the Mac sleeps. For a Codex journal, keep the Mac awake and signed in, with internet access and a local connection to the iPhone.

1. Sign in to the Codex CLI with your ChatGPT account. [Set up Plan A](Docs/Mac.md) to accept text over your trusted local network. This mode uses the signed-in account’s Codex allowance and keeps audio on your devices. It never falls back to a paid API.
2. On the iPhone, choose **仅保存配对** (Save pairing only). Write a fictional note on an otherwise empty day.
3. Open **日志** (Journal), review **整理范围** (Sources), then choose **只整理这一次** (Summarize once). Review the notes and tasks. Adding a suggested event opens the system calendar editor.

Long inputs can use several model calls. Cloud audio transcription and API-based summaries are separate, optional services that require your own API key and can incur charges.

## Guides

| Guide | What it covers |
| --- | --- |
| [Record and sync with Apple Watch](Docs/Recording.md) | Set a duration, mark a passage, check transfers and review battery use |
| [Replay, transcribe and back up](Docs/Review.md) | Search a class, continue across clips, correct text and manage storage |
| [Journals, tasks and plans](Docs/Journal.md) | Choose sources, send one request, schedule a recap or add a calendar event |
| [Connect a Mac](Docs/Mac.md) | Start the text-only service, verify pairing and reconnect after a Wi-Fi change |

## Privacy and maintenance

| Permission | When it is needed |
| --- | --- |
| Microphone on Apple Watch | Recording on the watch after you confirm |
| Local Network on iPhone | Finding and connecting to your own Mac |
| Camera on iPhone | Scanning the Mac pairing code. You can paste the pairing details instead |

The iPhone app does not record from the phone’s microphone or read existing calendar events. Back up important text and export original audio separately before deleting the app.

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

The audio check feeds synthetic PCM into a temporary copy of the Watch pipeline on macOS. It checks the final classification window and compares the decoded AAC signal on both sides of midnight at 16, 44.1 and 48 kHz. It also simulates a full queue and an input format change to verify the last accepted samples and bookmarks. Some tests inject a speech decision. No microphone or downloaded voices are required.

[GitHub Actions](.github/workflows/checks.yml) checks tracked files, runs the Swift and Python tests, verifies HTTPS communication between the client and server, and builds both apps without signing. Explore the implementation in [Phone](Phone), [Watch](Watch), [Shared](Shared), and [Server](Server).

### Optional iPhone UI checks

Run this separately on a Mac with an available iPhone simulator configuration.

```sh
python3 -B Verification/ui_check.py
```

The script creates a new simulator and a temporary test project. Six XCTest cases cover setup, draft recovery, text exclusions, large-text navigation, daily and filtered local previews, source review, Chinese date search and conflicting index protection. Search checks distinguish February 26 from December 26 in records, journals and tasks. Both search and preview checks verify that the archive stays byte-for-byte unchanged. A test double replaces the on-device model in the temporary copy. The script removes its simulator and scratch project after verification. It never records audio or pairs with a Mac.

Optional voice checks use the macOS Mandarin voices Tingting and Eddy. Run `python3 -B Verification/prepare_voice_models.py` before building to download and verify the models for offline installation. Run `python3 -B Verification/voice_check.py` to test speaker segmentation and matching. With the bundle present, the simulator also checks enrollment, relaunch, matching, opening a result and deleting the template.

## Third-party software

DayEcho renders waveforms with [DSWaveformImage 14.5.0](https://github.com/dmrschmidt/DSWaveformImage/tree/14.5.0). The bundled copy includes its [MIT license](Vendor/DSWaveformImage/LICENSE) and [third-party notice](Phone/ThirdPartyNotices.txt).

The optional models are Fluid Inference Core ML conversions of pyannote segmentation and WeSpeaker embeddings. See [sources and licenses](Phone/ThirdPartyNotices.txt) for MIT and CC BY 4.0 attribution.
