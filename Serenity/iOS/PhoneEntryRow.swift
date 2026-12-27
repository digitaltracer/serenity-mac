#if os(iOS)
import SwiftUI

/// Which row is open, which are on their way out, and what a list is asked to show.
@MainActor
final class PhoneListModel: ObservableObject {
  @Published var openID: String?
  /// Ticked, and shown so for a moment before they leave.
  @Published private(set) var ticked: Set<String> = []
  @Published private(set) var leaving: Set<String> = []
  @Published var flash: String?
  /// Counts up when the list should go back to its start.
  @Published var top = 0
  @Published var workout: PhoneWorkoutRequest?
  var openHeight: CGFloat = 0
  /// Lights the stretch of the hill that belongs to the open row.
  var light: (ClosedRange<Double>?) -> Void = { _ in }

  private var calm: Bool { UIAccessibility.isReduceMotionEnabled }

  func toggle(_ id: String, lights span: ClosedRange<Double>? = nil) {
    let opens = openID != id
    PhoneHaptics.selection()
    withAnimation(SerenityLook.Motion.calm(SerenityLook.Motion.row, calm)) { openID = opens ? id : nil }
    light(opens ? span : nil)
  }

  /// Shows the tick, lets the row go, then makes the change with Undo.
  func finish(_ id: String, _ message: String, _ subjects: [UndoSubject], in appState: AppState, tick: Bool = true, change: @escaping () async -> Void) {
    guard !leaving.contains(id), !ticked.contains(id) else { return }
    PhoneHaptics.tick()
    if tick { ticked.insert(id) }
    Task {
      if tick, !calm { try? await Task.sleep(for: .milliseconds(400)) }
      light(nil)
      withAnimation(SerenityLook.Motion.calm(SerenityLook.Motion.row, calm)) {
        leaving.insert(id)
        if openID == id { openID = nil }
      }
      if !calm { try? await Task.sleep(for: .milliseconds(360)) }
      await appState.undoable(message, subjects, change: change)
      ticked.remove(id)
      leaving.remove(id)
    }
  }
}

/// One thing of a day: its time or length, its tick, its name, and in place what can be done with it.
struct PhoneEntryRow: View {
  /// The small line under the name.
  enum Note { case project, day }

  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var sheets: PhoneSheets
  @ObservedObject var list: PhoneListModel
  let entry: DayShape.Entry
  let task: TaskEntity?
  let now: Date
  var note = Note.project
  var isNext = false
  var isFirst = false
  var isLast = false

  private var running: Bool { entry.kind == .focus && appState.activeFocusBlock?.id == entry.id }

  var body: some View {
    PhoneRow(
      time: time,
      timeIsGuess: entry.kind == .task && entry.hour == nil && task.map { TaskLength.chosenMinutes(in: $0.tags) == nil } ?? false,
      title: entry.title,
      note: noteText,
      isLate: entry.isLate,
      node: entry.kind == .meeting || (entry.kind == .focus && task == nil) ? .moment : .tick,
      isNow: isNext || running,
      isDone: list.ticked.contains(entry.id),
      isOpen: list.openID == entry.id,
      isFirst: isFirst,
      isLast: isLast,
      start: start,
      tick: tick,
      toggle: { list.toggle(entry.id, lights: span) }
    ) {
      if let task {
        if let notes = task.description, !notes.isEmpty { Text(markdown(notes)).look(PhoneText.note).foregroundStyle(PhoneLook.dim).lineLimit(12) }
        ForEach(task.subtasks.sorted { $0.order < $1.order }) { step in
          PhoneStep(step: step) {
            PhoneHaptics.tick()
            Task { await appState.toggleSubtask(taskID: task.id, subtaskID: step.id) }
          }
        }
      } else if entry.kind == .workout, let plan = appState.routine(id: entry.id)?.plan, !plan.sessions.isEmpty {
        Text(plan.sessions.map(\.name).joined(separator: ", ")).look(PhoneText.note).foregroundStyle(PhoneLook.dim)
      }
    } actions: {
      actions
    }
    .background {
      RoundedRectangle(cornerRadius: 22, style: .circular)
        .fill(PhoneLook.sun.opacity(list.flash == entry.id ? 0.22 : 0))
        .animation(.easeOut(duration: list.flash == entry.id ? 0.1 : 1.6), value: list.flash)
    }
    .contextMenu { if let task { menu(task) } }
    .id("row-\(entry.id)")
    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { if list.openID == entry.id { list.openHeight = $0 } }
    .transition(.opacity)
  }

