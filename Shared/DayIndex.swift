import Foundation

/// Lightweight calendar metadata. Never copy transcripts into the date list.
struct DayIndex: Equatable {
    struct Row: Identifiable, Equatable {
        let id: String
        let date: Date
        var count = 0
        var pending = 0
        var hasJournal = false
        var needsUpdate = false
    }
    let rows: [Row]
    let dates: Set<String>

    init(archive: Archive) {
        var days = [String: Row]()
        var sources = [String: Set<String>]()
        for (i, clip) in archive.clips.enumerated() {
            if i % 128 == 0 && Task.isCancelled { break }
            let day = clip.day
            days[day, default: Row(id: day, date: clip.start)].count += 1
            if clip.participates && archive.entries[day] != nil { sources[day, default: []].insert(clip.id) }
            if clip.hasAudio && !clip.ready { days[day]?.pending += 1 }
        }
        for (day, entry) in archive.entries {
            guard let date = Clock.parse(day + " 12:00") else { continue }
            days[day, default: Row(id: day, date: date)].hasJournal = true
            days[day]?.needsUpdate = entry.outdated == true || Set(entry.ids) != (sources[day] ?? [])
        }
        dates = Set(days.keys)
        rows = days.values.sorted { $0.id > $1.id }
    }
}
