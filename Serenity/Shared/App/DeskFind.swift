import SwiftUI

/// Find anything. A result opens the thing itself.
struct DeskFind: View {
  struct Hit: Identifiable {
    let id: String
    let name: String
    let note: String
    let run: () -> Void
  }

  struct Group: Identifiable {
    let name: String
    let hits: [Hit]
    var id: String { name }
  }

  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var desk: DeskModel
  @State private var text = ""
  @State private var at = 0

  var body: some View {
    let groups = groups(text.trimmingCharacters(in: .whitespacesAndNewlines)), hits = groups.flatMap(\.hits)
    VStack(spacing: 0) {
      HStack(spacing: 12) {
        SerenityIconView(.find, size: 19).foregroundStyle(DeskLook.dim)
        DeskField(id: .find, text: $text, focus: $desk.focus, placeholder: "Find anything", style: DeskText.style(16), lineHeight: 22, maxHeight: 22, key: { key in
          switch key {
          case .up: at = max(at - 1, 0)
          case .down: at = min(at + 1, max(hits.count - 1, 0))
          case .enter: if hits.indices.contains(at) { run(hits[at]) }
          case .escape: shut()
          case .tab: return false
          }
          return true
        })
      }
      .padding(.horizontal, 17)
      .frame(height: 52)
      .overlay(alignment: .bottom) { Rectangle().fill(DeskLook.hairline).frame(height: 1) }
      ScrollViewReader { scroller in
        ScrollView {
          VStack(alignment: .leading, spacing: 0) {
            ForEach(groups) { group in
              Text(group.name).look(DeskText.small).foregroundStyle(DeskLook.dim).padding(EdgeInsets(top: 10, leading: 10, bottom: 4, trailing: 10))
              ForEach(group.hits) { hit in
                Row(hit: hit, isOn: hits.indices.contains(at) && hits[at].id == hit.id) { run(hit) }.id(hit.id)
              }
            }
          }
          .padding(EdgeInsets(top: 5, leading: 7, bottom: 9, trailing: 7))
        }
        .scrollIndicators(.never)
        .onChange(of: at) { _, now in if hits.indices.contains(now) { scroller.scrollTo(hits[now].id) } }
      }
      .fixedSize(horizontal: false, vertical: false)
    }
    .frame(width: 580)
    .frame(maxHeight: 500)
    .fixedSize(horizontal: false, vertical: true)
    .modifier(DeskFloat(radius: 13))
    .onChange(of: text) { _, _ in at = 0 }
    .onAppear {
      text = appState.globalSearchQuery
      desk.focus = .find
    }
    .accessibilityAddTraits(.isModal)
    .accessibilityLabel("Find")
  }

  private struct Row: View {
    let hit: Hit
    let isOn: Bool
    let run: () -> Void
    @State private var isOver = false

