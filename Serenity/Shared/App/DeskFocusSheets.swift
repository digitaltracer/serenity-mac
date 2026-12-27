import SwiftUI

/// Quick lengths, any other number of minutes, or none.
private struct DeskFocusLength: View {
  @Binding var minutes: Int?
  var canBeOpen = true
  @EnvironmentObject private var desk: DeskModel
  @State private var typed = ""

  private static let usual = [15, 25, 45, 60, 90]

  var body: some View {
    HStack(spacing: 6) {
      ForEach(Self.usual, id: \.self) { length in choice(DeskClock.length(Double(length)), isOn: minutes == length) { minutes = length } }
      DeskRingField(id: .own("focus-length"), placeholder: "Other", text: $typed) { desk.focus = nil }
        .frame(width: 60)
        .accessibilityLabel("Another length in minutes")
      if canBeOpen { choice("No end", isOn: minutes == nil) { minutes = nil } }
    }
    .onAppear { show() }
    .onChange(of: minutes) { _, _ in show() }
    .onChange(of: typed) { _, now in
      // Kept as typed; 5 minutes to 4 hours is applied when it starts.
      if let number = Int(now.filter(\.isNumber)), number > 0 { minutes = number }
    }
  }

  private func choice(_ name: String, isOn: Bool, _ choose: @escaping () -> Void) -> some View {
    Button(name) {
      desk.focus = nil
      choose()
    }
    .buttonStyle(DeskQuietStyle(look: isOn ? .strong : .filled, height: 32, padding: 11))
    .accessibilityAddTraits(isOn ? .isSelected : [])
  }

  private func show() {
    if let minutes, !Self.usual.contains(minutes) { if Int(typed) != minutes { typed = String(minutes) } } else if !typed.isEmpty { typed = "" }
  }
}

/// A list of names to choose one from, or none of them.
private struct DeskNameMenu: View {
  let none: String
  let rows: [(id: String, name: String, note: String)]
  let chosen: String?
  let pick: (String?) -> Void

  var body: some View {
    let list = VStack(spacing: 0) {
      DeskMenuRow(title: none, isChosen: chosen == nil) { pick(nil) }
      ForEach(rows, id: \.id) { row in DeskMenuRow(title: row.name, note: row.note, isChosen: row.id == chosen) { pick(row.id) } }
    }
    if rows.count > 9 { ScrollView { list }.frame(height: 300) } else { list }
  }
}

@MainActor private struct DeskGoalChip: View {
  let id: String?
  let pick: (String?) -> Void
  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var desk: DeskModel

  var body: some View {
    let goals = appState.goals.filter { $0.status == .active }
    if !goals.isEmpty {
      DeskChip(id: "focus-goal", text: goals.first { $0.id == id }?.title ?? "Every goal in hours", isQuiet: id == nil, width: 280) {
        DeskNameMenu(none: "Every goal in hours", rows: goals.map { ($0.id, $0.title, "") }, chosen: id) { id in
          desk.menu = nil
          pick(id)
        }
      }
    }
  }
}

// MARK: - Starting

/// One step to start: say what it is for, or nothing, and press Return.
struct DeskStartFocusSheet: View {
  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var desk: DeskModel
  @State private var title = ""
  @State private var minutes: Int? = AppState.lastFocusMinutes
  @State private var goalID: String?
  @State private var taskID: String?
  @State private var entryID: String?
  @State private var booked: FocusBlockEntity?

  var body: some View {
    DeskSheetCard(title: "Focus", line: booked.map { "Booked for \(DeskClock.full(DeskClock.hour(of: $0.start))). It starts now" } ?? "") {
      VStack(alignment: .leading, spacing: 0) {
        DeskRingField(id: .own("focus-name"), placeholder: "What is it for? You can leave this empty", text: $title, height: 38, submit: start)
        DeskSheetLabel("For how long")
        DeskFocusLength(minutes: $minutes)
        DeskSheetLabel("Counts toward")
        SerenityFlowLayout(spacing: 6) {
          DeskGoalChip(id: goalID) { goalID = $0 }
          let tasks = FocusLinkSheet.taskChoices(appState.tasks).filter { !WeeklyRecap.isCalendarEvent($0) }
          DeskChip(id: "focus-task", text: tasks.first { $0.id == taskID }?.title ?? "No task", isQuiet: taskID == nil, width: 340) {
            DeskNameMenu(none: "No task", rows: tasks.map { ($0.id, $0.title, $0.dueDate.map { DeskClock.day($0) } ?? "") }, chosen: taskID) { id in
              desk.menu = nil
              taskID = id
            }
          }
          let entries = appState.journalEntries.prefix(30)
          if !entries.isEmpty {
            DeskChip(id: "focus-entry", text: entries.first { $0.id == entryID }.map { DeskWords.name(of: $0) } ?? "No journal entry", isQuiet: entryID == nil, width: 340) {
              DeskNameMenu(none: "No journal entry", rows: entries.map { ($0.id, DeskWords.name(of: $0), DeskClock.day($0.date)) }, chosen: entryID) { id in
                desk.menu = nil
                entryID = id
              }
            }
          }
        }
      }
    } foot: {
      Spacer(minLength: 0)
      Button("Cancel") { desk.closeSheet(in: appState) }.buttonStyle(DeskQuietStyle(look: .faint, height: 32))
      Button("Start", action: start).buttonStyle(DeskQuietStyle(look: .strong, height: 32, padding: 16)).keyboardShortcut(.defaultAction)
    }
    .onAppear {
      booked = appState.plannedFocusBlockNearby()
      if let booked {
        title = booked.title == "Focus" ? "" : booked.title
        minutes = Int(booked.plannedMinutes.rounded())
        (goalID, taskID, entryID) = (booked.goalId, booked.taskId, booked.journalEntryId)
      }
      desk.focus = .own("focus-name")
    }
  }

