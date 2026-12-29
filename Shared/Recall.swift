#if !os(watchOS)
import Foundation
import NaturalLanguage

/// Restrict both local search and any later excerpt selection to one reviewed chain.
struct RecordingSearch: Sendable {
    let start: Date
    let clips: [Clip]
    let missing: Int
    let excluded: Int

    init?(ids: [String], in archive: [Clip]) {
        guard ids.count > 1, let first = ids.first,
              let series = PlaybackSeries(around: first, in: archive),
              let rows = series.originalRows(ids), let date = rows.first?.start else { return nil }
        start = date
        clips = rows.filter(\.summaryReady)
        excluded = rows.filter { !$0.participates }.count
        missing = rows.count - clips.count - excluded
    }
}

/// Search the local, participating originals. Only short verbatim windows are
/// returned, with an anchor in the original UTF-8 buffer for optional playback.
struct Recall {
    enum Scope: String, CaseIterable {
        case all = "全部日期", selected = "时间线所选日", today = "今天", yesterday = "昨天",
             twoDaysAgo = "前天", recent = "近 7 天", thisWeek = "本周", lastWeek = "上周"

        /// Only infer a recording date for explicitly retrospective questions.
        /// An event tomorrow could have been mentioned on any day.
        static func suggested(for question: String) -> Self {
            let text = question.trimmingCharacters(in: .whitespacesAndNewlines)
            guard ["说", "聊", "提到", "记下", "录到", "讨论", "讲", "答应", "布置", "确认"]
                .contains(where: text.contains) else { return .all }
            if text.hasPrefix("这周") { return .thisWeek }
            if text.hasPrefix("上星期") { return .lastWeek }
            return [Self.today, .yesterday, .twoDaysAgo, .thisWeek, .lastWeek]
                .first(where: { text.hasPrefix($0.rawValue) }) ?? .all
        }

        func interval(selected: Date, now: Date = .now, calendar: Calendar = .current) -> DateInterval? {
            var cal = calendar
            cal.firstWeekday = 2
            switch self {
            case .all: return nil
            case .selected: return cal.dateInterval(of: .day, for: selected)
            case .today: return cal.dateInterval(of: .day, for: now)
            case .yesterday, .twoDaysAgo, .recent:
                let days = self == .recent ? 6 : (self == .yesterday ? 1 : 2)
                guard let start = cal.date(byAdding: .day, value: -days, to: cal.startOfDay(for: now)),
                      let end = cal.dateInterval(of: .day, for: self == .recent ? now : start)?.end else { return nil }
                return DateInterval(start: start, end: end)
            case .thisWeek, .lastWeek:
                guard let day = cal.date(byAdding: .day, value: self == .lastWeek ? -7 : 0, to: now) else { return nil }
                return cal.dateInterval(of: .weekOfYear, for: day)
            }
        }
    }

    struct Hit: Identifiable, Sendable {
        let clip: Clip
        let excerpt: String
        let offset: TimeInterval?
        let missingWords: [String]
        var partial: Bool { !missingWords.isEmpty }
        var id: String { clip.id }
        var date: Date { clip.start.addingTimeInterval(offset ?? 0) }

        /// Prefer a single phrase over highlighting an unrelated earlier occurrence of a word.
        func highlights(_ words: [String]) -> [String] {
            var result = [String]()
            for word in words where !missingWords.contains(word) {
                if let last = result.last, excerpt.localizedStandardContains(last + word) {
                    result[result.count - 1] = last + word
                } else if !excerpt.localizedStandardContains(word), let alias = Recall.alternatives[word] {
                    result.append(alias)
                } else {
                    result.append(word)
                }
            }
            return result
        }
    }

    let words: [String]
    private let topics: Set<String>
    private let wantsTime: Bool
    private let wantsPlace: Bool
    private let latest: Bool
    private let earliest: Bool
    private static let alternatives = ["高数": "高等数学", "线代": "线性代数", "计组": "计算机组成原理",
                                       "计网": "计算机网络", "见面": "碰头", "周会": "例会"]

