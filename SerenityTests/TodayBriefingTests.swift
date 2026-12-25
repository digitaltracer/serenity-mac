import CloudKit
import Foundation
import XCTest
@testable import SerenityMac

final class TodayBriefingTests: XCTestCase {
  private var calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
  }()

  private func date(_ hour: Int, _ minute: Int = 0) -> Date {
    calendar.date(from: DateComponents(year: 2026, month: 11, day: 11, hour: hour, minute: minute))!
  }

  private func task(_ id: String, due: Date?, tags: [String] = []) -> TaskEntity {
    TaskEntity(
      id: id, title: id, description: nil, completed: false, completedAt: nil, priority: .medium,
      dueDate: due, projectId: nil, tags: tags, createdAt: date(8), updatedAt: date(8),
      subtasks: [], recurring: nil, userId: nil
    )
  }

  private func block(_ id: String, from start: Date, minutes: Double, status: FocusBlockStatus = .planned) -> FocusBlockEntity {
    FocusBlockEntity(
      id: id, title: "Focus", start: start, end: start.addingTimeInterval(minutes * 60), goalId: nil, taskIds: [],
      status: status, startedAt: nil, finishedAt: nil, loggedMinutes: 0, createdAt: start, updatedAt: start
    )
  }

  func testDaySheetPutsUntimedTasksAfterTimedOnesAndSplitsAtNow() {
    let tasks = [task("any", due: date(0)), task("late", due: date(17)), task("early", due: date(11))]
    let split = DaySheet.splitToday(tasks, now: date(12, 40), calendar: calendar)
    XCTAssertEqual(split.past.map(\.id), ["early"])
    XCTAssertEqual(split.ahead.map(\.id), ["late"])
    XCTAssertEqual(split.untimed.map(\.id), ["any"])
  }

  func testDaySheetGutterAndSummaryWords() {
    let us = Locale(identifier: "en_US")
    func gutter(_ due: Date?, _ band: DaySheet.Band) -> String {
      DaySheet.gutter(for: task("t", due: due), in: band, now: date(12), calendar: calendar, locale: us)
    }
    func summary(_ dues: [Date?], _ band: DaySheet.Band) -> String {
      DaySheet.summary(of: dues.map { task("t", due: $0) }, in: band, now: date(12), calendar: calendar, locale: us)
    }
    func day(_ offset: Double) -> Date { date(0).addingTimeInterval(offset * 86_400) }

    XCTAssertEqual(gutter(day(-1), .overdue), "Yesterday")
    XCTAssertEqual(gutter(day(-3), .overdue), "Sun")
    // A weekday would point at the wrong week.
    XCTAssertEqual(gutter(day(-10), .overdue), "Nov 1")
    XCTAssertEqual(gutter(day(-400), .overdue), "Oct 2025")
    XCTAssertEqual(gutter(date(0), .today), "Any time")
    XCTAssertTrue(gutter(date(15), .today).hasPrefix("3:00"))
    XCTAssertEqual(gutter(day(2), .upcoming), "Fri")
    XCTAssertEqual(gutter(nil, .inbox), "")

    XCTAssertEqual(summary([day(-3), day(-1)], .overdue), "2 tasks, oldest from Sunday")
    XCTAssertEqual(summary([day(-1)], .overdue), "1 task, from yesterday")
    XCTAssertEqual(summary([date(0), date(11), date(17)], .today), "3 tasks, 2 with a time")
    XCTAssertEqual(summary([date(0)], .today), "1 task")
    XCTAssertEqual(summary([day(1), day(4)], .upcoming), "2 tasks, next tomorrow")
    XCTAssertEqual(summary([day(2)], .upcoming), "1 task, on Friday")
    XCTAssertEqual(summary([nil, nil], .inbox), "2 tasks without a date")
  }

  func testPlanSplitsTimedFromUntimedAndMarksCalendarEvents() {
    let tasks = [
      task("standup", due: date(9, 30), tags: ["google-calendar"]),
      task("invoice", due: date(15)),
      task("dentist", due: date(0)),
      task("tomorrow", due: date(15).addingTimeInterval(86_400)),
    ]

    let plan = TodayBriefing.planItems(tasks: tasks, focusBlocks: [block("b", from: date(10), minutes: 120)], day: date(12), calendar: calendar)

    XCTAssertEqual(plan.timed.map(\.id), ["task-standup", "focus-b", "task-invoice"])
    XCTAssertEqual(plan.timed.first?.kind, .calendar)
    XCTAssertEqual(plan.untimed.map(\.id), ["dentist"])
  }

  func testOverlappingItemsShareTheLane() {
    let tasks = [task("a", due: date(10, 15)), task("b", due: date(13))]

    let plan = TodayBriefing.planItems(tasks: tasks, focusBlocks: [block("f", from: date(10), minutes: 60)], day: date(12), calendar: calendar)

    let byID = Dictionary(uniqueKeysWithValues: plan.timed.map { ($0.id, $0) })
    XCTAssertEqual(byID["focus-f"]?.columns, 2)
    XCTAssertEqual(byID["task-a"]?.column, 1)
    XCTAssertEqual(byID["task-b"]?.columns, 1)
  }

  func testOpenEndedSessionGrowsOnThePlanUntilFinished() {
    var open = block("open", from: date(10), minutes: 0, status: .running)
    open.isOpenEnded = true
    open.startedAt = date(10)

    let plan = TodayBriefing.planItems(tasks: [], focusBlocks: [open], day: date(12), now: date(11, 30), calendar: calendar)

    XCTAssertEqual(plan.timed.first?.end, date(11, 30))
  }

  func testSentenceDescribesTheDay() {
    XCTAssertEqual(
      TodayBriefing.sentence(meetings: 3, focusMinutes: 120, behindGoal: nil, inboxCount: 4),
      "3 meetings and 2 h of focus planned. 4 new tasks have no day yet."
    )
    XCTAssertEqual(TodayBriefing.sentence(meetings: 0, focusMinutes: 0, behindGoal: nil, inboxCount: 0), "A clear calendar.")
  }

  func testAttentionOrdersHousekeepingAroundWhatIsAtStake() {
    let items = TodayBriefing.attentionItems(
      inboxCount: 2,
      overdueCount: 1,
      goalReports: [],
      routineSummaries: [],
      pendingProposals: 0,
      standupPending: 3
    )

    XCTAssertEqual(items.map(\.id), ["inbox", "overdue", "standup"])
    XCTAssertEqual(items.first?.title, "2 new tasks need a day")
    XCTAssertFalse(items.contains(where: \.isUrgent))
  }

  func testTheInboxItemNamesWhatHasNoDay() {
    let one = TodayBriefing.inboxItem(count: 1, titles: ["Book the dentist"])
    XCTAssertEqual(one.title, "“Book the dentist” needs a day")
    XCTAssertEqual(one.actionTitle, "Pick a day")
    XCTAssertTrue(one.reason.contains("won't come up on any day"))

    let many = TodayBriefing.inboxItem(count: 4, titles: ["Book the dentist", "Send the Acme invoice"])
    XCTAssertEqual(many.title, "4 new tasks need a day")
    XCTAssertEqual(many.actionTitle, "Pick days")
    XCTAssertTrue(many.reason.hasSuffix("“Book the dentist”, “Send the Acme invoice” and 2 more."))

    let long = TodayBriefing.inboxItem(count: 1, titles: [String(repeating: "a", count: 60)])
    XCTAssertTrue(long.title.contains("…"))
    XCTAssertEqual(TodayBriefing.inboxItem(count: 2, titles: []).reason, "Captured without a date, so they won't come up on any day until you pick one.")
  }

  func testAttentionLinksPointAtWhatTheyNamed() {
    let routine = RoutineEntity(id: "walk", title: "Walk", schedule: .daily, timeOfDay: .evening, archived: false, createdAt: date(8).addingTimeInterval(-30 * 86_400), updatedAt: date(8))
    let yesterday = RoutineDay.key(for: date(12).addingTimeInterval(-3 * 86_400), calendar: calendar)
    let slipping = RoutineStreaks.summary(for: routine, checks: [yesterday: .done], now: date(12), calendar: calendar)

    let items = TodayBriefing.attentionItems(
      inboxCount: 0,
      overdueCount: 2,
      goalReports: [],
      routineSummaries: [slipping],
      pendingProposals: 1,
      standupPending: 0
    )

    XCTAssertEqual(items.map(\.destination), [.routine("walk"), .overdue, .slackProposals])
  }

  func testActionHubOverdueFilterKeepsOnlyOpenTasksPastTheirDay() {
    let now = date(12)
    func task(_ id: String, due: Date?, done: Bool = false) -> TaskEntity {
      TaskEntity(id: id, title: id, description: nil, completed: done, completedAt: nil, priority: .medium, dueDate: due, projectId: nil, tags: [], createdAt: now, updatedAt: now, subtasks: [], recurring: nil, userId: nil)
    }
    let tasks = [
      task("late", due: now.addingTimeInterval(-2 * 86_400)),
      task("late-done", due: now.addingTimeInterval(-2 * 86_400), done: true),
      task("today", due: calendar.startOfDay(for: now)),
      task("undated", due: nil),
    ]

    XCTAssertEqual(tasks.filter { ActionHubTaskFilter.overdue.includes($0, now: now, calendar: calendar) }.map(\.id), ["late"])
    XCTAssertEqual(tasks.filter { ActionHubTaskFilter.inbox.includes($0, now: now, calendar: calendar) }.map(\.id), ["undated"])
  }

  func testRoutineSlipsAfterTwoMissesInThreeDays() {
    let routine = RoutineEntity(id: "r", title: "Walk", schedule: .daily, timeOfDay: .evening, archived: false, createdAt: date(8).addingTimeInterval(-30 * 86_400), updatedAt: date(8))
    let yesterday = RoutineDay.key(for: date(12).addingTimeInterval(-3 * 86_400), calendar: calendar)
    let summary = RoutineStreaks.summary(for: routine, checks: [yesterday: .done], now: date(12), calendar: calendar)

    XCTAssertTrue(TodayBriefing.isSlipping(summary))
  }

  func testFocusBlockRoundTripsThroughCloudKit() throws {
    var focus = block("sync", from: Date(timeIntervalSince1970: 1_800_000_000), minutes: 50, status: .done)
    focus.goalId = "goal-1"
    focus.taskIds = ["t1"]
    focus.loggedMinutes = 42
    focus.finishedAt = focus.end
    focus.pausedAt = focus.start.addingTimeInterval(600)
    focus.pausedSeconds = 120
    focus.journalEntryId = "entry-1"
    focus.isOpenEnded = true
    let record = CKRecord(recordType: SyncEntityType.focusBlock, recordID: CKRecord.ID(recordName: focus.id, zoneID: SerenityCloudKit.zoneID))

    try FocusBlockSyncRecordKind.encode(focus, into: record)

    XCTAssertEqual(try FocusBlockSyncRecordKind.decode(record), focus)
  }
}

