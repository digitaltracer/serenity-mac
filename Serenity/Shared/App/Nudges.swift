import Foundation

struct ClockTime: Codable, Equatable, Hashable {
  var hour: Int
  var minute: Int

  var minutesFromMidnight: Int { hour * 60 + minute }

  func on(_ day: Date, calendar: Calendar = .serenity) -> Date? {
    calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day)
  }

  init(hour: Int, minute: Int) {
    self.hour = hour
    self.minute = minute
  }

  init(_ date: Date, calendar: Calendar = .serenity) {
    let parts = calendar.dateComponents([.hour, .minute], from: date)
    self.init(hour: parts.hour ?? 0, minute: parts.minute ?? 0)
  }
}

extension ClockTime {
  init(minutesFromMidnight minutes: Int) {
    self.init(hour: minutes / 60, minute: minutes % 60)
  }

  /// "9:00 AM", or "09:00" where the locale uses a 24-hour clock.
  func text(locale: Locale = .current, calendar: Calendar = .serenity) -> String {
    let style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone).hour().minute()
    return (on(calendar.startOfDay(for: Date()), calendar: calendar) ?? Date()).formatted(style)
  }
}

/// When the user's day starts and ends: Today's states, where focus blocks may go, and when shutdown is offered.
/// Synced like the nudge preferences, as one JSON string.
struct DayHours: Codable, Equatable {
  enum Edge {
    case start
    case end
  }

  static let defaultsKey = "serenity.day.hours"
  static let standard = DayHours(start: ClockTime(hour: 9, minute: 0), end: ClockTime(hour: 18, minute: 0))
  /// The end is at least this long after the start, so morning, day and evening all have room.
  static let minimumLengthMinutes = 5 * 60
  static let morningMinutes = 4 * 60
  static let lastMinute = 23 * 60 + 59

  var start: ClockTime
  var end: ClockTime

  /// Today stops helping you start four hours in.
  var morningEnd: ClockTime { ClockTime(minutesFromMidnight: start.minutesFromMidnight + Self.morningMinutes) }
  /// Closing the day is offered an hour before it ends.
  var shutdownFrom: ClockTime { ClockTime(minutesFromMidnight: end.minutesFromMidnight - 60) }

  /// The time not being edited moves to keep five hours between the two, both before midnight.
  static func corrected(start: ClockTime, end: ClockTime, editing: Edge) -> DayHours {
    var startMinutes = min(max(start.minutesFromMidnight, 0), lastMinute)
    var endMinutes = min(max(end.minutesFromMidnight, 0), lastMinute)
    guard endMinutes - startMinutes < minimumLengthMinutes else {
      return DayHours(start: ClockTime(minutesFromMidnight: startMinutes), end: ClockTime(minutesFromMidnight: endMinutes))
    }
    switch editing {
    case .start:
      startMinutes = min(startMinutes, lastMinute - minimumLengthMinutes)
      endMinutes = startMinutes + minimumLengthMinutes
    case .end:
      endMinutes = max(endMinutes, minimumLengthMinutes)
      startMinutes = endMinutes - minimumLengthMinutes
    }
    return DayHours(start: ClockTime(minutesFromMidnight: startMinutes), end: ClockTime(minutesFromMidnight: endMinutes))
  }

  static func decode(_ stored: String?) -> DayHours {
    guard let data = stored?.data(using: .utf8), let hours = try? JSONDecoder().decode(DayHours.self, from: data) else {
      return .standard
    }
    return corrected(start: hours.start, end: hours.end, editing: .start)
  }

  var encoded: String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    return (try? encoder.encode(self)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
  }

  /// The three lines under the setting, restating the user's own times.
  func summary(locale: Locale = .current, calendar: Calendar = .serenity) -> [(when: String, what: String)] {
    let startText = start.text(locale: locale, calendar: calendar)
    let morningText = morningEnd.text(locale: locale, calendar: calendar)
    let endText = end.text(locale: locale, calendar: calendar)
    return [
      ("Until \(morningText)", "Today helps you start: plan, carry-overs, top three. It moves on sooner once you have planned."),
      ("\(Self.trimmingSharedPeriod(morningText, endText, locale: locale)) to \(endText)", "Today shows what is next. Focus blocks are placed between \(startText) and \(endText)."),
      ("From \(endText)", "Today helps you close the day: what got done, what moves to tomorrow."),
    ]
  }

  /// "1:00 PM" before "6:00 PM" reads as "1:00", the way a range is written.
  private static func trimmingSharedPeriod(_ first: String, _ second: String, locale: Locale) -> String {
    let formatter = DateFormatter()
    formatter.locale = locale
    for symbol in [formatter.amSymbol, formatter.pmSymbol].compactMap({ $0 }) where !symbol.isEmpty {
      if first.hasSuffix(symbol) && second.hasSuffix(symbol) {
        return String(first.dropLast(symbol.count)).trimmingCharacters(in: .whitespaces)
      }
    }
    return first
  }
}

