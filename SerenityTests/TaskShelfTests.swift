import XCTest
@testable import SerenityMac

/// How the Tasks page sorts tasks.
final class TaskShelfTests: XCTestCase {
  private var calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
  }()
  /// A Monday, 1 PM.
  private lazy var now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 28, hour: 13))!

  private func at(_ day: Int, _ hour: Double = 0) -> Date { calendar.date(byAdding: .day, value: day, to: calendar.startOfDay(for: now))!.addingTimeInterval(hour * 3600) }

  private func task(_ id: String, _ due: Date?, done: Date? = nil, tags: [String] = [], minutes: Int = 30, project: String? = nil) -> TaskEntity {
    TaskEntity(id: id, title: id, description: nil, completed: done != nil, completedAt: done, priority: .medium, dueDate: due, projectId: project, tags: TaskLength.tags(tags, minutes: minutes), createdAt: at(-9), updatedAt: at(-9), subtasks: [], recurring: nil, userId: nil)
  }

  private func meeting(_ id: String, _ start: Date, _ minutes: Double) -> TaskEntity {
    var meeting = task(id, start)
    meeting.tags = [TodayBriefing.calendarTag] + CalendarEventInfo.tags(end: start.addingTimeInterval(minutes * 60), otherAttendees: 2)
    return meeting
  }

  private func shelf(_ tasks: [TaskEntity], withMeetings: Bool = false, order: [String] = []) -> TaskShelf {
    TaskShelf.make(tasks, withMeetings: withMeetings, today: order, now: now, calendar: calendar)
  }

  func testEveryTaskStandsInOnePlace() {
    let shelf = shelf([task("late", at(-2)), task("today", at(0)), task("friday", at(4, 9)), task("none", nil), task("some", nil, tags: [AppState.somedayTag]), task("done", at(0), done: at(-1, 10)), task("old", nil, done: at(-20, 10))])
    XCTAssertEqual(shelf.late.tasks.map(\.id), ["late"])
    XCTAssertEqual(shelf.days.map(\.kind), [.day(at(0)), .day(at(4))])
    XCTAssertEqual(shelf.noDay.tasks.map(\.id), ["none"])
    XCTAssertEqual(shelf.someday.tasks.map(\.id), ["some"])
    XCTAssertEqual(shelf.recent.map(\.id), ["done"])
    XCTAssertEqual(shelf.earlier.map(\.id), ["old"])
    XCTAssertEqual(shelf.open.map(\.id), ["late", "today", "friday", "none"], "someday is not work ahead")
  }

  func testAHiddenTaskStandsOnTheDayItComesBack() {
    let shelf = shelf([task("hidden", at(-3), tags: [Snooze.tag(until: at(2), calendar: calendar)])])
    XCTAssertTrue(shelf.late.tasks.isEmpty, "hidden is not late")
    XCTAssertEqual(shelf.days.map(\.kind), [.day(at(2))])
  }

  func testMeetingsAreInAProjectUntilTheyAreOver() {
    let tasks = [meeting("over", at(0, 9), 30), meeting("ahead", at(0, 15), 30), meeting("yesterday", at(-1, 9), 30)]
    XCTAssertTrue(shelf(tasks).open.isEmpty)
    XCTAssertEqual(shelf(tasks, withMeetings: true).open.map(\.id), ["ahead"])
    XCTAssertTrue(shelf(tasks, withMeetings: true).late.tasks.isEmpty)
  }

  func testTodayKeepsTheOrderOfTheDayAndOtherDaysGoByTheHour() {
    let shelf = shelf([task("a", at(0)), task("b", at(0)), task("x", at(1)), task("y", at(1, 16)), task("z", at(1, 9))], order: ["b", "a"])
    XCTAssertEqual(shelf.on(at(0)).map(\.id), ["b", "a"])
    XCTAssertEqual(shelf.on(at(1)).map(\.id), ["z", "y", "x"])
  }
}
