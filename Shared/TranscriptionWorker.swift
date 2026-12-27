#if !os(watchOS)
/// One transcription loop at a time. Cancellation may take a while to stop the recognizer.
@MainActor
final class TranscriptionWorker {
    typealias Work = @MainActor () async -> Void
    private var task: Task<Void, Never>?
    private var restart: Work?

    func enqueue(_ work: @escaping Work) {
        if let task {
            // A running loop picks up new files itself. A cancelled one cannot.
            if task.isCancelled { restart = work }
            return
        }
        task = Task {
            if !Task.isCancelled { await work() }
            task = nil
            if let restart {
                self.restart = nil
                enqueue(restart)
            }
        }
    }

    func cancel() {
        restart = nil
        task?.cancel()
    }

    func waitUntilIdle() async {
        while let task, !Task.isCancelled { await task.value }
    }
}
#endif