/// Synced between devices through the iCloud key-value store as one JSON string.
struct NudgePreferences: Codable, Equatable {
  struct Timed: Codable, Equatable {
    var enabled: Bool
    var time: ClockTime
  }

  static let defaultsKey = "serenity.nudges.preferences"
  /// Per device and never synced, so one nudge need not arrive on both the Mac and the iPhone.
  static let showOnThisDeviceKey = "serenity.nudges.showOnThisDevice"

  var morningBrief = Timed(enabled: true, time: ClockTime(hour: 7, minute: 30))
  var routinesAtRisk = true
  var eveningShutdown = Timed(enabled: true, time: ClockTime(hour: 18, minute: 0))
  var journal = Timed(enabled: false, time: ClockTime(hour: 21, minute: 30))
  var planDay = Timed(enabled: false, time: ClockTime(hour: 8, minute: 30))
  var meetingFollowUps = false
  var standupReady = false
  var suggestedTasks = false
  var slipping = false
  var quietStart = ClockTime(hour: 22, minute: 0)
  var quietEnd = ClockTime(hour: 7, minute: 0)
  var quieterWeekends = true
  var mergeNearby = true

  init() {}

  init(from decoder: Decoder) throws {
    let defaults = NudgePreferences()
    let container = try decoder.container(keyedBy: CodingKeys.self)
    morningBrief = try container.decodeIfPresent(Timed.self, forKey: .morningBrief) ?? defaults.morningBrief
    routinesAtRisk = try container.decodeIfPresent(Bool.self, forKey: .routinesAtRisk) ?? defaults.routinesAtRisk
    eveningShutdown = try container.decodeIfPresent(Timed.self, forKey: .eveningShutdown) ?? defaults.eveningShutdown
    journal = try container.decodeIfPresent(Timed.self, forKey: .journal) ?? defaults.journal
    planDay = try container.decodeIfPresent(Timed.self, forKey: .planDay) ?? defaults.planDay
    meetingFollowUps = try container.decodeIfPresent(Bool.self, forKey: .meetingFollowUps) ?? defaults.meetingFollowUps
    standupReady = try container.decodeIfPresent(Bool.self, forKey: .standupReady) ?? defaults.standupReady
    suggestedTasks = try container.decodeIfPresent(Bool.self, forKey: .suggestedTasks) ?? defaults.suggestedTasks
    slipping = try container.decodeIfPresent(Bool.self, forKey: .slipping) ?? defaults.slipping
    quietStart = try container.decodeIfPresent(ClockTime.self, forKey: .quietStart) ?? defaults.quietStart
    quietEnd = try container.decodeIfPresent(ClockTime.self, forKey: .quietEnd) ?? defaults.quietEnd
    quieterWeekends = try container.decodeIfPresent(Bool.self, forKey: .quieterWeekends) ?? defaults.quieterWeekends
    mergeNearby = try container.decodeIfPresent(Bool.self, forKey: .mergeNearby) ?? defaults.mergeNearby
  }

  static func decode(_ stored: String?) -> NudgePreferences {
    guard let data = stored?.data(using: .utf8),
          let preferences = try? JSONDecoder().decode(NudgePreferences.self, from: data)
    else { return NudgePreferences() }
    return preferences
  }

  var encoded: String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    return (try? encoder.encode(self)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
  }

  var anyEnabled: Bool {
    morningBrief.enabled || routinesAtRisk || eveningShutdown.enabled || journal.enabled || planDay.enabled || meetingFollowUps || standupReady || suggestedTasks || slipping
  }
}

/// Each nudge assumes nothing more happens before it fires; any change re-plans and the diff drops stale ones.
enum NudgePlan {
  static let prefix = "nudge:"
  static let horizonDays = 3
  static let laterInterval: TimeInterval = 3_600

  enum Kind: String {
    case task
    case brief
    case routine
    case shutdown
    case journal
    case merged
    case plan
    case focus
    case followUp = "follow-up"
    case standup
    case suggested
    case slipping
    case undoMove = "undo-move"
    case undoBook = "undo-book"
  }

  enum Category {
    static let task = "serenity.task"
    static let daily = "serenity.task.daily"
    static let lastDay = "serenity.task.last-day"
    static let routine = "serenity.routine"
    static let shutdown = "serenity.shutdown"
    static let journal = "serenity.journal"
    static let undo = "serenity.undo"
    static let plan = "serenity.plan"
    static let focus = "serenity.focus"
    static let followUp = "serenity.follow-up"
    static let standup = "serenity.standup"
  }

  enum Action {
    static let done = "done"
    static let tomorrow = "tomorrow"
    static let snooze = "snooze"
    static let skip = "skip"
    static let later = "later"
    static let moveAll = "move-all"
    static let write = "write"
    static let notTonight = "not-tonight"
    static let undo = "undo"
    static let book = "book"
    static let start = "start"
    static let notNow = "not-now"
    static let sayIt = "say-it"
    static let nothing = "nothing"
    static let open = "open"
  }

  enum Info {
    static let kind = "kind"
    static let target = "target"
    static let targets = "targets"
    static let day = "day"
    static let restore = "restore"
  }