  private func start() {
    let (title, minutes, goalID, taskID, entryID) = (title, minutes, goalID, taskID, entryID)
    desk.closeSheet(in: appState)
    Task {
      await appState.startFocus(title: title, minutes: minutes, goalId: goalID, taskId: taskID, journalEntryId: entryID)
      // The clock is on Today.
      appState.setSection(.home)
    }
  }
}

// MARK: - Booking and changing

/// The day and the hour of a block.
private struct DeskFocusWhen: View {
  @Binding var start: Date
  let minutes: Int
  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var desk: DeskModel

  var body: some View {
    HStack(spacing: 6) {
      DeskChip(id: "focus-day", text: DeskClock.day(start), width: 240) {
        DeskDateMenu(day: start) { day in set(day, DeskClock.hour(of: start)) }
      }
      DeskChip(id: "focus-hour", text: DeskClock.full(DeskClock.hour(of: start)), width: 232) {
        DeskHourMenu(hour: DeskClock.hour(of: start), offers: DayFlow.openings(minutes: Double(minutes), fixed: fixed, from: Calendar.current.isDateInToday(start) ? DeskClock.hour(of: Date()) : nil), canBeAnyTime: false) { hour in if let hour { set(start, hour) } }
      }
    }
  }

  private var fixed: [DayShape.Entry] { DayShape.make(tasks: appState.tasks, focusBlocks: appState.focusBlocks, now: max(start, Calendar.current.startOfDay(for: Date()))).fixed }

  private func set(_ day: Date, _ hour: Double) {
    desk.menu = nil
    start = DeskClock.date(on: Calendar.current.startOfDay(for: day), hour: hour)
  }
}

struct DeskBookFocusSheet: View {
  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var desk: DeskModel
  @State private var title = ""
  @State private var start = DeskClock.nextHalfHour()
  @State private var minutes: Int? = AppState.lastFocusMinutes ?? 50
  @State private var goalID: String?

  var body: some View {
    DeskSheetCard(title: "Book focus time") {
      VStack(alignment: .leading, spacing: 0) {
        DeskRingField(id: .own("focus-name"), placeholder: "What is it for? You can leave this empty", text: $title, height: 38, submit: book)
        DeskSheetLabel("When")
        DeskFocusWhen(start: $start, minutes: minutes ?? 50)
        DeskSheetLabel("For how long")
        DeskFocusLength(minutes: $minutes, canBeOpen: false)
        if appState.goals.contains(where: { $0.status == .active }) {
          DeskSheetLabel("Counts toward")
          DeskGoalChip(id: goalID) { goalID = $0 }
        }
      }
    } foot: {
      Spacer(minLength: 0)
      Button("Cancel") { desk.closeSheet(in: appState) }.buttonStyle(DeskQuietStyle(look: .faint, height: 32))
      Button("Book it", action: book).buttonStyle(DeskQuietStyle(look: .strong, height: 32, padding: 16)).keyboardShortcut(.defaultAction)
    }
    .onAppear { desk.focus = .own("focus-name") }
  }

  private func book() {
    let (title, start, minutes, goalID, id) = (title, start, minutes ?? 50, goalID, UUID().uuidString)
    desk.closeSheet(in: appState)
    Task {
      await appState.undoable("Focus booked for \(DeskClock.dayInLine(start)), \(DeskClock.full(DeskClock.hour(of: start)))", [.focus(id)]) {
        await appState.planFocusBlock(title: title, start: start, minutes: minutes, goalId: goalID, id: id)
      }
    }
  }
}

/// Rename, retime, correct or delete any focus session, booked, running or finished.
struct DeskEditFocusSheet: View {
  let blockID: String
  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var desk: DeskModel
  @State private var edit: AppState.FocusBlockEdit?
  @State private var logged = ""

