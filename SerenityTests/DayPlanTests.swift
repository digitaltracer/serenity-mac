import XCTest
@testable import SerenityMac

final class DayPlanTests: XCTestCase {
  private var calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    calendar.firstWeekday = 2
    return calendar
  }()

  /// Monday 7 December 2026.
  private func date(_ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
    calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
  }

  private func task(_ id: String, due: Date?, done: Bool = false, tags: [String] = [], created: Int = 1) -> TaskEntity {
    TaskEntity(id: id, title: id, description: nil, completed: done, completedAt: nil, priority: .medium, dueDate: due, projectId: nil, tags: tags, createdAt: date(created), updatedAt: date(created), subtasks: [], recurring: nil, userId: nil)
  }

  private func meeting(_ title: String, _ start: Date, _ end: Date, people: Int = 3) -> TaskEntity {
    task(title, due: start, tags: [TodayBriefing.calendarTag, "google-event-\(title)"] + CalendarEventInfo.tags(end: end, otherAttendees: people))
  }

  private func block(_ id: String, _ start: Date, _ end: Date, status: FocusBlockStatus = .planned, taskIds: [String] = []) -> FocusBlockEntity {
    FocusBlockEntity(id: id, title: id, start: start, end: end, goalId: nil, taskIds: taskIds, status: status, startedAt: nil, finishedAt: nil, loggedMinutes: 0, createdAt: date(1), updatedAt: date(1))
  }

  private var boardDay: [TaskEntity] {
    [
      meeting("Stand-up", date(7, 10), date(7, 10, 15)),
      meeting("Design sync", date(7, 13), date(7, 14), people: 5),
      meeting("1:1 with manager", date(7, 16), date(7, 16, 30), people: 1),
      task("Fix Known Lead tagging", due: date(7), tags: ["top-2026-12-07"]),
      task("Review open PRs", due: date(7)),
    ]
  }

  // MARK: Event details

  func testEventDetailsRoundTripThroughTags() {
    let event = meeting("Sync", date(7, 13), date(7, 14, 30), people: 4)
    XCTAssertEqual(CalendarEventInfo.end(of: event), date(7, 14, 30))
    XCTAssertEqual(CalendarEventInfo.otherAttendees(of: event), 4)
    XCTAssertTrue(event.tags.filter(CalendarEventInfo.isDetailTag).count == 2)
  }

  func testOldEventsFallBackToAnHour() {
    let old = task("Old", due: date(7, 9), tags: [TodayBriefing.calendarTag])
    XCTAssertEqual(CalendarEventInfo.end(of: old), date(7, 10))
    XCTAssertNil(CalendarEventInfo.otherAttendees(of: old))
  }

  func testPlanUsesTheRealEventEnd() {
    let plan = TodayBriefing.planItems(tasks: [meeting("Long", date(7, 9), date(7, 11))], focusBlocks: [], day: date(7), now: date(7, 8), calendar: calendar)
    XCTAssertEqual(plan.timed.first?.end, date(7, 11))
  }

  // MARK: Proposals

  func testBoardDayProposesTheTwoLongestStretches() {
    let proposals = DayPlanner.proposals(
      on: date(7), now: date(7, 8, 30), tasks: boardDay, focusBlocks: [],
      topThreeIDs: ["Fix Known Lead tagging"], calendar: calendar
    )

    XCTAssertEqual(proposals.map(\.title), ["Fix Known Lead tagging", "Review open PRs"])
    XCTAssertEqual(proposals.map(\.start), [date(7, 10, 30), date(7, 14, 15)])
    XCTAssertEqual(proposals.map(\.end), [date(7, 12), date(7, 15, 45)])
    XCTAssertEqual(proposals.map(\.reason), [.topThree, .dueToday])
    XCTAssertEqual(proposals.map(\.after), ["Stand-up", "Design sync"])
  }

  func testProposalsStartAfterNowAndSkipTasksAlreadyFocused() {
    let booked = block("b", date(7, 10, 30), date(7, 12), taskIds: ["Fix Known Lead tagging"])
    let proposals = DayPlanner.proposals(
      on: date(7), now: date(7, 14, 20), tasks: boardDay, focusBlocks: [booked],
      topThreeIDs: ["Fix Known Lead tagging"], calendar: calendar
    )
    XCTAssertEqual(proposals.map(\.title), ["Review open PRs"])
    XCTAssertEqual(proposals.first?.start, date(7, 14, 30), "equal stretches go to the earlier one")
  }

  func testNothingToFocusOnOrNoRoomMeansNoProposals() {
    XCTAssertTrue(DayPlanner.proposals(on: date(7), now: date(7, 8), tasks: [meeting("All day", date(7, 9), date(7, 18))] + [task("t", due: date(7))], focusBlocks: [], topThreeIDs: [], calendar: calendar).isEmpty)
    XCTAssertTrue(DayPlanner.proposals(on: date(7), now: date(7, 8), tasks: [], focusBlocks: [], topThreeIDs: [], calendar: calendar).isEmpty)
    XCTAssertTrue(DayPlanner.proposals(on: date(7), now: date(7, 18, 30), tasks: boardDay, focusBlocks: [], topThreeIDs: [], calendar: calendar).isEmpty)
  }

  func testCandidatesRunTopThreeThenDueThenOverdueAndLeaveOutEvents() {
    let tasks = [
      task("late", due: date(5)),
      task("due", due: date(7)),
      task("top", due: date(9), tags: ["top-2026-12-07"]),
      task("done", due: date(7), done: true),
      meeting("m", date(7, 9), date(7, 10)),
      task("snoozed", due: date(7), tags: [Snooze.tag(until: date(8), calendar: calendar)]),
    ]
    let picks = DayPlanner.candidates(tasks: tasks, topThreeIDs: ["top"], day: date(7), calendar: calendar)
    XCTAssertEqual(picks.map(\.task.id), ["top", "due", "late"])
    XCTAssertEqual(picks.map(\.reason), [.topThree, .dueToday, .overdue])
  }

  func testAtMostThreeBlocks() {
    let tasks = (1...5).map { task("t\($0)", due: date(7)) }
    XCTAssertEqual(DayPlanner.proposals(on: date(7), now: date(7, 8), tasks: tasks, focusBlocks: [], topThreeIDs: [], calendar: calendar).count, 3)
  }

  func testSlotsKeepFifteenMinutesClearAndCapAtNinety() {
    let busy = [DayPlanner.Busy(interval: DateInterval(start: date(7, 9), end: date(7, 10)), title: "A", isMeeting: true)]
    let window = DateInterval(start: date(7, 9), end: date(7, 13))
    let slots = DayPlanner.slots(busy: busy, window: window, limit: 5)
    XCTAssertEqual(slots.map(\.0), [
      DateInterval(start: date(7, 10, 15), end: date(7, 11, 45)),
      DateInterval(start: date(7, 12), end: date(7, 13)),
    ])
    XCTAssertEqual(slots.first?.after, "A")
  }

  // MARK: Re-planning

  func testAMeetingMovedOntoABookedBlockOffersTheNextSlot() {
    var tasks = boardDay
    tasks[1] = meeting("Design sync", date(7, 14, 30), date(7, 15, 30), people: 5)
    let booked = block("Review open PRs", date(7, 14, 15), date(7, 15, 45))
    let moves = DayPlanner.moves(on: date(7), now: date(7, 9), tasks: tasks, focusBlocks: [booked], calendar: calendar)

    XCTAssertEqual(moves.count, 1)
    XCTAssertEqual(moves.first?.meeting, "Design sync")
    XCTAssertEqual(moves.first?.to, DateInterval(start: date(7, 10, 30), end: date(7, 12)))
  }

  func testNoMoveWithoutAClashOrOnceStarted() {
    let booked = block("b", date(7, 10, 30), date(7, 12))
    XCTAssertTrue(DayPlanner.moves(on: date(7), now: date(7, 9), tasks: boardDay, focusBlocks: [booked], calendar: calendar).isEmpty)
    let clashing = block("c", date(7, 13), date(7, 14), status: .running)
    XCTAssertTrue(DayPlanner.moves(on: date(7), now: date(7, 9), tasks: boardDay, focusBlocks: [clashing], calendar: calendar).isEmpty)
  }

  // MARK: Plan my day nudge

  private func context(now: Date, preferences: NudgePreferences, tasks: [TaskEntity], blocks: [FocusBlockEntity] = [], dismissed: String? = nil) -> NudgePlan.Context {
    NudgePlan.Context(
      now: now, preferences: preferences, tasks: tasks, routines: [], routineChecks: [], journalEntries: [],
      focusBlocks: blocks, lastShutdownDay: nil, planDismissedDay: dismissed, calendar: calendar, locale: Locale(identifier: "en_US_POSIX")
    )
  }

  private var planOn: NudgePreferences {
    var preferences = NudgePreferences()
    preferences.planDay.enabled = true
    return preferences
  }

  func testPlanDayIsOffByDefault() {
    XCTAssertFalse(NudgePreferences().planDay.enabled)
    XCTAssertEqual(NudgePreferences().planDay.time, ClockTime(hour: 8, minute: 30))
  }

  func testPlanDayNudgeCarriesTheExactSlots() throws {
    let nudge = try XCTUnwrap(NudgePlan.planDay(on: date(7), context(now: date(7, 6), preferences: planOn, tasks: boardDay)))
    XCTAssertEqual(nudge.title, "2 focus blocks fit today")
    XCTAssertEqual(nudge.fireDate, date(7, 8, 30))
    XCTAssertEqual(nudge.category, NudgePlan.Category.plan)
    XCTAssertTrue(nudge.body?.hasSuffix("Book both?") == true)

    let slots = NudgePlan.decodeProposals(nudge.userInfo[NudgePlan.Info.targets])
    XCTAssertEqual(slots.map(\.taskId), ["Fix Known Lead tagging", "Review open PRs"])
    XCTAssertEqual(slots.first?.interval, DateInterval(start: date(7, 10, 30), end: date(7, 12)))
  }

  func testPlanDayRespectsDismissalAndWeekends() {
    XCTAssertNil(NudgePlan.planDay(on: date(7), context(now: date(7, 6), preferences: planOn, tasks: boardDay, dismissed: "2026-12-07")))
    // Saturday 12 December with quieter weekends.
    let weekend = NudgePlan.occurrences(context(now: date(12, 6), preferences: planOn, tasks: [task("t", due: date(12))]))
      .filter { calendar.isDate($0.fireDate, inSameDayAs: date(12)) }
    XCTAssertFalse(weekend.contains { $0.userInfo[NudgePlan.Info.kind] == NudgePlan.Kind.plan.rawValue })
  }

  func testBookedBlocksTapYouWhenTheyStart() {
    let booked = block("Fix", date(7, 10, 30), date(7, 12))
    let starts = NudgePlan.focusStarts(on: date(7), context(now: date(7, 6), preferences: planOn, tasks: [], blocks: [booked, block("done", date(7, 9), date(7, 9, 30), status: .done)]))
    XCTAssertEqual(starts.map(\.title), ["Focus: Fix"])
    XCTAssertEqual(starts.first?.fireDate, date(7, 10, 30))
    XCTAssertEqual(starts.first?.category, NudgePlan.Category.focus)
    XCTAssertEqual(starts.first?.userInfo[NudgePlan.Info.target], "Fix")
  }

  // MARK: Meeting follow-ups

  func testFollowUpOnlyForTimedMeetingsWithOtherPeople() {
    XCTAssertNotNil(MeetingFollowUp(meeting("Design sync", date(7, 13), date(7, 14), people: 4), calendar: calendar))
    XCTAssertNil(MeetingFollowUp(meeting("Block", date(7, 13), date(7, 14), people: 0), calendar: calendar), "your own block")
    XCTAssertNil(MeetingFollowUp(task("Old import", due: date(7, 13), tags: [TodayBriefing.calendarTag]), calendar: calendar), "no attendee count known")
    XCTAssertNil(MeetingFollowUp(meeting("All day", date(7), date(8), people: 3), calendar: calendar))
    XCTAssertNil(MeetingFollowUp(task("A task", due: date(7, 13)), calendar: calendar))
  }

  func testFollowUpTagAndDetail() throws {
    let followUp = try XCTUnwrap(MeetingFollowUp(meeting("Design sync", date(7, 13), date(7, 14), people: 4), calendar: calendar))
    XCTAssertEqual(followUp.tag, "meeting-Design sync")
    XCTAssertEqual(followUp.note, "From Design sync")
    XCTAssertTrue(followUp.detail.hasSuffix("· 5 people"))
  }

  func testFollowUpNudgeFiresAsTheMeetingEndsAndStaysQuietDuringFocus() {
    var preferences = NudgePreferences()
    XCTAssertFalse(preferences.meetingFollowUps)
    preferences.meetingFollowUps = true
    let tasks = [meeting("Design sync", date(7, 13), date(7, 14), people: 4), meeting("Solo", date(7, 15), date(7, 16), people: 0)]

    let nudges = NudgePlan.followUps(on: date(7), context(now: date(7, 6), preferences: preferences, tasks: tasks))
    XCTAssertEqual(nudges.map(\.title), ["Design sync just ended"])
    XCTAssertEqual(nudges.first?.fireDate, date(7, 14))
    XCTAssertEqual(nudges.first?.category, NudgePlan.Category.followUp)
    XCTAssertEqual(nudges.first?.userInfo[NudgePlan.Info.target], "Design sync")

    let focusing = block("f", date(7, 13, 30), date(7, 14, 30), status: .running)
    XCTAssertTrue(NudgePlan.followUps(on: date(7), context(now: date(7, 6), preferences: preferences, tasks: tasks, blocks: [focusing])).isEmpty)
  }

  // MARK: Stand-up ready

  private func finished(_ id: String, at time: Date, tags: [String] = []) -> TaskEntity {
    var done = task(id, due: time, done: true, tags: tags)
    done.completedAt = time
    return done
  }

  private var standupOn: NudgePreferences {
    var preferences = NudgePreferences()
    preferences.standupReady = true
    return preferences
  }

  func testStandupPrefersAMeetingNamedLikeOne() {
    let tasks = [meeting("Design sync", date(8, 9), date(8, 9, 30)), meeting("Daily Stand-up", date(8, 10), date(8, 10, 15))]
    XCTAssertEqual(NudgePlan.standupMeeting(on: date(8), context(now: date(8, 6), preferences: standupOn, tasks: tasks))?.title, "Daily Stand-up")
    XCTAssertEqual(NudgePlan.standupMeeting(on: date(8), context(now: date(8, 6), preferences: standupOn, tasks: [tasks[0]]))?.title, "Design sync")
  }

  func testStandupReadyFiresFifteenMinutesBeforeWithWhatItWasDraftedFrom() throws {
    let tasks = [
      meeting("Stand-up", date(8, 10), date(8, 10, 15)),
      finished("Ship the importer", at: date(7, 15)),
      finished("Fix lead dedupe", at: date(7, 16), tags: ["github", "pull-request"]),
    ]
    let nudge = try XCTUnwrap(NudgePlan.standupReady(on: date(8), context(now: date(8, 6), preferences: standupOn, tasks: tasks)))
    XCTAssertEqual(nudge.title, "Stand-up is ready")
    XCTAssertEqual(nudge.fireDate, date(8, 9, 45))
    XCTAssertEqual(nudge.category, NudgePlan.Category.standup)
    XCTAssertEqual(
      nudge.body?.replacingOccurrences(of: "\u{202F}", with: " "),
      "Drafted from 1 finished task and 1 pull request. Stand-up starts at 10:00 AM."
    )
  }

  func testNoStandupNudgeWithoutAMeetingOrAnythingToSay() {
    XCTAssertNil(NudgePlan.standupReady(on: date(8), context(now: date(8, 6), preferences: standupOn, tasks: [finished("x", at: date(7, 15))])))
    XCTAssertNil(NudgePlan.standupReady(on: date(8), context(now: date(8, 6), preferences: standupOn, tasks: [meeting("Stand-up", date(8, 10), date(8, 10, 15))])))
    XCTAssertFalse(NudgePreferences().standupReady)
  }

  func testStandupLaterComesBackOnce() {
    let later = [NudgePlan.laterKey(standupDay: "2026-12-08"): date(8, 9, 55)]
    let ctx = NudgePlan.Context(now: date(8, 9, 46), preferences: standupOn, tasks: [], routines: [], routineChecks: [], journalEntries: [], focusBlocks: [], lastShutdownDay: nil, laterReminders: later, calendar: calendar)
    XCTAssertEqual(NudgePlan.laterOccurrences(ctx).map(\.fireDate), [date(8, 9, 55)])
  }

  func testPlanAndFocusButtons() {
    let categories = Dictionary(uniqueKeysWithValues: NudgeResponder.categories.map { ($0.identifier, $0.actions.map(\.title)) })
    XCTAssertEqual(categories[NudgePlan.Category.plan], ["Book"])
    XCTAssertEqual(categories[NudgePlan.Category.focus], ["Start", "Not now"])
    XCTAssertEqual(categories[NudgePlan.Category.followUp], ["Say it", "Nothing"])
    XCTAssertEqual(categories[NudgePlan.Category.standup], ["Open", "Later"])
  }

  func testThePlanningWindowFollowsTheUsersDay() {
    let hours = DayHours(start: ClockTime(hour: 7, minute: 30), end: ClockTime(hour: 15, minute: 0))
    let window = DayPlanner.window(on: date(7), now: date(7, 6), hours: hours, calendar: calendar)
    XCTAssertEqual(window, DateInterval(start: date(7, 7, 30), end: date(7, 15)))
    XCTAssertNil(DayPlanner.window(on: date(7), now: date(7, 15), hours: hours, calendar: calendar), "nothing after the day ends")
    XCTAssertEqual(DayPlanner.window(on: date(7), now: date(7, 6), calendar: calendar)?.end, date(7, 18), "9 to 6 by default")
    let proposals = DayPlanner.proposals(on: date(7), now: date(7, 6), tasks: boardDay, focusBlocks: [], topThreeIDs: [], hours: hours, calendar: calendar)
    XCTAssertFalse(proposals.isEmpty)
    XCTAssertTrue(proposals.allSatisfy { $0.start >= date(7, 7, 30) && $0.end <= date(7, 15) })
  }
}
