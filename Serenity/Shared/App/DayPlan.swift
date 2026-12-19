import Foundation

/// End time and attendee count of a Google event, kept as tags on its task so no schema change is needed.
enum CalendarEventInfo {
  static let endPrefix = "google-end-"
  static let attendeesPrefix = "google-attendees-"

  static func tags(end: Date?, otherAttendees: Int) -> [String] {
    var tags = ["\(attendeesPrefix)\(otherAttendees)"]
    if let end {
      tags.append("\(endPrefix)\(Int(end.timeIntervalSince1970))")
    }
    return tags
  }

  static func isDetailTag(_ tag: String) -> Bool {
    tag.hasPrefix(endPrefix) || tag.hasPrefix(attendeesPrefix)
  }

  static func storedEnd(of task: TaskEntity) -> Date? {
    task.tags.lazy
      .compactMap { tag -> Date? in
        guard tag.hasPrefix(endPrefix), let seconds = Double(tag.dropFirst(endPrefix.count)) else { return nil }
        return Date(timeIntervalSince1970: seconds)
      }
      .first
  }

  /// The real end when Google gave one; otherwise the hour the recap has always assumed.
  static func end(of task: TaskEntity) -> Date? {
    guard let start = task.dueDate else { return nil }
    if let end = storedEnd(of: task), end > start { return end }
    return start.addingTimeInterval(WeeklyRecap.calendarEventMinutes * 60)
  }

  /// Nil for events imported before attendees were recorded.
  static func otherAttendees(of task: TaskEntity) -> Int? {
    task.tags.lazy
      .compactMap { tag -> Int? in
        guard tag.hasPrefix(attendeesPrefix) else { return nil }
        return Int(tag.dropFirst(attendeesPrefix.count))
      }
      .first
  }
}

/// A meeting with other people, for asking what came out of it once it ends.
struct MeetingFollowUp: Equatable {
  let taskId: String
  let title: String
  let start: Date
  let end: Date
  let people: Int

  init?(_ task: TaskEntity, calendar: Calendar = .current) {
    guard WeeklyRecap.isCalendarEvent(task), !task.completed, let start = task.dueDate,
          NudgePlan.isTimed(start, calendar: calendar),
          let people = CalendarEventInfo.otherAttendees(of: task), people > 0,
          let end = CalendarEventInfo.storedEnd(of: task), end > start
    else { return nil }
    self.taskId = task.id
    self.title = task.title
    self.start = start
    self.end = end
    self.people = people
  }

  /// Links each follow-up task to its meeting without a schema change.
  var tag: String {
    let eventID = taskId.hasPrefix("google-event-") ? String(taskId.dropFirst("google-event-".count)) : taskId
    return "meeting-\(eventID)"
  }

  var note: String { "From \(title)" }

  var detail: String {
    "\(DayPlanText.range(start, end)) · \(people + 1) people"
  }
}

struct FocusProposal: Identifiable, Equatable {
  enum Reason: String {
    case topThree = "top three"
    case dueToday = "due today"
    case overdue
  }

  let taskId: String
  let title: String
  let start: Date
  let end: Date
  let reason: Reason
  /// The meeting or block just before, for "after Stand-up".
  let after: String?

  var id: String { "\(taskId)@\(Int(start.timeIntervalSince1970))" }
  var minutes: Int { Int(end.timeIntervalSince(start) / 60) }
}

struct FocusMove: Identifiable, Equatable {
  let blockId: String
  let title: String
  let meeting: String
  let from: DateInterval
  let to: DateInterval

  var id: String { "\(blockId)@\(Int(to.start.timeIntervalSince1970))" }
}

/// Finds room for focus between meetings. Proposals only; nothing is booked here.
enum DayPlanner {
  static let minimumMinutes: Double = 45
  static let maximumMinutes: Double = 90
  static let bufferMinutes: Double = 15
  static let maximumBlocks = 3

  struct Candidate: Equatable {
    let task: TaskEntity
    let reason: FocusProposal.Reason
  }

  /// Top three first, then what is due today, then what is overdue; each task once, events left out.
  static func candidates(tasks: [TaskEntity], topThreeIDs: [String], day: Date, calendar: Calendar = .current) -> [Candidate] {
    let open = tasks.filter { !$0.completed && !WeeklyRecap.isCalendarEvent($0) && !Snooze.isSnoozed($0.tags, on: day, calendar: calendar) }
    let startOfDay = calendar.startOfDay(for: day)
    var seen = Set<String>()
    var result: [Candidate] = []
    func add(_ task: TaskEntity, _ reason: FocusProposal.Reason) {
      guard seen.insert(task.id).inserted else { return }
      result.append(Candidate(task: task, reason: reason))
    }
    for id in topThreeIDs {
      if let task = open.first(where: { $0.id == id }) { add(task, .topThree) }
    }
    for task in open.sorted(by: { ($0.dueDate ?? .distantFuture) < ($1.dueDate ?? .distantFuture) }) {
      guard let due = task.dueDate else { continue }
      if calendar.isDate(due, inSameDayAs: day) {
        add(task, .dueToday)
      }
    }
    for task in open {
      guard let due = task.dueDate, due < startOfDay else { continue }
      add(task, .overdue)
    }
    return result
  }

