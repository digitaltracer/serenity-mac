import SwiftUI

enum DeskPage {
  /// The visible part of the panel; rows say where they stand in it.
  static let space = "desk.page"
  static let edge: CGFloat = 44
  /// Rows reach a little past the column so that their words line up with it.
  static let rowEdge: CGFloat = 32
  static let widest: CGFloat = 1040
}

extension View {
  /// On a wide window the page stops growing and stays in the middle.
  func deskColumn() -> some View { frame(maxWidth: DeskPage.widest).frame(maxWidth: .infinity) }
}

/// Today: when you will be finished, the day as blocks, and one place whose content the four tiles swap.
struct DeskTodayPage: View {
  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var desk: DeskModel
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var height: CGFloat = 700
  @State private var standupPending = 0

  private func calm(_ animation: Animation) -> Animation? { SerenityLook.Motion.calm(animation, reduceMotion) }

  var body: some View {
    TimelineView(.everyMinute) { context in page(DeskDay(appState, now: DeskNow.date(context.date))) }
      .task(id: appState.tasks.count) { standupPending = await appState.standupPendingCount() }
      .onChange(of: draftsWaiting, initial: true) { _, count in if count > 0 { desk.turn(to: .todo) } }
      .onChange(of: appState.shouldFocusQuickCapture, initial: true) { _, isAsked in
        guard isAsked else { return }
        desk.turn(to: .todo)
        desk.focus = .add
        appState.shouldFocusQuickCapture = false
      }
  }

  /// Drafts wait on the to-do list, whichever tile was open when they came.
  private var draftsWaiting: Int { (appState.pendingCaptureDraft?.drafts.count ?? 0) + (appState.pendingAIQuickCapturePreview == nil ? 0 : 1) }