  struct Context {
    var now: Date
    var preferences: NudgePreferences
    var tasks: [TaskEntity]
    var routines: [RoutineEntity]
    var routineChecks: [RoutineCheckEntity]
    var journalEntries: [JournalEntryEntity]
    var focusBlocks: [FocusBlockEntity]
    var lastShutdownDay: String?
    var planDismissedDay: String? = nil
    var standupRecall: StandupRecall? = nil
    /// "routine:<id>:<day>" or "task:<id>" → when to remind again.
    var laterReminders: [String: Date] = [:]
    var dayHours: DayHours = .standard
    var calendar: Calendar = .serenity
    var locale: Locale = .current
  }

  static func occurrences(_ context: Context) -> [NotifiableOccurrence] {
    let calendar = context.calendar
    let today = calendar.startOfDay(for: context.now)
    var result: [NotifiableOccurrence] = []

    for offset in 0..<horizonDays {
      guard let day = calendar.date(byAdding: .day, value: offset, to: today) else { continue }
      let weekendQuiet = context.preferences.quieterWeekends && calendar.isDateInWeekend(day)

      if context.preferences.morningBrief.enabled, !weekendQuiet, let brief = morningBrief(on: day, context) {
        result.append(brief)
      }
      if context.preferences.routinesAtRisk {
        result += context.routines.compactMap { routineNudge($0, on: day, context) }
      }
      if context.preferences.eveningShutdown.enabled, !weekendQuiet, let shutdown = shutdown(on: day, context) {
        result.append(shutdown)
      }
      if context.preferences.journal.enabled, let journal = journal(on: day, context) {
        result.append(journal)
      }
      if context.preferences.planDay.enabled, !weekendQuiet {
        if let plan = planDay(on: day, context) { result.append(plan) }
        result += focusStarts(on: day, context)
      }
      if context.preferences.meetingFollowUps, !weekendQuiet {
        result += followUps(on: day, context)
      }
      if context.preferences.standupReady, !weekendQuiet, let standup = standupReady(on: day, context) {
        result.append(standup)
      }
    }

    return result
  }

  // MARK: Routines

  static func routineTime(_ timeOfDay: RoutineTimeOfDay) -> ClockTime {
    switch timeOfDay {
    case .morning: return ClockTime(hour: 8, minute: 0)
    case .afternoon: return ClockTime(hour: 13, minute: 0)
    case .evening: return ClockTime(hour: 17, minute: 30)
    case .anytime: return ClockTime(hour: 12, minute: 0)
    }
  }

  private static func marks(for routineID: String, _ context: Context) -> [String: RoutineCheckStatus] {
    var marks: [String: RoutineCheckStatus] = [:]
    for check in context.routineChecks where check.routineId == routineID {
      marks[check.day] = check.status
    }
    return marks
  }

  /// N-a-week routines nudge with at most one day of slack left, never once the target is out of reach.
  static func routineNudge(_ routine: RoutineEntity, on day: Date, _ context: Context) -> NotifiableOccurrence? {
    let calendar = context.calendar
    guard !routine.archived, calendar.startOfDay(for: routine.createdAt) <= day else { return nil }
    let key = RoutineDay.key(for: day, calendar: calendar)
    let marks = marks(for: routine.id, context)
    guard marks[key] == nil, let fire = routineTime(routine.timeOfDay).on(day, calendar: calendar) else { return nil }

    let title: String
    let body: String
    switch routine.schedule {
    case .daily, .weekdays:
      guard RoutineStreaks.isScheduled(routine.schedule, on: day, calendar: calendar) else { return nil }
      let summary = RoutineStreaks.summary(for: routine, checks: marks, now: fire, calendar: calendar)
      title = routine.title
      body = summary.streak > 0 ? "Not done yet today. Keep your \(summary.streak)-day streak going." : "Not done yet today."
    case .timesPerWeek(let rawTarget):
      let target = max(rawTarget, 1)
      guard let week = calendar.dateInterval(of: .weekOfYear, for: day) else { return nil }
      let done = marks.filter { entry in
        guard entry.value == .done, let markDay = Snooze.day(fromKey: entry.key, calendar: calendar) else { return false }
        return markDay >= week.start && markDay < day
      }.count
      let needed = target - done
      let daysLeft = calendar.dateComponents([.day], from: day, to: week.end).day ?? 0
      guard needed > 0, daysLeft > 0, needed >= daysLeft - 1, needed <= daysLeft else { return nil }
      title = "\(routine.title) · \(done) of \(target) this week"
      let left = daysLeft == 1 ? "Last day to reach \(target)." : "\(daysLeft) days left to reach \(target)."
      body = "\(left) \(sessionPrompt(routine.timeOfDay))"
    }

    return NotifiableOccurrence(
      id: "\(prefix)routine:\(routine.id):\(key)",
      fireDate: fire,
      title: title,
      body: body,
      category: Category.routine,
      userInfo: [Info.kind: Kind.routine.rawValue, Info.target: routine.id, Info.day: key]
    )
  }

