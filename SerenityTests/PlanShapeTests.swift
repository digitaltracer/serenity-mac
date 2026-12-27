import XCTest
@testable import SerenityMac

final class PlanShapeTests: XCTestCase {
  private let calendar: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "Asia/Kolkata")!
    return c
  }()

  /// 27 December 2026 is a Sunday. Days past 31 run into January.
  private func at(_ hour: Int, _ minute: Int = 0, day: Int = 27) -> Date {
    calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
  }

  private func task(_ id: String, due: Date?, minutes: Int? = nil, tags: [String] = [], done: Date? = nil) -> TaskEntity {
    TaskEntity(id: id, title: id, description: nil, completed: done != nil, completedAt: done, priority: .medium, dueDate: due, projectId: nil, tags: TaskLength.tags(tags, minutes: minutes), createdAt: at(8), updatedAt: at(8), subtasks: [], recurring: nil, userId: nil)
  }

  private func plan(_ tasks: [TaskEntity], routines: [RoutineSummary] = []) -> PlanShape {
    PlanShape.make(tasks: tasks, routines: routines, now: at(13, 20), calendar: calendar)
  }

  private func gym(_ schedule: RoutineSchedule) -> RoutineSummary {
    let routine = RoutineEntity(id: "gym", title: "Gym", schedule: schedule, timeOfDay: .evening, archived: false, createdAt: at(8, day: 1), updatedAt: at(8, day: 1), kind: .workout)
    return RoutineStreaks.summary(for: routine, checks: [:], now: at(13, 20), calendar: calendar)
  }

  func testEachThingStandsOnItsOwnDay() {
    let plan = plan([
      task("late", due: at(0, day: 25), minutes: 10), task("today", due: at(0), minutes: 20), task("done", due: at(0), done: at(10)),
      task("tomorrow", due: at(9, day: 28), minutes: 45), task("saturday", due: at(0, day: 33), minutes: 60), task("next sunday", due: at(0, day: 34)), task("no day", due: nil),
    ])
    XCTAssertEqual(plan.days.map(\.offset), Array(0..<7))
    XCTAssertEqual(Set(plan.days[0].entries.map(\.id)), ["late", "today"])
    XCTAssertEqual(plan.days[0].done.map(\.id), ["done"])
    XCTAssertEqual(plan.days[0].minutes, 30)
    XCTAssertEqual(plan.days[1].entries.map(\.id), ["tomorrow"])
    XCTAssertEqual(plan.days[1].start, 9)
    XCTAssertFalse(plan.days[1].entries[0].isLate)
    XCTAssertEqual(plan.days[6].entries.map(\.id), ["saturday"])
    XCTAssertTrue(plan.days[3].entries.isEmpty)
  }

  func testOnADayAheadLooseThingsComeBeforeThoseWithATime() {
    let plan = plan([task("ten", due: at(10, day: 28)), task("long", due: at(0, day: 28), minutes: 200), task("nine", due: at(9, day: 28))])
    XCTAssertEqual(plan.days[1].entries.map(\.id), ["long", "nine", "ten"])
  }

  func testAThingHiddenUntilLaterIsNotOnTheDaysBefore() {
    let plan = plan([task("hidden", due: at(0, day: 28), tags: ["snoozed-2026-12-29"])])
    XCTAssertTrue(plan.days[1].entries.isEmpty)
  }

  func testOnlyAWorkoutWithItsOwnDaysIsOnDaysAhead() {
    XCTAssertEqual(plan([], routines: [gym(.weekdays([2, 4]))]).days.map { $0.entries.count }, [0, 1, 0, 1, 0, 0, 0])
    XCTAssertEqual(plan([], routines: [gym(.timesPerWeek(3))]).days.map { $0.entries.count }, [1, 0, 0, 0, 0, 0, 0])
  }

  func testTheFullestDayIsTheHighestHill() {
    let plan = plan([task("a", due: at(0, day: 28), minutes: 300), task("b", due: at(0, day: 30), minutes: 100)]), hill = plan.hill
    XCTAssertGreaterThan(hill(PlanShape.u(day: 1)), hill(PlanShape.u(day: 3)))
    XCTAssertGreaterThan(hill(PlanShape.u(day: 3)), hill(PlanShape.u(day: 5)))
    XCTAssertEqual(hill(PlanShape.u(day: 5)), 0.07, accuracy: 0.01)
    XCTAssertEqual((0..<7).map { PlanShape.day(at: PlanShape.u(day: $0)) }, Array(0..<7))
    XCTAssertEqual(PlanShape.day(at: 1), 6)
  }
}
