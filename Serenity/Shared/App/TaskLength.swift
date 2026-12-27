import Foundation

/// How long a task takes. The only place that says so. A length you chose is kept as a tag, so it needs
/// no new column and syncs with the task; it is never shown among the tags.
enum TaskLength {
  static let tagPrefix = "length-"
  /// A task nobody gave a length.
  static let usualMinutes: Double = 30
  static let range = 5...720

  static func isTag(_ tag: String) -> Bool { tag.hasPrefix(tagPrefix) && Int(tag.dropFirst(tagPrefix.count)) != nil }

  static func shownTags(_ tags: [String]) -> [String] { tags.filter { !isTag($0) } }

  /// The tags with this length in place of any other; nil takes it off.
  static func tags(_ tags: [String], minutes: Int?) -> [String] {
    shownTags(tags) + (minutes.map { ["\(tagPrefix)\(min(max($0, range.lowerBound), range.upperBound))"] } ?? [])
  }

  /// The length you chose, if you did.
  static func chosenMinutes(in tags: [String]) -> Int? {
    tags.last(where: isTag).flatMap { Int($0.dropFirst(tagPrefix.count)) }.flatMap { range.contains($0) ? $0 : nil }
  }

  /// A meeting keeps its real end, whatever its tags say.
  static func minutes(of task: TaskEntity) -> Double {
    guard WeeklyRecap.isCalendarEvent(task), let start = task.dueDate, let end = CalendarEventInfo.end(of: task) else {
      return chosenMinutes(in: task.tags).map(Double.init) ?? usualMinutes
    }
    return end.timeIntervalSince(start) / 60
  }

  static func interval(of task: TaskEntity) -> DateInterval? {
    task.dueDate.map { DateInterval(start: $0, duration: minutes(of: task) * 60) }
  }
}