  private func page(_ day: DeskDay) -> some View {
    let quiet = desk.tab == .todo ? DeskQuiet.items(appState, desk: desk, standupPending: standupPending, now: day.now) : []
    return ScrollViewReader { scroller in
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 0, pinnedViews: .sectionHeaders) {
          VStack(alignment: .leading, spacing: 0) {
            DeskTodayHead(day: day, hot: desk.hot)
            DeskTiles(tiles: tiles(day), selected: desk.tab.rawValue) { id in turn(to: DeskModel.Tab(rawValue: id) ?? .todo) }.padding(.top, 20)
            if !quiet.isEmpty { DeskQuietLine(items: quiet, isOpen: $desk.showsQuiet).padding(.horizontal, DeskPage.rowEdge - DeskPage.edge).padding(.top, 12) }
          }
          .padding(EdgeInsets(top: 30, leading: DeskPage.edge, bottom: 0, trailing: DeskPage.edge))
          .id("top")
          Section {
            list(day)
              .id(desk.tab)
              .transition(.opacity.combined(with: .offset(x: 22)))
              .padding(.horizontal, DeskPage.rowEdge)
              .padding(.bottom, 60)
          } header: {
            if desk.tab == .todo || desk.tab == .journal { addBox }
          }
        }
        .deskColumn()
      }
      .scrollIndicators(.never)
      .coordinateSpace(.named(DeskPage.space))
      .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
      .onChange(of: appState.activeFocusBlock?.id) { _, block in
        // The clock is at the top.
        if block != nil { withAnimation(calm(SerenityLook.Motion.ease(0.52))) { scroller.scrollTo("top", anchor: .top) } }
      }
      .onChange(of: desk.reveal) { _, row in
        guard let row else { return }
        desk.reveal = nil
        Task { await bring(row, with: scroller) }
      }
    }
    .overlay(alignment: .topLeading) { dragged }
    .onAppear { take(day) }
    .onChange(of: day.flow) { _, _ in take(day) }
    .onChange(of: desk.tab) { _, _ in take(day) }
    .onChange(of: desk.folds) { _, _ in take(day) }
    .onChange(of: appState.journalEntries.count) { _, _ in take(day) }
    .animation(calm(SerenityLook.Motion.ease(0.42)), value: day.flow.stops.map(\.id))
    .animation(calm(SerenityLook.Motion.ease(0.42)), value: desk.folds)
  }

  /// The order the arrow keys and the drag go by.
  private func take(_ day: DeskDay) {
    desk.add.appState = appState
    desk.add.isJournal = desk.tab == .journal
    desk.loose = day.flow.stops.compactMap { !$0.isFixed && $0.entry.kind == .task ? $0.id : nil }
    switch desk.tab {
    case .todo:
      desk.rows = day.flow.stops.map(day.row) + (desk.folds.contains(.tomorrow) ? day.tomorrow.map { .task($0.id) } : []) + (desk.folds.contains(.done) ? day.done.map { .task($0.id) } : [])
    case .journal: desk.rows = day.entries.map { .entry($0.id) }
    case .routines, .goals: desk.rows = []
    }
    if let selected = desk.selected, !desk.rows.contains(selected) { desk.selected = nil }
  }

  private func bring(_ row: DeskModel.Row, with scroller: ScrollViewProxy) async {
    try? await Task.sleep(for: .milliseconds(reduceMotion ? 20 : 310))
    guard let frame = desk.frames[row] else { return withAnimation(calm(SerenityLook.Motion.ease(0.35))) { scroller.scrollTo(row) } }
    let isTall = frame.height > height - 220
    if frame.maxY > height - 70 || frame.minY < 80 {
      withAnimation(calm(SerenityLook.Motion.ease(0.35))) { scroller.scrollTo(row, anchor: isTall || frame.minY < 80 ? UnitPoint(x: 0.5, y: 130 / max(height, 1)) : UnitPoint(x: 0.5, y: 1 - 76 / max(height, 1))) }
    }
  }

  private func turn(to tab: DeskModel.Tab) { withAnimation(calm(SerenityLook.Motion.ease(0.38))) { desk.turn(to: tab) } }

  private var addBox: some View {
    DeskAddBox(add: desk.add)
      .padding(EdgeInsets(top: 20, leading: DeskPage.edge, bottom: 8, trailing: DeskPage.edge))
      .background(alignment: .top) {
        VStack(spacing: 0) {
          DeskLook.panel
          LinearGradient(colors: [DeskLook.panel, DeskLook.panel.opacity(0)], startPoint: .top, endPoint: .bottom).frame(height: 6)
        }
      }
  }

  @ViewBuilder
  private var dragged: some View {
    if let drag = desk.drag {
      Text(verbatim: drag.title).look(DeskText.style(14, .medium)).foregroundStyle(DeskLook.panel).lineLimit(1)
        .padding(.horizontal, 12).frame(height: 32).frame(maxWidth: 340, alignment: .leading).fixedSize(horizontal: true, vertical: false)
        .background(DeskLook.ink, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .offset(x: drag.place.x + 12, y: drag.place.y + 10)
        .allowsHitTesting(false)
    }
  }

  private func tiles(_ day: DeskDay) -> [DeskTile] {
    let goals = day.goals, routines = day.routines
    return [
      DeskTile(id: "todo", name: "To do", number: "\(day.flow.stops.count)", unit: day.done.isEmpty ? "left" : "\(day.done.count) done"),
      DeskTile(id: "journal", name: "Journal", number: "\(appState.journalEntries.count)", unit: appState.journalEntries.count == 1 ? "entry" : "entries"),
      DeskTile(id: "routines", name: "Routines", number: "\(routines.filter { $0.today == .done }.count)", unit: routines.isEmpty ? "due today" : "of \(routines.count)"),
      DeskTile(id: "goals", name: "Goals", number: "\(goals.filter { !DeskDay.isBehind($0) }.count)", unit: goals.isEmpty ? "under way" : "of \(goals.count) on pace"),
    ]
  }

  @ViewBuilder
  private func list(_ day: DeskDay) -> some View {
    switch desk.tab {
    case .todo: todo(day)
    case .journal: journal(day)
    case .routines: routines(day)
    case .goals: goals(day)
    }
  }

  // MARK: To do

  @ViewBuilder
  private func todo(_ day: DeskDay) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      DeskDrafts()
      if day.flow.stops.isEmpty { DeskNothing(text: day.done.isEmpty ? "Nothing is on today yet." : "Everything is done. The rest of the day is yours.") }
      let next = day.nextID
      ForEach(day.flow.stops) { stop in
        Group {
          switch day.row(stop) {
          case .task(let id):
            if let task = appState.task(id) {
              DeskTaskRow(task: task, isNext: stop.id == next, bookedHour: stop.entry.kind == .focus ? stop.start : nil, canOrder: !stop.isFixed)
            }
          case .workout(let id): DeskWorkoutRow(stop: stop, routineID: id)
          case .block(let id): DeskBlockRow(stop: stop, blockID: id)
          case .entry: EmptyView()
          }
        }
        .id(day.row(stop))
        .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: desk.landed == day.row(stop) ? -70 : -8)), removal: .opacity))
      }
      if !day.tomorrow.isEmpty {
        fold(.tomorrow, "Tomorrow", day.tomorrow.count)
        if desk.folds.contains(.tomorrow) { ForEach(day.tomorrow) { task in DeskTaskRow(task: task, place: .later).id(DeskModel.Row.task(task.id)).transition(.opacity) } }
      }
      if !day.done.isEmpty {
        fold(.done, "Done today", day.done.count).padding(.top, day.tomorrow.isEmpty || desk.folds.contains(.tomorrow) ? 0 : -16)
        if desk.folds.contains(.done) { ForEach(day.done) { task in DeskTaskRow(task: task, place: .done).id(DeskModel.Row.task(task.id)).transition(.opacity) } }
      }
    }
  }

  private func fold(_ fold: DeskModel.Fold, _ name: String, _ count: Int) -> some View {
    let isOpen = desk.folds.contains(fold)
    return Button {
      if isOpen { desk.folds.remove(fold) } else { desk.folds.insert(fold) }
    } label: {
      HStack(spacing: 8) {
        Text(name)
        Text("\(count)").foregroundStyle(DeskLook.dim)
        SerenityIconView(.down, size: 16).rotationEffect(.degrees(isOpen ? 0 : -90))
      }
    }
    .buttonStyle(DeskFoldStyle())
    .padding(.top, 18)
    .accessibilityLabel("\(name), \(count)")
    .accessibilityValue(isOpen ? "Open" : "Closed")
  }

  // MARK: Journal, routines, goals

  private func journal(_ day: DeskDay) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      if day.entries.isEmpty { DeskNothing(text: "What you write shows here.") }
      ForEach(day.entries) { entry in DeskEntryRow(entry: entry).id(DeskModel.Row.entry(entry.id)).transition(.opacity.combined(with: .offset(y: -8))) }
      if !day.entries.isEmpty { Button("The whole journal") { appState.setSection(.journal) }.buttonStyle(DeskFoldStyle()).padding(.top, 18) }
    }
    .animation(calm(SerenityLook.Motion.ease(0.42)), value: day.entries.map(\.id))
  }

  private func routines(_ day: DeskDay) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      if day.routines.isEmpty { DeskNothing(text: "No routine is due today.") }
      ForEach(day.routines) { summary in DeskRoutineRow(summary: summary, now: day.now) }
      Button("All routines") { appState.setSection(.routines) }.buttonStyle(DeskFoldStyle()).padding(.top, 18)
    }
    .padding(.top, 16)
  }

  private func goals(_ day: DeskDay) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      if day.goals.isEmpty { DeskNothing(text: "No goal is under way.") }
      ForEach(day.goals) { report in DeskGoalRow(report: report) }
      Button("All goals") { appState.setSection(.goals) }.buttonStyle(DeskFoldStyle()).padding(.top, 18)
    }
    .padding(.top, 16)
  }
}