  var body: some View {
    if let block = appState.focusBlocks.first(where: { $0.id == blockID }) {
      form(block)
        .onAppear {
          guard edit == nil else { return }
          let first = AppState.FocusBlockEdit(block: block)
          edit = first
          logged = "\(Int(first.loggedMinutes))"
        }
    } else {
      DeskSheetCard(title: "This session is gone") {
        Text("It was deleted, perhaps on another device.").look(DeskText.body).foregroundStyle(DeskLook.mid)
      } foot: {
        Spacer(minLength: 0)
        Button("Close") { desk.closeSheet(in: appState) }.buttonStyle(DeskQuietStyle(look: .strong, height: 32, padding: 14)).keyboardShortcut(.defaultAction)
      }
    }
  }

  private func form(_ block: FocusBlockEntity) -> some View {
    let edit = edit ?? AppState.FocusBlockEdit(block: block)
    return DeskSheetCard(title: block.status == .planned ? "Booked focus" : block.status == .done ? "Finished focus" : "Focus", line: line(block)) {
      VStack(alignment: .leading, spacing: 0) {
        DeskRingField(id: .own("focus-name"), placeholder: "What it was for", text: Binding(get: { edit.title }, set: { self.edit?.title = $0 }), height: 38, submit: { save(block) })
        switch block.status {
        case .planned:
          DeskSheetLabel("When")
          DeskFocusWhen(start: Binding(get: { edit.start }, set: { self.edit?.start = $0 }), minutes: edit.minutes)
          DeskSheetLabel("For how long")
          DeskFocusLength(minutes: Binding(get: { edit.minutes }, set: { if let minutes = $0 { self.edit?.minutes = minutes } }), canBeOpen: false)
        case .done:
          DeskSheetLabel("Minutes that count")
          HStack(spacing: 10) {
            DeskRingField(id: .own("focus-logged"), placeholder: "0", text: $logged, submit: { save(block) }).frame(width: 70)
            Text("Correct it if the clock ran on after you had stopped.").look(DeskText.detail).foregroundStyle(DeskLook.dim)
          }
        case .running, .paused: EmptyView()
        }
        if appState.goals.contains(where: { $0.status == .active }) {
          DeskSheetLabel("Counts toward")
          DeskGoalChip(id: edit.goalId) { self.edit?.goalId = $0 }
        }
        DeskSheetLabel("Linked to")
        HStack(spacing: 10) {
          Text(verbatim: appState.focusLinkSummary(for: block) ?? "Nothing yet").look(DeskText.body).foregroundStyle(DeskLook.mid).lineLimit(1)
          Button("Change") { keep(block); desk.sheet = .linkFocus(blockID) }.buttonStyle(DeskQuietStyle(look: .filled, height: 28, padding: 10, text: DeskText.detail))
        }
      }
    } foot: {
      Button("Delete") {
        desk.closeSheet(in: appState)
        Task { await appState.deleteFocusBlock(id: blockID) }
      }
      .buttonStyle(DeskQuietStyle(height: 32, padding: 0))
      Spacer(minLength: 0)
      Button("Cancel") { desk.closeSheet(in: appState) }.buttonStyle(DeskQuietStyle(look: .faint, height: 32))
      Button("Save") { save(block) }.buttonStyle(DeskQuietStyle(look: .strong, height: 32, padding: 16)).keyboardShortcut(.defaultAction)
    }
  }

  private func line(_ block: FocusBlockEntity) -> String {
    let start = "\(DeskClock.day(block.start)), \(DeskClock.full(DeskClock.hour(of: block.start)))"
    return block.status == .done ? "\(start), \(DeskClock.length(block.loggedMinutes))" : block.status == .planned ? "" : "Started at \(DeskClock.full(DeskClock.hour(of: block.start))). Its length changes behind the dots on Today"
  }

  private func save(_ block: FocusBlockEntity) {
    keep(block)
    desk.closeSheet(in: appState)
  }

  private func keep(_ block: FocusBlockEntity) {
    guard var edit else { return }
    if block.status == .done, let minutes = Double(logged.replacingOccurrences(of: ",", with: ".")) { edit.loggedMinutes = max(minutes, 0) }
    guard edit != AppState.FocusBlockEdit(block: block) else { return }
    let changed = edit
    Task { await appState.undoable("Focus changed", [.focus(block.id)] + (block.taskId.map { [.task($0)] } ?? [])) { await appState.editFocusBlock(id: block.id, changed) } }
  }
}

/// Points a session at a task or a journal entry, during it or any time after.
struct DeskLinkFocusSheet: View {
  private enum Kind: Hashable { case task, entry }

  let blockID: String
  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var desk: DeskModel
  @State private var kind = Kind.task
  @State private var wanted = ""
  @State private var isWriting = false
  @State private var title = ""
  @State private var words = ""