  private static func sessionPrompt(_ timeOfDay: RoutineTimeOfDay) -> String {
    switch timeOfDay {
    case .morning: return "Morning session today?"
    case .afternoon: return "Afternoon session today?"
    case .evening: return "Evening session today?"
    case .anytime: return "Fit one in today?"
    }
  }

  // MARK: Morning brief

  static func isTimed(_ date: Date, calendar: Calendar) -> Bool {
    let parts = calendar.dateComponents([.hour, .minute], from: date)
    return parts.hour != 0 || parts.minute != 0
  }

  static func meetings(on day: Date, _ context: Context) -> [TaskEntity] {
    context.tasks.filter { task in
      guard WeeklyRecap.isCalendarEvent(task), !task.completed, let start = task.dueDate else { return false }
      return context.calendar.isDate(start, inSameDayAs: day) && isTimed(start, calendar: context.calendar)
    }
  }

  /// What already takes time on a day: meetings, timed tasks and focus blocks.
  static func busyIntervals(on day: Date, _ context: Context) -> [DateInterval] {
    let calendar = context.calendar
    var busy: [DateInterval] = []
    for task in context.tasks where !task.completed {
      guard let start = task.dueDate, calendar.isDate(start, inSameDayAs: day), isTimed(start, calendar: calendar) else { continue }
      busy.append(DateInterval(start: start, duration: TaskLength.minutes(of: task) * 60))
    }
    for block in context.focusBlocks where calendar.isDate(block.start, inSameDayAs: day) && block.end > block.start {
      busy.append(DateInterval(start: block.start, end: block.end))
    }
    return busy
  }

  static func morningBrief(on day: Date, _ context: Context) -> NotifiableOccurrence? {
    let calendar = context.calendar
    guard let fire = context.preferences.morningBrief.time.on(day, calendar: calendar) else { return nil }

    let meetingCount = meetings(on: day, context).count
    let dueCount = context.tasks.filter { task in
      guard !task.completed, !WeeklyRecap.isCalendarEvent(task), let due = task.dueDate else { return false }
      return calendar.isDate(due, inSameDayAs: day) && !Snooze.isSnoozed(task.tags, on: day, calendar: calendar)
    }.count
    let routineTitles = context.routines.filter { routine in
      routineNudge(routine, on: day, context) != nil
    }.map(\.title)

    var parts: [String] = []
    if meetingCount > 0 { parts.append(meetingCount == 1 ? "1 meeting" : "\(meetingCount) meetings") }
    if dueCount > 0 { parts.append(dueCount == 1 ? "1 task due" : "\(dueCount) tasks due") }
    if routineTitles.count == 1 {
      parts.append("\(routineTitles[0].lowercased()) day")
    } else if routineTitles.count > 1 {
      parts.append("\(routineTitles.count) routines")
    }
    guard !parts.isEmpty else { return nil }

    var body = parts.joined(separator: ", ")
    body = body.prefix(1).uppercased() + body.dropFirst() + "."
    if let window = focusWindow(on: day, after: fire, context) {
      body += " Free \(timeRange(window, context)) for focus."
    }

    let key = RoutineDay.key(for: day, calendar: calendar)
    return NotifiableOccurrence(
      id: "\(prefix)brief:\(key)",
      fireDate: fire,
      title: "\(day.formatted(dateStyle(context).weekday(.wide))) at a glance",
      body: body,
      userInfo: [Info.kind: Kind.brief.rawValue, Info.day: key]
    )
  }

  static let minimumFocusMinutes: Double = 60

  /// The longest free stretch of the working day, if it is long enough to focus in.
  static func focusWindow(on day: Date, after earliest: Date, _ context: Context) -> DateInterval? {
    let calendar = context.calendar
    guard let open = context.dayHours.start.on(day, calendar: calendar), let close = context.dayHours.end.on(day, calendar: calendar) else { return nil }
    let start = max(open, earliest)
    guard start < close else { return nil }
    return FreeTime.windows(
      busy: busyIntervals(on: day, context),
      within: DateInterval(start: start, end: close),
      minimum: minimumFocusMinutes * 60
    ).max { $0.duration < $1.duration }
  }

  private static func dateStyle(_ context: Context) -> Date.FormatStyle {
    Date.FormatStyle(locale: context.locale, calendar: context.calendar, timeZone: context.calendar.timeZone)
  }

  static func timeRange(_ interval: DateInterval, _ context: Context) -> String {
    let style = dateStyle(context).hour().minute()
    return "\(interval.start.formatted(style))–\(interval.end.formatted(style))"
  }

  // MARK: Evening shutdown

  /// Today's and overdue open tasks, leaving out calendar events, which are not yours to move.
  static func tasksLeft(on day: Date, _ context: Context) -> [TaskEntity] {
    let calendar = context.calendar
    let isToday = calendar.isDate(day, inSameDayAs: context.now)
    return context.tasks.filter { task in
      guard !task.completed, !WeeklyRecap.isCalendarEvent(task), let due = task.dueDate,
            !Snooze.isSnoozed(task.tags, on: day, calendar: calendar)
      else { return false }
      return calendar.isDate(due, inSameDayAs: day) || (isToday && due < calendar.startOfDay(for: day))
    }
    .sorted { ($0.dueDate ?? .distantPast, $0.createdAt) < ($1.dueDate ?? .distantPast, $1.createdAt) }
  }

