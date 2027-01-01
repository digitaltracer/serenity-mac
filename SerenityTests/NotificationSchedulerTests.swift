import XCTest
@testable import SerenityMac

private actor FakeNotificationCenter: NotificationCenterAdapter {
  private(set) var scheduled: [String: NotifiableOccurrence] = [:]
  private(set) var cancelledCalls: [[String]] = []
  private(set) var posted: [String] = []

  init(preloaded: [NotifiableOccurrence] = []) {
    for occurrence in preloaded {
      scheduled[occurrence.id] = occurrence
    }
  }

  func pendingIdentifiers() async -> Set<String> {
    Set(scheduled.keys)
  }

  func schedule(_ occurrence: NotifiableOccurrence) async {
    scheduled[occurrence.id] = occurrence
  }

  func cancel(identifiers: [String]) async {
    cancelledCalls.append(identifiers.sorted())
    for identifier in identifiers {
      scheduled.removeValue(forKey: identifier)
    }
  }

  func postNow(id: String, title: String, body: String?) async {
    posted.append(id)
  }
}

final class NotificationSchedulerTests: XCTestCase {
  private func occurrence(_ id: String, inHours hours: Int = 5) -> NotifiableOccurrence {
    NotifiableOccurrence(
      id: id,
      fireDate: Calendar.current.date(byAdding: .hour, value: hours, to: Date()) ?? Date(),
      title: id,
      body: nil
    )
  }

  func testReconcileSchedulesNewOccurrences() async {
    let center = FakeNotificationCenter()
    let scheduler = NotificationScheduler(center: center)

    let result = await scheduler.reconcile([occurrence("task:a"), occurrence("task:b")])

    XCTAssertEqual(result.added, ["task:a", "task:b"])
    let pending = await center.pendingIdentifiers()
    XCTAssertEqual(pending, ["task:a", "task:b"])
  }

  func testReconcileCancelsWhatIsNoLongerDesired() async {
    let center = FakeNotificationCenter(preloaded: [occurrence("task:gone"), occurrence("task:stays")])
    let scheduler = NotificationScheduler(center: center)

    let result = await scheduler.reconcile([occurrence("task:stays")])

    XCTAssertEqual(result.cancelled, ["task:gone"])
    XCTAssertEqual(result.unchanged, ["task:stays"])
    let pending = await center.pendingIdentifiers()
    XCTAssertEqual(pending, ["task:stays"])
  }

  func testReconcileLeavesUnchangedOccurrencesAlone() async {
    let center = FakeNotificationCenter(preloaded: [occurrence("task:a")])
    let scheduler = NotificationScheduler(center: center)

    let result = await scheduler.reconcile([occurrence("task:a")])

    XCTAssertEqual(result.added, [])
    XCTAssertEqual(result.cancelled, [])
    XCTAssertEqual(result.unchanged, ["task:a"])
    let cancelled = await center.cancelledCalls
    XCTAssertTrue(cancelled.isEmpty, "an unchanged occurrence must not be torn down and rebuilt")
  }

  func testReconcileIsIdempotent() async {
    let center = FakeNotificationCenter()
    let scheduler = NotificationScheduler(center: center)
    let desired = [occurrence("task:a"), occurrence("task:b")]

    _ = await scheduler.reconcile(desired)
    let second = await scheduler.reconcile(desired)

    XCTAssertEqual(second.added, [])
    XCTAssertEqual(second.cancelled, [])
    XCTAssertEqual(second.unchanged, ["task:a", "task:b"])
  }

  func testPastOccurrencesAreNeverScheduled() async {
    let center = FakeNotificationCenter()
    let scheduler = NotificationScheduler(center: center)

    let result = await scheduler.reconcile([occurrence("task:late", inHours: -3)])

    XCTAssertEqual(result.added, [])
    let pending = await center.pendingIdentifiers()
    XCTAssertTrue(pending.isEmpty)
  }
}

final class TaskNotificationPlanTests: XCTestCase {
  private let calendar = Calendar.current

  private func task(id: String, dueDate: Date?, completed: Bool = false, title: String = "Task", tags: [String] = []) -> TaskEntity {
    TaskEntity(
      id: id,
      title: title,
      description: nil,
      completed: completed,
      completedAt: nil,
      priority: .medium,
      dueDate: dueDate,
      projectId: nil,
      tags: tags,
      createdAt: Date(),
      updatedAt: Date(),
      subtasks: [],
      recurring: nil,
      userId: nil
    )
  }

  func testCompletedAndUndatedTasksProduceNoOccurrence() {
    let occurrences = TaskNotificationPlan.occurrences(
      for: [
        task(id: "undated", dueDate: nil),
        task(id: "done", dueDate: Date().addingTimeInterval(3600), completed: true),
      ],
      calendar: calendar
    )

    XCTAssertTrue(occurrences.isEmpty)
  }

