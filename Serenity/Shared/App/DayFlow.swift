import Foundation

/// When each thing on today's list starts if you go down it in order. What does not fit before the next
/// set time lets a shorter one go first.
struct DayFlow: Equatable {
  struct Stop: Identifiable, Equatable {
    let entry: DayShape.Entry
    /// Hours since midnight; nil for something that lasts all day.
    let start: Double?
    let isFixed: Bool

    var id: String { entry.id }
    var end: Double? { start.map { $0 + entry.minutes / 60 } }
  }

  enum Figure: Equatable {
    case finishedBy(Double)
    case until(String, Double)
    case freeUntil(Double)
    /// More than fits before midnight.
    case left(minutes: Double)
    /// Only things whose hour has gone.
    case waiting(Int)
    case allDone
  }

  let now: Double
  let stops: [Stop]

  /// The first thing that is yours to begin.
  var next: Stop? { stops.first { !$0.isFixed } }
  private var timed: [Stop] { stops.filter { $0.start != nil } }

  static func make(_ shape: DayShape) -> DayFlow {
    let fixed = shape.fixed
    var waiting = shape.waiting, clock = shape.now, placed: [Stop] = []
    while !waiting.isEmpty {
      let ahead = fixed.first { ($0.end ?? 0) > clock + 0.001 }
      let fits = waiting.firstIndex { entry in ahead.map { clock + entry.minutes / 60 <= ($0.hour ?? 0) + 0.001 } ?? true }
      guard let fits else {
        clock = max(clock, ahead?.end ?? clock)
        continue
      }
      let entry = waiting.remove(at: fits)
      placed.append(Stop(entry: entry, start: clock, isFixed: false))
      clock += entry.minutes / 60
    }
    let allDay = shape.entries.filter { $0.isAllDay && !$0.isDone }.map { Stop(entry: $0, start: nil, isFixed: true) }
    let timed = (placed + fixed.map { Stop(entry: $0, start: $0.hour, isFixed: true) }).enumerated()
      .sorted { ($0.element.start ?? 0, $0.offset) < ($1.element.start ?? 0, $1.offset) }
      .map(\.element)
    return DayFlow(now: shape.now, stops: allDay + timed)
  }

  var figure: Figure {
    if let last = timed.last(where: { !$0.isFixed }), let end = last.end {
      return end < 24 ? .finishedBy(end) : .left(minutes: timed.filter { !$0.isFixed }.reduce(0) { $0 + $1.entry.minutes })
    }
    if let during = timed.first(where: { !$0.entry.isRoughly && ($0.start ?? 0) <= now && ($0.end ?? 0) > now }) { return .until(during.entry.title, during.end ?? now) }
    if let ahead = timed.first(where: { ($0.start ?? 0) > now }) { return .freeUntil(ahead.start ?? now) }
    let gone = timed.filter { ($0.end ?? 0) <= now }.count
    return gone > 0 ? .waiting(gone) : .allDone
  }

  /// The hours the strip shows: from now to at least the evening, longer when the day runs on.
  var span: ClosedRange<Double> {
    let last = timed.compactMap(\.end).max() ?? 0
    return now...min(max(22.25, now + 4, last + 0.25), now + 16)
  }

  /// Hours to name under the strip, clear of "Now" and of the edge.
  var marks: [Int] {
    let step = span.upperBound - span.lowerBound > 10 ? 3 : span.upperBound - span.lowerBound > 5 ? 2 : 1
    let first = Int((now + 0.09 * (span.upperBound - now)).rounded(.up))
    return stride(from: first, through: Int(span.upperBound), by: step).filter { Double($0) < span.upperBound - 0.04 * (span.upperBound - now) }
  }

