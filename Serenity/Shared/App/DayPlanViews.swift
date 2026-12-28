import SwiftUI

enum DayPlanText {
  static func range(_ start: Date, _ end: Date) -> String {
    let style = Date.FormatStyle.dateTime.hour().minute()
    return "\(start.formatted(style))–\(end.formatted(style))"
  }

  static func bookAll(_ count: Int) -> String {
    switch count {
    case 1: return "Book it"
    case 2: return "Book both"
    default: return "Book all"
    }
  }
}
