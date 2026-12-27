#if os(iOS)
import SwiftUI

/// Everything you have, by its words. A result opens the thing itself.
struct PhoneSearchPage: View {
  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var pages: PhonePages
  @EnvironmentObject private var sheets: PhoneSheets
  @State private var typed = ""
  @State private var shown: [Group] = []
  @State private var opened: Set<String> = []
  @FocusState private var isTyping: Bool

  private struct Found: Identifiable {
    let id: String
    let title: String
    var note = ""
    let open: () -> Void
  }

  private struct Group: Identifiable {
    let id: String
    let found: [Found]
  }

  private var words: [String] { typed.split(whereSeparator: \.isWhitespace).map(String.init) }

  var body: some View {
    let groups = words.isEmpty ? [Group(id: "Go to", found: places)] : shown
    PhonePageBody(title: "Search") {
      HStack(spacing: 10) {
        SerenityIconView(.find).foregroundStyle(PhoneLook.dim)
        PhoneField(prompt: "Tasks, routines, goals, journal", text: $typed, style: SerenityLook.TextStyle(size: 18))
          .focused($isTyping)
          .submitLabel(.search)
          .autocorrectionDisabled()
        if !typed.isEmpty {
          Button { typed = "" } label: { SerenityIconView(.close, size: 18).foregroundStyle(PhoneLook.dim).frame(width: 36, height: 44).contentShape(Rectangle()) }
            .buttonStyle(.plain)
            .padding(.trailing, -10)
            .accessibilityLabel("Clear")
        }
      }
      .padding(.horizontal, 18)
      .frame(minHeight: 54)
      .background { PhonePillGround() }
      ForEach(groups) { group in
        PhoneHeading(group.id).padding(.horizontal, -8)
        let isAll = opened.contains(group.id)
        ForEach(isAll ? group.found : Array(group.found.prefix(6))) { row($0) }
        if group.found.count > 6, !isAll {
          Button("\(group.found.count - 6) more") { opened.insert(group.id) }
            .buttonStyle(.plain).look(PhoneText.note).foregroundStyle(PhoneLook.dim).frame(maxWidth: .infinity, minHeight: 48, alignment: .leading).contentShape(Rectangle())
        }
      }
      if groups.isEmpty {
        PhoneNothing("Nothing called “\(typed.trimmingCharacters(in: .whitespaces))”.")
        Button("Add it as a task", action: add).buttonStyle(PhoneGoStyle(wide: true))
      }
    }
    .onChange(of: typed) {
      shown = find()
      opened = []
    }
    .task {
      // After the page has come in, so the keyboard does not hold it up.
      try? await Task.sleep(for: .milliseconds(420))
      isTyping = true
    }
  }

