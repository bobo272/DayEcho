import XCTest
@testable import DayEchoCore

final class JournalTests: XCTestCase {
    let a = Clip(id: "a", start: Clock.parse("2026-12-26 10:00")!, duration: 100, origin: "Watch", text: "上午")
    let b = Clip(id: "b", start: Clock.parse("2026-12-26 12:10")!, duration: 3, origin: "Watch")
    func testDayBoundaryAndChronology() {
        var c = b
        c.start = Clock.parse("2026-12-27 00:01")!
        c.text = "另一天"
        let request = DigestRequest(day: a.day, clips: [c,b,a])
        XCTAssertEqual(request.clips.map(\.id),["a"])
        XCTAssertEqual(Archive(clips: [b,a,c]).clips(on: a.day).map(\.id),["a","b"])
    }
    func testCatchUpAndDeduplication() {
        let now = Clock.parse("2026-12-26 21:31")!
        var store = Archive(clips: [a,b])
        XCTAssertEqual(store.pendingDigests(now: now), [])
        store.remove(b.id)
        XCTAssertTrue(store.knows(b.id))
        XCTAssertEqual(store.pendingDigests(now: a.start), [])
        XCTAssertEqual(store.pendingDigests(now: now), [a.day])
        store.entries[a.day] = JournalEntry(digest: Digest(journal: "test", notes: [], tasks: [], plan: []), ids: ["a"])
        XCTAssertEqual(store.pendingDigests(now: now), [])
        store.remove("a")
        XCTAssertNil(store.entries[a.day])
    }
    func testFailedClipDoesNotBlockSummaryAndRecoveryUpdatesIt() {
        var store = Archive(clips: [a,b])
        let now = Clock.parse("2026-12-26 21:31")!
        store.clips[1].problem = "离线"
        XCTAssertEqual(store.pendingDigests(now: now), [a.day])
        store.entries[a.day] = JournalEntry(digest: Digest(journal:"初版", notes:[], tasks:[], plan:[]), ids:[a.id])
        XCTAssertEqual(store.pendingDigests(now: now), [])
        store.clips[1].problem = nil
        store.clips[1].text = "补充"
        XCTAssertEqual(store.pendingDigests(now: now), [a.day])
        store.entries[a.day]?.ids = [a.id,b.id]
        XCTAssertEqual(store.pendingDigests(now: now), [])
        store.entries[a.day]?.outdated = true
        XCTAssertEqual(store.pendingDigests(now: now), [a.day])
    }
    func testDiscardInventedSourcesAndDates() {
        let digest = Digest(journal: "例",notes:[.init(title:"", body:"", sourceIDs:["invalid"])],
                            tasks:[.init(title:"任务",due:"2026-02-30 16:00",sourceIDs:["a","invalid"])],
                            plan:[.init(title:"",start:"oops",minutes:30)])
        let result = digest.vetted(against: .init(day:a.day,clips:[a]))
        XCTAssertTrue(result.notes.isEmpty && result.plan.isEmpty)
        XCTAssertNil(result.tasks.first?.due)
        XCTAssertEqual(result.tasks.first?.sourceIDs,["a"])
    }
    func testSessionDrainAndIdempotence() {
        var s = RecordingSession(startedAt:a.start, elapsed:7200, saved:1800, continuous:false, startPercent:99, endPercent:87, reason:"手动结束")
        var archive = Archive()
        archive.addSession(s)
        archive.addSession(s)
        XCTAssertEqual(archive.sessions?.count, 1)
        XCTAssertEqual(s.reduction,75)
        XCTAssertEqual(s.drainPerHour,6)
        s.elapsed = 120
        XCTAssertNil(s.drainPerHour)
        XCTAssertFalse(s.valid)
    }
    func testCloudRequiresBothApprovals() {
        var copy = b
        XCTAssertFalse(copy.canUpload(enabled: true))
        copy.cloudAllowed = true
        XCTAssertFalse(copy.canUpload(enabled: false))
        XCTAssertTrue(copy.canUpload(enabled: true))
        copy.text = "已有结果"
        XCTAssertFalse(copy.canUpload(enabled: true))
    }
    func testSecurePairing() {
        let secret = String(repeating:"x",count:32)
        XCTAssertTrue(Pairing(url:"https://example.org:8787",token:secret,pin:String(repeating:"ab",count:32)).valid)
        for url in ["http://host", "https://host/other", "https://host?query", "https://other@host"] {
            XCTAssertFalse(Pairing(url:url,token:secret,pin:"").valid)
        }
        XCTAssertFalse(Pairing(url:"https://host",token:secret,pin:"xyz").valid)
    }
}
