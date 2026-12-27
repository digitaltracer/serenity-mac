#if os(iOS)
import SwiftUI

/// A focus session while it is started, booked or changed.
struct PhoneFocusForm: Equatable {
  enum Job: Equatable { case start, book, change(String) }

  var job: Job
  var title = ""
  /// Nil means no set length.
  var minutes: Int?
  var start = Date()
  var goalID: String?
  var taskID: String?
  var entryID: String?
  var logged = 0

  @MainActor static func starting(_ appState: AppState) -> PhoneFocusForm {
    guard let booked = appState.plannedFocusBlockNearby() else { return PhoneFocusForm(job: .start, minutes: AppState.lastFocusMinutes) }
    var form = PhoneFocusForm(booked)
    form.job = .start
    return form
  }

  @MainActor static func booking(now: Date = Date()) -> PhoneFocusForm {
    let calendar = Calendar.current, minute = calendar.component(.minute, from: now), hour = calendar.dateInterval(of: .hour, for: now)?.start ?? now
    return PhoneFocusForm(job: .book, minutes: AppState.lastFocusMinutes ?? 50, start: calendar.date(byAdding: .minute, value: minute < 30 ? 30 : 60, to: hour) ?? now)
  }

  init(job: Job, minutes: Int?, start: Date = Date()) { (self.job, self.minutes, self.start) = (job, minutes, start) }

  init(_ block: FocusBlockEntity) {
    let edit = AppState.FocusBlockEdit(block: block)
    job = .change(block.id)
    (title, minutes, start, logged) = (edit.title, edit.minutes, edit.start, Int(edit.loggedMinutes))
    (goalID, taskID, entryID) = (block.goalId, block.taskId, block.journalEntryId)
  }
}

struct PhoneFocusSheet: View {
  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var sheets: PhoneSheets
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var form: PhoneFocusForm
  @State private var types = false
  @State private var picksDay = false
  @State private var choosing: Link?
  @State private var wanted = ""
  private let was: PhoneFocusForm
  @FocusState private var isNaming: Bool

  private enum Link { case task, entry }

  init(form: PhoneFocusForm) {
    was = form
    _form = State(initialValue: form)
  }

  private var block: FocusBlockEntity? {
    guard case .change(let id) = form.job else { return nil }
    return appState.focusBlocks.first { $0.id == id }
  }
  private var isGone: Bool { if case .change = form.job { block == nil } else { false } }
  private var isTimed: Bool { form.job == .book || block?.status == .planned }
  private func moving(_ animation: Animation) -> Animation? { SerenityLook.Motion.calm(animation, reduceMotion) }

  var body: some View {
    PhoneSheetFrame {
      if isGone {
        PhoneSheetHead(title: "This session is gone", note: "It was deleted, perhaps on another device.")
      } else {
        VStack(alignment: .leading, spacing: 0) {
          Text(heading).look(PhoneText.note).foregroundStyle(PhoneLook.dim).accessibilityAddTraits(.isHeader)
          PhoneField(prompt: block?.status == .done ? "What was it for?" : "What is it for?", text: $form.title, style: PhoneText.sheetName, lines: 1...4).focused($isNaming).frame(minHeight: 52)
          if isTimed { when }
          if isTimed || form.job == .start { length }
          if block?.status == .done {
            PhoneFormTitle("Minutes that count")
            PhoneMinutes(name: "Minutes that count", minutes: Binding(get: { form.logged }, set: { form.logged = $0 }))
            Text("Correct them if the clock ran on after you had stopped.").look(PhoneText.detail).foregroundStyle(PhoneLook.dim).padding(.top, 8)
          }
          belongs
        }
      }
    } foot: {
      if isGone {
        Button("Close") { sheets.close() }.buttonStyle(PhoneSaveStyle())
      } else {
        if let block {
          Button("Delete") {
            sheets.close()
            Task { await appState.deleteFocusBlock(id: block.id) }
          }
          .buttonStyle(PhoneGoStyle(quiet: true, wide: true))
        } else {
          Button("Cancel") { sheets.leave(appState) }.buttonStyle(PhoneGoStyle(quiet: true, wide: true))
        }
        Button(form.job == .start ? "Start" : form.job == .book ? "Book it" : "Save", action: save).buttonStyle(PhoneSaveStyle())
      }
    }
    .onAppear { remember() }
    .onChange(of: form) { remember() }
  }

