import SwiftUI

/// What can float over the pages, one at a time.
enum DeskSheet: Equatable {
  case sort, closeDay, startFocus, bookFocus, help
  /// Asks what came out of a meeting.
  case followUp
  case editFocus(String), linkFocus(String)
}

extension DeskModel {
  /// Some are asked for by the menus and by notifications, through the app's own state.
  func sheet(in appState: AppState) -> DeskSheet? {
    if appState.isInboxTriagePresented { return .sort }
    if appState.isShutdownPresented { return .closeDay }
    if appState.isHelpCenterPresented { return .help }
    if appState.isVoiceCapturePresented { return .followUp }
    return sheet
  }

  func closeSheet(in appState: AppState) {
    guard sheet(in: appState) != nil else { return }
    sheet = nil
    menu = nil
    focus = nil
    appState.isInboxTriagePresented = false
    appState.isShutdownPresented = false
    appState.isVoiceCapturePresented = false
    if appState.isHelpCenterPresented { appState.closeHelpCenter() }
  }
}

struct DeskSheetView: View {
  let sheet: DeskSheet
  /// The room the window has for it.
  let room: CGFloat
  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var desk: DeskModel

  @ViewBuilder
  private var followUp: some View {
#if os(macOS)
    DeskVoiceStage { desk.closeSheet(in: appState) }
#endif
  }

  var body: some View {
    Group {
      switch sheet {
      case .sort: DeskSortSheet()
      case .closeDay: DeskCloseDaySheet()
      case .startFocus: DeskStartFocusSheet()
      case .bookFocus: DeskBookFocusSheet()
      case .editFocus(let id): DeskEditFocusSheet(blockID: id).id(id)
      case .linkFocus(let id): DeskLinkFocusSheet(blockID: id).id(id)
      case .help: DeskHelpSheet()
      case .followUp: followUp
      }
    }
    .environment(\.deskSheetRoom, room)
  }
}

private struct DeskSheetRoomKey: EnvironmentKey { static let defaultValue: CGFloat = 600 }
extension EnvironmentValues {
  var deskSheetRoom: CGFloat {
    get { self[DeskSheetRoomKey.self] }
    set { self[DeskSheetRoomKey.self] = newValue }
  }
}

/// A title, what it holds, and its buttons. What is too long scrolls between the two.
struct DeskSheetCard<Content: View, Foot: View>: View {
  let title: String
  var line = ""
  var width: CGFloat = 540
  @ViewBuilder let content: () -> Content
  @ViewBuilder let foot: () -> Foot
  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var desk: DeskModel
  @Environment(\.deskSheetRoom) private var room
  @State private var height: CGFloat = 0

  var body: some View {
    // Clear of the message at the foot of the window.
    let most = max(room - 274, 160)
    VStack(alignment: .leading, spacing: 0) {
      HStack(alignment: .top, spacing: 12) {
        VStack(alignment: .leading, spacing: 2) {
          Text(verbatim: title).look(DeskText.style(18, .semibold, tracking: -0.014)).foregroundStyle(DeskLook.ink).accessibilityAddTraits(.isHeader)
          if !line.isEmpty { Text(verbatim: line).look(DeskText.body).foregroundStyle(DeskLook.mid).contentTransition(.numericText()) }
        }
        Spacer(minLength: 0)
        DeskIconButton(icon: .close, label: "Close", size: 28, iconSize: 14, hint: "Close (esc)") { desk.closeSheet(in: appState) }.padding(EdgeInsets(top: -3, leading: 0, bottom: 0, trailing: -8))
      }
      .padding(EdgeInsets(top: 20, leading: 22, bottom: 14, trailing: 22))
      ScrollView {
        content()
          .padding(.horizontal, 22)
          .padding(.vertical, 2)
          .frame(maxWidth: .infinity, alignment: .leading)
          .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
      }
      .scrollIndicators(.never)
      .scrollBounceBehavior(.basedOnSize)
      .frame(height: min(height, most))
      .overlay(alignment: .bottom) { if height > most { DeskLook.hairline.frame(height: 1) } }
      HStack(spacing: 6) { foot() }
        .padding(EdgeInsets(top: 16, leading: 22, bottom: 18, trailing: 22))
    }
    .frame(width: width)
    .modifier(DeskFloat(radius: 14))
    .accessibilityElement(children: .contain)
    .accessibilityAddTraits(.isModal)
    .accessibilityLabel(title)
  }
}

/// A quiet name above a group of controls.
struct DeskSheetLabel: View {
  let text: String
  var top: CGFloat = 18
  init(_ text: String, top: CGFloat = 18) { (self.text, self.top) = (text, top) }
  var body: some View { Text(verbatim: text).look(DeskText.detail).foregroundStyle(DeskLook.dim).padding(.top, top).padding(.bottom, 7) }
}

