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
    private static func formatter(_ style: String) -> DateFormatter {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = style
        return f
    }
    static func duration(_ n: TimeInterval) -> String {
        let seconds = max(0, Int(n.rounded()))
        if seconds < 60 { return "\(seconds) 秒" }
        if seconds < 3600 { return "\(seconds / 60) 分 \(seconds % 60) 秒" }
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
    func canUpload(enabled: Bool) -> Bool { hasAudio && !ready && enabled && cloudAllowed == true }
    var day: String { Clock.day(start) }
    var ready: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    var input: DigestRequest.Line { .init(id: id, time: Clock.time(start), text: text) }
}

struct DigestRequest: Codable {
    struct Line: Codable { let id, time, text: String }
    let date: String
    let clips: [Line]
    init(day: String, clips: [Clip]) {
        date = day
        self.clips = clips.filter { $0.ready && $0.day == day }.sorted { $0.start < $1.start }.map(\.input)
    }
}
struct Digest: Codable, Equatable {
    struct Note: Codable, Equatable { var title, body: String; var sourceIDs: [String] }
    struct Todo: Codable, Equatable { var title: String; var due: String?; var sourceIDs: [String] }
    struct Plan: Codable, Equatable { var title, start: String; var minutes: Int }
    var journal: String
    var notes: [Note]
    var tasks: [Todo]
    var plan: [Plan]

    func vetted(against input: DigestRequest) -> Digest {
        let ids = Set(input.clips.map(\.id))
        var result = self
        result.notes = notes.compactMap {
            let valid = $0.sourceIDs.filter { ids.contains($0) }
            return valid.isEmpty ? nil : Note(title: $0.title, body: $0.body, sourceIDs: valid)
        }
        result.tasks = tasks.compactMap {
            let valid = $0.sourceIDs.filter { ids.contains($0) }
            let due = $0.due.flatMap { Clock.parse($0) == nil ? nil : $0 }
            return valid.isEmpty ? nil : Todo(title: $0.title, due: due, sourceIDs: valid)
        }
        result.plan = plan.filter { Clock.parse($0.start) != nil && (1...1440).contains($0.minutes) }
        return result
    }

    var markdown: String {
        var lines = [journal]
        if !notes.isEmpty { lines += ["## 纪要"] + notes.map { "### \($0.title)\n\($0.body)" } }
        if !tasks.isEmpty { lines += ["## 待办"] + tasks.map { "- [ ] \($0.title)  \($0.due ?? "时间待确认")" } }
        if !plan.isEmpty { lines += ["## 计划草案"] + plan.map { "- \($0.start) · \($0.minutes) 分钟  \($0.title)" } }
        return lines.joined(separator: "\n\n")
    }
}

struct JournalEntry: Codable {
    var digest: Digest
    var ids: [String]
    var completed = Set<Int>()
    var scheduled = Set<Int>()
    var generated: Date = .now
    var outdated: Bool?
}

struct Archive: Codable {
    var clips = [Clip]()
    var entries = [String:JournalEntry]()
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
        clips.filter { $0.day == day }.sorted { $0.start < $1.start }
    }
    func knows(_ id: String) -> Bool { deleted.contains(id) || clips.contains { $0.id == id } }
    mutating func remove(_ id: String) {
        if let clip = clips.first(where: { $0.id == id }) {
            entries.removeValue(forKey: clip.day)
            clips.removeAll { $0.id == id }
            deleted.insert(id)
        }
    }
    func pendingDigests(now: Date) -> [String] {
        let today = Clock.day(now)
        return Set(clips.filter(\.ready).map(\.day)).sorted().filter { day in
            if day > today || (day == today && Clock.time(now) < "21:30") { return false }
            let rows = clips(on: day)
            guard !rows.contains(where: { !$0.ready && $0.problem == nil && $0.pendingNetwork != true }) else { return false }
            let included = Set(rows.filter(\.ready).map(\.id))
            return entries[day]?.outdated == true || Set(entries[day]?.ids ?? []) != included
        }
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
