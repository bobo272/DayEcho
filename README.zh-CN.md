# DayEcho · 拾声

[English](README.md) · **简体中文**

用 Apple Watch 记录获准录制的课程和对话，在 iPhone 上回听、转写和校对。需要总结时，可让配对的 Mac 通过 Codex 整理当天的文字，生成带原文出处的纪要、日记、待办和次日计划。

<p align="center">
  <img src="Screenshots/Timeline.png" width="31%" alt="时间线与录音时长">
  &nbsp;&nbsp;
  <img src="Screenshots/Journal-Dark.png" width="31%" alt="深色外观的日志和原文出处">
</p>

<p align="center">iPhone 模拟器中的虚构课程示例</p>

## 工作方式

| 设备 | 功能 | 数据流向 |
| --- | --- | --- |
| Apple Watch | 手动开始和停止录音，选择人声检测或连续录音 | 片段发送至配对的 iPhone。手机确认收妥后，手表清理对应副本 |
| iPhone | 本机普通话转写、波形回放、文字校对、搜索、手记和导出 | 默认本机保存。可单独授权文字整理和云端转写 |
| Mac（可选） | 通过 HTTPS 接收已授权的请求，使用 Codex CLI 或单独配置的 API | 推荐的「方案 A」拒收音频，只将已授权的文字交给 Codex 处理 |

**录音前请征得参与者同意。** 人声检测在安静时仍会使用麦克风，能减少保存的音频，不能保证节省多少电。watchOS 可能中断后台录音。重要场合请先短录、同步和回听，结束后主动停止。

## 快速体验

准备一台安装 Xcode 27、iOS 与 watchOS SDK、Python 3.9 或更高版本的 Mac。先在 Xcode 中安装 iOS 26 或更高版本的模拟器并创建一台模拟 iPhone。

在项目根目录运行以下命令，无需配置开发团队、Codex 账号或 API 密钥。

```sh
./Preview.command
```

在「时间线」查看示例，切换到「日志」并点「原文」回看出处。模拟器只能展示应用流程。实际麦克风、手表同步、语音资源和续航需要在真机上验证。

## 安装到自己的设备

需要运行 iOS 26 或更高版本的 iPhone，以及与其配对、运行 watchOS 11 或更高版本的 Apple Watch。仓库提供源码。每位使用者应在自己的 Mac 上签名和安装。

1. 复制本地配置模板，设置自己唯一的反向域名包名。将模板中的 `DEVELOPMENT_TEAM` 取消注释并填入自己的开发团队 ID，也可在 Xcode 选择团队。手表包名由工程自动派生。

   ```sh
   cp Config/Local.xcconfig.example Config/Local.xcconfig
   ```

2. 打开 [DayEcho.xcodeproj](DayEcho.xcodeproj)。在 Xcode 登录 Apple 账户，为 `DayEcho` 和 `DayEchoWatch` 选择同一个团队和自动签名。按系统提示完成设备配对、信任和开发者模式设置。
3. 选择 `DayEcho` 运行到 iPhone。若手表没有自动安装，改选 `DayEchoWatch` 运行到配对手表。打开两端应用，在手机「设置 → Apple Watch」确认配对状态。
4. 在手机「设置」中检查本地普通话模型，按需下载。在手表上开始一次测试录音，停止并等待同步，再到手机回听和校对。

