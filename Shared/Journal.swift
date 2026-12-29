import Foundation

enum Clock {
    static func format(_ date: Date, _ format: String) -> String {
        formatter(format).string(from: date)
    }
    static func day(_ date: Date) -> String { format(date, "yyyy-MM-dd") }
    static func time(_ date: Date) -> String { format(date, "HH:mm") }
    static func parse(_ string: String) -> Date? {
        let parser = formatter("yyyy-MM-dd HH:mm")
        guard let date = parser.date(from: string), parser.string(from: date) == string else { return nil }
        return date
    }
    static func interval(_ day: String) -> DateInterval? {
        guard let noon = parse(day + " 12:00") else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar.dateInterval(of: .day, for: noon)
    }

    private static func formatter(_ style: String) -> DateFormatter {
        // A day can contain hundreds of clips. Never share a mutable formatter between threads.
        let zone = TimeZone.current
        let key = "DayEcho.format." + style
        let cache = Thread.current.threadDictionary
        if let f = cache[key] as? DateFormatter, f.timeZone == zone { return f }
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = zone
        f.dateFormat = style
        cache[key] = f
        return f
    }
    static func duration(_ n: TimeInterval) -> String {
        if n > 0 && n < 1 { return "不足 1 秒" }
        let seconds = max(0, Int(exactly: n.rounded()) ?? 0)
        if seconds < 60 { return "\(seconds) 秒" }
        if seconds < 3600 && seconds % 60 == 0 { return "\(seconds / 60) 分钟" }
        if seconds < 3600 { return "\(seconds / 60) 分 \(seconds % 60) 秒" }
        if seconds / 60 % 60 == 0 { return "\(seconds / 3600) 小时" }
        return "\(seconds / 3600) 小时 \(seconds % 3600 / 60) 分"
    }
}

struct Clip: Codable, Identifiable, Equatable {
    var id: String
    var start: Date
    var duration: Double
    var origin: String
    var hasAudio = true
    var text = ""
    var problem: String?
    // Opt-in is captured as the clip arrives. Later enabling uploads must not expose earlier queued files.
    var cloudAllowed: Bool?
    var pendingNetwork: Bool?
    var favorite: Bool?
    // A manual import marked on-device stays local even on a later bulk retry.
    var localOnly: Bool?
    var resumeSeconds: Int?
    var cues: [TranscriptCue]?
    var marks: [Int]?
    var previousClipID: UUID?
    var markedSeconds: [Int] { hasAudio ? AudioMarks.valid(marks, duration: duration) : [] }
    // Text backups never grant permission to send text or audio.
    enum Restored: String, Codable { case text, awaitingWatchAudio }
    var restored: Restored?
    // Audio transcription has a separate policy. Older clips retain their existing behavior.
    var excludedFromSummary: Bool?
    var participates: Bool { excludedFromSummary != true }
    var summaryReady: Bool { participates && ready }
    var refusesAudioCopy: Bool { !hasAudio && restored != .awaitingWatchAudio }
    func checkpoint(_ position: Double) -> Int? {
        guard hasAudio, duration.isFinite, duration >= 60, position.isFinite,
              position >= 5, position < duration - 5 else { return nil }
        return Int(exactly: position.rounded(.down))
    }
    var resumeAt: Int? { resumeSeconds.flatMap { checkpoint(Double($0)) } }

    static func fitsUpload(duration: Double, bytes: Int) -> Bool {
        duration.isFinite && duration > 0 && duration <= 900 && (1...24_000_000).contains(bytes)
    }
    var canRetryOnline: Bool { hasAudio && !ready && localOnly != true && duration > 0 && duration <= 900 }
    func canUpload(enabled: Bool) -> Bool { enabled && cloudAllowed == true && canRetryOnline }
    var day: String { Clock.day(start) }
    var ready: Bool {
        text.unicodeScalars.contains { !CharacterSet.whitespacesAndNewlines.contains($0) }
    }
    func preview(matching query: String = "") -> String {
        JournalSearch.excerpt(text, words: query.split(whereSeparator: { $0.isWhitespace }).map(String.init))
    }
    var input: DigestRequest.Line { .init(id: id, time: Clock.time(start), text: text) }
}

