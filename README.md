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

## Summarize your day with Codex

Recording, on-device transcription, editing, and export work without a Mac service. For summaries, install the Codex CLI on your Mac and sign in with your ChatGPT account. Plan A uses that account's Codex allowance. It requires no OpenAI API key and never switches to paid API calls when you reach your limit.

1. Connect the Mac and iPhone to a trusted local network that allows devices to communicate. Run these commands from the repository root, in order. The first registers a login item for the current Mac user. Press Return to leave it running in the background. The second copies the pairing details to the clipboard.

   ```sh
   ./Server/PlanA.command
   ./Server/Pair.command
   ```

2. On the iPhone, exit the demo and open **拾声 → 设置 → 配对 Mac 服务** (Settings → Pair Mac Service). Use Universal Clipboard to paste the pairing details. Check the address and certificate fingerprint against the Mac, allow local network access, and tap **验证并保存** (Verify and Save). Copy some ordinary text to clear the pairing details from the clipboard.
3. Leave **使用 OpenAI 转写** (OpenAI transcription) off. If you have permission to share the text, turn on **允许 AI 整理文字** (Allow AI summaries). Try a fictional note first. Open **日志** and tap **生成日记和计划** (Generate Journal and Plan). Review suggested events before adding them to your calendar.
4. Optionally enable **每晚自动汇总** (Nightly summaries). DayEcho asks iOS to schedule the task after 9:30 PM. iOS decides when it runs. For summaries, the Mac must be awake, online, and reachable, with your user account signed in.

When you switch Wi-Fi networks, the Mac updates its local address. Your iPhone can rediscover the paired service through Bonjour and verify its identity against the full certificate fingerprint saved during pairing. If a guest network blocks device communication or multicast, switch to a network that allows both. Pair again if you change Macs, replace the certificate, or reset the token.

To stop the service and remove its login item, run the following command.

```sh
./Server/PlanA.command stop
```

Cloud audio transcription and API-based summaries require your own API key and may incur charges. Read the [Mac service, caching, and usage guide](Server/README.md) (in Chinese) before enabling either option.

## Privacy and maintenance

- Pairing details contain an access token. Keep pairing details, recordings, journals, credentials, and signing files out of commits, issues, and screenshots.
- Plan A sends text to OpenAI over the network. By default, the Mac caches successful results locally for 24 hours to avoid duplicate requests. Stop the service before joining an untrusted network. Keep the service port off the public internet.
- Git ignores `Config/Local.xcconfig`. If you select a team directly in Xcode, check the project file for local signing changes before committing.

## Build and test

Run these checks on macOS. They use temporary certificates, mock responses, and loopback networking. They require no personal data or paid model calls.

```sh
swift test --build-system native
(cd Server && python3 -B -m unittest -v)
python3 -B Verification/check.py
xcodebuild -project DayEcho.xcodeproj -scheme DayEcho -configuration Release \
  -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
```

[GitHub Actions](.github/workflows/checks.yml) checks tracked files, runs the Swift and Python tests, verifies HTTPS communication between the client and server, and builds both apps without signing. Explore the implementation in [Phone](Phone), [Watch](Watch), [Shared](Shared), and [Server](Server).

## Third-party software

DayEcho renders waveforms with [DSWaveformImage 14.5.0](https://github.com/dmrschmidt/DSWaveformImage/tree/14.5.0). The bundled copy includes its [MIT license](Vendor/DSWaveformImage/LICENSE) and [third-party notice](Phone/ThirdPartyNotices.txt).