@MainActor
final class FocusBlockAppStateTests: XCTestCase {
  private var cleanups: [() -> Void] = []

  override func tearDown() {
    cleanups.forEach { $0() }
    cleanups = []
    super.tearDown()
  }

  private func makeState() throws -> AppState {
    let baseURL = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
      .appendingPathComponent("serenity-focus-state-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: baseURL, withIntermediateDirectories: true)
    let suiteName = "serenity.focus.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    cleanups.append {
      defaults.removePersistentDomain(forName: suiteName)
      try? FileManager.default.removeItem(at: baseURL)
    }
    return AppState(
      backendProfileManager: BackendProfileManager(
        defaults: defaults,
        defaultsKey: "focus.backend",
        registry: BackendProfileRegistry(
          descriptors: BackendProfileRegistry.live.descriptors,
          validators: [.sqliteLocal: { .available(message: "ok") }]
        )
      ),
      sqliteBackendAdapter: SQLiteBackendAdapter(databaseURL: baseURL.appendingPathComponent("serenity.sqlite")),
      serenityCloudAdapter: nil,
      externalPostgresAdapter: nil
    )

  }

  func testPausedTimeIsLeftOutOfTheLog() async throws {
    let state = try makeState()

    var draft = GoalDraft()
    draft.title = "Deep work"
    draft.kind = .target
    draft.source = .focusTime
    draft.target = 15
    await state.createGoal(draft)

    let start = Date()
    await state.startFocus(title: "  Sync fixes ", minutes: 50, goalId: nil, now: start)
    let running = try XCTUnwrap(state.activeFocusBlock)
    XCTAssertEqual(running.title, "Sync fixes")
    XCTAssertEqual(running.plannedMinutes, 50, accuracy: 0.01)

    await state.pauseFocusBlock(id: running.id, now: start.addingTimeInterval(20 * 60))
    XCTAssertEqual(state.activeFocusBlock?.status, .paused)
    let paused = try XCTUnwrap(state.activeFocusBlock)
    XCTAssertEqual(FocusBlockTiming.clockText(for: paused, now: start.addingTimeInterval(30 * 60)), "30:00", "the clock stops while paused")

    await state.resumeFocusBlock(id: running.id, now: start.addingTimeInterval(30 * 60))
    let resumed = try XCTUnwrap(state.activeFocusBlock)
    XCTAssertEqual(resumed.pausedSeconds, 600, accuracy: 0.01)
    XCTAssertEqual(resumed.end.timeIntervalSince(start), 60 * 60, accuracy: 0.01, "the end moves back by the pause")

    await state.finishFocusBlock(id: running.id, now: start.addingTimeInterval(55 * 60))
    XCTAssertNil(state.activeFocusBlock)
    XCTAssertEqual(state.focusBlocks.first?.loggedMinutes ?? 0, 45, accuracy: 0.01)

    let report = try XCTUnwrap(state.goalReports().first { $0.goal.title == "Deep work" })
    XCTAssertEqual(report.current, 0.75, accuracy: 0.01)
  }

