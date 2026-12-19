import Foundation
import XCTest
@testable import SerenityMac

final class DailyRhythmTests: XCTestCase {
  private var calendar: Calendar = {
    var calendar = Calendar(identifier: .iso8601)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
  }()

  /// 2026-11-09 is a Monday.
  private func date(_ day: Int, _ hour: Int = 12) -> Date {
    calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour))!
  }

  func testWeeklyReviewIsDueFromMondayUntilLastWeekIsReviewed() {
    XCTAssertTrue(WeeklyReview.isDue(now: date(16, 7), completedWeeks: [], hadActivity: true, calendar: calendar), "Monday morning")
    XCTAssertTrue(WeeklyReview.isDue(now: date(19), completedWeeks: [], hadActivity: true, calendar: calendar), "still waiting on Thursday")
    XCTAssertFalse(WeeklyReview.isDue(now: date(16), completedWeeks: ["2026-W46"], hadActivity: true, calendar: calendar), "already reviewed")
    XCTAssertTrue(WeeklyReview.isDue(now: date(23), completedWeeks: ["2026-W46"], hadActivity: true, calendar: calendar), "the next Monday asks again")
    XCTAssertFalse(WeeklyReview.isDue(now: date(16), completedWeeks: [], hadActivity: false, calendar: calendar), "nothing to look back at")
  }

  func testTheReviewAlwaysLooksBackAtLastWeek() {
    XCTAssertEqual(WeeklyReview.weekKey(for: date(16), calendar: calendar), "2026-W46")
    XCTAssertEqual(WeeklyReview.weekKey(for: date(22), calendar: calendar), "2026-W46")
    XCTAssertEqual(WeeklyReview.weekKey(for: date(15), calendar: calendar), "2026-W45")
    XCTAssertEqual(WeeklyReview.reviewedWeekStart(for: date(16), calendar: calendar), calendar.date(from: DateComponents(year: 2026, month: 11, day: 9)))
    XCTAssertEqual(WeeklyReview.nextMonday(after: date(16), calendar: calendar), calendar.date(from: DateComponents(year: 2026, month: 11, day: 16)))
    XCTAssertEqual(WeeklyReview.nextMonday(after: date(13), calendar: calendar), calendar.date(from: DateComponents(year: 2026, month: 11, day: 16)))
    XCTAssertEqual(WeeklyReview.nextWeekday(after: date(13), calendar: calendar), calendar.date(from: DateComponents(year: 2026, month: 11, day: 16)))
  }

  func testShutdownIsOfferedInTheEveningUntilDone() {
    XCTAssertFalse(TodayBriefing.shutdownDue(now: date(11, 15), lastShutdownDay: nil, calendar: calendar))
    XCTAssertTrue(TodayBriefing.shutdownDue(now: date(11, 18), lastShutdownDay: nil, calendar: calendar))
    XCTAssertTrue(TodayBriefing.shutdownDue(now: date(12, 1), lastShutdownDay: "2026-11-10", calendar: calendar), "after midnight still belongs to the evening")
    XCTAssertFalse(TodayBriefing.shutdownDue(now: date(11, 18), lastShutdownDay: "2026-11-11", calendar: calendar))
  }

  func testShutdownIsOfferedAnHourBeforeTheUsersDayEnds() {
    let hours = DayHours(start: ClockTime(hour: 10, minute: 0), end: ClockTime(hour: 20, minute: 30))
    let at = { (hour: Int, minute: Int) in self.calendar.date(byAdding: .minute, value: minute, to: self.date(11, hour))! }
    XCTAssertFalse(TodayBriefing.shutdownDue(now: at(19, 29), lastShutdownDay: nil, hours: hours, calendar: calendar))
    XCTAssertTrue(TodayBriefing.shutdownDue(now: at(19, 30), lastShutdownDay: nil, hours: hours, calendar: calendar))
    XCTAssertFalse(TodayBriefing.shutdownDue(now: date(11, 17), lastShutdownDay: nil, hours: hours, calendar: calendar), "5 PM no longer counts")
  }
}

final class DayHoursTests: XCTestCase {
  private func time(_ hour: Int, _ minute: Int = 0) -> ClockTime { ClockTime(hour: hour, minute: minute) }

