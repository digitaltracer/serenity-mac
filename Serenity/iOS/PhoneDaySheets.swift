#if os(iOS)
import SwiftUI

// The sheets of a day: its three, closing it, and what Slack suggests.

/// A line to choose with a ring, one of a few.
struct PhonePickRow: View {
  let title: String
  var note: String?
  var noteIsLate = false
  let isOn: Bool
  var isLast = false
  let turn: () -> Void
  @Environment(\.isEnabled) private var isEnabled

  var body: some View {
    Button {
      PhoneHaptics.selection()
      turn()
    } label: {
      HStack(spacing: 14) {
        PhoneNode(kind: .tick, isNow: false, isDone: isOn, onCard: true)
        VStack(alignment: .leading, spacing: 1) {
          Text(title).look(PhoneText.body).foregroundStyle(PhoneLook.ink)
          if let note { Text(note).look(PhoneText.detail).foregroundStyle(noteIsLate ? PhoneLook.late : PhoneLook.dim) }
        }
        .multilineTextAlignment(.leading)
        .lineLimit(3)
        Spacer(minLength: 0)
      }
      .padding(.vertical, 9)
      .frame(minHeight: 56)
      .overlay(alignment: .bottom) { if !isLast { PhoneLook.hairline.frame(height: 1).padding(.leading, 33) } }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .opacity(isEnabled ? 1 : 0.4)
    .accessibilityAddTraits(isOn ? .isSelected : [])
  }
}

/// Up to three tasks out of all that are open. Those already chosen stand first.
private struct PhoneThree: View {
  @EnvironmentObject private var appState: AppState
  @Binding var picks: [String]
  /// Chosen when the sheet opened, so that rows do not jump under the finger.
  let first: [String]
  @State private var showsAll = false

  var body: some View {
    let tasks = FocusLinkSheet.taskChoices(appState.tasks).filter { !WeeklyRecap.isCalendarEvent($0) }
    let list = tasks.filter { first.contains($0.id) } + tasks.filter { !first.contains($0.id) }
    let shown = Array(list.prefix(showsAll ? 40 : 6))
    VStack(alignment: .leading, spacing: 0) {
      if list.isEmpty { Text("There is nothing to choose from.").look(PhoneText.note).foregroundStyle(PhoneLook.dim).padding(.vertical, 10) }
      ForEach(shown) { task in
        let isOn = picks.contains(task.id), due = PhoneDue(task)
        PhonePickRow(title: task.title, note: due.words, noteIsLate: due.isLate, isOn: isOn, isLast: task.id == shown.last?.id) {
          if let at = picks.firstIndex(of: task.id) { picks.remove(at: at) } else if picks.count < 3 { picks.append(task.id) }
        }
        .disabled(!isOn && picks.count >= 3)
      }
      if list.count > shown.count { Button("Show more") { showsAll = true }.buttonStyle(PhoneQuietStyle()).padding(.leading, -12) }
    }
  }
}

/// When a task is due, in a few words.
struct PhoneDue {
  let words: String
  let isLate: Bool

  init(_ task: TaskEntity, now: Date = Date()) {
    let calendar = Calendar.current
    guard let due = task.dueDate else {
      isLate = false
      words = task.tags.contains(AppState.somedayTag) ? "Someday" : "No day yet"
      return
    }
    let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: due), to: calendar.startOfDay(for: now)).day ?? 0
    isLate = days > 0
    let time = NudgePlan.isTimed(due, calendar: calendar) ? ", \(due.formatted(date: .omitted, time: .shortened))" : ""
    words = isLate ? "\(days) day\(days == 1 ? "" : "s") late" : PhoneClock.day(due, now: now) + time
  }
}

/// A sheet's name, and one line about it.
struct PhoneSheetHead: View {
  let title: String
  var note: String?

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(title).look(PhoneText.sheetTitle).foregroundStyle(PhoneLook.ink).accessibilityAddTraits(.isHeader)
      if let note { Text(note).look(PhoneText.note).foregroundStyle(PhoneLook.dim) }
    }
    .fixedSize(horizontal: false, vertical: true)
  }
}

// MARK: - Today's three

struct PhoneTopThreeSheet: View {
  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var sheets: PhoneSheets
  @State private var picks: [String]
  @State private var first: [String] = []