    init(_ question: String) {
        let text = String(question.prefix(256)).folding(options: [.widthInsensitive, .caseInsensitive], locale: .current)
        wantsTime = ["什么时候", "时间", "几点", "日期", "何时", "哪天", "几号", "周几", "截止", "多久"]
            .contains(where: text.contains)
        wantsPlace = ["地点", "哪里", "哪儿", "在哪", "哪间", "几楼"].contains(where: text.contains)
        latest = ["上次", "最近", "最新", "最后", "后来"].contains(where: text.contains)
        earliest = text.contains("最早") || text.contains("最初")
        words = Self.terms(text)
        let generic: Set<String> = ["作业", "考试", "期末", "任务", "课程", "作业题", "作业本", "开会", "会议",
                                    "负责", "预算", "价格", "提交", "报告", "通知", "地点", "资料", "事情", "要求"]
        let identifiers = words.filter { $0.first?.isASCII == true && $0.contains { $0.isNumber || "_+#".contains($0) } }
        let subjects = Set(words).subtracting(generic)
        if !identifiers.isEmpty { topics = Set(identifiers) }
        else { topics = subjects.isEmpty ? Set(words) : subjects }
    }

    // Tokenize just the question, never the entire archive. Preserve identifiers
    // like M42, C++ and snake_case that ordinary word tokenizers split apart.
    private static func terms(_ text: String) -> [String] {
        let skip: Set<String> = [
            "请问", "帮我", "找找", "我们", "他们", "你们", "什么", "时候", "哪里", "哪儿", "哪些",
            "哪个", "怎么", "如何", "为什么", "有没有", "是不是", "多少", "几点", "何时", "几号",
            "时间", "地点", "日期", "之前", "上次", "最新", "最近", "最后", "后来", "最早", "最初", "来着", "关于",
            "老师", "教授", "同学", "提到", "说过", "告诉", "记得", "需要", "可以", "开始", "结束", "布置", "安排",
            "今天", "昨天", "前天", "上周", "本周", "明天", "后天", "记录", "问题", "内容",
            "这次", "大家", "应该", "是否", "要不要", "能不能", "请帮", "刚才", "哪次",
            "the", "is", "are", "we", "us", "do", "did", "my", "and", "what", "when", "where", "how", "for"
        ]
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.setLanguage(.simplifiedChinese)
        var words = [String]()
        func add(_ word: String) {
            guard word.count >= 2, word.count <= 64, !skip.contains(word), !words.contains(word) else { return }
            words.append(word)
        }
        var run = ""
        func flush() {
            guard let first = run.first else { return }
            if first.isASCII {
                if run.contains(where: { $0.isLetter || $0.isNumber }) { add(run) }
            } else {
                tokenizer.string = run
                let tokens = tokenizer.tokens(for: run.startIndex..<run.endIndex)
                var previous = ""
                for token in tokens {
                    let part = String(run[token])
                    if previous.count == 1, !"我你他她在给和说哪的了是要让去这那当吗几有个不都".contains(previous),
                       (["老师", "教授", "同学"].contains(part) || alternatives[previous + part] != nil) {
                        add(previous + part)
                    }
                    add(part)
                    previous = part
                }
            }
            run = ""
        }
        for c in text.prefix(256) {
            if !c.isLetter && !c.isNumber && !"_+#".contains(c) { flush(); continue }
            if let prior = run.last, prior.isASCII != c.isASCII { flush() }
            run.append(c)
        }
        flush()
        return Array(words.prefix(12))
    }

    private struct Match {
        let clip: Clip
        let score: Int
        let range: Range<String.Index>
        let anchor: String.Index
        let missingWords: [String]
        let hasClue: Bool
    }

    func find(in clips: [Clip], during period: DateInterval? = nil) -> [Hit] {
        guard !words.isEmpty else { return [] }
        var best = [Match]()
        for clip in clips {
            if Task.isCancelled { return [] }
            if let period, clip.start < period.start || clip.start >= period.end { continue }
            guard clip.start.timeIntervalSince1970.isFinite, clip.summaryReady,
                  let match = strongest(in: clip) else { continue }
            best.append(match)
        }
        best.sort {
            if latest || earliest {
                if $0.missingWords.count != $1.missingWords.count {
                    return $0.missingWords.count < $1.missingWords.count
                }
                if $0.hasClue != $1.hasClue { return $0.hasClue }
                if $0.clip.start != $1.clip.start {
                    return earliest ? $0.clip.start < $1.clip.start : $0.clip.start > $1.clip.start
                }
            }
            if $0.score != $1.score { return $0.score > $1.score }
            if $0.clip.start != $1.clip.start { return $0.clip.start > $1.clip.start }
            return $0.clip.id < $1.clip.id
        }
        return best.prefix(8).map { match in
            let row = match.clip
            let byte = row.text.utf8.distance(from: row.text.startIndex, to: match.anchor)
            let offset = row.passages().isEmpty ? nil : row.cues?.last(where: { $0.utf8Offset <= byte })?.start
            let excerpt = row.text[match.range].trimmingCharacters(in: .whitespacesAndNewlines)
            return Hit(clip: row, excerpt: excerpt, offset: offset, missingWords: match.missingWords)
        }
    }

