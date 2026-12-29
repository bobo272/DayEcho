# DayEcho · 拾声

[English](README.md) · **简体中文**

用 Apple Watch 记录获准录制的课程和对话，在 iPhone 上回听、转写和校对。需要总结时，可让配对的 Mac 通过 Codex 整理当天的文字，生成带原文出处的纪要、日记、待办和次日计划。

**源码分发** · iOS 26+ · watchOS 11+ · 简体中文界面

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

可选的[「我的对话」](Docs/Review.zh-CN.md#我的对话实验功能)在 iPhone 上匹配自己的声音并保留前后对话。只影响回听视图，录音和整理范围保持原样。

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
   cp -n Config/Local.xcconfig.example Config/Local.xcconfig
   ```

2. 打开 [DayEcho.xcodeproj](DayEcho.xcodeproj)。在 Xcode 登录 Apple 账户，为 `DayEcho` 和 `DayEchoWatch` 选择同一个团队和自动签名。按系统提示完成设备配对、信任和开发者模式设置。
3. 选择 `DayEcho` 运行到 iPhone。若手表没有自动安装，改选 `DayEchoWatch` 运行到配对手表。打开两端应用，在手机「设置 → Apple Watch」确认配对状态。
4. 在手机「设置」中检查本地普通话模型，按需下载。在手表上开始一次测试录音，停止并等待同步，再到手机回听和校对。

免费个人开发团队的描述文件有效期为 7 天。续签时保留原开发团队和包名，覆盖安装前先导出重要记录。参阅 [Apple 开发者账户说明](https://developer.apple.com/cn/help/account/basics/about-your-developer-account/) 和 [设备配对说明](https://developer.apple.com/documentation/xcode/managing-your-simulated-and-physical-devices-in-device-hub/)。

### 使用前检查

在空白时间线或「设置」中打开「使用前检查」。只有 iPhone 时，可以直接写手记、导入录音。

- **手表录音**　看到「等待手表安装」，在 iPhone 的 [Watch App](https://support.apple.com/zh-cn/109023) 打开「我的手表 → App」，在「可用 App」中找到拾声并点「安装」。装好后，先征得同意，试录一小段，停止后在手机上回听，确认同步成功。
- **手机转写**　查看普通话模型状态。需要时点「准备本地中文模型」。不支持时也可保留录音、手动补写文字。
- **整理日志**　确认 Mac 连接和处理方式。页面会区分 Codex 单次整理、持续授权和按量计费的 API。打开检查页不会开始录音，也不会开启上传。

[等待安装](Screenshots/SetupGuide.png) · [可以单次整理](Screenshots/SetupReady.png)　模拟器演示状态。

## 在 iPhone 上预览摘要

在「日志」选好「整理范围」，点 **本机摘要预览**。支持简体中文的 Apple 智能模型就绪后，iPhone 可以直接概括所选文字，无需连接 Mac。关闭预览不会改动日志。模型不可用时，拾声会显示原因，不会自动转到云端。

想每次手动决定是否发送原文，配对时选「仅保存配对」，保持「允许 AI 整理文字」和「使用 OpenAI 转写」关闭。[了解预览、已有授权和单次整理](Docs/Journal.zh-CN.md)。

## 可选的 Codex 文字总结

Mac 休眠时，仍可以用手表和 iPhone 录音、转写、搜索和导出。生成日志时，Mac 需要登录桌面、保持唤醒并联网，手机要能在局域网内连上它。

1. 先用自己的 ChatGPT 账户登录 Codex CLI，再按[方案 A 配对说明](Docs/Mac.zh-CN.md)连接 Mac。方案 A 只接收已授权的文字，使用当前账户的 Codex 额度。录音留在自己的设备上，额度不足时不会自动改用付费 API。
2. 在 iPhone 选择「仅保存配对」。找一个没有其他记录的日期，写一条虚构手记。
3. 打开「日志」，核对「整理范围」，点「只整理这一次」。查看生成的纪要和待办，想添加日程时，在系统日历编辑器里确认。

长内容可能需要多次模型调用。云端音频转写和 API 文字总结均为可选功能，需要另行配置自己的 API 密钥，可能产生费用。

## 使用指南

| 指南 | 可以做什么 |
| --- | --- |
| [手表录音与同步](Docs/Recording.zh-CN.md) | 设置录音时长、标记重点、排查待传片段、查看耗电报告 |
| [回听、转写与备份](Docs/Review.zh-CN.md) | 搜索课堂原话、连续回听、校对文字、恢复记录和清理空间 |
| [日志、待办与日程](Docs/Journal.zh-CN.md) | 选择文字范围、整理一次或每天汇总、核对来源、添加日程 |
| [连接 Mac](Docs/Mac.zh-CN.md) | 设置仅文字服务、核对配对信息、换网重连和排障 |

## 隐私和维护

| 权限 | 何时需要 |
| --- | --- |
| Apple Watch 麦克风 | 在手表上确认开始录音后 |
| iPhone 本地网络 | 查找并连接自己的 Mac |
| iPhone 相机 | 扫描 Mac 配对码。选择粘贴配对信息时无需相机 |

iPhone 端不会通过手机麦克风录音，也不会读取已有日历事件。删除应用前，请先备份重要文字，另行导出要保留的原始录音。

- 二维码和剪贴板中的配对信息包含访问令牌。关闭窗口不会撤销令牌。请勿将其、录音、日志、账号凭据或签名文件提交到 GitHub，也不要贴到 Issue 或截图里。
- 方案 A 通过网络提交文字。Mac 默认会在本地缓存成功结果 24 小时，以减少重复处理。在不可信网络中可先停用服务。请勿将服务端口映射到公网。
- 本地签名配置 `Config/Local.xcconfig` 已被 Git 忽略。如果在 Xcode 中直接选择团队，提交前请检查工程文件的变更。

### 隐藏多任务预览

离开拾声时，默认用标志遮住多任务预览中的手记、转写和弹窗内容。可在「设置 → 数据与隐私 → 隐藏多任务预览」更改。此功能不会给 App 上锁或阻止截图。组词时，系统键盘等内容仍可能显示。重新打开拾声即可查看内容。

## 构建与测试

以下检查可在 Mac 上运行。测试使用临时证书、模拟响应和回环网络，无需真实用户数据或付费模型。

```sh
swift test --scratch-path "$(mktemp -d)"
(cd Server && python3 -B -m unittest -v)
./Server/ShowPairing.command --self-test
python3 -B Verification/check.py
python3 -B Verification/audio_check.py
xcodebuild -project DayEcho.xcodeproj -scheme DayEcho -configuration Release \
  -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
```

录音检查在 Mac 的临时目录使用合成采样，核对最后的分析窗口。在 16、44.1 和 48 kHz 下，测试会解码跨午夜的 AAC 文件，比对分段前后的波形和时长。测试还会模拟队列满载和输入格式变化，检查此前收到的音频与重点标记是否保存。部分用例在分类回调时指定为人声，无需麦克风或下载语音包。

[GitHub Actions](.github/workflows/checks.yml) 会执行基础文件检查、Swift 和 Python 测试、跨端 HTTPS 验证及两端未签名构建。可从 [Phone](Phone)、[Watch](Watch)、[Shared](Shared) 和 [Server](Server) 查看各端实现。

### 可选的 iPhone 界面测试

在已配置 iPhone 模拟器的 Mac 上单独运行。

```sh
python3 -B Verification/ui_check.py
```

脚本会新建临时模拟器和测试工程。六项 XCTest 覆盖「使用前检查」、草稿恢复、排除手记、大字号换日、全天与筛选后的本机预览、核对原文、中文日期搜索和冲突索引保护。测试会核对「2月26日」和「12月26日」的记录、日志与待办，并在预览和搜索前后逐字节比对存档。只有临时副本使用模型替身。测试不录音、不配对，结束后清理模拟器和工程。

可选的声纹验证使用 macOS 普通话合成语音 Tingting 和 Eddy。构建前运行 `python3 -B Verification/prepare_voice_models.py` 可提前下载并校验模型，供离线安装。再运行 `python3 -B Verification/voice_check.py` 测试分人和匹配。存在本地模型包时，模拟器检查会额外运行录入、重启、识别、回听和删除声纹的流程。

## 第三方组件

波形使用 [DSWaveformImage 14.5.0](https://github.com/dmrschmidt/DSWaveformImage/tree/14.5.0)。本地副本保留其 [MIT 许可证](Vendor/DSWaveformImage/LICENSE) 和 [第三方声明](Phone/ThirdPartyNotices.txt)。

可选声纹模型由 Fluid Inference 将 pyannote 分段和 WeSpeaker 声纹模型转换为 Core ML。[来源与许可证](Phone/ThirdPartyNotices.txt)包括 MIT 和 CC BY 4.0。