// MARK: - A day for each task

/// The tasks without a day, one at a time.
private struct DeskSortSheet: View {
  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var desk: DeskModel
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  /// Everything there was to sort when it opened, so that Undo brings the last one back in its place.
  @State private var all: [String]?
  @State private var left: Set<String> = []

  var body: some View {
    let ids = all ?? appState.inboxTasks.map(\.id), waiting = Set(appState.inboxTasks.map(\.id))
    let rest = ids.filter { waiting.contains($0) && !left.contains($0) }
    Group {
      if let task = rest.first.flatMap(appState.task) { one(task, at: ids.count - rest.count + 1, of: ids.count) } else { done(ids.isEmpty) }
    }
    .onAppear { all = appState.inboxTasks.map(\.id) }
  }

  private func one(_ task: TaskEntity, at number: Int, of count: Int) -> some View {
    DeskSheetCard(title: "Give it a day", line: "\(number) of \(count)", width: 500) {
      VStack(alignment: .leading, spacing: 0) {
        VStack(alignment: .leading, spacing: 5) {
          Text(verbatim: task.title).look(DeskText.style(22, tracking: -0.02)).foregroundStyle(DeskLook.ink).lineLimit(4).fixedSize(horizontal: false, vertical: true)
          Text(verbatim: facts(task)).look(DeskText.detail).foregroundStyle(DeskLook.dim)
          if let notes = task.description, !notes.isEmpty { Text(verbatim: notes).look(DeskText.body).foregroundStyle(DeskLook.mid).lineLimit(3).padding(.top, 3) }
        }
        .frame(maxWidth: .infinity, minHeight: 96, alignment: .topLeading)
        .id(task.id)
        .transition(.asymmetric(insertion: .opacity.combined(with: .offset(x: 26)), removal: .opacity.combined(with: .offset(x: -26))))
        choices(task).padding(.top, 14)
      }
      .animation(SerenityLook.Motion.calm(SerenityLook.Motion.ease(0.34), reduceMotion), value: task.id)
    } foot: {
      DeskChip(id: "sort-project", text: appState.projects.first { $0.id == task.projectId }?.name ?? "No project", isQuiet: task.projectId == nil) {
        DeskProjectMenu(projects: appState.projects.filter { !$0.archived }, chosen: task.projectId) { id in act { await appState.deskSetProject(task.id, id) } }
      }
      DeskChip(id: "sort-hide", text: "Hide until", isQuiet: true, width: 240) {
        DeskDateMenu(day: nil, first: 1) { day in act { await appState.snoozeTask(id: task.id, until: day) } }
      }
      Spacer(minLength: 0)
      Button("Already done") { act { await appState.deskTick(task.id) } }.buttonStyle(DeskQuietStyle())
      DeskIconButton(icon: .bin, label: "Delete \(task.title)", size: 30, hint: "Delete") { act { await appState.deskDelete(task.id) } }
    }
  }

  private func choices(_ task: TaskEntity) -> some View {
    let calendar = Calendar.current, today = calendar.startOfDay(for: Date()), tomorrow = calendar.date(byAdding: .day, value: 1, to: today) ?? today
    return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
      choice("Today", 1) { act { await appState.deskMove(task.id, to: .on(today)) } }
      choice("Tomorrow", 2) { act { await appState.deskMove(task.id, to: .on(tomorrow)) } }
      choice("Next week", 3) { act { await appState.deskMove(task.id, to: .on(PhoneTaskList.nextWeek())) } }
      choice("Another day", 4) {
        desk.menu = desk.menu?.id == "sort-day" ? nil : DeskMenu(id: "sort-day", width: 240, content: AnyView(DeskDateMenu(day: nil, first: 2) { day in act { await appState.deskMove(task.id, to: .on(day)) } }))
      }
      .anchorPreference(key: DeskMenuKey.self, value: .bounds) { desk.menu?.id == "sort-day" ? $0 : nil }
      choice("Someday", 5) { act { await appState.deskMove(task.id, to: .someday) } }
      choice("Leave it", 6) { left.insert(task.id) }
    }
  }

  private func choice(_ name: String, _ number: Int, _ run: @escaping () -> Void) -> some View { DeskNumberedButton(name: name, number: number, run: run) }

  private func done(_ wasEmpty: Bool) -> some View {
    DeskSheetCard(title: wasEmpty ? "Every task has a day" : "All of them have a place", width: 500) {
      Text(wasEmpty ? "There is nothing to sort." : left.isEmpty ? "Nothing is waiting for a day." : "\(left.count) stayed under No day yet.").look(DeskText.body).foregroundStyle(DeskLook.mid)
    } foot: {
      Spacer(minLength: 0)
      Button("Close") { desk.closeSheet(in: appState) }.buttonStyle(DeskQuietStyle(look: .strong, height: 32, padding: 14)).keyboardShortcut(.defaultAction)
    }
  }

  private func facts(_ task: TaskEntity) -> String {
    let days = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: task.createdAt), to: Calendar.current.startOfDay(for: Date())).day ?? 0
    let added = days <= 0 ? "added today" : days == 1 ? "added yesterday" : days < 14 ? "added \(days) days ago" : "added on \(DeskWords.end(task.createdAt))"
    return [appState.projects.first { $0.id == task.projectId }?.name, DeskClock.length(TaskLength.minutes(of: task)), added].compactMap { $0 }.joined(separator: ", ")
  }

  private func act(_ change: @escaping () async -> Void) {
    desk.menu = nil
    Task { await change() }
  }
}

