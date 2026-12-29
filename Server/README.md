# 拾声 · Mac 配对与转写

这是单人使用的 Mac 配套服务。它一次只处理一个模型请求，运行在可信局域网中。Mac 需要保持唤醒，手机需要能够连接到 Mac。默认演示模式不会调用外部模型。

## 方案 A 的后台服务

1. 双击 [PlanA.command](PlanA.command)。首次运行会检查 Codex 的 ChatGPT 登录，在当前用户的应用支持目录生成私有配对文件，并为当前用户安装登录启动项。服务只接收文字，按回车即可关闭窗口。无需 API Key。应用仍需你在手机上明确开启文字分享后才会发送笔记。
2. Mac 和手机接入同一可信局域网。双击 [ShowPairing.command](ShowPairing.command)，在 iPhone「拾声 → 设置 → 配对 Mac 服务」点「扫描 Mac 配对码」。按需允许相机和本地网络权限，核对两端显示的证书指纹，再点「验证并保存」。已有配对时选择「更新配对」。
3. 在手机上点「准备本地中文模型」，确保「使用 OpenAI 转写」关闭。确认有权分享转写文字后，开启「允许 AI 整理文字」。可先添加一条虚构手记，在「日志」点「生成日记和计划」。验证成功后再按需打开「每晚自动汇总」。
4. 如需停止服务并取消登录自启，再次双击 PlanA.command，输入 S 并回车。也可在本目录执行 `./PlanA.command stop`。要改用其他模式，请先停止它。重新运行 PlanA.command 可再次注册。
5. 白天录音和设备端转写时 Mac 可睡眠或关机。汇总时 Mac 需要唤醒、登录、联网，且手机能连到服务。若错过 21:30 后的自动任务，待连接恢复再打开手机端，可补做最近三个待整理日期或手动生成。

### 取回已完成的日志

从 1.41 起，启用持续文字授权的手机可以在查询服务时协商按编号取回结果。手机按提交时的服务、汇总方式和文字范围核对结果。单次文字授权不会生成取回编号。已完成但未保存的日志可以在「日志」页尝试取回。

- 查询使用配对验证和随机编号。查询请求没有正文，不触发模型或占用调用预算。
- 编号索引只在当前进程中，最多保存 24 份完整结果，总计 8 MB。有效期随 `DAYECHO_CACHE_HOURS` 设置，设为 0 时只在内存中保留，最长 24 小时。服务重启后编号失效，普通的结果去重缓存仍按原设置处理。

### 选原文问 Codex

在更新代码并结束正在运行的整理后，方案 A 用户可重新运行 [PlanA.command](PlanA.command) 更新后台副本。手机端在「问记录」选择原文并[单独确认发送](../Docs/Review.zh-CN.md)。旧服务、演示模式和按量付费 API 均不接收这些问题。

- 每个新请求最多调用一次 Codex，与日志共用每日预算。Mac 忙时不排队。关闭页面不能撤回已发出的请求。
- 问答不写入拾声的磁盘结果缓存，磁盘用量表只累计调用次数。当前进程最多保留 24 个回答，在 10 分钟内复用相同问题和摘录，过期后不可再用。服务重启或较早被淘汰时需重新调用。此限制只适用于拾声，提交给 OpenAI 的材料按其服务设置处理。

### 配对安全与备用方式

二维码由 macOS 自带的 Core Image 在内存生成，需要 Xcode 或命令行工具提供的 Swift。没有二维码图片文件，也不经过第三方生成网站或剪贴板。窗口显示 60 秒后自动关闭，Mac 休眠时也会关闭。**关闭窗口不会撤销口令。** 二维码包含服务地址、证书指纹与个人服务口令，不含 OpenAI API Key。切勿截图、分享或在屏幕共享期间展示。

相机不可用时，双击 [Pair.command](Pair.command)，用通用剪贴板粘贴到手机配对页，再核对信息并验证。完成后复制普通文字覆盖剪贴板。若配对码泄露，请按下文「预算和数据保护」中的步骤更换口令。

### 配对自检