  static func shutdown(on day: Date, _ context: Context) -> NotifiableOccurrence? {
    let calendar = context.calendar
    let key = RoutineDay.key(for: day, calendar: calendar)
    guard context.lastShutdownDay != key, let fire = context.preferences.eveningShutdown.time.on(day, calendar: calendar) else { return nil }

    let left = tasksLeft(on: day, context)
    let id = "\(prefix)shutdown:\(key)"
    guard !left.isEmpty else {
      return NotifiableOccurrence(
        id: id,
        fireDate: fire,
        title: "Close out the day",
        body: "Nothing left open. Pick tomorrow's top three?",
        userInfo: [Info.kind: Kind.shutdown.rawValue, Info.day: key]
      )
    }

    let quoted = left.map { "“\($0.title)”" }
    let named: String
    switch quoted.count {
    case 1: named = quoted[0]
    case 2: named = "\(quoted[0]) and \(quoted[1])"
    default: named = "\(quoted[0]), \(quoted[1]) and \(quoted.count - 2) more"
    }
    return NotifiableOccurrence(
      id: id,
      fireDate: fire,
      title: left.count == 1 ? "1 task left today" : "\(left.count) tasks left today",
      body: "Move \(named) to tomorrow?",
      category: Category.shutdown,
      userInfo: [
        Info.kind: Kind.shutdown.rawValue,
        Info.day: key,
        Info.targets: left.map(\.id).joined(separator: ","),
      ]
    )
  }

  // MARK: Journal

  /// Only ever a reminder: Serenity never writes or pre-fills an entry.
  static func journal(on day: Date, _ context: Context) -> NotifiableOccurrence? {
    let calendar = context.calendar
    guard let fire = context.preferences.journal.time.on(day, calendar: calendar),
          !context.journalEntries.contains(where: { calendar.isDate($0.date, inSameDayAs: day) })
    else { return nil }
    let key = RoutineDay.key(for: day, calendar: calendar)
    return NotifiableOccurrence(
      id: "\(prefix)journal:\(key)",
      fireDate: fire,
      title: "Journal",
      body: "Anything worth noting about today?",
      category: Category.journal,
      userInfo: [Info.kind: Kind.journal.rawValue, Info.day: key]
    )
  }

  // MARK: Plan my day

  static func topThreeIDs(on day: Date, _ context: Context) -> [String] {
    let tag = "top-\(RoutineDay.key(for: context.calendar.startOfDay(for: day), calendar: context.calendar))"
    return context.tasks.filter { $0.tags.contains(tag) }.sorted { $0.createdAt < $1.createdAt }.map(\.id)
  }

  static func encode(_ proposals: [FocusProposal]) -> String {
    proposals.map { "\($0.taskId)|\(Int($0.start.timeIntervalSince1970))|\(Int($0.end.timeIntervalSince1970))" }.joined(separator: ";")
  }

  static func decodeProposals(_ encoded: String?) -> [(taskId: String, interval: DateInterval)] {
    (encoded ?? "").split(separator: ";").compactMap { item in
      let parts = item.split(separator: "|").map(String.init)
      guard parts.count == 3, let start = Double(parts[1]), let end = Double(parts[2]), end > start else { return nil }
      return (parts[0], DateInterval(start: Date(timeIntervalSince1970: start), end: Date(timeIntervalSince1970: end)))
    }
  }

  static func planDay(on day: Date, _ context: Context) -> NotifiableOccurrence? {
    let calendar = context.calendar
    let key = RoutineDay.key(for: day, calendar: calendar)
    guard context.planDismissedDay != key, let fire = context.preferences.planDay.time.on(day, calendar: calendar) else { return nil }
    let proposals = DayPlanner.proposals(
      on: day, now: fire, tasks: context.tasks, focusBlocks: context.focusBlocks,
      topThreeIDs: topThreeIDs(on: day, context), hours: context.dayHours, calendar: calendar
    )
    guard !proposals.isEmpty else { return nil }
    let body: String
    if proposals.count == 1 {
      body = "Book \(timeRange(DateInterval(start: proposals[0].start, end: proposals[0].end), context)) for \(proposals[0].title)?"
    } else {
      let list = proposals.map { "\($0.title) \(timeRange(DateInterval(start: $0.start, end: $0.end), context))" }.joined(separator: ", ")
      body = "\(list). Book \(proposals.count == 2 ? "both" : "all")?"
    }
    return NotifiableOccurrence(
      id: "\(prefix)plan:\(key)",
      fireDate: fire,
      title: proposals.count == 1 ? "A focus block fits today" : "\(proposals.count) focus blocks fit today",
      body: body,
      category: Category.plan,
      userInfo: [Info.kind: Kind.plan.rawValue, Info.day: key, Info.targets: encode(proposals)]
    )
  }

