#if os(iOS)
import SwiftUI

/// Where things stand on Today, for a given phone and type size.
private struct PhoneTodayPlaces: Equatable {
  let size: CGSize
  let top: CGFloat
  let figure: CGFloat
  let line: CGFloat

  var bar: CGFloat { top + 3 }
  var words: CGFloat { top + 53 }
  var textBottom: CGFloat { words + figure + 7 + line }
  var land: LandscapeLayout {
    LandscapeLayout(width: size.width, height: size.height, horizon: LandscapeLayout.horizon(height: size.height, textBottom: textBottom))
  }
}

struct PhoneTodayView: View {
  enum Face: String, CaseIterable { case todo, routines, goals, journal }

  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var capture: PhoneCaptureModel
  @ObservedObject private var healthLink = PhoneHealthLink.shared
  @StateObject private var stage = LandscapeStage()
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.colorScheme) private var scheme
  @ScaledMetric(relativeTo: .largeTitle) private var figureHeight: CGFloat = 76
  @ScaledMetric(relativeTo: .body) private var lineHeight: CGFloat = 22

  @State private var face = Face.todo
  @State private var direction: CGFloat = 1
  @State private var openID: String?
  @State private var openHeight: CGFloat = 0
  @State private var showsAll = false
  @State private var quietIsOpen = false
  /// Ticked, and shown so for a moment before they leave.
  @State private var ticked: Set<String> = []
  @State private var leaving: Set<String> = []
  @State private var flash: String?
  @State private var hasOpened = false
  @State private var standupPending = 0
  @State private var editing: TaskEditorDraft?
  @State private var workoutRequest: PhoneWorkoutRequest?
  @State private var showsSlack = false
  @State private var showsTopThree = false
  @State private var linksFocus = false

  private static var hasPlayedOpening = false

  private var inFocus: Bool { appState.isPhoneFocusPresented && appState.activeFocusBlock != nil }
  private func moving(_ animation: Animation) -> Animation? { SerenityLook.Motion.calm(animation, reduceMotion) }

  var body: some View {
    GeometryReader { box in
      let inset = box.safeAreaInsets
      let places = PhoneTodayPlaces(
        size: CGSize(width: box.size.width, height: box.size.height + inset.top + inset.bottom),
        top: inset.top,
        figure: min(figureHeight, 76 * 1.15),
        line: min(lineHeight, 33)
      )
      TimelineView(.everyMinute) { _ in
        page(places, bottom: inset.bottom, now: Date())
      }
      .ignoresSafeArea()
    }
    .background(PhoneLook.background.ignoresSafeArea())
    .task { await appState.refreshCoreWorkflowData() }
    .phoneHealthRefresh(appState)
    .task(id: appState.tasks.count) { standupPending = await appState.standupPendingCount() }
    .phoneWorkoutLauncher($workoutRequest)
    .sheet(item: $editing) { PhoneTaskEditorSheet(draft: $0).environmentObject(appState) }
    .sheet(isPresented: $showsSlack) { SlackProposalInboxView().environmentObject(appState) }
    .sheet(isPresented: $showsTopThree) { PhoneTopThreePicker().environmentObject(appState) }
    .sheet(isPresented: $linksFocus) {
      if let block = appState.activeFocusBlock { FocusLinkSheet(blockID: block.id).environmentObject(appState) }
    }
    .onChange(of: capture.added) { _, added in show(added) }
  }

  private func shape(_ now: Date) -> DayShape {
    DayShape.make(
      tasks: appState.tasks,
      focusBlocks: appState.focusBlocks,
      routines: appState.routineSummaries(now: now),
      topThree: Set(appState.topThreeTasks(on: now).map(\.id)),
      order: appState.todayOrder,
      hours: appState.dayHours,
      now: now
    )
  }

  private func page(_ places: PhoneTodayPlaces, bottom: CGFloat, now: Date) -> some View {
    let shape = shape(now), land = places.land
    return ZStack(alignment: .topLeading) {
      LandscapeView(stage: stage)
      LandscapeHours(layout: land)
        .opacity(inFocus ? 0 : 1)
        .animation(moving(.easeOut(duration: 0.4)), value: inFocus)
      PhoneTodayHero(stage: stage, shape: shape, now: now, layout: land, bar: places.bar, words: places.words, figureHeight: places.figure, inFocus: inFocus)
      sheet(shape, now: now, bottom: bottom, height: places.size.height - land.horizon)
        .frame(height: places.size.height - land.horizon)
        .offset(y: land.horizon + (inFocus ? places.size.height : hasOpened ? 0 : 90))
        .animation(moving(SerenityLook.Motion.sheet), value: inFocus)
        .accessibilityHidden(inFocus)
      if inFocus, let block = appState.activeFocusBlock {
        PhoneFocusControls(block: block, link: { linksFocus = true })
          .padding(.horizontal, 20)
          .padding(.bottom, 34)
          .frame(maxHeight: .infinity, alignment: .bottom)
          .transition(.opacity.combined(with: .offset(y: 24)))
      }
    }
    .frame(width: places.size.width, height: places.size.height, alignment: .topLeading)
    .clipped()
    .animation(moving(SerenityLook.Motion.ease(0.6).delay(inFocus ? 0.25 : 0)), value: inFocus)
    .onChange(of: land, initial: true) { _, land in stage.place(land, theme: LandscapeTheme(dark: scheme == .dark)) }
    .onChange(of: scheme) { _, scheme in stage.place(land, theme: LandscapeTheme(dark: scheme == .dark)) }
    .onChange(of: reduceMotion, initial: true) { _, calm in stage.reduceMotion = calm }
    .onChange(of: shape, initial: true) { _, shape in
      stage.setHill(shape)
      stage.tick(shape.now)
    }
    .onChange(of: inFocus, initial: true) { was, on in
      guard was || on else { return }
      openID = nil
      stage.light(nil)
      stage.focus(on)
    }
    .task(id: inFocus) { await breathe() }
    .onAppear { open(at: shape.now) }
  }

  /// The hills come up once, when the app starts.
  private func open(at hour: Double) {
    guard !hasOpened else { return }
    guard !Self.hasPlayedOpening, !reduceMotion, !inFocus else { return hasOpened = true }
    Self.hasPlayedOpening = true
    stage.open(atHour: hour)
    withAnimation(SerenityLook.Motion.ease(1)) { hasOpened = true }
  }

  /// The light swells and sinks while you focus. Ten pictures a second are enough for something this slow.
  private func breathe() async {
    guard inFocus, !reduceMotion else { return stage.breathe(0) }
    let start = Date()
    while !Task.isCancelled {
      let paused = appState.activeFocusBlock?.status == .paused
      stage.breathe(paused ? 0 : sin(Date().timeIntervalSince(start) * 0.75))
      try? await Task.sleep(for: .milliseconds(100))
    }
  }

  // MARK: The list

  private func sheet(_ shape: DayShape, now: Date, bottom: CGFloat, height: CGFloat) -> some View {
    let faces = tiles(shape, now: now)
    let covered = max(118, bottom + 12)
    return ScrollViewReader { scroll in
      ScrollView {
        VStack(alignment: .leading, spacing: 14) {
          PhoneTiles(tiles: faces, selected: face.rawValue) { id in choose(Face(rawValue: id) ?? .todo) }
          ZStack(alignment: .topLeading) {
            Group {
              switch face {
              case .todo: todo(shape, now: now)
              case .routines: routines(now)
              case .goals: goals(now)
              case .journal: PhoneTodayJournal { withAnimation { scroll.scrollTo("journal", anchor: .top) } }.id("journal")
              }
            }
            .transition(.asymmetric(
              insertion: .offset(x: 18 * direction).combined(with: .opacity).animation(SerenityLook.Motion.swapIn.delay(0.13)),
              removal: .offset(x: -14 * direction).combined(with: .opacity).animation(SerenityLook.Motion.swapOut)
            ))
          }
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, 12)
      }
      // Counted as covered, so a row that opens comes to rest above the tab bar.
      .safeAreaInset(edge: .bottom, spacing: 0) { Color.clear.frame(height: covered) }
      .scrollIndicators(.hidden)
      .scrollDismissesKeyboard(.interactively)
      .refreshable { await appState.refreshCoreWorkflowData() }
      .onChange(of: openID) { _, id in
        guard let id else { return }
        Task {
          try? await Task.sleep(for: .milliseconds(reduceMotion ? 0 : 300))
          withAnimation(moving(SerenityLook.Motion.row)) {
            // One taller than the room there is starts at its name.
            scroll.scrollTo("row-\(id)", anchor: openHeight > height - covered ? .top : nil)
          }
        }
      }
      .onChange(of: flash) { _, id in
        if let id { withAnimation(moving(SerenityLook.Motion.row)) { scroll.scrollTo("row-\(id)") } }
      }
    }
    .background(PhoneLook.background)
    .clipShape(UnevenRoundedRectangle(topLeadingRadius: 30, topTrailingRadius: 30, style: .circular))
  }

  private func choose(_ next: Face) {
    direction = (Face.allCases.firstIndex(of: next) ?? 0) > (Face.allCases.firstIndex(of: face) ?? 0) ? 1 : -1
    if reduceMotion { direction = 0 }
    stage.light(nil)
    withAnimation(moving(SerenityLook.Motion.swapIn)) {
      openID = nil
      quietIsOpen = false
      face = next
    }
  }

  private func tiles(_ shape: DayShape, now: Date) -> [PhoneTile] {
    let routines = appState.routineSummaries(now: now).filter(\.isScheduledToday), goals = countedGoals(now)
    let month = Set(appState.journalEntries.filter { Calendar.current.isDate($0.date, equalTo: now, toGranularity: .month) }.map { Calendar.current.startOfDay(for: $0.date) }).count
    return [
      PhoneTile(id: Face.todo.rawValue, number: "\(shape.open.filter { !leaving.contains($0.id) }.count)", name: "To do"),
      PhoneTile(id: Face.routines.rawValue, number: "\(routines.filter { $0.today == .done }.count)", unit: routines.isEmpty ? nil : "of \(routines.count)", name: "Routines"),
      PhoneTile(id: Face.goals.rawValue, number: "\(goals.filter { !isBehind($0) }.count)", unit: goals.isEmpty ? nil : "of \(goals.count)", name: "Goals"),
      PhoneTile(id: Face.journal.rawValue, number: "\(month)", unit: month == 1 ? "day" : "days", name: "Journal"),
    ]
  }

  // MARK: To do

  private func todo(_ shape: DayShape, now: Date) -> some View {
    let all = shape.open.filter { !leaving.contains($0.id) }
    let shown = showsAll ? all : Array(all.prefix(5))
    let byID = Dictionary(appState.tasks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    // One thing at a time: nothing is next while you focus.
    let next = appState.activeFocusBlock != nil ? nil : all.first { $0.kind == .task && $0.hour == nil && !$0.isLate }?.id
    let quiet = quietItems(now)
    return VStack(alignment: .leading, spacing: 0) {
      if !quiet.isEmpty {
        PhoneQuietLine(items: quiet, isOpen: Binding(get: { quietIsOpen }, set: { on in
          withAnimation(moving(SerenityLook.Motion.row)) {
            quietIsOpen = on
            if on { openID = nil }
          }
        }))
        .padding(.bottom, 6)
      }
      captured
      ForEach(Array(shown.enumerated()), id: \.element.id) { i, entry in
        row(entry, task: byID[entry.kind == .focus ? entry.taskID ?? "" : entry.id], isNext: entry.id == next, first: i == 0, last: i == shown.count - 1, now: now)
          .id("row-\(entry.id)")
          .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { if openID == entry.id { openHeight = $0 } }
          .transition(.opacity)
      }
      if all.isEmpty { nothing(shape) }
      if all.count > 5 {
        Button(showsAll ? "Show fewer" : "\(all.count - 5) more today") {
          withAnimation(moving(SerenityLook.Motion.row)) { showsAll.toggle() }
        }
        .buttonStyle(.plain)
        .look(PhoneText.note)
        .foregroundStyle(PhoneLook.dim)
        .padding(.leading, 98)
        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
        .contentShape(Rectangle())
      }
      syncNote
    }
    .animation(moving(SerenityLook.Motion.row), value: all.map(\.id))
  }

  private func nothing(_ shape: DayShape) -> some View {
    Text(shape.entries.contains(where: \.isDone) ? "Everything is done.\nThe rest of the day is yours." : "Nothing is on today.\nThe day is yours.")
      .look(PhoneText.body)
      .foregroundStyle(PhoneLook.dim)
      .multilineTextAlignment(.center)
      .frame(maxWidth: .infinity)
      .padding(.vertical, 36)
      .padding(.horizontal, 24)
  }

  /// What `/slack`, `/github` and the older capture leave to be checked.
  @ViewBuilder
  private var captured: some View {
    if let progress = appState.captureCommandProgress {
      Text(progress.message).look(PhoneText.note).foregroundStyle(PhoneLook.dim).padding(14)
    }
    if let preview = appState.pendingCaptureDraft { CaptureDraftPreviewCard(preview: preview).padding(.bottom, 10) }
    if let preview = appState.pendingAIQuickCapturePreview { AIQuickCapturePreviewCard(preview: preview).padding(.bottom, 10) }
  }

  @ViewBuilder
  private var syncNote: some View {
    let text: String? = switch appState.iCloudSyncState {
    case .succeeded(let at, _, _): "In step with your Mac, \(at.formatted(date: .omitted, time: .shortened))"
    case .syncing: "Syncing with iCloud"
    case .unavailable, .failed: "iCloud sync is off, so this iPhone has its own copy"
    case .idle: nil
    }
    if let text {
      Text(text).look(PhoneText.tileName).foregroundStyle(PhoneLook.dim).frame(maxWidth: .infinity).padding(.top, 18)
    }
  }

  // MARK: One row

  @ViewBuilder
  private func row(_ entry: DayShape.Entry, task: TaskEntity?, isNext: Bool, first: Bool, last: Bool, now: Date) -> some View {
    let isOpen = openID == entry.id
    let running = entry.kind == .focus && appState.activeFocusBlock?.id == entry.id
    PhoneRow(
      time: time(entry),
      timeIsGuess: entry.kind == .task && entry.hour == nil && task.map { TaskLength.chosenMinutes(in: $0.tags) == nil } ?? false,
      title: entry.title,
      note: note(entry, task: task, now: now),
      isLate: entry.isLate,
      node: entry.kind == .meeting || (entry.kind == .focus && task == nil) ? .moment : .tick,
      isNow: isNext || running,
      isDone: ticked.contains(entry.id),
      isOpen: isOpen,
      isFirst: first,
      isLast: last,
      start: start(entry, task: task, isNext: isNext, running: running),
      tick: tickAction(entry, task: task),
      toggle: { toggle(entry) }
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
      actions(entry, task: task, running: running)
    }
    .background {
      RoundedRectangle(cornerRadius: 22, style: .circular)
        .fill(PhoneLook.sun.opacity(flash == entry.id ? 0.22 : 0))
        .animation(.easeOut(duration: flash == entry.id ? 0.1 : 1.6), value: flash)
    }
    .contextMenu { if let task, entry.kind == .task { menu(task) } }
  }

  private func time(_ entry: DayShape.Entry) -> String {
    if entry.isAllDay { return "all day" }
    if entry.isRoughly, let hour = entry.hour { return hour < 12 ? "morning" : hour < 17 ? "afternoon" : "evening" }
    guard let hour = entry.hour else { return "\(Int(entry.minutes)) min" }
    return PhoneClock.text(hour: hour)
  }

  private func note(_ entry: DayShape.Entry, task: TaskEntity?, now: Date) -> String? {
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
      return task?.projectId.flatMap { id in appState.projects.first { $0.id == id }?.name }
    }
  }

  private func markdown(_ text: String) -> AttributedString {
    (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
  }

  private func start(_ entry: DayShape.Entry, task: TaskEntity?, isNext: Bool, running: Bool) -> (title: String, run: () -> Void)? {
    if running { return ("Open", { appState.isPhoneFocusPresented = true }) }
    if entry.kind == .workout {
      let today = appState.todayWorkout(routineId: entry.id), resumes = today.map { $0.hasSets && !$0.isFinished } ?? false
      return resumes ? ("Resume", { workoutRequest = appState.phoneWorkoutRequest(routineId: entry.id) }) : nil
    }
    guard isNext, let task else { return nil }
    return ("Start", { focus(on: task) })
  }

  private func tickAction(_ entry: DayShape.Entry, task: TaskEntity?) -> (() -> Void)? {
    switch entry.kind {
    case .meeting: return nil
    case .workout: return { finish(entry.id, "Done", [.routine(entry.id)]) { await appState.toggleRoutineDone(id: entry.id) } }
    case .task, .focus:
      guard let task else { return nil }
      return { finish(entry.id, doneMessage(task), [.task(task.id)]) { await appState.toggleTaskCompletion(id: task.id) } }
    }
  }

  private func doneMessage(_ task: TaskEntity) -> String {
    guard let next = RecurrenceEngine.successor(for: task)?.dueDate else { return "Done" }
    return "Done. Back \(Calendar.current.isDateInTomorrow(next) ? "tomorrow" : "on " + next.formatted(.dateTime.weekday(.wide).day().month(.wide)))"
  }

  private func toggle(_ entry: DayShape.Entry) {
    let opens = openID != entry.id
    PhoneHaptics.selection()
    withAnimation(moving(SerenityLook.Motion.row)) {
      openID = opens ? entry.id : nil
      quietIsOpen = false
    }
    stage.light(opens ? span(entry) : nil)
  }

  private func span(_ entry: DayShape.Entry) -> ClosedRange<Double>? {
    guard let start = entry.hour, let end = entry.end else { return nil }
    return LandscapeLayout.u(hour: start - 0.12)...LandscapeLayout.u(hour: end + 0.12)
  }

  @ViewBuilder
  private func actions(_ entry: DayShape.Entry, task: TaskEntity?, running: Bool) -> some View {
    switch entry.kind {
    case .task:
      if let task {
        Button("Focus \(focusLength(entry.minutes)) min") { focus(on: task) }.buttonStyle(PhoneGoStyle())
        Button("Tomorrow") { toTomorrow(task) }.buttonStyle(PhoneGoStyle(quiet: true))
        Button("Edit") { editing = TaskEditorDraft(task: task) }.buttonStyle(PhoneGoStyle(quiet: true))
        Button("Remove") { remove(task) }.buttonStyle(PhoneGoStyle(quiet: true)).accessibilityLabel("Remove \(task.title)")
      }
    case .meeting:
      if let task {
        Button("Take notes") { editing = TaskEditorDraft(task: task) }.buttonStyle(PhoneGoStyle())
        Button("Remove") { remove(task) }.buttonStyle(PhoneGoStyle(quiet: true)).accessibilityLabel("Remove \(task.title)")
      }
    case .focus:
      Button(running ? "Open" : "Start now") {
        guard !running else { return appState.isPhoneFocusPresented = true }
        begin { await appState.startFocusBlock(id: entry.id) }
      }
      .buttonStyle(PhoneGoStyle())
      Button("Remove") { Task { await appState.deleteFocusBlock(id: entry.id) } }.buttonStyle(PhoneGoStyle(quiet: true)).accessibilityLabel("Remove this focus time")
    case .workout:
      Button("Start") { workoutRequest = appState.phoneWorkoutRequest(routineId: entry.id) }.buttonStyle(PhoneGoStyle())
      Button("Open in Gym") {
        appState.focusedRoutineID = entry.id
        appState.setSection(.routines)
      }
      .buttonStyle(PhoneGoStyle(quiet: true))
      Button("Not today") {
        finish(entry.id, "Not today", [.routine(entry.id)], tick: false) { await appState.toggleRoutineSkip(id: entry.id) }
      }
      .buttonStyle(PhoneGoStyle(quiet: true))
    }
  }

  @ViewBuilder
  private func menu(_ task: TaskEntity) -> some View {
    Menu("Hide until") {
      Button("Tomorrow") { Task { await appState.snoozeTask(id: task.id, until: Snooze.tomorrow()) } }
      Button("Next week") { Task { await appState.snoozeTask(id: task.id, until: PhoneTaskList.nextWeek()) } }
    }
    Button("Keep for someday") {
      finish(task.id, "Kept for someday", [.task(task.id)], tick: false) { await appState.keepTaskForSomeday(id: task.id) }
    }
    Button("Focus with no set length") { begin { await appState.startFocus(title: task.title, minutes: nil, goalId: nil, taskId: task.id) } }
    Button("Edit") { editing = TaskEditorDraft(task: task) }
    Button("Remove", role: .destructive) { remove(task) }
  }

  // MARK: Doing things

  /// Shows the tick, lets the row go, then makes the change with Undo.
  private func finish(_ id: String, _ message: String, _ subjects: [UndoSubject], tick: Bool = true, change: @escaping () async -> Void) {
    guard !leaving.contains(id), !ticked.contains(id) else { return }
    PhoneHaptics.tick()
    if tick { ticked.insert(id) }
    Task {
      if tick, !reduceMotion { try? await Task.sleep(for: .milliseconds(400)) }
      stage.light(nil)
      withAnimation(moving(SerenityLook.Motion.row)) {
        leaving.insert(id)
        if openID == id { openID = nil }
      }
      if !reduceMotion { try? await Task.sleep(for: .milliseconds(360)) }
      await appState.undoable(message, subjects, change: change)
      ticked.remove(id)
      leaving.remove(id)
    }
  }

  private func toTomorrow(_ task: TaskEntity) {
    let calendar = Calendar.current, tomorrow = Snooze.tomorrow()
    // A time you chose for today stays the time tomorrow.
    let day = task.dueDate.flatMap { due -> Date? in
      guard calendar.isDateInToday(due), NudgePlan.isTimed(due, calendar: calendar) else { return nil }
      return calendar.date(byAdding: .day, value: 1, to: due)
    } ?? tomorrow
    finish(task.id, "Moved to tomorrow", [.task(task.id)], tick: false) { await appState.adjustTask(id: task.id) { $0.dueDate = day } }
  }

  private func remove(_ task: TaskEntity) {
    finish(task.id, "Removed", [.task(task.id)], tick: false) { await appState.deleteTask(id: task.id) }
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
      if appState.activeFocusBlock != nil { appState.isPhoneFocusPresented = true }
    }
  }

  /// Things just added: go to them, and let them glow for a moment.
  private func show(_ added: [String]) {
    guard let id = added.first, let entry = shape(Date()).open.first(where: { added.contains($0.id) }) ?? shape(Date()).entries.first(where: { $0.id == id }) else { return }
    choose(.todo)
    showsAll = true
    stage.light(span(entry))
    Task {
      try? await Task.sleep(for: .milliseconds(350))
      flash = entry.id
      try? await Task.sleep(for: .milliseconds(200))
      flash = nil
      try? await Task.sleep(for: .milliseconds(1000))
      if openID == nil { stage.light(nil) }
    }
  }

  // MARK: Routines

  private func routines(_ now: Date) -> some View {
    let all = appState.routineSummaries(now: now).filter(\.isScheduledToday)
    return VStack(spacing: 0) {
      ForEach(Array(all.enumerated()), id: \.element.id) { i, summary in
        PhoneFaceRow(title: summary.routine.title, note: routineNote(summary, now: now), isLast: i == all.count - 1) {
          appState.focusedRoutineID = summary.id
          appState.setSection(.routines)
        } trailing: {
          Text(count(summary)).look(PhoneText.detail).foregroundStyle(PhoneLook.dim)
          routineButton(summary)
        } picture: {
          PhoneWeekBars(days: summary.lastSevenDays)
        }
        .contextMenu {
          if summary.today != .done {
            Button(summary.today == .skipped ? "Back on today" : "Not today") {
              Task { await appState.undoable(summary.today == .skipped ? "Back on today" : "Not today", [.routine(summary.id)]) { await appState.toggleRoutineSkip(id: summary.id) } }
            }
          }
        }
      }
      if all.isEmpty { empty("No routine is due today.") }
    }
  }

  private func routineNote(_ summary: RoutineSummary, now: Date) -> String {
    if summary.today == .skipped { return "Not today" }
    if summary.routine.isWorkout, let line = appState.workoutRowSummary(routineId: summary.id, now: now) { return line }
    return switch summary.routine.timeOfDay {
    case .morning: "Morning"
    case .afternoon: "Afternoon"
    case .evening: "Evening"
    case .anytime: "Any time"
    }
  }

  private func count(_ summary: RoutineSummary) -> String {
    summary.weekProgress.map { "\($0.done) of \($0.target)" } ?? (summary.streak > 0 ? summary.streakLabel : "")
  }

  @ViewBuilder
  private func routineButton(_ summary: RoutineSummary) -> some View {
    let isDone = summary.today == .done, title = summary.routine.title
    if summary.routine.isWorkout, !isDone {
      let today = appState.todayWorkout(routineId: summary.id)
      Button(today.map { $0.hasSets && !$0.isFinished } ?? false ? "Resume" : "Start") { workoutRequest = appState.phoneWorkoutRequest(routineId: summary.id) }
        .buttonStyle(PhoneGoStyle())
        .accessibilityLabel("Start \(title)")
    } else {
      Button(isDone ? "Done" : "Log") {
        PhoneHaptics.tick()
        Task { await appState.undoable(isDone ? "Taken back" : "Logged \(title)", [.routine(summary.id)]) { await appState.toggleRoutineDone(id: summary.id) } }
      }
      .buttonStyle(PhoneGoStyle(quiet: isDone))
      .accessibilityLabel(isDone ? "\(title) done today. Take it back" : "Log \(title)")
    }
  }

  // MARK: Goals

  private func countedGoals(_ now: Date) -> [GoalReport] {
    appState.goalReports(now: now).filter { $0.kind != .area && $0.goal.status == .active && !$0.isPaused }
  }

  private func isBehind(_ report: GoalReport) -> Bool {
    if case .behind = report.pace { return true }
    return report.needsSetup
  }

  private func goals(_ now: Date) -> some View {
    let all = countedGoals(now)
    return VStack(spacing: 0) {
      ForEach(Array(all.enumerated()), id: \.element.id) { i, report in
        PhoneFaceRow(title: report.goal.title, note: report.statusLabel.prefix(1).uppercased() + report.statusLabel.dropFirst(), isLast: i == all.count - 1) {
          appState.focusedGoalID = report.id
          appState.setSection(.goals)
        } trailing: {
          goalFigure(report)
          if report.isManual, !report.needsSetup {
            let amount = quickAmount(report)
            Button("+\(GoalReport.format(amount))") { Task { await appState.phoneQuickLog(report, amount: amount) } }
              .buttonStyle(PhoneGoStyle())
              .accessibilityLabel("Log \(report.amountPhrase(amount)) for \(report.goal.title)")
          }
        } picture: {
          PhoneGoalBar(fraction: report.fraction, expected: report.expectedFraction)
        }
      }
      if all.isEmpty { empty("No goal is under way.") }
    }
  }

  private func goalFigure(_ report: GoalReport) -> some View {
    let unit = report.goal.config.unit ?? "", isMoney = unit.count == 1 && unit.unicodeScalars.allSatisfy { $0.properties.generalCategory == .currencySymbol }
    return HStack(alignment: .firstTextBaseline, spacing: isMoney ? 2 : 4) {
      if isMoney { Text(unit).look(PhoneText.detail).foregroundStyle(PhoneLook.dim) }
      Text(verbatim: report.current.formatted(.number.precision(.fractionLength(0...1)))).look(SerenityLook.TextStyle(size: 27, weight: .light, tracking: -0.04, scalesWith: .title, growth: 1.6)).monospacedDigit()
        .foregroundStyle(PhoneLook.ink)
      if !isMoney, !unit.isEmpty { Text(unit).look(PhoneText.detail).foregroundStyle(PhoneLook.dim) }
    }
    .lineLimit(1)
    .accessibilityElement(children: .combine)
  }

  private func quickAmount(_ report: GoalReport) -> Double {
    if report.logsByOne { return 1 }
    return report.logPresets.count > 1 ? report.logPresets[1] : report.logPresets.first ?? 1
  }

  private func empty(_ text: String) -> some View {
    Text(text).look(PhoneText.body).foregroundStyle(PhoneLook.dim).frame(maxWidth: .infinity).padding(.vertical, 36)
  }

  // MARK: What Today points out

  private func quietItems(_ now: Date) -> [PhoneQuietItem] {
    typealias Choice = PhoneQuietItem.Choice
    let phase = PhoneTodayLayout.phase(now: now, planned: !appState.topThreeTasks(on: now).isEmpty || appState.showsDayPlan(now: now), hours: appState.dayHours)
    var items: [PhoneQuietItem] = []
    func add(_ id: String, _ urgency: PhoneTodayExtras.Urgency, _ title: String, _ reason: String? = nil, _ choices: Choice...) {
      items.append(PhoneQuietItem(id: id, urgency: urgency, title: title, reason: reason, choices: choices))
    }
    func later(_ id: String) -> Choice { Choice(title: "Not today") { appState.snoozeAttention(id: id, until: Snooze.tomorrow()) } }

    if let notice = healthLink.notice {
      let minutes = "\(notice.sample.numbers.minutes) min, ended \(notice.sample.end.formatted(date: .omitted, time: .shortened))"
      switch notice.kind {
      case .ticked(let result):
        add("watch", .clash, "\(appState.routine(id: result.routineId)?.title ?? "Gym") ticked from your Watch", minutes,
            Choice(title: "Good") { healthLink.notice = nil }, Choice(title: "Undo") { Task { await healthLink.undo(appState: appState) } })
      case .ask(let ids):
        let answers = ids.map { id in Choice(title: appState.routine(id: id)?.title ?? "Routine") { Task { await healthLink.choose(routineId: id, appState: appState) } } }
        items.append(PhoneQuietItem(id: "watch", urgency: .clash, title: "Which routine was your Watch workout?", reason: minutes, choices: answers + [Choice(title: "Neither") { Task { await healthLink.choose(routineId: nil, appState: appState) } }]))
      }
    }
    for move in appState.focusMoves(now: now) {
      add("move-\(move.id)", .clash, "\(move.meeting) overlaps your focus", "\(move.title) could move to \(DayPlanText.range(move.to.start, move.to.end)).",
          Choice(title: "Move it") { Task { await appState.applyFocusMove(move) } }, Choice(title: "Keep it") { appState.keepFocusBlock(move) })
    }
    for item in attention(now) {
      switch item.destination {
      case .goal(let id):
        add(item.id, .behind, item.title, item.reason, Choice(title: "Open goal") {
          appState.focusedGoalID = id
          appState.setSection(.goals)
        }, later(item.id))
      case .routine(let id):
        add(item.id, .behind, item.title, item.reason, Choice(title: "See routine") {
          appState.focusedRoutineID = id
          appState.setSection(.routines)
        }, later(item.id))
      case .inbox: add(item.id, .waiting, item.title, item.reason, Choice(title: item.actionTitle) { appState.isInboxTriagePresented = true }, later(item.id))
      case .slackProposals: add(item.id, .waiting, item.title, item.reason, Choice(title: "Review") { showsSlack = true }, later(item.id))
      case .standup: add(item.id, .ready, "Stand-up is ready", item.reason, Choice(title: "Open") { appState.setSection(.standup) }, later(item.id))
      case .weeklyReview: add(item.id, .ready, item.title, item.reason, Choice(title: "Open") { appState.setSection(.review) }, later(item.id))
      case .shutdown: add(item.id, .behind, item.title, dayInFigures(now), Choice(title: "Close the day") { appState.isShutdownPresented = true }, later(item.id))
      // Late tasks lead the list itself.
      case .overdue: continue
      }
    }
    let stillOpen = appState.overdueTasks.filter { !WeeklyRecap.isCalendarEvent($0) } + appState.todayTasks.filter { !$0.completed && !WeeklyRecap.isCalendarEvent($0) }
    if phase == .evening, !stillOpen.isEmpty, !appState.isAttentionSnoozed("still-open", now: now) {
      add("still-open", .waiting, stillOpen.count == 1 ? "1 task is still open" : "\(stillOpen.count) tasks are still open", nil,
          Choice(title: stillOpen.count == 1 ? "Move it to tomorrow" : "Move all to tomorrow") {
            Task {
              await appState.undoable(stillOpen.count == 1 ? "Moved to tomorrow" : "Moved \(stillOpen.count) tasks to tomorrow", stillOpen.map { .task($0.id) }) {
                for task in stillOpen { await appState.scheduleTask(id: task.id, on: Snooze.tomorrow()) }
              }
            }
          }, later("still-open"))
    }
    for slipping in appState.slippingTasks(now: now) {
      add("slip-\(slipping.id)", .slipping, "\(slipping.task.title) keeps moving", "Moved \(slipping.moves) times since \(slipping.since.formatted(.dateTime.day().month(.abbreviated))).",
          Choice(title: "Book 45 min") { Task { await appState.bookSlippingFocus(slipping) } },
          Choice(title: "Split it") {
            appState.splitSlippingTask(slipping)
            editing = TaskEditorDraft(task: slipping.task)
          },
          Choice(title: "Drop it") { Task { await appState.dropSlippingTask(slipping) } })
    }
    for catchUp in appState.catchUps(now: now) {
      add("catch-\(catchUp.id)", .slipping, "\(catchUp.title) could use half an hour", catchUp.reason,
          Choice(title: "Book 30 min tonight") { Task { await appState.bookCatchUp(catchUp) } }, Choice(title: "Not now") { appState.skipCatchUp(catchUp) })
    }
    let proposals = appState.focusProposals(now: now)
    if !proposals.isEmpty {
      add("proposals", .offer, proposals.count == 1 ? "A focus block fits today" : "\(proposals.count) focus blocks fit today",
          proposals.map { "\($0.title), \(DayPlanText.range($0.start, $0.end))" }.joined(separator: "\n"),
          Choice(title: DayPlanText.bookAll(proposals.count)) { Task { await appState.bookFocus(proposals) } }, Choice(title: "Not today") { appState.dismissDayPlan() })
    }
    for suggestion in appState.pendingSuggestions {
      add("ask-\(suggestion.id)", .offer, suggestion.title, "From \(suggestion.source == .slack ? "Slack" : "GitHub"), \(suggestion.place.components(separatedBy: " · ").first ?? suggestion.place)",
          Choice(title: "Add") { Task { await appState.acceptSuggestion(suggestion) } }, Choice(title: "Leave it out") { Task { await appState.dismissSuggestion(suggestion) } })
    }
    if phase == .morning, !appState.isAttentionSnoozed("set-up", now: now) {
      add("set-up", .ready, "Set up the day", "Pick the three that matter, or let Serenity find room for them.",
          Choice(title: "Pick three") { showsTopThree = true }, Choice(title: "Plan my day") { appState.planMyDay(now: now) }, later("set-up"))
    }
    return PhoneTodayExtras.sorted(items) { $0.urgency }
  }

  /// "6 done, 1h 50m in focus, 2 of 3 routines."
  private func dayInFigures(_ now: Date) -> String {
    let day = PhoneDaySnapshot.make(tasks: appState.tasks, focusBlocks: appState.focusBlocks, routines: appState.routineSummaries(now: now), now: now)
    return ["\(day.tasksDone) done", day.focusMinutes > 0 ? "\(day.focusText) in focus" : nil, day.routinesDue > 0 ? "\(day.routinesDone) of \(day.routinesDue) routines" : nil]
      .compactMap { $0 }.joined(separator: ", ") + ". Settle what is open and pick tomorrow's three."
  }

  private func attention(_ now: Date) -> [AttentionItem] {
    TodayBriefing.attentionItems(
      inboxCount: appState.inboxTasks.count,
      overdueCount: 0,
      goalReports: appState.goalReports(now: now),
      routineSummaries: appState.routineSummaries(now: now),
      pendingProposals: appState.slackProposals.filter { $0.status == .pending }.count,
      standupPending: standupPending,
      shutdownDue: TodayBriefing.shutdownDue(now: now, lastShutdownDay: appState.lastShutdownDay, hours: appState.dayHours),
      weeklyReviewDue: appState.isWeeklyReviewDue,
      inboxTitles: appState.inboxTasks.prefix(2).map(\.title)
    ).filter { !appState.isAttentionSnoozed($0.id, now: now) }
  }
}

