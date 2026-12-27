import XCTest
@testable import SerenityMac

@MainActor
final class UndoTests: XCTestCase {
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

  func testAMovedTaskComesBackWithoutATraceOfTheMove() async throws {
    let state = try makeState()
    await state.createTask(title: "Passport", priority: .high, dueDate: Date(), tags: ["home"], subtaskTitles: ["Form"], id: "p")
    let before = try XCTUnwrap(task(in: state, "p"))
    await state.undoable("Moved to tomorrow", [.task("p")]) { await state.scheduleTask(id: "p", on: Snooze.tomorrow()) }
    XCTAssertEqual(state.undoToast?.message, "Moved to tomorrow")
    XCTAssertNotEqual(task(in: state, "p")?.activity, before.activity)
    await state.performUndo()
    var after = try XCTUnwrap(task(in: state, "p"))
    XCTAssertGreaterThan(after.updatedAt, before.updatedAt, "iCloud keeps the newer version")
    after.updatedAt = before.updatedAt
    XCTAssertEqual(after, before)
  }

  func testUndoingARepeatingTickTakesItsNextOneAway() async throws {
    let state = try makeState()
    await state.createTask(title: "Water the plants", priority: .low, dueDate: Date(), tags: [], subtaskTitles: [], id: "w")
    await state.adjustTask(id: "w") { $0.recurring = TaskRecurringPattern(type: .weekly, interval: 1, endDate: nil) }
    await state.createTask(title: "Water the plants", priority: .low, dueDate: nil, tags: [], subtaskTitles: [], id: "other")
    await state.undoable("Done", [.task("w")]) { await state.toggleTaskCompletion(id: "w") }
    XCTAssertEqual(state.tasks.count, 3)
    await state.performUndo()
    XCTAssertEqual(Set(state.tasks.map(\.id)), ["w", "other"])
    XCTAssertEqual(task(in: state, "w")?.completed, false)
  }

  func testAddedAndDeletedThings() async throws {
    let state = try makeState()
    await state.undoable("Added", [.task("n")]) { await state.createTask(title: "New", priority: .low, dueDate: nil, tags: [], subtaskTitles: [], id: "n") }
    await state.performUndo()
    XCTAssertTrue(state.tasks.isEmpty)

    await state.createGoal(title: "Run", target: 40, type: .weeklyTasks, priority: .medium)
    let goal = try XCTUnwrap(state.goals.first)
    await state.undoable("Removed", [.goal(goal.id)]) { await state.deleteGoal(id: goal.id) }
    XCTAssertTrue(state.goals.isEmpty)
    await state.performUndo()
    XCTAssertEqual(state.goals.map(\.title), ["Run"])

    _ = await state.createJournalEntry(title: "Sunday", content: "Walked round the lake.", mood: .happy, tags: [], id: "j")
    await state.undoable("Removed", [.entry("j")]) { await state.deleteJournalEntry(id: "j") }
    XCTAssertTrue(state.journalEntries.isEmpty)
    await state.performUndo()
    XCTAssertEqual(state.journalEntries.first?.content, "Walked round the lake.")
    XCTAssertEqual(state.journalEntries.first?.mood, .happy)
  }

  func testADeletedRoutineComesBackWithItsTicks() async throws {
    let state = try makeState()
    await state.createRoutine(title: "Walk", schedule: .daily, timeOfDay: .morning)
    let id = try XCTUnwrap(state.routines.first?.id)
    await state.undoable("Done", [.routine(id)]) { await state.toggleRoutineDone(id: id) }
    XCTAssertEqual(state.routineChecks.count, 1)
    await state.undoable("Removed", [.routine(id)]) { await state.deleteRoutine(id: id) }
    XCTAssertTrue(state.routines.isEmpty)
    XCTAssertTrue(state.routineChecks.isEmpty)
    await state.performUndo()
    XCTAssertEqual(state.routines.map(\.title), ["Walk"])
    XCTAssertEqual(state.routineChecks.map(\.status), [.done])

    await state.undoable("Taken back", [.routine(id)]) { await state.toggleRoutineDone(id: id) }
    XCTAssertTrue(state.routineChecks.isEmpty)
    await state.performUndo()
    XCTAssertEqual(state.routineChecks.count, 1)
  }

  func testSeveralThingsAddedAtOnceAreTakenBackAtOnce() async throws {
    let state = try makeState()
    await state.createTask(title: "Reply to the landlord", priority: .low, dueDate: nil, tags: [], subtaskTitles: [], id: "l")
    await state.createRoutine(title: "Walk", schedule: .daily, timeOfDay: .morning)
    let items = [
      VoiceCaptureItem(kind: .task, text: "Call the dentist", dueDate: Date(), hasTime: true, minutes: 20),
      VoiceCaptureItem(kind: .taskDone, text: "Reply to the landlord", taskId: "l"),
      VoiceCaptureItem(kind: .routineDone, text: "", routineId: state.routines.first?.id),
    ]
    await state.undoable("3 things in place", state.undoSubjects(of: items)) { await state.saveVoiceCaptureItems(items) }
    XCTAssertEqual(task(in: state, "l")?.completed, true)
    XCTAssertEqual(TaskLength.minutes(of: try XCTUnwrap(task(in: state, items[0].id))), 20)
    XCTAssertEqual(state.routineChecks.count, 1)
    XCTAssertNil(state.activeToast, "one message, the one with Undo")
    await state.performUndo()
    XCTAssertEqual(state.tasks.map(\.id), ["l"])
    XCTAssertEqual(task(in: state, "l")?.completed, false)
    XCTAssertTrue(state.routineChecks.isEmpty)
  }