struct DigestRequest: Codable, Equatable, Sendable {
    struct Line: Codable, Equatable, Sendable {
        let id, time, text: String
        // A reviewed request and the queued fingerprint must agree even when
        // two visually identical spellings use different Unicode scalars.
        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.id == rhs.id && lhs.time == rhs.time && lhs.text.utf8.elementsEqual(rhs.text.utf8)
        }
    }
    let date: String
    let clips: [Line]
    init(day: String, clips: [Clip]) {
        date = day
        self.clips = clips.forDay(day).filter(\.summaryReady).map(\.input)
    }
    var plainText: String {
        "# \(date) · 拾声原文\n\n" + clips.map { "\($0.time)  \($0.text)" }.joined(separator: "\n\n")
    }
    func matches(_ current: [Clip]) -> Bool {
        clips == DigestRequest(day: date, clips: current).clips
    }
}
struct Digest: Codable, Equatable {
    struct Note: Codable, Equatable { var title, body: String; var sourceIDs: [String] }
    struct Todo: Codable, Equatable { var title: String; var due: String?; var sourceIDs: [String] }
    struct Plan: Codable, Equatable {
        struct Evidence: Codable, Equatable {
            var sourceID, quote: String
            var location: String? = nil

            /// A proposed venue must be a short, literal part of this particular quote.
            var quotedLocation: String? {
                guard let location, (2...60).contains(location.unicodeScalars.count),
                      location == location.trimmingCharacters(in: .whitespacesAndNewlines),
                      location.range(of: #"[\p{L}\p{Nd}]"#, options: .regularExpression) != nil,
                      location.range(of: #"[^\p{L}\p{Nd} ·（）()-]"#, options: .regularExpression) == nil,
                      let range = quote.range(of: location, options: .literal),
                      String.Index(range.lowerBound, within: quote) != nil,
                      String.Index(range.upperBound, within: quote) != nil else { return nil }
                return location
            }

            func matches(_ text: String) -> Bool {
                (4...160).contains(quote.unicodeScalars.count) &&
                    quote == quote.trimmingCharacters(in: .whitespacesAndNewlines) &&
                    (location == nil || quotedLocation != nil) &&
                    text.utf8.firstRange(of: quote.utf8) != nil
            }
        }

        var title, start: String
        var minutes: Int
        var evidence: Evidence? = nil

        // Calendar progress belongs to the event even if a new digest cites a different passage.
        func sameEvent(as other: Self) -> Bool {
            title == other.title && start == other.start && minutes == other.minutes
        }

        func timeRange(from day: DateInterval, outdated: Bool = false) -> DateInterval? {
            guard (1...480).contains(minutes), !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  let begin = Clock.parse(start), begin >= day.start,
                  let target = Clock.interval(Clock.day(begin)),
                  evidence != nil || target.start == day.end || outdated else { return nil }
            let end = begin.addingTimeInterval(Double(minutes) * 60)
            return end <= target.end ? DateInterval(start: begin, end: end) : nil
        }
    }
    var journal: String
    var notes: [Note]
    var tasks: [Todo]
    var plan: [Plan]

    /// Direct responses and recovered results must pass the same checks before replacing a journal.
    func validated(against input: DigestRequest) -> Digest? {
        guard !input.clips.isEmpty, !journal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return vetted(against: input)
    }

    func vetted(against input: DigestRequest) -> Digest {
        let texts = Dictionary(input.clips.map { ($0.id, $0.text) }, uniquingKeysWith: { _, _ in "" })
        func sources(_ references: [String]) -> [String] {
            var seen = Set<String>()
            return references.filter { texts[$0] != nil && seen.insert($0).inserted }
        }
        var result = self
        result.notes = notes.compactMap {
            guard !$0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !$0.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            let valid = sources($0.sourceIDs)
            return valid.isEmpty ? nil : Note(title: $0.title, body: $0.body, sourceIDs: valid)
        }
        result.tasks = tasks.compactMap {
            guard !$0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            let valid = sources($0.sourceIDs)
            let due = $0.due.flatMap { Clock.parse($0) == nil ? nil : $0 }
            return valid.isEmpty ? nil : Todo(title: $0.title, due: due, sourceIDs: valid)
        }
        result.plan = []
        guard let today = Clock.interval(input.date) else { return result }
        let ordered = plan.sorted { $0.start < $1.start }
        // Keep cited events first. Fill only the remaining gaps with tomorrow's suggestions.
        var occupied = [DateInterval]()
        for var item in ordered {
            let location = item.evidence?.quotedLocation
            item.evidence?.location = location
            guard let evidence = item.evidence, let text = texts[evidence.sourceID],
                  let range = item.timeRange(from: today), range.start >= (occupied.last?.end ?? today.start),
                  evidence.matches(text) else { continue }
            result.plan.append(item)
            occupied.append(range)
        }
        var upcoming = occupied[...]
        var available = today.end
        for item in ordered where item.evidence == nil {
            guard let range = item.timeRange(from: today), range.start >= available else { continue }
            while let next = upcoming.first, next.end <= range.start { upcoming.removeFirst() }
            if let next = upcoming.first, next.start < range.end { continue }
            result.plan.append(item)
            available = range.end
        }
        result.plan.sort { $0.start < $1.start }
        return result
    }