struct DeskNothing: View {
  let text: String
  var body: some View { Text(text).look(DeskText.field).foregroundStyle(DeskLook.mid).padding(EdgeInsets(top: 28, leading: 14, bottom: 28, trailing: 14)) }
}

struct DeskFoldStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View { Shape(configuration: configuration) }

  private struct Shape: View {
    let configuration: Configuration
    @State private var isOver = false
    var body: some View {
      configuration.label.look(DeskText.nav).foregroundStyle(isOver ? DeskLook.ink : DeskLook.mid)
        .padding(.horizontal, 14).frame(height: 32).contentShape(Rectangle()).deskHover($isOver)
    }
  }
}

/// The clock of the page. Pictures and tests set it, nothing else does.
enum DeskNow {
#if DEBUG
  static var pretended: Date?
  static func date(_ real: Date) -> Date { pretended ?? real }
#else
  static func date(_ real: Date) -> Date { real }
#endif
}

/// Everything Today shows, worked out once for each drawing of the page.
@MainActor
struct DeskDay {
  let now: Date
  let flow: DayFlow
  let tomorrow: [TaskEntity]
  let done: [TaskEntity]
  let entries: [JournalEntryEntity]
  let routines: [RoutineSummary]
  let goals: [GoalReport]
  /// What is under way, or the first thing that is yours to begin.
  let nextID: String?
  private let taskIDs: Set<String>

