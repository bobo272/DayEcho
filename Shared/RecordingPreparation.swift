/// A cancelled check must never activate the microphone or finish a newer request.
/// System permission prompts and disk queries may still return after cancellation.
enum RecordingPreparation {
    case denied, lowSpace, ready

    @MainActor
    static func check(permission: @escaping @MainActor () async -> Bool,
                      lowSpace: @escaping @MainActor () async -> Bool,
                      completion: @escaping @MainActor (Self) -> Void) -> Task<Void, Never> {
        Task { @MainActor in
            guard !Task.isCancelled else { return }
            let granted = await permission()
            guard !Task.isCancelled else { return }
            guard granted else { return completion(.denied) }
            let full = await lowSpace()
            guard !Task.isCancelled else { return }
            completion(full ? .lowSpace : .ready)
        }
    }
}
