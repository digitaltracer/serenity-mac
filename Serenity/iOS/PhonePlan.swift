#if os(iOS)
import SwiftUI

/// The week as seven hills. A tile says which list is below: the chosen day, what comes up, what has no day, or projects.
struct PhonePlanView: View {
  enum Face: String, CaseIterable { case day, coming, loose, projects }

  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var sheets: PhoneSheets
  @EnvironmentObject private var pages: PhonePages
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.phoneTabIsShown) private var isShown
  @StateObject private var list = PhoneListModel()
  @State private var day = 0
  @State private var face = Face.day
  @State private var direction: CGFloat = 1
  @State private var openProject: String?
  @State private var showsSomeday = false
  @State private var showsDone = false
  @State private var session: PhoneSession?

  private struct PhoneSession: Identifiable { let id: String }

  private func moving(_ animation: Animation) -> Animation? { SerenityLook.Motion.calm(animation, reduceMotion) }

  var body: some View {
    TimelineView(.everyMinute) { _ in page(Date()) }
      .phoneWorkoutLauncher($list.workout)
      .sheet(item: $session) { FocusEditSheet(blockID: $0.id).environmentObject(appState) }
      .onChange(of: isShown) { _, shown in
        guard !shown else { return }
        list.openID = nil
        day = 0
        face = .day
      }
      .onChange(of: pages.plan, initial: true) { _, request in if let request { show(request) } }
  }

  private func page(_ now: Date) -> some View {
    let shape = PlanShape.make(
      tasks: appState.tasks,
      focusBlocks: appState.focusBlocks,
      routines: appState.routineSummaries(now: now),
      topThree: Set(appState.topThreeTasks(on: now).map(\.id)),
      order: appState.todayOrder,
      hours: appState.dayHours,
      now: now
    )
    let chosen = shape.days[day], u = PlanShape.u(day: day)
    return PhoneLandPage(
      now: now,
      line: line(chosen),
      labels: shape.days.map { PhoneHillLabels.Label(u: PlanShape.u(day: $0.offset), text: $0.offset == 0 ? "Today" : PhoneClock.shortDay($0.date)) },
      pose: .place(u, warm: (u - 0.072)...(u + 0.072)),
      hill: shape.hill,
      hillKey: shape.days.map(\.minutes),
      list: list,
      touch: { place in if let place { choose(day: PlanShape.day(at: place)) } }
    ) {
      PhoneCounted(value: chosen.minutes) { LandscapeFigure(minutes: $0) }
    } content: { _ in
      VStack(alignment: .leading, spacing: 14) {
        PhoneTiles(tiles: tiles(shape, now: now), selected: face.rawValue) { choose(Face(rawValue: $0) ?? .day) }
        PhoneFaces(face: AnyHashable([face.rawValue, face == .day ? "\(day)" : ""]), direction: direction) {
          switch face {
          case .day: dayList(shape.days[day], now: now)
          case .coming: coming(now)
          case .loose: loose(now)
          case .projects: projects(now)
          }
        }
      }
    }
  }

  private func line(_ day: PlanShape.Day) -> String {
    let name = day.offset == 0 ? "Today" : day.offset == 1 ? "Tomorrow" : day.date.formatted(.dateTime.weekday(.wide))
    if day.entries.isEmpty { return day.offset == 0 && !day.done.isEmpty ? "Everything for today is done" : "\(name) is free" }
    let start = day.offset > 0 ? day.start.map { ", from \(PhoneClock.text(hour: $0))" } ?? "" : ""
    return "planned for " + (day.offset == 0 ? "the rest of today" : day.offset == 1 ? "tomorrow" : name) + start
  }

  private func tiles(_ shape: PlanShape, now: Date) -> [PhoneTile] {
    let chosen = shape.days[day]
    return [
      PhoneTile(id: Face.day.rawValue, number: "\(chosen.entries.filter { !list.leaving.contains($0.id) }.count)", name: chosen.offset == 0 ? "Today" : chosen.offset == 1 ? "Tomorrow" : PhoneClock.shortDay(chosen.date)),
      PhoneTile(id: Face.coming.rawValue, number: "\(PhoneTaskList.upcoming.tasks(from: appState.tasks, now: now).count)", name: "Coming up"),
      PhoneTile(id: Face.loose.rawValue, number: "\(appState.inboxTasks.count)", name: "No day yet"),
      PhoneTile(id: Face.projects.rawValue, number: "\(appState.projects.filter { !$0.archived }.count)", name: "Projects"),
    ]
  }

  private func choose(_ next: Face) {
    turn(to: next, right: (Face.allCases.firstIndex(of: next) ?? 0) > (Face.allCases.firstIndex(of: face) ?? 0))
  }

  private func choose(day next: Int) {
    guard next != day || face != .day else { return }
    PhoneHaptics.selection()
    turn(to: .day, right: next > day) { day = next }
    list.top += 1
  }

  private func turn(to next: Face, right: Bool, _ change: () -> Void = {}) {
    direction = reduceMotion ? 0 : right ? 1 : -1
    withAnimation(moving(SerenityLook.Motion.swapIn)) {
      list.openID = nil
      face = next
      change()
    }
  }

  /// Search and links open a day, a list or a project here.
  private func show(_ request: PhonePlanRequest) {
    pages.plan = nil
    openProject = request.project
    if request.isSomeday { showsSomeday = true }
    turn(to: request.face, right: true) { day = request.day }
    guard let id = request.taskID else { return }
    Task {
      try? await Task.sleep(for: .milliseconds(420))
      list.toggle(id)
    }
  }

  // MARK: The lists

  private func rows(_ entries: [DayShape.Entry], now: Date, note: PhoneEntryRow.Note = .project, next: String? = nil) -> some View {
    let shown = entries.filter { !list.leaving.contains($0.id) }
    let byID = Dictionary(appState.tasks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    return ForEach(Array(shown.enumerated()), id: \.element.id) { i, entry in
      PhoneEntryRow(list: list, entry: entry, task: byID[entry.kind == .focus ? entry.taskID ?? "" : entry.id], now: now, note: note, isNext: entry.id == next, isFirst: i == 0, isLast: i == shown.count - 1)
    }
  }

  private func dayList(_ day: PlanShape.Day, now: Date) -> some View {
    let next = day.offset > 0 || appState.activeFocusBlock != nil ? nil : day.entries.first { $0.kind == .task && $0.hour == nil && !$0.isLate }?.id
    return VStack(alignment: .leading, spacing: 0) {
      rows(day.entries, now: now, next: next)
      if day.entries.isEmpty {
        PhoneNothing(day.offset > 0 ? "Nothing planned.\nKeep it that way, or say what you want to do." : day.done.isEmpty ? "Nothing is on today.\nThe day is yours." : "Everything is done.\nThe rest of the day is yours.")
      }
      if !day.done.isEmpty {
        PhoneHeading("Done")
        ForEach(day.done) { entry in PhoneDoneRow(title: entry.title) { reopen(entry) } }
      }
    }
    .animation(moving(SerenityLook.Motion.row), value: day.entries.map(\.id))
  }

  private func reopen(_ entry: DayShape.Entry) {
    switch entry.kind {
    case .focus: session = PhoneSession(id: entry.id)
    case .workout: Task { await appState.undoable("\(entry.title) is back", [.routine(entry.id)]) { await appState.toggleRoutineDone(id: entry.id) } }
    case .task, .meeting: Task { await appState.undoable("\(entry.title) is back", [.task(entry.id)]) { await appState.toggleTaskCompletion(id: entry.id) } }
    }
  }

  private func coming(_ now: Date) -> some View {
    let groups = PhoneTaskList.groupedByDay(PhoneTaskList.upcoming.tasks(from: appState.tasks, now: now))
    return LazyVStack(alignment: .leading, spacing: 0) {
      ForEach(groups, id: \.day) { group in
        let entries = group.tasks.map { DayShape.Entry(task: $0) }
        PhoneHeading(heading(group.day, now: now), note: PhoneClock.length(entries.reduce(0) { $0 + $1.minutes }))
        rows(entries.sorted { ($0.hour ?? 0, $0.title) < ($1.hour ?? 0, $1.title) }, now: now)
      }
      if groups.isEmpty { PhoneNothing("Nothing has a day after today.") }
    }
    .padding(.top, -16)
  }

  private func heading(_ day: Date, now: Date) -> String {
    let days = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: now), to: day).day ?? 0
    return days == 1 ? "Tomorrow" : days < 7 ? "\(day.formatted(.dateTime.weekday(.wide))) \(Calendar.current.component(.day, from: day))" : PhoneClock.day(day, now: now)
  }

  private func loose(_ now: Date) -> some View {
    let tasks = appState.inboxTasks.sorted { $0.createdAt > $1.createdAt }, someday = PhoneTaskList.someday.tasks(from: appState.tasks, now: now)
    return VStack(alignment: .leading, spacing: 0) {
      if tasks.isEmpty {
        PhoneNothing("Everything has a day.")
      } else {
        Button { sheets.open(.triage) } label: {
          HStack {
            VStack(alignment: .leading, spacing: 1) {
              Text("Give them a day, one at a time").look(PhoneText.row).foregroundStyle(PhoneLook.ink)
              Text("\(PhoneClock.length(tasks.reduce(0) { $0 + TaskLength.minutes(of: $1) })) in all").look(PhoneText.detail).foregroundStyle(PhoneLook.dim)
            }
            Spacer(minLength: 8)
            SerenityIconView(.forward).foregroundStyle(PhoneLook.dim)
          }
          .padding(EdgeInsets(top: 14, leading: 18, bottom: 15, trailing: 14))
          .contentShape(Rectangle())
          .modifier(PhoneOpenCard(isOpen: true))
        }
        .buttonStyle(.plain)
        .padding(.bottom, 12)
        rows(tasks.map { DayShape.Entry(task: $0) }, now: now)
      }
      if !someday.isEmpty {
        fold("Someday", count: someday.count, isOpen: $showsSomeday)
        if showsSomeday { rows(someday.map { DayShape.Entry(task: $0) }, now: now) }
      }
    }
    .animation(moving(SerenityLook.Motion.row), value: tasks.map(\.id))
  }

  private func fold(_ title: String, count: Int, isOpen: Binding<Bool>) -> some View {
    Button { withAnimation(moving(SerenityLook.Motion.row)) { isOpen.wrappedValue.toggle() } } label: {
      HStack(spacing: 4) {
        Text(title).look(PhoneText.note)
        Text("\(count)").look(PhoneText.note).opacity(0.7)
        Spacer(minLength: 0)
        SerenityIconView(.down, size: 18).rotationEffect(.degrees(isOpen.wrappedValue ? 180 : 0))
      }
      .foregroundStyle(PhoneLook.dim)
      .padding(.horizontal, 8)
      .frame(minHeight: 48)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel("\(title), \(count)")
    .accessibilityHint(isOpen.wrappedValue ? "Closes" : "Opens")
  }

  private func projects(_ now: Date) -> some View {
    let all = appState.projects.filter { !$0.archived }
    return VStack(alignment: .leading, spacing: 0) {
      ForEach(all) { project in
        let mine = appState.tasks.filter { $0.projectId == project.id }, open = mine.filter { !$0.completed }, isOpen = openProject == project.id
        VStack(alignment: .leading, spacing: 0) {
          Button {
            PhoneHaptics.selection()
            withAnimation(moving(SerenityLook.Motion.row)) {
              list.openID = nil
              showsDone = false
              openProject = isOpen ? nil : project.id
            }
          } label: {
            HStack(spacing: 14) {
              Circle().fill(SerenityLook.colour(project.color)).frame(width: 11, height: 11)
              VStack(alignment: .leading, spacing: 0) {
                Text(project.name).look(PhoneText.row).foregroundStyle(PhoneLook.ink)
                Text(project.description?.nilIfEmpty ?? "No description").look(PhoneText.detail).foregroundStyle(PhoneLook.dim).lineLimit(isOpen ? 4 : 1)
              }
              .multilineTextAlignment(.leading)
              Spacer(minLength: 8)
              Text(verbatim: "\(open.count)").look(SerenityLook.TextStyle(size: 27, weight: .light, tracking: -0.04, scalesWith: .title, growth: 1.6)).monospacedDigit().foregroundStyle(PhoneLook.ink)
            }
            .padding(EdgeInsets(top: 13, leading: 8, bottom: 15, trailing: 6))
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .accessibilityLabel("\(project.name), \(open.count) open")
          .accessibilityHint(isOpen ? "Closes" : "Opens its tasks")
          if isOpen { projectTasks(open, done: mine.filter(\.completed), now: now).padding(.bottom, 8).transition(.opacity) }
          PhoneLook.hairline.frame(height: 1)
        }
      }
      Button("Add a project") { sheets.open(.project) }
        .buttonStyle(.plain)
        .look(PhoneText.note)
        .foregroundStyle(PhoneLook.dim)
        .padding(.leading, 8)
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
        .contentShape(Rectangle())
    }
  }

  private func projectTasks(_ open: [TaskEntity], done: [TaskEntity], now: Date) -> some View {
    let sorted = open.sorted { ($0.dueDate ?? .distantFuture, $0.title) < ($1.dueDate ?? .distantFuture, $1.title) }
    return VStack(alignment: .leading, spacing: 0) {
      if open.isEmpty { Text("Nothing open.").look(PhoneText.note).foregroundStyle(PhoneLook.dim).padding(14) }
      rows(sorted.map { DayShape.Entry(task: $0, now: now) }, now: now, note: .day)
      if !done.isEmpty {
        fold("Done", count: done.count, isOpen: $showsDone)
        if showsDone {
          ForEach(done.sorted { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) }.prefix(20)) { task in
            PhoneDoneRow(title: task.title) { Task { await appState.undoable("\(task.title) is back", [.task(task.id)]) { await appState.toggleTaskCompletion(id: task.id) } } }
          }
        }
      }
    }
  }
}

