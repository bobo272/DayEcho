import Foundation
import Network

extension JournalStore {
    func resetRoute() {
        routeRevision = UUID()
        routeCheck?.cancel()
        routeCheck = nil
        checkingMac = false
        connectionIssue = nil
    }

    /// Coalesce simultaneous foreground, manual and background health checks.
    func verifiedMac() async throws -> (Pairing, Gateway.Health) {
        guard let initial = service, !demo else { throw Notice("请先退出示例并配对 Mac。") }
        if let routeCheck { return try await routeCheck.value }
        let revision = routeRevision
        checkingMac = true
        let task = Task { @MainActor in
            let (endpoint, status) = try await Gateway(pairing: initial).resolve()
            try Task.checkCancellation()
            guard revision == self.routeRevision, !self.demo else { throw CancellationError() }
            guard ["live", "mock"].contains(status.mode) else { throw Notice("Mac 服务模式无效。") }
            if endpoint.url != initial.url {
                try Connection.save(endpoint)
                self.service = endpoint
            }
            self.health = status
            self.connectionIssue = nil
            if status.audioEnabled == false && self.uploading { self.uploading = false }
            if self.cloudText && status.summary != self.approvedSummary {
                self.cloudText = false
                self.connectionIssue = "汇总方式已改变，请重新确认文字授权。"
            }
            return (endpoint, status)
        }
        routeCheck = task
        defer {
            if revision == routeRevision { routeCheck = nil; checkingMac = false }
        }
        do {
            return try await task.value
        } catch {
            if revision == routeRevision && !demo {
                health = nil
                connectionIssue = Gateway.diagnostic(error)
            }
            throw error
        }
    }

    /// Stop monitoring whenever the scene leaves the foreground. Health requests carry no notes.
    func monitorMac() async {
        let monitor = NWPathMonitor()
        let (events, updates) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        monitor.pathUpdateHandler = { _ in updates.yield(()) }
        monitor.start(queue: DispatchQueue(label: "DayEcho.path"))
        let timer = Task {
            while !Task.isCancelled {
                // New paths arrive immediately. Poll slowly on an established connection.
                do { try await Task.sleep(for: .seconds(health == nil ? 20 : 120)) }
                catch { return }
                updates.yield(())
            }
        }
        defer {
            timer.cancel()
            monitor.cancel()
            updates.finish()
        }
        var lastCheck = Date.distantPast
        for await _ in events {
            guard !Task.isCancelled, connected, !demo else { break }
            if Date.now.timeIntervalSince(lastCheck) < 1 { continue }
            lastCheck = .now
            refreshSummaryQueue()
            let retry = health == nil || waitingForMac
            guard (try? await verifiedMac()) != nil, !Task.isCancelled else { continue }
            if waitingForMac { reconnect() }
            let hadQueued = archive.queuedSummaries != nil
            await resumeSummaries()
            if retry && !hadQueued && autoJournal && !busy { await catchUp() }
        }
    }
}