  func testDefaultsToNineToSixWhenNothingIsStored() {
    XCTAssertEqual(DayHours.decode(nil), DayHours(start: time(9), end: time(18)))
    XCTAssertEqual(DayHours.decode("not json"), .standard)
    let custom = DayHours(start: time(7, 30), end: time(16))
    XCTAssertEqual(DayHours.decode(custom.encoded), custom)
  }

  func testTheOtherTimeMovesToKeepFiveHours() {
    XCTAssertEqual(DayHours.corrected(start: time(14), end: time(18), editing: .start), DayHours(start: time(14), end: time(19)))
    XCTAssertEqual(DayHours.corrected(start: time(9), end: time(12), editing: .end), DayHours(start: time(7), end: time(12)))
    XCTAssertEqual(DayHours.corrected(start: time(8), end: time(18), editing: .start), DayHours(start: time(8), end: time(18)), "already far enough apart")
  }

  func testBothTimesStayInsideOneDay() {
    XCTAssertEqual(DayHours.corrected(start: time(21), end: time(23), editing: .start), DayHours(start: time(18, 59), end: time(23, 59)))
    XCTAssertEqual(DayHours.corrected(start: time(9), end: time(2), editing: .end), DayHours(start: time(0), end: time(5)))
    XCTAssertEqual(DayHours.decode(DayHours(start: time(20), end: time(19)).encoded), DayHours(start: time(18, 59), end: time(23, 59)), "a bad stored pair is repaired")
  }

  func testTheSummaryRestatesTheUsersTimes() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    let locale = Locale(identifier: "en_US")
    let lines = DayHours.standard.summary(locale: locale, calendar: calendar).map(\.when)
    XCTAssertEqual(lines.map(normalized), ["Until 1:00 PM", "1:00 to 6:00 PM", "From 6:00 PM"])
    let early = DayHours(start: time(7), end: time(16)).summary(locale: locale, calendar: calendar)
    XCTAssertEqual(normalized(early[0].when), "Until 11:00 AM")
    XCTAssertEqual(normalized(early[1].when), "11:00 AM to 4:00 PM")
    XCTAssertTrue(normalized(early[1].what).contains("between 7:00 AM and 4:00 PM"))
  }

  private func normalized(_ text: String) -> String {
    text.replacingOccurrences(of: "\u{202F}", with: " ")
  }
}

final class SnoozeTests: XCTestCase {
  private let calendar = Calendar(identifier: .gregorian)

  private func day(_ d: Int, hour: Int = 9) -> Date {
    calendar.date(from: DateComponents(year: 2026, month: 11, day: d, hour: hour))!
  }

  func testASnoozedTaskComesBackOnItsDay() {
    let tags = ["work", Snooze.tag(until: day(28), calendar: calendar)]
    XCTAssertEqual(tags[1], "snoozed-2026-11-28")
    XCTAssertTrue(Snooze.isSnoozed(tags, on: day(27, hour: 23), calendar: calendar))
    XCTAssertFalse(Snooze.isSnoozed(tags, on: day(28, hour: 0), calendar: calendar), "back the morning it was snoozed to")
    XCTAssertFalse(Snooze.isSnoozed(["work"], on: day(27), calendar: calendar))
  }

  func testTheLatestSnoozeTagWins() {
    XCTAssertEqual(Snooze.returnDayKey(of: ["snoozed-2026-11-28", "snoozed-2026-12-02"]), "2026-12-02")
  }

  func testNeedsYouCardsHideUntilTheirDayAndExpiredEntriesArePruned() {
    let snoozed = ["overdue": "2026-11-28", "inbox": "2026-11-26"]
    XCTAssertTrue(Snooze.isHidden("overdue", in: snoozed, on: day(27), calendar: calendar))
    XCTAssertFalse(Snooze.isHidden("inbox", in: snoozed, on: day(27), calendar: calendar))
    XCTAssertFalse(Snooze.isHidden("standup", in: snoozed, on: day(27), calendar: calendar))
    XCTAssertEqual(Snooze.pruned(snoozed, on: day(27), calendar: calendar), ["overdue": "2026-11-28"])
  }

  func testNextWeekIsTheComingMonday() {
    // 27 Nov 2026 is a Friday.
    XCTAssertEqual(calendar.component(.weekday, from: Snooze.nextWeek(after: day(27), calendar: calendar)), 2)
    XCTAssertEqual(calendar.component(.day, from: Snooze.nextWeek(after: day(27), calendar: calendar)), 30)
  }
}

