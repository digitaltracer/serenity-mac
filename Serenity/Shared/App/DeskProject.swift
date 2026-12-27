import SwiftUI

/// One project: what is open in it, and on which days its hours fall.
struct DeskProjectPage: View {
  let project: ProjectEntity
  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var desk: DeskModel
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var isOver = false
  @State private var name = ""
  @State private var about = ""

  private func calm(_ animation: Animation) -> Animation? { SerenityLook.Motion.calm(animation, reduceMotion) }

  var body: some View {
    TimelineView(.everyMinute) { context in page(DeskNow.date(context.date)) }
      .onHover { isOver = $0 }
      .onAppear { about = project.description ?? "" }
      .onChange(of: project.description) { _, now in if desk.focus != .projectAbout(project.id) { about = now ?? "" } }
      .onChange(of: desk.focus) { old, now in
        if old == .projectAbout(project.id) { keepAbout() }
        if old == .projectName(project.id), now != old { keepName() }
      }
      .onChange(of: desk.renames, initial: true) { _, id in
        guard id == project.id else { return }
        name = project.name
        desk.focus = .projectName(project.id)
      }
      .onDisappear(perform: keepAbout)
  }

  private func page(_ now: Date) -> some View {
    let shelf = TaskShelf.make(appState.tasks.filter { $0.projectId == project.id }, withMeetings: true, today: DeskDay.order(appState, now: now), now: now)
    let rows = shelf.open + (desk.folds.contains(.someday) ? shelf.someday.tasks : []) + (desk.folds.contains(.finished) ? shelf.recent : []) + (desk.folds.contains(.earlier) ? shelf.earlier : [])
    return DeskListPage(foot: desk.picked.isEmpty ? 60 : 90) {
      VStack(alignment: .leading, spacing: 0) {
        head(shelf)
        aboutLine.padding(.top, 14)
        DeskFortnight(shelf: shelf, now: now).padding(.top, 18)
        ForEach(goals) { report in goal(report).padding(.top, 16) }
      }
    } list: {
      Group {
        DeskTaskGroups(groups: [shelf.late] + shelf.days + [shelf.noDay], namesProject: false)
        if shelf.open.isEmpty { DeskNothing(text: "Nothing open here.") }
        DeskSomeday(group: shelf.someday, namesProject: false)
        fold(.finished, "Done in the last seven days", shelf.recent, .done)
        fold(.earlier, "Done earlier", shelf.earlier, .earlier)
      }
      .padding(.horizontal, DeskPage.rowEdge)
    }
    .overlay(alignment: .bottom) { DeskPickedBar(tasks: rows.filter { desk.picked.contains($0.id) }) }
    .onAppear { ready(rows) }
    .onChange(of: rows.map(\.id)) { _, _ in ready(rows) }
    .animation(calm(SerenityLook.Motion.ease(0.36)), value: rows.map(\.id))
  }

  private func ready(_ rows: [TaskEntity]) {
    desk.add.appState = appState
    desk.add.isJournal = false
    desk.add.about = .init(projectID: project.id)
    desk.loose = []
    desk.rows = rows.map { .task($0.id) }
    desk.picked.formIntersection(rows.map(\.id))
    if let selected = desk.selected, !desk.rows.contains(selected) { desk.selected = nil }
  }

  @ViewBuilder
  private func fold(_ fold: DeskModel.Fold, _ name: String, _ tasks: [TaskEntity], _ place: DeskTaskRow.Place) -> some View {
    if !tasks.isEmpty {
      DeskFoldRow(fold: fold, name: name, count: tasks.count)
      if desk.folds.contains(fold) {
        ForEach(tasks) { task in DeskTaskRow(task: task, place: place, canPick: true, namesProject: false).id(DeskModel.Row.task(task.id)).transition(.opacity) }
      }
    }
  }

  // MARK: The head

