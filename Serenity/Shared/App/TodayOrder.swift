import Foundation

/// The order you gave today's list by hand. It lasts for that day.
struct TodayOrder: Equatable {
  var day: String
  var ids: [String]

  init(day: String, ids: [String]) {
    self.day = day
    self.ids = ids
  }

  init?(stored: Any?) {
    guard let stored = stored as? [String: Any], let day = stored["day"] as? String, let ids = stored["ids"] as? [String] else { return nil }
    self.init(day: day, ids: ids)
  }

  var stored: [String: Any] { ["day": day, "ids": ids] }

  static func key(for now: Date, calendar: Calendar = .current) -> String {
    RoutineDay.key(for: calendar.startOfDay(for: now), calendar: calendar)
  }
}