final class ShutdownMarkerSyncTests: XCTestCase {
  func testShutdownMarkerFollowsTheUserAcrossDevices() {
    XCTAssertTrue(SettingsSyncCoordinator.allowlist.contains(AppState.lastShutdownDayKey))
  }

  func testTheLaterShutdownDayWinsAtLaunch() {
    let key = AppState.lastShutdownDayKey
    XCTAssertEqual(SettingsSyncCoordinator.initialValue(forKey: key, local: "2026-11-26", cloud: "2026-11-27") as? String, "2026-11-27")
    XCTAssertEqual(SettingsSyncCoordinator.initialValue(forKey: key, local: "2026-11-27", cloud: "2026-11-26") as? String, "2026-11-27")
    XCTAssertEqual(SettingsSyncCoordinator.initialValue(forKey: key, local: nil, cloud: "2026-11-27") as? String, "2026-11-27")
    XCTAssertNil(
      SettingsSyncCoordinator.initialValue(forKey: "serenity.ui.themePreference", local: "light", cloud: "dark"),
      "other settings keep the local value when both are set"
    )
  }
}

@MainActor
final class DailyRhythmAppStateTests: XCTestCase {
  func testSnoozingAnInboxTaskHidesItUntilThenAndUndoBringsItBack() async throws {
    let baseURL = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
      .appendingPathComponent("serenity-snooze-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: baseURL, withIntermediateDirectories: true)
    let suiteName = "serenity.snooze.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defer {
      defaults.removePersistentDomain(forName: suiteName)
      try? FileManager.default.removeItem(at: baseURL)
    }
    let state = AppState(
      backendProfileManager: BackendProfileManager(
        defaults: defaults,
        defaultsKey: "snooze.backend",
        registry: BackendProfileRegistry(
          descriptors: BackendProfileRegistry.live.descriptors,
          validators: [.sqliteLocal: { .available(message: "ok") }]
        )
      ),
      sqliteBackendAdapter: SQLiteBackendAdapter(databaseURL: baseURL.appendingPathComponent("serenity.sqlite")),
      serenityCloudAdapter: nil,
      externalPostgresAdapter: nil
    )

    _ = await state.createTask(title: "Reply to Sam", priority: .medium, dueDate: nil, tags: ["mail"], subtaskTitles: [])
    let task = try XCTUnwrap(state.tasks.first)
    XCTAssertEqual(state.inboxTasks.map(\.id), [task.id])

    await state.snoozeTask(id: task.id, until: Snooze.nextWeek())
    XCTAssertTrue(state.inboxTasks.isEmpty)
    XCTAssertTrue(state.unsnoozedTasks.isEmpty)
    XCTAssertEqual(state.tasks.first?.tags.filter { !Snooze.isTag($0) }, ["mail"])
    XCTAssertNotNil(state.undoToast)

    await state.performUndo()
    XCTAssertEqual(state.tasks.first?.tags, ["mail"])
    XCTAssertEqual(state.inboxTasks.map(\.id), [task.id])
  }