  init(picks: [String]) { _picks = State(initialValue: picks) }

  var body: some View {
    PhoneSheetFrame {
      VStack(alignment: .leading, spacing: 10) {
        PhoneSheetHead(title: "Today's top three", note: picks.isEmpty ? "The ones that would make it a good day" : "\(picks.count) of 3")
        PhoneThree(picks: $picks, first: first)
      }
    } foot: {
      Button("Cancel") { sheets.leave(appState) }.buttonStyle(PhoneGoStyle(quiet: true, wide: true))
      Button("Save", action: save).buttonStyle(PhoneSaveStyle())
    }
    .onAppear {
      first = appState.topThreeTasks().map(\.id)
      remember()
    }
    .onChange(of: picks) { remember() }
  }

  private func remember() {
    let picks = picks
    sheets.unsaved = { [weak appState] in Set(appState?.topThreeTasks().map(\.id) ?? []) == Set(picks) ? nil : .topThree(picks) }
  }

  private func save() {
    let picks = picks, was = first
    sheets.close()
    guard Set(picks) != Set(was) else { return }
    PhoneHaptics.success()
    Task { await appState.undoable(picks.isEmpty ? "No top three today" : "Today's top three are set", Set(picks + was).map { .task($0) }) { await appState.setTopThree(taskIDs: picks, for: Date()) } }
  }
}

// MARK: - Closing the day

/// What was chosen and written before the day is closed.
struct PhoneClosing: Equatable {
  var three: [String]?
  var words = ""
}

struct PhoneCloseDaySheet: View {
  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var sheets: PhoneSheets
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var three: [String]
  @State private var words: String
  @State private var first: [String] = []
  @State private var isClosing = false
  private let wasOpened: Bool

  init(_ closing: PhoneClosing) {
    _three = State(initialValue: closing.three ?? [])
    _words = State(initialValue: closing.words)
    wasOpened = closing.three != nil
  }

  private var tomorrow: Date { Snooze.tomorrow() }

  var body: some View {
    let open = appState.overdueTasks.filter { !WeeklyRecap.isCalendarEvent($0) } + appState.todayTasks.filter { !$0.completed && !WeeklyRecap.isCalendarEvent($0) }
    PhoneSheetFrame {
      VStack(alignment: .leading, spacing: 0) {
        PhoneSheetHead(title: "Close the day", note: figures)
        PhoneBeside(spacing: 0, alignment: .lastTextBaseline) {
          PhoneFormTitle(open.isEmpty ? "Still open" : "Still open, \(open.count)")
          Spacer(minLength: 8)
          if open.count > 1 { Button("Move all to tomorrow") { moveAll(open) }.buttonStyle(PhoneQuietStyle(isStrong: true)).padding(.horizontal, -12).padding(.vertical, -8) }
        }
        if open.isEmpty { Text("Nothing from today is left open.").look(PhoneText.body).foregroundStyle(PhoneLook.ink).padding(.bottom, 4) }
        ForEach(open) { task in
          PhoneStillOpenRow(task: task, isLast: task.id == open.last?.id).transition(.opacity)
        }
        PhoneFormTitle(three.isEmpty ? "Tomorrow's top three" : "Tomorrow's top three, \(three.count) of 3")
        PhoneThree(picks: $three, first: first)
        PhoneFormTitle("One line for the journal")
        PhoneField(prompt: "How did today go?", text: $words, style: SerenityLook.TextStyle(size: 19, scalesWith: .title3), lines: 2...12)
      }
      .animation(SerenityLook.Motion.calm(SerenityLook.Motion.row, reduceMotion), value: open.map(\.id))
    } foot: {
      Button("Not now") { sheets.leave(appState) }.buttonStyle(PhoneGoStyle(quiet: true, wide: true))
      Button("Close the day", action: close).buttonStyle(PhoneSaveStyle()).disabled(isClosing)
    }
    .onAppear {
      first = appState.topThreeTasks(on: tomorrow).map(\.id)
      if !wasOpened { three = first }
      remember()
    }
    .onChange(of: three) { remember() }
    .onChange(of: words) { remember() }
  }

  private var figures: String {
    appState.phoneDayInFigures()
  }

