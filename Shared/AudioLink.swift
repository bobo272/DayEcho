import Foundation

enum AudioLink {
    static let key = "previousClipID"

    static func read(_ value: Any?, for id: String) -> UUID? {
        guard let raw = value as? String, let previous = UUID(uuidString: raw),
              let current = UUID(uuidString: id), current != previous else { return nil }
        return previous
    }
}
