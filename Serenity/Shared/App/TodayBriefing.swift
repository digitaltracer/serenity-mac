import Foundation

/// Something on Today that needs a decision, with the reason it is there rather than a count of
/// how late it is.
struct AttentionItem: Identifiable, Equatable {
  enum Destination: Equatable {
    case inbox
    case overdue
    case goal(String)
    case routine(String)
    case slackProposals
    case standup
    case shutdown
    case weeklyReview
  }

  let id: String
  let title: String
  let reason: String
  let actionTitle: String
  let destination: Destination
  /// Amber when a goal or habit is at stake; plain when it is housekeeping.
  let isUrgent: Bool
}

struct PlanItem: Identifiable, Equatable {
  enum Kind: Equatable {
    case calendar
    case task
    case focus
  }

  let id: String
  let title: String
  let start: Date
  let end: Date
  let kind: Kind
  let isDone: Bool
  var column = 0
  var columns = 1
}

enum TodayBriefing {
  /// Timed tasks have no length of their own; this is how tall they draw on the plan.
  static let defaultTaskMinutes: Double = 30
  static let calendarTag = "google-calendar"

  static func greeting(now: Date = Date(), calendar: Calendar = .current) -> String {
    switch calendar.component(.hour, from: now) {
    case 5..<12:
      return "Good morning"
    case 12..<17:
      return "Good afternoon"
    default:
      return "Good evening"
    }
  }

  static func isSlipping(_ summary: RoutineSummary) -> Bool {
    guard summary.unit == .days else { return false }
    let past = summary.lastSevenDays.dropLast().filter { $0 == .done || $0 == .missed || $0 == .skipped }
    return past.suffix(3).filter { $0 == .missed }.count >= 2
  }

  static func attentionItems(
    inboxCount: Int,
    overdueCount: Int,
    goalReports: [GoalReport],
    routineSummaries: [RoutineSummary],
    pendingProposals: Int,
    standupPending: Int,
    shutdownDue: Bool = false,
    weeklyReviewDue: Bool = false,
    inboxTitles: [String] = []
  ) -> [AttentionItem] {
    var items: [AttentionItem] = []

    if shutdownDue {
      items.append(AttentionItem(
        id: "shutdown",
        title: "Close out the day",
        reason: "Settle today's open tasks, pick tomorrow's top three, one line for the journal.",
        actionTitle: "Start shutdown",
        destination: .shutdown,
        isUrgent: false
      ))
    }

    if weeklyReviewDue {
      items.append(AttentionItem(
        id: "weekly-review",
        title: "Your weekly review is ready",
        reason: "Last week against your usual one, what's still open, and up to three things worth acting on.",
        actionTitle: "Open the review",
        destination: .weeklyReview,
        isUrgent: false
      ))
    }

    if inboxCount > 0 {
      items.append(inboxItem(count: inboxCount, titles: inboxTitles))
    }

    for report in goalReports where report.needsAttention {
      let reason: String
      if report.kind == .area {
        reason = "Nothing has touched it since \(report.lastActivity?.formatted(.dateTime.day().month(.wide)) ?? "it was added")."
      } else if let projected = report.projected {
        reason = "\(report.progressLabel). At this rate it lands on about \(GoalReport.format(projected.rounded()))."
      } else {
        reason = report.progressLabel
      }
      items.append(AttentionItem(
        id: "goal-\(report.id)",
        title: report.kind == .area ? "\(report.goal.title) has been quiet for \(report.daysQuiet ?? 0) days" : "\(report.goal.title) is \(report.statusLabel)",
        reason: reason,
        actionTitle: "Open goal",
        destination: .goal(report.id),
        isUrgent: true
      ))
    }

    for summary in routineSummaries where isSlipping(summary) && summary.today != .done {
      items.append(AttentionItem(
        id: "routine-\(summary.id)",
        title: "\(summary.routine.title) is slipping",
        reason: "Missed on two of the last three days it was due.",
        actionTitle: "See routine",
        destination: .routine(summary.routine.id),
        isUrgent: true
      ))
    }

    if overdueCount > 0 {
      items.append(AttentionItem(
        id: "overdue",
        title: overdueCount == 1 ? "1 task is past its date" : "\(overdueCount) tasks are past their date",
        reason: "Give each a new date, or let it go.",
        actionTitle: "Review",
        destination: .overdue,
        isUrgent: false
      ))
    }

    if pendingProposals > 0 {
      items.append(AttentionItem(
        id: "slack",
        title: pendingProposals == 1 ? "1 Slack suggestion to review" : "\(pendingProposals) Slack suggestions to review",
        reason: "Nothing reaches your tasks until you accept it.",
        actionTitle: "Review",
        destination: .slackProposals,
        isUrgent: false
      ))
    }

    if standupPending > 0 {
      items.append(AttentionItem(
        id: "standup",
        title: "Ready for stand-up?",
        reason: "\(standupPending) thing\(standupPending == 1 ? "" : "s") to go through.",
        actionTitle: "Build it",
        destination: .standup,
        isUrgent: false
      ))
    }

    return items
  }

