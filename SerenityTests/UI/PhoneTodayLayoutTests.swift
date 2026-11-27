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
