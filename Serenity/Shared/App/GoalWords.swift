import Foundation

/// How a goal is spoken of on the new pages, for the iPhone and the Mac.
extension GoalReport {
  /// "€" goes before its number, "km" after it.
  var isMoney: Bool { GoalReport.isMoney(unit) }

  static func isMoney(_ unit: String) -> Bool {
    unit.count == 1 && unit.unicodeScalars.allSatisfy { $0.properties.generalCategory == .currencySymbol }
  }

  static func number(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(0...1))) }

  /// "€1,450", "3 km", "1 book".
  func said(_ amount: Double) -> String {
    if isMoney { return unit + GoalReport.number(amount) }
    let word = amount == 1 ? GoalReport.singular(unit) : unit
    return word.isEmpty ? GoalReport.number(amount) : "\(GoalReport.number(amount)) \(word)"
  }

  /// Counts among the goals that have a pace to keep now.
  var isCounted: Bool { kind != .area && goal.status == .active && !isPaused }

  /// Behind its pace, or without what it needs to have one.
  var isSlipping: Bool {
    if case .behind = pace { return true }
    return needsSetup
  }

  /// How it stands, in a few words.
  var standing: String {
    switch goal.status {
    case .completed: return kind == .area ? "Finished" : "Finished, with \(said(current))"
    case .paused: return "On hold"
    case .failed: return "Given up"
    case .active: break
    }
    if kind == .area {
      guard let daysQuiet else { return "Nothing yet" }
      if isQuiet { return "Quiet for \(daysQuiet) day\(daysQuiet == 1 ? "" : "s")" }
      return daysQuiet == 0 ? "Today" : daysQuiet == 1 ? "Yesterday" : "\(daysQuiet) days ago"
    }
    if needsSetup { return "Nothing counts toward it yet" }
    if isPaused { return "Paused this week" }
    switch pace {
    case .done: return "Done"
    case .ahead(let amount): return "\(said(amount)) ahead"
    case .onPace: return "On pace"
    case .behind(let amount): return "\(said(amount)) behind"
    case .untimed: return "\(said(current)) of \(said(target))"
    }
  }

  /// What the goal's numbers mean: where this rate lands, and what would get all the way.
  func outlook(now: Date = Date(), calendar: Calendar = .current) -> String? {
    guard kind != .area, !needsSetup, goal.status != .completed else { return nil }
    if case .done = pace { return "Done, with \(said(current))." }
    if isPaused { return "Paused until \(goal.config.pausedUntil?.formatted(.dateTime.weekday(.wide)) ?? "next week"). Missed days won't count as behind." }
    guard let windowEnd else { return "\(said(current)) of \(said(target)) so far." }
    let last = GoalReport.lastDay(of: windowEnd, kind: kind, calendar: calendar)
    let end = kind == .target ? periodEnd : last.formatted(.dateTime.day().month(.wide))
    let missing = target - current, days = windowEnd.timeIntervalSince(now) / 86_400
    guard days > 0 else { return "It ended on \(end), with \(said(missing)) to go." }
    let weekly = missing / max(1, days / 7), rounded = weekly > 20 ? (weekly / 5).rounded(.up) * 5 : target >= 15 ? (weekly * 10).rounded(.up) / 10 : weekly.rounded(.up)
    guard let projected else { return "Just started. \(said(rounded)) a week gets you there." }
    let step: Double = target > 500 ? 10 : 1, landing = (projected / step).rounded() * step
    if landing >= target { return "At this rate you get there before \(end)." }
    return "At this rate you land on \(said(landing)) by \(end). " + (days > 9 ? "\(said(rounded)) a week gets you all the way." : "\(said(missing)) to go.")
  }

  private var periodEnd: String {
    switch goal.config.timeframe {
    case .monthly: "the end of the month"
    case .daily: "tonight"
    case .weekly: "the end of the week"
    }
  }

  /// A week or month ends at the midnight after its last day.
  static func lastDay(of end: Date, kind: GoalKind, calendar: Calendar = .current) -> Date {
    kind == .target ? calendar.date(byAdding: .second, value: -1, to: end) ?? end : end
  }

  /// What moves it, when that is not the person.
  func source(projects: [ProjectEntity], routines: [RoutineEntity]) -> String {
    let project = goal.config.projectId.flatMap { id in projects.first { $0.id == id }?.name }
    let routine = goal.config.routineId.flatMap { id in routines.first { $0.id == id }?.title }
    if kind == .area {
      let watched = [goal.config.areaTag.map { "tagged \($0)" }, project.map { "in \($0)" }].compactMap { $0 }
      return watched.isEmpty ? "Counts what you log here." : "Counts anything \(watched.joined(separator: " or ")), and what you log here."
    }
    switch source {
    case .manual: return "You log it."
    case .projectTasks: return "Counts by itself: tasks you finish in \(project ?? "its project")."
    case .completedTasks: return "Counts by itself: every task you finish."
    case .routine: return "Counts by itself: days you keep \(routine ?? "its routine")."
    case .journalEntries: return "Counts by itself: journal entries."
    case .focusTime: return "Counts by itself: hours of focus."
    }
  }

  /// The amount one tap logs.
  var quickAmount: Double {
    if logsByOne { return 1 }
    let used = Set((goal.config.checkIns ?? []).map(\.amount).filter { $0 > 0 })
    if used.count == 1, let only = used.first { return only }
    return logPresets.count > 1 ? logPresets[1] : logPresets.first ?? 1
  }

  /// The latest first.
  var checkInsNewestFirst: [GoalCheckIn] { (goal.config.checkIns ?? []).sorted { $0.date > $1.date } }
}

