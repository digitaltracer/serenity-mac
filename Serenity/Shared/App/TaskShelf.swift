import Foundation

/// Tasks as the Tasks page and a project sort them: late, day by day, with no day yet, kept for someday, and done.
struct TaskShelf: Equatable {
  struct Group: Identifiable, Equatable {
    enum Kind: Hashable { case late, day(Date), noDay, someday }

    let kind: Kind
    let tasks: [TaskEntity]

    var id: Kind { kind }
    var minutes: Double { TaskShelf.minutes(tasks) }
  }

  let late: Group
  let days: [Group]
  let noDay: Group
  let someday: Group
  /// Finished in the last seven days, by the day it was finished, the newest first.
  let done: [Group]
  let earlier: [TaskEntity]

  var open: [TaskEntity] { late.tasks + days.flatMap(\.tasks) + noDay.tasks }
  var recent: [TaskEntity] { done.flatMap(\.tasks) }
  func on(_ day: Date) -> [TaskEntity] { days.first { $0.kind == .day(day) }?.tasks ?? [] }

  static func minutes(_ tasks: [TaskEntity]) -> Double { tasks.reduce(0) { $0 + TaskLength.minutes(of: $1) } }

  /// The day a task belongs to: its own, or the one it is hidden until.
  static func day(of task: TaskEntity, now: Date, calendar: Calendar = .current) -> Date? {
    if Snooze.isSnoozed(task.tags, on: now, calendar: calendar), let back = Snooze.returnDayKey(of: task.tags).flatMap({ Snooze.day(fromKey: $0, calendar: calendar) }) {
      return max(back, task.dueDate.map { calendar.startOfDay(for: $0) } ?? back)
    }
    return task.dueDate.map { calendar.startOfDay(for: $0) }
  }

  /// `today` is the order of today's list, which the day itself works out.
  static func make(_ tasks: [TaskEntity], withMeetings: Bool = false, today order: [String] = [], now: Date = Date(), calendar: Calendar = .current) -> TaskShelf {
    let today = calendar.startOfDay(for: now), weekAgo = calendar.date(byAdding: .day, value: -6, to: today) ?? today
    var late: [TaskEntity] = [], days: [Date: [TaskEntity]] = [:], noDay: [TaskEntity] = [], someday: [TaskEntity] = [], done: [Date: [TaskEntity]] = [:], earlier: [TaskEntity] = []
    for task in tasks {
      let isMeeting = WeeklyRecap.isCalendarEvent(task)
      if isMeeting, !withMeetings { continue }
      if task.completed {
        let day = calendar.startOfDay(for: task.completedAt ?? task.updatedAt)
        if day >= weekAgo { done[day, default: []].append(task) } else { earlier.append(task) }
        continue
      }
      // A meeting that is over is behind you, and never late.
      if isMeeting, (TaskLength.interval(of: task)?.end ?? task.dueDate ?? now) <= now, task.dueDate.map({ $0 < today || NudgePlan.isTimed($0, calendar: calendar) }) ?? true { continue }
      if let day = day(of: task, now: now, calendar: calendar) {
        if day < today { late.append(task) } else { days[day, default: []].append(task) }
      } else if task.tags.contains(AppState.somedayTag) {
        someday.append(task)
      } else {
        noDay.append(task)
      }
    }
    let place = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
    func byHour(_ a: TaskEntity, _ b: TaskEntity) -> Bool {
      func key(_ task: TaskEntity) -> (Date, Date) { (task.dueDate.flatMap { NudgePlan.isTimed($0, calendar: calendar) ? $0 : nil } ?? .distantFuture, task.createdAt) }
      return key(a) < key(b)
    }
    func byPlace(_ a: TaskEntity, _ b: TaskEntity) -> Bool {
      let left = place[a.id] ?? .max, right = place[b.id] ?? .max
      return left == right ? byHour(a, b) : left < right
    }
    return TaskShelf(
      late: Group(kind: .late, tasks: late.sorted { ($0.dueDate ?? now, $0.createdAt) < ($1.dueDate ?? now, $1.createdAt) }),
      days: days.keys.sorted().map { day in Group(kind: .day(day), tasks: (days[day] ?? []).sorted(by: day == today ? byPlace : byHour)) },
      noDay: Group(kind: .noDay, tasks: noDay.sorted { $0.createdAt > $1.createdAt }),
      someday: Group(kind: .someday, tasks: someday.sorted { $0.createdAt > $1.createdAt }),
      done: done.keys.sorted(by: >).map { day in Group(kind: .day(day), tasks: (done[day] ?? []).sorted { ($0.completedAt ?? $0.updatedAt) < ($1.completedAt ?? $1.updatedAt) }) },
      earlier: earlier.sorted { ($0.completedAt ?? $0.updatedAt) > ($1.completedAt ?? $1.updatedAt) }
    )
  }
}
