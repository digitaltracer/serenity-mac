import XCTest
@testable import SerenityMac

final class DayShapeTests: XCTestCase {
  private var calendar: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "Asia/Kolkata")!
    return c
  }()

  private func at(_ hour: Int, _ minute: Int = 0, day: Int = 27) -> Date {
    calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
  }

  private func task(_ title: String, due: Date? = nil, done: Date? = nil, priority: TaskPriority = .low, tags: [String] = [], end: Date? = nil) -> TaskEntity {
    TaskEntity(
      id: title, title: title, description: nil, completed: done != nil, completedAt: done, priority: priority, dueDate: due, projectId: nil,
      tags: tags + (end.map { ["google-calendar", "google-end-\(Int($0.timeIntervalSince1970))"] } ?? []), createdAt: at(8), updatedAt: at(8), subtasks: [], recurring: nil, userId: nil
    )
  }

  private func block(_ title: String, _ start: Date, _ end: Date, tasks: [String] = [], status: FocusBlockStatus = .planned) -> FocusBlockEntity {
    FocusBlockEntity(id: title, title: title, start: start, end: end, goalId: nil, taskIds: tasks, status: status, startedAt: status == .planned ? nil : start, finishedAt: nil, loggedMinutes: 0, createdAt: start, updatedAt: start)
  }

  private func gym(_ time: RoutineTimeOfDay, today: RoutineCheckStatus? = nil) -> RoutineSummary {
    let routine = RoutineEntity(id: "gym", title: "Gym", schedule: .daily, timeOfDay: time, archived: false, createdAt: at(8, day: 1), updatedAt: at(8, day: 1), kind: .workout)
    return RoutineStreaks.summary(for: routine, checks: today.map { ["2026-12-27": $0] } ?? [:], now: at(13, 20), calendar: calendar)
  }

  private func shape(_ tasks: [TaskEntity], blocks: [FocusBlockEntity] = [], routines: [RoutineSummary] = [], top: Set<String> = [], order: TodayOrder? = nil, now: Date? = nil) -> DayShape {
    DayShape.make(tasks: tasks, focusBlocks: blocks, routines: routines, topThree: top, order: order, now: now ?? at(13, 20), calendar: calendar)
  }

  // MARK: What is on the day

  func testAMeetingThatIsOverIsBehindYouAndNeverLate() {
    let day = shape([
      task("Morning stand-up", due: at(11), end: at(11, 20)),
      task("Yesterday's review", due: at(15, day: 26), end: at(16, day: 26)),
      task("Invoice", due: at(0, day: 25)),
    ])
    XCTAssertEqual(day.entries.map(\.id), ["Morning stand-up", "Invoice"])
    XCTAssertTrue(day.entries[0].isDone)
    XCTAssertEqual(day.entries.filter(\.isLate).map(\.id), ["Invoice"])
    XCTAssertEqual(day.open.map(\.id), ["Invoice"])
  }

  func testOtherDaysAndSnoozedTasksStayOut() {
    let day = shape([
      task("Tomorrow", due: at(9, day: 28)), task("No day"), task("Hidden", due: at(0), tags: ["snoozed-2026-12-29"]), task("Done yesterday", due: at(0), done: at(20, day: 26)),
    ])
    XCTAssertTrue(day.entries.isEmpty)
  }

  func testAFinishedTaskWithoutATimeStandsWhereItWasTicked() throws {
    let entry = try XCTUnwrap(shape([task("Notes", due: at(0), done: at(10))]).entries.first)
    XCTAssertEqual(try XCTUnwrap(entry.hour), 9.5, accuracy: 0.001)
    XCTAssertTrue(entry.isDone)
  }

  func testTasksTickedTogetherLieOneAfterAnotherInsteadOfInOneSpike() {
    let day = shape((0..<8).map { task("T\($0)", due: at(0), done: at(13)) })
    XCTAssertEqual(Set(day.entries.compactMap(\.hour)).count, 8)
    XCTAssertEqual(day.entries.compactMap(\.hour).min() ?? 0, 9, accuracy: 0.001)
    XCTAssertLessThan(day.height(at: 12.75), 0.6)
  }

  func testAnAllDayEventHasNoPlaceOnTheHill() {
    let day = shape([task("Holiday", due: at(0), end: at(0, day: 28))])
    XCTAssertEqual(day.open.map(\.id), ["Holiday"])
    XCTAssertEqual(day.height(at: 15), 0.1, accuracy: 0.0001)
    XCTAssertEqual(day.free, .rest(minutes: (22.5 - (13 + 20.0 / 60)) * 60))
  }

  // MARK: Order

  func testWhatFitsComesBeforeTheNextSetTimeThenOneInEachGap() {
    let day = shape([
      task("Sync", due: at(15), end: at(15, 30)), task("Call Mum", due: at(17, 30)),
      task("A", due: at(0)), task("B", due: at(0)), task("C", due: at(0)), task("D", due: at(0)), task("E", due: at(0)), task("F", due: at(0)),
    ])
    XCTAssertEqual(day.open.map(\.id), ["A", "B", "C", "Sync", "D", "Call Mum", "E", "F"])
  }

  func testLateThenTopThreeThenImportantComeFirst() {
    let day = shape([task("Low", due: at(0)), task("High", due: at(0), priority: .high), task("Top", due: at(0)), task("Late", due: at(0, day: 25))], top: ["Top"])
    XCTAssertEqual(day.open.map(\.id), ["Late", "Top", "High", "Low"])
  }

  func testALongTaskDoesNotFitBeforeAMeetingThatIsClose() {
    let day = shape([task("Sync", due: at(14), end: at(15)), task("Draft", due: at(0), tags: ["length-90"]), task("Bill", due: at(0), tags: ["length-5"])])
    XCTAssertEqual(day.open.map(\.id), ["Sync", "Draft", "Bill"])
  }

  func testYourOwnOrderWinsForThatDayOnly() {
    let tasks = [task("Late", due: at(0, day: 25)), task("A", due: at(0)), task("B", due: at(0))]
    XCTAssertEqual(shape(tasks, order: TodayOrder(day: "2026-12-27", ids: ["B", "gone", "A"])).open.map(\.id), ["B", "A", "Late"])
    XCTAssertEqual(shape(tasks, order: TodayOrder(day: "2026-12-26", ids: ["B", "A"])).open.map(\.id), ["Late", "A", "B"])
  }

  // MARK: Time left

  func testTheTimeLeft() {
    let call = task("Call", due: at(15))
    XCTAssertEqual(shape([call]).free.line, "free before Call")
    XCTAssertEqual(shape([call]).free.minutes, 100, accuracy: 0.01)
    XCTAssertEqual(shape([call], now: at(14, 57)).free, .starting("Call", minutes: 30))
    XCTAssertEqual(shape([call], now: at(15, 10)).free.line, "left of Call")
    XCTAssertEqual(shape([call], now: at(15, 10)).free.minutes, 20, accuracy: 0.01)
    XCTAssertEqual(shape([call], now: at(16)).free.line, "free for the rest of the day")
    XCTAssertEqual(shape([], now: at(23)).free, .over)
    XCTAssertEqual(shape([call], now: at(0, 30)).free, .over)
  }

  func testAWorkoutStandsAtItsPartOfTheDayButIsNeverSaidAsATime() {
    let day = shape([], routines: [gym(.evening)])
    XCTAssertEqual(day.entries.first?.hour, 18.5)
    XCTAssertGreaterThan(day.height(at: 18.75), 0.4)
    XCTAssertEqual(day.free.line, "free for the rest of the day")
    XCTAssertTrue(shape([], routines: [gym(.evening, today: .skipped)]).entries.isEmpty)
    XCTAssertLessThan(shape([], routines: [gym(.evening, today: .done)]).entries.first?.hour ?? 99, 13.34)
  }

  // MARK: The hill

  /// The prototype's own day at 1:20 PM, against the heights it draws. It puts untimed things around 3:54 PM; here that follows the clock.
  func testTheHillIsThePrototypes() {
    func e(_ id: String, _ hour: Double?, _ minutes: Double, done: Bool = false) -> DayShape.Entry { .init(id: id, title: id, kind: .task, hour: hour, minutes: minutes, isDone: done) }
    let loose: [Double] = [90, 10, 20, 25, 5, 5, 5, 20, 15]
    let day = DayShape(now: 13.333, dayEnd: 18, entries: [
      e("walk", 7.5, 35, done: true), e("notes", 9.5, 60, done: true), e("stand-up", 11, 20, done: true), e("plants", 12.25, 5, done: true),
      e("sync", 15, 30), e("mum", 17.5, 20), e("legs", 18.5, 50),
    ] + loose.enumerated().map { e("t\($0)", nil, $1) })
    for (hour, height) in [(8.0, 0.344), (10, 0.438), (14, 1.022), (15.25, 1.804), (18, 1.483), (20, 0.477), (22, 0.121)] {
      XCTAssertEqual(day.height(at: hour), height, accuracy: 0.1, "\(hour)")
    }
  }

  func testFinishingSomethingLowersTheHillAndAFocusBlockIsNotCountedTwice() {
    XCTAssertLessThan(shape([task("A", due: at(16), done: at(13))]).height(at: 16.25), shape([task("A", due: at(16))]).height(at: 16.25))
    let block = block("Focus", at(16), at(17), tasks: ["A"])
    XCTAssertEqual(shape([task("A", due: at(0))], blocks: [block]).height(at: 14), shape([], blocks: [block]).height(at: 14), accuracy: 0.0001)
  }

  func testATaskWithItsOwnFocusTimeIsListedOnce() {
    let day = shape([task("A", due: at(0)), task("B", due: at(0))], blocks: [block("Focus", at(16), at(17), tasks: ["A"])])
    XCTAssertEqual(day.open.map(\.id), ["B", "Focus"])
    XCTAssertEqual(day.open.last?.taskID, "A")
  }

  func testAVeryLongListLeavesTheSkyOpen() {
    let many = (0..<60).map { task("T\($0)", due: at(0)) }
    let peak = stride(from: 7.0, through: 22.5, by: 0.1).map { shape(many).height(at: $0) }.max() ?? 0
    XCTAssertLessThanOrEqual(peak, 2.2)
    XCTAssertEqual(shape(many).open.count, 60)
  }

  func testLateInTheEveningWhatIsLeftLiesAheadOfTheSun() {
    let day = shape([task("A", due: at(0)), task("B", due: at(0))], now: at(20))
    XCTAssertGreaterThan(day.height(at: 21.2), day.height(at: 18))
  }
}
