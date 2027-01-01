import XCTest
@testable import SerenityMac

final class NudgePlanTests: XCTestCase {
  private var calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    calendar.firstWeekday = 2
    return calendar
  }()

  private let locale = Locale(identifier: "en_US_POSIX")

  /// Wednesday 9 December 2026, in a Monday-to-Sunday week.
  private func date(_ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
    calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
  }

  private func key(_ day: Int) -> String { RoutineDay.key(for: date(day), calendar: calendar) }

  private func routine(_ id: String = "gym", title: String = "Gym", schedule: RoutineSchedule, time: RoutineTimeOfDay = .evening, archived: Bool = false) -> RoutineEntity {
    RoutineEntity(id: id, title: title, schedule: schedule, timeOfDay: time, archived: archived, createdAt: date(1), updatedAt: date(1))
  }

  private func check(_ routineID: String = "gym", day: Int, _ status: RoutineCheckStatus = .done) -> RoutineCheckEntity {
    RoutineCheckEntity(routineId: routineID, day: key(day), status: status, createdAt: date(day, 12), updatedAt: date(day, 12))
  }

  private func task(_ id: String, due: Date?, done: Bool = false, tags: [String] = []) -> TaskEntity {
    TaskEntity(id: id, title: id, description: nil, completed: done, completedAt: nil, priority: .medium, dueDate: due, projectId: nil, tags: tags, createdAt: date(1), updatedAt: date(1), subtasks: [], recurring: nil, userId: nil)
  }

  private func meeting(_ id: String, at start: Date) -> TaskEntity {
    task(id, due: start, tags: [TodayBriefing.calendarTag])
  }

  private func entry(on day: Date) -> JournalEntryEntity {
    JournalEntryEntity(id: UUID().uuidString, title: nil, content: "mine", date: day, tags: [], createdAt: day, updatedAt: day, pinned: false, mood: nil, attachments: [], userId: nil)
  }

  private func context(
    now: Date,
    preferences: NudgePreferences = NudgePreferences(),
    tasks: [TaskEntity] = [],
    routines: [RoutineEntity] = [],
    checks: [RoutineCheckEntity] = [],
    journal: [JournalEntryEntity] = [],
    focus: [FocusBlockEntity] = [],
    lastShutdownDay: String? = nil,
    later: [String: Date] = [:]
  ) -> NudgePlan.Context {
    NudgePlan.Context(
      now: now, preferences: preferences, tasks: tasks, routines: routines, routineChecks: checks,
      journalEntries: journal, focusBlocks: focus, lastShutdownDay: lastShutdownDay,
      laterReminders: later, calendar: calendar, locale: locale
    )
  }

  // MARK: Routines at risk

  func testWeeklyRoutineWithOneDayOfSlackNudgesWithTheBoardCopy() {
    let gym = routine(schedule: .timesPerWeek(3))
    let ctx = context(now: date(12, 9), routines: [gym], checks: [check(day: 7), check(day: 9)])

    let nudge = NudgePlan.routineNudge(gym, on: date(12), ctx)

    XCTAssertEqual(nudge?.title, "Gym · 2 of 3 this week")
    XCTAssertEqual(nudge?.body, "2 days left to reach 3. Evening session today?")
    XCTAssertEqual(nudge?.fireDate, date(12, 17, 30))
    XCTAssertEqual(nudge?.category, NudgePlan.Category.routine)
    XCTAssertEqual(nudge?.userInfo[NudgePlan.Info.target], "gym")
    XCTAssertEqual(nudge?.userInfo[NudgePlan.Info.day], key(12))
  }

  func testWeeklyRoutineOnTrackStaysQuiet() {
    let gym = routine(schedule: .timesPerWeek(3))
    let ctx = context(now: date(9, 9), routines: [gym])
    XCTAssertNil(NudgePlan.routineNudge(gym, on: date(9), ctx), "3 needed with 5 days left is not at risk")
    XCTAssertNotNil(NudgePlan.routineNudge(gym, on: date(10), ctx), "3 needed with 4 days left has one day of slack")
  }

  func testWeeklyRoutineThatHitItsTargetOrCannotReachItStaysQuiet() {
    let gym = routine(schedule: .timesPerWeek(3))
    let reached = context(now: date(12, 9), routines: [gym], checks: [check(day: 7), check(day: 8), check(day: 9)])
    XCTAssertNil(NudgePlan.routineNudge(gym, on: date(12), reached))

    let hopeless = context(now: date(13, 9), routines: [gym])
    XCTAssertNil(NudgePlan.routineNudge(gym, on: date(13), hopeless), "3 needed on the last day can't be met, so no nag")
  }

  func testAnyMarkTodayStopsTheRoutineNudge() {
    let gym = routine(schedule: .timesPerWeek(3))
    for status in [RoutineCheckStatus.done, .skipped] {
      let ctx = context(now: date(12, 9), routines: [gym], checks: [check(day: 7), check(day: 12, status)])
      XCTAssertNil(NudgePlan.routineNudge(gym, on: date(12), ctx))
    }
  }

  func testDailyRoutineNudgesWhenUnmarkedAndMentionsTheStreak() {
    let walk = routine("walk", title: "Walk", schedule: .daily, time: .morning)
    let ctx = context(now: date(9, 6), routines: [walk], checks: [check("walk", day: 7), check("walk", day: 8)])

    let nudge = NudgePlan.routineNudge(walk, on: date(9), ctx)

    XCTAssertEqual(nudge?.fireDate, date(9, 8))
    XCTAssertEqual(nudge?.body, "Not done yet today. Keep your 2-day streak going.")
  }

  func testWeekdayRoutineOnlyOnItsDaysAndNeverWhenArchived() {
    // Calendar weekdays: Wednesday is 4.
    let swim = routine("swim", title: "Swim", schedule: .weekdays([2, 6]))
    let ctx = context(now: date(9, 6))
    XCTAssertNil(NudgePlan.routineNudge(swim, on: date(9), ctx))
    XCTAssertNotNil(NudgePlan.routineNudge(swim, on: date(11), ctx))
    XCTAssertNil(NudgePlan.routineNudge(routine(schedule: .daily, archived: true), on: date(9), ctx))
  }

  func testRoutineTimesOfDay() {
    XCTAssertEqual(NudgePlan.routineTime(.morning), ClockTime(hour: 8, minute: 0))
    XCTAssertEqual(NudgePlan.routineTime(.afternoon), ClockTime(hour: 13, minute: 0))
    XCTAssertEqual(NudgePlan.routineTime(.evening), ClockTime(hour: 17, minute: 30))
    XCTAssertEqual(NudgePlan.routineTime(.anytime), ClockTime(hour: 12, minute: 0))
  }

  // MARK: Morning brief

  func testMorningBriefSumsUpTheDayWithAFocusWindow() {
    let gym = routine(schedule: .weekdays([4]))
    let ctx = context(
      now: date(9, 6),
      tasks: [
        meeting("standup", at: date(9, 9)),
        meeting("design", at: date(9, 12)),
        meeting("1:1", at: date(9, 15)),
        task("invoice", due: date(9)),
        task("review", due: date(9)),
        task("done", due: date(9), done: true),
      ],
      routines: [gym]
    )

    let brief = NudgePlan.morningBrief(on: date(9), ctx)

    XCTAssertEqual(brief?.title, "Wednesday at a glance")
    XCTAssertEqual(brief?.body?.replacingOccurrences(of: "\u{202F}", with: " "), "3 meetings, 2 tasks due, gym day. Free 10:00 AM–12:00 PM for focus.")
    XCTAssertEqual(brief?.fireDate, date(9, 7, 30))
    XCTAssertNil(brief?.category, "the brief opens Today and has no buttons")
  }

  func testMorningBriefSkipsAnEmptyDay() {
    XCTAssertNil(NudgePlan.morningBrief(on: date(9), context(now: date(9, 6))))
  }

  func testFreeTimeFindsGapsLongEnough() {
    let day = DateInterval(start: date(9, 9), end: date(9, 18))
    let busy = [
      DateInterval(start: date(9, 9), duration: 3_600),
      DateInterval(start: date(9, 9, 30), duration: 3_600),
      DateInterval(start: date(9, 12), duration: 1_800),
      DateInterval(start: date(9, 13), duration: 3_600 * 6),
    ]
    let gaps = FreeTime.windows(busy: busy, within: day, minimum: 3_600)
    XCTAssertEqual(gaps, [DateInterval(start: date(9, 10, 30), end: date(9, 12))])
  }

  func testFreeTimeWithNothingBookedIsTheWholeWindow() {
    let day = DateInterval(start: date(9, 9), end: date(9, 18))
    XCTAssertEqual(FreeTime.windows(busy: [], within: day, minimum: 60), [day])
  }

  // MARK: Evening shutdown

  func testShutdownOffersToMoveWhatIsLeft() {
    let ctx = context(now: date(9, 6), tasks: [
      task("Review open PRs", due: date(9)),
      task("Update invoice template", due: date(8)),
      task("Done already", due: date(9), done: true),
      meeting("Retro", at: date(9, 16)),
      task("Snoozed", due: date(9), tags: [Snooze.tag(until: date(10), calendar: calendar)]),
    ])

    let nudge = NudgePlan.shutdown(on: date(9), ctx)

    XCTAssertEqual(nudge?.title, "2 tasks left today")
    XCTAssertEqual(nudge?.body, "Move “Update invoice template” and “Review open PRs” to tomorrow?")
    XCTAssertEqual(nudge?.fireDate, date(9, 18))
    XCTAssertEqual(nudge?.category, NudgePlan.Category.shutdown)
    XCTAssertEqual(nudge?.userInfo[NudgePlan.Info.targets], "Update invoice template,Review open PRs")
  }

  func testShutdownWithManyTasksNamesTwo() {
    let ctx = context(now: date(9, 6), tasks: ["a", "b", "c", "d"].map { task($0, due: date(9)) })
    XCTAssertEqual(NudgePlan.shutdown(on: date(9), ctx)?.body, "Move “a”, “b” and 2 more to tomorrow?")
  }

  func testShutdownWithNothingLeftHasNoButtonAndDoneShutdownIsSilent() {
    let empty = NudgePlan.shutdown(on: date(9), context(now: date(9, 6)))
    XCTAssertEqual(empty?.title, "Close out the day")
    XCTAssertNil(empty?.category)

    XCTAssertNil(NudgePlan.shutdown(on: date(9), context(now: date(9, 6), lastShutdownDay: key(9))))
  }

  func testOverdueTasksOnlyCountForToday() {
    let ctx = context(now: date(9, 6), tasks: [task("late", due: date(8))])
    XCTAssertEqual(NudgePlan.tasksLeft(on: date(9), ctx).map(\.id), ["late"])
    XCTAssertTrue(NudgePlan.tasksLeft(on: date(10), ctx).isEmpty)
  }

  // MARK: Journal

  func testJournalNudgeOnlyWithoutAnEntryAndNeverPrefilled() {
    var preferences = NudgePreferences()
    preferences.journal.enabled = true
    let nudge = NudgePlan.journal(on: date(9), context(now: date(9, 6), preferences: preferences))
    XCTAssertEqual(nudge?.title, "Journal")
    XCTAssertEqual(nudge?.body, "Anything worth noting about today?")
    XCTAssertEqual(nudge?.fireDate, date(9, 21, 30))
    XCTAssertEqual(nudge?.category, NudgePlan.Category.journal)

    let written = context(now: date(9, 6), preferences: preferences, journal: [entry(on: date(9, 8))])
    XCTAssertNil(NudgePlan.journal(on: date(9), written))
  }

  // MARK: Defaults, weekends and the whole plan

  func testDefaultsAreQuiet() {
    let preferences = NudgePreferences()
    XCTAssertTrue(preferences.morningBrief.enabled)
    XCTAssertTrue(preferences.routinesAtRisk)
    XCTAssertTrue(preferences.eveningShutdown.enabled)
    XCTAssertFalse(preferences.journal.enabled)
    XCTAssertEqual(preferences.quietStart, ClockTime(hour: 22, minute: 0))
    XCTAssertEqual(preferences.quietEnd, ClockTime(hour: 7, minute: 0))
    XCTAssertTrue(preferences.quieterWeekends)
    XCTAssertTrue(preferences.mergeNearby)
  }

  func testPreferencesRoundTripAndFillGapsFromDefaults() {
    var preferences = NudgePreferences()
    preferences.journal = .init(enabled: true, time: ClockTime(hour: 20, minute: 15))
    XCTAssertEqual(NudgePreferences.decode(preferences.encoded), preferences)

    let partial = NudgePreferences.decode(#"{"routinesAtRisk":false}"#)
    XCTAssertFalse(partial.routinesAtRisk)
    XCTAssertTrue(partial.morningBrief.enabled)
    XCTAssertEqual(NudgePreferences.decode("not json"), NudgePreferences())
    XCTAssertEqual(NudgePreferences.decode(nil), NudgePreferences())
  }

  func testQuieterWeekendsKeepRoutinesAndJournalOnly() {
    var preferences = NudgePreferences()
    preferences.journal.enabled = true
    let walk = routine("walk", title: "Walk", schedule: .daily)
    // Saturday 12 December.
    let ctx = context(now: date(12, 6), preferences: preferences, tasks: [task("t", due: date(12))], routines: [walk])
    let saturday = NudgePlan.occurrences(ctx).filter { calendar.isDate($0.fireDate, inSameDayAs: date(12)) }
    XCTAssertEqual(Set(saturday.compactMap { $0.userInfo[NudgePlan.Info.kind] }), ["routine", "journal"])

    preferences.quieterWeekends = false
    let same = NudgePlan.occurrences(context(now: date(12, 6), preferences: preferences, tasks: [task("t", due: date(12))], routines: [walk]))
      .filter { calendar.isDate($0.fireDate, inSameDayAs: date(12)) }
    XCTAssertEqual(Set(same.compactMap { $0.userInfo[NudgePlan.Info.kind] }), ["brief", "routine", "shutdown", "journal"])
  }

  func testPlanCoversThreeDaysAndRespectsSwitches() {
    var preferences = NudgePreferences()
    preferences.routinesAtRisk = false
    preferences.eveningShutdown.enabled = false
    let ctx = context(now: date(7, 6), preferences: preferences, tasks: [task("t", due: date(7)), task("u", due: date(8)), task("v", due: date(9)), task("w", due: date(10))], routines: [routine(schedule: .daily)])
    let plan = NudgePlan.occurrences(ctx)
    XCTAssertEqual(plan.map(\.userInfo[NudgePlan.Info.kind]), ["brief", "brief", "brief"])
    XCTAssertEqual(plan.map(\.fireDate), [date(7, 7, 30), date(8, 7, 30), date(9, 7, 30)])
  }

  // MARK: Later and snooze

  func testSnoozedTaskComesBackUntilDone() {
    let later = [NudgePlan.laterKey(taskID: "t"): date(9, 15)]
    let open = NudgePlan.laterOccurrences(context(now: date(9, 14), tasks: [task("t", due: date(9, 14))], later: later))
    XCTAssertEqual(open.map(\.fireDate), [date(9, 15)])
    XCTAssertEqual(open.first?.category, NudgePlan.Category.task)

    let done = NudgePlan.laterOccurrences(context(now: date(9, 14), tasks: [task("t", due: date(9, 14), done: true)], later: later))
    XCTAssertTrue(done.isEmpty)
  }

  func testRoutineLaterDropsOnceMarked() {
    let gym = routine(schedule: .daily)
    let later = [NudgePlan.laterKey(routineID: "gym", day: key(9)): date(9, 19)]
    XCTAssertEqual(NudgePlan.laterOccurrences(context(now: date(9, 18), routines: [gym], later: later)).count, 1)
    XCTAssertTrue(NudgePlan.laterOccurrences(context(now: date(9, 18), routines: [gym], checks: [check(day: 9)], later: later)).isEmpty)
    XCTAssertTrue(NudgePlan.laterOccurrences(context(now: date(9, 20), routines: [gym], later: later)).isEmpty, "a past reminder is dropped")
  }

  // MARK: Shaping

  private func occurrence(_ id: String, at fire: Date, kind: NudgePlan.Kind = .brief, body: String? = "b") -> NotifiableOccurrence {
    NotifiableOccurrence(id: id, fireDate: fire, title: id, body: body, userInfo: [NudgePlan.Info.kind: kind.rawValue])
  }

  func testQuietHoursWrapMidnightAndShiftToTheirEnd() {
    let start = ClockTime(hour: 22, minute: 0)
    let end = ClockTime(hour: 7, minute: 0)
    XCTAssertEqual(NudgeShaping.shiftedOutOfQuietHours(date(9, 23), start: start, end: end, calendar: calendar), date(10, 7))
    XCTAssertEqual(NudgeShaping.shiftedOutOfQuietHours(date(9, 5), start: start, end: end, calendar: calendar), date(9, 7))
    XCTAssertEqual(NudgeShaping.shiftedOutOfQuietHours(date(9, 21, 59), start: start, end: end, calendar: calendar), date(9, 21, 59))
    XCTAssertEqual(NudgeShaping.shiftedOutOfQuietHours(date(9, 7), start: start, end: end, calendar: calendar), date(9, 7))
    XCTAssertFalse(NudgeShaping.isQuiet(date(9, 23), start: end, end: end, calendar: calendar), "equal ends mean no quiet hours")

    let daytime = NudgeShaping.isQuiet(date(9, 13), start: ClockTime(hour: 12, minute: 0), end: ClockTime(hour: 14, minute: 0), calendar: calendar)
    XCTAssertTrue(daytime)
  }

  func testShapeMergesWithinTenMinutesOfTheFirst() {
    var preferences = NudgePreferences()
    preferences.quietStart = ClockTime(hour: 0, minute: 0)
    preferences.quietEnd = ClockTime(hour: 0, minute: 0)
    let shaped = NudgeShaping.shape([
      occurrence("a", at: date(9, 9)),
      occurrence("b", at: date(9, 9, 10)),
      occurrence("c", at: date(9, 9, 11)),
      occurrence("d", at: date(9, 12)),
    ], preferences: preferences, now: date(9, 6), calendar: calendar)

    XCTAssertEqual(shaped.count, 3)
    XCTAssertEqual(shaped[0].title, "2 things for now")
    XCTAssertEqual(shaped[0].body, "a: b\nb: b")
    XCTAssertEqual(shaped[0].userInfo[NudgePlan.Info.kind], NudgePlan.Kind.merged.rawValue)
    XCTAssertNil(shaped[0].category)
    XCTAssertTrue(shaped[1].id.hasPrefix("c#"))
  }

  func testMergedTasksSayHowManyAreDue() {
    let merged = NudgeShaping.merge([occurrence("task:a", at: date(9, 9), kind: .task), occurrence("task:b", at: date(9, 9), kind: .task)])
    XCTAssertEqual(merged.first?.title, "2 tasks due")
  }

  func testShapeWithoutMergeKeepsEachAndShiftsQuietOnes() {
    var preferences = NudgePreferences()
    preferences.mergeNearby = false
    let shaped = NudgeShaping.shape([
      occurrence("night", at: date(9, 23)),
      occurrence("past", at: date(8, 21)),
      occurrence("a", at: date(10, 7)),
    ], preferences: preferences, now: date(9, 6), calendar: calendar)
    XCTAssertEqual(shaped.map(\.fireDate), [date(10, 7), date(10, 7)])
    XCTAssertEqual(shaped.count, 2, "a time already past is dropped")
  }

  func testIdentifierChangesWithTimeOrWordsOnly() {
    let base = occurrence("nudge:x", at: date(9, 9))
    let same = NudgeShaping.addressed(base)
    XCTAssertEqual(same.id, NudgeShaping.addressed(base).id)
    XCTAssertTrue(same.id.hasPrefix("nudge:x#"))
    XCTAssertNotEqual(same.id, NudgeShaping.addressed(occurrence("nudge:x", at: date(9, 10))).id)
    XCTAssertNotEqual(same.id, NudgeShaping.addressed(occurrence("nudge:x", at: date(9, 9), body: "changed")).id)
  }

  func testShapeCapsPendingNotifications() {
    var preferences = NudgePreferences()
    preferences.mergeNearby = false
    let many = (0..<80).map { occurrence("n\($0)", at: date(9, 8).addingTimeInterval(Double($0) * 60)) }
    XCTAssertEqual(NudgeShaping.shape(many, preferences: preferences, now: date(9, 6), calendar: calendar).count, NudgeShaping.pendingLimit)
  }

  func testStableHashIsFixed() {
    XCTAssertEqual(StableHash.hex(""), "811c9dc5")
    XCTAssertEqual(StableHash.hex("a"), "e40c292c")
  }

  // MARK: Task reminders carry their buttons

  func testTaskRemindersCarryButtonsExceptForMeetings() {
    let plain = TaskNotificationPlan.occurrences(for: [task("t", due: date(9, 14))], calendar: calendar)
    XCTAssertEqual(plain.first?.category, NudgePlan.Category.task)
    XCTAssertEqual(plain.first?.userInfo[NudgePlan.Info.target], "t")

    let event = TaskNotificationPlan.occurrences(for: [meeting("m", at: date(9, 14))], calendar: calendar)
    XCTAssertNil(event.first?.category)
  }

  func testEveryCategoryHasItsButtons() {
    let categories = Dictionary(uniqueKeysWithValues: NudgeResponder.categories.map { ($0.identifier, $0.actions.map(\.title)) })
    XCTAssertEqual(categories[NudgePlan.Category.task], ["Done", "Tomorrow", "Snooze 1 h"])
    XCTAssertEqual(categories[NudgePlan.Category.daily], ["Done", "Tomorrow", "Snooze 1 h"])
    XCTAssertEqual(categories[NudgePlan.Category.lastDay], ["Done", "Snooze 1 h"])
    XCTAssertEqual(categories[NudgePlan.Category.routine], ["Done", "Skip today", "Later"])
    XCTAssertEqual(categories[NudgePlan.Category.shutdown], ["Move all to tomorrow"])
    XCTAssertEqual(categories[NudgePlan.Category.journal], ["Write", "Not tonight"])
    XCTAssertEqual(categories[NudgePlan.Category.undo], ["Undo"])
  }
}
