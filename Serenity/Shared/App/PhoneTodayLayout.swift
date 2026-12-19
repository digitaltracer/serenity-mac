import Foundation

/// The phone's Today has one layout; what its lead card says and which lists show follow the time of day.
enum PhoneTodayPhase: String, CaseIterable, Equatable {
  case morning
  case day
  case evening
}

enum PhoneTodayLayout {
  /// Gap left before the next thing when sizing a focus session to fit.
  static let focusBufferMinutes = 5
  static let shortestOfferedFocus = 10
  /// The longest session focus accepts.
  static let longestOfferedFocus = 240

  /// From the end of the user's day until the routine day rolls over at 3 AM.
  static func isEvening(_ now: Date, hours: DayHours = .standard, calendar: Calendar = .current) -> Bool {
    let hour = calendar.component(.hour, from: now)
    return minutes(now, calendar) >= hours.end.minutesFromMidnight || hour < RoutineDay.rolloverHour
  }

  /// Morning from the rollover until four hours after the day starts or until it is planned, Day until it ends, then Evening.
  static func phase(now: Date, planned: Bool, hours: DayHours = .standard, calendar: Calendar = .current) -> PhoneTodayPhase {
    if isEvening(now, hours: hours, calendar: calendar) { return .evening }
    if !planned && minutes(now, calendar) < hours.morningEnd.minutesFromMidnight { return .morning }
    return .day
  }

  private static func minutes(_ date: Date, _ calendar: Calendar) -> Int {
    calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date)
  }

  /// The free time before `start` as a focus length in whole 5 minutes, or nil when too little is left.
  static func focusMinutes(now: Date, before start: Date) -> Int? {
    let free = Int(start.timeIntervalSince(now) / 60) - focusBufferMinutes
    let minutes = min(free / 5 * 5, longestOfferedFocus)
    return minutes >= shortestOfferedFocus ? minutes : nil
  }

  /// "Five tasks are due today and none has a time yet."
  static func morningLine(dueToday: Int, timed: Int) -> String {
    guard dueToday > 0 else { return "Nothing is due today yet." }
    let count = spelled(dueToday)
    let lead = dueToday == 1 ? "One task is due today" : "\(count.prefix(1).uppercased() + count.dropFirst()) tasks are due today"
    switch timed {
    case 0: return dueToday == 1 ? "\(lead) and it has no time yet." : "\(lead) and none has a time yet."
    case dueToday: return dueToday == 1 ? "\(lead), at a set time." : "\(lead), each at a set time."
    case 1: return "\(lead) and one has a time."
    default: return "\(lead) and \(spelled(timed)) have a time."
    }
  }

  private static func spelled(_ number: Int) -> String {
    let words = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten"]
    return number < words.count ? words[number] : "\(number)"
  }
}

/// The evening lead's three figures.
struct PhoneDaySnapshot: Equatable {
  let tasksDone: Int
  let focusMinutes: Int
  let routinesDone: Int
  let routinesDue: Int

  /// Counts from the routine day's start, so the figures hold past midnight until the 3 AM rollover.
  static func make(
    tasks: [TaskEntity],
    focusBlocks: [FocusBlockEntity],
    routines: [RoutineSummary],
    now: Date,
    calendar: Calendar = .current
  ) -> PhoneDaySnapshot {
    let dayStart = calendar.date(byAdding: .hour, value: RoutineDay.rolloverHour, to: RoutineDay.current(now: now, calendar: calendar)) ?? now
    let today = routines.filter(\.isScheduledToday)
    let focusSeconds = focusBlocks
      .filter { ($0.startedAt ?? $0.start) >= dayStart && ($0.isActive || $0.status == .done) }
      .reduce(0.0) { $0 + ($1.status == .done ? $1.loggedMinutes * 60 : $1.activeSeconds(at: now)) }
    return PhoneDaySnapshot(
      tasksDone: tasks.filter { $0.completed && ($0.completedAt.map { $0 >= dayStart && $0 <= now } ?? false) }.count,
      focusMinutes: Int(focusSeconds / 60),
      routinesDone: today.filter { $0.today == .done }.count,
      routinesDue: today.count
    )
  }

  /// "1h 50m", "25m", "0m".
  var focusText: String {
    let hours = focusMinutes / 60
    let minutes = focusMinutes % 60
    return hours > 0 ? "\(hours)h \(minutes)m" : "\(minutes)m"
  }
}

