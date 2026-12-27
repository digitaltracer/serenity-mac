import SwiftUI
import XCTest
@testable import SerenityMac

/// The Mac's Today: what the list shows, and what the keys and the add box do.
@MainActor
final class DeskTodayTests: XCTestCase {
  private var state: AppState!
  private var desk: DeskModel!
  private let calendar = Calendar.current
  private var today: Date { calendar.startOfDay(for: Date()) }
  private var noon: Date { calendar.date(bySettingHour: 12, minute: 0, second: 0, of: today)! }

  override func setUp() async throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent("desk-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    state = AppState(
      backendProfileManager: BackendProfileManager(
        defaults: UserDefaults(suiteName: "serenity.desk.\(UUID().uuidString)")!, defaultsKey: "x",
        registry: BackendProfileRegistry(descriptors: BackendProfileRegistry.live.descriptors, validators: [.sqliteLocal: { .available(message: "ok") }])
      ),
      sqliteBackendAdapter: SQLiteBackendAdapter(databaseURL: base.appendingPathComponent("s.sqlite")), serenityCloudAdapter: nil, externalPostgresAdapter: nil
    )
    state.setSection(.home)
    desk = DeskModel()
    desk.add.appState = state
  }

  private func add(_ title: String, _ due: Date?, tags: [String] = []) async -> String {
    let id = UUID().uuidString
    _ = await state.createTask(title: title, priority: .medium, dueDate: due, tags: tags, subtaskTitles: [], id: id)
    return id
  }

  private func settle() async { try? await Task.sleep(for: .milliseconds(150)) }

  // MARK: The list

  func testAMeetingThatIsOverIsDoneAndNeverLate() async {
    let start = DeskClock.date(on: today, hour: 9)
    let tags = [TodayBriefing.calendarTag] + CalendarEventInfo.tags(end: start.addingTimeInterval(1800), otherAttendees: 2)
    let meeting = await add("Stand-up", start, tags: tags), late = await add("Invoice", calendar.date(byAdding: .day, value: -2, to: today))
    let day = DeskDay(state, now: noon)
    XCTAssertEqual(day.done.map(\.id), [meeting])
    XCTAssertEqual(day.flow.stops.map(\.id), [late])
    XCTAssertEqual(DeskWords.late(state.task(late)!.dueDate!), "2 days late")
  }

  func testATaskWithBookedFocusStandsOnceAsItself() async {
    let task = await add("Draft the plan", today)
    _ = await state.bookFocus([(taskId: task, interval: DateInterval(start: DeskClock.date(on: today, hour: 15), duration: 3600))], now: noon)
    let day = DeskDay(state, now: noon)
    XCTAssertEqual(day.flow.stops.map(day.row), [.task(task)])
    XCTAssertEqual(day.flow.stops.first?.start, 15)
  }

  // MARK: Keys

  func testArrowsWalkTheRowsAndSpaceTicks() async {
    let first = await add("One", today), second = await add("Two", today)
    desk.rows = [.task(first), .task(second)]
    XCTAssertTrue(desk.press(DeskPress(key: .down), in: state, isTyping: false))
    XCTAssertEqual(desk.selected, .task(first))
    XCTAssertTrue(desk.press(DeskPress(key: .space), in: state, isTyping: false))
    XCTAssertEqual(desk.selected, .task(second), "the next row takes its place")
    try? await Task.sleep(for: .milliseconds(700))
    XCTAssertEqual(state.task(first)?.completed, true)
    XCTAssertTrue(desk.press(DeskPress(key: .letter("z"), command: true), in: state, isTyping: false))
    await settle()
    XCTAssertEqual(state.task(first)?.completed, false)
  }

  func testTypingKeepsItsKeys() async {
    desk.rows = [.task(await add("One", today))]
    for key in [DeskPress.Key.up, .down, .space, .delete, .enter] { XCTAssertFalse(desk.press(DeskPress(key: key), in: state, isTyping: true)) }
    XCTAssertFalse(desk.press(DeskPress(key: .letter("z"), command: true), in: state, isTyping: true))
  }

  func testEscapeLetsGoOfOneThingAtATime() async {
    let id = await add("One", today)
    desk.show(.task(id))
    desk.menu = DeskMenu(id: "x", content: AnyView(EmptyView()))
    XCTAssertTrue(desk.press(DeskPress(key: .escape), in: state, isTyping: true))
    XCTAssertNil(desk.menu)
    XCTAssertEqual(desk.open, .task(id))
    XCTAssertTrue(desk.press(DeskPress(key: .escape), in: state, isTyping: true))
    XCTAssertNil(desk.open)
    XCTAssertTrue(desk.press(DeskPress(key: .escape), in: state, isTyping: false))
    XCTAssertFalse(desk.press(DeskPress(key: .escape), in: state, isTyping: false))
    // A row left open in Routines counts only there.
    desk.gym.row = "r"
    XCTAssertFalse(desk.press(DeskPress(key: .escape), in: state, isTyping: false))
    state.setSection(.routines)
    XCTAssertTrue(desk.press(DeskPress(key: .escape), in: state, isTyping: false))
    XCTAssertNil(desk.gym.row)
  }

  func testAMeetingCannotBeTickedOrDeletedByKey() async {
    let id = await add("Sync", DeskClock.date(on: today, hour: 15), tags: [TodayBriefing.calendarTag])
    desk.selected = .task(id)
    XCTAssertFalse(desk.press(DeskPress(key: .space), in: state, isTyping: false))
    XCTAssertFalse(desk.press(DeskPress(key: .delete), in: state, isTyping: false))
  }

  // MARK: The add box

  func testWhatIsPickedWinsOverWhatIsTyped() async {
    desk.add.text = "Call the bank tomorrow for 20 min"
    desk.add.chosen.minutes = 45
    desk.add.chosen.day = .on(today)
    _ = await desk.add.add()
    let task = state.tasks.first
    XCTAssertEqual(task?.title, "Call the bank")
    XCTAssertEqual(task?.dueDate, today)
    XCTAssertEqual(task.map(TaskLength.minutes), 45)
    XCTAssertEqual(desk.add.text, "")
    XCTAssertEqual(desk.add.chosen, DeskAddModel.Choice())
  }

  func testSeveralThingsAreOneChange() async {
    desk.add.text = "Call mum at 6, buy milk and oranges, book the dentist tomorrow"
    XCTAssertEqual(desk.add.things.count, 3)
    desk.add.leaveOut(desk.add.things[1].id)
    _ = await desk.add.add()
    XCTAssertEqual(Set(state.tasks.map(\.title)), ["Call mum", "Book the dentist"])
    await state.performUndo()
    XCTAssertTrue(state.tasks.isEmpty)
  }

  func testSentThingsFinishTheirTaskAndPlansDoNot() async {
    let id = await add("Send the invoice to Meera", today)
    desk.add.text = "Sent the invoice to Meera"
    XCTAssertEqual(desk.add.addTitle, "Log")
    _ = await desk.add.add()
    XCTAssertEqual(state.task(id)?.completed, true)
    await state.performUndo()
    XCTAssertEqual(state.task(id)?.completed, false)
    desk.add.text = "Get the budget report done"
    XCTAssertFalse(desk.add.isMany, "a plan stays a task")
  }

  func testTheJournalKeepsTheWordsAsTheyWereTyped() async {
    desk.add.isJournal = true
    desk.add.text = "Paid attention today, at 6 it rained #walk"
    XCTAssertTrue(desk.add.things.isEmpty)
    _ = await desk.add.add()
    XCTAssertEqual(state.journalEntries.first?.content, "Paid attention today, at 6 it rained #walk")
    XCTAssertEqual(state.journalEntries.first?.tags, ["walk"])
    XCTAssertTrue(state.tasks.isEmpty)
  }

  func testAFailedOrEmptyLineAddsNothing() async {
    desk.add.text = "   "
    XCTAssertFalse(desk.add.canAdd)
    desk.add.text = "/slack"
    XCTAssertFalse(desk.add.canAdd)
  }

  // MARK: Changing a task

  func testTagsTheAppWritesAreKeptAndNeverShown() async {
    let id = await add("Scan the letter", today, tags: ["insurance", "length-25", "someday"])
    XCTAssertEqual(AppState.ownWords(state.task(id)!.tags), ["insurance"])
    await state.deskSetTags(id, "home, #letters")
    XCTAssertEqual(state.task(id)?.tags, ["home", "letters", "length-25", "someday"])
  }

  func testATimeOnALateTaskIsToday() async {
    let id = await add("Invoice", calendar.date(byAdding: .day, value: -2, to: today))
    await state.deskSetHour(id, 16)
    XCTAssertEqual(state.task(id)?.dueDate, DeskClock.date(on: today, hour: 16))
    await state.deskMove(id, to: .on(Snooze.tomorrow()))
    XCTAssertEqual(state.task(id)?.dueDate, Snooze.tomorrow(), "a new day has no time yet")
    await state.deskMove(id, to: .someday)
    XCTAssertNil(state.task(id)?.dueDate)
    XCTAssertEqual(state.undoToast?.message, "Invoice is kept for someday")
  }
}
