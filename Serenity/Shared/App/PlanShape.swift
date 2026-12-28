import Foundation

/// The days ahead as Plan shows them: what is on each, how much that adds up to, and their seven hills.
struct PlanShape: Equatable {
  struct Day: Equatable, Identifiable {
    /// 0 is today.
    let offset: Int
    let date: Date
    /// What is left to do, in the order of the day.
    let entries: [DayShape.Entry]
    let done: [DayShape.Entry]

    var id: Int { offset }
    var minutes: Double { entries.reduce(0) { $0 + ($1.isBooked ? 0 : $1.minutes) } }
    /// The first thing at a set time.
    var start: Double? { entries.filter { !$0.isRoughly }.compactMap(\.hour).min() }
  }

  static let count = 7
  let days: [Day]

  static func make(
    tasks: [TaskEntity],
    focusBlocks: [FocusBlockEntity] = [],
    routines: [RoutineSummary] = [],
    topThree: Set<String> = [],
    order: TodayOrder? = nil,
    hours: DayHours = .standard,
    now: Date = Date(),
    calendar: Calendar = .serenity
  ) -> PlanShape {
    let today = calendar.startOfDay(for: now)
    return PlanShape(days: (0..<count).map { offset in
      guard offset > 0, let date = calendar.date(byAdding: .day, value: offset, to: today) else {
        let shape = DayShape.make(tasks: tasks, focusBlocks: focusBlocks, routines: routines, topThree: topThree, order: order, hours: hours, now: now, calendar: calendar)
        return Day(offset: 0, date: today, entries: shape.open, done: shape.entries.filter { $0.isDone && $0.kind != .meeting })
      }
      let onDay = tasks.filter { task in !task.completed && task.dueDate.map { calendar.isDate($0, inSameDayAs: date) } ?? false }
      // "3 times a week" says nothing about which days, so only a workout with days of its own is on one.
      let workouts = routines.compactMap { summary -> RoutineSummary? in
        guard summary.routine.isWorkout, case .weekdays = summary.routine.schedule else { return nil }
        return RoutineStreaks.summary(for: summary.routine, checks: [:], now: calendar.date(byAdding: .hour, value: 12, to: date) ?? date, calendar: calendar)
      }
      let shape = DayShape.make(tasks: onDay, focusBlocks: focusBlocks, routines: workouts, topThree: topThree, hours: hours, now: date, calendar: calendar)
      return Day(offset: offset, date: date, entries: shape.entries.filter { $0.isAllDay && !$0.isDone } + shape.waiting + shape.fixed, done: [])
    })
  }

  // MARK: The hills

  static func u(day: Int) -> Double { (Double(day) + 0.5) / Double(count) }
  static func day(at u: Double) -> Int { min(max(Int((u * Double(count)).rounded(.down)), 0), count - 1) }

  /// Heights of equal places along the hill, `spread` wide each.
  static func hill(_ heights: [Double], spread: Double, place: (Int) -> Double) -> (Double) -> Double {
    let peaks = heights.enumerated().filter { $0.element > 0 }.map { (place($0.offset), $0.element) }
    return { u in
      0.07 + peaks.reduce(0) { sum, peak in
        let d = u - peak.0
        return abs(d) > spread * 5 ? sum : sum + peak.1 * exp(-d * d / (2 * spread * spread))
      }
    }
  }

  var hill: (Double) -> Double {
    let most = max(240, days.map(\.minutes).max() ?? 0)
    return Self.hill(days.map { pow($0.minutes / most, 1.5) }, spread: 0.037, place: Self.u(day:))
  }
}
