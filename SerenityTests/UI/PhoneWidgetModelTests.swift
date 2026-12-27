import Foundation
import XCTest
@testable import SerenityMac

final class PhoneWidgetModelTests: XCTestCase {
  private let now = Date(timeIntervalSince1970: 1_800_000_000)

  private func snapshot(focus: PhoneWidgetSnapshot.Focus? = nil) -> PhoneWidgetSnapshot {
    var snapshot = PhoneWidgetSnapshot.empty
    snapshot.dayKey = "2026-11-16"
    snapshot.routines = [.init(id: "walk", title: "Evening walk", done: false)]
    snapshot.goals = [.init(id: "run", title: "Run", current: 38, target: 60, unit: "km", status: "6 km ahead", isBehind: false, expectedFraction: 0.5, quickAmount: 5, quickLabel: "+5 km")]
    snapshot.focus = focus
    return snapshot
  }

  private func running(minutesLeft: Double = 60, planned: Double = 120) -> PhoneWidgetSnapshot.Focus {
    PhoneWidgetSnapshot.Focus(
      id: "f", title: "Sync fixes", caption: "", isPaused: false, isOpenEnded: false,
      endsAt: now.addingTimeInterval(minutesLeft * 60), effectiveStart: now.addingTimeInterval((minutesLeft - planned) * 60),
      frozenSeconds: nil, plannedSeconds: planned * 60
    )
  }

  func testTicksApplyOnlyForTheSameDayAndAreIdempotent() {
    let base = snapshot()
    let ticked = base.applying(.setRoutine(id: "walk", dayKey: "2026-11-16", done: true))
    XCTAssertEqual(ticked.routinesDone, 1)
    XCTAssertEqual(ticked.applying(.setRoutine(id: "walk", dayKey: "2026-11-16", done: true)), ticked)
    XCTAssertEqual(base.applying(.setRoutine(id: "walk", dayKey: "2026-11-15", done: true)), base)
  }

  func testGoalLogAddsToTheTotal() {
    let logged = snapshot().applying(.logGoal(id: "run", amount: 5, at: now, checkInID: "c"))
    XCTAssertEqual(logged.goals.first?.current, 43)
  }

  func testPauseFreezesTheRemainingTimeAndResumeMovesTheEnd() {
    let paused = snapshot(focus: running()).applying(.pauseFocus(id: "f"), now: now)
    XCTAssertEqual(paused.focus?.isPaused, true)
    XCTAssertNil(paused.focus?.endsAt)
    XCTAssertEqual(paused.focus?.frozenSeconds ?? 0, 3600, accuracy: 0.5)

    let later = now.addingTimeInterval(600)
    let resumed = paused.applying(.resumeFocus(id: "f"), now: later)
    XCTAssertEqual(resumed.focus?.endsAt, later.addingTimeInterval(3600))
    XCTAssertEqual(resumed.focus?.isPaused, false)
  }

  func testExtendAndFinish() {
    let extended = snapshot(focus: running()).applying(.extendFocus(id: "f", minutes: 5), now: now)
    XCTAssertEqual(extended.focus?.endsAt, now.addingTimeInterval(3900))
    XCTAssertEqual(extended.focus?.plannedSeconds, 7500)
    XCTAssertNil(extended.applying(.finishFocus(id: "f")).focus)
    XCTAssertEqual(extended.applying(.finishFocus(id: "other")), extended)
  }

