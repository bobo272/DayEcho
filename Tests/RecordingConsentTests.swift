import XCTest
@testable import DayEchoCore

final class RecordingConsentTests: XCTestCase {
    private let time = Date(timeIntervalSince1970: 1_780_000_000)
    private func defaults() throws -> UserDefaults {
        let name = "DayEcho.ConsentTests." + UUID().uuidString
        let store = try XCTUnwrap(UserDefaults(suiteName: name))
        addTeardownBlock { store.removePersistentDomain(forName: name) }
        return store
    }
    private func clip(at date: Date) -> Clip {
        Clip(id: UUID().uuidString, start: date, duration: 14, origin: "Apple Watch")
    }

    func testLegacyOptInStartsNowAndSurvivesRelaunch() throws {
        let store = try defaults()
        store.set(true, forKey: "audio")
        XCTAssertNil(RecordingConsent.current(in: store))
        RecordingConsent.update(true, at: time, in: store)
        let consent = try XCTUnwrap(RecordingConsent.current(in: store))
        RecordingConsent.update(true, at: time.addingTimeInterval(5), in: store)
        XCTAssertEqual(consent, RecordingConsent.current(in: store))
        XCTAssertNil(consent.stamp(for: time.addingTimeInterval(-1), received: time))
        XCTAssertNil(consent.stamp(for: time.addingTimeInterval(1), received: time))
        XCTAssertEqual(consent.stamp(for: time, received: time), consent.id)
    }

    func testRevokingThenReenablingDoesNotReviveReceiptEvenAtSameTimestamp() throws {
        let store = try defaults()
        let row = clip(at: time)
        let before = StagedRecording(row, consent: nil, received: time)
        RecordingConsent.update(true, at: time, in: store)
        let consent = try XCTUnwrap(RecordingConsent.current(in: store))
        let fresh = StagedRecording(row, consent: consent, received: time)
        XCTAssertFalse(before.authorized(by: consent))
        XCTAssertTrue(fresh.authorized(by: consent))
        RecordingConsent.update(false, in: store)
        XCTAssertNil(RecordingConsent.current(in: store))
        XCTAssertFalse(fresh.authorized(by: nil))
        RecordingConsent.update(true, at: time, in: store)
        XCTAssertFalse(fresh.authorized(by: RecordingConsent.current(in: store)))
    }

    func testOldIndexIsLocalAndStampNeverEntersJournal() throws {
        let consent = RecordingConsent(id: UUID(), started: time)
        let row = clip(at: time)
        let old = try JSONEncoder().encode(row)
        let legacy = try JSONDecoder().decode(StagedRecording.self, from: old)
        XCTAssertFalse(legacy.authorized(by: consent))
        let data = try JSONEncoder().encode(StagedRecording(row, consent: consent, received: time))
        XCTAssertEqual(try JSONDecoder().decode(Clip.self, from: data), row)
        let loaded = try JSONDecoder().decode(StagedRecording.self, from: data)
        XCTAssertTrue(loaded.authorized(by: consent))
        let journal = try JSONEncoder().encode(Archive(clips: [loaded.row]))
        XCTAssertFalse(String(decoding: journal, as: UTF8.self).contains(consent.id.uuidString))
        let broken = String(decoding: data, as: UTF8.self).replacingOccurrences(of: consent.id.uuidString, with: "x")
        let local = try JSONDecoder().decode(StagedRecording.self, from: Data(broken.utf8))
        XCTAssertEqual(local.row, row)
        XCTAssertFalse(local.authorized(by: consent))
    }
}