  /// One sentence about the shape of the day, built from what is actually on it.
  static func sentence(
    meetings: Int,
    focusMinutes: Double,
    behindGoal: GoalReport?,
    inboxCount: Int
  ) -> String {
    var parts: [String] = []

    let meetingText: String? = meetings == 0 ? nil : (meetings == 1 ? "One meeting" : "\(meetings) meetings")
    let focusText: String? = focusMinutes <= 0 ? nil : "\(durationText(minutes: focusMinutes)) of focus planned"
    switch (meetingText, focusText) {
    case let (meeting?, focus?):
      parts.append("\(meeting) and \(focus).")
    case let (meeting?, nil):
      parts.append("\(meeting) today and no focus time planned yet.")
    case let (nil, focus?):
      parts.append("No meetings, \(focus).")
    case (nil, nil):
      parts.append("A clear calendar.")
    }

    if let behindGoal {
      parts.append("\(behindGoal.goal.title) is \(behindGoal.statusLabel).")
    }
    if inboxCount > 0 {
      parts.append(inboxCount == 1 ? "One new task has no day yet." : "\(inboxCount) new tasks have no day yet.")
    }
    return parts.joined(separator: " ")
  }

  /// Says which tasks have no day and why that matters, rather than "captures to sort".
  static func inboxItem(count: Int, titles: [String]) -> AttentionItem {
    let quoted = titles.map { "“\(shortened($0))”" }
    let title: String
    let reason: String
    if count == 1 {
      title = quoted.first.map { "\($0) needs a day" } ?? "1 new task needs a day"
      reason = "You captured it without a date, so it won't come up on any day until you pick one."
    } else {
      title = "\(count) new tasks need a day"
      let named = quoted.prefix(2).joined(separator: ", ")
      let more = count > 2 ? " and \(count - 2) more" : ""
      reason = named.isEmpty
        ? "Captured without a date, so they won't come up on any day until you pick one."
        : "Captured without a date, so they won't come up until you pick one: \(named)\(more)."
    }
    return AttentionItem(id: "inbox", title: title, reason: reason, actionTitle: count == 1 ? "Pick a day" : "Pick days", destination: .inbox, isUrgent: false)
  }

  private static func shortened(_ title: String, limit: Int = 40) -> String {
    let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.count > limit ? String(trimmed.prefix(limit - 1)) + "…" : trimmed
  }

  static func durationText(minutes: Double) -> String {
    let rounded = Int(minutes.rounded())
    if rounded < 60 { return "\(rounded) min" }
    let hours = Double(rounded) / 60
    return hours.rounded() == hours ? "\(Int(hours)) h" : String(format: "%.1f h", hours)
  }