  private var heading: String {
    switch form.job {
    case .start: appState.plannedFocusBlockNearby().map { "Focus, booked for \($0.start.formatted(date: .omitted, time: .shortened)). It starts now" } ?? "Focus"
    case .book: "Book focus time"
    case .change:
      switch block?.status {
      case .planned: "Booked focus"
      case .done: "Finished focus, \(PhoneClock.day(form.start).lowercasedFirst)"
      default: "Focus, since \(form.start.formatted(date: .omitted, time: .shortened))"
      }
    }
  }

  private func remember() {
    let (now, was) = (form, was)
    sheets.unsaved = { now == was ? nil : .focus(now) }
  }

  // MARK: How long, and when

  @ViewBuilder
  private var length: some View {
    let usual = Set([15, 25, 45, 60, 90] + (types ? [] : [form.minutes].compactMap { $0 })).sorted()
    PhoneFormTitle("For how long")
    PhoneChoices(choices: usual.map { (PhoneClock.length(Double($0)), $0) } + (isTimed ? [] : [("No end", 0)]) + [("Another", -1)], selected: types ? -1 : form.minutes ?? 0) { chosen in
      withAnimation(moving(SerenityLook.Motion.row)) {
        types = chosen == -1
        if chosen == 0 { form.minutes = nil } else if chosen > 0 { form.minutes = chosen } else { form.minutes = form.minutes ?? 50 }
      }
    }
    if types {
      PhoneMinutes(name: "Length", minutes: Binding(get: { form.minutes ?? 50 }, set: { form.minutes = $0 })).padding(.top, 10).transition(.opacity)
    }
  }

  private enum Day: Hashable { case on(Date), other }