  private func moveAll(_ open: [TaskEntity]) {
    PhoneHaptics.tick()
    Task {
      await appState.undoable("Moved \(open.count) tasks to tomorrow", open.map { .task($0.id) }) {
        for task in open { await appState.scheduleTask(id: task.id, on: Snooze.tomorrow()) }
      }
    }
  }

  private func remember() {
    let now = PhoneClosing(three: three, words: words), day = tomorrow
    sheets.unsaved = { [weak appState] in
      let was = Set(appState?.topThreeTasks(on: day).map(\.id) ?? [])
      return now.words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && Set(now.three ?? []) == was ? nil : .closeDay(now)
    }
  }

  private func close() {
    let (three, words, day) = (three, words, tomorrow)
    isClosing = true
    Task {
      await appState.setTopThree(taskIDs: three, for: day)
      await appState.completeShutdown(journalLine: words)
      PhoneHaptics.success()
      sheets.close()
      appState.showToast("The day is closed")
    }
  }
}

private struct PhoneStillOpenRow: View {
  @EnvironmentObject private var appState: AppState
  let task: TaskEntity
  let isLast: Bool
  @State private var isTicked = false
  @State private var isMoving = false

  var body: some View {
    let due = PhoneDue(task)
    HStack(alignment: .top, spacing: 14) {
      Button {
        guard !isTicked else { return }
        PhoneHaptics.tick()
        isTicked = true
        run("Done", pause: true) { await appState.toggleTaskCompletion(id: task.id) }
      } label: {
        PhoneNode(kind: .tick, isNow: false, isDone: isTicked, onCard: true).frame(width: 19, height: 44).contentShape(Rectangle().inset(by: -10))
      }
      .buttonStyle(.plain)
      .accessibilityLabel("Done: \(task.title)")
      VStack(alignment: .leading, spacing: 1) {
        VStack(alignment: .leading, spacing: 1) {
          Text(task.title).look(PhoneText.body).foregroundStyle(PhoneLook.ink).lineLimit(3)
          if due.isLate { Text(due.words).look(PhoneText.detail).foregroundStyle(PhoneLook.late) }
        }
        .padding(.top, 11)
        PhoneBeside(spacing: 6) {
          Button("Tomorrow") { run("Moved to tomorrow") { await appState.scheduleTask(id: task.id, on: Snooze.tomorrow()) } }
          Button("Next week") { run("Moved to next week") { await appState.scheduleTask(id: task.id, on: PhoneTaskList.nextWeek()) } }
        }
        .buttonStyle(PhoneSmallStyle())
      }
      Spacer(minLength: 0)
    }
    .padding(.bottom, 2)
    .overlay(alignment: .bottom) { if !isLast { PhoneLook.hairline.frame(height: 1).padding(.leading, 33) } }
    .disabled(isMoving)
  }

  private func run(_ message: String, pause: Bool = false, _ change: @escaping () async -> Void) {
    isMoving = true
    Task {
      if pause { try? await Task.sleep(for: .milliseconds(400)) }
      await appState.undoable(message, [.task(task.id)], change: change)
      isMoving = false
    }
  }
}

/// A small pill on a sheet, for a list of many.
struct PhoneSmallStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .look(PhoneText.detail)
      .lineLimit(1)
      .foregroundStyle(PhoneLook.ink.opacity(0.76))
      .padding(.horizontal, 13)
      .frame(minHeight: 32)
      .background(PhoneLook.ink.opacity(0.07), in: Capsule())
      .opacity(configuration.isPressed ? 0.6 : 1)
      .padding(.vertical, 6)
      .contentShape(Rectangle())
  }
}

extension AppState {
  /// "6 done, 58 min in focus, 2 of 3 routines"
  func phoneDayInFigures(_ now: Date = Date()) -> String {
    let day = PhoneDaySnapshot.make(tasks: tasks, focusBlocks: focusBlocks, routines: routineSummaries(now: now), now: now)
    return ["\(day.tasksDone) done", day.focusMinutes > 0 ? "\(PhoneClock.length(Double(day.focusMinutes))) in focus" : nil, day.routinesDue > 0 ? "\(day.routinesDone) of \(day.routinesDue) routines" : nil]
      .compactMap { $0 }.joined(separator: ", ")
  }
}