  func testFocusOnATaskLinksItAndUsesTheLastLength() async throws {
    let saved = UserDefaults.standard.object(forKey: AppState.focusLengthDefaultsKey)
    defer { UserDefaults.standard.set(saved, forKey: AppState.focusLengthDefaultsKey) }
    AppState.lastFocusMinutes = 35

    let state = try makeState()
    _ = await state.createTask(title: "Write the brief", priority: .medium, dueDate: nil, tags: [], subtaskTitles: [])
    let task = try XCTUnwrap(state.tasks.first)
    XCTAssertFalse(state.isFocusing(onTask: task.id))

    await state.startFocus(on: task)

    let running = try XCTUnwrap(state.activeFocusBlock)
    XCTAssertEqual(running.title, "Write the brief")
    XCTAssertEqual(running.taskIds, [task.id])
    XCTAssertEqual(running.plannedMinutes, 35, accuracy: 0.01)
    XCTAssertTrue(state.isFocusing(onTask: task.id))
  }

  func testStartingPicksUpTheBlockPlannedForNow() async throws {
    let state = try makeState()
    let now = Date()
    await state.planFocusBlock(title: "Draft", start: now.addingTimeInterval(10 * 60), minutes: 90, goalId: nil)
    let planned = try XCTUnwrap(state.focusBlocks.first)

    await state.startFocus(title: "Write the spec", minutes: 25, goalId: nil, now: now)

    XCTAssertEqual(state.focusBlocks.count, 1, "no second block beside the planned one")
    XCTAssertEqual(state.activeFocusBlock?.id, planned.id)
    XCTAssertEqual(state.activeFocusBlock?.title, "Write the spec")
    XCTAssertEqual(state.activeFocusBlock?.plannedMinutes ?? 0, 25, accuracy: 0.01)
  }

