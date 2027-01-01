import XCTest
@testable import SerenityMac

final class TaskDraftTests: XCTestCase {
  private let calendar: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "Asia/Kolkata")!
    return c
  }()

  private func at(_ hour: Int, _ minute: Int = 0, day: Int = 27) -> Date {
    calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
  }

  private var task: TaskEntity {
    TaskEntity(id: "t", title: "Write back", description: "Claim number", completed: false, completedAt: nil, priority: .high, dueDate: at(9, 30), projectId: "home", tags: ["flat", "top-2026-12-27", "length-25", "google-event-1"], createdAt: at(8), updatedAt: at(8), subtasks: [TaskSubtask(id: "1", title: "Scan", completed: true, order: 0)], recurring: TaskRecurringPattern(type: .custom, interval: 10, endDate: at(0, day: 31)), userId: nil)
  }

  func testDailyRemindersAreKeptHiddenAndCanBeTurnedOff() {
    var daily = task
    daily.tags.append(DailyReminder.tag)
    var draft = TaskDraft(task: daily, calendar: calendar)
    XCTAssertEqual(draft.remindsDaily, true)
    XCTAssertEqual(draft.tags, "flat")
    draft.title = "Write back soon"
    draft.apply(to: &daily, calendar: calendar)
    XCTAssertTrue(DailyReminder.isOn(daily))
    draft.remindsDaily = false
    draft.apply(to: &daily, calendar: calendar)
    XCTAssertFalse(DailyReminder.isOn(daily))
    XCTAssertNil(TaskDraft(task: task, calendar: calendar).remindsDaily)
  }

  private func applied(_ change: (inout TaskDraft) -> Void) -> TaskEntity {
    var draft = TaskDraft(task: task, calendar: calendar), result = task
    change(&draft)
    draft.apply(to: &result, calendar: calendar)
    return result
  }

  func testNothingChangedLeavesTheTaskAsItWas() {
    var same = applied { _ in }
    XCTAssertEqual(Set(same.tags), Set(task.tags))
    same.tags = task.tags
    XCTAssertEqual(same, task)
  }

  func testTheAppsOwnTagsAreNeverShownAndNeverLost() {
    XCTAssertEqual(TaskDraft(task: task, calendar: calendar).tags, "flat")
    XCTAssertEqual(Set(applied { $0.tags = " #kitchen, flat ,flat, length-90" }.tags), ["kitchen", "flat", "top-2026-12-27", "google-event-1", "length-25"])
  }

  func testAnotherDayKeepsTheTimeAndNoDayTakesItAway() {
    XCTAssertEqual(applied { $0.move(to: at(0, day: 29), calendar: calendar) }.dueDate, at(9, 30, day: 29))
    XCTAssertNil(applied { $0.move(to: nil, calendar: calendar) }.dueDate)
    XCTAssertEqual(applied { $0.set(time: nil, calendar: calendar) }.dueDate, at(0))
    XCTAssertEqual(applied { draft in
      draft.move(to: nil, calendar: calendar)
      draft.set(time: 780, now: at(13), calendar: calendar)
    }.dueDate, at(13))
  }

  func testSomedayIsKeptAsItsTag() {
    let someday = applied { draft in
      draft.move(to: nil, calendar: calendar)
      draft.isSomeday = true
    }
    XCTAssertTrue(someday.tags.contains(AppState.somedayTag))
    var draft = TaskDraft(task: someday, calendar: calendar), back = someday
    XCTAssertTrue(draft.isSomeday)
    draft.move(to: at(0), calendar: calendar)
    draft.apply(to: &back, calendar: calendar)
    XCTAssertFalse(back.tags.contains(AppState.somedayTag))
  }

  func testRepeats() {
    XCTAssertEqual(applied { $0.repeats = .weekdays; $0.until = nil }.recurring, TaskRecurringPattern(type: .daily, interval: 1, endDate: nil, weekdaysOnly: true))
    XCTAssertEqual(applied { $0.everyDays = 4 }.recurring, TaskRecurringPattern(type: .custom, interval: 4, endDate: at(0, day: 31)))
    XCTAssertNil(applied { $0.repeats = .never }.recurring)
    var weekdays = task
    weekdays.recurring = TaskRecurringPattern(type: .daily, interval: 1, endDate: nil, weekdaysOnly: true)
    XCTAssertEqual(TaskDraft(task: weekdays, calendar: calendar).repeats, .weekdays)
  }

  func testLengthAndSteps() {
    let result = applied { draft in
      draft.minutes = nil
      draft.addStep("  Pick five photos ")
      draft.addStep("   ")
      draft.steps[0].title = " "
    }
    XCTAssertNil(TaskLength.chosenMinutes(in: result.tags))
    XCTAssertEqual(result.subtasks.map(\.title), ["Pick five photos"])
    XCTAssertEqual(result.subtasks.map(\.order), [0])
  }
}
