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

  func testMorningRunsFromTheRolloverUntilOnePMOrUntilPlanned() {
    XCTAssertEqual(PhoneTodayLayout.phase(now: date(3), planned: false, calendar: calendar), .morning)
    XCTAssertEqual(PhoneTodayLayout.phase(now: date(12, 59), planned: false, calendar: calendar), .morning)
    XCTAssertEqual(PhoneTodayLayout.phase(now: date(13), planned: false, calendar: calendar), .day)
    XCTAssertEqual(PhoneTodayLayout.phase(now: date(8, 30), planned: true, calendar: calendar), .day)
  }

  func testEveningRunsFromSixUntilTheRolloverWhateverThePlan() {
    XCTAssertEqual(PhoneTodayLayout.phase(now: date(17, 59), planned: true, calendar: calendar), .day)
    XCTAssertEqual(PhoneTodayLayout.phase(now: date(18), planned: false, calendar: calendar), .evening)
    XCTAssertEqual(PhoneTodayLayout.phase(now: date(2, 59, day: 17), planned: false, calendar: calendar), .evening)
    XCTAssertEqual(PhoneTodayLayout.phase(now: date(3, day: 17), planned: false, calendar: calendar), .morning)
  }

  func testStatesFollowTheUsersDay() {
    let hours = DayHours(start: ClockTime(hour: 7, minute: 0), end: ClockTime(hour: 16, minute: 30))
    XCTAssertEqual(PhoneTodayLayout.phase(now: date(5), planned: false, hours: hours, calendar: calendar), .morning, "before the day starts is still morning")
    XCTAssertEqual(PhoneTodayLayout.phase(now: date(10, 59), planned: false, hours: hours, calendar: calendar), .morning)
    XCTAssertEqual(PhoneTodayLayout.phase(now: date(11), planned: false, hours: hours, calendar: calendar), .day)
    XCTAssertEqual(PhoneTodayLayout.phase(now: date(8), planned: true, hours: hours, calendar: calendar), .day)
    XCTAssertEqual(PhoneTodayLayout.phase(now: date(16, 29), planned: true, hours: hours, calendar: calendar), .day)
    XCTAssertEqual(PhoneTodayLayout.phase(now: date(16, 30), planned: false, hours: hours, calendar: calendar), .evening)
    XCTAssertEqual(PhoneTodayLayout.phase(now: date(2, day: 17), planned: false, hours: hours, calendar: calendar), .evening)
  }

  func testFocusOfferFitsTheGapBeforeTheNextThing() {
    XCTAssertEqual(PhoneTodayLayout.focusMinutes(now: date(14, 15), before: date(15)), 40)
    XCTAssertEqual(PhoneTodayLayout.focusMinutes(now: date(14, 47), before: date(15)), nil, "eight free minutes is too short")
    XCTAssertEqual(PhoneTodayLayout.focusMinutes(now: date(8), before: date(15)), 240, "capped at the longest session")
  }

  func testMorningLineCountsWhatIsDueAndTimed() {
    XCTAssertEqual(PhoneTodayLayout.morningLine(dueToday: 5, timed: 0), "Five tasks are due today and none has a time yet.")
    XCTAssertEqual(PhoneTodayLayout.morningLine(dueToday: 3, timed: 1), "Three tasks are due today and one has a time.")
    XCTAssertEqual(PhoneTodayLayout.morningLine(dueToday: 1, timed: 0), "One task is due today and it has no time yet.")
    XCTAssertEqual(PhoneTodayLayout.morningLine(dueToday: 0, timed: 0), "Nothing is due today yet.")
    XCTAssertEqual(PhoneTodayLayout.morningLine(dueToday: 12, timed: 4), "12 tasks are due today and four have a time.")
  }

  func testEveningSnapshotCountsTheRoutineDay() {
    var doneToday = task("a", done: true)
    doneToday.completedAt = date(10)
    var doneYesterday = task("b", done: true)
    doneYesterday.completedAt = date(23, day: 14)
    let focus = FocusBlockEntity(
      id: "f", title: "Focus", start: date(9), end: date(10), goalId: nil, taskIds: [], status: .done,
      startedAt: date(9), finishedAt: date(10, 50), loggedMinutes: 110, createdAt: date(9), updatedAt: date(10, 50)
    )
    let snapshot = PhoneDaySnapshot.make(
      tasks: [doneToday, doneYesterday, task("c")], focusBlocks: [focus], routines: [], now: date(21, 40), calendar: calendar
    )
    XCTAssertEqual(snapshot.tasksDone, 1)
    XCTAssertEqual(snapshot.focusMinutes, 110)
    XCTAssertEqual(snapshot.routinesDue, 0)
    XCTAssertEqual(PhoneDaySnapshot(tasksDone: 0, focusMinutes: 110, routinesDone: 0, routinesDue: 0).focusText, "1h 50m")
    XCTAssertEqual(PhoneDaySnapshot(tasksDone: 0, focusMinutes: 25, routinesDone: 0, routinesDue: 0).focusText, "25m")
  }

  func testExtraRowsSortByUrgencyAndCapAtFour() {
    let rows: [(String, PhoneTodayExtras.Urgency)] = [
      ("pace", .pace), ("inbox", .waiting), ("clash", .clash), ("goal", .behind), ("slack", .waiting), ("review", .ready),
    ]
    let sorted = PhoneTodayExtras.sorted(rows) { $0.1 }.map(\.0)
    XCTAssertEqual(sorted, ["clash", "goal", "inbox", "slack", "review", "pace"])
    let collapsed = PhoneTodayExtras.visible(sorted, expanded: false)
    XCTAssertEqual(collapsed.shown, ["clash", "goal", "inbox", "slack"])
    XCTAssertEqual(collapsed.hidden, 2)
    XCTAssertEqual(PhoneTodayExtras.visible(sorted, expanded: true).hidden, 0)
    XCTAssertEqual(PhoneTodayExtras.visible(Array(sorted.prefix(4)), expanded: false).hidden, 0)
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