/// Times and lengths as this phone writes them.
enum PhoneClock {
  /// "3:00", without AM or PM where the row already says enough.
  static func text(hour: Double) -> String {
    let minutes = Int((hour * 60).rounded()), h = minutes / 60 % 24
    return String(format: "%d:%02d", uses12 ? (h + 11) % 12 + 1 : h, minutes % 60)
  }

  private static var uses12: Bool { DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .current)?.contains("a") ?? true }

  /// "8:15" and "am", or "8:15" alone on a 24-hour phone.
  static func figure(hour: Double) -> [LandscapeFigure.Piece] {
    [LandscapeFigure.Piece(number: text(hour: hour), unit: uses12 ? (hour.truncatingRemainder(dividingBy: 24) < 12 ? "am" : "pm") : nil)]
  }

  static func length(_ minutes: Double) -> String {
    let all = Int(minutes.rounded()), hours = all / 60, rest = all % 60
    return hours == 0 ? "\(rest) min" : rest == 0 ? "\(hours) h" : "\(hours) h \(rest) min"
  }
}

// MARK: - The figure over the landscape

/// The date, the figure and its line. Dragging the hill changes only this, never the list.
private struct PhoneTodayHero: View {
  @EnvironmentObject private var appState: AppState
  @ObservedObject var stage: LandscapeStage
  let shape: DayShape
  let now: Date
  let layout: LandscapeLayout
  let bar: CGFloat
  let words: CGFloat
  let figureHeight: CGFloat
  let inFocus: Bool