打开 [CheckMac.command](CheckMac.command) 或在项目根目录运行 `./Server/CheckMac.command`。自检只读取方案 A 的状态，验证本机 HTTPS 服务与配对文件是否匹配，检查局域网、Bonjour 和 Codex 登录。它不会显示口令、写入设置、访问录音或调用模型。自检通过表示本机服务可用，不能替代手机端的连接验证，也不能确认剩余额度。

方案 A 只处理文字。已配对的 iPhone 可以在 Mac 离线时选择「连接后整理」。请求在手机端保存 24 小时，发送前会重新检查文字、授权、服务身份和汇总方式。若已发出请求却未收到回复，手机不会自动重复提交这次请求。「每晚自动汇总」有独立开关。

### 切换 Wi-Fi

Mac 在登录桌面后通过 launchd 自动运行，休眠时不会阻止系统睡眠。服务优先使用 macOS 网络变化通知，网络稳定时每 90 秒复核一次地址。若通知不可用，每 15 秒复核。服务选择当前可用的私有 IPv4 地址、监听 TCP 8787，并在选定网卡通过 Bonjour 发布 `_dayecho._tcp.`。广播包含证书指纹前 16 位、协议版本和局域网地址，配对令牌、笔记和录音不会广播。服务会随网络加入可用私有局域网，在不可信的网络上可先停止。

网络变化时继续使用同一份有效证书和令牌，更新本地地址。已配对且支持自动发现的手机可重新发现服务。手机使用完整证书指纹校验服务身份。手表仅与手机同步，无需单独配对 Mac。更换证书、重置配对令牌或换到另一台 Mac 时，请重新配对。

若连接失败，先检查手机的「本地网络」权限、Mac 的防火墙提示和两台设备是否处在可互访的同一网络。访客 Wi-Fi、设备隔离和多播限制会阻止自动发现。多播受限但能直连 Mac 时，可重新运行 Pair.command 用最新地址更新配对。只有公网地址、没有可用私有 IPv4 或 Mac 离线时，服务等待网络恢复，重试间隔逐步延长至 30 秒。等待期间若收到系统网络变化通知，会在下一次检查通知标记时提前重试，检查间隔最长 3 秒。若默认路由是 VPN，会继续查找活动的以太网或 Wi-Fi 网卡。绑定新地址成功后才更新配对文件。汇总期间切换网络时，原请求可在 Mac 上继续处理，内容相同的重试可复用成功结果。

登录任务位于 `~/Library/LaunchAgents/local.dayecho.text.plist`，运行副本在应用支持目录的 runtime 子目录。更新代码后，再次运行 PlanA.command 可更新后台副本。默认在本机缓存 24 小时用于去重。下面的环境变量自定义选项适用于前台启动方式。

## 其他模式的前台启动与配对

1. 确保 Mac 上已有 Python 3.9 以上版本。双击本目录的 **Start.command**，首次建议回车选择 **1 演示**。也可在本目录执行 `python3 -B launcher.py`。出现地址、证书指纹及服务模式后，保持窗口开启。
2. Mac 和 iPhone 连接同一可信 Wi-Fi。可用上方的扫码方式配对，也可通过通用剪贴板配对。双击 **Pair.command**，或在本目录运行 `python3 -B launcher.py pair`，把复制的配对信息粘贴到 iPhone 的拾声设置。核对证书指纹，再检查连接。允许应用访问本地网络。配对口令与 API Key 相互独立。
3. 配对信息包含个人服务的访问口令。请勿使用聊天、邮件、云笔记传递，也不要把它放进项目目录。完成配对后复制一段普通文字覆盖剪贴板。无需在 iPhone 安装自签根证书。
4. 在 Mac 窗口按 Control+C 停止服务。前台方式不自动调整网卡、不发布 Bonjour。网络改变后请重新启动前台服务，用 Pair.command 更新手机中的配对地址。只改 IP 会保留有效证书和配对令牌。

若自动识别了错误的网卡，可在本目录用实际的 Mac 局域网 IPv4 地址指定 `DAYECHO_HOST` 后运行启动器。不要使用 0.0.0.0 作为配对地址，不要转发端口到公网。某些校园网会阻止同网段设备相互访问。

