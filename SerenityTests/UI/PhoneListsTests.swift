import Foundation
import XCTest
@testable import SerenityMac

final class PhoneListsTests: XCTestCase {
  private let calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    calendar.firstWeekday = 2
    return calendar
  }()

  private func date(_ day: Int, _ hour: Int = 12) -> Date {
    calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour))!
  }

  private func task(_ id: String, due: Date?, done: Bool = false, completedAt: Date? = nil, tags: [String] = [], created: Date? = nil) -> TaskEntity {
    TaskEntity(
      id: id, title: id, description: nil, completed: done, completedAt: completedAt, priority: .medium,
      dueDate: due, projectId: nil, tags: tags, createdAt: created ?? date(1), updatedAt: date(1),
      subtasks: [], recurring: nil, userId: nil
    )
  }

  func testListsSplitTasksTheWayActionHubDoes() {
    let now = date(16, 9)
    let tasks = [
      task("inbox-old", due: nil, created: date(10)),
      task("inbox-new", due: nil, created: date(15)),
      task("someday", due: nil, tags: [AppState.somedayTag]),
      task("overdue", due: date(14, 0)),
      task("today", due: date(16, 0)),
      task("ticked", due: date(16, 0), done: true, completedAt: date(16, 8)),
      task("old-done", due: date(12, 0), done: true, completedAt: date(12, 9)),
      task("tomorrow", due: date(17, 0)),
      task("next-week", due: date(23, 0)),
      task("snoozed", due: nil, tags: [Snooze.tag(until: date(20), calendar: calendar)]),
    ]
    XCTAssertEqual(PhoneTaskList.inbox.tasks(from: tasks, now: now, calendar: calendar).map(\.id), ["inbox-new", "inbox-old"])
    XCTAssertEqual(PhoneTaskList.today.tasks(from: tasks, now: now, calendar: calendar).map(\.id), ["overdue", "today", "ticked"])
    XCTAssertEqual(PhoneTaskList.upcoming.tasks(from: tasks, now: now, calendar: calendar).map(\.id), ["tomorrow", "next-week"])
    XCTAssertEqual(PhoneTaskList.someday.tasks(from: tasks, now: now, calendar: calendar).map(\.id), ["someday"])
    XCTAssertTrue(PhoneTaskList.projects.tasks(from: tasks, now: now, calendar: calendar).isEmpty)
  }

  func testNextWeekIsNeverTomorrow() {
    // 2026-11-28 is a Saturday, 11-29 a Sunday, 11-30 a Monday.
    let december7 = calendar.date(from: DateComponents(year: 2026, month: 12, day: 7))!
    XCTAssertEqual(PhoneTaskList.nextWeek(after: date(29, 9), calendar: calendar), december7)
    XCTAssertEqual(PhoneTaskList.nextWeek(after: date(28, 9), calendar: calendar), date(30, 0))
    XCTAssertEqual(PhoneTaskList.nextWeek(after: date(30, 9), calendar: calendar), december7)
  }

  func testUpcomingGroupsByDay() {
    let tasks = [task("b", due: date(18, 9)), task("a", due: date(17, 0)), task("c", due: date(18, 15))]
    let groups = PhoneTaskList.groupedByDay(tasks, calendar: calendar)
    XCTAssertEqual(groups.map(\.day), [date(17, 0), date(18, 0)])
    XCTAssertEqual(groups[1].tasks.map(\.id).sorted(), ["b", "c"])
  }

  private func runGoal(checkIns: [GoalCheckIn]) -> GoalEntity {
    var config = GoalConfig(targetCount: 60, projectId: nil, priority: nil, streakDays: nil, targetRate: nil, timeframe: .monthly, kind: .target, source: .manual)
    config.unit = "km"
    config.checkIns = checkIns
    return GoalEntity(
      id: "run", title: "Run 60 km in November", description: nil, type: .weeklyTasks, config: config,
      progress: GoalProgress(current: 0, target: 60, percentage: 0, isCompleted: false, periodStart: date(1), periodEnd: date(30)),
      status: .active, priority: .medium, reminders: [], createdAt: date(1, 0), updatedAt: date(1, 0), userId: nil
    )
  }

  func testAfterLineShowsTheTotalAndPaceOnceTheAmountIsAdded() {
    let now = date(16, 12)
    let goal = runGoal(checkIns: [GoalCheckIn(date: date(10), amount: 20, note: nil)])
    let before = GoalReports.report(for: goal, inputs: GoalProgressInputs(), now: now, calendar: calendar)
    let line = GoalLogPreview.afterLine(goal: goal, amount: 15, inputs: GoalProgressInputs(), now: now, calendar: calendar)
    XCTAssertTrue(line.hasPrefix("35 km · "), line)
    XCTAssertNotEqual(line, "\(GoalReport.format(before.current)) km · \(before.statusLabel.lowercased())")
    XCTAssertEqual(goal.config.checkIns?.count, 1, "The preview never touches the goal")
  }

  func testStepFollowsTheSizeOfTheUsualAmounts() {
    let now = date(16)
    let small = GoalReports.report(for: runGoal(checkIns: [
      GoalCheckIn(date: date(10), amount: 3, note: nil), GoalCheckIn(date: date(12), amount: 5, note: nil),
    ]), inputs: GoalProgressInputs(), now: now, calendar: calendar)
    XCTAssertEqual(GoalLogPreview.step(for: small), 1)
    let tiny = GoalReports.report(for: runGoal(checkIns: [
      GoalCheckIn(date: date(10), amount: 1, note: nil), GoalCheckIn(date: date(12), amount: 1.5, note: nil),
    ]), inputs: GoalProgressInputs(), now: now, calendar: calendar)
    XCTAssertEqual(GoalLogPreview.step(for: tiny), 0.5)
  }
}