免费个人开发团队的描述文件有效期为 7 天。续签时保留原开发团队和包名，覆盖安装前先导出重要记录。参阅 [Apple 开发者账户说明](https://developer.apple.com/cn/help/account/basics/about-your-developer-account/) 和 [设备配对说明](https://developer.apple.com/documentation/xcode/managing-your-simulated-and-physical-devices-in-device-hub/)。

## 查找和回听

退出示例，在「时间线」打开录音。轻点波形或拖动进度条定位，点箭头前进或后退 10 秒，也可选择 0.75× 到 2× 的播放速度。点右上角的星标可收藏记录。

用放大镜跨日期搜索。多个关键词以空格分隔，例如 `天文学 14:30`，结果需要同时满足这两个条件。也可以筛选收藏、录音、手记或待转写片段，点结果直接打开详情。

使用中文输入法时也可以输入全角时间 `１４：３０` 或完整日期 `2026年12月26日`。

新建手记时，iPhone 会自动保留一份本机草稿。看到「草稿已存到本机」后，可退出编辑器，之后点「继续写手记」。草稿在正式保存前不会出现在搜索、导出或汇总中。

在「日志」点「导出当天原文」可在离线时分享已选的文字。

### 本机转写与按段回听

拾声会检查 iPhone 上可用的普通话模型。两种模型都已安装时，优先使用适合长录音的模型。设备仅支持或只装了 [Apple 的本机听写模型](https://developer.apple.com/documentation/speech/dictationtranscriber) 时，可以复用听写模型。实际支持情况取决于设备和语言。

- **等待模型**　进入「设置 → 设备端转写」，点「准备本地中文模型」[开始下载](Screenshots/Model.png)。取消不影响已保存的录音。模型就绪后队列会在手机上继续，缺少本机模型不会自动改用收费转写。
- **定位原话**　新完成的本机转写如果带有时间信息，在详情中点「按段回听」，按原文或时间查找，点一段从对应位置播放。从全局搜索打开录音时，点「定位搜索结果」可带入匹配的关键词。
- **校对或删除后**　修改并保存原文或删除录音会清除旧定位。没有时间信息的旧录音仍可用波形和进度条。定位信息留在本机，不进入摘要请求和文字备份。

<p align="center">
  <img src="Screenshots/Sections.png" width="245" alt="一节课中的六处原文时间点">
  &nbsp;
  <img src="Screenshots/Jump.png" width="245" alt="查找 M42，跳到 06:09">
</p>
<p align="center">模拟器画面，使用虚构的天文课程与模拟时间点</p>

### 选择整理范围

上课时录了几段讨论，午休又写了私人手记，可以在「日志 → 整理范围」搜“午休”或输入时间，取消勾选这篇手记。返回日志后，「导出所选原文」可以离线核对将要整理的内容。

- 在时间线长按记录、打开详情、写手记或导入录音时也能选择。勾选只表示这条文字可参与整理，仍需在设置中单独授权。批量更改只影响当前列出的记录，之后收到的录音保持默认设置。
- 排除的文字不会进入后续手动整理、等待连接的请求、每晚汇总和原文批量导出。待发送文字变化时，之前的单次请求会取消。已提交的内容无法撤回。引用过排除项的旧日志会保留，并暂时隐藏分享按钮。
- 录音的转写方式独立设置。如需全程留在本机，请关闭「使用 OpenAI 转写」和「允许 AI 整理文字」，并留意自行分享的内容。排除项仍可在本机搜索、单独分享并保存到加密备份。

### 跨天查找与待办

在「查找记录」选择「全部」，搜索结果也会包含日志和待办。「日志与纪要」可匹配日记、课程纪要和计划草案。「待办事项」按截止时间排列，未设时间的事项排在有期限的事项之后，已完成的单独列出。点圆圈切换完成状态，点标题回到当天日志。

### 备份与恢复文字

备份保留文字的整理范围。相同记录的设置不一致时，恢复预览会列出需要从整理中排除的本机记录。恢复不会自动放宽选择。含排除项的文件需要 1.7 或更新版本读取。未排除任何记录时仍使用兼容 1.6 的文件格式。

换机或重装前，打开「设置 → 文字备份与恢复 → 创建加密备份」，设置至少 10 个字符的密码，将 `.dayecho` 文件存到「文件」。仅保存在同一部手机上无法防范手机丢失。请另存到可信的位置，密码分开保管。拾声无法找回密码。

- 备份包含已保存的手记、转写、收藏、日志、待办进度和日历保存标记。录音、尚未转写的片段、草稿、配对凭据和等待中的请求不写入文件。
- 选择「从文件恢复」，输入密码，核对预览后确认。恢复会保留本机的修改和现有日志，跳过本机标记为已删除的记录。全新安装时，旧备份可能包含备份后才删除的内容。
- 恢复不会向系统日历添加事件。新增文字会取消受影响日期的等待整理请求。含恢复文字的日期会跳过每晚自动汇总，仍可手动整理。
- 备份文件上限为 32 MB，使用 [Apple CryptoKit AES-GCM](https://developer.apple.com/documentation/cryptokit/aes/gcm) 和带随机盐的 PBKDF2-HMAC-SHA256，迭代 60 万次。参见 [OWASP 参数说明](https://cheatsheetseries.owasp.org/cheatsheets/Password_Storage_Cheat_Sheet.html#pbkdf2)。

<p align="center">
  <img src="Screenshots/Scope.png" width="29%" alt="只整理课堂笔记，排除午休手记">
  &nbsp;&nbsp;
  <img src="Screenshots/Tasks.png" width="29%" alt="跨天待办列表">
  &nbsp;&nbsp;
  <img src="Screenshots/Restore.png" width="29%" alt="备份恢复前的预览">
</p>

<p align="center">模拟器中的虚构记录</p>

### 旧课与长录音

点时间线上方的日期，圆点标出有记录或日志的日子。切换至「有记录」可跳回旧课，也能看到哪些日志需要更新。示例模式隐藏个人日期。

点加号，选择「导入 M4A」。保存前核对日期和时间，也可采用文件修改时间。文件修改时间可能和录音时间不同。手动导入默认在 iPhone 上转写，按此方式导入后，重试也不会上传音频。文字汇总另行授权。

本机导入采用分块复制，可用空间和系统解码能力会影响结果。启用云端转写后，15 分钟且 24 MB 以内的 AAC 录音才会显示 API 选项。时长至少一分钟的录音在暂停或离开详情时会记住播放位置，开头和结尾各五秒除外。点「回到开头」可清除进度。

### 查看手表报告

「时间线」会在手表上次报告正在录音或有待确认片段时显示当天状态。点它或进入「设置 → 录音与耗电」可查看当时开启时长、保留时长和待确认片段数。待确认可能包括手机已经保存、但手表还没有收到回执的片段。想手动重试时，把设备放在附近，打开两端的拾声，在手表上点「记录与同步 → 重试同步」。

- 报告通过 [WatchConnectivity](https://developer.apple.com/documentation/watchconnectivity/wcsession/updateapplicationcontext%28_%3A%29/) 更新，可能延迟。开始和结束时尝试更新，录音期间复用已有检查，通常间隔约 10 分钟。超过一天的报告不再展示。请以手表当前界面为准。这个功能不能远程开启麦克风。
- 可用空间少于 24 MB 时不开始录音。录音期间约每分钟检查一次，低于 16 MB 就停止并尝试保存当前片段。两个阈值是拾声的保护设置。读数不可用时保留原有的写入错误处理。不会主动删除未确认的录音。
- 空间检查只在手表上执行。因空间不足停止的一次录音不发送耗电统计。两个应用包都包含隐私清单，列出 [Apple 要求说明用途的 API](https://developer.apple.com/documentation/bundleresources/app-privacy-configuration/nsprivacyaccessedapitypes/nsprivacyaccessedapitypereasons)。上架前仍需按实际部署审查隐私披露。

<p align="center">
  <img src="Screenshots/Status.png" width="29%" alt="手机等待手表片段">
  &nbsp;&nbsp;
  <img src="Screenshots/WatchReport.png" width="29%" alt="手表上次报告详情">
</p>

<p align="center">模拟器中的合成报告</p>

### 录音与耗电

「设置 → 录音与耗电」显示最近 60 次记录，并分模式汇总最近七天的情况。每小时平均下降的电量按录音时长加权，只纳入持续至少 30 分钟、有完整读数且监测期间未充电的记录。电量读数反映整块手表的活动。跳过的音频时长无法直接换算为省电比例。手表会在当地午夜分段，次日录音单独归档。

## 使用 Codex 整理一天

录音、本机转写、校对和导出可以独立使用。若要启用文字总结，先在 Mac 上安装 Codex CLI，并使用自己的 ChatGPT 账户登录。方案 A 使用当前登录账户的 Codex 额度。服务不需要 OpenAI API 密钥，订阅额度不足时不会自动改用付费 API。

1. 让 Mac 和 iPhone 接入可互访的可信局域网。在项目根目录依次运行以下命令。首条命令为当前 Mac 用户注册登录启动项，按回车后服务继续运行。第二条命令在 Mac 上显示配对二维码，窗口会在 60 秒后关闭。

   ```sh
   ./Server/PlanA.command
   ./Server/ShowPairing.command
   ```

2. 退出示例，打开 iPhone「拾声 → 设置 → 配对 Mac 服务」，允许访问本地网络。点「扫描 Mac 配对码」并允许相机访问。也可在 Mac 运行 `./Server/Pair.command`，通过通用剪贴板粘贴到手机配对页。完成后复制普通文字覆盖剪贴板。
3. 比对两端显示的证书指纹。一致后点「验证并保存」，选择「仅保存配对」保持分享关闭。已获授权时也可点「允许用 Codex 整理文字」。两种选择都不会开启录音上传或每晚自动汇总。
4. 在设置中确认 Mac 显示「已连接」，汇总方式为「Codex 订阅」。之后也可在「允许 AI 整理文字」里更改授权。先选一个只含虚构手记的日期，在「日志」点「生成日记和计划」。核对每一项日程再决定是否写入日历。
5. 可选启用「每晚自动汇总」。iOS 决定 21:30 之后的执行时间，重新打开应用时可补做最近三个未完成的日期，可能包括历史记录。白天录音时 Mac 可以休眠。汇总时需要 Mac 已登录、唤醒、联网且手机能连上它。

### 一篇日志要调用几次模型？

在 iPhone 的[设置 → Mac 服务](Screenshots/Budget.png)或 Mac 的 [CheckMac.command](Server/CheckMac.command) 查看当天次数。拾声只统计这台 Mac 的汇总调用，按 Mac 本地日期重置。Codex 的订阅额度与 API 余额需要另行查看。

- 短日志通常只需一次调用。长课要分组处理，再合并。每轮开始前先查缓存，预计剩余次数不足就提前提示。中间摘要过长时，后续仍可能需要更多轮。
- 默认每天最多 24 次，调用失败也计数。达到[当日上限](Screenshots/BudgetLimit.png)后，相同内容仍可尝试读取缓存。也可以缩小整理范围，或先导出原文。单次最多提交 5,000 条记录，编码后的请求不能超过 3 MB。
- 启用每晚汇总后，手机对同一日期的记录每天最多自动提交一次。当天如果已经通过「连接后整理」提交，每晚汇总也会跳过。连接检查失败不占这次机会。需要时可手动重试。

### Mac 暂时不在线时

已配对并授权 Codex 整理文字后，可以在「日志」点「连接后整理」，核对日期和条数再确认。24 小时内，拾声在前台且能连接 Mac 时会发送这份文字一次，不含录音。可在日志或「设置 → 等待 Mac 整理」中取消。文字或授权变动后，请求自动失效。如果发送后断网，先检查日志，再决定是否手动重试。「每晚自动汇总」单独授权。

日程草案按开始时间排序，只保留次日内互不重叠的时段。拾声不会读取已有的日历事件，请在系统日历编辑页确认时间后再保存。

### 连接问题

先在 Mac 上运行 [CheckMac.command](Server/CheckMac.command)，只读检查登录服务、局域网、HTTPS 配对、Bonjour 和 Codex 登录状态。自检不会调用模型。即使 Mac 自检通过，仍需在手机上确认本地网络权限。

- **配对失败**　检查 iPhone 上拾声的「本地网络」权限、Mac 防火墙提示和网络是否允许设备互访。配对时可点「重新查找」，已配对时点「检查连接」。
- **更换 Wi-Fi**　两端接入新网络后打开拾声。方案 A 会更新服务地址，iPhone 通过 Bonjour 查找已配对的 Mac，并核验完整证书指纹。若组播受限但能直连，可用「更新配对」重新扫码或粘贴。
- **云端开关不可用**　先退出示例，检查是否已连接到正式服务。换电脑、证书或令牌后需重新配对。更新配对或切换汇总方式后，请重新确认相关授权。方案 A 不接受录音上传。

停止后台服务并取消登录自启可运行以下命令。

```sh
./Server/PlanA.command stop
```

若选择云端音频转写或 API 总结，需要另行配置自己的 API 密钥，可能产生费用。使用 API 总结时请将手机端与服务端都更新至 1.3 或更高版本，服务端会在调用模型前核对授权的汇总方式。请先阅读 [Mac 服务、数据缓存与用量设置](Server/README.md)。

## 隐私和维护

- 二维码和剪贴板中的配对信息包含访问令牌。关闭窗口不会撤销令牌。请勿将其、录音、日志、账号凭据或签名文件提交到 GitHub，也不要贴到 Issue 或截图里。
- 方案 A 通过网络提交文字。Mac 默认会在本地缓存成功结果 24 小时，以减少重复处理。在不可信网络中可先停用服务。请勿将服务端口映射到公网。
- 本地签名配置 `Config/Local.xcconfig` 已被 Git 忽略。如果在 Xcode 中直接选择团队，提交前请检查工程文件的变更。

## 构建与测试

以下检查可在 Mac 上运行。测试使用临时证书、模拟响应和回环网络，无需真实用户数据或付费模型。

```sh
swift test --scratch-path "$(mktemp -d)"
(cd Server && python3 -B -m unittest -v)
./Server/ShowPairing.command --self-test
python3 -B Verification/check.py
xcodebuild -project DayEcho.xcodeproj -scheme DayEcho -configuration Release \
  -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
```

[GitHub Actions](.github/workflows/checks.yml) 会执行基础文件检查、Swift 和 Python 测试、跨端 HTTPS 验证及两端未签名构建。可从 [Phone](Phone)、[Watch](Watch)、[Shared](Shared) 和 [Server](Server) 查看各端实现。

## 第三方组件

波形使用 [DSWaveformImage 14.5.0](https://github.com/dmrschmidt/DSWaveformImage/tree/14.5.0)。本地副本保留其 [MIT 许可证](Vendor/DSWaveformImage/LICENSE) 和 [第三方声明](Phone/ThirdPartyNotices.txt)。
