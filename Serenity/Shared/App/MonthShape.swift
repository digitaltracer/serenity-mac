import Foundation

/// The last four weeks as a hill with one rise a day: routines kept, or words written.
struct MonthShape: Equatable {
  static let count = 28

  struct Day: Equatable {
    let date: Date
    /// Kept or written on that day.
    var amount: Int
    /// Out of how many, when it is counted out of something.
    var of = 0
  }

  /// Oldest first, today last.
  let days: [Day]

  static func u(day: Int) -> Double { (Double(day) + 0.7) / 28.4 }
  static func day(at u: Double) -> Int { min(max(Int((u * 28.4 - 0.7).rounded()), 0), count - 1) }

  private static func dates(to today: Date, _ calendar: Calendar) -> [Date] {
    (0..<count).map { calendar.date(byAdding: .day, value: $0 - count + 1, to: today) ?? today }
  }

  /// Routines kept each day, out of those that were due and already there.
  static func kept(routines: [RoutineEntity], checks: [RoutineCheckEntity], now: Date = Date(), calendar: Calendar = .serenity) -> MonthShape {
    let active = routines.filter { !$0.archived }, ids = Set(active.map(\.id))
    var done: [String: Int] = [:]
    for check in checks where check.status == .done && ids.contains(check.routineId) { done[check.day, default: 0] += 1 }
    return MonthShape(days: dates(to: RoutineDay.current(now: now, calendar: calendar), calendar).map { date in
      let kept = done[RoutineDay.key(for: date, calendar: calendar)] ?? 0
      let due = active.filter { calendar.startOfDay(for: $0.createdAt) <= date && RoutineStreaks.isScheduled($0.schedule, on: date, calendar: calendar) }.count
      return Day(date: date, amount: kept, of: max(due, kept))
    })
  }

  static func words(_ entries: [JournalEntryEntity], now: Date = Date(), calendar: Calendar = .serenity) -> MonthShape {
    var words: [Date: Int] = [:]
    for entry in entries { words[calendar.startOfDay(for: entry.date), default: 0] += Self.words(in: entry.content) }
    return MonthShape(days: dates(to: calendar.startOfDay(for: now), calendar).map { Day(date: $0, amount: words[$0] ?? 0) })
  }

  static func words(in text: String) -> Int { text.split { $0.isWhitespace || $0.isNewline }.count }

  var keptHill: (Double) -> Double {
    PlanShape.hill(days.map { 0.74 * pow(Double($0.amount) / Double(max(3, $0.of)), 1.35) }, spread: 0.0175, place: Self.u(day:))
  }

  var wordsHill: (Double) -> Double {
    let most = Double(max(30, days.map(\.amount).max() ?? 0))
    return PlanShape.hill(days.map { $0.amount == 0 ? 0 : 0.22 + 0.72 * (Double($0.amount) / most).squareRoot() }, spread: 0.0155, place: Self.u(day:))
  }

  /// The days to write under the hill: its first, the start of each week, and today, none of them touching.
  func marks(calendar: Calendar = .serenity) -> [Int] {
    let weeks = days.indices.filter { calendar.component(.weekday, from: days[$0].date) == calendar.firstWeekday && (3..<(days.count - 4)).contains($0) }
    return ((weeks.first ?? 9) >= 5 ? [0] : []) + weeks + [days.count - 1]
  }
}