  @State private var hour: Double?
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    let ink = stage.takesDarkText ? Color(red: 0.098, green: 0.094, blue: 0.086) : Color(red: 0.969, green: 0.957, blue: 0.933)
    ZStack(alignment: .topLeading) {
      Color.clear
        .frame(width: layout.width, height: layout.horizon)
        .contentShape(Rectangle())
        .gesture(drag, including: inFocus ? .none : .all)
        .accessibilityHidden(true)
      top.padding(.leading, 24).padding(.trailing, 16).frame(width: layout.width, height: 44).offset(y: bar)
      VStack(alignment: .leading, spacing: 7) {
        figure.frame(height: figureHeight)
        Text(line).look(PhoneText.figureLine).opacity(0.84).lineLimit(1).truncationMode(.tail)
      }
      .accessibilityElement(children: .combine)
      .padding(.leading, 24)
      .padding(.trailing, 20)
      .offset(y: words)
      .allowsHitTesting(false)
    }
    .foregroundStyle(ink)
    .animation(.easeInOut(duration: 0.5), value: stage.takesDarkText)
    .onChange(of: stage.takesDarkText, initial: true) { _, dark in PhoneStatusBar.set(dark ? .darkContent : .lightContent) }
    .onAppear { PhoneStatusBar.set(stage.takesDarkText ? .darkContent : .lightContent) }
    .onDisappear { PhoneStatusBar.set(.default) }
  }

  private var top: some View {
    ZStack {
      HStack(spacing: 0) {
        Text(now.formatted(.dateTime.weekday(.wide).day().month(.wide)).replacingOccurrences(of: ",", with: ""))
          .look(PhoneText.date).opacity(0.8).lineLimit(1).minimumScaleFactor(0.7)
          .accessibilityAddTraits(.isHeader)
        Spacer()
        button(.find, "Search") { appState.openGlobalSearch() }
        button(.menu, "More: goals, stand-up, review, settings") { appState.isPhoneMorePresented = true }
      }
      .opacity(inFocus ? 0 : 1)
      .allowsHitTesting(!inFocus)
      .accessibilityHidden(inFocus)
      if inFocus {
        Button { appState.isPhoneFocusPresented = false } label: {
          HStack(spacing: 2) {
            SerenityIconView(.back)
            Text("Today").look(PhoneText.date)
          }
          .frame(minHeight: 44)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(0.7)
        .padding(.leading, -8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityLabel("Back to Today. Focus goes on")
        .transition(.opacity)
      }
    }
    .animation(SerenityLook.Motion.calm(.easeOut(duration: 0.4), reduceMotion), value: inFocus)
  }

  private func button(_ icon: SerenityIcon, _ label: String, _ run: @escaping () -> Void) -> some View {
    Button(action: run) { SerenityIconView(icon).frame(width: 44, height: 44).contentShape(Rectangle()) }
      .buttonStyle(.plain)
      .accessibilityLabel(label)
  }

  @ViewBuilder
  private var figure: some View {
    if inFocus, let block = appState.activeFocusBlock {
      TimelineView(.periodic(from: .now, by: 1)) { context in
        LandscapeFigure([.init(number: FocusBlockTiming.clockText(for: block, now: context.date), unit: nil)])
          .opacity(block.status == .paused ? 0.55 : 1)
          .accessibilityLabel(FocusBlockTiming.remainingText(for: block, now: context.date))
      }
    } else if let hour {
      LandscapeFigure(PhoneClock.figure(hour: hour))
    } else if shape.free == .over {
      LandscapeFigure([.init(number: "\(PhoneDaySnapshot.make(tasks: appState.tasks, focusBlocks: [], routines: [], now: now).tasksDone)", unit: "done")])
    } else {
      PhoneCountedFigure(minutes: shape.free.minutes)
    }
  }

  private var line: String {
    if inFocus, let block = appState.activeFocusBlock { return block.title }
    guard let hour else { return shape.free.line }
    if let entry = shape.during(hour) { return entry.isDone ? "\(entry.title), done" : entry.title }
    if hour < shape.now { return "Behind you" }
    return shape.next(after: hour).map { "Free until \($0.title)" } ?? "Free for the rest of the day"
  }

  private var drag: some Gesture {
    DragGesture(minimumDistance: 5)
      .onChanged { value in
        let at = LandscapeLayout.hour(u: min(max(layout.u(value.location.x), 0), 1))
        hour = at
        stage.setHour(at)
      }
      .onEnded { _ in
        stage.glide(toHour: shape.now, each: { hour = $0 }, done: { hour = nil })
      }
  }
}

/// Counts to its number instead of jumping.
private struct PhoneCountedFigure: View {
  let minutes: Double
  @State private var shown = 0.0
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    Counted(minutes: shown)
      .onAppear { withAnimation(count) { shown = minutes } }
      .onChange(of: minutes) { _, minutes in withAnimation(count) { shown = minutes } }
  }

  private var count: Animation? { SerenityLook.Motion.calm(.timingCurve(0.165, 0.84, 0.44, 1, duration: 0.9), reduceMotion) }

  private struct Counted: View, Animatable {
    var minutes: Double
    var animatableData: Double { get { minutes } set { minutes = newValue } }
    var body: some View { LandscapeFigure(minutes: minutes) }
  }
}

