import XCTest
@testable import SerenityMac

final class TaskLengthTests: XCTestCase {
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

  func testATaskTakesThirtyMinutesAndAMeetingItsOwnTime() {
    XCTAssertEqual(TaskLength.minutes(of: task("Call", due: at(16))), 30)
    XCTAssertEqual(TaskLength.minutes(of: task("Sync", due: at(15), end: at(15, 45))), 45)
    XCTAssertEqual(TaskLength.minutes(of: task("No end", due: at(15), tags: ["google-calendar"])), 60)
  }

  func testAChosenLengthIsAHiddenLabel() {
    let long = task("Draft", due: at(9), tags: ["planning", "length-90"])
    XCTAssertEqual(TaskLength.minutes(of: long), 90)
    XCTAssertEqual(TaskLength.shownTags(long.tags), ["planning"])
    XCTAssertEqual(TaskLength.tags(long.tags, minutes: 45), ["planning", "length-45"])
    XCTAssertEqual(TaskLength.tags(long.tags, minutes: nil), ["planning"])
    XCTAssertEqual(TaskLength.tags([], minutes: 2), ["length-5"])
    XCTAssertEqual(TaskLength.minutes(of: task("Own tag", tags: ["length-of-stay"])), 30)
    XCTAssertEqual(TaskLength.shownTags(["length-of-stay"]), ["length-of-stay"])
    XCTAssertEqual(TaskLength.minutes(of: task("Meeting", due: at(15), tags: ["length-90"], end: at(15, 45))), 45)
    XCTAssertEqual(DayPlanner.busy(on: at(0), tasks: [long], focusBlocks: [], calendar: calendar).first?.interval.duration, 90 * 60)
  }

  func testALengthIsReadFromWhatWasSaid() {
    func read(_ text: String) -> [String] { let r = TaskLength.read(text); return [r.title, r.minutes.map(String.init) ?? "-"] }
    XCTAssertEqual(read("Draft the plan for 90 min"), ["Draft the plan", "90"])
    XCTAssertEqual(read("Write 1.5 hours, quietly"), ["Write , quietly", "90"])
    XCTAssertEqual(read("Run 5 km"), ["Run 5 km", "-"])
    XCTAssertEqual(read("Call the dentist at 4pm"), ["Call the dentist at 4pm", "-"])
    XCTAssertEqual(read("20 min"), ["20 min", "-"])
  }

  func testTheHistorySaysTheLengthInWords() {
    let old = task("Draft", tags: ["planning"]), new = task("Draft", tags: ["planning", "length-90"])
    XCTAssertEqual(TaskActivityRecorder.events(from: old, to: new, projectNames: [:]).map(\.text), ["Length set to 1.5 h"])
  }
}

@MainActor
final class TaskLengthStorageTests: XCTestCase {
  private var folder: URL!
  private var suite = ""

  override func tearDown() async throws {
    if let folder { try? FileManager.default.removeItem(at: folder) }
    UserDefaults.standard.removePersistentDomain(forName: suite)
  }

  private func makeState() throws -> AppState {
    folder = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true).appendingPathComponent("serenity-undo-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    suite = "serenity.undo.\(UUID().uuidString)"
    return AppState(
      backendProfileManager: BackendProfileManager(
        defaults: UserDefaults(suiteName: suite)!, defaultsKey: "undo.backend",
        registry: BackendProfileRegistry(descriptors: BackendProfileRegistry.live.descriptors, validators: [.sqliteLocal: { .available(message: "ok") }])
      ),
      sqliteBackendAdapter: SQLiteBackendAdapter(databaseURL: folder.appendingPathComponent("serenity.sqlite")), serenityCloudAdapter: nil, externalPostgresAdapter: nil
    )
  }

  private func task(in state: AppState, _ id: String) -> TaskEntity? { state.tasks.first { $0.id == id } }

  func testTheOldEditorKeepsALengthItDoesNotShow() async throws {
    let state = try makeState()
    await state.createTask(title: "Draft", priority: .low, dueDate: nil, tags: ["planning"], subtaskTitles: [], id: "d")
    await state.setTaskLength(id: "d", minutes: 90)
    var draft = TaskEditorDraft(task: try XCTUnwrap(task(in: state, "d")))
    XCTAssertEqual(draft.tags, ["planning"])
    XCTAssertFalse(draft.isDirty)
    draft.tags = ["work"]
    XCTAssertEqual(draft.savedTags, ["work", "length-90"])
    await state.setTaskLength(id: "d", minutes: nil)
    XCTAssertEqual(task(in: state, "d")?.tags, ["planning"])
  }
}
