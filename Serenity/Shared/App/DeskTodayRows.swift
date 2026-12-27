import SwiftUI

/// Tonight's workout on the list. Ticking it logs the routine; opening it goes to its page.
struct DeskWorkoutRow: View {
  let stop: DayFlow.Stop
  let routineID: String
  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var desk: DeskModel

  var body: some View {
    DeskRowGround(row: .workout(routineID), hotID: routineID) { _ in
      HStack(spacing: 13) {
        Button { Task { await appState.deskLog(routineID) } } label: { DeskRepeatMark(isOn: desk.ticking.contains(routineID)) }
          .buttonStyle(.plain)
          .accessibilityLabel("Done: \(stop.entry.title)")
        HStack(alignment: .firstTextBaseline, spacing: 12) {
          Text(verbatim: stop.entry.title).look(DeskText.row).foregroundStyle(DeskLook.ink)
          if let line = appState.workoutRowSummary(routineId: routineID) { Text(verbatim: line).look(DeskText.detail).foregroundStyle(DeskLook.dim) }
          Spacer(minLength: 0)
        }
        .lineLimit(1)
        // No clock time was ever chosen for it, so none is claimed.
        Text(partOfDay).look(DeskText.detail).foregroundStyle(DeskLook.dim)
      }
      .padding(.horizontal, 14)
      .frame(minHeight: 44)
      .contentShape(Rectangle())
      .onTapGesture { appState.openRoutine(routineID) }
      .contextMenu {
        Button("Open") { appState.openRoutine(routineID) }
        Button("Done") { Task { await appState.deskLog(routineID) } }
        Button("Not today") { Task { await appState.deskSkip(routineID) } }
      }
      .accessibilityElement(children: .contain)
      .accessibilityAction(named: "Open") { appState.openRoutine(routineID) }
    }
  }

  private var partOfDay: String { appState.routine(id: routineID).map { DeskWords.part($0.timeOfDay) } ?? "" }
}

/// A focus block of its own, booked for no task on the list.
struct DeskBlockRow: View {
  let stop: DayFlow.Stop
  let blockID: String
  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var desk: DeskModel

  var body: some View {
    let block = appState.focusBlocks.first { $0.id == blockID }
    DeskRowGround(row: .block(blockID), hotID: blockID) { isActive in
      HStack(spacing: 13) {
        SerenityIconView(.focus, size: 18, line: 1.6).foregroundStyle(block?.isActive == true ? DeskLook.accent : DeskLook.dim)
        HStack(alignment: .firstTextBaseline, spacing: 12) {
          Text(verbatim: stop.entry.title).look(DeskText.row).foregroundStyle(DeskLook.ink)
          Text(block?.isActive == true ? "Under way" : "Booked focus, \(DeskClock.length(stop.entry.minutes))").look(DeskText.detail).foregroundStyle(DeskLook.dim)
          Spacer(minLength: 0)
        }
        .lineLimit(1)
        if isActive {
          HStack(spacing: 0) {
            if block?.status == .planned { Button("Start") { Task { await appState.startFocusBlock(id: blockID) } }.buttonStyle(DeskQuietStyle(height: 32, padding: 8, text: DeskText.detail)) }
            DeskIconButton(icon: .pen, label: "Change") { desk.sheet = .editFocus(blockID) }
            DeskIconButton(icon: .bin, label: "Delete") { Task { await appState.deleteFocusBlock(id: blockID) } }
          }
          .padding(.trailing, -7)
        } else {
          Text(DeskClock.short(stop.start ?? 0)).look(DeskText.detail).monospacedDigit().foregroundStyle(DeskLook.ink)
        }
      }
      .padding(.horizontal, 14)
      .frame(minHeight: 44)
      .contentShape(Rectangle())
      .onTapGesture { desk.sheet = .editFocus(blockID) }
      .contextMenu {
        if block?.status == .planned { Button("Start") { Task { await appState.startFocusBlock(id: blockID) } } }
        Button("Change") { desk.sheet = .editFocus(blockID) }
        Button("Link to a task or entry") { desk.sheet = .linkFocus(blockID) }
        Divider()
        Button("Delete", role: .destructive) { Task { await appState.deleteFocusBlock(id: blockID) } }
      }
    }
  }
}