  func testOneStepStartWithNoTitleAndNoSetLength() async throws {
    let state = try makeState()
    let start = Date()

    await state.startFocus(title: "  ", minutes: nil, goalId: nil, now: start)

    let session = try XCTUnwrap(state.activeFocusBlock)
    XCTAssertEqual(session.title, "Focus")
    XCTAssertTrue(session.isOpenEnded)
    XCTAssertEqual(FocusBlockTiming.clockText(for: session, now: start.addingTimeInterval(5 * 60 + 7.5)), "05:07", "it counts up")
    XCTAssertEqual(FocusBlockTiming.clockText(for: session, now: start.addingTimeInterval(3_725.5)), "1:02:05")

    await state.finishFocusBlock(id: session.id, now: start.addingTimeInterval(30 * 60))
    XCTAssertEqual(state.focusBlocks.first?.loggedMinutes ?? 0, 30, accuracy: 0.01)
  }

  func testLengthChangesInFiveMinuteStepsButNeverBelowFive() async throws {
    let state = try makeState()
    await state.startFocus(title: "Sprint", minutes: 10, goalId: nil)
    let id = try XCTUnwrap(state.activeFocusBlock?.id)

    await state.extendFocusBlock(id: id, byMinutes: 5)
    XCTAssertEqual(state.activeFocusBlock?.plannedMinutes ?? 0, 15, accuracy: 0.01)

    await state.extendFocusBlock(id: id, byMinutes: -5)
    await state.extendFocusBlock(id: id, byMinutes: -5)
    await state.extendFocusBlock(id: id, byMinutes: -5)
    XCTAssertEqual(state.activeFocusBlock?.plannedMinutes ?? 0, 5, accuracy: 0.01)
  }