  private func row(_ found: Found) -> some View {
    Button {
      isTyping = false
      found.open()
    } label: {
      HStack(spacing: 14) {
        Text(found.title).look(PhoneText.body).foregroundStyle(PhoneLook.ink).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
        Text(found.note).look(PhoneText.detail).foregroundStyle(PhoneLook.dim).lineLimit(1).layoutPriority(1)
      }
      .frame(minHeight: 52)
      .overlay(alignment: .bottom) { PhoneLook.hairline.frame(height: 1) }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(.isButton)
  }

  // MARK: Where a result goes

  private func plan(_ request: PhonePlanRequest) {
    pages.closeAll()
    pages.plan = request
    appState.setSection(.actionHub)
  }

  private var places: [Found] {
    [
      Found(id: "tomorrow", title: "Tomorrow") { plan(PhonePlanRequest(day: 1)) },
      Found(id: "loose", title: "No day yet") { plan(PhonePlanRequest(face: .loose)) },
      Found(id: "projects", title: "Projects") { plan(PhonePlanRequest(face: .projects)) },
    ] + [PhonePages.Page.goals, .standup, .review, .settings].map { page in Found(id: page.title, title: page.title) { pages.open(page) } }
  }

  /// What can be done from here, found by its name or by what people call it.
  private var doings: [(found: Found, also: String)] {
    [
      (Found(id: "do-focus", title: "Start a focus") { sheets.open(.focus(.starting(appState))) }, "timer session"),
      (Found(id: "do-hours", title: "Today, hour by hour") { pages.open(.hours) }, "plan my day calendar"),
      (Found(id: "do-three", title: "Today's top three") { sheets.open(.topThree(appState.topThreeTasks().map(\.id))) }, "pick"),
      (Found(id: "do-close", title: "Close the day") { sheets.open(.closeDay(PhoneClosing())) }, "shutdown evening end"),
      (Found(id: "do-sort", title: "Give tasks a day, one at a time") { sheets.open(.triage) }, "sort inbox"),
      (Found(id: "do-help", title: "Help") { pages.open(.help) }, "how question"),
    ]
  }

  private func open(_ task: TaskEntity) {
    let calendar = Calendar.current, today = calendar.startOfDay(for: Date())
    guard !task.completed else { return sheets.open(.task(TaskDraft(task: task))) }
    // Hidden for now, so it is on no list.
    if Snooze.isSnoozed(task.tags) { return sheets.open(.task(TaskDraft(task: task))) }
    guard let due = task.dueDate else { return plan(PhonePlanRequest(face: .loose, taskID: task.id, isSomeday: task.tags.contains(AppState.somedayTag))) }
    let days = calendar.dateComponents([.day], from: today, to: calendar.startOfDay(for: due)).day ?? 0
    plan(PhonePlanRequest(face: days < PlanShape.count ? .day : .coming, day: days < PlanShape.count ? max(days, 0) : 0, taskID: task.id))
  }

  private func add() {
    let (rest, minutes) = TaskLength.read(typed.trimmingCharacters(in: .whitespaces)), read = QuickCaptureDateParser.parse(rest)
    let id = UUID().uuidString, due = read.dueDate ?? Calendar.current.startOfDay(for: Date())
    pages.closeAll()
    Task {
      await appState.undoable("Added, \(PhoneClock.day(due).lowercased())", [.task(id)]) {
        _ = await appState.createTask(title: read.title, priority: .medium, dueDate: due, tags: TaskLength.tags([], minutes: minutes), subtaskTitles: [], id: id)
      }
    }
  }

  // MARK: Finding

  private func find() -> [Group] {
    let words = words
    guard !words.isEmpty else { return [] }
    func hits(_ parts: [String?]) -> Bool {
      let text = parts.compactMap { $0 }.joined(separator: " ")
      return words.allSatisfy { text.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }
    let names = Dictionary(appState.projects.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
    // What is still open first, and by its name before what only mentions it.
    let tasks = appState.tasks
      .filter { task in hits([task.title, task.description, task.projectId.flatMap { names[$0] }] + task.subtasks.map(\.title) + task.tags.filter { !TaskDraft.isOwnTag($0) }) }
      .sorted { (hits([$0.title]) ? 0 : 1, $0.completed ? 1 : 0, $1.updatedAt) < (hits([$1.title]) ? 0 : 1, $1.completed ? 1 : 0, $0.updatedAt) }
      .map { task in Found(id: task.id, title: task.title, note: task.completed ? "Done" : task.dueDate.map { PhoneClock.day($0) } ?? (task.tags.contains(AppState.somedayTag) ? "Someday" : "No day yet")) { open(task) } }
    let routines = appState.routines.filter { hits([$0.title, $0.whenText] + ($0.plan?.sessions.flatMap { [$0.name] + $0.exercises.map(\.name) } ?? [])) }.map { routine in
      Found(id: routine.id, title: routine.title, note: routine.archived ? "Archived" : routine.whenText) {
        guard !routine.isWorkout || routine.archived else {
          pages.closeAll()
          appState.focusedRoutineID = routine.id
          return appState.setSection(.routines)
        }
        sheets.open(.routine(RoutineDraft(routine)))
      }
    }
    let goals = appState.goalReports().filter { hits([$0.goal.title, $0.goal.description]) }.map { report in
      Found(id: report.id, title: report.goal.title, note: report.statusLabel) {
        appState.focusedGoalID = report.id
        pages.open(.goals)
      }
    }
    let journal = appState.journalEntries.filter { hits([$0.ownTitle, $0.content] + $0.tags) }.sorted { $0.date > $1.date }.map { entry in
      Found(id: entry.id, title: [entry.ownTitle, entry.content.replacingOccurrences(of: "\n", with: " ")].compactMap { $0 }.joined(separator: ". "), note: PhoneClock.day(entry.date)) { sheets.open(.write(JournalDraft(entry))) }
    }
    let projects = appState.projects.filter { hits([$0.name, $0.description]) }.map { project in
      Found(id: project.id, title: project.name, note: project.archived ? "Archived" : "") { plan(PhonePlanRequest(face: .projects, project: project.id)) }
    }
    let doing = doings.filter { hits([$0.found.title, $0.also]) }.map(\.found) + places.filter { hits([$0.title]) }
    return [Group(id: "Tasks", found: tasks), Group(id: "Routines", found: routines), Group(id: "Goals", found: goals), Group(id: "Journal", found: journal), Group(id: "Projects", found: projects), Group(id: "Go to", found: doing)].filter { !$0.found.isEmpty }
  }
}
#endif
