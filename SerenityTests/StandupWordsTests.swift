import XCTest
@testable import SerenityMac

/// The stand-up put into words on the device.
final class StandupWordsTests: XCTestCase {
  private let calendar = Calendar(identifier: .gregorian)
  /// Monday 28 December 2026, 1 PM.
  private var now: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 28, hour: 13))! }
  private func day(_ offset: Int, _ hour: Int = 9) -> Date { calendar.date(byAdding: .hour, value: offset * 24 + hour - 13, to: now)! }

  private func task(_ id: String, _ title: String, done: Date? = nil, due: Date? = nil, tags: [String] = [], project: String? = nil, activity: [TaskActivityEntry] = [], created: Date? = nil) -> TaskEntity {
    TaskEntity(id: id, title: title, description: nil, completed: done != nil, completedAt: done, priority: .medium, dueDate: due, projectId: project, tags: tags, createdAt: created ?? day(-30), updatedAt: done ?? created ?? day(-30), subtasks: [], recurring: nil, userId: nil, activity: activity)
  }

  private func board(_ tasks: [TaskEntity], saidOn: Date? = nil) -> StandupBoard {
    StandupPlanner.build(tasks: tasks, window: StandupWindow(start: day(-4), end: now, anchor: .lastStandup), recall: nil, now: now, saidOn: saidOn, calendar: calendar)
  }

  private func words(_ board: StandupBoard, _ preset: String = "classic", _ length: StandupLength = .standard, day: Date? = nil, project: (StandupCard) -> String? = { _ in nil }) -> StandupScript? {
    StandupWords.script(board: board, instruction: StandupWriter.presets.first { $0.id == preset }!.instruction, length: length, day: day ?? now, project: project, calendar: calendar)
  }

  func testSaysWhatWasFinishedAndWhatIsNext() {
    let script = words(board([task("a", "Send the year summary to Priya", done: day(-3)), task("b", "Finish the ranking change", done: day(-3, 8)), task("c", "Draft the Q1 plan", due: day(0))]))
    XCTAssertEqual(script?.spoken, "Since Thursday I sent the year summary to Priya and finished the ranking change.\n\nToday I'll draft the Q1 plan.\n\nNothing is in my way.")
  }

  func testATitleWithoutAVerbIsNotBent() {
    XCTAssertNil(StandupWords.verb("Landlord reply"))
    XCTAssertNil(StandupWords.verb("Design review"))
    XCTAssertEqual(StandupWords.verb("Plan the offsite")?.0, StandupWords.Verb(word: "plan", past: "planned", doing: "planning"))
    XCTAssertEqual(StandupWords.verb("Reply to the landlord")?.0.past, "replied")
    XCTAssertEqual(StandupWords.verb("Write the spec")?.0.doing, "writing")
    XCTAssertTrue(words(board([task("a", "Landlord reply", done: day(-1))]))!.spoken.contains("I finished Landlord reply."))
  }

  func testWorkIsSaidBeforeHome() {
    let tasks = [
      task("plants", "Water the plants", done: day(0, 12), project: "home"),
      task("pull", "Review the search change", done: day(-2), tags: ["github"], project: "work"),
      task("plan", "Draft the Q1 plan", done: day(-3), project: "work"),
      task("bill", "Pay the electricity bill", due: day(-2), project: "home"),
      task("spec", "Write the spec", due: day(0), project: "work"),
    ]
    let board = board(tasks)
    XCTAssertEqual(board.sayable(.since).map(\.taskID), ["pull", "plan", "plants"])
    XCTAssertEqual(board.sayable(.today).map(\.taskID), ["spec", "bill"])
    XCTAssertTrue(words(board, "classic", .short)!.spoken.hasPrefix("Since Thursday I reviewed the search change and drafted the Q1 plan, plus 1 more."))
  }

  /// A calendar entry with nobody else in it says nothing about its project.
  func testOnlyMeetingsWithOthersMakeAProjectWork() {
    let shared = StandupPlanner.sharedWork(in: [
      task("m", "Design sync", due: day(1), tags: ["google-calendar", "google-attendees-3"], project: "work"), task("w", "Draft", project: "work"),
      task("d", "Dentist", due: day(1), tags: ["google-calendar", "google-attendees-0"], project: "health"), task("r", "Run", project: "health"),
    ])
    XCTAssertEqual(shared, ["m", "w"])
  }

  func testWhatWasOnlyAddedIsLeftToTheEnd() {
    let added = task("a", "Pay the bill", created: day(0, 10)), done = task("b", "Send the invoice", done: day(-1))
    XCTAssertEqual(board([added, done]).sayable(.since).map(\.taskID), ["b"])
    XCTAssertEqual(board([added, done]).onlyAdded().map(\.taskID), ["a"])
    XCTAssertEqual(board([added]).sayable(.since).map(\.taskID), ["a"])
    XCTAssertTrue(board([added]).onlyAdded().isEmpty)
  }

  func testSaidTomorrowItKnowsTomorrow() {
    let tomorrow = day(1, 11), board = board([task("a", "Send the invoice", due: day(1))], saidOn: tomorrow)
    XCTAssertEqual(board.cards(in: .today).map(\.taskID), ["a"])
    let window = StandupWindow(start: now, end: now, anchor: .sameDay)
    XCTAssertEqual(StandupWords.since(window, day: tomorrow, calendar: calendar), "Since yesterday")
    XCTAssertEqual(StandupWords.since(window, day: now, calendar: calendar), "Since this morning")
  }

  func testAMeetingThatIsOverIsNotLate() {
    XCTAssertTrue(board([task("m", "Hiring sync", due: day(-3), tags: ["google-calendar"])]).cards.isEmpty)
  }

  func testWaitingComesFirstWhenAsked() {
    var board = board([task("c", "Draft the Q1 plan", due: day(0))])
    board.cards.append(StandupCard(id: "x", taskID: nil, column: .blocked, title: "Priya to check the numbers", fact: "", source: .manual))
    XCTAssertTrue(words(board, "blockers-first")!.spoken.hasPrefix("I'm waiting on Priya to check the numbers."))
    XCTAssertEqual(words(board, "terse")?.spoken, "Today: Draft the Q1 plan.\n\nBlocked on: Priya to check the numbers.")
    XCTAssertEqual(words(board, "projects", project: { $0.taskID == nil ? nil : "Search" })?.spoken, "On Search, today I'll draft the Q1 plan.\n\nI'm waiting on Priya to check the numbers.")
  }

  func testNothingToSay() { XCTAssertNil(words(board([]))) }
}