// MARK: - Focus

/// Pause and Finish at the foot of the night, and the rest behind the dots.
private struct PhoneFocusControls: View {
  @EnvironmentObject private var appState: AppState
  let block: FocusBlockEntity
  let link: () -> Void
  @State private var confirmsDelete = false

  var body: some View {
    let paused = block.status == .paused
    HStack(spacing: 10) {
      Button(paused ? "Resume" : "Pause") {
        PhoneHaptics.tick()
        Task { if paused { await appState.resumeFocusBlock(id: block.id) } else { await appState.pauseFocusBlock(id: block.id) } }
      }
      .buttonStyle(PhoneFocusButton(isMain: true))
      Button("Finish") {
        PhoneHaptics.warning()
        Task { await finish() }
      }
      .buttonStyle(PhoneFocusButton())
      Menu {
        if !block.isOpenEnded {
          Button("5 minutes more") { Task { await appState.extendFocusBlock(id: block.id, byMinutes: 5) } }
          Button("5 minutes less") { Task { await appState.extendFocusBlock(id: block.id, byMinutes: -5) } }
        }
        Button("Link to a task or entry", action: link)
        Button("Delete this session", role: .destructive) {
          if block.activeSeconds(at: Date()) < AppState.quickDeleteSeconds { Task { await appState.deleteFocusBlock(id: block.id) } } else { confirmsDelete = true }
        }
      } label: {
        SerenityIconView(.more, size: 26, line: 2.6)
          .foregroundStyle(.white)
          .frame(width: 62, height: 62)
          .background(Color.white.opacity(0.14), in: Circle())
      }
      .accessibilityLabel("More about this session")
    }
    .confirmationDialog("Delete this focus session?", isPresented: $confirmsDelete, titleVisibility: .visible) {
      Button("Delete session", role: .destructive) { Task { await appState.deleteFocusBlock(id: block.id) } }
    } message: {
      Text(FocusEditSheet.deleteMessage(for: block))
    }
  }

