import Foundation

/// Where things stand beside each other in a day of hours. Plain numbers.
enum HourLanes {
  /// Hours since that day's midnight; what ends on the next day ends at 24.
  static func hour(_ date: Date, on day: Date, calendar: Calendar = .current) -> Double {
    let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: day), to: calendar.startOfDay(for: date)).day ?? 0
    guard days == 0 else { return days > 0 ? 24 : 0 }
    let parts = calendar.dateComponents([.hour, .minute, .second], from: date)
    return Double(parts.hour ?? 0) + Double(parts.minute ?? 0) / 60 + Double(parts.second ?? 0) / 3600
  }

  /// Your day, wider when something lies outside of it.
  static func hours(_ items: [PlanItem], day: DayHours, now: Date, calendar: Calendar = .current) -> ClosedRange<Int> {
    let starts = items.map { Int(hour($0.start, on: now, calendar: calendar)) }, ends = items.map { Int(hour($0.end, on: now, calendar: calendar).rounded(.up)) }
    let from = min(starts.min() ?? 24, day.start.hour), to = max(ends.max() ?? 0, day.end.hour + (day.end.minute > 0 ? 1 : 0))
    return max(from, 0)...min(max(to, from + 1), 24)
  }

  /// A short thing is drawn taller than it lasts, so it needs its own column sooner.
  static func placed(_ items: [PlanItem], atLeast minutes: Double) -> [PlanItem] {
    var result: [PlanItem] = [], group: [PlanItem] = [], ends: [Date] = []
    func close() {
      result += group.map { item in
        var item = item
        item.columns = ends.count
        return item
      }
      (group, ends) = ([], [])
    }
    for var item in items.sorted(by: { ($0.start, $0.end) < ($1.start, $1.end) }) {
      if let last = ends.max(), item.start >= last { close() }
      let end = max(item.end, item.start.addingTimeInterval(minutes * 60))
      if let free = ends.firstIndex(where: { $0 <= item.start }) { (item.column, ends[free]) = (free, end) } else {
        item.column = ends.count
        ends.append(end)
      }
      group.append(item)
    }
    close()
    return result
  }
}
