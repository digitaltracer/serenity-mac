import Foundation

/// The Tasks tab's plain lists: ActionHub without the board.
enum PhoneTaskList: String, CaseIterable, Identifiable {
  case inbox
  case today
  case upcoming
  case someday
  case projects

  var id: String { rawValue }

  var title: String {
    switch self {
    case .inbox: return "Inbox"
    case .today: return "Today"
    case .upcoming: return "Upcoming"
    case .someday: return "Someday"
    case .projects: return "Projects"
    }
  }

  /// Tasks in the list. Today keeps what was ticked today at the bottom so a tick doesn't vanish the row.
  func tasks(from all: [TaskEntity], now: Date = Date(), calendar: Calendar = .current) -> [TaskEntity] {
    let startOfToday = calendar.startOfDay(for: now)
    let startOfTomorrow = calendar.date(byAdding: .day, value: 1, to: startOfToday) ?? now
    let visible = all.filter { !Snooze.isSnoozed($0.tags, on: now, calendar: calendar) }
    let isSomeday: (TaskEntity) -> Bool = { $0.tags.contains(AppState.somedayTag) }
    let byDue: (TaskEntity, TaskEntity) -> Bool = { ($0.dueDate ?? .distantFuture, $0.title) < ($1.dueDate ?? .distantFuture, $1.title) }

    switch self {
    case .inbox:
      return visible
        .filter { !$0.completed && $0.dueDate == nil && !isSomeday($0) }
        .sorted { $0.createdAt > $1.createdAt }
    case .today:
      let open = visible.filter { task in
        guard !task.completed, let due = task.dueDate else { return false }
        return due < startOfTomorrow
      }
      let doneToday = visible.filter { task in
        guard task.completed, let completedAt = task.completedAt else { return false }
        return calendar.isDate(completedAt, inSameDayAs: now) && (task.dueDate.map { $0 < startOfTomorrow } ?? false)
      }
      return open.sorted(by: byDue) + doneToday.sorted(by: byDue)
    case .upcoming:
      return visible
        .filter { task in
          guard !task.completed, let due = task.dueDate else { return false }
          return due >= startOfTomorrow
        }
        .sorted(by: byDue)
    case .someday:
      return visible
        .filter { !$0.completed && isSomeday($0) }
        .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    case .projects:
      return []
    }
  }

  /// Upcoming tasks grouped by their day, soonest first.
  static func groupedByDay(_ tasks: [TaskEntity], calendar: Calendar = .current) -> [(day: Date, tasks: [TaskEntity])] {
    let groups = Dictionary(grouping: tasks.filter { $0.dueDate != nil }) { calendar.startOfDay(for: $0.dueDate!) }
    return groups.keys.sorted().map { (day: $0, tasks: groups[$0] ?? []) }
  }
}

extension PhoneTaskList {
  /// The Monday that starts next week, never tomorrow: on a Sunday, "Next week" and "Tomorrow" must differ.
  static func nextWeek(after now: Date = Date(), calendar: Calendar = .current) -> Date {
    let inTwoDays = calendar.date(byAdding: .day, value: 2, to: calendar.startOfDay(for: now)) ?? now
    return WeeklyReview.nextMonday(after: inTwoDays, calendar: calendar)
  }
}