  private func finish() async {
    let before = block, minutes = max(1, Int((block.activeSeconds(at: Date()) / 60).rounded()))
    appState.isPhoneFocusPresented = false
    await appState.finishFocusBlock(id: block.id)
    appState.offerUndo("\(minutes) min on \(before.title)") { [weak appState] in await appState?.restoreFocusBlock(before) }
  }
}

private struct PhoneFocusButton: ButtonStyle {
  var isMain = false

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .look(PhoneText.row)
      .lineLimit(1)
      .minimumScaleFactor(0.7)
      .foregroundStyle(isMain ? Color(red: 0.098, green: 0.094, blue: 0.086) : .white)
      .padding(.horizontal, 16)
      .frame(maxWidth: isMain ? .infinity : 120, minHeight: 62)
      .background(isMain ? Color(red: 0.965, green: 0.957, blue: 0.937) : .white.opacity(0.14), in: Capsule())
      .opacity(configuration.isPressed ? 0.7 : 1)
  }
}

// MARK: - Journal

/// A place to write about today, and what was written lately. Nothing is ever written for you.
private struct PhoneTodayJournal: View {
  @EnvironmentObject private var appState: AppState
  let wantsRoom: () -> Void
  @State private var text = ""
  @State private var isKeeping = false
  @FocusState private var isWriting: Bool

