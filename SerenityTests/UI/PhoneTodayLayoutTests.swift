import Foundation
import XCTest
@testable import SerenityMac

final class PhoneTodayLayoutTests: XCTestCase {
  private let calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Europe/London")!
    return calendar
  }()

  private func date(_ hour: Int, _ minute: Int = 0, day: Int = 16) -> Date {
    calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute))!
  }

  private func item(_ id: String, _ start: Date, minutes: Double = 30, kind: PlanItem.Kind = .calendar, done: Bool = false) -> PlanItem {
    PlanItem(id: id, title: id, start: start, end: start.addingTimeInterval(minutes * 60), kind: kind, isDone: done)
  }

  private func task(_ id: String, done: Bool = false) -> TaskEntity {
    TaskEntity(
      id: id, title: id, description: nil, completed: done, completedAt: nil, priority: .medium,
      dueDate: date(0), projectId: nil, tags: [], createdAt: date(8), updatedAt: date(8),
      subtasks: [], recurring: nil, userId: nil
    )
  }

  func testDaytimeKeepsTheDesignedOrder() {
    let order = PhoneTodayLayout.order(now: date(9, 24), routinesOpen: true, shutdownDue: true, calendar: calendar)
    XCTAssertEqual(order, [.focus, .needsYou, .nextUp, .topThree, .routines, .goals, .shutdown])
  }

  func testEveningPutsOpenRoutinesAndShutdownFirst() {
    let order = PhoneTodayLayout.order(now: date(18, 5), routinesOpen: true, shutdownDue: true, calendar: calendar)
    XCTAssertEqual(order, [.routines, .shutdown, .focus, .needsYou, .nextUp, .topThree, .goals])
  }

  func testEveningLeavesFinishedRoutinesAndADoneShutdownInPlace() {
    let order = PhoneTodayLayout.order(now: date(21), routinesOpen: false, shutdownDue: false, calendar: calendar)
    XCTAssertEqual(order, PhoneTodayLayout.dayOrder)
    let routinesOnly = PhoneTodayLayout.order(now: date(21), routinesOpen: true, shutdownDue: false, calendar: calendar)
    XCTAssertEqual(routinesOnly.first, .routines)
    XCTAssertEqual(routinesOnly.last, .shutdown)
  }

  func testEveningRunsPastMidnightUntilTheRollover() {
    XCTAssertTrue(PhoneTodayLayout.isEvening(date(1, day: 17), calendar: calendar))
    XCTAssertFalse(PhoneTodayLayout.isEvening(date(3, day: 17), calendar: calendar))
    XCTAssertFalse(PhoneTodayLayout.isEvening(date(17, 59), calendar: calendar))
  }

  func testNextUpShowsThreeUpcomingRowsAndSummarisesTheRest() {
    let now = date(9, 24)
    let timed = [
      item("earlier", date(8), done: false),
      item("standup", date(9, 30)),
      item("focus", date(10), minutes: 120, kind: .focus),
      item("design", date(13, 30), minutes: 45),
      item("late", date(16)),
      item("finished", date(11), done: true),
    ]
    let nextUp = PhoneNextUp.make(timed: timed, untimed: [task("invoice"), task("done", done: true)], now: now)
    XCTAssertEqual(nextUp.rows.map(\.id), ["standup", "focus", "design"])
    XCTAssertFalse(nextUp.rows.contains(where: \.isNow))
    XCTAssertEqual(nextUp.later, PhoneNextUp.Later(count: 2, titles: ["late", "invoice"]))
  }

  func testSomethingUnderWayIsMarkedNow() {
    let nextUp = PhoneNextUp.make(timed: [item("focus", date(10), minutes: 120, kind: .focus)], untimed: [], now: date(10, 30))
    XCTAssertEqual(nextUp.rows.first?.isNow, true)
    XCTAssertNil(nextUp.later)
  }

  func testEmptyDayIsEmpty() {
    XCTAssertTrue(PhoneNextUp.make(timed: [], untimed: [], now: date(9)).isEmpty)
  }

  func testRingFillsWithActiveTimeAndIgnoresPauses() {
    let start = date(10)
    var block = FocusBlockEntity(
      id: "b", title: "Sync fixes", start: start, end: start.addingTimeInterval(7200), goalId: nil, taskIds: [],
      status: .running, startedAt: start, finishedAt: nil, loggedMinutes: 0, createdAt: start, updatedAt: start
    )
    XCTAssertEqual(PhoneFocusRing.fraction(for: block, now: start.addingTimeInterval(1800)), 0.25, accuracy: 0.001)
    XCTAssertEqual(PhoneFocusRing.minutesSoFar(block, now: start.addingTimeInterval(1800)), 30)
    XCTAssertEqual(PhoneFocusRing.endDate(for: block, now: start.addingTimeInterval(1800)), start.addingTimeInterval(7200))
    XCTAssertEqual(PhoneFocusRing.fraction(for: block, now: start.addingTimeInterval(9000)), 1)

    block.pausedSeconds = 600
    block.end = start.addingTimeInterval(7800)
    XCTAssertEqual(PhoneFocusRing.fraction(for: block, now: start.addingTimeInterval(2400)), 0.25, accuracy: 0.001)
  }

  func testOpenEndedSessionHasNoEndAndLapsHourly() {
    let start = date(10)
    let block = FocusBlockEntity(
      id: "b", title: "Focus", start: start, end: start, goalId: nil, taskIds: [],
      status: .running, startedAt: start, finishedAt: nil, loggedMinutes: 0, createdAt: start, updatedAt: start,
      isOpenEnded: true
    )
    XCTAssertNil(PhoneFocusRing.endDate(for: block, now: start.addingTimeInterval(60)))
    XCTAssertEqual(PhoneFocusRing.fraction(for: block, now: start.addingTimeInterval(5400)), 0.5, accuracy: 0.001)
  }
}

