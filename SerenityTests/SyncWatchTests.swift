import XCTest
@testable import SerenityMac

final class SyncWatchTests: XCTestCase {
  private let start = Date(timeIntervalSince1970: 1_800_000_000)
  private func after(_ hours: Double) -> Date { start.addingTimeInterval(hours * 3_600) }
  private func good(pending: Int = 0, setAside: Int = 0) -> ICloudSyncState { .succeeded(at: start, pending: pending, setAside: setAside) }

  func testNothingIsSaidWhileSyncWorks() {
    var watch = SyncWatch()
    for state in [.idle, .syncing, good(), good(pending: 2)] { watch.note(state, now: start); XCTAssertNil(watch.trouble) }
  }

  func testAFailureIsMentionedOnlyAfterADay() {
    var watch = SyncWatch()
    watch.note(.failed(message: "offline"), now: start)
    watch.note(.unavailable(reason: "busy", needsPerson: false), now: after(23))
    XCTAssertNil(watch.trouble)
    watch.note(.failed(message: "offline"), now: after(25))
    XCTAssertEqual(watch.trouble, .failing(since: start))
    watch.note(.syncing, now: after(26))
    XCTAssertEqual(watch.trouble, .failing(since: start), "a sync under way does not make the line come and go")
    watch.note(good(), now: after(26))
    XCTAssertNil(watch.trouble)
    watch.note(.failed(message: "offline"), now: after(27))
    XCTAssertNil(watch.trouble, "the day starts again")
  }

  func testBeingSignedOutIsMentionedAtOnce() {
    var watch = SyncWatch()
    watch.note(.unavailable(reason: "No iCloud account is signed in.", needsPerson: true), now: start)
    XCTAssertEqual(watch.trouble, .off(reason: "No iCloud account is signed in."))
  }

  func testChangesThatCannotGoOutOrBeRead() {
    var watch = SyncWatch()
    watch.note(good(pending: 1), now: start)
    watch.note(good(pending: 3), now: after(25))
    XCTAssertEqual(watch.trouble, .stuck(3))
    watch.note(good(setAside: 2), now: after(26))
    XCTAssertEqual(watch.trouble, .unread(2))
    XCTAssertEqual(watch.trouble?.words(device: "this Mac").title, "2 changes from another device could not be read")
  }
}