/// A choice with the key that takes it.
private struct DeskNumberedButton: View {
  let name: String
  let number: Int
  let run: () -> Void
  @EnvironmentObject private var desk: DeskModel
  @State private var isOver = false

  var body: some View {
    Button(action: run) {
      HStack(spacing: 8) {
        Text(verbatim: name).look(DeskText.body).foregroundStyle(DeskLook.ink)
        Spacer(minLength: 0)
#if os(macOS)
        Text(verbatim: "\(number)").look(DeskText.small).monospacedDigit().foregroundStyle(DeskLook.dim).accessibilityHidden(true)
#endif
      }
      .lineLimit(1)
      .padding(.horizontal, 13)
      .frame(height: 42)
      .background(isOver ? DeskLook.pressed : DeskLook.ink.opacity(0.06), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .deskHover($isOver)
    .animation(.easeOut(duration: 0.12), value: isOver)
    // Not a keyboard shortcut: those keep acting on the first task they were made for.
    .onReceive(desk.numbers) { if $0 == number { run() } }
  }
}

/// The days ahead, or a calendar.
struct DeskDateMenu: View {
  let day: Date?
  /// How many days from today the list begins.
  var first = 0
  let pick: (Date) -> Void
  @State private var picksDate = false
  @State private var date = Date()

  var body: some View {
    let calendar = Calendar.current, today = calendar.startOfDay(for: Date())
    let days = (first..<max(first + 1, 7)).compactMap { calendar.date(byAdding: .day, value: $0, to: today) }
    let monday = WeeklyReview.nextMonday(after: calendar.date(byAdding: .day, value: 6, to: today) ?? today)
    VStack(spacing: 0) {
      if picksDate {
        DatePicker("Day", selection: $date, in: (days.first ?? today)..., displayedComponents: .date).datePickerStyle(.graphical).labelsHidden().tint(DeskLook.accent).padding(6)
        DeskMenuRow(title: "Use \(DeskClock.long(date))") { pick(calendar.startOfDay(for: date)) }
      } else {
        ForEach(Array(days.enumerated()), id: \.offset) { i, choice in
          DeskMenuRow(title: DeskClock.day(choice), note: i + first > 1 ? choice.formatted(.dateTime.day()) : "", isChosen: day.map { calendar.isDate($0, inSameDayAs: choice) } ?? false) { pick(choice) }
        }
        DeskMenuRow(title: "Next Monday", note: monday.formatted(.dateTime.day()), isChosen: day.map { calendar.isDate($0, inSameDayAs: monday) } ?? false) { pick(monday) }
        DeskMenuRow(title: "Another day") { picksDate = true }
      }
    }
    .onAppear { date = max(day ?? days.first ?? today, days.first ?? today) }
  }
}

// MARK: - Closing the day

private struct DeskCloseDaySheet: View {
  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var desk: DeskModel
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var three: [String] = []
  /// Tomorrow's three as they were, which stand first.
  @State private var chosenBefore: [String] = []
  @State private var showsAll = false
  @State private var words = ""
  @State private var isClosing = false

  private var tomorrow: Date { Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: Date())) ?? Date() }

  var body: some View {
    let open = appState.overdueTasks + appState.todayTasks.filter { !$0.completed && !WeeklyRecap.isCalendarEvent($0) }
    DeskSheetCard(title: "Close the day", line: DeskQuiet.dayInFigures(appState, DeskNow.date(Date())), width: 600) {
      VStack(alignment: .leading, spacing: 0) {
        heading("Still open", open.isEmpty ? "" : "\(open.count)", top: 4)
        if open.isEmpty { note("Nothing from today is left open.") }
        ForEach(open) { task in
          DeskStillOpenRow(task: task).transition(.opacity)
        }
        heading("Tomorrow's top three", "\(three.count) of 3")
        candidates
        heading("One line for the journal", "")
        DeskRingField(id: .own("close-words"), placeholder: "How did today go?", text: $words, minLines: 2)
      }
      .animation(SerenityLook.Motion.calm(SerenityLook.Motion.ease(0.36), reduceMotion), value: open.map(\.id))
    } foot: {
      Spacer(minLength: 0)
      Button("Not now") { desk.closeSheet(in: appState) }.buttonStyle(DeskQuietStyle(look: .faint, height: 32))
      Button("Close the day", action: finish).buttonStyle(DeskQuietStyle(look: .strong, height: 32, padding: 14)).disabled(isClosing).keyboardShortcut(.defaultAction)
    }
    .onAppear {
      chosenBefore = appState.topThreeTasks(on: tomorrow).map(\.id)
      three = chosenBefore
    }
  }