  func testStoreRoundTripsAndDrainEmptiesTheQueue() throws {
    let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("widget-store-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = PhoneWidgetStore(directory: directory)

    XCTAssertNil(store.readSnapshot())
    store.writeSnapshot(snapshot(focus: running()))
    XCTAssertEqual(store.readSnapshot(), snapshot(focus: running()))

    store.enqueue(.setRoutine(id: "walk", dayKey: "d", done: true))
    store.enqueue(.extendFocus(id: "f", minutes: 5))
    XCTAssertEqual(store.pendingActions().count, 2)
    XCTAssertEqual(store.drainActions(), [.setRoutine(id: "walk", dayKey: "d", done: true), .extendFocus(id: "f", minutes: 5)])
    XCTAssertTrue(store.drainActions().isEmpty)
  }

  func testWithoutAnAppGroupTheStoreDoesNothing() {
    let store = PhoneWidgetStore(directory: nil)
    store.writeSnapshot(.empty)
    store.enqueue(.finishFocus(id: "f"))
    XCTAssertNil(store.readSnapshot())
    XCTAssertTrue(store.drainActions().isEmpty)
  }

  func testBuilderTurnsARunningSessionIntoAnEndTime() {
    let start = now.addingTimeInterval(-1800)
    let block = FocusBlockEntity(
      id: "f", title: "Sync fixes", start: start, end: start.addingTimeInterval(7200), goalId: nil, taskIds: [],
      status: .running, startedAt: start, finishedAt: nil, loggedMinutes: 0, createdAt: start, updatedAt: start
    )
    let focus = PhoneWidgetSnapshotBuilder.focus(block, caption: "Logs time", now: now)
    XCTAssertEqual(focus.endsAt, now.addingTimeInterval(5400))
    XCTAssertEqual(focus.effectiveStart, start)
    XCTAssertNil(focus.frozenSeconds)

    var paused = block
    paused.status = .paused
    paused.pausedAt = now
    let frozen = PhoneWidgetSnapshotBuilder.focus(paused, caption: nil, now: now.addingTimeInterval(300))
    XCTAssertNil(frozen.endsAt)
    XCTAssertEqual(frozen.frozenSeconds ?? 0, 5400, accuracy: 0.5)
  }

  func testBuilderListsTodaysRoutinesAndAttention() {
    let snapshot = PhoneWidgetSnapshotBuilder.make(
      tasks: [], focusBlocksToday: [], activeFocus: nil, focusCaption: nil, routines: [], reports: [], inboxCount: 4, now: now
    )
    XCTAssertEqual(snapshot.attentionLine, "4 tasks need a day")
    XCTAssertFalse(snapshot.dayKey.isEmpty)
    XCTAssertNil(snapshot.focus)
  }

  // MARK: The day behind the Today widget

  private func meeting(_ title: String, _ from: Double, _ to: Double, on zero: Date) -> PhoneWidgetSnapshot.Day.Slot {
    PhoneWidgetSnapshot.Day.Slot(title: title, start: zero.addingTimeInterval(from * 3600), end: zero.addingTimeInterval(to * 3600))
  }

  func testTheFigureSaysTheSameAsToday() {
    let zero = Calendar.current.startOfDay(for: now)
    func at(_ hour: Double) -> Date { zero.addingTimeInterval(hour * 3600) }
    let day = PhoneWidgetSnapshot.Day(hill: [], opens: at(7), closes: at(22.5), slots: [meeting("Design sync", 15, 15.5, on: zero)])
    XCTAssertEqual(day.free(at: at(13)).minutes, 120)
    XCTAssertEqual(day.free(at: at(13)).line, "free before Design sync")
    XCTAssertEqual(day.free(at: at(15.25)).minutes, 15)
    XCTAssertEqual(day.free(at: at(15.25)).line, "left of Design sync")
    XCTAssertEqual(day.free(at: at(16)).line, "free for the rest of the day")
    XCTAssertEqual(day.free(at: at(23)).line, "The day is over")
    XCTAssertEqual(day.along(at(6)), 0)
    XCTAssertEqual(day.along(at(23)), 1)
  }

  func testASnapshotOfAnOlderAppStillReads() throws {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .secondsSince1970
    let old = #"{"generatedAt":0,"dayKey":"","nextUp":[],"laterCount":0,"inboxCount":0,"routines":[],"goals":[]}"#
    let read = try decoder.decode(PhoneWidgetSnapshot.self, from: Data(old.utf8))
    XCTAssertNil(read.day)
    XCTAssertNil(read.theme)
  }
}