## 正式使用

重新运行 **Start.command**，选择下列模式。只有在取得录音及上传的许可后才应启用真实功能。选 2 或 3 时，启动器要求用户输入 YES 确认，再以隐藏输入接收已绑定赠额的组织项目 API Key。Key 只传给本次服务进程。已配置 `OPENAI_API_KEY` 时不再询问 Key。

| 选项 | 文件转写 | 日志、笔记、任务和明日安排 |
|---|---|---|
| 1 演示 | 拒绝录音，仅接受内置测试占位符 | 本地固定示例，含演示标记 |
| 2 订阅总结 | OpenAI `gpt-transcribe` | 本机 `codex exec`，需要已登录 ChatGPT 订阅的 Codex CLI |
| 3 API 总结 | OpenAI `gpt-transcribe` | OpenAI Responses API，`gpt-5.4-mini`，关闭响应保存 |
| 4 仅文字 | iPhone 端 Apple 本机转写，Mac 拒收音频 | 通过 Mac 的 Codex CLI 提交文字，使用 ChatGPT 订阅 |
| 5 Mac 本机 | 在 Mac 上用已安装的 Whisper small 转写单段录音 | 可选 Codex 文字整理，需另行登录和授权 |

**已有 ChatGPT 订阅时可先试 4。** 在 iPhone 选择本机转写，确认有权限分享转写文字后在 Mac 输入 YES。该模式不需要 API Key，转写由 iPhone 完成。Mac 在读取音频请求正文前就会拒绝录音接口并返回 403，手机本机转写不成功时也不会代为上传。