  /// Today's timed tasks, calendar events and focus blocks, with overlapping items given side-by-side
  /// columns. Tasks dated today without a time are returned apart.
  static func planItems(
    tasks: [TaskEntity],
    focusBlocks: [FocusBlockEntity],
    day: Date,
    now: Date = Date(),
    calendar: Calendar = .current
  ) -> (timed: [PlanItem], untimed: [TaskEntity]) {
    var timed: [PlanItem] = []
    var untimed: [TaskEntity] = []

    for task in tasks {
      guard let due = task.dueDate, calendar.isDate(due, inSameDayAs: day) else { continue }
      let parts = calendar.dateComponents([.hour, .minute], from: due)
      guard parts.hour != 0 || parts.minute != 0 else {
        untimed.append(task)
        continue
      }
      timed.append(PlanItem(
        id: "task-\(task.id)",
        title: task.title,
        start: due,
        end: CalendarEventInfo.storedEnd(of: task).flatMap { $0 > due ? $0 : nil } ?? due.addingTimeInterval(defaultTaskMinutes * 60),
        kind: task.tags.contains(calendarTag) ? .calendar : .task,
        isDone: task.completed
      ))
    }

    for block in focusBlocks where calendar.isDate(block.start, inSameDayAs: day) {
      // A session with no set length grows with the clock until it is finished.
      let end = block.isActive && block.isOpenEnded ? (block.pausedAt ?? now) : block.end
      timed.append(PlanItem(
        id: "focus-\(block.id)",
        title: block.title,
        start: block.start,
        end: max(end, block.start.addingTimeInterval(15 * 60)),
        kind: .focus,
        isDone: block.status == .done
      ))
    }

    return (assignColumns(timed.sorted { ($0.start, $0.end) < ($1.start, $1.end) }), untimed)
  }

  private static func assignColumns(_ items: [PlanItem]) -> [PlanItem] {
    var result: [PlanItem] = []
    var cluster: [PlanItem] = []
    var clusterEnd = Date.distantPast

    func flush() {
      var columnEnds: [Date] = []
      var placed: [PlanItem] = []
      for var item in cluster {
        if let free = columnEnds.firstIndex(where: { $0 <= item.start }) {
          item.column = free
          columnEnds[free] = item.end
        } else {
          item.column = columnEnds.count
          columnEnds.append(item.end)
        }
        placed.append(item)
      }
      result += placed.map { item in
        var item = item
        item.columns = max(columnEnds.count, 1)
        return item
      }
      cluster = []
    }

    for item in items {
      if item.start >= clusterEnd, !cluster.isEmpty {
        flush()
      }
      cluster.append(item)
      clusterEnd = max(clusterEnd, item.end)
    }
    flush()
    return result
  }
}

// MARK: - Shutdown and weekly review

extension TodayBriefing {
  /// From an hour before the day ends until the routine day rolls over at 3 AM, unless today's shutdown is done.
  static func shutdownDue(now: Date = Date(), lastShutdownDay: String?, hours: DayHours = .standard, calendar: Calendar = .current) -> Bool {
    let hour = calendar.component(.hour, from: now)
    let minutes = hour * 60 + calendar.component(.minute, from: now)
    guard minutes >= hours.shutdownFrom.minutesFromMidnight || hour < RoutineDay.rolloverHour else { return false }
    return lastShutdownDay != RoutineDay.key(for: RoutineDay.current(now: now, calendar: calendar), calendar: calendar)
  }
}

/// The words and order of Today's task bands on the Mac.
enum DaySheet {
  enum Band {
    case overdue
    case today
    case upcoming
    case inbox
  }

  /// Timed tasks in time order, split where "now" falls, then the ones with no time.
  static func splitToday(_ tasks: [TaskEntity], now: Date = Date(), calendar: Calendar = .current)
    -> (past: [TaskEntity], ahead: [TaskEntity], untimed: [TaskEntity]) {
    let timed = tasks.filter { isTimed($0, calendar: calendar) }.sorted { ($0.dueDate ?? now) < ($1.dueDate ?? now) }
    return (
      timed.filter { ($0.dueDate ?? now) <= now },
      timed.filter { ($0.dueDate ?? now) > now },
      tasks.filter { !isTimed($0, calendar: calendar) }
    )
  }

