import Foundation

struct NoteDraft: Codable, Equatable {
    let id: UUID
    let date: Date
    let text: String
    var excludedFromSummary: Bool?
    var isEmpty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

/// The unfinished note never enters the journal, search index, export or summary.
struct NoteDraftStore {
    let file: URL

    func restore(excluding archive: Archive) throws -> NoteDraft? {
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        let draft = try JSONDecoder().decode(NoteDraft.self, from: Data(contentsOf: file))
        // A termination between committing the note and removing this file is harmless.
        if archive.knows(draft.id.uuidString) || draft.isEmpty {
            try remove()
            return nil
        }
        return draft
    }

    func save(_ draft: NoteDraft) throws {
        guard !draft.isEmpty else { return }
        var options: Data.WritingOptions = .atomic
        #if os(iOS)
        options.insert(.completeFileProtectionUntilFirstUserAuthentication)
        #endif
        try JSONEncoder().encode(draft).write(to: file, options: options)
    }

    func remove() throws {
        if FileManager.default.fileExists(atPath: file.path) {
            try FileManager.default.removeItem(at: file)
        }
    }
}