  private var time: String {
    if entry.isAllDay { return "all day" }
    if entry.isRoughly, let hour = entry.hour { return hour < 12 ? "morning" : hour < 17 ? "afternoon" : "evening" }
    guard let hour = entry.hour else { return "\(Int(entry.minutes)) min" }
    return PhoneClock.text(hour: hour)
  }

  private var noteText: String? {
    switch entry.kind {
    case .meeting:
      let length = entry.isAllDay ? nil : PhoneClock.length(entry.minutes)
      let people = task.flatMap(CalendarEventInfo.otherAttendees(of:)).flatMap { $0 > 0 ? "with \($0) other\($0 == 1 ? "" : "s")" : nil }
      return [length, people].compactMap { $0 }.joined(separator: " ").nilIfEmpty
    case .focus:
      return "Focus, \(PhoneClock.length(entry.minutes))"
    case .workout:
      let progress = appState.routineSummaries(now: now).first { $0.id == entry.id }?.weekProgress
      return appState.workoutRowSummary(routineId: entry.id, now: now) ?? progress.map { "Workout, \($0.done) of \($0.target) this week" } ?? "Workout"
    case .task:
      if entry.isLate, let due = task?.dueDate {
        let calendar = Calendar.current
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: due), to: calendar.startOfDay(for: now)).day ?? 0
        return "\(days) day\(days == 1 ? "" : "s") late"
      }
      if note == .day { return task?.dueDate.map { PhoneClock.day($0, now: now) } ?? (task?.tags.contains(AppState.somedayTag) == true ? "Someday" : "No day yet") }
      return task?.projectId.flatMap { id in appState.projects.first { $0.id == id }?.name }
    }
  }

  private func markdown(_ text: String) -> AttributedString {
    (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
  }

  private var span: ClosedRange<Double>? {
    guard let start = entry.hour, let end = entry.end else { return nil }
    return LandscapeLayout.u(hour: start - 0.12)...LandscapeLayout.u(hour: end + 0.12)
  }

  private var start: (title: String, run: () -> Void)? {
    if running { return ("Open", openFocus) }
    if entry.kind == .workout {
      let today = appState.todayWorkout(routineId: entry.id), resumes = today.map { $0.hasSets && !$0.isFinished } ?? false
      return resumes ? ("Resume", { list.workout = appState.phoneWorkoutRequest(routineId: entry.id) }) : nil
    }
    guard isNext, let task else { return nil }
    return ("Start", { focus(on: task) })
  }

  private var tick: (() -> Void)? {
    switch entry.kind {
    case .meeting: return nil
    case .workout:
      // Only today can be logged.
      guard appState.routineSummaries(now: now).contains(where: { $0.id == entry.id && $0.isScheduledToday }) else { return nil }
      return { list.finish(entry.id, "Done", [.routine(entry.id)], in: appState) { await appState.toggleRoutineDone(id: entry.id) } }
    case .task, .focus:
      guard let task else { return nil }
      return { list.finish(entry.id, doneMessage(task), [.task(task.id)], in: appState) { await appState.toggleTaskCompletion(id: task.id) } }
    }
  }

  private func doneMessage(_ task: TaskEntity) -> String {
    guard let next = RecurrenceEngine.successor(for: task)?.dueDate else { return "Done" }
    return "Done. Back \(Calendar.current.isDateInTomorrow(next) ? "tomorrow" : "on " + next.formatted(.dateTime.weekday(.wide).day().month(.wide)))"
  }

  // MARK: What can be done with it

  /// Due today or late, so the way out is tomorrow. Anything else can come to today.
  private var isDue: Bool { task?.dueDate.map { $0 < Snooze.tomorrow(after: now) } ?? false }

  @ViewBuilder
  private var actions: some View {
    switch entry.kind {
    case .task:
      if let task {
        Button("Focus \(focusLength(entry.minutes)) min") { focus(on: task) }.buttonStyle(PhoneGoStyle())
        Button(isDue ? "Tomorrow" : "Today") { move(task, tomorrow: isDue) }.buttonStyle(PhoneGoStyle(quiet: true))
        Button("Edit") { sheets.open(.task(TaskDraft(task: task))) }.buttonStyle(PhoneGoStyle(quiet: true))
        Button("Remove") { remove(task) }.buttonStyle(PhoneGoStyle(quiet: true)).accessibilityLabel("Remove \(task.title)")
      }
    case .meeting:
      if let task {
        Button("Take notes") { sheets.open(.notes(task.id, task.description ?? "")) }.buttonStyle(PhoneGoStyle())
        Button("Remove") { remove(task) }.buttonStyle(PhoneGoStyle(quiet: true)).accessibilityLabel("Remove \(task.title)")
      }
    case .focus:
      Button(running ? "Open" : "Start now") {
        guard !running else { return openFocus() }
        begin { await appState.startFocusBlock(id: entry.id) }
      }
      .buttonStyle(PhoneGoStyle())
      Button("Remove") { Task { await appState.deleteFocusBlock(id: entry.id) } }.buttonStyle(PhoneGoStyle(quiet: true)).accessibilityLabel("Remove this focus time")
    case .workout:
      if tick != nil { Button("Start") { list.workout = appState.phoneWorkoutRequest(routineId: entry.id) }.buttonStyle(PhoneGoStyle()) }
      Button("Open in Gym") {
        appState.focusedRoutineID = entry.id
        appState.setSection(.routines)
      }
      .buttonStyle(PhoneGoStyle(quiet: tick != nil))
      if tick != nil {
        Button("Not today") {
          list.finish(entry.id, appState.skipMessage(entry.id), [.routine(entry.id)], in: appState, tick: false) { await appState.toggleRoutineSkip(id: entry.id) }
        }
        .buttonStyle(PhoneGoStyle(quiet: true))
      }
    }
  }

  @ViewBuilder
  private func menu(_ task: TaskEntity) -> some View {
    if entry.kind == .task {
      Menu("Hide until") {
        Button("Tomorrow") { Task { await appState.snoozeTask(id: task.id, until: Snooze.tomorrow()) } }
        Button("Next week") { Task { await appState.snoozeTask(id: task.id, until: PhoneTaskList.nextWeek()) } }
      }
      if !task.tags.contains(AppState.somedayTag) {
        Button("Keep for someday") {
          list.finish(entry.id, "Kept for someday", [.task(task.id)], in: appState, tick: false) { await appState.keepTaskForSomeday(id: task.id) }
        }
      }
      Button("Focus with no set length") { begin { await appState.startFocus(title: task.title, minutes: nil, goalId: nil, taskId: task.id) } }
    }
    Button("Edit") { sheets.open(.task(TaskDraft(task: task))) }
    Button("Remove", role: .destructive) { remove(task) }
  }

  private func move(_ task: TaskEntity, tomorrow: Bool) {
    let calendar = Calendar.current, day = tomorrow ? Snooze.tomorrow(after: now) : calendar.startOfDay(for: now)
    // A time you chose stays, unless the day it was for has passed.
    let due = task.dueDate.flatMap { due -> Date? in
      guard due >= calendar.startOfDay(for: now), NudgePlan.isTimed(due, calendar: calendar) else { return nil }
      let parts = calendar.dateComponents([.hour, .minute], from: due)
      return calendar.date(bySettingHour: parts.hour ?? 0, minute: parts.minute ?? 0, second: 0, of: day)
    } ?? day
    list.finish(entry.id, tomorrow ? "Moved to tomorrow" : "Moved to today", [.task(task.id)], in: appState, tick: false) {
      await appState.adjustTask(id: task.id) { task in
        task.dueDate = due
        task.tags.removeAll { $0 == AppState.somedayTag }
      }
    }
  }

  private func remove(_ task: TaskEntity) {
    list.finish(entry.id, "Removed", [.task(task.id)], in: appState, tick: false) { await appState.deleteTask(id: task.id) }
  }

  private func focusLength(_ minutes: Double) -> Int { min(max(Int(minutes), AppState.focusLengthRange.lowerBound), 99) }

  private func focus(on task: TaskEntity) {
    let minutes = focusLength(TaskLength.minutes(of: task))
    begin { await appState.startFocus(title: task.title, minutes: minutes, goalId: nil, taskId: task.id) }
  }

  private func begin(_ start: @escaping () async -> Void) {
    PhoneHaptics.success()
    Task {
      await start()
      if appState.activeFocusBlock != nil { openFocus() }
    }
  }

  /// Focus lives on Today.
  private func openFocus() {
    if appState.selectedSection != .home { appState.setSection(.home) }
    appState.isPhoneFocusPresented = true
  }
}

/// Finished today: struck through, and a touch brings it back.
struct PhoneDoneRow: View {
  let title: String
  let undo: () -> Void

  var body: some View {
    Button(action: undo) {
      HStack(spacing: 12) {
        SerenityIconView(.tick, size: 18)
        Text(title).look(SerenityLook.TextStyle(size: 16)).strikethrough(true, color: PhoneLook.dim.opacity(0.6)).lineLimit(1)
        Spacer(minLength: 0)
      }
      .foregroundStyle(PhoneLook.dim)
      .padding(.leading, 60)
      .padding(.trailing, 8)
      .frame(minHeight: 44)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel("\(title), done")
    .accessibilityHint("Opens it again")
  }
}
#endif