  init(_ appState: AppState, now: Date) {
    let calendar = Calendar.current, summaries = appState.routineSummaries(now: now)
    self.now = now
    flow = DayFlow.make(DayShape.make(
      tasks: appState.tasks, focusBlocks: appState.focusBlocks, routines: summaries, topThree: Set(appState.topThreeTasks(on: now).map(\.id)),
      order: appState.todayOrder, hours: appState.dayHours, now: now
    ))
    tomorrow = appState.tasks.filter { task in !task.completed && !Snooze.isSnoozed(task.tags) && task.dueDate.map { calendar.isDate($0, inSameDayAs: Snooze.tomorrow(after: now)) } ?? false }
      .sorted { a, b in
        // Set times first, in order, then the rest.
        let left = a.dueDate.map { DeskClock.isTimed($0) } ?? false, right = b.dueDate.map { DeskClock.isTimed($0) } ?? false
        return left != right ? left : (a.dueDate ?? now, a.createdAt) < (b.dueDate ?? now, b.createdAt)
      }
    done = appState.tasks.filter { task in
      if task.completed { return task.completedAt.map { calendar.isDate($0, inSameDayAs: now) } ?? false }
      // A meeting is behind you once it is over.
      return WeeklyRecap.isCalendarEvent(task) && task.dueDate.map { calendar.isDate($0, inSameDayAs: now) && DeskClock.isTimed($0) } ?? false && (TaskLength.interval(of: task)?.end ?? now) <= now
    }
    .sorted { ($0.completedAt ?? $0.dueDate ?? now) < ($1.completedAt ?? $1.dueDate ?? now) }
    entries = Array(appState.journalEntries.sorted { ($0.date, $0.createdAt) > ($1.date, $1.createdAt) }.prefix(6))
    routines = summaries.filter { $0.isScheduledToday || $0.today == .done }
    goals = appState.goalReports(now: now).filter { $0.kind != .area && $0.goal.status == .active && !$0.isPaused }
    taskIDs = Set(appState.tasks.map(\.id))
    let running = appState.activeFocusBlock?.id, stops = flow.stops
    nextID = stops.contains { $0.id == running } ? running : flow.next?.id
  }

  static func isBehind(_ report: GoalReport) -> Bool {
    if case .behind = report.pace { return true }
    return report.needsSetup
  }

  /// A booked block for a task is met as the task itself.
  func row(_ stop: DayFlow.Stop) -> DeskModel.Row {
    switch stop.entry.kind {
    case .task, .meeting: return .task(stop.id)
    case .workout: return .workout(stop.id)
    case .focus: return stop.entry.taskID.flatMap { taskIDs.contains($0) ? .task($0) : nil } ?? .block(stop.id)
    }
  }
}

// MARK: - The head of the page

private struct DeskTodayHead: View {
  let day: DeskDay
  @ObservedObject var hot: DeskHot
  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var desk: DeskModel

  var body: some View {
    let flow = day.flow, block = appState.activeFocusBlock
    let over = hot.id.flatMap { id in flow.stops.first { $0.id == id || $0.entry.taskID == id } }
    VStack(alignment: .leading, spacing: 0) {
      if let block {
        TimelineView(.periodic(from: .now, by: 1)) { context in
          DeskHeader(title: block.title, line: block.status == .paused ? "Focus, paused" : "Focus", figureLine: "", figure: clock(block, context.date)) {
            DeskFocusControls(block: block)
          }
        }
      } else {
        let figure = words(flow.figure)
        DeskHeader(title: "Today", line: over.flatMap(place) ?? DeskClock.long(day.now), figureLine: figure.0, figure: figure.1) { EmptyView() }
      }
      DeskStrip(day: day, hot: hot).padding(.top, 24)
    }
  }