// MARK: - Routines and goals

struct DeskRoutineRow: View {
  let summary: RoutineSummary
  let now: Date
  @EnvironmentObject private var appState: AppState

  var body: some View {
    let isDone = summary.today == .done, isSkipped = summary.today == .skipped
    DeskRowGround(row: nil) { _ in
      HStack(spacing: 26) {
        VStack(alignment: .leading, spacing: 2) {
          Text(verbatim: summary.routine.title).look(DeskText.row).foregroundStyle(DeskLook.ink)
          Text(verbatim: note).look(DeskText.detail).foregroundStyle(DeskLook.dim)
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
        DeskWeek(days: summary.bars, today: RoutineDay.current(now: now))
        Button(isDone ? "Done" : isSkipped ? "Skipped" : "Log") { Task { await appState.deskLog(summary.id) } }
          .buttonStyle(DeskQuietStyle(look: isDone || isSkipped ? .faint : .filled, minWidth: 62))
          .accessibilityLabel(isDone ? "\(summary.routine.title) done today. Take it back" : "Log \(summary.routine.title)")
      }
      .padding(.horizontal, 14)
      .frame(minHeight: 68)
      .contentShape(Rectangle())
      .onTapGesture { appState.openRoutine(summary.id) }
    }
    .contextMenu {
      Button("Open") { appState.openRoutine(summary.id) }
      if !isDone {
        Button(isSkipped ? "Back on today" : "Not today") {
          Task { await appState.deskSkip(summary.id) }
        }
      }
    }
  }

  private var note: String {
    if summary.today == .skipped { return "Not today" }
    if summary.routine.isWorkout, let line = appState.workoutRowSummary(routineId: summary.id, now: now) { return line }
    let part = DeskWords.part(summary.routine.timeOfDay)
    return summary.weekProgress.map { "\(part), \($0.done) of \($0.target) this week" } ?? (summary.streak > 1 ? "\(part), \(summary.streakLabel)" : part)
  }
}

struct DeskGoalRow: View {
  let report: GoalReport
  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var desk: DeskModel

  var body: some View {
    DeskRowGround(row: nil) { _ in
      HStack(spacing: 26) {
        VStack(alignment: .leading, spacing: 8) {
          Text(verbatim: report.goal.title).look(DeskText.row).foregroundStyle(DeskLook.ink)
          DeskBar(fraction: report.fraction, expected: report.expectedFraction)
          Text(verbatim: report.statusLabel.prefix(1).uppercased() + report.statusLabel.dropFirst()).look(DeskText.detail).foregroundStyle(DeskLook.dim)
        }
        .lineLimit(1)
        DeskGoalFigure(report: report).frame(minWidth: 128, alignment: .trailing)
        if report.isManual, !report.needsSetup {
          Button("+\(GoalReport.format(amount))") { Task { await appState.undoable("Logged \(report.amountPhrase(amount))", [.goal(report.id)]) { await appState.checkInGoal(id: report.id, amount: amount, note: nil) } } }
            .buttonStyle(DeskQuietStyle(look: .filled, minWidth: 62))
            .accessibilityLabel("Log \(report.amountPhrase(amount)) for \(report.goal.title)")
        } else {
          Color.clear.frame(width: 62, height: 1)
        }
      }
      .padding(.horizontal, 14)
      .frame(minHeight: 68)
      .contentShape(Rectangle())
      .onTapGesture { desk.openGoal(report.id, in: appState) }
    }
  }