  func testDateOnlyDueDateFiresAtTheDefaultHourNotMidnight() throws {
    let midnight = calendar.startOfDay(for: calendar.date(byAdding: .day, value: 2, to: Date())!)

    let occurrence = try XCTUnwrap(
      TaskNotificationPlan.occurrences(for: [task(id: "a", dueDate: midnight)], defaultHour: 9, calendar: calendar).first
    )

    XCTAssertEqual(calendar.component(.hour, from: occurrence.fireDate), 9)
    XCTAssertEqual(occurrence.body, "Due today")
  }

  func testExplicitTimeIsPreserved() throws {
    let due = calendar.date(bySettingHour: 15, minute: 30, second: 0, of: calendar.date(byAdding: .day, value: 1, to: Date())!)!

    let occurrence = try XCTUnwrap(
      TaskNotificationPlan.occurrences(for: [task(id: "a", dueDate: due)], calendar: calendar).first
    )

    XCTAssertEqual(calendar.component(.hour, from: occurrence.fireDate), 15)
    XCTAssertEqual(calendar.component(.minute, from: occurrence.fireDate), 30)
  }

  func testLeadTimeShiftsTheFireDateEarlier() throws {
    let due = calendar.date(bySettingHour: 15, minute: 0, second: 0, of: calendar.date(byAdding: .day, value: 1, to: Date())!)!

    let occurrence = try XCTUnwrap(
      TaskNotificationPlan.occurrences(for: [task(id: "a", dueDate: due)], leadMinutes: 30, calendar: calendar).first
    )

    XCTAssertEqual(calendar.component(.hour, from: occurrence.fireDate), 14)
    XCTAssertEqual(calendar.component(.minute, from: occurrence.fireDate), 30)
  }

  func testIdentifiersAreNamespacedByTask() throws {
    let due = Date().addingTimeInterval(7200)

    let occurrence = try XCTUnwrap(
      TaskNotificationPlan.occurrences(for: [task(id: "abc", dueDate: due)], calendar: calendar).first
    )

    XCTAssertEqual(occurrence.id, "task:abc")
  }

  // MARK: Every day until the deadline

  private func day(_ number: Int, _ hour: Int = 0) -> Date { calendar.date(from: DateComponents(year: 2030, month: 1, day: number, hour: hour))! }

  func testADeadlineRemindsEveryDayUpToItsLastDay() {
    let haircut = task(id: "h", dueDate: day(20), tags: [DailyReminder.tag])
    let plan = TaskNotificationPlan.occurrences(for: [haircut], calendar: calendar)

    XCTAssertEqual(plan.map(\.fireDate).sorted(), (6...20).map { day($0, 9) }, "never earlier than two weeks before")
    XCTAssertEqual(Set(plan.map(\.id)).count, 15)
    let body = Dictionary(uniqueKeysWithValues: plan.map { ($0.fireDate, $0.body ?? "") })
    XCTAssertTrue(body[day(15, 9)]!.hasPrefix("5 days left"))
    XCTAssertEqual(body[day(19, 9)], "Tomorrow is the last day")
    XCTAssertEqual(body[day(20, 9)], "Today is the last day")
  }

  func testOnlyTheLastDayHasNoTomorrowButton() {
    let plan = TaskNotificationPlan.occurrences(for: [task(id: "h", dueDate: day(20, 17), tags: [DailyReminder.tag])], calendar: calendar)
    XCTAssertEqual(plan.filter { $0.category == NudgePlan.Category.daily }.count, 14)
    XCTAssertEqual(plan.filter { $0.category == NudgePlan.Category.lastDay }.map(\.fireDate), [day(20, 17)], "the time that was said is kept on the day itself")
    XCTAssertEqual(DailyReminder.category(for: task(id: "p", dueDate: day(20)), on: day(19)), NudgePlan.Category.task)
  }

  func testADoneDeadlineIsQuiet() {
    XCTAssertTrue(TaskNotificationPlan.occurrences(for: [task(id: "h", dueDate: day(20), completed: true, tags: [DailyReminder.tag])], calendar: calendar).isEmpty)
  }

  func testTheWordsSayWhenTheRemindersRun() {
    func words(_ last: Int) -> String? { DailyReminder.words(until: day(last), now: day(1, 15), calendar: calendar) }
    XCTAssertNil(words(1))
    XCTAssertEqual(words(2), "Every day until tomorrow")
    XCTAssertTrue(words(15)!.hasPrefix("Every day until "))
    XCTAssertTrue(words(30)!.hasPrefix("Every day from "))
  }
}