  struct Busy {
    let interval: DateInterval
    let title: String
    let isMeeting: Bool
  }

  static func busy(on day: Date, tasks: [TaskEntity], focusBlocks: [FocusBlockEntity], excluding blockID: String? = nil, calendar: Calendar = .current) -> [Busy] {
    var busy: [Busy] = []
    for task in tasks where !task.completed {
      guard let start = task.dueDate, calendar.isDate(start, inSameDayAs: day), NudgePlan.isTimed(start, calendar: calendar) else { continue }
      if WeeklyRecap.isCalendarEvent(task) {
        let end = CalendarEventInfo.end(of: task) ?? start
        busy.append(Busy(interval: DateInterval(start: start, end: max(end, start)), title: task.title, isMeeting: true))
      } else {
        busy.append(Busy(interval: DateInterval(start: start, duration: TodayBriefing.defaultTaskMinutes * 60), title: task.title, isMeeting: false))
      }
    }
    for block in focusBlocks where block.id != blockID && calendar.isDate(block.start, inSameDayAs: day) && block.end > block.start {
      busy.append(Busy(interval: DateInterval(start: block.start, end: block.end), title: block.title, isMeeting: false))
    }
    return busy
  }

  /// The user's day, start to end, starting no earlier than the next quarter hour after `now`.
  static func window(on day: Date, now: Date, hours: DayHours = .standard, calendar: Calendar = .current) -> DateInterval? {
    guard let open = hours.start.on(day, calendar: calendar),
          let close = hours.end.on(day, calendar: calendar)
    else { return nil }
    let quarter: TimeInterval = 15 * 60
    let nextQuarter = Date(timeIntervalSince1970: (now.timeIntervalSince1970 / quarter).rounded(.up) * quarter)
    let start = max(open, nextQuarter)
    return start < close ? DateInterval(start: start, end: close) : nil
  }

  /// Slots of 45 to 90 minutes, 15 minutes clear of anything else, filled in time order.
  static func slots(busy: [Busy], window: DateInterval, limit: Int) -> [(DateInterval, after: String?)] {
    let buffer = bufferMinutes * 60
    let padded = busy.map { DateInterval(start: $0.interval.start.addingTimeInterval(-buffer), end: $0.interval.end.addingTimeInterval(buffer)) }
    var slots: [(DateInterval, after: String?)] = []
    for gap in FreeTime.windows(busy: padded, within: window, minimum: minimumMinutes * 60) {
      var cursor = gap.start
      while slots.count < limit, gap.end.timeIntervalSince(cursor) >= minimumMinutes * 60 {
        let end = min(cursor.addingTimeInterval(maximumMinutes * 60), gap.end)
        let before = busy.filter { $0.interval.end <= cursor }.max { $0.interval.end < $1.interval.end }
        slots.append((DateInterval(start: cursor, end: end), before?.title))
        cursor = end.addingTimeInterval(buffer)
      }
    }
    return slots
  }

  static func proposals(
    on day: Date,
    now: Date,
    tasks: [TaskEntity],
    focusBlocks: [FocusBlockEntity],
    topThreeIDs: [String],
    hours: DayHours = .standard,
    calendar: Calendar = .current
  ) -> [FocusProposal] {
    guard let window = window(on: day, now: now, hours: hours, calendar: calendar) else { return [] }
    let alreadyFocused = Set(
      focusBlocks
        .filter { calendar.isDate($0.start, inSameDayAs: day) && $0.status != .done }
        .flatMap(\.taskIds)
    )
    let picks = candidates(tasks: tasks, topThreeIDs: topThreeIDs, day: day, calendar: calendar)
      .filter { !alreadyFocused.contains($0.task.id) }
      .prefix(maximumBlocks)
    guard !picks.isEmpty else { return [] }
    // The longest stretches win, then run in time order with the first pick earliest.
    let found = slots(busy: busy(on: day, tasks: tasks, focusBlocks: focusBlocks, calendar: calendar), window: window, limit: 12)
      .enumerated()
      .sorted { ($0.element.0.duration, -$0.offset) > ($1.element.0.duration, -$1.offset) }
      .prefix(picks.count)
      .map(\.element)
      .sorted { $0.0.start < $1.0.start }
    return zip(picks, found).map { pick, slot in
      FocusProposal(taskId: pick.task.id, title: pick.task.title, start: slot.0.start, end: slot.0.end, reason: pick.reason, after: slot.after)
    }
  }