  private func heading(_ name: String, _ count: String, top: CGFloat = 24) -> some View {
    HStack(spacing: 8) {
      Text(verbatim: name).foregroundStyle(DeskLook.mid).accessibilityAddTraits(.isHeader)
      Text(verbatim: count).foregroundStyle(DeskLook.dim)
    }
    .look(DeskText.nav).padding(.top, top).padding(.bottom, 6)
  }

  private func note(_ words: String) -> some View { Text(verbatim: words).look(DeskText.body).foregroundStyle(DeskLook.dim).padding(.vertical, 6) }

  @ViewBuilder
  private var candidates: some View {
    let tasks = appState.tasks.filter { !$0.completed && !WeeklyRecap.isCalendarEvent($0) }.sorted { ($0.dueDate ?? .distantFuture) < ($1.dueDate ?? .distantFuture) }
    let list = tasks.filter { chosenBefore.contains($0.id) } + tasks.filter { !chosenBefore.contains($0.id) }
    if list.isEmpty { note("There is nothing to choose from.") }
    ForEach(list.prefix(showsAll ? 20 : 6)) { task in
      let isOn = three.contains(task.id)
      DeskCandidateRow(task: task, isOn: isOn) {
        if let at = three.firstIndex(of: task.id) { three.remove(at: at) } else if three.count < 3 { three.append(task.id) }
      }
      .disabled(!isOn && three.count >= 3)
      .opacity(!isOn && three.count >= 3 ? 0.45 : 1)
    }
    if !showsAll, list.count > 6 { Button("Show more") { showsAll = true }.buttonStyle(DeskQuietStyle(look: .faint, height: 28, padding: 0, text: DeskText.detail)) }
  }

  private func finish() {
    isClosing = true
    let (three, words, day) = (three, words, tomorrow)
    Task {
      await appState.setTopThree(taskIDs: three, for: day)
      await appState.completeShutdown(journalLine: words)
      desk.closeSheet(in: appState)
      appState.showToast("The day is closed")
    }
  }
}

private struct DeskStillOpenRow: View {
  let task: TaskEntity
  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var desk: DeskModel

  var body: some View {
    let calendar = Calendar.current, tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: Date())) ?? Date()
    HStack(spacing: 13) {
      Button { desk.tick(task.id, in: appState) } label: { DeskTick(isOn: desk.ticking.contains(task.id)) }.buttonStyle(.plain).accessibilityLabel("Done: \(task.title)")
      Text(verbatim: task.title).look(DeskText.row).foregroundStyle(DeskLook.ink).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
      HStack(spacing: 4) {
        if let due = task.dueDate, due < calendar.startOfDay(for: Date()) { Text(verbatim: DeskWords.late(due)).look(DeskText.detail).foregroundStyle(DeskLook.late).padding(.trailing, 6) }
        Button("Tomorrow") { Task { await appState.deskMove(task.id, to: .on(tomorrow)) } }.buttonStyle(DeskQuietStyle(look: .filled, height: 28, padding: 10, text: DeskText.detail))
        Button("Next week") { Task { await appState.deskMove(task.id, to: .on(PhoneTaskList.nextWeek())) } }.buttonStyle(DeskQuietStyle(look: .filled, height: 28, padding: 10, text: DeskText.detail))
      }
      .fixedSize()
    }
    .padding(.vertical, 6)
    .frame(minHeight: 40)
  }
}

private struct DeskCandidateRow: View {
  let task: TaskEntity
  let isOn: Bool
  let turn: () -> Void

  var body: some View {
    Button(action: turn) {
      HStack(spacing: 13) {
        DeskTick(isOn: isOn)
        Text(verbatim: task.title).look(DeskText.row).foregroundStyle(DeskLook.ink).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
        Text(verbatim: task.dueDate.map { $0 < Calendar.current.startOfDay(for: Date()) ? DeskWords.late($0) : DeskClock.day($0) } ?? "No day yet").look(DeskText.detail).foregroundStyle(DeskLook.dim).fixedSize()
      }
      .frame(minHeight: 34)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(isOn ? .isSelected : [])
  }
}
