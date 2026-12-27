import XCTest
@testable import SerenityMac

/// How the Tasks page sorts tasks, and how Plan lays out a week.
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

  // MARK: The week

  private func week(_ tasks: [TaskEntity], _ number: Int = 0) -> DeskWeekShape {
    let flow = DayFlow.make(DayShape.make(tasks: tasks, now: now, calendar: calendar))
    return DeskWeekShape.make(week: number, today: flow, tasks: tasks, focusBlocks: [], routines: { _ in [] }, hours: .standard, nextID: flow.next?.id, now: now, calendar: calendar)
  }

  func testTheWeekShowsHoursAndWhatHasNone() {
    let week = week([task("a", at(0)), meeting("m", at(1, 10), 60), task("t", at(1, 14)), task("l", at(1)), task("n", nil)])
    XCTAssertEqual(week.days.map(\.offset), Array(0..<7))
    XCTAssertEqual(week.days[0].blocks.map(\.look), [.next])
    XCTAssertEqual(week.days[0].blocks.first?.start, 13)
    XCTAssertEqual(week.days[1].blocks.map(\.id), ["m", "t"])
    XCTAssertEqual(week.days[1].blocks.map(\.look), [.set, .task])
    XCTAssertEqual(week.days[1].loose.map(\.id), ["l"])
    XCTAssertEqual(week.days[1].minutes, 120)
    XCTAssertEqual(week.noDay.map(\.id), ["n"])
  }

  func testAWeekGoneByShowsWhatWasDone() {
    let week = week([task("done", at(-3), done: at(-3, 11)), task("missed", at(-3)), meeting("m", at(-2, 10), 60)], -1)
    XCTAssertEqual(week.days.flatMap(\.blocks).map(\.id).sorted(), ["done", "m"])
    XCTAssertTrue(week.days.flatMap(\.blocks).allSatisfy { $0.look == .done })
    XCTAssertTrue(week.places.isEmpty, "nothing is planned into the past")
  }

  func testThingsAtTheSameTimeStandSideBySide() throws {
    let blocks = week([meeting("a", at(1, 10), 60), meeting("b", at(1, 10.5), 60), meeting("c", at(1, 11), 30), meeting("d", at(1, 15), 30)]).days[1].blocks
    let lanes = Dictionary(uniqueKeysWithValues: blocks.map { ($0.id, [$0.lane, $0.lanes]) })
    XCTAssertEqual(lanes, ["a": [0, 2], "b": [1, 2], "c": [0, 2], "d": [0, 1]])
    XCTAssertEqual(try XCTUnwrap(blocks.first { $0.id == "a" }).room, 11, "a short name may grow until the next one in its lane")
  }

  func testFittingInKeepsToWorkingDaysAndHoursAndFreeTime() {
    let tasks = [meeting("m", at(1, 9), 480)] + (0..<4).map { task("n\($0)", nil, minutes: 120) }
    let week = week(tasks)
    XCTAssertEqual(week.places.count, 4)
    for place in week.places {
      let day = calendar.date(byAdding: .day, value: place.offset, to: at(0))!
      XCTAssertFalse(calendar.isDateInWeekend(day))
      XCTAssertGreaterThan(place.offset, 0, "today is already planned")
      XCTAssertGreaterThanOrEqual(place.hour, 9)
      XCTAssertLessThanOrEqual(place.hour + 2, 18)
      XCTAssertNotEqual(place.offset, 1, "a day with eight hours of meetings has no room for two more")
    }
    XCTAssertEqual(Set(week.places.map(\.offset)), [2, 3, 4], "the emptiest day first")
    XCTAssertTrue(self.week([task("long", nil, minutes: 600)]).places.isEmpty, "what fits nowhere is left alone")
  }

  func testTheDayGrowsForWhatIsEarlyOrLate() {
    XCTAssertEqual(week([]).hours, 7.5...21.5)
    XCTAssertEqual(week([meeting("early", at(1, 5.5), 30), meeting("late", at(2, 22), 90)]).hours, 5...24)
  }
}