    var body: some View {
      Button(action: run) {
        HStack(spacing: 20) {
          Text(verbatim: hit.name).foregroundStyle(DeskLook.ink)
          Spacer(minLength: 0)
          Text(verbatim: hit.note).foregroundStyle(DeskLook.dim).fixedSize()
        }
        .look(DeskText.body)
        .lineLimit(1)
        .padding(.horizontal, 10)
        .frame(height: 34)
        .background(isOn ? DeskLook.selected : isOver ? DeskLook.hover : .clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .deskHover($isOver)
      .accessibilityAddTraits(isOn ? .isSelected : [])
    }
  }

  private func shut() {
    appState.closeGlobalSearch()
    appState.globalSearchQuery = ""
  }

  private func run(_ hit: Hit) {
    shut()
    desk.focus = nil
    hit.run()
  }

  // MARK: What is found

  private func groups(_ typed: String) -> [Group] {
    let words = typed.lowercased().split(separator: " ").map(String.init)
    func has(_ texts: String?...) -> Bool {
      let all = texts.compactMap { $0 }.joined(separator: " ").lowercased()
      return words.allSatisfy { all.contains($0) }
    }
    func project(_ id: String?) -> String { appState.projects.first { $0.id == id }?.name ?? "" }
    var groups: [Group] = []
    func add(_ name: String, _ hits: [Hit]) { if !hits.isEmpty { groups.append(Group(name: name, hits: hits)) } }

    if typed.isEmpty {
      let day = DeskDay(appState, now: DeskNow.date(Date()))
      add("Today", day.flow.stops.prefix(7).map { stop in
        let row = day.row(stop)
        let task: TaskEntity? = if case .task(let id) = row { appState.task(id) } else { nil }
        return Hit(id: "t\(stop.id)", name: stop.entry.title, note: stop.isFixed && !stop.entry.isRoughly ? stop.start.map(DeskClock.short) ?? "All day" : project(task?.projectId)) { show(row) }
      })
    } else {
      let hits = appState.tasks.filter { has($0.title, project($0.projectId), $0.description, AppState.ownWords($0.tags).joined(separator: " "), $0.subtasks.map(\.title).joined(separator: " ")) }
      add("Tasks", hits.sorted { rank($0, words) < rank($1, words) }.prefix(7).map { task in
        Hit(id: "t\(task.id)", name: task.title, note: task.completed ? "Done" : task.dueDate.map { DeskClock.day($0) } ?? "No day yet") { openTask(task) }
      })
      let sessions = appState.routines.filter { !$0.archived && has($0.title, $0.isWorkout ? "workout gym" : nil, appState.deskSessionNames($0)) }.map { routine in
        Hit(id: "r\(routine.id)", name: routine.title, note: routine.isWorkout ? "Workout" : "Routine") { appState.openRoutine(routine.id) }
      }
      let goals = appState.goalReports().filter { has($0.goal.title, $0.unit) }.map { report in
        Hit(id: "g\(report.id)", name: report.goal.title, note: report.statusLabel.prefix(1).uppercased() + report.statusLabel.dropFirst()) { appState.focusedGoalID = report.id; appState.setSection(.goals) }
      }
      add("Routines and goals", sessions + goals)
      add("Journal", appState.journalEntries.filter { has($0.title, $0.content, $0.tags.joined(separator: " ")) }.sorted { $0.date > $1.date }.prefix(4).map { entry in
        Hit(id: "j\(entry.id)", name: [DeskWords.title(of: entry), String(entry.content.prefix(160)).replacingOccurrences(of: "\n", with: " ")].compactMap { $0 }.joined(separator: ". "), note: DeskClock.day(entry.date)) { openEntry(entry) }
      })
      add("Projects", appState.projects.filter { has($0.name, $0.description) }.map { project in
        Hit(id: "p\(project.id)", name: project.name, note: project.archived ? "Archived" : "") { appState.openProject(project) }
      })
    }
    add("Go to", DeskSidebar.places.filter { typed.isEmpty ? $0.section != .home : has($0.name) }.map { place in
      Hit(id: "s\(place.name)", name: place.name, note: "") { appState.setSection(place.section) }
    } + (typed.isEmpty ? [] : [Hit(id: "sConnections", name: "Connections", note: "Google, GitHub, Slack") { appState.setSection(.integrations) }].filter { has($0.name, $0.note, "integrations") }))
    add("Do", doing.filter { !typed.isEmpty && has($0.name) })
    if groups.isEmpty {
      add("Nothing found", [Hit(id: "add", name: "Add “\(typed)” as a task", note: "") {
        desk.go(to: .home, in: appState) {
          desk.add.text = typed
          desk.focus = .add
        }
      }])
    }
    return groups
  }

  /// Things without a place of their own on a page.
  private var doing: [Hit] {
    [
      Hit(id: "dFocus", name: "Start a focus session", note: "") { desk.startsFocus = true },
      Hit(id: "dPlan", name: "Plan my day", note: "") { appState.setSection(.home); desk.turn(to: .todo); desk.showsQuiet = true; appState.planMyDay() },
      Hit(id: "dClose", name: "Close the day", note: "") { appState.isShutdownPresented = true },
      Hit(id: "dSort", name: "Give tasks a day, one at a time", note: "") { appState.isInboxTriagePresented = true },
      Hit(id: "dHelp", name: "Help", note: "⌘/") { appState.openHelpCenter() },
    ]
  }

  /// Open before done, and a match in the name before one in the notes.
  private func rank(_ task: TaskEntity, _ words: [String]) -> Int {
    (task.completed ? 2 : 0) + (words.allSatisfy { task.title.lowercased().contains($0) } ? 0 : 1)
  }

  private func show(_ row: DeskModel.Row) {
    if case .workout(let id) = row { return appState.openRoutine(id) }
    desk.go(to: .home, in: appState) { desk.show(row) }
  }

  private func openTask(_ task: TaskEntity) {
    let calendar = Calendar.current, isMeeting = WeeklyRecap.isCalendarEvent(task)
    let isToday = !Snooze.isSnoozed(task.tags) && task.dueDate.map { calendar.isDateInToday($0) || (!isMeeting && !task.completed && $0 < Date()) } ?? false
    if task.completed ? task.completedAt.map(calendar.isDateInToday) ?? false : isToday {
      if task.completed { desk.folds.insert(.done) }
      return show(.task(task.id))
    }
    if isMeeting {
      if let due = task.dueDate, let away = calendar.dateComponents([.day], from: calendar.startOfDay(for: Date()), to: calendar.startOfDay(for: due)).day { desk.week = Int((Double(away) / 7).rounded(.down)) }
      return desk.go(to: .plan, in: appState) { desk.show(.task(task.id)) }
    }
    desk.showAll()
    if task.completed {
      desk.shelf = .done
      if (task.completedAt ?? task.updatedAt) < calendar.date(byAdding: .day, value: -6, to: calendar.startOfDay(for: Date())) ?? Date() { desk.folds.insert(.earlier) }
    } else if task.tags.contains(AppState.somedayTag) {
      desk.folds.insert(.someday)
    }
    desk.go(to: .actionHub, in: appState) { desk.show(.task(task.id)) }
  }

  private func openEntry(_ entry: JournalEntryEntity) {
    if appState.journalEntries.sorted(by: { ($0.date, $0.createdAt) > ($1.date, $1.createdAt) }).prefix(6).contains(where: { $0.id == entry.id }) {
      desk.go(to: .home, in: appState) {
        desk.tab = .journal
        desk.show(.entry(entry.id))
      }
    } else {
      appState.journalSearchText = entry.title ?? String(entry.content.prefix(40))
      appState.setSection(.journal)
    }
  }
}

extension AppState {
  func deskSessionNames(_ routine: RoutineEntity) -> String? { routine.isWorkout ? routine.plan?.sessions.map(\.name).joined(separator: " ") : nil }
}
