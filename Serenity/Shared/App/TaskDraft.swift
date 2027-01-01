import Foundation

/// A task while it is being changed. Nothing is saved until it is applied to the task.
struct TaskDraft: Equatable, Identifiable {
  enum Repeat: Equatable, Hashable, CaseIterable {
    case never, daily, weekdays, weekly, monthly, days

    var title: String {
      switch self {
      case .never: "Never"
      case .daily: "Every day"
      case .weekdays: "Weekdays"
      case .weekly: "Every week"
      case .monthly: "Every month"
      case .days: "Every few days"
      }
    }
  }

  let id: String
  var title: String
  var notes: String
  /// The start of its day, nil when it has none.
  var day: Date?
  var isSomeday: Bool
  /// Minutes since midnight, nil for any time.
  var time: Int?
  var minutes: Int?
  var projectID: String?
  var priority: TaskPriority
  var repeats: Repeat
  var everyDays: Int
  var until: Date?
  var tags: String
  var steps: [TaskSubtask]
  /// Every day until its day. Nil when it was not on to begin with.
  var remindsDaily: Bool?

  init(task: TaskEntity, calendar: Calendar = .current) {
    id = task.id
    title = task.title
    notes = task.description ?? ""
    day = task.dueDate.map { calendar.startOfDay(for: $0) }
    isSomeday = task.tags.contains(AppState.somedayTag)
    time = task.dueDate.flatMap { due in
      guard NudgePlan.isTimed(due, calendar: calendar) else { return nil }
      let parts = calendar.dateComponents([.hour, .minute], from: due)
      return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }
    minutes = TaskLength.chosenMinutes(in: task.tags)
    projectID = task.projectId
    priority = task.priority
    let pattern = task.recurring
    repeats = switch pattern?.type {
    case nil: .never
    case .daily: pattern?.weekdaysOnly == true ? .weekdays : .daily
    case .weekly: .weekly
    case .monthly: .monthly
    case .custom: .days
    }
    everyDays = pattern?.type == .custom ? max(pattern?.interval ?? 10, 1) : 10
    until = pattern?.endDate
    tags = task.tags.filter { !Self.isOwnTag($0) }.joined(separator: ", ")
    steps = task.subtasks.sorted { $0.order < $1.order }
    remindsDaily = DailyReminder.isOn(task) ? true : nil
  }

  /// Tags the app keeps for itself, which are never shown.
  static func isOwnTag(_ tag: String) -> Bool {
    TaskLength.isTag(tag) || Snooze.isTag(tag) || tag == DailyReminder.tag || tag == AppState.somedayTag || tag.hasPrefix("google-") || tag.hasPrefix("top-")
  }

  var isNamed: Bool { !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

  mutating func move(to day: Date?, calendar: Calendar = .current) {
    self.day = day.map { calendar.startOfDay(for: $0) }
    isSomeday = false
    if day == nil { time = nil }
  }

  /// A time needs a day: today, when none was chosen.
  mutating func set(time: Int?, now: Date = Date(), calendar: Calendar = .current) {
    self.time = time
    if time != nil, day == nil { move(to: now, calendar: calendar) }
  }

  mutating func addStep(_ title: String) {
    let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !title.isEmpty else { return }
    steps.append(TaskSubtask(id: UUID().uuidString, title: title, completed: false, order: steps.count))
  }

  /// What was not changed here stays as the task has it now.
  func apply(to task: inout TaskEntity, calendar: Calendar = .current) {
    let was = TaskDraft(task: task, calendar: calendar)
    task.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
    let notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
    task.description = notes.isEmpty ? nil : notes
    if day != was.day || time != was.time {
      task.dueDate = day.flatMap { day in time.map { calendar.date(bySettingHour: $0 / 60, minute: $0 % 60, second: 0, of: day) ?? day } ?? day }
    }
    task.projectId = projectID
    task.priority = priority
    if repeats != was.repeats || everyDays != was.everyDays || until != was.until {
      let type: RecurringType? = switch repeats {
      case .never: nil
      case .daily, .weekdays: .daily
      case .weekly: .weekly
      case .monthly: .monthly
      case .days: .custom
      }
      task.recurring = type.map { TaskRecurringPattern(type: $0, interval: repeats == .days ? max(everyDays, 1) : 1, endDate: until, weekdaysOnly: repeats == .weekdays ? true : nil) }
    }
    var tags = task.tags.filter { Self.isOwnTag($0) && $0 != AppState.somedayTag && !(Snooze.isTag($0) && day != was.day) }
    if isSomeday { tags.append(AppState.somedayTag) }
    var own: [String] = []
    for tag in self.tags.split(separator: ",").map({ $0.trimmingCharacters(in: CharacterSet(charactersIn: "# ").union(.whitespacesAndNewlines)) }) where !tag.isEmpty && !Self.isOwnTag(tag) && !own.contains(tag) { own.append(tag) }
    task.tags = TaskLength.tags(own + tags, minutes: minutes)
    if let remindsDaily { task.tags = DailyReminder.tags(task.tags, isOn: remindsDaily) }
    task.subtasks = steps.filter { !$0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.enumerated().map { i, step in
      var step = step
      step.title = step.title.trimmingCharacters(in: .whitespacesAndNewlines)
      step.order = i
      return step
    }
  }
}
