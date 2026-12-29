import SwiftUI

enum Palette {
    // Keep the system hue in both appearances, including small type on grouped surfaces.
    private static func legible(_ color: UIColor) -> Color {
        Color(uiColor: UIColor { traits in
            color.resolvedColor(with: traits.modifyingTraits { $0.accessibilityContrast = .high })
        })
    }
    static let ink = legible(.systemBlue)
    // White button titles need a deeper blue than text drawn on dark surfaces.
    static let fill = Color(uiColor: UIColor.systemBlue.resolvedColor(with:
        UITraitCollection(userInterfaceStyle: .light).modifyingTraits { $0.accessibilityContrast = .high }
    ))
    static let detail = legible(.secondaryLabel)
    static let paper = Color(uiColor: .systemGroupedBackground)
    static let surface = Color(uiColor: .secondarySystemGroupedBackground)
    static let title = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? .white : UIColor(red: 0.045, green: 0.13, blue: 0.25, alpha: 1)
    })
}

extension View {
    func primaryAction() -> some View {
        buttonStyle(.glassProminent).tint(Palette.fill)
    }

    func paperPanel(_ inset: CGFloat = 20) -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .padding(inset)
            .background(Palette.surface, in: .rect(cornerRadius: 26))
    }
}

struct DayHeading: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var verticalSize
    @EnvironmentObject var book: JournalStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var journal: Bool
    var shortScreen: Bool

    private var shortHeading: Bool { verticalSize == .compact || shortScreen }
    private var lowerInset: CGFloat {
        if shortHeading { return 48 }
        if typeSize.isAccessibilitySize { return 84 }
        return journal ? 91 : 111
    }
    private var today: Bool { Calendar.current.isDateInToday(book.day) }

    var body: some View {
        let timeline = book.timeline
        let rows = timeline.rows
        let recorded = rows.reduce(0) { $0 + $1.duration }
        let duration = max(0, Int(exactly: recorded.rounded()) ?? 0)
        let ready = rows.filter(\.ready).count
        let summaryCount = rows.filter(\.summaryReady).count
        let hasNotes = rows.contains { $0.origin == "手记" }
        VStack(alignment: .leading, spacing: 7) {
            if journal {
                if !shortHeading {
                    Label(Clock.format(book.day, "yyyy") + " 年", systemImage: "book.pages")
                        .font(.subheadline.weight(.medium))
                }
                let title = typeSize.isAccessibilitySize ? "当天日志" : "这一天的日志"
                Text(today ? "今天的日志" : title)
                    .font(.largeTitle.bold()).tracking(-0.5)
                let readyText = typeSize.isAccessibilitySize ? "可整理 \(summaryCount) 条" : "\(summaryCount) 条文字可整理"
                Text(book.entry.map { "根据 \($0.ids.count) 条记录整理" } ??
                     (rows.isEmpty ? "还没有记录" : readyText))
                    .font(.subheadline)
            } else if let last = rows.last, rows.allSatisfy({ $0.origin == "手记" }) {
                Label(today ? "今日手记" : "这一天的手记", systemImage: "pencil.line")
                    .font(.subheadline.weight(.semibold))
                Text("\(rows.count) \(Text("篇").font(.title2))")
                    .font(.system(size: 66, weight: .medium, design: .rounded))
                    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                    .contentTransition(.numericText(value: Double(rows.count))).padding(.vertical, -5)
                Text("最近一篇  \(Clock.time(last.start))").font(.subheadline).monospacedDigit()
            } else {
                let waiting = today && rows.isEmpty && book.watchReport.map {
                    Calendar.current.isDateInToday($0.date) && ($0.active || $0.pending > 0)
                } == true
                Label(waiting ? "今日手机已收到" : (today ? "今日录音" : "录音时长"), systemImage: "waveform")
                    .font(.subheadline.weight(.semibold))
                    .symbolEffect(.bounce, options: .nonRepeating, value: reduceMotion ? "" : book.key)
                Text(recorded > 0 && recorded < 1 ? "<1 秒"
                    : duration >= 3600 ? String(format: "%d:%02d:%02d", duration/3600, duration/60%60, duration%60)
                    : String(format: "%02d:%02d", duration/60, duration%60))
                    .font(.system(size: duration >= 3600 ? 54 : 66, weight: .medium, design: .rounded))
                    .monospacedDigit().tracking(-2.5).lineLimit(1).minimumScaleFactor(0.6)
                    .contentTransition(.numericText(value: Double(duration)))
                    .animation(reduceMotion ? nil : .snappy, value: duration)
                    .accessibilityLabel(Clock.duration(recorded))
                    .padding(.vertical, -5)
                if rows.isEmpty {
                    Label(book.watch, systemImage: "applewatch")
                        .font(.subheadline.weight(.medium))
                } else {
                    let grouped = timeline.cardCount != rows.count
                    let count = "\(timeline.cardCount)" + (grouped && !hasNotes ? " 条录音" : " 条记录")
                    let progress = grouped
                        ? "\(ready)/\(rows.count)" + (hasNotes ? " 条有文字" : " 段已转写")
                        : "\(ready) 条" + (hasNotes ? "有文字" : "已转写")
                    ViewThatFits(in: .horizontal) {
                        Text(count + "  ·  " + progress).fixedSize()
                        Text(count + "\n" + progress)
                    }
                    .font(.subheadline.weight(.medium)).monospacedDigit()
                }
            }
        }
        .foregroundStyle(Palette.title)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 25).padding(.top, shortHeading ? 8 : 21)
        .padding(.bottom, lowerInset)
        .background {
            DayScape(evening: journal, largeText: typeSize.isAccessibilitySize, shortHeading: shortHeading)
                .padding(.top, -146)
        }
    }
}