  private var amount: Double {
    if report.logsByOne { return 1 }
    return report.logPresets.count > 1 ? report.logPresets[1] : report.logPresets.first ?? 1
  }
}

// MARK: - The journal

struct DeskEntryRow: View {
  let entry: JournalEntryEntity
  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var desk: DeskModel
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    let row = DeskModel.Row.entry(entry.id)
    DeskRowGround(row: row) { isActive in
      if desk.open == row {
        DeskOpenEntry(entry: entry)
      } else {
        HStack(alignment: .top, spacing: 12) {
          VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 12) {
              Text(verbatim: DeskWords.when(entry))
              if let mood = entry.mood { Text(DeskWords.mood(mood)) }
              if !entry.attachments.isEmpty { Text(entry.attachments.count == 1 ? "1 attachment" : "\(entry.attachments.count) attachments") }
            }
            .look(DeskText.detail).foregroundStyle(DeskLook.dim).frame(height: 18)
            if let title = DeskWords.title(of: entry) { Text(verbatim: title).look(DeskText.style(15, .medium)).foregroundStyle(DeskLook.ink).lineLimit(1) }
            if !entry.content.isEmpty { Text(verbatim: entry.content).look(DeskText.field).lineSpacing(5).foregroundStyle(DeskLook.ink).lineLimit(4).padding(.vertical, 2.5) }
          }
          .frame(maxWidth: 580, alignment: .leading)
          Spacer(minLength: 0)
          if isActive { DeskIconButton(icon: .bin, label: "Delete this entry", hint: "Delete", action: delete).padding(EdgeInsets(top: -6, leading: 0, bottom: 0, trailing: -7)) }
        }
        .padding(EdgeInsets(top: 13, leading: 14, bottom: 13, trailing: 14))
        .contentShape(Rectangle())
        .onTapGesture(perform: open)
        .contextMenu {
          Button("Open", action: open)
          Divider()
          Button("Delete", role: .destructive, action: delete)
        }
        .accessibilityElement(children: .contain)
      }
    }
  }

  private func open() { withAnimation(SerenityLook.Motion.calm(SerenityLook.Motion.ease(0.3), reduceMotion)) { desk.show(.entry(entry.id)) } }
  private func delete() { Task { await appState.deskDeleteEntry(entry.id) } }
}

struct DeskOpenEntry: View {
  let entry: JournalEntryEntity
  /// On the Journal page the day stands beside it, and it can be pinned.
  let isPage: Bool
  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var desk: DeskModel
  @State private var title: String
  @State private var content: String
  @State private var tags: String
  @State private var isTitling = false

  init(entry: JournalEntryEntity, isPage: Bool = false) {
    self.entry = entry
    self.isPage = isPage
    _title = State(initialValue: DeskWords.title(of: entry) ?? "")
    _content = State(initialValue: entry.content)
    _tags = State(initialValue: entry.tags.joined(separator: ", "))
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 3) {
      if !isPage { Text(verbatim: DeskWords.when(entry)).look(DeskText.detail).foregroundStyle(DeskLook.dim) }
      HStack(spacing: 8) {
        DeskField(id: .entryTitle(entry.id), text: $title, focus: $desk.focus, placeholder: "Title", style: isPage ? DeskText.entryTitle : DeskText.style(15, .medium), lineHeight: isPage ? 23 : 22, key: { key in
          guard key == .enter else { return false }
          desk.focus = .entry(entry.id)
          return true
        })
        if title.isEmpty, !content.isEmpty, appState.defaultQuickCaptureCredentialID != nil {
          Button(isTitling ? "Thinking" : "Title it for me", action: titleIt).buttonStyle(DeskQuietStyle(look: .faint, height: 22, padding: 6, text: DeskText.detail)).disabled(isTitling)
        }
      }
      DeskField(id: .entry(entry.id), text: $content, focus: $desk.focus, placeholder: "Write about it", style: isPage ? DeskText.entry : DeskText.field, lineHeight: isPage ? 25 : 23)
        .frame(maxWidth: isPage ? DeskText.entryWidth : 580, alignment: .leading)
      HStack(spacing: 6) {
        DeskChip(id: "\(entry.id)-mood", text: entry.mood.map(DeskWords.mood) ?? "Mood", isQuiet: entry.mood == nil, isFilled: true) {
          DeskMoodMenu(mood: entry.mood) { mood in
            desk.menu = nil
            Task { await appState.deskSaveEntry(entry.id) { $0.mood = mood } }
          }
        }
        DeskField(id: .tags(entry.id), text: $tags, focus: $desk.focus, placeholder: "Tags", style: DeskText.detail, lineHeight: 18)
          .padding(.horizontal, 10).frame(width: 190, height: 28)
          .background(DeskLook.panel, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
          .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(DeskLook.hairline, lineWidth: 1).allowsHitTesting(false))
        Spacer(minLength: 0)
        if isPage { DeskIconButton(icon: .pin, label: entry.pinned ? "Unpin" : "Pin", size: 30) { desk.close(); Task { await appState.deskPin(entry) } } }
        DeskIconButton(icon: .bin, label: "Delete", size: 30) { desk.close(); Task { await appState.deskDeleteEntry(entry.id) } }
        Button("Close") { withAnimation(SerenityLook.Motion.ease(0.3)) { desk.close() } }.buttonStyle(DeskQuietStyle(look: .filled))
      }
      .padding(.top, isPage ? 15 : 9)
    }
    .padding(EdgeInsets(top: 13, leading: 14, bottom: 12, trailing: 14))
    .onDisappear(perform: keep)
    .onChange(of: desk.focus) { _, now in if now == nil { keep() } }
  }

  private func titleIt() {
    isTitling = true
    let words = content, date = entry.date
    Task {
      let found = await appState.journalTitle("", content: words, date: date)
      isTitling = false
      if title.isEmpty, found != AppState.datedJournalTitle(date) { title = found }
    }
  }

  private func keep() {
    let id = entry.id, title = title.trimmingCharacters(in: .whitespacesAndNewlines), content = content, state = appState
    let words = tags.split(whereSeparator: { ",#".contains($0) }).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    Task {
      await state.deskSaveEntry(id) { entry in
        if !title.isEmpty { entry.title = title } else if DeskWords.title(of: entry) != nil { entry.title = nil }
        if !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { entry.content = content }
        entry.tags = words
      }
    }
  }
}