final class PhoneFocusLiveActivityRuleTests: XCTestCase {
  private let start = Date(timeIntervalSince1970: 1_800_000_000)

  private func block(status: FocusBlockStatus = .running, minutes: Double = 50, openEnded: Bool = false, startedAt: Date? = nil) -> FocusBlockEntity {
    var block = FocusBlockEntity(
      id: "b", title: "Focus", start: start, end: start.addingTimeInterval(minutes * 60), goalId: nil, taskIds: [],
      status: status, startedAt: startedAt ?? start, finishedAt: nil, loggedMinutes: 0, createdAt: start, updatedAt: start,
      isOpenEnded: openEnded
    )
    if status == .planned { block.startedAt = nil }
    return block
  }

  func testShowsOnlyWhileTheSessionIsRunningInsideItsTime() {
    XCTAssertFalse(PhoneFocusLiveActivityRule.shows(nil, now: start))
    XCTAssertFalse(PhoneFocusLiveActivityRule.shows(block(status: .planned), now: start), "Not before it starts")
    XCTAssertTrue(PhoneFocusLiveActivityRule.shows(block(), now: start.addingTimeInterval(60)))
    XCTAssertFalse(PhoneFocusLiveActivityRule.shows(block(), now: start.addingTimeInterval(51 * 60)), "Not after its time is up")
    XCTAssertFalse(PhoneFocusLiveActivityRule.shows(block(status: .done), now: start.addingTimeInterval(60)), "Not after it is finished")
  }

  func testAForgottenSessionComesDownAfterEightHours() {
    let late = start.addingTimeInterval(PhoneFocusLiveActivityRule.maximumAge + 1)
    XCTAssertFalse(PhoneFocusLiveActivityRule.shows(block(openEnded: true), now: late))
    XCTAssertFalse(PhoneFocusLiveActivityRule.shows(block(status: .paused), now: late))
    XCTAssertTrue(PhoneFocusLiveActivityRule.shows(block(openEnded: true), now: start.addingTimeInterval(3 * 3600)))
  }

  func testEndDateIsThePlannedEndForATimedSessionAndTheCapOtherwise() {
    let now = start.addingTimeInterval(600)
    XCTAssertEqual(PhoneFocusLiveActivityRule.endDate(for: block(), now: now), start.addingTimeInterval(50 * 60))
    XCTAssertEqual(PhoneFocusLiveActivityRule.endDate(for: block(openEnded: true), now: now), start.addingTimeInterval(PhoneFocusLiveActivityRule.maximumAge))
    XCTAssertEqual(PhoneFocusLiveActivityRule.endDate(for: block(status: .paused), now: now), start.addingTimeInterval(PhoneFocusLiveActivityRule.maximumAge))
  }
}