/// What Plan should open on: a day, a list, a project, one task.
struct PhonePlanRequest: Equatable {
  var face = PhonePlanView.Face.day
  var day = 0
  var project: String?
  var taskID: String?
  var isSomeday = false
}

extension DayShape.Entry {
  /// A task outside of any one day's list.
  init(task: TaskEntity, now: Date = Date(), calendar: Calendar = .current) {
    let isMeeting = WeeklyRecap.isCalendarEvent(task), timed = task.dueDate.map { NudgePlan.isTimed($0, calendar: calendar) } ?? false
    let parts = task.dueDate.map { calendar.dateComponents([.hour, .minute], from: $0) }
    let isLate = !isMeeting && !task.completed && (task.dueDate.map { $0 < calendar.startOfDay(for: now) } ?? false)
    self.init(id: task.id, title: task.title, kind: isMeeting ? .meeting : .task, hour: timed && !isLate ? Double(parts?.hour ?? 0) + Double(parts?.minute ?? 0) / 60 : nil, minutes: isMeeting && !timed ? 0 : TaskLength.minutes(of: task), isDone: task.completed, isLate: isLate, isAllDay: isMeeting && !timed)
  }
}

extension SerenityLook {
  /// A project's own colour, "#6F8FD8".
  static func colour(_ hex: String) -> Color {
    let value = RGBA(UInt32(hex.trimmingCharacters(in: CharacterSet(charactersIn: "# ")), radix: 16) ?? 0x6F8FD8)
    return Color(red: value.red, green: value.green, blue: value.blue)
  }
}
#endif