  private func head(_ shelf: TaskShelf) -> some View {
    let open = shelf.open.filter { !WeeklyRecap.isCalendarEvent($0) }.count, done = shelf.recent.count
    return DeskHead(figureLine: "Left to do", figure: DeskClock.hours(TaskShelf.minutes(shelf.open), exact: true), unit: "h") {
      HStack(spacing: 6) {
        if desk.renames == project.id {
          DeskField(id: .projectName(project.id), text: $name, focus: $desk.focus, placeholder: "Name of the project", style: DeskText.style(24, .semibold, tracking: -0.028), lineHeight: 30, maxHeight: 30, key: { key in
            guard key == .enter else { return false }
            desk.focus = nil
            return true
          })
          .padding(.horizontal, 9)
          .frame(width: 380, height: 32)
          .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(DeskLook.ink.opacity(0.4), lineWidth: 1).allowsHitTesting(false))
          .padding(.leading, -9)
        } else {
          Text(verbatim: project.name).accessibilityAddTraits(.isHeader)
          DeskDots(id: "project", label: "More about \(project.name)") {
            DeskAct("Rename") { desk.renames = project.id }
            DeskAct(project.archived ? "Bring back" : "Archive") { Task { await appState.deskArchive(project) } }
            DeskAct("Delete project") { Task { await appState.deskDelete(project) } }
          }
        }
      }
    } line: {
      Text(project.archived ? "Archived" : "\(open == 0 ? "Nothing" : "\(open)") to do\(done == 0 ? "" : ", \(done) done in 7 days")")
    } middle: { EmptyView() }
  }

  private func keepName() {
    let typed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard desk.renames == project.id else { return }
    desk.renames = nil
    guard !typed.isEmpty, typed != project.name else { return }
    Task { await appState.deskRename(project, to: typed) }
  }

  private func keepAbout() {
    let typed = about.trimmingCharacters(in: .whitespacesAndNewlines), state = appState, id = project.id
    guard typed != (project.description ?? "") else { return }
    Task { await state.deskChange(project: id, "Saved what \(project.name) is about") { $0.description = typed.isEmpty ? nil : typed } }
  }

  private var aboutLine: some View {
    HStack(alignment: .top, spacing: 24) {
      DeskField(id: .projectAbout(project.id), text: $about, focus: $desk.focus, placeholder: "What is this project about?", lineHeight: 22, color: DeskLook.mid, key: { key in
        guard key == .enter else { return false }
        desk.focus = nil
        return true
      })
      DeskProjectColours(project: project).padding(.top, 4)
#if os(macOS)
        .opacity(isOver ? 1 : 0)
        .animation(.easeOut(duration: 0.2), value: isOver)
#endif
    }
  }

  // MARK: Its goals

  private var goals: [GoalReport] {
    appState.goalReports(now: DeskNow.date(Date())).filter { $0.goal.config.projectId == project.id && $0.goal.status == .active }
  }

  private func goal(_ report: GoalReport) -> some View {
    Button { desk.openGoal(report.id, in: appState) } label: {
      HStack(spacing: 18) {
        Text(verbatim: report.goal.title).look(DeskText.body).foregroundStyle(DeskLook.ink).lineLimit(1).layoutPriority(1)
        DeskBar(fraction: report.fraction, expected: report.expectedFraction).frame(minWidth: 60)
        Text(verbatim: report.standing).look(DeskText.detail).foregroundStyle(DeskLook.dim).fixedSize()
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityHint("Opens the goal")
  }
}

/// The hours of the next fourteen days, a column for each.
private struct DeskFortnight: View {
  let shelf: TaskShelf
  let now: Date
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var hasRisen = false

  var body: some View {
    let calendar = Calendar.current, today = calendar.startOfDay(for: now)
    let days = (0..<14).compactMap { calendar.date(byAdding: .day, value: $0, to: today) }, minutes = days.map { TaskShelf.minutes(shelf.on($0)) }
    let most = max(120, minutes.max() ?? 0)
    HStack(alignment: .top, spacing: 6) {
      ForEach(Array(days.enumerated()), id: \.offset) { i, day in
        VStack(alignment: .leading, spacing: 5) {
          RoundedRectangle(cornerRadius: 7, style: .continuous).fill(DeskLook.raised).frame(height: 64)
            .overlay(alignment: .bottom) {
              RoundedRectangle(cornerRadius: 7, style: .continuous).fill(i == 0 ? DeskLook.accent : DeskLook.ink.opacity(0.46))
                .frame(height: 64 * (hasRisen || reduceMotion ? minutes[i] / most : 0))
                .animation(SerenityLook.Motion.calm(SerenityLook.Motion.ease(0.56).delay(Double(i) * 0.026), reduceMotion), value: hasRisen)
                .animation(SerenityLook.Motion.calm(SerenityLook.Motion.ease(0.52), reduceMotion), value: minutes[i])
            }
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
          name(day, i, calendar).look(DeskText.style(12)).foregroundStyle(i == 0 ? DeskLook.ink : DeskLook.dim)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .help("\(DeskClock.day(day, now: now)), \(minutes[i] > 0 ? DeskClock.length(minutes[i]) : "nothing")")
      }
    }
    .onAppear { hasRisen = true }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Hours in the next two weeks")
    .accessibilityValue(zip(days, minutes).filter { $0.1 > 0 }.map { "\(DeskClock.day($0.0, now: now)) \(DeskClock.length($0.1))" }.joined(separator: ", "))
  }

  /// The weekday goes where it does not fit its column, and tomorrow's name where "Today" reaches into it.
  @ViewBuilder
  private func name(_ day: Date, _ i: Int, _ calendar: Calendar) -> some View {
    let number = "\(calendar.component(.day, from: day))"
    if i == 0 {
      Text("Today").fixedSize().frame(width: 1, alignment: .leading)
    } else {
      ViewThatFits(in: .horizontal) {
        if i == 1 || calendar.component(.weekday, from: day) == 2 { label("\(day.formatted(.dateTime.weekday(.abbreviated))) \(number)", i) }
        label(number, i)
        Text(verbatim: " ")
      }
    }
  }

  private func label(_ name: String, _ i: Int) -> some View {
    ZStack(alignment: .leading) {
      if i == 1 { Text("Today").hidden() }
      Text(verbatim: name)
    }
    .lineLimit(1)
  }
}

/// The dot a project has in the sidebar.
private struct DeskProjectColours: View {
  let project: ProjectEntity
  @EnvironmentObject private var appState: AppState

  var body: some View {
    let current = project.color.lowercased(), all = AppState.projectColours
    HStack(spacing: 8) {
      ForEach(all.contains(current) ? all : all + [current], id: \.self) { colour in
        let isOn = colour == current, tone = ProjectColorCodec.color(from: colour) ?? DeskLook.dim
        Button { Task { await appState.deskChange(project: project.id, "Colour changed") { $0.color = colour } } } label: {
          Circle().fill(tone).frame(width: 14, height: 14)
            .overlay { if isOn { Circle().stroke(tone, lineWidth: 1.5).padding(-2.75) } }
            .contentShape(Rectangle().inset(by: -4))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Colour \(colour)")
        .accessibilityAddTraits(isOn ? .isSelected : [])
      }
      // Any other colour, from the system's own picker.
      Circle().fill(AngularGradient(colors: [.red, .yellow, .green, .cyan, .blue, .purple, .red], center: .center)).frame(width: 14, height: 14)
        .overlay {
          ColorPicker("Another colour", selection: Binding(get: { ProjectColorCodec.color(from: current) ?? .gray }, set: { picked in Task { await appState.deskChange(project: project.id, "Colour changed") { $0.color = ProjectColorCodec.hex(from: picked) } } }), supportsOpacity: false)
            .labelsHidden().opacity(0.02).frame(width: 14, height: 14).clipped()
        }
        .help("Another colour")
    }
  }
}

extension AppState {
  static let projectColours = ["#6f8fd8", "#5fa583", "#c9a24a", "#a681bd", "#b98a6a", "#6fa9b5", "#c77d86", "#8c8f98"]

  func openProject(_ project: ProjectEntity) {
    openProjectID = project.id
    setSection(.projects)
  }

  /// Makes a project and opens its page.
  func deskAddProject(named name: String) async {
    let now = Date(), id = UUID().uuidString, project = ProjectEntity(id: id, name: name, description: nil, color: Self.projectColours[projects.count % Self.projectColours.count], icon: nil, createdAt: now, updatedAt: now, archived: false, userId: nil)
    await undoable("Added \(name)", [.project(id)]) {
      do {
        try await createProject(project)
        await refreshCoreWorkflowData()
      } catch {
        showError(title: "The project could not be added", message: error.localizedDescription)
      }
    }
    if projects.contains(where: { $0.id == id }) { openProject(project) }
  }

  func deskChange(project id: String, _ message: String, _ change: (inout ProjectEntity) -> Void) async {
    guard var project = projects.first(where: { $0.id == id }) else { return }
    change(&project)
    project.updatedAt = Date()
    await undoable(message, [.project(id)]) {
      do {
        try await saveProject(project)
        await refreshCoreWorkflowData()
      } catch {
        showError(title: "The project could not be changed", message: error.localizedDescription)
      }
    }
  }

  func deskRename(_ project: ProjectEntity, to name: String) async {
    guard !projects.contains(where: { $0.id != project.id && $0.name.lowercased() == name.lowercased() }) else { return showToast("There is already a project called \(name)") }
    await deskChange(project: project.id, "Renamed to \(name)") { $0.name = name }
  }

  func deskArchive(_ project: ProjectEntity) async {
    await deskChange(project: project.id, project.archived ? "\(project.name) is back" : "\(project.name) is archived. Find still knows it") { $0.archived.toggle() }
  }

  func deskDelete(_ project: ProjectEntity) async {
    let inside = tasks.filter { $0.projectId == project.id }.map { UndoSubject.task($0.id) }
    if openProjectID == project.id { setSection(.actionHub) }
    // The project first: its tasks can only go back into one that exists.
    await undoable("Deleted \(project.name)\(inside.isEmpty ? "" : ". Its tasks stay, without a project")", [.project(project.id)] + inside) { await deleteProject(id: project.id) }
  }
}