    func markdown(completed: Set<Int>, scheduled: Set<Int>) -> String {
        var lines = [journal]
        if !notes.isEmpty { lines += ["## 纪要"] + notes.map { "### \($0.title)\n\($0.body)" } }
        if !tasks.isEmpty {
            lines += ["## 待办"] + tasks.enumerated().map { i, task in
                "- [\(completed.contains(i) ? "x" : " ")] \(task.title)  \(task.due ?? "时间待确认")"
            }
        }
        if !plan.isEmpty {
            lines += ["## 计划草案"] + plan.enumerated().map { i, event in
                "- \(event.start) · \(event.minutes) 分钟  \(event.title)" + (scheduled.contains(i) ? "（已加入日历）" : "")
            }
        }
        return lines.joined(separator: "\n\n")
    }
}

struct JournalEntry: Codable, Equatable {
    var digest: Digest
    var ids: [String]
    var completed = Set<Int>()
    var scheduled = Set<Int>()
    var generated: Date = .now
    var outdated: Bool?
    var markdown: String { digest.markdown(completed: completed, scheduled: scheduled) }

    // A replacement digest may arrive while the system calendar sheet is open.
    mutating func markScheduled(_ item: Digest.Plan) -> Bool {
        guard let index = digest.plan.firstIndex(where: { $0.sameEvent(as: item) }) else { return false }
        scheduled.insert(index)
        return true
    }

    mutating func restoreProgress(from old: JournalEntry) {
        // Source order can change after summarization. Match each occurrence at most once.
        struct Key: Hashable {
            let title: String
            let due: String?
            let sources: Set<String>
            init(_ task: Digest.Todo) {
                title = task.title
                due = task.due
                sources = Set(task.sourceIDs)
            }
        }
        var prior = [Key: [Bool]]()
        for (i, task) in old.digest.tasks.enumerated().reversed() {
            prior[Key(task), default: []].append(old.completed.contains(i))
        }
        for (i, task) in digest.tasks.enumerated() where prior[Key(task)]?.popLast() == true {
            completed.insert(i)
        }
        for i in digest.plan.indices where old.digest.plan.indices.contains(where: {
            old.scheduled.contains($0) && old.digest.plan[$0].sameEvent(as: digest.plan[i])
        }) {
            scheduled.insert(i)
        }
    }
}

private extension Array where Element == Clip {
    func forDay(_ day: String) -> [Clip] {
        guard let range = Clock.interval(day) else { return [] }
        return filter { range.start <= $0.start && $0.start < range.end }
            .sorted { $0.start < $1.start }
    }
}

enum RecordFilter: String, CaseIterable {
    case all = "全部", favorites = "收藏", marked = "重点", audio = "录音", notes = "手记", pending = "待转写"
    case resume = "续听"
    func contains(_ row: Clip) -> Bool {
        switch self {
        case .all: return true
        case .favorites: return row.favorite == true
        case .marked: return !row.markedSeconds.isEmpty
        case .audio: return row.hasAudio
        case .notes: return row.origin == "手记"
        case .pending: return row.hasAudio && !row.ready
        case .resume: return row.resumeAt != nil
        }
    }
}

struct SearchTerm {
    let word: String
    let date, time: Bool
    private let chineseDateFormat: String?
    private let monthDay: String?
    init(_ part: Substring) {
        word = String(part).folding(options: .widthInsensitive, locale: .current)
        date = word.allSatisfy { $0.isNumber || $0 == "-" }
        time = word.allSatisfy { $0.isNumber || $0 == ":" }
        chineseDateFormat = word.allSatisfy { $0.isNumber || "年月日".contains($0) }
            ? (word.contains("年") ? "yyyy年M月d日" : "M月d日") : nil
        // Normalize a complete month/day once. Keep the original word for text searches.
        if chineseDateFormat != nil, word.last == "日", let split = word.firstIndex(of: "月"),
           let month = Int(word[..<split]), let day = Int(word[word.index(after: split)...].dropLast()) {
            monthDay = "\(month)月\(day)日"
        } else {
            monthDay = nil
        }
    }

