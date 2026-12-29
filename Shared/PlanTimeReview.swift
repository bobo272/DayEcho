#if !os(watchOS)
import Foundation

/// A second check on the quoted start, never a new event or an automatic correction.
enum PlanTimeReview {
    private static let day = #"(今天|明天|后天|(?:本|这|下)?(?:周|星期)[一二三四五六日天])"#
    private static let time = #"(?:([0-9]{1,2}):([0-9]{2})|(早上|上午|下午|晚上)([0-9]{1,2}|十一|十二|[一二两三四五六七八九十])(?:点(半|一刻|三刻|整)?|:([0-9]{2})))"#
    private static let dates = try? NSRegularExpression(pattern: day)
    private static let stamp = try? NSRegularExpression(pattern: day + time)
    private static let clocks = try? NSRegularExpression(pattern: #"[0-9一二两三四五六七八九十]点|[0-9]:[0-9]"#)
    private static let ambiguous = ["大后天", "下下", "下个", "每周", "每星期", "上周", "上星期", "或", "改", "取消",
                                    "推迟", "提前", "不是", "不在", "大概", "左右", "可能", "最迟", "最早", "大约",
                                    "之前", "以后", "以前", "之后", "截至", "截止", "不要", "不用", "作废", "不再"]
    private static let weekdays = Array("一二三四五六日")
    private static let hours = ["一", "二", "三", "四", "五", "六", "七", "八", "九", "十", "十一", "十二"]

    /// Limit this rule to one adjacent date and clock time. An unqualified
    /// weekday can contradict a weekday, but cannot specify a particular week.
    static func warning(for plan: Digest.Plan, recordedOn day: String) -> String? {
        guard let quote = plan.evidence?.quote, (4...160).contains(quote.unicodeScalars.count),
              let origin = Clock.parse(day + " 12:00"), let proposed = Clock.parse(plan.start) else { return nil }
        var text = (quote.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? quote)
            .filter { !$0.isWhitespace }.replacingOccurrences(of: "週", with: "周")
        for (spoken, full) in [("明早", "明天早上"), ("明晚", "明天晚上"), ("今早", "今天早上"), ("今晚", "今天晚上")] {
            text = text.replacingOccurrences(of: spoken, with: full)
        }
        let all = NSRange(text.startIndex..., in: text)
        guard !ambiguous.contains(where: text.contains),
              clocks?.numberOfMatches(in: text, range: all) == 1,
              dates?.numberOfMatches(in: text, range: all) == 1,
              let match = stamp?.firstMatch(in: text, range: all),
              let span = Range(match.range, in: text) else { return nil }
        func part(_ index: Int) -> String {
            Range(match.range(at: index), in: text).map { String(text[$0]) } ?? ""
        }
        // Don't interpret the first part of a range, deadline, offset or longer clock.
        let suffix = text[span.upperBound...]
        if let next = suffix.first {
            let numbers = "0123456789零一二两三四五六七八九十"
            if (numbers + "分秒刻前后多至或半:-—~").contains(next) { return nil }
            if next == "到", let end = suffix.dropFirst().first, numbers.contains(end) { return nil }
            if ["到早上", "到上午", "到下午", "到晚上"].contains(where: suffix.hasPrefix) { return nil }
        }
        let hour: Int, minute: Int
        if let h = Int(part(2)), let m = Int(part(3)), (0...23).contains(h), (0...59).contains(m) {
            hour = h
            minute = m
        } else {
            let word = part(5) == "两" ? "二" : part(5)
            guard let h = Int(word) ?? hours.firstIndex(of: word).map({ $0 + 1 }), (1...11).contains(h) else { return nil }
            switch part(4) {
            case "早上", "上午": hour = h
            case "下午" where h <= 6, "晚上" where h >= 5: hour = h + 12
            default: return nil
            }
            minute = Int(part(7)) ?? ["一刻": 15, "半": 30, "三刻": 45][part(6)] ?? 0
            guard minute < 60 else { return nil }
        }
        let clock = String(format: "%02d:%02d", hour, minute)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        func weekday(_ date: Date) -> Int { (calendar.component(.weekday, from: date) + 5) % 7 }
        let token = part(1)
        var delta = ["今天": 0, "明天": 1, "后天": 2][token]
        if delta == nil {
            guard let last = token.last, let index = weekdays.firstIndex(of: last == "天" ? "日" : last) else { return nil }
            if token.hasPrefix("周") || token.hasPrefix("星期") {
                guard index != weekday(proposed) || Clock.time(proposed) != clock else { return nil }
                return "原话提到周\(weekdays[index]) \(clock)，草案是周\(weekdays[weekday(proposed)]) \(Clock.time(proposed))。"
            }
            delta = index - weekday(origin) + (token.hasPrefix("下") ? 7 : 0)
        }
        guard let delta, let expected = calendar.date(byAdding: .day, value: delta, to: origin) else { return nil }
        let inferred = Clock.day(expected) + " " + clock
        guard inferred != plan.start, Clock.parse(inferred) != nil else { return nil }
        return "按 \(day) 的原话推算为 \(inferred)，草案是 \(plan.start)。"
    }
}
#endif
