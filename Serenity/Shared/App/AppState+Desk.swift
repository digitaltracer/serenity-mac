import Foundation

/// What the Mac's pages do to a task, each with a way back.
extension AppState {
  func task(_ id: String) -> TaskEntity? { tasks.first { $0.id == id } }

  /// Tags the app writes for itself, which are never shown or typed.
  static func isOwnTag(_ tag: String) -> Bool {
    TaskLength.isTag(tag) || Snooze.isTag(tag) || tag == DailyReminder.tag || CalendarEventInfo.isDetailTag(tag) || tag == somedayTag || tag == TodayBriefing.calendarTag
      || tag.range(of: #"^top-\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil
  }

  static func ownWords(_ tags: [String]) -> [String] { tags.filter { !isOwnTag($0) } }

  private func change(_ id: String, _ message: String, _ change: @escaping (inout TaskEntity) -> Void) async {
    await undoable(message, [.task(id)]) { await adjustTask(id: id, change) }
  }

  func deskTick(_ id: String) async {
    guard let task = task(id) else { return }
    if task.completed { return await undoable("\(task.title) is back on the list", [.task(id)]) { await toggleTaskCompletion(id: id) } }
    let next = RecurrenceEngine.successor(for: { var done = task; done.completed = true; done.completedAt = Date(); return done }())?.dueDate
    let back = next.map { ". Back \(Calendar.current.isDateInTomorrow($0) ? "tomorrow" : "on \(DeskClock.day($0))")" } ?? ""
    await undoable("Done: \(task.title)\(back)", [.task(id)]) {
      if activeFocusBlock?.taskIds.contains(id) == true, let block = activeFocusBlock { await finishFocusBlock(id: block.id) }
      await toggleTaskCompletion(id: id)
    }
  }

  func deskDelete(_ id: String) async {
    guard let task = task(id) else { return }
    await undoable("Deleted \(task.title)", [.task(id)]) { await deleteTask(id: id) }
  }

  enum DeskDay: Equatable { case on(Date), none, someday }

  /// A new day has no time yet, unless it is asked to keep one.
  func deskMove(_ id: String, to day: DeskDay) async {
    guard let task = task(id) else { return }
    switch day {
    case .on(let date):
      let isToday = Calendar.current.isDateInToday(date), name = DeskClock.day(date)
      await undoable(isToday ? "\(task.title) is on today" : "\(task.title) moved to \(name == "Tomorrow" ? "tomorrow" : name)", [.task(id)]) {
        await adjustTask(id: id) { task in
          task.dueDate = Calendar.current.startOfDay(for: date)
          task.tags.removeAll { $0 == Self.somedayTag || Snooze.isTag($0) }
        }
      }
    case .none:
      await change(id, "\(task.title) has no day yet") { task in
        task.dueDate = nil
        task.tags.removeAll { $0 == Self.somedayTag }
      }
    case .someday:
      await undoable("\(task.title) is kept for someday", [.task(id)]) { await keepTaskForSomeday(id: id) }
    }
  }

  /// Nil takes the time off. A late task that gets a time gets it today.
  func deskSetHour(_ id: String, _ hour: Double?) async {
    guard let task = task(id) else { return }
    let calendar = Calendar.current, today = calendar.startOfDay(for: Date())
    let day = max(task.dueDate.map { calendar.startOfDay(for: $0) } ?? today, today)
    await change(id, hour.map { "\(task.title) at \(DeskClock.full($0))" } ?? "\(task.title) can be any time") { task in
      if let hour { task.dueDate = DeskClock.date(on: day, hour: hour) } else { task.dueDate = task.dueDate.map { calendar.startOfDay(for: $0) } }
      task.tags.removeAll { $0 == Self.somedayTag }
    }
  }

  func deskSetLength(_ id: String, _ minutes: Int) async {
    guard let task = task(id) else { return }
    await change(id, "\(task.title), \(DeskClock.length(Double(minutes)))") { $0.tags = TaskLength.tags($0.tags, minutes: minutes) }
  }

  func deskSetProject(_ id: String, _ projectID: String?) async {
    guard let task = task(id) else { return }
    let name = projects.first { $0.id == projectID }?.name
    await change(id, name.map { "\(task.title) is in \($0)" } ?? "\(task.title) has no project") { $0.projectId = projectID }
  }

  func deskSetPriority(_ id: String, _ priority: TaskPriority) async {
    await change(id, priority == .medium ? "Normal priority" : "\(priority == .high ? "High" : "Low") priority") { $0.priority = priority }
  }

  func deskSetRepeat(_ id: String, _ pattern: TaskRecurringPattern?) async {
    await change(id, pattern.map(DeskWords.repeats) ?? "Does not repeat") { task in
      task.recurring = pattern
      // Something that comes back needs a day to come back from.
      if pattern != nil, task.dueDate == nil { task.dueDate = Calendar.current.startOfDay(for: Date()) }
    }
  }

  func deskSetRemindsDaily(_ id: String, _ isOn: Bool) async {
    await change(id, isOn ? "Reminds you every day" : "Reminds you once, on the day") { $0.tags = DailyReminder.tags($0.tags, isOn: isOn) }
  }

  func deskSetTags(_ id: String, _ typed: String) async {
    guard let task = task(id) else { return }
    let words = typed.split(whereSeparator: { ",# ".contains($0) }).map { $0.lowercased() }
    guard words != Self.ownWords(task.tags) else { return }
    await adjustTask(id: id) { $0.tags = words + $0.tags.filter(Self.isOwnTag) }
  }

  func deskSetWords(_ id: String, title: String, notes: String) async {
    guard let task = task(id) else { return }
    let name = title.trimmingCharacters(in: .whitespacesAndNewlines), about = notes.trimmingCharacters(in: .whitespacesAndNewlines)
    guard (!name.isEmpty && name != task.title) || about != (task.description ?? "") else { return }
    await adjustTask(id: id) { task in
      if !name.isEmpty { task.title = name }
      task.description = about.isEmpty ? nil : about
    }
  }

  func deskAddStep(_ id: String, _ title: String) async {
    let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !name.isEmpty else { return }
    await adjustTask(id: id) { task in
      task.subtasks.append(TaskSubtask(id: UUID().uuidString, title: name, completed: false, order: (task.subtasks.map(\.order).max() ?? -1) + 1))
    }
  }

  func deskRenameStep(_ id: String, _ stepID: String, _ title: String) async {
    let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !name.isEmpty else { return }
    await change(id, "Step renamed") { task in
      for i in task.subtasks.indices where task.subtasks[i].id == stepID { task.subtasks[i].title = name }
    }
  }

  func deskRemoveStep(_ id: String, _ stepID: String) async {
    await change(id, "Step removed") { $0.subtasks.removeAll { $0.id == stepID } }
  }

  func deskFocus(_ id: String) async {
    guard let task = task(id) else { return }
    if let block = focusBlocks(on: Date()).first(where: { $0.status == .planned && $0.taskIds == [id] && $0.end > Date() }) {
      await startFocusBlock(id: block.id)
    } else {
      let minutes = min(max(Int(TaskLength.minutes(of: task)), Self.focusLengthRange.lowerBound), Self.focusLengthRange.upperBound)
      await startFocus(title: task.title, minutes: minutes, goalId: nil, taskId: id)
    }
  }

  /// Saves what the add box holds, as one change with one way back.
  func deskAdd(_ things: [DeskThing], source: String?) async {
    let meeting = meetingFollowUp, now = Date(), today = Calendar.current.startOfDay(for: now)
    let subjects = things.flatMap { thing -> [UndoSubject] in
      switch thing.kind {
      case .task: [.task(thing.id)]
      case .other(let item): undoSubjects(of: [item])
      }
    }
    await undoable(DeskWords.added(things, now: now), subjects) {
      for thing in things {
        switch thing.kind {
        case .other(let item): await saveVoiceCaptureItems([item], tag: source ?? "typed", now: now)
        case .task(let draft):
          let day = draft.isUndated ? nil : draft.day ?? today
          let task = TaskEntity(
            id: thing.id, title: draft.title, description: meeting?.note, completed: false, completedAt: nil, priority: draft.priority,
            dueDate: day.map { day in draft.hour.map { DeskClock.date(on: day, hour: $0) } ?? day }, projectId: draft.projectID,
            tags: DailyReminder.tags(TaskLength.tags(draft.tags + [source, meeting?.tag].compactMap { $0 }, minutes: draft.minutes), isOn: draft.remindsDaily == true && day != nil),
            createdAt: now, updatedAt: now, subtasks: [], recurring: draft.repeats, userId: nil
          )
          do { try await createTask(task) } catch { showError(title: "The task could not be added", message: error.localizedDescription) }
        }
      }
      await refreshCoreWorkflowData()
    }
  }
}

/// One of the things the add box is about to add.
struct DeskThing: Identifiable, Equatable {
  struct Draft: Equatable {
    var title: String
    var day: Date?
    var isUndated = false
    var hour: Double?
    var minutes: Int?
    var projectID: String?
    var tags: [String] = []
    var priority = TaskPriority.medium
    var repeats: TaskRecurringPattern?
    /// Every day until its day. Nil when that was never said, false when it was turned off.
    var remindsDaily: Bool?
  }