1.3 起，手机发送汇总请求时会附带用户确认的汇总方式。若 Mac 在连接检查后切换了方式，服务会返回 409，保留原文并停止处理。选 3 时需将手机和 Mac 同时更新到 1.3 或更高版本。旧手机仍可使用方案 A。音频接口采用 [OpenAI 文件转写](https://developers.openai.com/api/docs/guides/speech-to-text/)，拾声的单段上限为 15 分钟、24 MB。

选择 2 或 4 时，CLI 只接收文字，模型仍通过网络处理。服务检查 CLI 的 ChatGPT 登录状态，使用临时目录、只读沙箱，禁用 Shell、浏览器、搜索、插件等能力，不向 CLI 传递 API Key 或服务令牌。旧版 CLI 若缺少所需开关会报错。若 Codex 登录或模型失败，服务不会自行切换到 API 付费总结。

按 [OpenAI 赠额规则](https://developers.openai.com/api/docs/guides/chatgpt-api-credits)，组织的 API 赠额用尽后可能继续使用已购余额，另需留意自动充值设置。实际余额及模型权限分别见 [Credit grants](https://platform.openai.com/settings/organization/billing/credit-grants) 和 [Limits](https://platform.openai.com/settings/organization/limits)。本工具不能从项目 Key 推算组织赠额余额。

### 在 Mac 本机用 Whisper 转写

选项 5 是独立的前台模式。默认的演示、方案 A 和选项 4 保持原来的行为。只要本机转写时，不需要 API Key 或 Codex 登录。文字整理和问答仍会通过 Codex 发送文字，请先核对手机上已有的授权。

准备 [OpenAI Whisper](https://github.com/openai/whisper) 和 FFmpeg。已装好可跳过安装。下面的示例使用 [Homebrew](https://formulae.brew.sh/formula/openai-whisper)，首次运行 Whisper 会下载多语言 small 模型，使用临时生成的 1 秒静音完成预热。

```sh
brew install openai-whisper ffmpeg
python3 -B - <<'PY'
import subprocess, tempfile
with tempfile.TemporaryDirectory() as folder:
    subprocess.run(["ffmpeg", "-v", "error", "-f", "lavfi", "-i", "anullsrc=r=16000:cl=mono",
                    "-t", "1", "example.wav"], cwd=folder, check=True)
    subprocess.run(["whisper", "example.wav", "--model", "small", "--language", "zh",
                    "--device", "cpu", "--fp16", "False", "--output_format", "txt"], cwd=folder, check=True)
PY
```

1. 确认没有正在处理的请求。若方案 A 正在运行，先按上文停止它，再运行 `Start.command` 选择 5。服务只使用本地缓存中与[官方版本](https://github.com/openai/whisper/blob/main/whisper/__init__.py)校验一致的 `small.pt`，默认位置为 `~/.cache/whisper/small.pt`。设置过 `XDG_CACHE_HOME` 时优先用该缓存目录。
2. 保持终端开启。新版手机单段确认后，才会通过配对的 HTTPS 连接传输对应录音。旧客户端不能启用这个入口。服务同时处理一段录音，忙时不排队，失败不会转交给云端。
3. 临时音频、解码文件和模型输出在请求结束时清理，不使用云端转写缓存或付费分钟预算。中途关闭手机页面无法撤回已发出的音频。服务被强制结束时可能留下临时文件。需要退出时，等转写结束再按 Control-C。若要恢复纯文字方案 A，重新运行 `PlanA.command`。

录音给 Mac 处理时，音频会离开 iPhone。使用自己的 Mac 和可信局域网，先征得许可。转写可能漏字或猜错内容，尤其要回听核对姓名、时间和地点。

为减少静音时凭空生成的文字，解码后所有 100 毫秒片段的均方根音量都低于约 −66 dBFS 时，服务会跳过识别。结果有至少 12 段、其中八成以上文字完全相同时，也会提示回听。轻声或反复练习同一句话可能触发提示，原录音仍保留在手机。

## 预算和数据保护

| 环境变量 | 默认值 | 含义 |
|---|---|---|
| `DAYECHO_DAILY_MINUTES` | 360 | 每日云端转写上限，按每段时长向上取整到秒。设为 0 可暂停新云端转写 |
| `DAYECHO_DAILY_SUMMARIES` | 24 | 日志整理和问答共用的每日模型调用上限。长日志分组和最终汇总按多次统计 |
| `DAYECHO_CACHE_HOURS` | 24 | 0 仅在内存中去重，1 至 24 表示本地缓存时长 |
| `DAYECHO_PORT` | 8787 | 监听的 TCP 端口 |
| `DAYECHO_STATE` | `~/Library/Application Support/DayEcho` | 仅本人可访问的状态目录，权限 0700 |

在 iPhone「设置 → Mac 服务」或运行 `CheckMac.command` 可查看当日模型调用次数。该数字只反映这一台 Mac 上的拾声服务，无法推算 Codex 订阅额度或 API 账户余额。登录自启版采用默认值。表中环境变量用于手动启动服务。

长文本先分组。每轮开始前先统计未命中缓存的不同分组，预留一次合并所需的调用。全部命中缓存时仍可继续查找合并结果。输出长度未知，后续若需多轮合并，仍可能在中途达到上限。返回次数不足时，可改选较少的内容或在次日再试。

按 Mac 的本地日期重置每日预算。这是本机用量控制，不能保证组织零超支。提交前预扣本机预算，失败也不会退回。上游超时、进程被强制结束或缓存过期后再提交，可能再次计费。

原始音频仅在上传处理期间写入临时文件校验时长。服务不记录请求正文、密钥或音频日志。默认 `ledger.sqlite3` 保存用量及成功结果，转写和生成结果为本机明文缓存，按录音编号和内容校验去重。过期结果在真实模式启动、运行期间约每 15 分钟以及正常停止时清理，关机期间不运行清理。需要尽量少留存时，在本目录执行以下命令。此设置会在真实模式启动时清除现有结果缓存，不影响用量统计，重启后无法复用前次结果。

```sh
DAYECHO_CACHE_HOURS=0 DAYECHO_DAILY_MINUTES=180 python3 -B launcher.py
```

状态目录中的 `server.key`、`server.pem` 和 `pair.json` 用于局域网配对。若怀疑口令泄露，先停止服务，移除该目录中的 `pair.json` 后再启动并重新配对。保护好 Mac 上的账户及备份。勿在共享服务器上运行。

每次向模型提交材料时，服务把片段编号映射为仅在这一次请求内有效的短编号。原始转写、时间、日期等内容仍会提交给模型。合并多批纪要时也会重新编号。服务会还原并检查每条纪要、待办的来源。检查只能确认编号属于当前材料，不能判断内容是否属实。无效的任务截止时间按未定处理。

旧版缓存尚未过期时，服务先尝试用原分组读取完整结果，这一步不调用模型。缓存缺失时，新分组仍按当前预算规则检查。若已命中的摘要无法通过来源校验，服务会停止处理，避免把损坏的结果当成缺失并重新计费。更新服务不会重置每日上限。

云端转写完成却没有文字时，录音可能已经计费。服务会保留这次空结果的缓存，并提示回听或在 iPhone 上转写。缓存有效时重复提交同一段录音不会再次调用云端模型。

## 开发与验证

在本目录运行 `python3 -B -m unittest -v`。另可运行 `./ShowPairing.command --self-test` 在内存中生成并识别虚构二维码，不打开配对窗口，不读取实际配对信息。测试只连接回环地址，使用临时证书、合成静音和模拟上游，不发送真实转写或 Codex 请求。使用 macOS 自带的 afinfo、afconvert、OpenSSL，无需安装 Python 依赖包。

需要自行配置 HTTPS 时运行 `python3 -B dayecho.py`。显式设置 `DAYECHO_HOST`、`DAYECHO_CERT`、`DAYECHO_KEY` 和随机 `DAYECHO_TOKEN`，建议用 `secrets.token_urlsafe(32)` 生成。默认为 127.0.0.1、mock。只有回环地址可省略 TLS。模式 2 和 3 需设置 `DAYECHO_MODE=live`、`DAYECHO_SUMMARY=codex` 或 `api`、`OPENAI_API_KEY`。模式 4 设置 `DAYECHO_MODE=live`、`DAYECHO_SUMMARY=codex` 和 `DAYECHO_AUDIO=0` 即可。手动配置不会自动生成配对文件。

所有请求均需 Bearer 令牌。新客户端可在 `GET /health` 中加入 `X-DayEcho-Budget: 1`，真实服务可返回 `digestBudget`（day、used、limit）。同时发送 `X-DayEcho-Expect: 100-continue` 可查询是否支持先校验请求头。服务返回 `acceptsContinue: true` 时，问答和至少 64 KiB 的请求使用 `Expect: 100-continue`。旧版仍可使用普通请求。

在健康检查中带上 `X-DayEcho-Questions: 1`，只有真实 Codex 服务可返回 `questions: true`。问答请求必须声明 `X-DayEcho-Summary: codex`。每条摘录仅包含从 S1 起的连续编号 id、当地时间 recorded（yyyy-MM-dd HH:mm:ss）和原文 text。

| 方法和路径 | 请求 | 结果 |
|---|---|---|
| GET /health | 无正文 | mode、summary、audioEnabled（仅 2 和 3 为 true）。只有选项 5 返回 `localWhisper: "small-v1"` |
| POST /v1/mac-transcribe | 仅模式 5。单轨 AAC M4A，不超过 24 MB 和 15 分钟。需 `X-Clip-ID` UUID 与 `X-DayEcho-Whisper: small-v1` | id 和 segments，每段含起始毫秒 milliseconds、文字 text |
| POST /v1/transcribe | `audio/mp4`，`X-Clip-ID` 为 UUID。单轨 AAC 的 M4A 最大 24 MB，最长 15 分钟。演示仅接收字节串 `DAYECHO_DEMO_V1` | text |
| POST /v1/digest | JSON，date 为 yyyy-MM-dd，clips 数组含 id、time（HH:mm）、text，总计最多 3 MB、5000 段 | journal、notes、tasks、plan |
| POST /v1/ask | JSON，question 和 1 至 5 条 sources，总计最多 64 KiB | points 数组含 0 至 3 组 answer、sourceID、quote |

摘要提取的来源 ID 必须能追溯到请求片段。任务日期不确定时允许为空，计划限制为指定日期的次日。请人工核对后再写入日历。