  var body: some View {
    let recent = appState.journalEntries.sorted { $0.date > $1.date }.prefix(5)
    VStack(alignment: .leading, spacing: 0) {
      HStack(alignment: .bottom, spacing: 8) {
        TextField("", text: $text, prompt: Text("Write about today").foregroundStyle(PhoneLook.dim), axis: .vertical)
          .look(SerenityLook.TextStyle(size: 19, tracking: -0.015))
          .foregroundStyle(PhoneLook.ink)
          .lineLimit(2...8)
          .focused($isWriting)
          .accessibilityLabel("Write about today")
        Button("Keep", action: keep)
          .buttonStyle(PhoneGoStyle())
          .disabled(isKeeping || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      }
      .padding(.bottom, 10)
      .overlay(alignment: .bottom) { PhoneLook.ink.opacity(0.3).frame(height: 1) }
      .padding(EdgeInsets(top: 8, leading: 6, bottom: 12, trailing: 6))
      ForEach(Array(recent.enumerated()), id: \.element.id) { i, entry in
        VStack(alignment: .leading, spacing: 3) {
          Text(day(entry.date)).look(PhoneText.detail).foregroundStyle(PhoneLook.dim)
          Text(entry.content).look(PhoneText.row).foregroundStyle(PhoneLook.ink).lineLimit(6)
        }
        .padding(EdgeInsets(top: 13, leading: 8, bottom: 15, trailing: 6))
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) { if i < recent.count - 1 { PhoneLook.hairline.frame(height: 1) } }
        .accessibilityElement(children: .combine)
      }
    }
    .onChange(of: isWriting) { _, on in if on { wantsRoom() } }
  }

  private func keep() {
    let words = text, id = UUID().uuidString
    isKeeping = true
    isWriting = false
    Task {
      await appState.undoable("Kept in your journal", [.entry(id)]) {
        if await appState.createJournalEntry(title: "", content: words, mood: nil, tags: [], id: id) {
          text = ""
          PhoneHaptics.success()
        }
      }
      isKeeping = false
    }
  }

  private func day(_ date: Date) -> String {
    let calendar = Calendar.current
    if calendar.isDateInToday(date) { return "Today" }
    if calendar.isDateInYesterday(date) { return "Yesterday" }
    let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: Date())).day ?? 0
    return days < 7 ? date.formatted(.dateTime.weekday(.wide)) : date.formatted(.dateTime.weekday(.wide).day().month(.wide))
  }
}
#endif