  /// A booked block taps you when it starts, with Start and Not now.
  static func focusStarts(on day: Date, _ context: Context) -> [NotifiableOccurrence] {
    context.focusBlocks.compactMap { block in
      guard block.status == .planned, context.calendar.isDate(block.start, inSameDayAs: day), block.end > block.start else { return nil }
      return NotifiableOccurrence(
        id: "\(prefix)focus:\(block.id)",
        fireDate: block.start,
        title: block.title == "Focus" ? "Focus block" : "Focus: \(block.title)",
        body: "\(timeRange(DateInterval(start: block.start, end: block.end), context)). Start now?",
        category: Category.focus,
        userInfo: [Info.kind: Kind.focus.rawValue, Info.target: block.id]
      )
    }
  }

  // MARK: Meeting follow-ups

  /// Meetings with other people, asked about as they end, unless a focus session is still running then.
  static func followUps(on day: Date, _ context: Context) -> [NotifiableOccurrence] {
    let running = context.focusBlocks.filter { $0.status == .running || $0.status == .paused }
    return context.tasks.compactMap { task -> NotifiableOccurrence? in
      guard let meeting = MeetingFollowUp(task, calendar: context.calendar),
            context.calendar.isDate(meeting.start, inSameDayAs: day),
            !running.contains(where: { $0.start <= meeting.end && $0.end >= meeting.end })
      else { return nil }
      return NotifiableOccurrence(
        id: "\(prefix)follow-up:\(task.id)",
        fireDate: meeting.end,
        title: "\(meeting.title) just ended",
        body: "Anything to follow up on? Say it and Serenity turns it into tasks.",
        category: Category.followUp,
        userInfo: [Info.kind: Kind.followUp.rawValue, Info.target: task.id]
      )
    }
  }

  // MARK: Stand-up ready

  static let standupLeadMinutes: Double = 15
  private static let standupWords = ["stand-up", "standup", "stand up", "daily scrum", "daily sync"]

  /// A meeting named like a stand-up, or else the day's first timed meeting.
  static func standupMeeting(on day: Date, _ context: Context) -> TaskEntity? {
    let meetings = meetings(on: day, context).sorted { ($0.dueDate ?? .distantFuture) < ($1.dueDate ?? .distantFuture) }
    return meetings.first { task in
      let title = task.title.lowercased()
      return standupWords.contains { title.contains($0) }
    } ?? meetings.first
  }

  /// The next meeting that is a stand-up by its name, up to four days ahead.
  static func nextStandup(after now: Date, _ context: Context) -> Date? {
    (0...4).lazy.compactMap { context.calendar.date(byAdding: .day, value: $0, to: now) }.compactMap { day in
      meetings(on: day, context)
        .filter { task in standupWords.contains { task.title.lowercased().contains($0) } }
        .compactMap(\.dueDate).filter { $0 > now }.min()
    }.first
  }

  static func standupReady(on day: Date, _ context: Context) -> NotifiableOccurrence? {
    guard let meeting = standupMeeting(on: day, context), let start = meeting.dueDate else { return nil }
    let fire = start.addingTimeInterval(-standupLeadMinutes * 60)
    let board = StandupPlanner.build(tasks: context.tasks, recall: context.standupRecall, now: fire, calendar: context.calendar)
    guard board.hasAnythingToSay else { return nil }

    let since = board.cards(in: .since).compactMap { card in context.tasks.first { $0.id == card.taskID } }
    let fromGitHub = since.filter { $0.tags.contains("github") }.count
    let fromSlack = since.filter { $0.tags.contains("slack") }.count
    let finished = since.count - fromGitHub - fromSlack
    var parts: [String] = []
    if finished > 0 { parts.append(finished == 1 ? "1 finished task" : "\(finished) finished tasks") }
    if fromGitHub > 0 { parts.append(fromGitHub == 1 ? "1 pull request" : "\(fromGitHub) pull requests") }
    if fromSlack > 0 { parts.append("Slack") }
    let source: String
    switch parts.count {
    case 0: source = "Drafted from what's on today."
    case 1: source = "Drafted from \(parts[0])."
    default: source = "Drafted from \(parts.dropLast().joined(separator: ", ")) and \(parts.last!)."
    }
    let starts = start.formatted(dateStyle(context).hour().minute())
    let key = RoutineDay.key(for: day, calendar: context.calendar)
    return NotifiableOccurrence(
      id: "\(prefix)standup:\(key)",
      fireDate: fire,
      title: "Stand-up is ready",
      body: "\(source) \(meeting.title) starts at \(starts).",
      category: Category.standup,
      userInfo: [Info.kind: Kind.standup.rawValue, Info.day: key]
    )
  }

  // MARK: Suggested tasks

