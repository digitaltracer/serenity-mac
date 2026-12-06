import XCTest
@testable import SerenityMac

final class SlippingTests: XCTestCase {
  private var calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    calendar.firstWeekday = 2
    return calendar
  }()

  /// Wednesday 9 December 2026.
  private func date(_ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date {
    calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
  }

  private func task(_ id: String, moves: [Date], done: Bool = false, tags: [String] = []) -> TaskEntity {
    var task = TaskEntity(id: id, title: id, description: nil, completed: done, completedAt: nil, priority: .medium, dueDate: date(12, 9), projectId: nil, tags: tags, createdAt: date(11, 1), updatedAt: date(11, 1), subtasks: [], recurring: nil, userId: nil)
    task.activity = moves.enumerated().map { TaskActivityEntry(id: "\(id)-\($0.offset)", kind: .event, text: "Due date set to 9 Dec", createdAt: $0.element) }
    return task
  }

  func testATaskMovedThreeTimesIsSlipping() {
    let tasks = [
      task("Update invoice template", moves: [date(11, 24), date(11, 30), date(12, 4)]),
      task("Moved twice", moves: [date(12, 1), date(12, 2)]),
      task("Done", moves: [date(11, 24), date(11, 25), date(11, 26)], done: true),
      task("Meeting", moves: [date(11, 24), date(11, 25), date(11, 26)], tags: [TodayBriefing.calendarTag]),
      task("Moved four times", moves: [date(11, 20), date(11, 21), date(11, 22), date(11, 23)]),
    ]
    let slipping = Slipping.tasks(tasks)
    XCTAssertEqual(slipping.map(\.id), ["Moved four times", "Update invoice template"])
    XCTAssertEqual(slipping.last?.moves, 3)
    XCTAssertEqual(slipping.last?.since, date(11, 24))
  }

  func testMidWeekIsWednesdayToFriday() {
    XCTAssertFalse(Slipping.isMidWeek(date(12, 8), calendar: calendar))
    XCTAssertTrue(Slipping.isMidWeek(date(12, 9), calendar: calendar))
    XCTAssertTrue(Slipping.isMidWeek(date(12, 11), calendar: calendar))
    XCTAssertFalse(Slipping.isMidWeek(date(12, 12), calendar: calendar))
  }

  func testEveningSlotSkipsWhatIsBooked() {
    let block = FocusBlockEntity(id: "b", title: "b", start: date(12, 9, 19), end: date(12, 9, 20), goalId: nil, taskIds: [], status: .planned, startedAt: nil, finishedAt: nil, loggedMinutes: 0, createdAt: date(12, 1), updatedAt: date(12, 1))
    XCTAssertEqual(Slipping.eveningSlot(on: date(12, 9), now: date(12, 9, 10), tasks: [], focusBlocks: [], calendar: calendar), date(12, 9, 19))
    XCTAssertEqual(Slipping.eveningSlot(on: date(12, 9), now: date(12, 9, 10), tasks: [], focusBlocks: [block], calendar: calendar), date(12, 9, 20))
    XCTAssertNil(Slipping.eveningSlot(on: date(12, 9), now: date(12, 9, 21, 45), tasks: [], focusBlocks: [], calendar: calendar))
  }

  func testAGoalBehindPaceMidWeekOffersACatchUpBlock() throws {
    var config = GoalConfig(targetCount: 20, projectId: nil, priority: nil, streakDays: nil, targetRate: nil, timeframe: .weekly, kind: .outcome, source: .manual)
    config.startDate = date(1, 1)
    config.dueDate = date(12, 31)
    config.checkIns = [GoalCheckIn(date: date(6, 1), amount: 10, note: nil)]
    let goal = GoalEntity(id: "books", title: "Read 20 books this year", description: nil, type: .weeklyTasks, config: config,
                          progress: GoalProgress(current: 10, target: 20, percentage: 0, isCompleted: false, periodStart: date(1, 1), periodEnd: date(12, 31)),
                          status: .active, priority: .medium, reminders: [], createdAt: date(1, 1), updatedAt: date(1, 1), userId: nil)
    let report = GoalReports.report(for: goal, inputs: GoalProgressInputs(), now: date(12, 9, 10), calendar: calendar)
    guard case .behind = report.pace else { return XCTFail("expected behind, got \(report.pace)") }

    let offers = Slipping.catchUps(reports: [report], now: date(12, 9, 10), tasks: [], focusBlocks: [], calendar: calendar)
    let offer = try XCTUnwrap(offers.first)
    XCTAssertEqual(offer.start, date(12, 9, 19))
    XCTAssertTrue(offer.reason.contains("behind an even pace, with 22 days left"), offer.reason)

    XCTAssertTrue(Slipping.catchUps(reports: [report], now: date(12, 8, 10), tasks: [], focusBlocks: [], calendar: calendar).isEmpty, "not on a Tuesday")
    let booked = FocusBlockEntity(id: "f", title: "f", start: date(12, 9, 19), end: date(12, 9, 19, 30), goalId: "books", taskIds: [], status: .planned, startedAt: nil, finishedAt: nil, loggedMinutes: 0, createdAt: date(12, 1), updatedAt: date(12, 1))
    XCTAssertTrue(Slipping.catchUps(reports: [report], now: date(12, 9, 10), tasks: [], focusBlocks: [booked], calendar: calendar).isEmpty, "already booked")
  }

  func testSlippingNudgeOnceAtHalfPastNine() {
    var preferences = NudgePreferences()
    XCTAssertFalse(preferences.slipping)
    preferences.slipping = true
    let context = NudgePlan.Context(now: date(12, 9, 8), preferences: preferences, tasks: [], routines: [], routineChecks: [], journalEntries: [], focusBlocks: [], lastShutdownDay: nil, calendar: calendar, locale: Locale(identifier: "en_US_POSIX"))
    let item = Slipping.tasks([task("Update invoice template", moves: [date(11, 24), date(11, 30), date(12, 4)])])
    let nudge = NudgePlan.slippingNudge(item, firstSeen: ["Update invoice template": date(12, 9, 8)], context)
    XCTAssertEqual(nudge?.title, "Update invoice template keeps moving")
    XCTAssertEqual(nudge?.body, "Moved 3 times since Nov 24. Split it, give it a focus block, or drop it?")
    XCTAssertEqual(nudge?.fireDate, date(12, 9, 9, 30))
    XCTAssertNil(NudgePlan.slippingNudge(item, firstSeen: ["Update invoice template": date(12, 7, 8)], context), "only on the first day")
  }
}