    private func strongest(in clip: Clip) -> Match? {
        let text = clip.text
        guard topics.contains(where: { Self.match($0, in: text, range: text.startIndex..<text.endIndex) != nil }) else {
            return nil
        }
        var first = text.startIndex, best: Match?
        while first < text.endIndex {
            if Task.isCancelled { return nil }
            let end = text.index(first, offsetBy: 180, limitedBy: text.endIndex) ?? text.endIndex
            let window = text[first..<end]
            let positions = words.compactMap { word in
                Self.match(word, in: text, range: first..<end).map { (word, $0) }
            }
            if let topic = positions.first(where: { topics.contains($0.0) }) {
                // Repeated words do not raise the score. Favor neighboring terms
                // and concrete time/place clues, without inferring an answer.
                var score = positions.count * 10
                var phrase: String.Index?
                for (left, right) in zip(positions, positions.dropFirst()) {
                    guard topics.contains(left.0) || topics.contains(right.0),
                          let pair = window.range(of: left.0 + right.0, options: .literal) else { continue }
                    // An earlier "数学" in "组合数学" must not steal playback
                    // from a later, complete "离散数学" in the same window.
                    if phrase == nil { phrase = pair.lowerBound }
                    score += 3
                }
                let time = wantsTime && window.range(
                    of: "(周|星期|礼拜)[一二三四五六日天末]|[0-9零一二三四五六七八九十]+[点时日月号]|[0-9]:[0-9]|上午|下午|明天|后天|今晚",
                    options: .regularExpression) != nil
                let place = wantsPlace && ["楼", "室", "路", "馆", "校区", "大厅", "线上"].contains(where: window.contains)
                if time { score += 12 }
                if place {
                    score += 3
                    if ["地点", "约在", "放在", "改到", "设在"].contains(where: window.contains) { score += 3 }
                }
                if score > (best?.score ?? 0) || (latest && score == best?.score) {
                    // Preserve some lead-in, but leave room for the answer after the topic.
                    let begin = positions.map(\.1).min() ?? topic.1
                    let lower = end == text.endIndex ? first :
                        (text.index(begin, offsetBy: -40, limitedBy: first) ?? first)
                    let upper = text.index(lower, offsetBy: 180, limitedBy: text.endIndex) ?? text.endIndex
                    let found = Set(positions.map(\.0))
                    let missing = words.filter {
                        !found.contains($0) && Self.match($0, in: text, range: lower..<upper) == nil
                    }
                    best = Match(clip: clip, score: score, range: lower..<upper, anchor: phrase ?? topic.1,
                                 missingWords: missing, hasClue: time || place)
                }
            }
            guard end < text.endIndex else { break }
            first = text.index(end, offsetBy: -64)
        }
        return best
    }

    private static func match(_ word: String, in text: String, range: Range<String.Index>) -> String.Index? {
        if word.first?.isASCII != true {
            if let exact = text.range(of: word, options: .literal, range: range) { return exact.lowerBound }
            return alternatives[word].flatMap { text.range(of: $0, options: .literal, range: range)?.lowerBound }
        }
        func identifier(_ c: Character) -> Bool {
            let narrow = c.isASCII ? c : (String(c).folding(options: .widthInsensitive, locale: .current).first ?? c)
            return narrow.isASCII && (narrow.isNumber || narrow.isLetter || "_+#".contains(narrow))
        }
        var cursor = range.lowerBound
        while cursor < range.upperBound, let found = text.range(of: word, options: [.caseInsensitive, .widthInsensitive],
                                                               range: cursor..<range.upperBound) {
            if (found.lowerBound == text.startIndex || !identifier(text[text.index(before: found.lowerBound)])) &&
                (found.upperBound == text.endIndex || !identifier(text[found.upperBound])) {
                return found.lowerBound
            }
            cursor = found.upperBound
        }
        return nil
    }
}
#endif