  /// Minutes and seconds left, "+" once it runs over; counting up when no length was set.
  private func clock(_ block: FocusBlockEntity, _ now: Date) -> String {
    let left = block.isOpenEnded ? block.activeSeconds(at: now) : FocusBlockTiming.remainingSeconds(for: block, now: now), seconds = Int(abs(left))
    return (left < 0 ? "+" : "") + String(format: "%d:%02d", seconds / 60, seconds % 60)
  }

  private func place(_ stop: DayFlow.Stop) -> String? {
    guard let start = stop.start, let end = stop.end else { return "\(stop.entry.title), all day" }
    return stop.entry.isRoughly ? "\(stop.entry.title), some time around here" : "\(stop.entry.title), \(DeskClock.short(start)) to \(DeskClock.short(end))"
  }

  private func words(_ figure: DayFlow.Figure) -> (String, String) {
    switch figure {
    case .finishedBy(let hour): ("Finished by", DeskClock.short(hour))
    case .until(let title, let hour): ("\(title.count > 28 ? String(title.prefix(27)) + "…" : title) until", DeskClock.short(hour))
    case .freeUntil(let hour): ("Free until", DeskClock.short(hour))
    case .left(let minutes): ("Hours still to do", GoalReport.format((minutes / 30).rounded() / 2))
    case .waiting(let count): ("Past its time", "\(count)")
    case .allDone: (day.done.isEmpty ? "Nothing on today" : "All done", DeskClock.short(day.flow.now))
    }
  }
}

/// The day from now on: each thing as wide as it is long.
private struct DeskStrip: View {
  let day: DeskDay
  @ObservedObject var hot: DeskHot
  @EnvironmentObject private var desk: DeskModel
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var hasRisen = false

  var body: some View {
    let flow = day.flow, span = flow.span, length = span.upperBound - span.lowerBound, next = day.nextID
    let timed = flow.stops.filter { ($0.end ?? 0) > span.lowerBound }
    let lit = hot.id ?? open
    let isAnyLit = lit.map { id in timed.contains { $0.id == id || $0.entry.taskID == id } } ?? false
    VStack(alignment: .leading, spacing: 6) {
      GeometryReader { space in
        let point = space.size.width / length
        ZStack(alignment: .topLeading) {
          DeskLook.raised
          ForEach(Array(timed.enumerated()), id: \.element.id) { i, stop in
            let from = max(stop.start ?? 0, span.lowerBound), to = min(stop.end ?? 0, span.upperBound), width = max((to - from) * point, 2)
            let isLit = lit == stop.id || (lit != nil && lit == stop.entry.taskID)
            block(stop, isNext: stop.id == next, width: width)
              .opacity(isAnyLit && !isLit ? 0.4 : 1)
              .scaleEffect(y: hasRisen || reduceMotion ? 1 : 0, anchor: .bottom)
              .animation(SerenityLook.Motion.ease(0.62).delay(0.12 + Double(min(i, 20)) * 0.032), value: hasRisen)
              .offset(x: (from - span.lowerBound) * point)
              .transition(.scale(scale: 0.01, anchor: .bottom).combined(with: .opacity))
          }
        }
        .animation(SerenityLook.Motion.calm(SerenityLook.Motion.ease(0.52), reduceMotion), value: timed)
      }
      .frame(height: 36)
      .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
      GeometryReader { space in
        Text("Now").frame(height: 18)
        ForEach(flow.marks, id: \.self) { hour in
          Text(DeskClock.mark(hour)).fixedSize().frame(width: 0, height: 18).offset(x: (Double(hour) - span.lowerBound) / length * space.size.width)
        }
      }
      .look(DeskText.small)
      .foregroundStyle(DeskLook.dim)
      .frame(height: 18)
      .accessibilityHidden(true)
    }
    .animation(.easeOut(duration: 0.18), value: lit)
    .onAppear { hasRisen = true }
  }