  static func gutter(
    for task: TaskEntity, in band: Band, now: Date = Date(), calendar: Calendar = .current, locale: Locale = .autoupdatingCurrent
  ) -> String {
    guard let due = task.dueDate else { return "" }
    switch band {
    case .overdue:
      let days = daysLate(due, now: now, calendar: calendar)
      if days <= 1 { return "Yesterday" }
      if days < 7 { return due.formatted(style(calendar, locale).weekday(.abbreviated)) }
      return calendar.isDate(due, equalTo: now, toGranularity: .year)
        ? due.formatted(style(calendar, locale).day().month(.abbreviated))
        : due.formatted(style(calendar, locale).month(.abbreviated).year())
    case .today:
      return isTimed(task, calendar: calendar) ? due.formatted(style(calendar, locale).hour().minute()) : "Any time"
    case .upcoming:
      return due.formatted(style(calendar, locale).weekday(.abbreviated))
    case .inbox:
      return ""
    }
  }

  /// `tasks` come sorted by due date, as `AppState` hands them over.
  static func summary(
    of tasks: [TaskEntity], in band: Band, now: Date = Date(), calendar: Calendar = .current, locale: Locale = .autoupdatingCurrent
  ) -> String {
    let count = tasks.count == 1 ? "1 task" : "\(tasks.count) tasks"
    switch band {
    case .overdue:
      guard let oldest = tasks.first?.dueDate else { return count }
      let days = daysLate(oldest, now: now, calendar: calendar)
      let day = days <= 1 ? "yesterday"
        : days < 7 ? oldest.formatted(style(calendar, locale).weekday(.wide))
        : oldest.formatted(style(calendar, locale).day().month(.wide))
      return tasks.count == 1 || days <= 1 ? "\(count), from \(day)" : "\(count), oldest from \(day)"
    case .today:
      let timed = tasks.filter { isTimed($0, calendar: calendar) }.count
      return timed == 0 ? count : "\(count), \(timed) with a time"
    case .upcoming:
      guard let first = tasks.first?.dueDate else { return count }
      let tomorrow = calendar.date(byAdding: .day, value: 1, to: now) ?? now
      let day = calendar.isDate(first, inSameDayAs: tomorrow) ? "tomorrow" : "on \(first.formatted(style(calendar, locale).weekday(.wide)))"
      return tasks.count == 1 ? "\(count), \(day)" : "\(count), next \(day)"
    case .inbox:
      return "\(count) without a date"
    }
  }

  static func isTimed(_ task: TaskEntity, calendar: Calendar = .current) -> Bool {
    task.dueDate.map { NudgePlan.isTimed($0, calendar: calendar) } ?? false
  }

  private static func daysLate(_ due: Date, now: Date, calendar: Calendar) -> Int {
    calendar.dateComponents([.day], from: calendar.startOfDay(for: due), to: calendar.startOfDay(for: now)).day ?? 0
  }

  private static func style(_ calendar: Calendar, _ locale: Locale) -> Date.FormatStyle {
    Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
  }
}

enum WeeklyReview {
  /// Weeks start on Monday here whatever the locale, so "this week" means the same on every device.
  static var calendar: Calendar {
    var calendar = Calendar(identifier: .iso8601)
    calendar.timeZone = .current
    return calendar
  }

  /// The week a review looks back at: the one before the week `now` falls in.
  static func reviewedWeekStart(for now: Date, calendar: Calendar = WeeklyReview.calendar) -> Date {
    let thisWeek = calendar.dateInterval(of: .weekOfYear, for: now)?.start ?? calendar.startOfDay(for: now)
    return calendar.date(byAdding: .day, value: -7, to: thisWeek) ?? thisWeek
  }