  /// Start times worth offering for something this long: now, after each set thing, this evening.
  static func openings(minutes: Double, fixed: [DayShape.Entry], from: Double?, last: Double = 22) -> [(name: String, hour: Double)] {
    let length = minutes / 60, busy = fixed.filter { $0.hour != nil && !$0.isRoughly }
    func isFree(_ hour: Double) -> Bool {
      hour + length <= last && busy.allSatisfy { hour + length <= ($0.hour ?? 0) + 0.001 || hour >= ($0.end ?? 0) - 0.001 }
    }
    var offers: [(name: String, hour: Double)] = []
    if let from { if isFree(from) { offers.append(("Now", from)) } } else if isFree(9) { offers.append(("Morning", 9)) }
    for entry in busy { if let end = entry.end, end > from ?? 0, isFree(end) { offers.append(("After \(entry.title)", end)) } }
    if from ?? 0 < 20, isFree(20) { offers.append(("This evening", 20)) }
    return offers.sorted { $0.hour < $1.hour }
  }
}

/// Times and lengths as the Mac writes them.
enum DeskClock {
  static var uses12: Bool { DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .current)?.contains("a") ?? true }

  /// "3:00", without AM or PM where the row already says enough.
  static func short(_ hour: Double) -> String {
    let minutes = Int((hour * 60).rounded()), h = minutes / 60 % 24
    return String(format: "%d:%02d", uses12 ? (h + 11) % 12 + 1 : h, minutes % 60)
  }

  /// "3:00 PM"
  static func full(_ hour: Double) -> String {
    uses12 ? "\(short(hour)) \(isMorning(hour) ? "AM" : "PM")" : short(hour)
  }

  /// "3 PM"
  static func mark(_ hour: Int) -> String {
    uses12 ? "\((hour % 24 + 11) % 12 + 1) \(isMorning(Double(hour)) ? "AM" : "PM")" : "\(hour % 24):00"
  }

  private static func isMorning(_ hour: Double) -> Bool { Int((hour * 60).rounded()) / 60 % 24 < 12 }

  static func length(_ minutes: Double) -> String {
    let all = max(Int(minutes.rounded()), 0), hours = all / 60, rest = all % 60
    return hours == 0 ? "\(rest) min" : rest == 0 ? "\(hours) h" : "\(hours) h \(rest) min"
  }

  /// "31", or "4.5" while there is little.
  static func hours(_ minutes: Double, exact: Bool = false) -> String {
    let hours = minutes / 60
    return GoalReport.format(exact || hours < 10 ? (hours * 10).rounded() / 10 : hours.rounded())
  }

  /// False for something that has a day but no hour.
  static func isTimed(_ date: Date) -> Bool { NudgePlan.isTimed(date, calendar: .current) }

  static func hour(of date: Date, calendar: Calendar = .current) -> Double {
    let parts = calendar.dateComponents([.hour, .minute], from: date)
    return Double(parts.hour ?? 0) + Double(parts.minute ?? 0) / 60
  }

  static func date(on day: Date, hour: Double, calendar: Calendar = .current) -> Date {
    let start = calendar.startOfDay(for: day), minutes = Int((hour * 60).rounded())
    return calendar.date(bySettingHour: minutes / 60 % 24, minute: minutes % 60, second: 0, of: start) ?? start
  }

  /// "Today", "Tomorrow", "Wednesday", or "Monday 4 January".
  static func day(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
    let away = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
    switch away {
    case 0: return "Today"
    case 1: return "Tomorrow"
    case -1: return "Yesterday"
    case -6 ... -2, 2...6: return date.formatted(.dateTime.weekday(.wide))
    default: return long(date)
    }
  }

  /// The day in the middle of a sentence.
  static func dayInLine(_ date: Date) -> String {
    let name = day(date)
    return ["Today", "Tomorrow", "Yesterday"].contains(name) ? name.lowercased() : name
  }

  /// "21 to 27 December".
  static func span(_ first: Date, _ last: Date, calendar: Calendar = .current) -> String {
    let isSame = calendar.isDate(first, equalTo: last, toGranularity: .month)
    func date(_ day: Date) -> String { "\(day.formatted(.dateTime.day())) \(day.formatted(.dateTime.month(.wide)))" }
    return "\(isSame ? first.formatted(.dateTime.day()) : date(first)) to \(date(last))"
  }

  static func long(_ date: Date) -> String {
    "\(date.formatted(.dateTime.weekday(.wide))) \(date.formatted(.dateTime.day())) \(date.formatted(.dateTime.month(.wide)))"
  }
}