// Decorative contours, independent of playback amplitudes. The sky continues behind the toolbar.
private struct DayScape: View {
    let evening: Bool
    let largeText: Bool
    let shortHeading: Bool

    private var compact: Bool { shortHeading || largeText }
    private var discHeight: CGFloat {
        if shortHeading { return 46 }
        if largeText { return 56 }
        return evening ? 113 : 141
    }

    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let dark = scheme == .dark
        let upper = dark ? Color(red: 0.03, green: 0.055, blue: 0.15)
            : evening ? Color(red: 0.72, green: 0.78, blue: 0.98) : Color(red: 0.58, green: 0.81, blue: 1)
        let lower = dark ? Color(red: 0.095, green: 0.18, blue: 0.36)
            : Color(red: 0.92, green: 0.965, blue: 1)
        let light = dark ? Color(red: 0.49, green: 0.66, blue: 1)
            : evening ? Color(red: 1, green: 0.68, blue: 0.47) : Color(red: 1, green: 0.91, blue: 0.72)
        ZStack {
            LinearGradient(colors: [upper, lower, lower], startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [light.opacity(dark ? 0.55 : 0.94), light.opacity(0)],
                           center: .init(x: 0.82, y: 0.68), startRadius: 10, endRadius: 198)
            Canvas { context, size in
                let w = size.width, h = size.height
                guard w > 0, h > 0 else { return }
                let center = CGPoint(x: w * 0.788, y: h - discHeight)
                let r = min(w * (evening ? 0.082 : 0.079), compact ? 22 : 42)
                let disc = Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: 2*r, height: 2*r))
                context.fill(disc, with: .linearGradient(Gradient(colors: [.white, .white.opacity(0.53)]),
                      startPoint: CGPoint(x:center.x,y:center.y-r), endPoint: CGPoint(x:center.x,y:center.y+r)))
                if dark {
                    for i in 1...25 {
                        let point = CGRect(x: (CGFloat(i) * 36.32).truncatingRemainder(dividingBy: w),
                                           y: (CGFloat(i*i) * 13.86).truncatingRemainder(dividingBy: max(1, h - 130)),
                                           width: i%3 == 0 ? 2 : 1, height: i%3 == 0 ? 2 : 1)
                        context.fill(Path(ellipseIn: point), with: .color(.white.opacity(0.43)))
                    }
                }
                let colors: [Color] = evening
                    ? [Color(red:0.67,green:0.47,blue:0.85),Color(red:0.4,green:0.4,blue:0.9),Color(red:0.16,green:0.25,blue:0.73)]
                    : [Color(red:0.17,green:0.61,blue:0.98),Color(red:0.035,green:0.37,blue:0.96),Color(red:0.00,green:0.57,blue:0.94)]
                let height: CGFloat = compact ? 0.4 : (evening ? 0.8 : 1)
                func path(_ i: Int, _ t: CGFloat) -> Path {
                    func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: w*x, y: h - y*height) }
                    var p = Path()
                    switch i {
                    case 0:
                        p.move(to: pt(-0.03,74-75*t))
                        p.addCurve(to: pt(0.51,97-72*t), control1: pt(0.21,31-47*t), control2: pt(0.31,69-73*t))
                        p.addCurve(to: pt(1.03,142-130*t), control1: pt(0.76,136-57*t),control2:pt(0.88,84-6*t))
                    case 1:
                        p.move(to: pt(-0.02,46-61*t))
                        p.addCurve(to: pt(0.50,74-49*t),control1:pt(0.14,103-97*t), control2:pt(0.29,74-96*t))
                        p.addCurve(to: pt(1.04,168-154*t), control1:pt(0.74,75+28*t),control2:pt(0.88,176-166*t))
                    default:
                        p.move(to: pt(-0.03,106-127*t))
                        p.addCurve(to: pt(0.62,48-13*t),control1:pt(0.17,104-74*t),control2:pt(0.38,24+101*t))
                        p.addCurve(to: pt(1.04,80-77*t), control1:pt(0.81,68-74*t),control2:pt(0.92,71-124*t))
                    }
                    return p
                }
                for i in 0...2 {
                    var fill = path(i,0)
                    fill.addLine(to: CGPoint(x:w+20,y:h+1))
                    fill.addLine(to: CGPoint(x:-20,y:h+1))
                    fill.closeSubpath()
                    context.fill(fill, with: .linearGradient(Gradient(colors: [
                        colors[i].opacity(dark ? 0.78 : 0.72), colors[i].opacity(0.13)]),
                        startPoint: .init(x:w*0.5,y:h-138*height),endPoint:.init(x:w*0.5,y:h-7)))
                    for j in 0...22 {
                        let t = CGFloat(j)/22
                        context.stroke(path(i,t),with:.color(.white.opacity((j == 0 ? 0.85 : 0.38)*(1-t))),
                                       lineWidth: j == 0 ? 0.9 : 0.48)
                    }
                }
            }
            LinearGradient(stops: [.init(color: Palette.paper.opacity(0), location: 0.76),
                                   .init(color: Palette.paper.opacity(0.34), location: 0.865),
                                   .init(color: Palette.paper, location: 1)],
                           startPoint: .top, endPoint: .bottom)
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}
