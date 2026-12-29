import SwiftUI
import WatchKit

@main
struct DayEchoWatchApp: App {
    @StateObject private var recorder = WatchRecorder()
    var body: some Scene {
        WindowGroup { WatchFace(recorder: recorder) }
            .backgroundTask(.watchConnectivity) { [recorder] in
                await recorder.handleConnectivityWake()
            }
    }
}

private struct WatchFace: View {
    private enum Panel: String, Identifiable {
        case settings = "录音设置", sync = "记录与同步"
        var id: Self { self }
    }

    @ObservedObject var recorder: WatchRecorder
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.isLuminanceReduced) private var dimmed
    @Environment(\.scenePhase) private var phase
    @AppStorage("batteryGuard") private var batteryGuard = true
    @AppStorage("continuousRecording") private var continuous = false
    @AppStorage("holdToStop") private var holdToStop = false
    @State private var pressingStop = false
    @State private var nextLimit: RecordingLimit = .manual
    @State private var keepMarkedAudio = false
    @State private var confirm = false
    @State private var panel: Panel?

    private let ice = Color(red: 0.40, green: 0.83, blue: 1)
    private let red = Color(red: 1, green: 0.25, blue: 0.17)
    private var busy: Bool { recorder.starting || recorder.saving }
    private var header: String {
        if recorder.recording && holdToStop && pressingStop { return "提前松手可取消" }
        return recorder.recording ? (recorder.markHint ?? recorder.status) : recorder.status
    }
    private var quiet: Bool { dimmed || phase != .active || ProcessInfo.processInfo.isLowPowerModeEnabled }
    private var animate: Bool { !quiet && !reduceMotion }
    private var meterMode: RecordingMeter.Mode {
        .init(visible: phase == .active && !dimmed, showWaveform: animate && panel == nil)
    }

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let height = geometry.size.height
            let buttonSize = max(44, min(68, height * 0.33, width - 88))
            VStack(spacing: 0) {
                HStack(spacing: 5) {
                    Circle().fill(recorder.recording ? red : ice).frame(width: 6, height: 6)
                    Text(header)
                        .foregroundStyle(recorder.recording ? .white : ice)
                        .font(.caption.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8)
                }
                .frame(height: height * 0.115)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(recorder.recording ? "麦克风已开启，\(header)" : header)

                Text(RecordingDisplay.clock(recorder.elapsed))
                    .font(.system(size: min(width * 0.22, height * 0.205), weight: .medium, design: .rounded))
                    .monospacedDigit().minimumScaleFactor(0.7).lineLimit(1)
                    .frame(height: height * 0.25)
                    .accessibilityLabel("总时长 \(RecordingDisplay.clock(recorder.elapsed))")

                LevelStrip(active: recorder.recording, level: recorder.level, elapsed: recorder.elapsed,
                           live: meterMode == .waveform, glow: animate && !reduceTransparency)
                    .padding(.vertical, height * 0.018).padding(.horizontal, width * 0.035)
                    .accessibilityHidden(true)

                HStack(spacing: 0) {
                    accessory(.settings, symbol: recorder.recording ? "bookmark.fill" : "slider.horizontal.3", size: buttonSize)
                    if recorder.recording && holdToStop {
                        HoldToStop(size: buttonSize, red: red, animated: animate, pressing: $pressingStop) {
                            guard phase == .active, panel == nil, recorder.recording else { return }
                            recorder.stop()
                            WKInterfaceDevice.current().play(.stop)
                        }
                        .disabled(phase != .active || panel != nil)
                        .id(phase == .active && panel == nil)
                    } else {
                        recordButton(size: buttonSize)
                    }
                    accessory(.sync, symbol: "arrow.triangle.2.circlepath", size: buttonSize)
                }
                .frame(height: buttonSize)
                if height >= 138 {
                    Text(footer)
                        .font(.caption2).monospacedDigit().foregroundStyle(.white.opacity(0.68))
                        .lineLimit(1).minimumScaleFactor(0.75)
                        .frame(height: height * 0.125)
                }
            }
            .frame(width: width, height: height)
            .opacity(dimmed ? 0.62 : 1)
        }
        .background(Color.black.ignoresSafeArea())
        .sheet(item: $panel) { page in
            NavigationStack {
                List {
                    switch page {
                    case .settings: settings
                    case .sync: sync
                    }
                }
                .navigationTitle(page.rawValue)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("关闭", systemImage: "xmark") { panel = nil }
                    }
                }
            }
            .alert("拾声", isPresented: errorShown(in: page)) {
                Button("知道了", role: .cancel) {}
            } message: { Text(recorder.errorMessage ?? "") }
        }
        .alert("确认开始录音？", isPresented: $confirm) {
            Button("已获许可，开始") {
                guard !busy, !recorder.recording, recorder.errorMessage == nil else { return }
                recorder.start(continuous: continuous, protect: batteryGuard, limit: nextLimit,
                               keepMarkedAudio: !continuous && keepMarkedAudio)
            }
            Button("取消", role: .cancel) {}
        } message: {
            let mode = continuous ? "完整录音会保留静音。" : "检测人声时麦克风会持续开启。"
            let end = nextLimit == .manual ? "" : "本次录制 \(nextLimit.label) 后停止。"
            let marks = !continuous && keepMarkedAudio ? "本次点书签会保留前后几秒，包括静音。" : ""
            Text(mode + marks + end + "请先告知参与者并获得许可。")
        }
        .alert("拾声", isPresented: errorShown(in: nil)) {
            Button("知道了", role: .cancel) {}
        } message: { Text(recorder.errorMessage ?? "") }
        .onChange(of: meterMode, initial: true) { _, mode in recorder.setMeterMode(mode) }
        .onChange(of: phase) { _, next in
            if next == .active { recorder.resumeSync() }
        }
        .onChange(of: recorder.recording) { _, running in
            if running {
                nextLimit = .manual
                keepMarkedAudio = false
                WKInterfaceDevice.current().play(.start)
            }
        }
    }

    private var footer: String {
        if recorder.starting { return "点按中间按钮取消" }
        if recorder.recording && holdToStop {
            let time = recorder.limit.remaining(at: recorder.elapsed).map { "剩余 " + RecordingDisplay.clock($0) }
                ?? ("已存 " + RecordingDisplay.savedTime(recorder.saved))
            return "长按停止 · " + time
        }
        if recorder.recording, let left = recorder.limit.remaining(at: recorder.elapsed) {
            return "剩余  \(RecordingDisplay.clock(left))"
        }
        if !recorder.recording && nextLimit != .manual {
            return (continuous ? "完整" : "人声") + " · " + nextLimit.label
        }
        if !recorder.recording && recorder.elapsed == 0 {
            return continuous ? "完整录音模式" : "人声检测模式"
        }
        return "已保存  \(RecordingDisplay.savedTime(recorder.saved))"
    }

    private var recordAction: String {
        if recorder.starting { return "取消准备" }
        if recorder.saving { return "正在保存" }
        return recorder.recording ? "停止录音" : "开始记录"
    }

    private func recordButton(size: CGFloat) -> some View {
        let side = size * (recorder.recording ? 0.41 : 0.80)
        return Button {
            if recorder.starting {
                recorder.stop()
            } else if recorder.recording {
                recorder.stop()
                WKInterfaceDevice.current().play(.stop)
            } else if !recorder.saving {
                confirm = true
            }
        } label: {
            ZStack {
                Circle().strokeBorder(.white.opacity(0.56), lineWidth: 2)
                if recorder.starting {
                    Image(systemName: "xmark")
                        .font(.system(size: size * 0.36, weight: .semibold))
                        .foregroundStyle(ice)
                } else if recorder.saving {
                    ProgressView().controlSize(.small).tint(ice)
                } else {
                    RoundedRectangle(cornerRadius: recorder.recording ? side * 0.19 : side / 2,
                                     style: .continuous)
                        .fill(red.gradient)
                        .frame(width: side, height: side)
                        .animation(animate ? .smooth(duration: 0.22) : nil, value: recorder.recording)
                }
            }
            .frame(width: size, height: size)
            .contentShape(Circle())
        }
        .buttonStyle(RecordPress(animated: animate))
        .disabled(recorder.saving)
        .accessibilityLabel(recordAction)
        .accessibilityHint(recorder.recording || busy ? "" : "确认许可后开始")
    }

    private func accessory(_ page: Panel, symbol: String, size: CGFloat) -> some View {
        let diameter = min(42, max(34, size * 0.66))
        let marking = page == .settings && recorder.recording
        return Button {
            if marking { recorder.mark() } else { panel = page }
        } label: {
            Image(systemName: symbol)
                .foregroundStyle(marking ? Color.orange : Color.white)
                .symbolEffect(.bounce, value: marking && animate ? recorder.markCount : 0)
                .font(.system(size: diameter * 0.43, weight: .medium))
                .frame(width: diameter, height: diameter)
                .background {
                    if #available(watchOS 26, *), !quiet, !reduceTransparency {
                        Circle().fill(.white.opacity(0.06))
                            .glassEffect(.regular.interactive(!reduceMotion), in: Circle())
                    } else {
                        Circle().fill(Color(white: 0.14))
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if page == .sync && recorder.needsReview {
                        Image(systemName: "exclamationmark.circle.fill")
                            .font(.system(size: 16, weight: .semibold))
                            .symbolRenderingMode(.palette).foregroundStyle(.black, .yellow)
                            .offset(x: 2, y: -2)
                            .accessibilityHidden(true)
                    } else if page == .sync && recorder.pending > 0 {
                        Text(recorder.pending > 99 ? "99+" : "\(recorder.pending)")
                            .font(.system(size: 10, weight: .bold).monospacedDigit())
                            .padding(.horizontal, 3).frame(minWidth: 16, minHeight: 16)
                            .background(Color(red: 0.06, green: 0.45, blue: 0.96), in: Capsule())
                            .offset(x: 3, y: -3)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(marking ? (recorder.keepsMarkedAudio ? "标记重点并保留原声" : "标记重点") : page.rawValue)
        .accessibilityValue(marking ? "\(recorder.markCount) 处重点" : page == .sync ? syncValue : continuous ? "完整录音" : "人声检测")
    }

    private var syncValue: String {
        if recorder.restoringOutbox { return "正在核对录音" }
        if recorder.directoryUnavailable { return "无法打开录音目录，点按重新检查" }
        var value = "\(recorder.pending) 段待确认"
        if recorder.pendingReports > 0 { value += "，\(recorder.pendingReports) 份耗电统计待传" }
        if recorder.unreadable > 0 { value += "，\(recorder.unreadable) 段无法读取" }
        return value
    }

    @ViewBuilder private var settings: some View {
        Section {
            Toggle("完整录音", isOn: $continuous)
        } footer: {
            Text(continuous ? "保留静音时段，适合课堂。" : "默认只保存人声片段。安静时麦克风仍在使用。")
            Text("下次沿用此模式，仍需手动开始录音。")
        }
        .disabled(recorder.recording || busy)
        .onChange(of: continuous) { _, _ in keepMarkedAudio = false }
        if !continuous {
            Section {
                Toggle("标记时保留原声", isOn: $keepMarkedAudio)
                    .accessibilityIdentifier("keepMarkedAudio")
            } footer: {
                Text("仅本次录音。未检测到人声时，书签也会保留前约 4 秒和后约 5 秒。转写和上传沿用手机设置。")
            }
            .disabled(recorder.recording || busy)
        }
        Section {
            Picker("本次时长", selection: $nextLimit) {
                ForEach(RecordingLimit.allCases, id: \.self) { limit in
                    Text(limit.label).tag(limit)
                }
            }.pickerStyle(.navigationLink)
        } footer: {
            Text("只用于下一次录音。安静时也计时，可随时提前停止。")
        }
        .disabled(recorder.recording || busy)
        Section {
            Toggle("长按停止", isOn: $holdToStop)
        } footer: {
            Text("按住红色方块 1 秒才停止，提前松手可取消。定时结束和低电量保护照常生效。")
        }
        .disabled(recorder.recording || busy)
        Section {
            Toggle("低电量保护", isOn: $batteryGuard)
        } footer: {
            Text("开启后，未充电且电量降至 15% 或以下时停止录音。")
            if recorder.recording || busy { Text("停止录音后可修改设置。") }
        }
        .disabled(recorder.recording || busy)
    }

    @ViewBuilder private var sync: some View {
        Section {
            LabeledContent("总时长", value: RecordingDisplay.clock(recorder.elapsed))
            LabeledContent("已保存", value: RecordingDisplay.savedTime(recorder.saved))
            if recorder.recording, let left = recorder.limit.remaining(at: recorder.elapsed) {
                LabeledContent("剩余", value: RecordingDisplay.clock(left))
            }
        } footer: {
            Text("总时长包含安静时间。已保存是保留的音频时长，同步进度见下方。")
        }
        .font(.caption.monospacedDigit())
        Section {
            if recorder.restoringOutbox {
                Label("正在核对录音", systemImage: "hourglass")
            } else {
                if recorder.needsReview {
                    Button("重新检查", systemImage: "doc.text.magnifyingglass") {
                        recorder.recheckUnreadable()
                        WKInterfaceDevice.current().play(.click)
                    }
                    Text(recorder.directoryUnavailable ? "暂时无法打开录音目录。" :
                            "\(recorder.unreadable) 段无法读取，原件已保留。").font(.footnote)
                }
                if recorder.pending > 0 || recorder.pendingReports > 0 || !recorder.needsReview {
                    Button {
                        recorder.retry()
                        WKInterfaceDevice.current().play(.click)
                    } label: {
                        Label(recorder.pending > 0 ? "重试同步 · \(recorder.pending) 段" :
                                (recorder.pendingReports > 0 ? "重试同步统计" : "暂无可传片段"),
                              systemImage: "arrow.triangle.2.circlepath")
                    }
                    .disabled(recorder.pending == 0 && recorder.pendingReports == 0)
                }
            }
            if recorder.pendingReports > 0 {
                Text("待传耗电统计 · \(recorder.pendingReports) 次").font(.footnote).foregroundStyle(.secondary)
            }
        } footer: {
            if recorder.connectionPending {
                Text("正在等待 iPhone 连接。录音会留在手表上。")
            } else if recorder.syncDelayed {
                Text("传输暂时中断，已保留待传内容。稍后会重试，也可以手动重试。")
            } else {
                Text("iPhone 确认收到后，手表才会删除对应片段。")
            }
        }
    }

    private func errorShown(in page: Panel?) -> Binding<Bool> {
        Binding(get: { panel == page && recorder.errorMessage != nil },
                set: { if !$0 && panel == page { recorder.errorMessage = nil } })
    }

}

private struct RecordPress: ButtonStyle {
    let animated: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && animated ? 0.92 : 1)
            .opacity(configuration.isPressed ? 0.76 : 1)
            .animation(animated ? .easeOut(duration: 0.12) : nil, value: configuration.isPressed)
    }
}