  func testLinkingATaskAfterTheSessionMovesItsTimeWithTheLink() async throws {
    let state = try makeState()
    _ = await state.createTask(title: "Write spec", priority: .medium, dueDate: nil, tags: [], subtaskTitles: [])
    _ = await state.createTask(title: "Review PR", priority: .medium, dueDate: nil, tags: [], subtaskTitles: [])
    let spec = try XCTUnwrap(state.tasks.first { $0.title == "Write spec" })
    let review = try XCTUnwrap(state.tasks.first { $0.title == "Review PR" })

    let start = Date()
    await state.startFocus(title: "Deep work", minutes: 50, goalId: nil, now: start)
    let id = try XCTUnwrap(state.activeFocusBlock?.id)
    await state.finishFocusBlock(id: id, now: start.addingTimeInterval(45 * 60))

    await state.linkFocusBlock(id: id, toTask: spec.id)
    let logged = state.tasks.first { $0.id == spec.id }?.activity.filter { $0.id == AppState.focusActivityID(blockID: id) }
    XCTAssertEqual(logged?.map(\.text), ["Focused 45 min · Deep work"])
    XCTAssertEqual(state.focusMinutes(onTask: spec.id), 45, accuracy: 0.01)

    await state.linkFocusBlock(id: id, toTask: review.id)
    XCTAssertFalse(state.tasks.first { $0.id == spec.id }?.activity.contains { $0.id == AppState.focusActivityID(blockID: id) } ?? true)
    XCTAssertTrue(state.tasks.first { $0.id == review.id }?.activity.contains { $0.id == AppState.focusActivityID(blockID: id) } ?? false)

    await state.deleteFocusBlock(id: id)
    XCTAssertFalse(state.tasks.first { $0.id == review.id }?.activity.contains { $0.id == AppState.focusActivityID(blockID: id) } ?? true)
  }

  func testSessionsCanShareAJournalEntry() async throws {
    let state = try makeState()
    let start = Date()
    await state.startFocus(title: "Essay", minutes: 25, goalId: nil, now: start)
    let first = try XCTUnwrap(state.activeFocusBlock?.id)
    await state.finishFocusBlock(id: first, now: start.addingTimeInterval(20 * 60))

    let created = await state.createJournalEntryForFocusBlock(id: first, title: "Essay draft", content: "Opening paragraph done.")
    XCTAssertTrue(created)
    let entry = try XCTUnwrap(state.journalEntries.first)
    XCTAssertEqual(entry.tags, ["focus"])

    await state.startFocus(title: "Essay", minutes: 25, goalId: nil, journalEntryId: entry.id, now: start.addingTimeInterval(3_600))
    let second = try XCTUnwrap(state.activeFocusBlock?.id)
    await state.finishFocusBlock(id: second, now: start.addingTimeInterval(3_600 + 25 * 60))

    XCTAssertEqual(state.focusMinutes(onJournalEntry: entry.id), 45, accuracy: 0.01)
  }