  /// One tap for suggestions first seen on this device in the last 12 hours, a minute after the newest.
  static func suggestionNudge(pending: [Suggestion], firstSeen: [String: Date], _ context: Context) -> NotifiableOccurrence? {
    guard context.preferences.suggestedTasks else { return nil }
    let recent = pending.filter { firstSeen[$0.id].map { context.now.timeIntervalSince($0) < 12 * 3_600 } ?? false }
    guard let newest = recent.compactMap({ firstSeen[$0.id] }).max() else { return nil }
    let fire = newest.addingTimeInterval(60)
    if context.preferences.quieterWeekends && context.calendar.isDateInWeekend(fire) { return nil }
    let ids = recent.map(\.id).sorted().joined(separator: ",")
    return NotifiableOccurrence(
      id: "\(prefix)suggested:\(StableHash.hex(ids))",
      fireDate: fire,
      title: recent.count == 1 ? "Suggested: \(recent[0].title)" : "\(recent.count) suggestions for you",
      body: recent.count == 1 ? recent[0].place : recent.prefix(3).map(\.title).joined(separator: " · "),
      userInfo: [Info.kind: Kind.suggested.rawValue]
    )
  }

  // MARK: Slipping

  /// One tap the first time a task starts slipping on this device, at the next 9:30 on a working day.
  static func slippingNudge(_ items: [SlippingTask], firstSeen: [String: Date], _ context: Context) -> NotifiableOccurrence? {
    guard context.preferences.slipping else { return nil }
    let calendar = context.calendar
    let fresh = items.filter { firstSeen[$0.id].map { context.now.timeIntervalSince($0) < 24 * 3_600 } ?? false }
    guard let newest = fresh.compactMap({ firstSeen[$0.id] }).max(),
          var fire = calendar.date(bySettingHour: 9, minute: 30, second: 0, of: newest)
    else { return nil }
    if fire < newest { fire = calendar.date(byAdding: .day, value: 1, to: fire) ?? fire }
    if context.preferences.quieterWeekends && calendar.isDateInWeekend(fire) { return nil }
    let first = fresh.first { firstSeen[$0.id] == newest } ?? fresh[0]
    let since = first.since.formatted(dateStyle(context).day().month(.abbreviated))
    return NotifiableOccurrence(
      id: "\(prefix)slipping:\(StableHash.hex(fresh.map(\.id).sorted().joined(separator: ",")))",
      fireDate: fire,
      title: fresh.count == 1 ? "\(first.task.title) keeps moving" : "\(fresh.count) tasks keep moving",
      body: fresh.count == 1 ? "Moved \(first.moves) times since \(since). Split it, give it a focus block, or drop it?" : fresh.prefix(3).map(\.task.title).joined(separator: " · "),
      userInfo: [Info.kind: Kind.slipping.rawValue]
    )
  }

  // MARK: Later and snooze

  static func laterKey(routineID: String, day: String) -> String { "routine:\(routineID):\(day)" }
  static func laterKey(taskID: String) -> String { "task:\(taskID)" }
  static func laterKey(standupDay day: String) -> String { "standup:\(day)" }

  /// Kept apart from the nudges so a task's snooze still fires on a device with nudges off.
  static func laterOccurrences(_ context: Context) -> [NotifiableOccurrence] {
    context.laterReminders.compactMap { key, fire in
      guard fire > context.now else { return nil }
      let parts = key.split(separator: ":", maxSplits: 1).map(String.init)
      guard parts.count == 2 else { return nil }
      if parts[0] == "standup" {
        return NotifiableOccurrence(
          id: "\(prefix)standup-later:\(parts[1])",
          fireDate: fire,
          title: "Stand-up is ready",
          body: "Back as you asked.",
          category: Category.standup,
          userInfo: [Info.kind: Kind.standup.rawValue, Info.day: parts[1]]
        )
      }
      if parts[0] == "task" {
        guard let task = context.tasks.first(where: { $0.id == parts[1] }), !task.completed else { return nil }
        return NotifiableOccurrence(
          id: "\(TaskNotificationPlan.identifierPrefix)\(task.id):again",
          fireDate: fire,
          title: task.title,
          body: "Snoozed an hour ago",
          category: DailyReminder.category(for: task, on: fire, calendar: context.calendar),
          userInfo: [Info.kind: Kind.task.rawValue, Info.target: task.id]
        )
      }
      guard let split = parts[1].lastIndex(of: ":") else { return nil }
      let routineID = String(parts[1][..<split])
      let day = String(parts[1][parts[1].index(after: split)...])
      guard let routine = context.routines.first(where: { $0.id == routineID && !$0.archived }),
            !context.routineChecks.contains(where: { $0.routineId == routineID && $0.day == day })
      else { return nil }
      return NotifiableOccurrence(
        id: "\(prefix)routine-later:\(routineID):\(day)",
        fireDate: fire,
        title: routine.title,
        body: "Still open today.",
        category: Category.routine,
        userInfo: [Info.kind: Kind.routine.rawValue, Info.target: routineID, Info.day: day]
      )
    }
  }

  static func pruned(_ reminders: [String: Date], now: Date) -> [String: Date] {
    reminders.filter { $0.value > now }
  }
}