extension DeskWords {
  static func part(_ part: RoutineTimeOfDay) -> String {
    switch part {
    case .morning: "Morning"
    case .afternoon: "Afternoon"
    case .evening: "Evening"
    case .anytime: "Any time"
    }
  }

  static func when(_ entry: JournalEntryEntity) -> String { "\(DeskClock.day(entry.date)), \(DeskClock.full(DeskClock.hour(of: entry.date)))" }

  /// The title, unless it is only the date again or the entry's own first words.
  @MainActor static func title(of entry: JournalEntryEntity) -> String? {
    guard let title = entry.title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty,
          title != AppState.datedJournalTitle(entry.date), !entry.content.hasPrefix(title) else { return nil }
    return title
  }
}

extension AppState {
  func openRoutine(_ id: String) {
    focusedRoutineID = id
    setSection(.routines)
  }

  func deskLog(_ id: String) async {
    guard let summary = routineSummaries().first(where: { $0.id == id }) else { return }
    let isDone = summary.today == .done
    await undoable(isDone ? "Taken back" : "Logged \(summary.routine.title)", [.routine(id)]) { await toggleRoutineDone(id: id) }
  }

  /// Leaves a routine out for today, or takes it back in.
  func deskSkip(_ id: String) async {
    guard routineSummaries().contains(where: { $0.id == id }) else { return }
    await undoable(skipMessage(id), [.routine(id)]) { await toggleRoutineSkip(id: id) }
  }

  func skipMessage(_ id: String) -> String {
    guard let summary = routineSummaries().first(where: { $0.id == id }) else { return "Not today" }
    return summary.today == .skipped ? "\(summary.routine.title) is back on today" : "\(summary.routine.title), not today. It does not break the run"
  }

  func deskDeleteEntry(_ id: String) async {
    await undoable("Deleted from your journal", [.entry(id)]) { await deleteJournalEntry(id: id) }
  }

  func deskSaveEntry(_ id: String, _ change: (inout JournalEntryEntity) -> Void) async {
    guard let old = journalEntries.first(where: { $0.id == id }) else { return }
    var entry = old
    change(&entry)
    guard entry != old else { return }
    entry.updatedAt = Date()
    do {
      try await saveJournalEntry(entry)
      await refreshCoreWorkflowData()
    } catch {
      showError(title: "The entry could not be changed", message: error.localizedDescription)
    }
  }
}