  @ViewBuilder
  private var when: some View {
    let calendar = Calendar.current, today = calendar.startOfDay(for: Date()), chosen = calendar.startOfDay(for: form.start)
    let days = Array(Set((0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: today) } + [chosen])).sorted()
    PhoneFormTitle("Day")
    PhoneChoices(choices: days.map { (PhoneClock.day($0), Day.on($0)) } + [("Another day", .other)], selected: .on(chosen)) { day in
      withAnimation(moving(SerenityLook.Motion.row)) {
        if case .on(let date) = day { move(to: date) }
        picksDay = day == .other && !picksDay
      }
    }
    if picksDay {
      DatePicker("Another day", selection: Binding(get: { form.start }, set: { move(to: $0) }), in: today..., displayedComponents: .date)
        .datePickerStyle(.graphical).tint(PhoneLook.sun).transition(.opacity)
    }
    PhoneFormTitle("Time")
    HStack(spacing: 8) {
      let hours = calendar.dateComponents([.hour, .minute], from: form.start), hour = Double(hours.hour ?? 0) + Double(hours.minute ?? 0) / 60
      PhoneChoices(choices: openings.map { ($0.name, $0.hour) }, selected: openings.first { abs($0.hour - hour) < 0.01 }?.hour, isBeside: true) { hour in
        let minutes = Int((hour * 60).rounded())
        form.start = calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: form.start) ?? form.start
      }
      DatePicker("Time", selection: $form.start, displayedComponents: .hourAndMinute).labelsHidden().tint(PhoneLook.sun).fixedSize()
    }
  }

  /// Where a session this long still fits on that day.
  private var openings: [(name: String, hour: Double)] {
    let calendar = Calendar.current, isToday = calendar.isDateInToday(form.start), now = Date()
    let blocks = appState.focusBlocks.filter { $0.id != block?.id }
    let shape = DayShape.make(tasks: appState.tasks, focusBlocks: blocks, now: isToday ? now : calendar.startOfDay(for: form.start))
    var seen = Set<Double>()
    return DayFlow.openings(minutes: Double(form.minutes ?? 50), fixed: shape.fixed, from: isToday ? shape.now : nil).filter { $0.name != "Now" && seen.insert($0.hour).inserted }
  }

  private func move(to day: Date) {
    let calendar = Calendar.current, time = calendar.dateComponents([.hour, .minute], from: form.start)
    form.start = calendar.date(bySettingHour: time.hour ?? 9, minute: time.minute ?? 0, second: 0, of: day) ?? day
  }

  // MARK: What it belongs to

  @ViewBuilder
  private var belongs: some View {
    let goals = appState.goals.filter { $0.status == .active || $0.id == form.goalID }
    if !goals.isEmpty {
      PhoneFormTitle("Counts toward")
      PhoneChoices(choices: [("Every goal in hours", nil)] + goals.map { ($0.title, Optional($0.id)) }, selected: .some(form.goalID)) { form.goalID = $0 }
    }
    PhoneFormTitle("Belongs to")
    link(.task, "Task", appState.tasks.first { $0.id == form.taskID }?.title)
    if choosing == .task {
      let found = FocusLinkSheet.taskChoices(appState.tasks).filter { !WeeklyRecap.isCalendarEvent($0) && matches($0.title) }
      list(found.prefix(wanted.isEmpty ? 5 : 20).map { ($0.id, $0.title, PhoneDue($0).words) }, chosen: form.taskID, find: "Find a task") { form.taskID = $0 }
    }
    if form.job != .book {
      link(.entry, "Journal entry", appState.journalEntries.first { $0.id == form.entryID }.map(name))
      if choosing == .entry {
        let found = appState.journalEntries.filter { matches($0.title) || matches($0.content) }.sorted { $0.date > $1.date }
        list(found.prefix(wanted.isEmpty ? 5 : 20).map { ($0.id, name($0), PhoneClock.day($0.date)) }, chosen: form.entryID, find: "Find in the journal") { form.entryID = $0 }
        if let block {
          Button("Write a new one about it") { write(about: block) }.buttonStyle(PhoneGoStyle(quiet: true)).padding(.leading, -10)
        }
      }
    }
  }

  private func matches(_ words: String?) -> Bool {
    let typed = wanted.trimmingCharacters(in: .whitespaces)
    return typed.isEmpty || words?.localizedCaseInsensitiveContains(typed) ?? false
  }

  private func name(_ entry: JournalEntryEntity) -> String { entry.ownTitle ?? String(entry.content.prefix(80)).replacingOccurrences(of: "\n", with: " ") }

  private func link(_ kind: Link, _ title: String, _ chosen: String?) -> some View {
    let isOpen = choosing == kind
    return Button {
      withAnimation(moving(SerenityLook.Motion.row)) {
        wanted = ""
        choosing = isOpen ? nil : kind
      }
    } label: {
      HStack(spacing: 10) {
        VStack(alignment: .leading, spacing: 1) {
          Text(title).look(PhoneText.body).foregroundStyle(PhoneLook.ink)
          Text(chosen ?? "None").look(PhoneText.detail).foregroundStyle(PhoneLook.dim).lineLimit(2)
        }
        .multilineTextAlignment(.leading)
        Spacer(minLength: 0)
        SerenityIconView(.down, size: 20).foregroundStyle(PhoneLook.dim).rotationEffect(.degrees(isOpen ? 180 : 0))
      }
      .padding(.vertical, 8)
      .frame(minHeight: 60)
      .contentShape(Rectangle())
      .overlay(alignment: .bottom) { PhoneLook.hairline.frame(height: 1) }
    }
    .buttonStyle(.plain)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("\(title), \(chosen ?? "none")")
    .accessibilityHint(isOpen ? "Closes the list" : "Opens a list to choose from")
    .accessibilityAddTraits(.isButton)
  }

  /// Touching the chosen one again takes it away.
  private func list(_ rows: [(id: String, title: String, note: String)], chosen: String?, find: String, _ pick: @escaping (String?) -> Void) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      PhoneRingField(prompt: find, text: $wanted).padding(.vertical, 10)
      if rows.isEmpty { Text("Nothing matches.").look(PhoneText.note).foregroundStyle(PhoneLook.dim).frame(minHeight: 44) }
      ForEach(rows, id: \.id) { row in
        PhonePickRow(title: row.title, note: row.note, isOn: row.id == chosen, isLast: row.id == rows.last?.id) {
          withAnimation(moving(SerenityLook.Motion.row)) {
            pick(row.id == chosen ? nil : row.id)
            choosing = nil
          }
        }
      }
    }
    .transition(.opacity)
  }

  private func write(about block: FocusBlockEntity) {
    var draft = JournalDraft()
    draft.focusID = block.id
    draft.tags = "focus"
    let form = form, was = was
    sheets.open(.write(draft))
    if form != was { Task { await appState.change(block, to: form) } }
  }

  // MARK: Done

  private func save() {
    let form = form, was = was
    PhoneHaptics.success()
    sheets.close()
    switch form.job {
    case .start:
      Task {
        await appState.startFocus(title: form.title, minutes: form.minutes, goalId: form.goalID, taskId: form.taskID, journalEntryId: form.entryID)
        guard appState.activeFocusBlock != nil else { return }
        // The clock is on Today.
        appState.setSection(.home)
        appState.isPhoneFocusPresented = true
      }
    case .book:
      let id = UUID().uuidString
      Task {
        await appState.undoable("Booked \(PhoneClock.day(form.start).lowercasedFirst) at \(form.start.formatted(date: .omitted, time: .shortened))", [.focus(id)]) {
          await appState.planFocusBlock(title: form.title, start: form.start, minutes: form.minutes ?? 50, goalId: form.goalID, id: id)
          if let task = form.taskID { await appState.linkFocusBlock(id: id, toTask: task) }
        }
      }
    case .change:
      guard form != was, let block else { return }
      Task { await appState.undoable("Focus changed", [.focus(block.id)] + Set([was.taskID, form.taskID].compactMap { $0 }).map { .task($0) }) { await appState.change(block, to: form) } }
    }
  }
}

