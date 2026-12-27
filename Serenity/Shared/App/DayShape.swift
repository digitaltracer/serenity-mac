import Foundation

/// One day as the new design shows it: what is on it, what follows what, the time left free, and its hill.
struct DayShape: Equatable {
  struct Entry: Identifiable, Equatable {
    enum Kind { case task, meeting, focus, workout }

    let id: String
    let title: String
    let kind: Kind
    /// Hours since midnight, nil when it has no time.
    var hour: Double?
    var minutes: Double
    /// Finished, or a meeting that is over.
    var isDone = false
    var isLate = false
    /// Stands at an hour nobody chose, so it is never spoken of as a time.
    var isRoughly = false
    /// A focus block of its own already holds the time for it.
    var isBooked = false
    var isAllDay = false
    /// The task a focus block is for.
    var taskID: String?
    fileprivate(set) var weight = 0

    var end: Double? { hour.map { $0 + minutes / 60 } }
  }

  enum Free: Equatable {
    case during(String, minutes: Double)
    case starting(String, minutes: Double)
    case until(String, minutes: Double)
    case rest(minutes: Double)
    /// Past the last hour shown, with nothing left at a set time.
    case over

    var minutes: Double {
      switch self {
      case .during(_, let m), .starting(_, let m), .until(_, let m), .rest(let m): return m
      case .over: return 0
      }
    }

    var line: String {
      switch self {
      case .during(let title, _): return "left of \(title)"
      case .starting(let title, _): return "for \(title)"
      case .until(let title, _): return "free before \(title)"
      case .rest: return "free for the rest of the day"
      case .over: return "The day is over"
      }
    }
  }

  static let firstHour = 7.0
  static let lastHour = 22.5

  let now: Double
  let dayEnd: Double
  let entries: [Entry]
  var order: [String] = []

  static func make(
    tasks: [TaskEntity],
    focusBlocks: [FocusBlockEntity] = [],
    routines: [RoutineSummary] = [],
    topThree: Set<String> = [],
    order: TodayOrder? = nil,
    hours: DayHours = .standard,
    now: Date = Date(),
    calendar: Calendar = .current
  ) -> DayShape {
    let today = calendar.startOfDay(for: now)
    func hour(_ date: Date) -> Double {
      let parts = calendar.dateComponents([.hour, .minute, .second], from: date)
      return Double(parts.hour ?? 0) + Double(parts.minute ?? 0) / 60 + Double(parts.second ?? 0) / 3600
    }
    let blocks = focusBlocks.filter { calendar.isDate($0.startedAt ?? $0.start, inSameDayAs: today) }
    let booked = Set(blocks.filter { $0.status != .done && $0.end > now }.flatMap(\.taskIds))

    // Finished without a time: each took the time just before it was ticked, one after another when ticked together.
    var stood: [String: Double] = [:], before = Double.infinity
    let ticked = tasks.compactMap { task -> (TaskEntity, Double)? in
      guard task.completed, let done = task.completedAt, calendar.isDate(done, inSameDayAs: today), !WeeklyRecap.isCalendarEvent(task) else { return nil }
      let hasTime = task.dueDate.map { calendar.isDate($0, inSameDayAs: today) && NudgePlan.isTimed($0, calendar: calendar) } ?? false
      return hasTime ? nil : (task, hour(done))
    }
    for (task, done) in ticked.sorted(by: { ($0.1, $0.0.id) > ($1.1, $1.0.id) }) {
      let length = TaskLength.minutes(of: task) / 60
      before = max(min(done, before) - length, min(done - length, firstHour), 0)
      stood[task.id] = before
    }

    var entries: [Entry] = tasks.compactMap { task in
      guard !Snooze.isSnoozed(task.tags, on: now, calendar: calendar) else { return nil }
      let due = task.dueDate, isToday = due.map { calendar.isDate($0, inSameDayAs: today) } ?? false
      let finishedToday = task.completed && (task.completedAt.map { calendar.isDate($0, inSameDayAs: today) } ?? false)
      if WeeklyRecap.isCalendarEvent(task) {
        // A meeting that is over is behind you, ticked or not. It is never late.
        guard isToday, let due else { return nil }
        guard NudgePlan.isTimed(due, calendar: calendar) else {
          return Entry(id: task.id, title: task.title, kind: .meeting, minutes: 0, isDone: task.completed, isAllDay: true)
        }
        let span = TaskLength.interval(of: task)
        return Entry(id: task.id, title: task.title, kind: .meeting, hour: hour(due), minutes: TaskLength.minutes(of: task), isDone: task.completed || (span?.end ?? due) <= now)
      }
      let isLate = !task.completed && (due.map { $0 < today } ?? false)
      guard task.completed ? finishedToday : isToday || isLate else { return nil }
      let minutes = TaskLength.minutes(of: task)
      var entry = Entry(id: task.id, title: task.title, kind: .task, minutes: minutes, isDone: task.completed, isLate: isLate, isBooked: booked.contains(task.id))
      entry.weight = (isLate ? 8 : 0) + (topThree.contains(task.id) ? 4 : 0) + (task.priority == .high ? 2 : task.priority == .medium ? 1 : 0)
      if isToday, let due, NudgePlan.isTimed(due, calendar: calendar) {
        entry.hour = hour(due)
      } else if finishedToday {
        entry.hour = stood[task.id]
      }
      return entry
    }

    entries += blocks.map { block in
      let start = block.startedAt ?? block.start, isDone = block.status == .done
      let end = isDone ? (block.finishedAt ?? block.end) : block.isActive && block.isOpenEnded ? (block.pausedAt ?? now) : block.end
      let minutes = isDone && block.loggedMinutes > 0 ? block.loggedMinutes : end.timeIntervalSince(start) / 60
      return Entry(id: block.id, title: block.title, kind: .focus, hour: hour(start), minutes: max(minutes, 5), isDone: isDone || (!block.isActive && block.end <= now), taskID: block.taskId)
    }

    entries += routines.filter { $0.routine.isWorkout && $0.isScheduledToday && $0.today != .skipped }.map { summary in
      let isDone = summary.today == .done
      let part: Double? = switch summary.routine.timeOfDay {
      case .morning: 7.5
      case .afternoon: 15.5
      case .evening: 18.5
      case .anytime: nil
      }
      // One that is done cannot lie ahead.
      let place = isDone ? min(part ?? .infinity, hour(now) - TaskLength.usualMinutes / 60) : part
      return Entry(id: summary.id, title: summary.routine.title, kind: .workout, hour: place, minutes: TaskLength.usualMinutes, isDone: isDone, isRoughly: true)
    }

    let isOrdered = order?.day == TodayOrder.key(for: now, calendar: calendar)
    return DayShape(now: hour(now), dayEnd: Double(hours.end.minutesFromMidnight) / 60, entries: entries, order: isOrdered ? order?.ids ?? [] : [])
  }