  enum Kind: Equatable {
    case task(Draft)
    /// A goal logged, a routine kept, a task finished or a line for the journal.
    case other(VoiceCaptureItem)
  }

  var id = UUID().uuidString
  var kind: Kind

  init(_ reading: DeskReading) {
    kind = .task(Draft(title: reading.title, day: reading.day, hour: reading.hour, minutes: reading.minutes, projectID: reading.projectID, tags: reading.tags, repeats: reading.repeats))
  }

  init(_ item: VoiceCaptureItem) {
    id = item.id
    guard item.kind == .task else {
      kind = .other(item)
      return
    }
    let day = item.dueDate.map { Calendar.current.startOfDay(for: $0) }
    kind = .task(Draft(title: item.text, day: day, hour: item.hasTime ? item.dueDate.map { DeskClock.hour(of: $0) } : nil, minutes: item.minutes, projectID: item.projectId, remindsDaily: item.remindsDaily))
  }

  var isTask: Bool { if case .task = kind { true } else { false } }

  /// The thing in its own words.
  var words: String {
    switch kind {
    case .task(let draft): draft.title
    case .other(let item): item.text
    }
  }

  /// What one line means when it is not something to do: "ran 5 km", "sent the invoice", "walked this morning".
  static func finished(_ text: String, context: VoiceCaptureContext) -> VoiceCaptureItem? {
    if let logged = VoiceGoalMatcher.split(text, goals: context.goals).first(where: { $0.kind == .goalCheckIn }) { return logged }
    let said = Set(text.lowercased().split { !$0.isLetter }.map(String.init))
    func words(_ name: String) -> Set<String> { Set(name.lowercased().split { !$0.isLetter }.map(String.init).filter { $0.count > 3 }) }
    guard !said.isDisjoint(with: ["done", "finished", "sent", "paid", "did", "walked", "read"]) else { return nil }
    // Most of its name has to be said, so "get the report done" stays a task.
    func isNamed(_ name: String) -> Bool {
      let own = words(name)
      return !own.isEmpty && Double(own.intersection(said).count) / Double(own.count) > 0.5
    }
    if let task = context.openTask(named: text), isNamed(task.title) { return VoiceCaptureItem(kind: .taskDone, text: task.title, taskId: task.id) }
    if let routine = context.routines.first(where: { isNamed($0.title) }) { return VoiceCaptureItem(kind: .routineDone, text: routine.title, routineId: routine.id) }
    return nil
  }
}

/// The page's own wording.
enum DeskWords {
  static func repeats(_ pattern: TaskRecurringPattern) -> String {
    let n = max(pattern.interval, 1)
    if pattern.type == .daily, pattern.weekdaysOnly == true { return "Weekdays" }
    switch pattern.type {
    case .daily: return n == 1 ? "Every day" : "Every \(n) days"
    case .weekly: return n == 1 ? "Every week" : "Every \(n) weeks"
    case .monthly: return n == 1 ? "Every month" : "Every \(n) months"
    case .custom: return n == 1 ? "Every day" : "Every \(n) days"
    }
  }

  static func priority(_ priority: TaskPriority) -> String {
    switch priority {
    case .high: "High priority"
    case .medium: "Priority"
    case .low: "Low priority"
    }
  }

  static func late(_ due: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
    let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: due), to: calendar.startOfDay(for: now)).day ?? 0
    return days == 1 ? "1 day late" : "\(days) days late"
  }

  static func added(_ things: [DeskThing], now: Date) -> String {
    guard things.count == 1, let thing = things.first else { return "\(things.count) things in place" }
    switch thing.kind {
    case .task(let draft):
      if draft.isUndated { return "Added, with no day yet" }
      guard let day = draft.day, !Calendar.current.isDate(day, inSameDayAs: now) else { return "Added" }
      let name = DeskClock.day(day, now: now)
      return "Added to \(name == "Tomorrow" ? "tomorrow" : name)"
    case .other(let item): return item.kind == .taskDone ? "Done: \(item.text)" : item.kind == .journal ? "Saved in your journal" : "Logged"
    }
  }

  static func mood(_ mood: JournalMood) -> String { mood.rawValue.prefix(1).uppercased() + mood.rawValue.dropFirst() }
  static let moods: [JournalMood] = [.happy, .excited, .neutral, .stressed, .sad]
}