/// Rows with no named slot in the design share one group, most urgent first. Four show; the rest wait behind "Show N more".
enum PhoneTodayExtras {
  enum Urgency: Int, Comparable {
    /// A meeting now sits on a booked focus block.
    case clash
    /// A goal behind pace or a routine slipping.
    case behind
    /// Tasks that keep moving, or a goal that needs a catch-up.
    case slipping
    /// Past their date, Slack items, the inbox.
    case waiting
    /// Focus blocks that fit, asks from Slack or GitHub.
    case offer
    /// Stand-up and weekly review, outside the morning.
    case ready
    /// A goal on pace, with its quick log.
    case pace

    static func < (lhs: Urgency, rhs: Urgency) -> Bool { lhs.rawValue < rhs.rawValue }
  }

  static let visibleLimit = 4

  /// Stable within one urgency, so rows keep their place as others come and go.
  static func sorted<Row>(_ rows: [Row], urgency: (Row) -> Urgency) -> [Row] {
    rows.enumerated()
      .sorted { (urgency($0.element), $0.offset) < (urgency($1.element), $1.offset) }
      .map(\.element)
  }

  static func visible<Row>(_ rows: [Row], expanded: Bool) -> (shown: [Row], hidden: Int) {
    guard !expanded, rows.count > visibleLimit else { return (rows, 0) }
    return (Array(rows.prefix(visibleLimit)), rows.count - visibleLimit)
  }
}

/// Today's next few timed things, and a one-line summary of the rest.
struct PhoneNextUp: Equatable {
  struct Row: Equatable, Identifiable {
    let item: PlanItem
    let isNow: Bool
    var id: String { item.id }
  }

  struct Later: Equatable {
    let count: Int
    let titles: [String]
  }

  let rows: [Row]
  let later: Later?

  static let rowLimit = 3

  static func make(timed: [PlanItem], untimed: [TaskEntity], now: Date, limit: Int = rowLimit) -> PhoneNextUp {
    let upcoming = timed
      .filter { !$0.isDone && $0.end > now }
      .sorted { ($0.start, $0.end) < ($1.start, $1.end) }
    let rows = upcoming.prefix(limit).map { Row(item: $0, isNow: $0.start <= now) }
    let restTitles = upcoming.dropFirst(limit).map(\.title) + untimed.filter { !$0.completed }.map(\.title)
    let later = restTitles.isEmpty ? nil : Later(count: restTitles.count, titles: Array(restTitles.prefix(3)))
    return PhoneNextUp(rows: Array(rows), later: later)
  }

  var isEmpty: Bool { rows.isEmpty && later == nil }
}

enum PhoneFocusRing {
  /// How much of the planned time is used, 0...1. An open-ended session fills once an hour.
  static func fraction(for block: FocusBlockEntity, now: Date) -> Double {
    let active = block.activeSeconds(at: now)
    if block.isOpenEnded {
      return active.truncatingRemainder(dividingBy: 3600) / 3600
    }
    let planned = max(FocusBlockTiming.plannedSeconds(for: block), 1)
    return min(max(active / planned, 0), 1)
  }

  /// When the session ends if it runs on from now without another pause.
  static func endDate(for block: FocusBlockEntity, now: Date) -> Date? {
    guard !block.isOpenEnded else { return nil }
    return now.addingTimeInterval(max(FocusBlockTiming.remainingSeconds(for: block, now: now), 0))
  }

  static func minutesSoFar(_ block: FocusBlockEntity, now: Date) -> Int {
    Int((block.activeSeconds(at: now) / 60).rounded(.down))
  }
}

/// The Lock Screen and Dynamic Island show a session only while it is in progress: started, not
/// finished, inside its planned time and not forgotten. Apple's guidance is to end a Live Activity
/// as soon as its task is over, and the system caps one at eight hours.
enum PhoneFocusLiveActivityRule {
  static let maximumAge: TimeInterval = 8 * 60 * 60

  static func shows(_ block: FocusBlockEntity?, now: Date) -> Bool {
    guard let block, block.isActive, let startedAt = block.startedAt else { return false }
    guard now.timeIntervalSince(startedAt) < maximumAge else { return false }
    if block.isOpenEnded || block.status == .paused { return true }
    return FocusBlockTiming.remainingSeconds(for: block, now: now) > 0
  }

  /// When a shown activity should come down if nothing else changes first.
  static func endDate(for block: FocusBlockEntity, now: Date) -> Date? {
    guard let startedAt = block.startedAt else { return nil }
    let cap = startedAt.addingTimeInterval(maximumAge)
    guard block.status == .running, !block.isOpenEnded else { return cap }
    return min(cap, now.addingTimeInterval(max(FocusBlockTiming.remainingSeconds(for: block, now: now), 0)))
  }
}