  func testEditingRetimesPlannedBlocksAndCorrectsFinishedOnes() async throws {
    let state = try makeState()
    let later = Date().addingTimeInterval(4 * 3_600)
    await state.planFocusBlock(title: "Draft", start: later, minutes: 30, goalId: nil)
    let plannedID = try XCTUnwrap(state.focusBlocks.first?.id)

    var edit = AppState.FocusBlockEdit(block: try XCTUnwrap(state.focusBlocks.first))
    edit.title = "Spec draft"
    edit.start = later.addingTimeInterval(3_600)
    edit.minutes = 75
    await state.editFocusBlock(id: plannedID, edit)
    let planned = try XCTUnwrap(state.focusBlocks.first { $0.id == plannedID })
    XCTAssertEqual(planned.title, "Spec draft")
    XCTAssertEqual(planned.start.timeIntervalSince(later), 3_600, accuracy: 0.01)
    XCTAssertEqual(planned.plannedMinutes, 75, accuracy: 0.01)

    _ = await state.createTask(title: "Spec", priority: .medium, dueDate: nil, tags: [], subtaskTitles: [])
    let task = try XCTUnwrap(state.tasks.first)
    let start = Date()
    await state.startFocus(title: "Spec", minutes: 50, goalId: nil, taskId: task.id, now: start)
    let sessionID = try XCTUnwrap(state.activeFocusBlock?.id)
    await state.finishFocusBlock(id: sessionID, now: start.addingTimeInterval(90 * 60))

    var correction = AppState.FocusBlockEdit(block: try XCTUnwrap(state.focusBlocks.first { $0.id == sessionID }))
    correction.loggedMinutes = 40
    await state.editFocusBlock(id: sessionID, correction)

    XCTAssertEqual(state.focusMinutes(onTask: task.id), 40, accuracy: 0.01)
    XCTAssertEqual(
      state.tasks.first?.activity.filter { $0.id == AppState.focusActivityID(blockID: sessionID) }.map(\.text),
      ["Focused 40 min · Spec"]
    )
  }

  func testDeletingOffersUndoThatRestoresTheSessionAndItsTaskLine() async throws {
    let state = try makeState()
    _ = await state.createTask(title: "Spec", priority: .medium, dueDate: nil, tags: [], subtaskTitles: [])
    let task = try XCTUnwrap(state.tasks.first)
    let start = Date()
    await state.startFocus(title: "Spec", minutes: 50, goalId: nil, taskId: task.id, now: start)
    let id = try XCTUnwrap(state.activeFocusBlock?.id)
    await state.finishFocusBlock(id: id, now: start.addingTimeInterval(30 * 60))

    await state.deleteFocusBlock(id: id)
    XCTAssertTrue(state.focusBlocks.isEmpty)
    XCTAssertEqual(state.undoToast?.message, "Session deleted")
    XCTAssertEqual(state.focusMinutes(onTask: task.id), 0)

    await state.performUndo()
    XCTAssertNil(state.undoToast)
    XCTAssertEqual(state.focusBlocks.map(\.id), [id])
    XCTAssertEqual(state.focusMinutes(onTask: task.id), 30, accuracy: 0.01)
    XCTAssertTrue(state.tasks.first?.activity.contains { $0.id == AppState.focusActivityID(blockID: id) } ?? false)
  }

  func testClosingTheBarKeepsTheDeletion() async throws {
    let state = try makeState()
    await state.startFocus(title: "Oops", minutes: 25, goalId: nil)
    let id = try XCTUnwrap(state.activeFocusBlock?.id)

    await state.deleteFocusBlock(id: id)
    state.dismissUndo()
    await state.performUndo()

    XCTAssertNil(state.undoToast)
    XCTAssertTrue(state.focusBlocks.isEmpty)
  }
}