  func testNothingChangedMeansNothingToUndo() async throws {
    let state = try makeState()
    await state.undoable("Moved", [.task("missing")]) { await state.scheduleTask(id: "missing", on: Date()) }
    XCTAssertNil(state.undoToast)
  }

  /// Finishing a review deletes, moves and makes things. Undo leaves nothing of it.
  func testAFinishedReviewIsTakenBackWhole() async throws {
    let state = try makeState(), calendar = Calendar.current
    let old = try XCTUnwrap(calendar.date(byAdding: .day, value: -9, to: calendar.startOfDay(for: Date())))
    for (id, title) in [("dropped", "Renew the domain"), ("moved", "Answer the bank"), ("later", "Old idea"), ("done", "Send the lease")] {
      await state.createTask(title: title, priority: .high, dueDate: old, tags: ["home"], subtaskTitles: ["First step"], id: id)
    }
    await state.addTaskComment(taskID: "dropped", text: "The card has expired")
    await state.toggleTaskCompletion(id: "done")
    await state.createGoal(title: "Run", target: 40, type: .weeklyTasks, priority: .medium)
    let goal = try XCTUnwrap(state.goals.first)

    let week = await state.prepareWeeklyReview().weekKey
    let slot = DateInterval(start: Date().addingTimeInterval(86_400), duration: 3600)
    let finding = WeeklyFinding(id: "book", kind: .stuckTask, subjectId: "x", linked: "", title: "Focus was short", body: "", evidenceLabel: "", evidence: [], action: .bookFocus(title: "Write", goalId: nil, slots: [slot]), actionTitle: "Book an hour", score: 1)
    await state.updateWeeklyReview(weekKey: week) { payload in
      payload.carry = ["dropped": .drop, "moved": .monday, "later": .someday, "done": .drop]
      payload.pausedGoalIds = [goal.id]
      payload.findings = [finding]
      payload.picks = [
        .init(id: "finding:book", title: "Book an hour", context: "", effect: "", findingId: "book", taskId: nil),
        ReviewPage.ownPick("Rest on Sunday"),
      ]
    }
    let tasks = state.tasks, review = try XCTUnwrap(state.weeklyReview(forWeek: week))

    await state.finishReview(weekKey: week)
    XCTAssertEqual(state.undoToast?.message, "Review finished")
    XCTAssertNil(task(in: state, "dropped"))
    XCTAssertNotNil(task(in: state, "done"), "a finished task is not deleted")
    XCTAssertNotEqual(task(in: state, "moved")?.dueDate, old)
    XCTAssertEqual(state.tasks.filter { $0.title == "Rest on Sunday" }.count, 1)
    XCTAssertEqual(state.focusBlocks.map(\.title), ["Write"])
    XCTAssertEqual(state.journalEntries.count, 1)
    XCTAssertNotNil(state.goals.first?.config.pausedUntil)
    XCTAssertTrue(state.isWeeklyReviewDone)

    // Unticked while the message still stands: that is not the review's, and stays.
    await state.toggleTaskCompletion(id: "done")
    await state.performUndo()

    for id in ["dropped", "moved", "later"] {
      let was = try XCTUnwrap(tasks.first { $0.id == id })
      var now = try XCTUnwrap(task(in: state, id))
      XCTAssertGreaterThan(now.updatedAt, was.updatedAt, "iCloud keeps the newer version")
      now.updatedAt = was.updatedAt
      XCTAssertEqual(now, was)
    }
    XCTAssertEqual(Set(state.tasks.map(\.id)), Set(tasks.map(\.id)))
    XCTAssertEqual(task(in: state, "done")?.completed, false)
    XCTAssertTrue(state.focusBlocks.isEmpty)
    XCTAssertTrue(state.journalEntries.isEmpty)
    XCTAssertNil(state.goals.first?.config.pausedUntil)
    let after = try XCTUnwrap(state.weeklyReview(forWeek: week))
    XCTAssertNil(after.completedAt)
    // As stored, where dates have no fractions of a second.
    XCTAssertEqual(try WeeklyReviewCodec.encode(after.payload), try WeeklyReviewCodec.encode(review.payload))

    await state.finishReview(weekKey: week)
    XCTAssertNil(task(in: state, "dropped"), "it can be finished again")
    XCTAssertEqual(state.journalEntries.count, 1)
  }
}