    private func matchesChineseDate(_ stamp: Date) -> Bool {
        guard let format = chineseDateFormat else { return false }
        let value = Clock.format(stamp, format)
        if let monthDay { return value == monthDay }
        return value.contains(word)
    }

    func matches(_ row: Clip) -> Bool {
        // Avoid three date formatter calls per row for ordinary text queries.
        (date && row.day.contains(word)) ||
        (time && Clock.time(row.start).contains(word)) ||
        matchesChineseDate(row.start) ||
        row.text.localizedStandardContains(word) || row.origin.localizedStandardContains(word)
    }
    func matches(day: String, date stamp: Date) -> Bool {
        (date && day.contains(word)) || matchesChineseDate(stamp)
    }
}

struct Archive: Codable {
    var clips = [Clip]()
    var entries = [String:JournalEntry]()
    var queuedSummaries: [String:QueuedSummary]?
    // Only local calendar dates. Never copied to a text backup.
    var automaticAttempts: [String:String]?
    // Local-only markers for requests without a saved result. Never included in text backups.
    var unconfirmedSummaries: [String:SubmittedSummary]?
    var sessions: [RecordingSession]?
    mutating func addSession(_ item: RecordingSession) {
        guard item.valid, sessions?.contains(where: { $0.id == item.id }) != true else { return }
        var records = sessions ?? []
        records.append(item)
        sessions = Array(records.sorted { $0.startedAt > $1.startedAt }.prefix(60))
    }
    // Keep deleted IDs, never their content, to prevent a delayed Watch retry restoring a recording.
    var deleted = Set<String>()
    func clips(on day: String) -> [Clip] {
        clips.forDay(day)
    }
    func includesAllSources(of entry: JournalEntry) -> Bool {
        guard !entry.ids.isEmpty else { return false }
        var sources = Set(entry.ids)
        for clip in clips where sources.contains(clip.id) {
            guard clip.participates else { return false }
            sources.remove(clip.id)
        }
        return sources.isEmpty
    }
    func includesExcludedText(_ entry: JournalEntry) -> Bool {
        let sources = Set(entry.ids)
        return clips.contains { !$0.participates && sources.contains($0.id) }
    }
    /// A health check failed before any upload. Never retry an ambiguous POST here.
    mutating func deferOnlineTranscripts() -> Bool {
        var changed = false
        for i in clips.indices where clips[i].pendingNetwork != true &&
            clips[i].awaitingTranscript && clips[i].canUpload(enabled: true) {
            clips[i].pendingNetwork = true
            changed = true
        }
        return changed
    }

