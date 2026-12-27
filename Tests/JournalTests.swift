import XCTest
@testable import DayEchoCore

final class JournalTests: XCTestCase {
    let a = Clip(id: "a", start: Clock.parse("2026-12-26 10:00")!, duration: 100, origin: "Watch", text: "上午")
    let b = Clip(id: "b", start: Clock.parse("2026-12-26 12:10")!, duration: 3, origin: "Watch")
    func testReadableElapsedTimes() {
        XCTAssertEqual(Clock.duration(.nan), "0 秒")
        XCTAssertEqual(Clock.duration(0), "0 秒")
        XCTAssertEqual(Clock.duration(0.285), "不足 1 秒")
        XCTAssertEqual(Clock.duration(0.999), "不足 1 秒")
        XCTAssertEqual(Clock.duration(1), "1 秒")
        XCTAssertEqual(Clock.duration(59.7), "1 分钟")
        XCTAssertEqual(Clock.duration(125), "2 分 5 秒")
        XCTAssertEqual(Clock.duration(3600), "1 小时")
        XCTAssertEqual(Clock.duration(7260), "2 小时 1 分")
    }

    func testDayIndexUsesOnlySavedDatesAndMarksOutdatedJournals() throws {
        var early = a
        early.id = "old"
        early.start = try XCTUnwrap(Clock.parse("2025-12-26 11:00"))
        let summary = Digest(journal: "课堂", notes: [], tasks: [], plan: [])
        let archive = Archive(clips: [b, early, a], entries: [
            early.day: JournalEntry(digest: summary, ids: [early.id]),
            a.day: JournalEntry(digest: summary, ids: [a.id]),
            "invalid": JournalEntry(digest: summary, ids: [])])
        let index = DayIndex(archive: archive)
        XCTAssertEqual(index.rows.map(\.id), [a.day, early.day])
        XCTAssertEqual(index.rows.map(\.count), [2, 1])
        XCTAssertEqual(index.rows.map(\.pending), [1, 0])
        XCTAssertEqual(index.rows.map(\.needsUpdate), [true, false])
        XCTAssertEqual(index.dates, [a.day, early.day])
        XCTAssertTrue(DayIndex(archive: Archive()).rows.isEmpty)
    }

    func testDayBoundaryAndChronology() {
        var c = b
        c.start = Clock.parse("2026-12-27 00:01")!
        c.text = "另一天"
        let request = DigestRequest(day: a.day, clips: [c,b,a])
        XCTAssertEqual(request.clips.map(\.id),["a"])
        XCTAssertEqual(Archive(clips: [b,a,c]).clips(on: a.day).map(\.id),["a","b"])
    }