  private var open: String? { if case .task(let id) = desk.open { id } else { nil } }

  private func block(_ stop: DayFlow.Stop, isNext: Bool, width: CGFloat) -> some View {
    let isSmall = stop.entry.minutes <= 10
    let ink = isNext ? DeskLook.accent : DeskLook.ink.opacity(stop.isFixed ? 0.4 : 0.21)
    return Button { desk.show(day.row(stop)) } label: {
      RoundedRectangle(cornerRadius: isSmall ? 0 : 4, style: .continuous).fill(ink)
        .overlay(alignment: .leading) {
          // The whole name, or enough of it to be worth reading, or nothing.
          let name = Text(verbatim: stop.entry.title).look(DeskText.style(12.5, .medium)).lineLimit(1)
          ViewThatFits(in: .horizontal) {
            name.fixedSize().padding(.horizontal, 11)
            name.fixedSize().padding(.horizontal, 5)
            if width > 88 { name.padding(.horizontal, 11) } else { Color.clear.frame(width: 1, height: 1) }
          }
          .foregroundStyle(isNext ? Color(red: 0.11, green: 0.051, blue: 0.024) : DeskLook.ink)
        }
        .padding(.trailing, isSmall ? 1 : 1.5)
        .frame(width: width, height: 36)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .onHover { hot.over(stop.id, $0) }
    .accessibilityLabel("\(stop.entry.title), \(DeskClock.full(stop.start ?? 0)), \(DeskClock.length(stop.entry.minutes))")
  }
}

/// Pause, stop and done, with the rest behind the dots.
private struct DeskFocusControls: View {
  let block: FocusBlockEntity
  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var desk: DeskModel
  @State private var linksTo = false
  @State private var edits = false

  var body: some View {
    let isPaused = block.status == .paused, task = block.taskId.flatMap(appState.task)
    HStack(spacing: 4) {
      Button(isPaused ? "Resume" : "Pause") { Task { if isPaused { await appState.resumeFocusBlock(id: block.id) } else { await appState.pauseFocusBlock(id: block.id) } } }
        .buttonStyle(DeskQuietStyle(height: 32, padding: 13, text: DeskText.body))
      Button("Stop", action: stop).buttonStyle(DeskQuietStyle(height: 32, padding: 13, text: DeskText.body))
      ZStack {
        DeskIconButton(icon: .more, label: "More about this focus", hint: "More") {
          desk.menu = desk.menu?.id == "focus" ? nil : DeskMenu(id: "focus", content: AnyView(menu))
        }
      }
      .anchorPreference(key: DeskMenuKey.self, value: .bounds) { desk.menu?.id == "focus" ? $0 : nil }
      if let task, !task.completed {
        Button("Done") { desk.tick(task.id, in: appState) }.buttonStyle(DeskQuietStyle(look: .strong, height: 32, padding: 13, text: DeskText.body))
      }
    }
    .fixedSize()
    .sheet(isPresented: $linksTo) { FocusLinkSheet(blockID: block.id).environmentObject(appState) }
    .sheet(isPresented: $edits) { FocusEditSheet(blockID: block.id).environmentObject(appState) }
  }

  private var menu: some View {
    func row(_ title: String, _ run: @escaping () -> Void) -> DeskMenuRow { DeskMenuRow(title: title) { desk.menu = nil; run() } }
    return VStack(spacing: 0) {
      if !block.isOpenEnded {
        row("5 minutes more") { Task { await appState.extendFocusBlock(id: block.id, byMinutes: 5) } }
        row("5 minutes less") { Task { await appState.extendFocusBlock(id: block.id, byMinutes: -5) } }
      }
      row("Link to a task or entry") { linksTo = true }
      row("Rename or change") { edits = true }
      row("Delete this session") { Task { await appState.deleteFocusBlock(id: block.id) } }
    }
  }

  private func stop() {
    let minutes = max(block.activeSeconds(at: Date()) / 60, 1), title = block.title
    Task {
      await appState.finishFocusBlock(id: block.id)
      appState.showToast("\(DeskClock.length(minutes)) on \(title)")
    }
  }
}