    func nextTranscription(uploading: Bool, waitingForMac: Bool, waitingForModel: Bool = false) -> Clip? {
        clips.first { row in
            guard row.awaitingTranscript else { return false }
            return row.canUpload(enabled: uploading) ? !waitingForMac : !waitingForModel
        }
    }
    func search(_ query: String, filter: RecordFilter) -> [Clip] {
        let terms = query.split(whereSeparator: { $0.isWhitespace }).map(SearchTerm.init)
        var matches = [Clip]()
        for (index, row) in clips.enumerated() {
            if index % 64 == 0 && Task.isCancelled { return [] }
            if filter.contains(row) && terms.allSatisfy({ $0.matches(row) }) { matches.append(row) }
        }
        return matches.sorted { $0.start > $1.start }
    }
    func knows(_ id: String) -> Bool { deleted.contains(id) || clips.contains { $0.id == id } }
    mutating func remove(_ id: String) {
        if clips.contains(where: { $0.id == id }) {
            // Keep unrelated journals, including one from the same day. Check across time zones.
            for day in entries.keys.filter({ entries[$0]?.ids.contains(id) == true }) {
                entries.removeValue(forKey: day)
            }
            clips.removeAll { $0.id == id }
            deleted.insert(id)
            if let pending = unconfirmedSummaries {
                for day in pending.keys {
                    guard let range = Clock.interval(day) else { continue }
                    if !clips.contains(where: { range.start <= $0.start && $0.start < range.end }) {
                        finishSubmission(day)
                    }
                }
            }
        }
    }
    /// A manual correction or deletion during recognition wins over a late response.
    mutating func applyTranscript(_ result: Clip, original: Clip) -> Bool {
        guard let index = clips.firstIndex(where: { $0.id == original.id }),
              result.id == original.id, clips[index].text == original.text,
              clips[index].hasAudio else { return false }
        clips[index].text = result.text
        clips[index].cues = result.cues
        clips[index].problem = result.problem
        clips[index].pendingNetwork = result.pendingNetwork
        return true
    }

    func pendingDigests(now: Date, schedule: DigestSchedule = .standard) -> [String] {
        guard let window = schedule.window(at: now) else { return [] }
        var ready = [String:Set<String>]()
        var blocked = Set<String>()
        for clip in clips where window.contains(clip.start) {
            let day = clip.day
            if clip.restored != nil { blocked.insert(day); continue }
            guard clip.participates else { continue }
            if clip.ready { ready[day, default: []].insert(clip.id) }
            else if clip.problem == nil && clip.pendingNetwork != true { blocked.insert(day) }
        }
        return ready.compactMap { day, ids in
            guard !blocked.contains(day), queuedSummaries?[day] == nil else { return nil }
            let needsUpdate = entries[day]?.outdated == true || Set(entries[day]?.ids ?? []) != ids
            return needsUpdate ? day : nil
        }.sorted()
    }

}

struct Pairing: Codable {
    let url, token, pin: String
    var valid: Bool {
        guard let components = URLComponents(string: url),
              let host = components.host, !host.isEmpty, components.password == nil, components.user == nil,
              components.query == nil, components.fragment == nil, ["","/"].contains(components.path),
              (32...512).contains(token.count), token.utf8.allSatisfy({ (33...126).contains($0) }) else { return false }
        #if targetEnvironment(simulator)
        if ["localhost", "127.0.0.1"].contains(host) && components.scheme == "http" && pin.isEmpty { return true }
        #endif
        return components.scheme == "https" && (pin.isEmpty ||
            (pin.count == 64 && pin.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) || (65...70).contains($0) }))
    }
}

extension Pairing {
    // Accept only the private IPv4 endpoint and URL-safe token produced by the Mac launcher.
    static func scanned(_ raw: String) -> Pairing? {
        guard raw.utf8.count <= 1024,
              let fields = try? JSONDecoder().decode([String: String].self, from: Data(raw.utf8)),
              fields.count == 3, let url = fields["url"], let token = fields["token"],
              let pin = fields["pin"] else { return nil }
        let pair = Pairing(url: url, token: token, pin: pin)
        return pair.launcherPort == nil ? nil : pair
    }

    /// An address change may retain grants only for the same pinned, private service.
    func matchesService(_ previous: Pairing?) -> Bool {
        guard let previous, let port = launcherPort, port == previous.launcherPort else { return false }
        return pin.lowercased() == previous.pin.lowercased() && token == previous.token
    }

    private var launcherPort: Int? {
        guard self.valid, self.pin.utf8.count == 64,
              (32...128).contains(self.token.utf8.count), Set(self.token.utf8).count >= 10,
              self.token.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0)
                  || (97...122).contains($0) || $0 == 45 || $0 == 95 }),
              let components = URLComponents(string: self.url), let host = components.host,
              let port = components.port, (1...65535).contains(port),
              self.url == "https://\(host):\(port)" else { return nil }
        let bytes = host.split(separator: ".").compactMap { UInt8($0) }
        guard bytes.count == 4, bytes.map(String.init).joined(separator: ".") == host,
              bytes[0] == 10 || (bytes[0] == 172 && (16...31).contains(bytes[1]))
              || (bytes[0] == 192 && bytes[1] == 168) else { return nil }
        return port
    }
}