    func testDayIndexComparesMembershipEvenWhenCountIsUnchanged() {
        let summary = Digest(journal: "课堂", notes: [], tasks: [], plan: [])
        func needsUpdate(_ ids: [String]) -> Bool? {
            let entry = JournalEntry(digest: summary, ids: ids)
            return DayIndex(archive: Archive(clips: [b, a], entries: [a.day: entry])).rows.first?.needsUpdate
        }
        XCTAssertEqual(needsUpdate([a.id, "older"]), true)
        XCTAssertEqual(needsUpdate([b.id, b.id]), true)
        XCTAssertEqual(needsUpdate([a.id, b.id]), false)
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

    func testValidJournalRequiresOriginalsAndBodyAndKeepsOnlyUsableDetails() throws {
        var digest = Digest(journal: " \n",notes:[
            .init(title: "实验", body: " \n", sourceIDs: ["a"]),
            .init(title: "\t", body: "无标题", sourceIDs: ["a"]),
            .init(title: "天文", body: "观察月相", sourceIDs: ["a", "a", "missing"])
        ], tasks: [.init(title: " ", due: nil, sourceIDs: ["a"]),
                   .init(title: "准备观测表", due: nil, sourceIDs: ["missing", "a", "a"])], plan: [])
        let input = DigestRequest(day: a.day, clips: [a])
        XCTAssertNil(digest.validated(against: input))
        digest.journal = "周六观察月相"
        XCTAssertNil(digest.validated(against: DigestRequest(day: a.day, clips: [])))
        let accepted = try XCTUnwrap(digest.validated(against: input))
        XCTAssertEqual(accepted.notes, [.init(title: "天文", body: "观察月相", sourceIDs: ["a"])])
        XCTAssertEqual(accepted.tasks, [.init(title: "准备观测表", due: nil, sourceIDs: ["a"])])
        XCTAssertEqual(accepted.validated(against: input), accepted)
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
    func testPairingCodeAndManualPasteUseSameLocalFormat() throws {
        let token = "synthetic-test-" + UUID().uuidString
        let pin = String(repeating: "abcd0123", count: 8)
        func input(_ host: String, extra: Bool = false, fingerprint: String? = nil) throws -> String {
            var data = ["url": "https://\(host):8787", "token": token, "pin": fingerprint ?? pin]
            if extra { data["other"] = "invalid" }
            return String(decoding: try JSONEncoder().encode(data), as: UTF8.self)
        }
        for address in ["10.2.1.4","172.16.0.3","172.31.0.4","192.168.1.8"] {
            XCTAssertEqual(Pairing.scanned(try input(address))?.pin, pin)
        }
        for address in ["127.0.0.1","172.32.0.1","192.168.00.3","10.0.0.1/path","10.0.0.1@host","example.org"] {
            XCTAssertNil(Pairing.scanned(try input(address)))
        }
        XCTAssertNil(Pairing.scanned(try input("10.0.0.1",extra:true)))
        XCTAssertNil(Pairing.scanned(try input("10.0.0.1",fingerprint:"")))
        XCTAssertNil(Pairing.scanned(String(repeating:" ",count:1024) + (try input("10.0.0.1"))))
    }
}

extension JournalTests {
    func testDigestRechecksTextDateAndMembership() {
        let request = DigestRequest(day: a.day, clips: [a,b])
        var changed = a
        changed.favorite = true
        XCTAssertTrue(request.matches([b,changed]))
        changed.text = "已校对"
        XCTAssertFalse(request.matches([changed,b]))
        XCTAssertFalse(request.matches([b]))
        changed = a
        changed.start = a.start.addingTimeInterval(60)
        XCTAssertFalse(request.matches([changed,b]))
        changed.start = Clock.parse("2026-12-27 10:00")!
        XCTAssertFalse(request.matches([changed,b]))
        changed = b
        changed.text = "补充内容"
        XCTAssertFalse(request.matches([a,changed]))
    }

    func testOfflineUploadDoesNotBlockOnDeviceRecognition() {
        var upload = b
        upload.cloudAllowed = true
        upload.pendingNetwork = true
        var local = b
        local.id = "local"
        var archive = Archive(clips: [a,upload,local])
        XCTAssertEqual(archive.nextTranscription(uploading: true, waitingForMac: true), local)
        archive.clips[2].problem = "需要模型"
        XCTAssertNil(archive.nextTranscription(uploading: true, waitingForMac: true))
        XCTAssertEqual(archive.nextTranscription(uploading: true, waitingForMac: false), upload)
        XCTAssertEqual(archive.nextTranscription(uploading: false, waitingForMac: true), upload)
    }

    func testProgressSurvivesReorderingAndInvalidIndices() {
        let task = Digest.Todo(title: "复习", due: nil, sourceIDs: [a.id])
        let event = Digest.Plan(title: "上课", start: "2026-12-27 08:30", minutes: 45)
        let old = JournalEntry(digest: Digest(journal: "旧", notes: [], tasks: [task], plan: [event]),
                               ids: [a.id], completed: [-1,0,2], scheduled: [0,99])
        var updated = JournalEntry(digest: Digest(journal: "新", notes: [],
            tasks: [.init(title: "预习", due: nil, sourceIDs: [a.id]),task],
            plan: [event,.init(title: "散步", start: "2026-12-27 16:00", minutes: 30)]), ids: [a.id])
        updated.restoreProgress(from: old)
        XCTAssertEqual(updated.completed, [1])
        XCTAssertEqual(updated.scheduled, [0])
    }

    func testArchiveBackwardCompatibilityAndSearch() throws {
        var classNote = a
        classNote.origin = "手记"
        classNote.hasAudio = false
        classNote.text = "今天学了 LRU 页面置换"
        var archive = Archive(clips: [classNote,b])
        let old = try JSONEncoder().encode(archive)
        XCTAssertFalse(String(decoding: old, as: UTF8.self).contains("favorite"))
        archive = try JSONDecoder().decode(Archive.self, from: old)
        XCTAssertEqual(archive.search("12月26日 lru", filter: .notes), [classNote])
        XCTAssertEqual(archive.search(" 12:10 ", filter: .pending), [b])
        XCTAssertEqual(archive.search("watch", filter: .audio), [b])
        XCTAssertTrue(archive.search("", filter: .favorites).isEmpty)
        archive.clips[1].favorite = true
        let saved = try JSONDecoder().decode(Archive.self, from: JSONEncoder().encode(archive))
        XCTAssertEqual(saved.search("", filter: .favorites).map(\.id), ["b"])
        XCTAssertEqual(saved.search("", filter: .all).map(\.id), ["b","a"])
    }

    func testRecognitionCannotUndoEditsDeletionOrPrivacyChanges() {
        var initial = b
        initial.cloudAllowed = true
        var archive = Archive(clips: [initial])
        var response = initial
        response.text = "模型结果"
        archive.clips[0].cloudAllowed = false
        archive.clips[0].favorite = true
        XCTAssertTrue(archive.applyTranscript(response, original: initial))
        XCTAssertEqual(archive.clips[0].favorite, true)
        XCTAssertEqual(archive.clips[0].cloudAllowed, false)
        archive.clips[0].text = "自己校对"
        XCTAssertFalse(archive.applyTranscript(response, original: initial))
        XCTAssertEqual(archive.clips[0].text, "自己校对")
        archive.remove(initial.id)
        XCTAssertFalse(archive.applyTranscript(response, original: initial))
        XCTAssertTrue(archive.clips.isEmpty)
    }

    func testLongPlaybackRestoresPositionWithoutChangingSummary() throws {
        var row = a
        let request = DigestRequest(day: row.day, clips: [row])
        XCTAssertNil(row.resumeAt)
        XCTAssertNil(row.checkpoint(.nan))
        XCTAssertNil(row.checkpoint(-1))
        XCTAssertNil(row.checkpoint(4))
        XCTAssertNil(row.checkpoint(95))
        XCTAssertNil(b.checkpoint(1))
        row.resumeSeconds = row.checkpoint(51.9)
        let restored = try JSONDecoder().decode(Clip.self, from: JSONEncoder().encode(row))
        XCTAssertEqual(restored.resumeAt, 51)
        XCTAssertTrue(request.matches([restored]))
        row.duration = 30
        XCTAssertNil(row.resumeAt)
        row.duration = 100
        row.hasAudio = false
        XCTAssertNil(row.resumeAt)
    }

    func testChineseKeyboardTimeAndDateQueries() {
        let archive = Archive(clips: [a, b])
        XCTAssertEqual(archive.search("１２：１０", filter: .all), [b])
        XCTAssertEqual(archive.search("２０２６－１２－２６ １０：００", filter: .all), [a])
        XCTAssertEqual(archive.search("2026年12月26日 12：10", filter: .all), [b])
        XCTAssertTrue(archive.search("2027年12月26日", filter: .all).isEmpty)
    }

    func testCalendarResultFollowsOriginalPlanAfterReordering() {
        let first = Digest.Plan(title: "讨论", start: "2026-12-27 09:00", minutes: 30)
        let second = Digest.Plan(title: "总结", start: "2026-12-27 15:00", minutes: 30)
        var entry = JournalEntry(digest: Digest(journal: "课程", notes: [], tasks: [], plan: [second, first]), ids: [a.id])
        XCTAssertTrue(entry.markScheduled(first))
        XCTAssertEqual(entry.scheduled, [1])
        var revised = second
        revised.minutes = 45
        XCTAssertFalse(entry.markScheduled(revised))
        XCTAssertEqual(entry.scheduled, [1])
    }

    func testPlanIsChronologicalAndStaysWithinTomorrow() {
        let items: [Digest.Plan] = [
            .init(title: "课后", start: "2026-12-27 09:30", minutes: 30),
            .init(title: "课程", start: "2026-12-27 09:00", minutes: 30),
            .init(title: "冲突", start: "2026-12-27 09:20", minutes: 20),
            .init(title: "跨日", start: "2026-12-27 23:30", minutes: 31),
            .init(title: "复盘", start: "2026-12-27 23:45", minutes: 15)]
        let d = Digest(journal: "原日志", notes: [], tasks: [], plan: items + [items[1]])
            .vetted(against: .init(day: a.day, clips: [a]))
        XCTAssertEqual(d.plan, [items[1], items[0], items[4]])
        XCTAssertEqual(d.journal, "原日志")
    }

    func testExportPreservesCompletionCalendarAndYearBoundary() {
        let plans: [Digest.Plan] = [
            .init(title: "第一项",start: "2027-01-01 08:00", minutes: 30),
            .init(title: "超时",start: "2027-01-01 08:30", minutes: 500),
            .init(title: "错误日期",start: "2026-12-31 08:00", minutes: 60)]
        var last = a
        last.start = Clock.parse("2026-12-31 23:59")!
        let req = DigestRequest(day: last.day, clips: [last])
        let d = Digest(journal:"笔记",notes:[],tasks:[.init(title:"复习",due:nil,sourceIDs:["a"])],plan:plans)
            .vetted(against:req)
        XCTAssertEqual(d.plan, [plans[0]])
        var entry = JournalEntry(digest:d, ids:["a"])
        XCTAssertTrue(entry.markdown.contains("[ ] 复习"))
        entry.completed.insert(0)
        entry.scheduled.insert(0)
        XCTAssertTrue(entry.markdown.contains("[x] 复习"))
        XCTAssertTrue(entry.markdown.contains("已加入日历"))
        var archive = Archive(clips:[last],entries:["2027-01-01":entry])
        archive.remove("a")
        XCTAssertTrue(archive.entries.isEmpty)
    }

    func testLargeBacklogAndExactMidnight() {
        let nextMidnight = Clock.parse("2026-12-27 00:00")!
        let rows = (0..<4000).map { n in
            Clip(id:String(n), start:nextMidnight.addingTimeInterval(-Double(n)*60), duration:1, origin:"手表", text:"演示")
        }
        let archive = Archive(clips:rows)
        XCTAssertEqual(archive.clips(on:"2026-12-27").map(\.id),["0"])
        XCTAssertEqual(archive.clips(on:"2026-12-26").count,1440)
        XCTAssertEqual(archive.pendingDigests(now:nextMidnight),["2026-12-24","2026-12-25","2026-12-26"])
        XCTAssertEqual(archive.pendingDigests(now:Clock.parse("2026-12-27 21:30")!).last, "2026-12-27")
    }
}
