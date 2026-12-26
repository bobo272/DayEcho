#!/bin/zsh
set -eu
cd "$(dirname "$0")"
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
phone=$(xcrun simctl list devices available --json | python3 -c '
import json,sys
rows=[(int(os.split("iOS-")[-1].split("-")[0]),d) for os,devices in json.load(sys.stdin)["devices"].items() if "iOS-" in os for d in devices if d["name"].startswith("iPhone")]
available = [(version,d) for version,d in rows if version >= 26]
if not available: sys.exit("请在 Xcode 的 Components 中安装 iOS 26 或以上模拟器并创建一台 iPhone。")
print(max(available,key=lambda row:(row[1]["state"]=="Booted",row[0],row[1]["name"]=="iPhone 17 Pro"))[1]["udid"])
')
echo '正在构建拾声的本地示例，无需开发者账号或 API 密钥…'
derived=$(mktemp -d -t DayEchoPreview)
trap 'rm -rf -- "$derived"' EXIT
xcrun simctl bootstatus "$phone" -b
xcodebuild -quiet -project DayEcho.xcodeproj -scheme DayEcho -configuration Debug -destination "platform=iOS Simulator,id=$phone" -derivedDataPath "$derived" DAYECHO_ID=local.dayecho.preview CODE_SIGNING_ALLOWED=NO build
xcrun simctl install "$phone" "$derived/Build/Products/Debug-iphonesimulator/DayEcho.app"
xcrun simctl launch --terminate-running-process "$phone" local.dayecho.preview -AppleLanguages '(zh-Hans)' -AppleLocale zh_CN -example
developer=$(xcode-select -p)
if [[ -d "$developer/../Applications/DeviceHub.app" ]]; then
    open "$developer/../Applications/DeviceHub.app"
    echo '若没有自动显示模拟器，请在 Device Hub 中选择刚启动的 iPhone。'
else
    open -a Simulator --args -CurrentDeviceUDID "$phone"
fi
echo '已启动。可点「日志」查看示例，或退出示例后添加手记。'