  static func weekKey(forWeekStart start: Date, calendar: Calendar = WeeklyReview.calendar) -> String {
    let parts = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: start)
    return String(format: "%04d-W%02d", parts.yearForWeekOfYear ?? 0, parts.weekOfYear ?? 0)
  }

  static func weekKey(for now: Date, calendar: Calendar = WeeklyReview.calendar) -> String {
    weekKey(forWeekStart: reviewedWeekStart(for: now, calendar: calendar), calendar: calendar)
  }

  /// From Monday until last week's review is saved, once there was anything last week to look back at.
  static func isDue(now: Date = Date(), completedWeeks: Set<String>, hadActivity: Bool, calendar: Calendar = WeeklyReview.calendar) -> Bool {
    hadActivity && !completedWeeks.contains(weekKey(for: now, calendar: calendar))
  }

  /// The next Monday-to-Friday day after `date`.
  static func nextWeekday(after date: Date, calendar: Calendar = WeeklyReview.calendar) -> Date {
    var day = calendar.startOfDay(for: calendar.date(byAdding: .day, value: 1, to: date) ?? date)
    while [1, 7].contains(calendar.component(.weekday, from: day)) {
      day = calendar.date(byAdding: .day, value: 1, to: day) ?? day
    }
    return day
  }

  /// The Monday next week's picks are due: today when reviewing on a Monday.
  static func nextMonday(after now: Date, calendar: Calendar = WeeklyReview.calendar) -> Date {
    let today = calendar.startOfDay(for: now)
    if calendar.component(.weekday, from: today) == 2 { return today }
    return calendar.nextDate(after: today, matching: DateComponents(weekday: 2), matchingPolicy: .nextTime) ?? today
  }
}

/// Snoozed tasks carry a dated tag, like the top three, so they sync with the task and come back
/// on that day without anything having to run. Needs-you cards that are not tasks keep the same
/// day keys in a small synced map.
enum Snooze {
  static let tagPrefix = "snoozed-"

  static func tag(until day: Date, calendar: Calendar = .current) -> String {
    tagPrefix + RoutineDay.key(for: calendar.startOfDay(for: day), calendar: calendar)
  }

  static func isTag(_ tag: String) -> Bool { tag.hasPrefix(tagPrefix) }

  /// The day the task comes back, as a day key, or nil when it was never snoozed.
  static func returnDayKey(of tags: [String]) -> String? {
    tags.filter(isTag).map { String($0.dropFirst(tagPrefix.count)) }.max()
  }

  static func isSnoozed(_ tags: [String], on now: Date = Date(), calendar: Calendar = .current) -> Bool {
    guard let key = returnDayKey(of: tags) else { return false }
    return key > RoutineDay.key(for: calendar.startOfDay(for: now), calendar: calendar)
  }

  static func isHidden(_ id: String, in snoozed: [String: String], on now: Date = Date(), calendar: Calendar = .current) -> Bool {
    guard let key = snoozed[id] else { return false }
    return key > RoutineDay.key(for: calendar.startOfDay(for: now), calendar: calendar)
  }

  /// Drops entries whose day has come, so the synced map stays small.
  static func pruned(_ snoozed: [String: String], on now: Date = Date(), calendar: Calendar = .current) -> [String: String] {
    let today = RoutineDay.key(for: calendar.startOfDay(for: now), calendar: calendar)
    return snoozed.filter { $0.value > today }
  }

  static func tomorrow(after now: Date = Date(), calendar: Calendar = .current) -> Date {
    calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
  }

  static func nextWeek(after now: Date = Date(), calendar: Calendar = .current) -> Date {
    WeeklyReview.nextMonday(after: tomorrow(after: now, calendar: calendar), calendar: calendar)
  }

  static func day(fromKey key: String, calendar: Calendar = .current) -> Date? {
    let parts = key.split(separator: "-").compactMap { Int($0) }
    guard parts.count == 3 else { return nil }
    return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
  }
}
