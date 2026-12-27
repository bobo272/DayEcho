# Connect a Mac

[Project home](../README.md) · [简体中文](Mac.zh-CN.md)

Plan A runs under your macOS account. It accepts authorized text only. The Watch communicates with the paired iPhone, so it never needs to scan a pairing code.

## Summarize your day with Codex

Recording, on-device transcription, editing, [local summary previews](Journal.md) and export work without a Mac service. For Codex journals, install the Codex CLI on your Mac and sign in with your ChatGPT account. Plan A uses that account's Codex allowance. It requires no OpenAI API key and never switches to paid API calls when you reach your limit.

1. Connect your Mac and iPhone to the same trusted local network. From the repository root, run the first command and press Return to leave the service running under your Mac account. The second command opens a private QR code on the Mac for 60 seconds.

   ```sh
   ./Server/PlanA.command
   ./Server/ShowPairing.command
   ```

2. Exit the demo and go to **拾声 → 设置 → 配对 Mac 服务** (Settings → Pair Mac Service) on your iPhone. Allow local network access. Tap **扫描 Mac 配对码** (Scan Mac Code) and allow camera access. If you prefer to paste the details, run `./Server/Pair.command` on the Mac and use Universal Clipboard in **粘贴配对信息**. Copy ordinary text afterward to replace the clipboard contents.
3. Compare the certificate fingerprint shown on both screens. If it matches, tap **验证并保存** (Verify and Save). Choose **仅保存配对** (Save pairing only) to keep sharing off. If you have permission to share the day’s text with OpenAI, you can choose **允许用 Codex 整理文字** instead. Both options leave audio uploads and automatic summaries off.
4. Check for **已连接** (Connected) and **汇总方式 → Codex 订阅** (Codex subscription) in Settings. You can change text sharing later under **允许 AI 整理文字**. First try a day containing only a fictional note. In **日志**, choose **只整理这一次** for one-time access or **生成日记和计划** if you enabled ongoing sharing. Review suggested events before adding them to your calendar.
5. Optionally enable **每日自动汇总** (Daily summaries). Set your time and date range first. The Mac can sleep while you record. It must be awake, signed in, online, and reachable for summaries.

## Reconnect after a network change

Connect both devices to the same trusted local network and open DayEcho. Plan A looks for an active Ethernet or Wi-Fi adapter with a private IPv4 address, even when a VPN owns the default route. It can respond to macOS network notifications while waiting for an address.

DayEcho checks the paired Mac when the network changes in the foreground. If the Mac is offline, retries start after four seconds and gradually slow to once every two minutes. A pending request can shorten the wait. If local network access is denied, enable it in Settings. DayEcho still needs a route to the original Mac and verifies its certificate before sending any content.

## Read the next connection estimate

A Mac can go to sleep while both devices stay on the same Wi-Fi. If a manual check finds the service offline, the iPhone reschedules its next check. Keep DayEcho open. The estimate appears in the Mac section of Settings and in the Journal when you have text to organize.

- **再次检查连接** checks whether the service is available. Previously approved work can resume once the Mac is reachable. Pending work, a change of network or system scheduling can affect the estimate.
- If **Local Network access** is needed, tap **打开系统设置**, allow access for DayEcho, then return. With accessibility text sizes, this button reads **去设置**.
- **取消等待** removes the queued request and keeps the source text on iPhone. It leaves work already in progress and separately enabled daily summaries alone.

<p align="center">
  <img src="../Screenshots/MacNextCheck.png" width="235" alt="Estimated next check for the Mac on the Journal page">
  &nbsp;
  <img src="../Screenshots/MacWaiting.png" width="235" alt="A queued request, its expiry and its cancel button">
</p>

## Keep existing permissions after a Wi-Fi change

Open DayEcho while the iPhone and Mac are on the same network. If discovery fails but the devices can reach each other, open `Server/ShowPairing.command` on the Mac. In **设置 → 更新配对**, scan the new code or use `Pair.command` to paste it.

- **仅更新连接地址** keeps your permissions, daily schedule and waiting requests. It appears when there are settings or requests to preserve and the certificate fingerprint, token and port match. DayEcho checks the live service and enabled features before saving. Previously approved work can resume immediately.
- **重新配对并关闭授权** clears sharing permissions, daily scheduling and pending requests after verification succeeds. DayEcho asks before replacing an existing setup with active permissions or waiting requests. Original recordings, transcripts and journals stay on the phone.
- After a network error, tap **检查系统权限** and check Local Network. Returning within three minutes to an unchanged first pairing or address update retries verification once. Replacing a setup always requires a separate tap. If camera access is off, open Settings from the scanner or return to paste.

[Address updated](../Screenshots/MacReconnected.png) · [Camera access](../Screenshots/CameraAccess.png) · Simulated screens.

## Connection problems

Run [CheckMac.command](../Server/CheckMac.command) on your Mac for a read-only check of the login service, network, HTTPS pairing, Bonjour and Codex sign-in. It never calls a model. A successful local check cannot verify the iPhone’s network permission.

- **Pairing fails.** Check Local Network access for DayEcho on the iPhone, the Mac firewall prompt, and whether the network allows devices to communicate. During setup, tap **重新查找**. Once paired, use **立即重连** (Reconnect Now) when offline or **检查连接** (Check Connection) when connected. **上次连通** shows the last successful check during this session. If iOS reports that access is blocked, tap **打开系统设置** to review Local Network access.
- **Wi-Fi changed.** Open DayEcho on the new network. Plan A updates the Mac's address. The iPhone uses Bonjour to find it and verifies the full certificate fingerprint. If multicast is blocked but direct connections work, choose **更新配对** (Update Pairing) and scan or paste the latest details.
- **Cloud controls are unavailable.** Exit the demo and check for a live connection to Plan A. Pair again if you change Macs, replace the certificate, or reset the token. Review your permissions after replacing the Mac, changing credentials or switching summary providers. Plan A disables audio uploads.

To stop the service and remove its login item, run the following command.

```sh
./Server/PlanA.command stop
```

Cloud audio transcription and API-based summaries require your own API key and may incur charges. For API summaries, update the phone and server to 1.3 or later. The server checks the selected provider before starting a paid summary. Read the [Mac service, caching, and usage guide](../Server/README.md) (in Chinese) before enabling either option.

---

[Record and sync with Apple Watch](Recording.md) · [Replay, transcribe and back up](Review.md) · [Journals, tasks and plans](Journal.md)