  // MARK: What follows what

  /// Things with no time, in your order; anything you have not placed comes after, late, important and long first.
  var waiting: [Entry] {
    let place = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
    return left.enumerated()
      .filter { $0.element.hour == nil && !$0.element.isAllDay }
      .sorted { a, b in
        let left = place[a.element.id] ?? .max, right = place[b.element.id] ?? .max
        if left != right { return left < right }
        if a.element.weight != b.element.weight { return a.element.weight > b.element.weight }
        if a.element.minutes != b.element.minutes { return a.element.minutes > b.element.minutes }
        return a.offset < b.offset
      }
      .map(\.element)
  }

  var fixed: [Entry] {
    left.filter { $0.hour != nil }.sorted { ($0.hour ?? 0, $0.minutes, $0.id) < ($1.hour ?? 0, $1.minutes, $1.id) }
  }

  /// Everything left, whatever order it comes in. A task with a focus block of its own is met there.
  private var left: [Entry] { entries.filter { !$0.isDone && !$0.isBooked } }

  /// The list from now on: what fits before the next set time comes before it, then one thing in each gap.
  var open: [Entry] {
    var waiting = waiting[...], list: [Entry] = []
    let fixed = fixed
    var left = fixed.first.map { (($0.hour ?? 0) - now) * 60 } ?? .infinity
    while let next = waiting.first, next.minutes <= left {
      left -= next.minutes
      list.append(waiting.removeFirst())
    }
    for entry in fixed {
      list.append(entry)
      if let next = waiting.popFirst() { list.append(next) }
    }
    return entries.filter { $0.isAllDay && !$0.isDone } + list + waiting
  }

  // MARK: Time left

  func during(_ hour: Double) -> Entry? {
    entries.filter { !$0.isRoughly && ($0.hour ?? .infinity) <= hour && ($0.end ?? 0) > hour }.min { ($0.isDone ? 1 : 0, -($0.hour ?? 0)) < ($1.isDone ? 1 : 0, -($1.hour ?? 0)) }
  }

  func next(after hour: Double) -> Entry? {
    fixed.first { !$0.isRoughly && ($0.hour ?? 0) > hour }
  }

  var free: Free {
    if let current = during(now), !current.isDone, let end = current.end { return .during(current.title, minutes: (end - now) * 60) }
    // After midnight it is still the evening before, until the routines roll over.
    if now < Double(RoutineDay.rolloverHour) { return .over }
    guard let next = next(after: now), let start = next.hour else {
      return now < Self.lastHour ? .rest(minutes: (Self.lastHour - now) * 60) : .over
    }
    return start - now < 0.084 ? .starting(next.title, minutes: next.minutes) : .until(next.title, minutes: (start - now) * 60)
  }

  // MARK: The hill

  /// How full the day is at an hour: 0.1 on an empty day, about 1.9 where a busy one peaks.
  func height(at hour: Double) -> Double {
    var full = 0.1
    let loose = loose
    for entry in entries where !entry.isAllDay && !entry.isBooked {
      let length = entry.minutes / 60
      if let start = entry.hour {
        let middle = start + length / 2, spread = 0.42 + length * 0.36
        full += (entry.isDone ? 0.5 : 1) * (0.2 + 0.38 * length.squareRoot()) * bell(hour - middle, spread)
      } else if !entry.isDone {
        full += 0.27 * length.squareRoot() * bell(hour - loose.middle, loose.spread)
      }
    }
    return Self.softened(full)
  }

  /// Things with no time lie over what is left of the working day, and over the next hours once that is past.
  private var loose: (middle: Double, spread: Double) {
    let from = min(max(now, Self.firstHour), Self.lastHour), to = max(dayEnd, min(from + 3, Self.lastHour))
    return ((from + to) / 2, min(max((to - from) * 0.455, 1.2), 3.2))
  }

  /// A very long list still leaves the sky open.
  static func softened(_ full: Double) -> Double {
    let knee = 1.7, most = 2.2
    return full <= knee ? full : knee + (most - knee) * (1 - exp(-(full - knee) / (most - knee)))
  }

  private func bell(_ d: Double, _ spread: Double) -> Double { exp(-d * d / (2 * spread * spread)) }
}