/// Quiet hours, merging and the content-addressed identifiers the scheduler diffs on.
enum NudgeShaping {
  static let mergeWindow: TimeInterval = 600
  /// iOS keeps 64 pending notifications per app; the rest are dropped silently.
  static let pendingLimit = 60

  static func isQuiet(_ date: Date, start: ClockTime, end: ClockTime, calendar: Calendar) -> Bool {
    let minute = ClockTime(date, calendar: calendar).minutesFromMidnight
    let from = start.minutesFromMidnight
    let to = end.minutesFromMidnight
    if from == to { return false }
    return from < to ? (minute >= from && minute < to) : (minute >= from || minute < to)
  }

  /// Moves a time inside quiet hours to the moment they end.
  static func shiftedOutOfQuietHours(_ date: Date, start: ClockTime, end: ClockTime, calendar: Calendar) -> Date {
    guard isQuiet(date, start: start, end: end, calendar: calendar),
          let sameDayEnd = end.on(date, calendar: calendar)
    else { return date }
    if sameDayEnd > date { return sameDayEnd }
    return calendar.date(byAdding: .day, value: 1, to: sameDayEnd) ?? sameDayEnd
  }

  static func shape(
    _ occurrences: [NotifiableOccurrence],
    preferences: NudgePreferences,
    now: Date = Date(),
    calendar: Calendar = .serenity
  ) -> [NotifiableOccurrence] {
    let shifted = occurrences.map { occurrence -> NotifiableOccurrence in
      var copy = occurrence
      copy.fireDate = shiftedOutOfQuietHours(occurrence.fireDate, start: preferences.quietStart, end: preferences.quietEnd, calendar: calendar)
      return copy
    }
    .filter { $0.fireDate > now }
    .sorted { ($0.fireDate, $0.id) < ($1.fireDate, $1.id) }

    let merged = preferences.mergeNearby ? merge(shifted) : shifted
    return merged.prefix(pendingLimit).map(addressed)
  }

  static func merge(_ sorted: [NotifiableOccurrence]) -> [NotifiableOccurrence] {
    var result: [NotifiableOccurrence] = []
    var index = 0
    while index < sorted.count {
      let first = sorted[index]
      var group = [first]
      var next = index + 1
      while next < sorted.count, sorted[next].fireDate.timeIntervalSince(first.fireDate) <= mergeWindow {
        group.append(sorted[next])
        next += 1
      }
      result.append(group.count == 1 ? first : combined(group))
      index = next
    }
    return result
  }

  private static func combined(_ group: [NotifiableOccurrence]) -> NotifiableOccurrence {
    let allTasks = group.allSatisfy { $0.userInfo[NudgePlan.Info.kind] == NudgePlan.Kind.task.rawValue && $0.category != NudgePlan.Category.daily }
    let lines = group.map { item in
      guard let body = item.body, !body.isEmpty else { return item.title }
      return "\(item.title): \(body)"
    }
    return NotifiableOccurrence(
      id: "\(NudgePlan.prefix)merged:\(StableHash.hex(group.map(\.id).joined(separator: "|")))",
      fireDate: group[0].fireDate,
      title: allTasks ? "\(group.count) tasks due" : "\(group.count) things for now",
      body: lines.joined(separator: "\n"),
      userInfo: [NudgePlan.Info.kind: NudgePlan.Kind.merged.rawValue]
    )
  }

  /// A changed time or wording gives a new identifier, so the diff replaces the old notification.
  static func addressed(_ occurrence: NotifiableOccurrence) -> NotifiableOccurrence {
    var copy = occurrence
    let minute = Int(occurrence.fireDate.timeIntervalSince1970 / 60)
    let fingerprint = [String(minute), occurrence.title, occurrence.body ?? "", occurrence.category ?? ""].joined(separator: "\u{1F}")
    copy.id = "\(occurrence.id)#\(StableHash.hex(fingerprint))"
    return copy
  }
}

enum FreeTime {
  /// The gaps in `within` not covered by any busy interval, at least `minimum` long.
  static func windows(busy: [DateInterval], within: DateInterval, minimum: TimeInterval) -> [DateInterval] {
    var gaps: [DateInterval] = []
    var cursor = within.start
    for interval in busy.sorted(by: { $0.start < $1.start }) where interval.end > cursor {
      if interval.start >= within.end { break }
      if interval.start > cursor {
        gaps.append(DateInterval(start: cursor, end: min(interval.start, within.end)))
      }
      cursor = max(cursor, interval.end)
    }
    if cursor < within.end {
      gaps.append(DateInterval(start: cursor, end: within.end))
    }
    return gaps.filter { $0.duration >= minimum }
  }
}

/// FNV-1a, so an identifier is the same on every launch, unlike `hashValue`.
enum StableHash {
  static func hex(_ text: String) -> String {
    var hash: UInt32 = 2_166_136_261
    for byte in text.utf8 {
      hash ^= UInt32(byte)
      hash = hash &* 16_777_619
    }
    return String(format: "%08x", hash)
  }
}