  /// A planned block a meeting has moved onto, with the next slot that fits it.
  static func moves(
    on day: Date,
    now: Date,
    tasks: [TaskEntity],
    focusBlocks: [FocusBlockEntity],
    hours: DayHours = .standard,
    calendar: Calendar = .current
  ) -> [FocusMove] {
    let meetings = busy(on: day, tasks: tasks, focusBlocks: [], calendar: calendar).filter(\.isMeeting)
    var moves: [FocusMove] = []
    var taken: [Busy] = []
    for block in focusBlocks.sorted(by: { $0.start < $1.start }) {
      guard block.status == .planned, block.start > now, calendar.isDate(block.start, inSameDayAs: day), block.end > block.start,
            let clash = meetings.first(where: { $0.interval.end > block.start && $0.interval.start < block.end })
      else { continue }
      guard let window = window(on: day, now: now, hours: hours, calendar: calendar) else { continue }
      let others = busy(on: day, tasks: tasks, focusBlocks: focusBlocks, excluding: block.id, calendar: calendar) + taken
      let length = min(block.end.timeIntervalSince(block.start), maximumMinutes * 60)
      let open = slots(busy: others, window: window, limit: 12)
      guard let slot = open.first(where: { $0.0.duration >= length }) ?? open.max(by: { $0.0.duration < $1.0.duration })
      else { continue }
      let to = DateInterval(start: slot.0.start, end: min(slot.0.start.addingTimeInterval(length), slot.0.end))
      taken.append(Busy(interval: to, title: block.title, isMeeting: false))
      moves.append(FocusMove(blockId: block.id, title: block.title, meeting: clash.title, from: DateInterval(start: block.start, end: block.end), to: to))
    }
    return moves
  }
}

struct SlippingTask: Identifiable, Equatable {
  let task: TaskEntity
  let moves: Int
  let since: Date

  var id: String { task.id }
}

struct CatchUp: Identifiable, Equatable {
  let goalId: String
  let title: String
  let reason: String
  let start: Date

  var id: String { goalId }
}

/// Things quietly falling behind: a task that keeps moving, a goal behind pace mid-week.
enum Slipping {
  static let moveThreshold = 3
  static let catchUpMinutes: Double = 30

  /// Open tasks whose date has changed three or more times, most moved first; calendar events never count.
  static func tasks(_ tasks: [TaskEntity]) -> [SlippingTask] {
    tasks.compactMap { task -> SlippingTask? in
      guard !task.completed, !WeeklyRecap.isCalendarEvent(task) else { return nil }
      let moves = WeeklyRecap.dueMoves(task)
      guard moves.count >= moveThreshold, let first = moves.first else { return nil }
      return SlippingTask(task: task, moves: moves.count, since: first)
    }
    .sorted { ($0.moves, $0.since) > ($1.moves, $1.since) }
  }

  /// Wednesday to Friday, when there is still time to catch up this week.
  static func isMidWeek(_ now: Date, calendar: Calendar = .current) -> Bool {
    (4...6).contains(calendar.component(.weekday, from: now))
  }

  /// The first free half hour between 7 and 10 in the evening.
  static func eveningSlot(on day: Date, now: Date, tasks: [TaskEntity], focusBlocks: [FocusBlockEntity], calendar: Calendar = .current) -> Date? {
    guard let open = calendar.date(bySettingHour: 19, minute: 0, second: 0, of: day),
          let close = calendar.date(bySettingHour: 22, minute: 0, second: 0, of: day)
    else { return nil }
    let quarter: TimeInterval = 15 * 60
    let start = max(open, Date(timeIntervalSince1970: (now.timeIntervalSince1970 / quarter).rounded(.up) * quarter))
    guard start < close else { return nil }
    let busy = DayPlanner.busy(on: day, tasks: tasks, focusBlocks: focusBlocks, calendar: calendar).map(\.interval)
    return FreeTime.windows(busy: busy, within: DateInterval(start: start, end: close), minimum: catchUpMinutes * 60).first?.start
  }

  static func catchUps(
    reports: [GoalReport],
    now: Date,
    tasks: [TaskEntity],
    focusBlocks: [FocusBlockEntity],
    calendar: Calendar = .current
  ) -> [CatchUp] {
    guard isMidWeek(now, calendar: calendar),
          let slot = eveningSlot(on: now, now: now, tasks: tasks, focusBlocks: focusBlocks, calendar: calendar)
    else { return [] }
    return reports.compactMap { report -> CatchUp? in
      guard report.goal.status == .active, report.kind != .area, !report.isPaused, case .behind = report.pace else { return nil }
      let booked = focusBlocks.contains { $0.goalId == report.goal.id && $0.status != .done && $0.end > now }
      guard !booked else { return nil }
      var reason = "\(report.statusLabel) an even pace"
      if let end = report.windowEnd, let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: end).day, days > 0 {
        reason += ", with \(days) day\(days == 1 ? "" : "s") left"
      }
      return CatchUp(goalId: report.goal.id, title: report.goal.title, reason: reason + ".", start: slot)
    }
  }
}