  private var block: FocusBlockEntity? { appState.focusBlocks.first { $0.id == blockID } }

  var body: some View {
    DeskSheetCard(title: isWriting ? "Write about this session" : "What it belongs to", line: block.flatMap { appState.focusLinkSummary(for: $0) } ?? "Nothing yet") {
      if isWriting { writing } else { choosing }
    } foot: {
      if isWriting {
        Spacer(minLength: 0)
        Button("Back") { isWriting = false }.buttonStyle(DeskQuietStyle(look: .faint, height: 32))
        Button("Save and link", action: write).buttonStyle(DeskQuietStyle(look: .strong, height: 32, padding: 14)).disabled(words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      } else {
        if kind == .entry {
          Button("Write a new one") {
            isWriting = true
            desk.focus = .own("link-words")
          }
          .buttonStyle(DeskQuietStyle(look: .filled, height: 32))
        }
        Spacer(minLength: 0)
        Button("Done") { desk.closeSheet(in: appState) }.buttonStyle(DeskQuietStyle(look: .strong, height: 32, padding: 16)).keyboardShortcut(.defaultAction)
      }
    }
    .onAppear { desk.focus = .own("link-find") }
  }

  private var choosing: some View {
    let typed = wanted.trimmingCharacters(in: .whitespaces)
    func has(_ words: String?) -> Bool { typed.isEmpty || words?.localizedCaseInsensitiveContains(typed) ?? false }
    return VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 10) {
        DeskSegments(choices: [("Task", Kind.task), ("Journal entry", .entry)], selected: kind) { kind = $0 }
        DeskRingField(id: .own("link-find"), placeholder: kind == .task ? "Find a task" : "Find in the journal", text: $wanted)
      }
      ScrollView {
        LazyVStack(spacing: 0) {
          if kind == .task {
            let tasks = FocusLinkSheet.taskChoices(appState.tasks).filter { has($0.title) && !WeeklyRecap.isCalendarEvent($0) }
            if tasks.isEmpty { nothing("There are no open tasks.") }
            ForEach(tasks) { task in
              let isOn = block?.taskId == task.id
              DeskMenuRow(title: task.title, note: task.dueDate.map { DeskClock.day($0) } ?? "", isChosen: isOn) { Task { await appState.linkFocusBlock(id: blockID, toTask: isOn ? nil : task.id) } }
            }
          } else {
            let entries = appState.journalEntries.filter { has($0.title) || has($0.content) }
            if entries.isEmpty { nothing("The journal is empty.") }
            ForEach(entries) { entry in
              let isOn = block?.journalEntryId == entry.id
              DeskMenuRow(title: DeskWords.name(of: entry), note: DeskClock.day(entry.date), isChosen: isOn) { Task { await appState.linkFocusBlock(id: blockID, toJournalEntry: isOn ? nil : entry.id) } }
            }
          }
        }
      }
      .scrollIndicators(.never)
      .frame(height: 270)
      .padding(.horizontal, -9)
    }
  }

  private func nothing(_ none: String) -> some View { Text(verbatim: words.trimmingCharacters(in: .whitespaces).isEmpty ? none : "Nothing matches.").look(DeskText.body).foregroundStyle(DeskLook.dim).padding(9).frame(maxWidth: .infinity, alignment: .leading) }

  private var writing: some View {
    VStack(alignment: .leading, spacing: 10) {
      DeskRingField(id: .own("link-title"), placeholder: "Title, or none", text: $title)
      DeskRingField(id: .own("link-words"), placeholder: "What you want to keep of it", text: $words, minLines: 6)
    }
  }

  private func write() {
    let (title, words, id) = (title.trimmingCharacters(in: .whitespacesAndNewlines), words, UUID().uuidString)
    Task {
      await appState.undoable("Saved in your journal", [.entry(id), .focus(blockID)]) {
        await appState.deskWrite(words, mood: nil, tags: ["focus"], id: id)
        if !title.isEmpty { await appState.deskSaveEntry(id) { $0.title = title } }
        await appState.linkFocusBlock(id: blockID, toJournalEntry: id)
      }
      desk.closeSheet(in: appState)
    }
  }
}

extension DeskWords {
  /// An entry by its title, or by how it begins.
  @MainActor static func name(of entry: JournalEntryEntity) -> String {
    title(of: entry) ?? String(entry.content.prefix(80)).replacingOccurrences(of: "\n", with: " ")
  }
}

extension DeskClock {
  static func nextHalfHour(after now: Date = Date()) -> Date {
    let calendar = Calendar.current, minute = calendar.component(.minute, from: now)
    let hour = calendar.dateInterval(of: .hour, for: now)?.start ?? now
    return calendar.date(byAdding: .minute, value: minute < 30 ? 30 : 60, to: hour) ?? now
  }
}
