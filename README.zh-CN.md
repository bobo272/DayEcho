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

## 使用 Codex 整理一天

录音、本机转写、校对和导出可以独立使用。若要启用文字总结，先在 Mac 上安装 Codex CLI，并使用自己的 ChatGPT 账户登录。方案 A 使用当前登录账户的 Codex 额度。服务不需要 OpenAI API 密钥，订阅额度不足时不会自动改用付费 API。

1. 让 Mac 和 iPhone 接入可互访的可信局域网。在项目根目录依次运行以下命令。首条命令为当前 Mac 用户注册登录启动项，按回车后服务继续运行。第二条命令将配对信息复制到剪贴板。

   ```sh
   ./Server/PlanA.command
   ./Server/Pair.command
   ```

2. 先退出示例，在 iPhone「拾声 → 设置 → 配对 Mac 服务」中粘贴配对信息。核对地址和证书指纹，允许访问本地网络，点「验证并保存」。完成后用普通文字覆盖剪贴板。
3. 保持「使用 OpenAI 转写」关闭。确认有权分享相关文字，打开「允许 AI 整理文字」。先添加一条虚构手记，在「日志」生成日记和计划。核对内容后再确认写入日历。
4. 可选启用「每晚自动汇总」。应用从 21:30 后请求系统调度，运行时间由 iOS 决定。使用总结功能时，Mac 需要处于登录、唤醒和联网状态。

更换 Wi-Fi 后，Mac 会重新选择局域网地址。iPhone 可通过 Bonjour 发现已配对服务，并用保存的完整证书指纹验证身份。若访客网络限制设备互访或组播，请改用可互访网络。换电脑、证书或令牌后需重新配对。

停止后台服务并取消登录自启可运行以下命令。

```sh
./Server/PlanA.command stop
```

若选择云端音频转写或 API 总结，需要另行配置自己的 API 密钥，可能产生费用。请先阅读 [Mac 服务、数据缓存与用量设置](Server/README.md)。

## 隐私和维护

- 配对信息包含访问令牌。请勿将其、录音、日志、账号凭据或签名文件提交到 GitHub，也不要贴到 Issue 或截图里。
- 方案 A 通过网络提交文字。Mac 默认会在本地缓存成功结果 24 小时，以减少重复处理。在不可信网络中可先停用服务。请勿将服务端口映射到公网。
- 本地签名配置 `Config/Local.xcconfig` 已被 Git 忽略。如果在 Xcode 中直接选择团队，提交前请检查工程文件的变更。

## 构建与测试

以下检查可在 Mac 上运行。测试使用临时证书、模拟响应和回环网络，无需真实用户数据或付费模型。

```sh
swift test --build-system native
(cd Server && python3 -B -m unittest -v)
python3 -B Verification/check.py
xcodebuild -project DayEcho.xcodeproj -scheme DayEcho -configuration Release \
  -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
```

[GitHub Actions](.github/workflows/checks.yml) 会执行基础文件检查、Swift 和 Python 测试、跨端 HTTPS 验证及两端未签名构建。可从 [Phone](Phone)、[Watch](Watch)、[Shared](Shared) 和 [Server](Server) 查看各端实现。

## 第三方组件

波形使用 [DSWaveformImage 14.5.0](https://github.com/dmrschmidt/DSWaveformImage/tree/14.5.0)。本地副本保留其 [MIT 许可证](Vendor/DSWaveformImage/LICENSE) 和 [第三方声明](Phone/ThirdPartyNotices.txt)。