  func testSnoozingANeedsYouCardIsUndoable() async throws {
    let key = AppState.snoozedAttentionKey
    let saved = UserDefaults.standard.object(forKey: key)
    defer { UserDefaults.standard.set(saved, forKey: key) }

    let baseURL = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
      .appendingPathComponent("serenity-snooze-card-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: baseURL, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: baseURL) }
    let suiteName = "serenity.snooze-card.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defer { defaults.removePersistentDomain(forName: suiteName) }
    let state = AppState(
      backendProfileManager: BackendProfileManager(
        defaults: defaults,
        defaultsKey: "snooze-card.backend",
        registry: BackendProfileRegistry(
          descriptors: BackendProfileRegistry.live.descriptors,
          validators: [.sqliteLocal: { .available(message: "ok") }]
        )
      ),
      sqliteBackendAdapter: SQLiteBackendAdapter(databaseURL: baseURL.appendingPathComponent("serenity.sqlite")),
      serenityCloudAdapter: nil,
      externalPostgresAdapter: nil
    )

    state.snoozeAttention(id: "goal-run", until: Snooze.tomorrow())
    XCTAssertTrue(state.isAttentionSnoozed("goal-run"))
    XCTAssertFalse(state.isAttentionSnoozed("goal-run", now: Snooze.tomorrow()))
    XCTAssertNotNil(UserDefaults.standard.dictionary(forKey: key)?["goal-run"])
    XCTAssertTrue(SettingsSyncCoordinator.allowlist.contains(key))

    await state.performUndo()
    XCTAssertFalse(state.isAttentionSnoozed("goal-run"))
  }

  func testShutdownFinishedOnAnotherDeviceClearsItHere() async throws {
    let key = AppState.lastShutdownDayKey
    let saved = UserDefaults.standard.string(forKey: key)
    defer { UserDefaults.standard.set(saved, forKey: key) }
    UserDefaults.standard.removeObject(forKey: key)

    let baseURL = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
      .appendingPathComponent("serenity-shutdown-sync-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: baseURL, withIntermediateDirectories: true)
    let suiteName = "serenity.shutdown.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defer {
      defaults.removePersistentDomain(forName: suiteName)
      try? FileManager.default.removeItem(at: baseURL)
    }
    let state = AppState(
      backendProfileManager: BackendProfileManager(
        defaults: defaults,
        defaultsKey: "shutdown.backend",
        registry: BackendProfileRegistry(
          descriptors: BackendProfileRegistry.live.descriptors,
          validators: [.sqliteLocal: { .available(message: "ok") }]
        )
      ),
      sqliteBackendAdapter: SQLiteBackendAdapter(databaseURL: baseURL.appendingPathComponent("serenity.sqlite")),
      serenityCloudAdapter: nil,
      externalPostgresAdapter: nil
    )
    XCTAssertFalse(state.isShutdownDone)

    UserDefaults.standard.set(RoutineDay.key(for: RoutineDay.current()), forKey: key)
    NotificationCenter.default.post(name: .settingsDidChangeRemotely, object: nil, userInfo: ["changedKeys": [key]])
    for _ in 0..<20 where !state.isShutdownDone {
      try await Task.sleep(nanoseconds: 10_000_000)
    }

    XCTAssertTrue(state.isShutdownDone)
  }

  func testSomedayLeavesTheInboxAndTopThreeTagsTomorrow() async throws {
    let baseURL = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
      .appendingPathComponent("serenity-rhythm-state-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: baseURL, withIntermediateDirectories: true)
    let suiteName = "serenity.rhythm.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defer {
      defaults.removePersistentDomain(forName: suiteName)
      try? FileManager.default.removeItem(at: baseURL)
    }
    let state = AppState(
      backendProfileManager: BackendProfileManager(
        defaults: defaults,
        defaultsKey: "rhythm.backend",
        registry: BackendProfileRegistry(
          descriptors: BackendProfileRegistry.live.descriptors,
          validators: [.sqliteLocal: { .available(message: "ok") }]
        )
      ),
      sqliteBackendAdapter: SQLiteBackendAdapter(databaseURL: baseURL.appendingPathComponent("serenity.sqlite")),
      serenityCloudAdapter: nil,
      externalPostgresAdapter: nil
    )

    _ = await state.createTask(title: "Learn Rust", priority: .low, dueDate: nil, tags: [], subtaskTitles: [])
    _ = await state.createTask(title: "Invoice", priority: .medium, dueDate: nil, tags: [], subtaskTitles: [])
    XCTAssertEqual(state.inboxTasks.count, 2)

    let rust = try XCTUnwrap(state.tasks.first { $0.title == "Learn Rust" })
    await state.keepTaskForSomeday(id: rust.id)
    XCTAssertEqual(state.inboxTasks.map(\.title), ["Invoice"])

    let invoice = try XCTUnwrap(state.tasks.first { $0.title == "Invoice" })
    let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: Date()))!
    await state.setTopThree(taskIDs: [invoice.id], for: tomorrow)

    XCTAssertEqual(state.topThreeTasks(on: tomorrow).map(\.title), ["Invoice"])
    XCTAssertEqual(state.tasks.first { $0.id == invoice.id }?.dueDate, tomorrow)
    XCTAssertTrue(state.inboxTasks.isEmpty)

    await state.setTopThree(taskIDs: [], for: tomorrow)
    XCTAssertTrue(state.topThreeTasks(on: tomorrow).isEmpty)
  }
}
