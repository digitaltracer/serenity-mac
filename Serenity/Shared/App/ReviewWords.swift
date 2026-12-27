import Foundation

/// The weekly review as both devices show it: four steps, each with its number, and the words around them.
struct ReviewPage {
  enum Step: String, CaseIterable { case happened, open, goals, next }

  /// One day of the week: hours of focus beside hours of meetings.
  struct Bar: Equatable, Identifiable {
    let date: Date
    let focus: Double
    let meetings: Double
    var id: Date { date }
  }

  /// One number against a usual week.
  struct Measure: Equatable, Identifiable {
    let title: String
    let value: String
    let note: String
    var id: String { title }
  }

  let recap: WeeklyRecap
  let review: WeeklyReviewEntity?
  let format: RecapFormat
  let bars: [Bar]

  init(recap: WeeklyRecap, review: WeeklyReviewEntity?, tasks: [TaskEntity], format: RecapFormat = RecapFormat(calendar: WeeklyReview.calendar, locale: .current)) {
    self.recap = recap
    self.review = review
    self.format = format
    let byID = Dictionary(tasks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    bars = recap.days.map { day in
      Bar(date: day.date, focus: day.focusHours, meetings: day.calendar.reduce(0) { $0 + (byID[$1.id].map { TaskLength.minutes(of: $0) } ?? TaskLength.usualMinutes) / 60 })
    }
  }

  var isFinished: Bool { review?.completedAt != nil }
  private var payload: WeeklyReviewPayload { review?.payload ?? WeeklyReviewPayload() }

  /// "21 to 27 December".
  var range: String { Self.range(recap.weekStart) }

  static func range(_ start: Date) -> String {
    let last = WeeklyReview.calendar.date(byAdding: .day, value: 6, to: start) ?? start
    return DeskClock.span(start, last, calendar: WeeklyReview.calendar)
  }

  var findings: [WeeklyFinding] {
    let hidden = Set(payload.feedback.map(\.findingId))
    return (payload.preparedAt != nil ? payload.findings : recap.findings).filter { !hidden.contains($0.id) }
  }

  var hidden: [WeeklyFinding] {
    let hidden = Set(payload.feedback.map(\.findingId))
    return payload.findings.filter { hidden.contains($0.id) }
  }

  var undecided: Int { isFinished ? 0 : recap.carryOver.filter { payload.carry[$0.taskId] == nil }.count }

  var goals: [WeeklyRecap.GoalChange] { recap.goals }

  /// The number and what it counts, for a step's tile.
  func number(_ step: Step) -> (number: String, unit: String?) {
    switch step {
    case .happened: return ("\(recap.tasks.done)", nil)
    case .open: return ("\(undecided)", nil)
    case .goals:
      let counted = goals.filter { $0.kind != .area && !$0.isPaused && !$0.needsSetup }
      return ("\(counted.filter { !Self.isBehind($0) }.count)", counted.isEmpty ? nil : "of \(counted.count)")
    case .next: return ("\(payload.picks.count)", "of 3")
    }
  }

  static func isBehind(_ goal: WeeklyRecap.GoalChange) -> Bool {
    if case .behind = goal.after.pace { return true }
    return false
  }

  /// "13 finished, 5 to settle", for the line that opens it.
  var note: String {
    guard !isFinished else { return "Finished for this week" }
    return "\(recap.tasks.done) finished, \(undecided == 0 ? "nothing to settle" : "\(undecided) to settle")"
  }

  // MARK: What happened

  static func hours(_ hours: Double) -> String { WeeklyRecap.FocusMetric.shown(hours).formatted(.number.precision(.fractionLength(0...1))) }

  var measures: [Measure] {
    var all: [Measure] = []
    let projects = recap.tasks.byProject.prefix(3).map { "\($0.name) \($0.count)" }
    all.append(Measure(title: "Tasks finished", value: "\(recap.tasks.done)", note: [usual(recap.tasks.baseline), projects.isEmpty ? nil : format.list(projects)].compactMap { $0 }.joined(separator: ". ")))
    let focus = recap.focus
    let short = focus.missing.flatMap { $0 > 0 ? "\(Self.hours($0)) h short of \(Self.hours(focus.target ?? 0))" : "Target met" }
    let quiet = focus.emptyDays.isEmpty || focus.emptyDays.count > 3 ? nil : "Nothing on \(format.dayList(focus.emptyDays))"
    all.append(Measure(title: "Focus", value: "\(Self.hours(focus.hours)) h", note: [short, usual(focus.baseline, " h"), quiet].compactMap { $0 }.joined(separator: ". ")))
    for routine in recap.routines.sorted(by: { ($0.missed.count, $0.expected) > ($1.missed.count, $1.expected) }) {
      let missed = routine.missed.isEmpty ? nil : routine.done == 0 ? "Not once" : "Missed \(format.dayList(routine.missed))"
      all.append(Measure(title: routine.title, value: "\(routine.done) of \(routine.expected)", note: [missed, usual(routine.baseline)].compactMap { $0 }.joined(separator: ". ")))
    }
    return all
  }

  private func usual(_ value: Double?, _ unit: String = "") -> String? { value.map { "Usually \(Self.hours($0))\(unit)" } }

  struct Line: Equatable, Identifiable {
    enum Kind { case done, focus, meeting, journal }
    let id: String
    let kind: Kind
    let title: String
    let note: String
  }

  /// Everything on one day of the week.
  func lines(_ day: WeeklyRecap.Day) -> [Line] {
    let finished = Set(day.done.map(\.title))
    func time(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }
    // A task finished in its own focus is one line.
    return day.done.map { item in
      let hours = day.sessions.filter { $0.title == item.title }.reduce(0) { $0 + $1.hours }
      return Line(id: "t" + item.id, kind: .done, title: item.title, note: hours > 0 ? "\(Self.hours(hours)) h of focus" : time(item.date))
    }
      + day.sessions.filter { !finished.contains($0.title) }.map { Line(id: "s" + $0.id, kind: .focus, title: $0.title, note: "\(Self.hours($0.hours)) h of focus") }
      + day.calendar.map { Line(id: "c" + $0.id, kind: .meeting, title: $0.title, note: time($0.date)) }
      + (recap.usedJournal ? day.journal.map { Line(id: "j" + $0.id, kind: .journal, title: "“\($0.excerpt)”", note: "") } : [])
  }

  var sources: String {
    let counts = recap.sources
    let parts = [(counts.tasks, "finished task", "finished tasks"), (counts.sessions, "focus session", "focus sessions"), (counts.calendar, "meeting", "meetings"), (counts.routineChecks, "routine tick", "routine ticks"), (recap.usedJournal ? counts.journal : 0, "journal entry", "journal entries")]
      .filter { $0.0 > 0 }.map { "\($0.0) \($0.0 == 1 ? $0.1 : $0.2)" }
    return parts.isEmpty ? "Nothing was counted" : "Counted from \(StandupWords.list(parts))"
  }

  // MARK: Goals

  func line(_ goal: WeeklyRecap.GoalChange) -> String {
    if goal.kind == .area {
      guard let last = goal.lastActivity else { return "Nothing yet" }
      return "Last on \(format.date(last))"
    }
    if goal.needsSetup { return "Nothing counts toward it yet" }
    if goal.isPaused { return "Paused this week" }
    let gained = goal.after.current - goal.before.current, unit = goal.unit
    func said(_ value: Double) -> String { GoalReport.isMoney(unit) ? unit + GoalReport.number(value) : [GoalReport.number(value), value == 1 ? GoalReport.singular(unit) : unit].filter { !$0.isEmpty }.joined(separator: " ") }
    let status: String
    switch goal.after.pace {
    case .done: status = "Done"
    case .ahead(let by): status = "\(said(by)) ahead"
    case .behind(let by): status = "\(said(by)) behind"
    case .onPace: status = "On pace"
    case .untimed: status = "\(said(goal.after.current)) of \(said(goal.after.target))"
    }
    return "\(status). \(gained > 0 ? "\(said(gained)) that week" : "Nothing that week")"
  }

  // MARK: Next week

  var suggestions: [WeeklyReviewPayload.Pick] {
    let acted = Set(payload.liveActions.compactMap(\.findingId)), picked = Set(payload.picks.map(\.id))
    return WeeklyReview.suggestedPicks(findings: findings.filter { !acted.contains($0.id) }, carryOver: recap.carryOver, format: format).filter { !picked.contains($0.id) }
  }

  static func ownPick(_ title: String) -> WeeklyReviewPayload.Pick {
    WeeklyReviewPayload.Pick(id: "own:\(UUID().uuidString)", title: title, context: "Your own", effect: "A task for today, in today's top three", findingId: nil, taskId: nil)
  }

  var journalLines: [WeeklyRecap.Line] { recap.moved + recap.stalled }

  /// What finishing the review changed.
  var changes: [String] {
    let booked = payload.liveActions.filter { if case .bookFocus = $0.action { true } else { false } }
    func count(_ choice: WeeklyReviewPayload.CarryChoice) -> Int { payload.carry.values.filter { $0 == choice }.count }
    return [
      payload.picks.isEmpty ? nil : "\(payload.picks.count) in today's top three",
      booked.isEmpty ? nil : StandupWords.list(booked.map(\.title)),
      count(.monday) == 0 ? nil : "\(count(.monday)) moved to the day of the review",
      count(.thisWeek) == 0 ? nil : "\(count(.thisWeek)) moved to the end of the week",
      count(.someday) == 0 ? nil : "\(count(.someday)) kept for someday",
      count(.drop) == 0 ? nil : "\(count(.drop)) let go",
      payload.pausedGoalIds.isEmpty ? nil : "\(payload.pausedGoalIds.count) goal\(payload.pausedGoalIds.count == 1 ? "" : "s") paused for the week",
      payload.journalEntryId == nil ? nil : "An entry in the journal, with the \(payload.keptLines.count) lines you kept",
      payload.liveActions.isEmpty ? nil : "Today asks on Wednesday whether the changes held",
    ].compactMap { $0 }
  }

  /// What was accepted from a finding, said back.
  static func accepted(_ action: WeeklyAction, remindersOn: Bool, format: RecapFormat) -> String {
    switch action {
    case .bookFocus: return "Booked. It is on Today, and on Wednesday it asks whether it held."
    case .firstOnToday: return "It is first on Today."
    case .lateEveningReminder(_, let hour, let minute): return "After a late evening it reminds you at \(hour):\(String(format: "%02d", minute))\(remindersOn ? "" : ", once reminders are on in Settings")."
    case .scheduleTask(_, let day): return "Planned for \(format.weekday(day))."
    case .pauseGoal: return "Paused for this week."
    }
  }

  static func summary(_ old: WeeklyReviewEntity) -> String {
    "\(old.payload.snapshot.tasksDone) finished, \(hours(old.payload.snapshot.focusHours)) h of focus"
  }
}

extension AppState {
  /// The week the review is about now, prepared or not.
  func reviewPage(now: Date = Date()) -> ReviewPage {
    let start = WeeklyReview.reviewedWeekStart(for: now)
    return ReviewPage(recap: weeklyRecap(weekStart: start, now: now), review: weeklyReview(forWeek: WeeklyReview.weekKey(forWeekStart: start)), tasks: tasks)
  }

  /// How the changes from the review before went.
  func lastReviewLine(before page: ReviewPage) -> String? {
    guard let start = WeeklyReview.calendar.date(byAdding: .day, value: -7, to: page.recap.weekStart) else { return nil }
    return weeklyReview(forWeek: WeeklyReview.weekKey(forWeekStart: start)).flatMap(WeeklyReview.loopLine)
  }

  /// The task of a finding about something stuck, when it reads like a message somebody waits for.
  func draftableTask(of finding: WeeklyFinding) -> String? {
    guard finding.kind == .stuckTask, let task = tasks.first(where: { $0.id == finding.subjectId }), WeeklyRecap.looksLikeMessage(task.title) else { return nil }
    return task.id
  }
}