// MARK: - From Slack

/// Tasks Slack suggests, each with the words it came from. Nothing becomes a task before you say so.
struct PhoneSlackSheet: View {
  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var sheets: PhoneSheets
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    let waiting = appState.slackProposals.filter { $0.status == .pending }
    PhoneSheetFrame {
      VStack(alignment: .leading, spacing: 0) {
        PhoneSheetHead(title: "From Slack", note: waiting.isEmpty ? looked : "Nothing becomes a task before you say so")
        if waiting.isEmpty { Text("Nothing is waiting.").look(PhoneText.body).foregroundStyle(PhoneLook.ink).padding(.vertical, 18) }
        ForEach(waiting) { proposal in
          PhoneProposal(proposal: proposal)
            .overlay(alignment: .bottom) { if proposal.id != waiting.last?.id { PhoneLook.hairline.frame(height: 1) } }
            .transition(.opacity)
        }
      }
      .animation(SerenityLook.Motion.calm(SerenityLook.Motion.row, reduceMotion), value: waiting.map(\.id))
    } foot: {
      if waiting.count > 1 {
        Button("Leave all out") { Task { await appState.deskLeaveOut(waiting) } }.buttonStyle(PhoneGoStyle(quiet: true, wide: true))
      }
      Button("Done") { sheets.close() }.buttonStyle(PhoneSaveStyle())
    }
  }

  private var looked: String {
    guard appState.slackIntegrationState.connected else { return "Join Slack under Connections in Settings first" }
    guard let last = appState.slackIntegrationState.lastSyncAt else { return "Serenity has not looked yet" }
    return "Last looked \(PhoneClock.day(last).lowercased()) at \(last.formatted(date: .omitted, time: .shortened))"
  }
}

private struct PhoneProposal: View {
  @EnvironmentObject private var appState: AppState
  let proposal: SlackProposal
  @State private var isDeciding = false

  var body: some View {
    let task = proposal.targetTaskID.flatMap { id in appState.tasks.first { $0.id == id } }, isUpdate = proposal.kind == .update
    let changes = DraftChanges.rows(payload: proposal.payload, isUpdate: isUpdate, target: task)
    VStack(alignment: .leading, spacing: 6) {
      Text(isUpdate ? "Change “\(task?.title ?? proposal.payload.title ?? "a task")”" : proposal.payload.title ?? "A task").look(PhoneText.row).foregroundStyle(PhoneLook.ink)
      ForEach(Array(changes.enumerated()), id: \.offset) { _, change in
        Text(change.before.map { "\(change.label): \($0) to \(change.after)" } ?? "\(change.label): \(change.after)").look(PhoneText.note).foregroundStyle(PhoneLook.ink.opacity(0.76))
      }
      Text("“\(proposal.source.excerpt)”").look(PhoneText.note).foregroundStyle(PhoneLook.ink.opacity(0.76)).lineLimit(6)
      if let reason = proposal.reason { Text(reason).look(PhoneText.detail).foregroundStyle(PhoneLook.dim) }
      Text("\(proposal.source.author) in #\(proposal.source.channelName), \(PhoneClock.day(proposal.source.sentAt))").look(PhoneText.detail).foregroundStyle(PhoneLook.dim)
      PhoneBeside(spacing: 4) {
        Button(isUpdate ? "Change it" : "Add") { decide { await appState.deskAccept(proposal) } }.buttonStyle(PhoneChoiceStyle(isOn: false))
        Button("Leave it out") { decide { await appState.deskLeaveOut([proposal]) } }.buttonStyle(PhoneGoStyle(quiet: true))
        Spacer(minLength: 0)
        if let link = proposal.source.permalink.flatMap(URL.init(string:)) { Link("Open in Slack", destination: link).buttonStyle(PhoneQuietStyle()) }
      }
      .disabled(isDeciding)
      .padding(.top, 2)
    }
    .fixedSize(horizontal: false, vertical: true)
    .padding(.top, 16)
    .padding(.bottom, 12)
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private func decide(_ run: @escaping () async -> Void) {
    PhoneHaptics.tick()
    isDeciding = true
    Task {
      await run()
      isDeciding = false
    }
  }
}
#endif