/// A goal's line as plain numbers: across from 0 to 1 over its time, up from 0 to 1 over its height.
struct GoalChart: Equatable {
  /// What has happened, in steps.
  let steps: [CGPoint]
  let now: CGPoint
  /// Where the target lies.
  let target: CGFloat
  /// Where this rate ends.
  let landing: CGPoint?
  let start: Date
  let end: Date

  init?(_ report: GoalReport, now date: Date = Date(), calendar: Calendar = .current) {
    guard report.kind != .area, !report.needsSetup, let start = report.windowStart, let end = report.windowEnd, end > start, report.target > 0 else { return nil }
    let length = end.timeIntervalSince(start), projected = report.projected
    let top = max(report.target, report.current, min(projected ?? 0, report.target * 1.25)) * 1.06
    func x(_ date: Date) -> CGFloat { min(max(date.timeIntervalSince(start) / length, 0), 1) }
    func y(_ value: Double) -> CGFloat { min(max(value / top, 0), 1) }

    var steps: [CGPoint] = []
    for point in report.series {
      if let last = steps.last { steps.append(CGPoint(x: x(point.date), y: last.y)) }
      steps.append(CGPoint(x: x(point.date), y: y(point.value)))
    }
    self.steps = steps
    now = CGPoint(x: x(date), y: y(report.current))
    target = y(report.target)
    landing = projected.flatMap { x(date) < 0.98 && report.current < report.target ? CGPoint(x: 1, y: y($0)) : nil }
    self.start = start
    self.end = GoalReport.lastDay(of: end, kind: report.kind, calendar: calendar)
  }
}

/// A goal while it is made or changed.
struct GoalForm: Equatable {
  var draft: GoalDraft
  var targetText: String
  /// Nil for a new goal.
  let id: String?
  /// Until the person picks one, what counts follows the name as it is typed.
  private(set) var choseSource: Bool

  init(kind: GoalKind) {
    draft = GoalDraft()
    draft.kind = kind
    draft.target = 0
    targetText = ""
    id = nil
    choseSource = false
  }

  init(goal: GoalEntity) {
    draft = GoalDraft(goal: goal)
    let countsProject = draft.source == .projectTasks && goal.config.targetCount == nil
    targetText = countsProject ? "" : GoalReport.format(draft.target)
    id = goal.id
    choseSource = true
  }

  var target: Double? { Double(targetText.replacingOccurrences(of: ",", with: ".")).flatMap { $0 > 0 ? $0 : nil } }

  /// What to save, or nil while something is missing.
  var finished: GoalDraft? {
    guard !draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
    var done = draft
    done.target = target ?? 0
    if draft.kind == .area { return done }
    if draft.needsUnit || (draft.source == .projectTasks && draft.projectId == nil) || (draft.source == .routine && draft.routineId == nil) { return nil }
    let endsWithProject = draft.kind == .outcome && draft.source == .projectTasks && targetText.trimmingCharacters(in: .whitespaces).isEmpty
    return target != nil || endsWithProject ? done : nil
  }

  mutating func choose(_ source: GoalSource, routines: [RoutineEntity]) {
    choseSource = true
    take(source, routines: routines)
  }

  mutating func nameChanged(routines: [RoutineEntity]) {
    guard !choseSource, draft.kind != .area else { return }
    // Without a project chosen, only words in the name say anything about the source.
    take(draft.suggestedSource(routines: routines, projects: []), routines: routines)
  }

  private mutating func take(_ source: GoalSource, routines: [RoutineEntity]) {
    draft.source = source
    if source == .routine, draft.routineId == nil { draft.routineId = draft.matchingRoutine(in: routines)?.id }
  }

  static func title(_ source: GoalSource) -> String {
    switch source {
    case .manual: "I log it"
    case .projectTasks: "Tasks I finish in a project"
    case .completedTasks: "Any task I finish"
    case .routine: "Days I keep a routine"
    case .focusTime: "Hours of focus"
    case .journalEntries: "Journal entries"
    }
  }

  static let sources: [GoalSource] = [.manual, .projectTasks, .completedTasks, .routine, .focusTime, .journalEntries]

  static func title(_ kind: GoalKind) -> String {
    switch kind {
    case .outcome: "Finish something"
    case .target: "Do it again and again"
    case .area: "Keep it alive"
    }
  }

  static func example(_ kind: GoalKind) -> String {
    switch kind {
    case .outcome: "By a day, like 12 books this year"
    case .target: "Every week or month, like 40 km"
    case .area: "No number. It tells you when it goes quiet"
    }
  }
}

extension AppState {
  /// The goals on pace now, out of those that have one to keep.
  func goalsOnPace(now: Date = Date()) -> (onPace: Int, all: Int) {
    let counted = goalReports(now: now).filter(\.isCounted)
    return (counted.filter { !$0.isSlipping }.count, counted.count)
  }

  /// Adds the goal, or changes the one it was made from, with Undo.
  func save(_ form: GoalForm) async {
    guard let draft = form.finished else { return }
    let name = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
    if let id = form.id {
      await undoable("\(name) changed", [.goal(id)]) { await self.updateGoal(id: id, with: draft) }
    } else {
      let id = UUID().uuidString
      await undoable("Added \(name)", [.goal(id)]) { await self.createGoal(draft, id: id) }
    }
  }

  /// One change to a goal, with Undo.
  func changeGoal(_ goal: GoalEntity, _ message: String, _ change: (inout GoalDraft) -> Void) async {
    var draft = GoalDraft(goal: goal)
    let before = draft
    change(&draft)
    guard draft != before else { return }
    let changed = draft
    await undoable(message, [.goal(goal.id)]) { await self.updateGoal(id: goal.id, with: changed) }
  }
}
