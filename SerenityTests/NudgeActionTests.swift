import XCTest
@testable import SerenityMac

/// What the buttons on a nudge do once pressed, against a real local database.
@MainActor
final class NudgeActionTests: XCTestCase {
  private var baseURL: URL!
  private var suiteName: String!

  override func setUp() async throws {
    baseURL = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
      .appendingPathComponent("serenity-nudge-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: baseURL, withIntermediateDirectories: true)
    suiteName = "serenity.nudge.\(UUID().uuidString)"
  }

  override func tearDown() async throws {
    UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName)
    try? FileManager.default.removeItem(at: baseURL)
  }

  private func makeState() async -> AppState {
    let state = AppState(
      backendProfileManager: BackendProfileManager(
        defaults: UserDefaults(suiteName: suiteName)!,
        defaultsKey: "nudge.backend",
        registry: BackendProfileRegistry(
          descriptors: BackendProfileRegistry.live.descriptors,
          validators: [.sqliteLocal: { .available(message: "ok") }]
        )
      ),
      sqliteBackendAdapter: SQLiteBackendAdapter(databaseURL: baseURL.appendingPathComponent("serenity.sqlite")),
      serenityCloudAdapter: nil,
      externalPostgresAdapter: nil
    )
    await state.bootstrapLocalDatabaseIfNeeded()
    return state
  }

  func testMoveAllToTomorrowSkipsWhatWasFinishedAndUndoPutsItBack() async throws {
    let state = await makeState()
    let today = Calendar.current.startOfDay(for: Date())
    _ = await state.createTask(title: "Open", priority: .medium, dueDate: today, tags: [], subtaskTitles: [], id: "open")
    _ = await state.createTask(title: "Finished", priority: .medium, dueDate: today, tags: [], subtaskTitles: [], id: "finished")
    await state.toggleTaskCompletion(id: "finished")

    await state.moveTasksToTomorrow(ids: ["open", "finished"])

    let tomorrow = Snooze.tomorrow(after: Date())
    XCTAssertEqual(state.tasks.first { $0.id == "open" }?.dueDate, tomorrow)
    XCTAssertEqual(state.tasks.first { $0.id == "finished" }?.dueDate, today)
    XCTAssertNotNil(state.undoToast)

    await state.performUndo()
    XCTAssertEqual(state.tasks.first { $0.id == "open" }?.dueDate, today)
  }

  func testBookingFocusLinksTheTaskAndUndoRemovesIt() async throws {
    let state = await makeState()
    _ = await state.createTask(title: "Write the spec", priority: .medium, dueDate: Date(), tags: [], subtaskTitles: [], id: "spec")
    let start = Date().addingTimeInterval(3_600)
    let ids = await state.bookFocus([(taskId: "spec", interval: DateInterval(start: start, duration: 5_400))])

    let block = try XCTUnwrap(state.focusBlocks.first { $0.id == ids.first })
    XCTAssertEqual(block.taskIds, ["spec"])
    XCTAssertEqual(block.status, .planned)
    XCTAssertEqual(block.title, "Write the spec")

    await state.performUndo()
    XCTAssertTrue(state.focusBlocks.isEmpty)
  }

  func testAcceptingASuggestionTwiceMakesOneTaskAndUndoRemovesIt() async throws {
    let state = await makeState()
    let item = Suggestion(id: "github-7-review", source: .github, title: "Review “Fix lead dedupe”", place: "udp-backend · review requested", quote: "Waiting on you.", due: nil, url: "https://github.com/o/r/pull/7", createdAt: Date())

    await state.acceptSuggestion(item)
    await state.acceptSuggestion(item)

    XCTAssertEqual(state.tasks.filter { $0.id == item.taskID }.count, 1)
    XCTAssertEqual(state.tasks.first { $0.id == item.taskID }?.tags, ["suggested", "github"])
    await state.performUndo()
    XCTAssertFalse(state.tasks.contains { $0.id == item.taskID })
  }

  func testDroppingASlippingTaskCanBeUndone() async throws {
    let state = await makeState()
    _ = await state.createTask(title: "Update invoice template", priority: .medium, dueDate: Date(), tags: [], subtaskTitles: [], id: "inv")
    let task = try XCTUnwrap(state.tasks.first { $0.id == "inv" })
    await state.dropSlippingTask(SlippingTask(task: task, moves: 3, since: Date()))
    XCTAssertFalse(state.tasks.contains { $0.id == "inv" })
    await state.performUndo()
    XCTAssertTrue(state.tasks.contains { $0.id == "inv" })
  }

  func testMeetingFollowUpTagsWhatIsSavedAndThenClears() async throws {
    let state = await makeState()
    let start = Date().addingTimeInterval(-3_600)
    let event = TaskEntity(
      id: "google-event-abc", title: "Design sync", description: nil, completed: false, completedAt: nil, priority: .medium,
      dueDate: start, projectId: nil, tags: [TodayBriefing.calendarTag, "google-event-abc"] + CalendarEventInfo.tags(end: Date(), otherAttendees: 4),
      createdAt: start, updatedAt: start, subtasks: [], recurring: nil, userId: nil
    )
    state.meetingFollowUp = try XCTUnwrap(MeetingFollowUp(event))

    _ = await state.saveVoiceCaptureItems([VoiceCaptureItem(kind: .task, text: "Send the new alert copy")])

    let saved = try XCTUnwrap(state.tasks.first { $0.title == "Send the new alert copy" })
    XCTAssertTrue(saved.tags.contains("meeting-abc"))
    XCTAssertEqual(saved.description, "From Design sync")
    XCTAssertNil(state.meetingFollowUp)

    _ = await state.saveVoiceCaptureItems([VoiceCaptureItem(kind: .task, text: "Unrelated")])
    XCTAssertFalse(state.tasks.first { $0.title == "Unrelated" }?.tags.contains("meeting-abc") ?? true)
  }
}
