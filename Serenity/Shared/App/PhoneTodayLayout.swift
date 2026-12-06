import Foundation

/// The cards on the phone's Today, top to bottom.
enum PhoneTodayCard: String, CaseIterable, Equatable {
  case focus
  case needsYou
  case nextUp
  case topThree
  case routines
  case goals
  case shutdown
}

enum PhoneTodayLayout {
  static let eveningStartHour = 18

  static let dayOrder: [PhoneTodayCard] = [.focus, .needsYou, .nextUp, .topThree, .routines, .goals, .shutdown]

  /// From 6 PM until the routine day rolls over at 3 AM.
  static func isEvening(_ now: Date, calendar: Calendar = .current) -> Bool {
    let hour = calendar.component(.hour, from: now)
    return hour >= eveningStartHour || hour < RoutineDay.rolloverHour
  }

  /// In the evening, routines still open and a due shutdown move to the top; the rest keep their order.
  static func order(now: Date, routinesOpen: Bool, shutdownDue: Bool, calendar: Calendar = .current) -> [PhoneTodayCard] {
    guard isEvening(now, calendar: calendar) else { return dayOrder }
    var first: [PhoneTodayCard] = []
    if routinesOpen { first.append(.routines) }
    if shutdownDue { first.append(.shutdown) }
    return first + dayOrder.filter { !first.contains($0) }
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