private extension AppState {
  func change(_ block: FocusBlockEntity, to form: PhoneFocusForm) async {
    var edit = FocusBlockEdit(block: block)
    (edit.title, edit.goalId, edit.start) = (form.title, form.goalID, form.start)
    edit.minutes = form.minutes ?? edit.minutes
    if Int(edit.loggedMinutes) != form.logged { edit.loggedMinutes = Double(form.logged) }
    if edit != FocusBlockEdit(block: block) { await editFocusBlock(id: block.id, edit) }
    await linkFocusBlock(id: block.id, toTask: form.taskID)
    await linkFocusBlock(id: block.id, toJournalEntry: form.entryID)
  }
}

/// Any number of minutes, typed.
private struct PhoneMinutes: View {
  let name: String
  @Binding var minutes: Int
  @State private var text = ""

  var body: some View {
    HStack(spacing: 10) {
      PhoneRingField(prompt: name, text: $text).keyboardType(.numberPad).frame(width: 92)
      Text("minutes").look(PhoneText.note).foregroundStyle(PhoneLook.dim)
    }
    .onAppear { text = "\(minutes)" }
    .onChange(of: text) { if let typed = Int(text.filter(\.isNumber)) { minutes = min(typed, Int(AppState.maximumFocusMinutes)) } }
  }
}

extension String {
  /// "Today" within a sentence.
  var lowercasedFirst: String { ["Today", "Tomorrow", "Yesterday"].contains(self) ? lowercased() : self }
}
#endif