/// The idle silhouette is decorative. Once running, use the real input peaks, newest at center.
/// No display link or independent timer runs while the watch is asleep.
private struct LevelStrip: View {
    let active: Bool
    let level, elapsed: Double
    let live, glow: Bool
    @State private var peaks: [CGFloat] = []

    private let idle: [CGFloat] = [0.93, 0.45, 0.69, 0.28, 0.51, 0.75, 0.41, 0.22, 0.32,
                                   0.17, 0.48, 0.31, 0.18, 0.28, 0.15, 0.09, 0.15, 0.06]
    var body: some View {
        Canvas { context, size in
            let pitch = size.width / CGFloat(idle.count * 2 - 1)
            let thickness = max(1.5, pitch * 0.52)
            var bars = Path()
            for i in -(idle.count - 1)..<idle.count {
                let age = abs(i)
                let value = peaks.indices.contains(age) ? peaks[age] : 0
                let sample = active ? (live ? value : 0) : idle[age]
                let h = max(thickness, size.height * sample)
                let x = size.width / 2 + CGFloat(i) * pitch
                bars.addRoundedRect(in: CGRect(x: x - thickness / 2, y: (size.height - h) / 2,
                                               width: thickness, height: h),
                                    cornerSize: CGSize(width: thickness / 2, height: thickness / 2))
            }
            if glow { context.addFilter(.shadow(color: .cyan.opacity(0.35), radius: 3)) }
            let blue = Color(red: 0.06, green: 0.45, blue: 0.96)
            context.fill(bars, with: .linearGradient(
                Gradient(colors: [blue.opacity(0.42), blue, Color(red: 0.50, green: 0.93, blue: 1), blue, blue.opacity(0.42)]),
                startPoint: .zero, endPoint: CGPoint(x: size.width, y: 0)))
        }
        .onChange(of: active) { _, _ in peaks.removeAll() }
        .onChange(of: live) { _, _ in peaks.removeAll() }
        .onChange(of: elapsed) { _, _ in
            guard active, live else { return }
            peaks.insert(CGFloat(min(1, max(0, level))), at: 0)
            if peaks.count > idle.count { peaks.removeLast() }
        }
    }
}
