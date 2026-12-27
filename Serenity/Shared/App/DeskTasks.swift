import SwiftUI

/// Every task: all that is open, what is late, what has no day yet, and what is done.
struct DeskTasksPage: View {
  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var desk: DeskModel
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private func calm(_ animation: Animation) -> Animation? { SerenityLook.Motion.calm(animation, reduceMotion) }

  var body: some View {
    TimelineView(.everyMinute) { context in page(DeskNow.date(context.date)) }
      .onChange(of: appState.requestedActionHubFilter, initial: true) { _, filter in take(filter) }
      .onChange(of: appState.shouldFocusSectionSearch, initial: true) { _, isAsked in
        guard isAsked else { return }
        desk.focus = .wanted
        appState.shouldFocusSectionSearch = false
      }
  }

  /// Links and widgets ask for a part of the list.
  private func take(_ filter: ActionHubTaskFilter?) {
    guard let filter else { return }
    desk.showAll()
    desk.shelf = switch filter {
    case .active, .all: .open
    case .overdue: .late
    case .inbox: .noDay
    case .completed: .done
    }
    appState.requestedActionHubFilter = nil
  }

  private func page(_ now: Date) -> some View {
    let all = TaskShelf.make(appState.tasks, today: DeskDay.order(appState, now: now), now: now)
    let isNarrowed = desk.only != nil || !desk.wanted.trimmingCharacters(in: .whitespaces).isEmpty
    let shown = isNarrowed ? TaskShelf.make(appState.tasks.filter(fits), today: DeskDay.order(appState, now: now), now: now) : all
    let rows = rows(shown)
    return DeskListPage(foot: desk.picked.isEmpty ? 60 : 90) {
      VStack(alignment: .leading, spacing: 0) {
        head(all)
        DeskTiles(tiles: tiles(all), selected: desk.shelf.rawValue) { id in turn(to: DeskModel.Shelf(rawValue: id) ?? .open) }.padding(.top, 20)
      }
    } list: {
      Group {
        filters
        list(shown, isNarrowed: isNarrowed)
      }
      .padding(.horizontal, DeskPage.rowEdge)
    }
    .overlay(alignment: .bottom) { DeskPickedBar(tasks: rows.filter { desk.picked.contains($0.id) }) }
    .onAppear { ready(rows) }
    .onChange(of: rows.map(\.id)) { _, _ in ready(rows) }
    .onChange(of: desk.landed) { _, row in
      // Something new is never added out of sight.
      guard case .task(let id) = row, let task = appState.task(id), !rows.contains(where: { $0.id == id }) else { return }
      desk.shelf = .open
      if desk.only != nil, desk.only != task.projectId { desk.only = nil }
      desk.wanted = ""
      desk.reveal = row
    }
    .animation(calm(SerenityLook.Motion.ease(0.36)), value: rows.map(\.id))
  }

  private func fits(_ task: TaskEntity) -> Bool {
    guard desk.only == nil || task.projectId == desk.only else { return false }
    let words = desk.wanted.lowercased().split(separator: " ")
    guard !words.isEmpty else { return true }
    let text = ([task.title, task.description ?? "", appState.projects.first { $0.id == task.projectId }?.name ?? ""] + AppState.ownWords(task.tags) + task.subtasks.map(\.title)).joined(separator: " ").lowercased()
    return words.allSatisfy { text.contains($0) }
  }

  /// What the arrow keys walk and the bar can change.
  private func rows(_ shelf: TaskShelf) -> [TaskEntity] {
    let someday = desk.folds.contains(.someday) ? shelf.someday.tasks : []
    return switch desk.shelf {
    case .open: shelf.open + someday
    case .late: shelf.late.tasks
    case .noDay: shelf.noDay.tasks + someday
    case .done: shelf.recent + (desk.folds.contains(.earlier) ? shelf.earlier : [])
    }
  }

  private func ready(_ rows: [TaskEntity]) {
    desk.add.appState = appState
    desk.add.isJournal = false
    desk.add.about = .init(projectID: desk.only, isUndated: desk.shelf == .noDay)
    desk.loose = []
    desk.rows = rows.map { .task($0.id) }
    desk.picked.formIntersection(rows.map(\.id))
    if let selected = desk.selected, !desk.rows.contains(selected) { desk.selected = nil }
  }

  private func turn(to shelf: DeskModel.Shelf) {
    guard shelf != desk.shelf else { return }
    withAnimation(calm(SerenityLook.Motion.ease(0.38))) {
      desk.settle()
      desk.shelf = shelf
    }
    desk.add.about = .init(projectID: desk.only, isUndated: shelf == .noDay)
  }

  // MARK: The head

  private func head(_ shelf: TaskShelf) -> some View {
    let today = shelf.on(Calendar.current.startOfDay(for: DeskNow.date(Date()))).count, high = shelf.open.filter { $0.priority == .high }.count, late = shelf.late.tasks.count
    let work = DeskClock.hours(TaskShelf.minutes(shelf.open))
    return DeskHeader(
      title: "Tasks", line: [late > 0 ? "\(late) late" : nil, "\(today == 0 ? "none" : "\(today)") for today", "\(high == 0 ? "none" : "\(high)") high priority"].compactMap { $0 }.joined(separator: ", ").sentence,
      figureLine: "Work ahead", figure: work, unit: "h"
    ) { EmptyView() }
  }

  private func tiles(_ shelf: TaskShelf) -> [DeskTile] {
    let late = shelf.late.tasks.count, noDay = shelf.noDay
    return [
      DeskTile(id: "open", name: "Everything", number: "\(shelf.open.count)", unit: "open"),
      DeskTile(id: "late", name: "Late", number: "\(late)", unit: late == 0 ? "nothing" : ""),
      DeskTile(id: "noDay", name: "No day yet", number: "\(noDay.tasks.count)", unit: noDay.tasks.isEmpty ? "all planned" : DeskClock.length(noDay.minutes)),
      DeskTile(id: "done", name: "Done", number: "\(shelf.recent.count)", unit: "in 7 days"),
    ]
  }

  // MARK: Projects and find

  private var filters: some View {
    HStack(alignment: .top, spacing: 12) {
      SerenityFlowLayout(spacing: 2) {
        filter("All", nil)
        ForEach(appState.projects.filter { !$0.archived || $0.id == desk.only }.sorted { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) }) { project in filter(project.name, project.id) }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      HStack(spacing: 7) {
        SerenityIconView(.find, size: 16).foregroundStyle(DeskLook.dim)
        DeskField(id: .wanted, text: $desk.wanted, focus: $desk.focus, placeholder: "Find in tasks", style: DeskText.detail, lineHeight: 18, maxHeight: 18, key: { key in
          guard key == .enter else { return false }
          desk.focus = nil
          return true
        })
        .frame(width: desk.wanted.isEmpty ? 82 : 112)
        if !desk.wanted.isEmpty { DeskIconButton(icon: .close, label: "Clear", size: 22, iconSize: 13) { desk.wanted = "" } }
      }
      .frame(height: 26)
      .contentShape(Rectangle())
      .onTapGesture { desk.focus = .wanted }
      .help("⌘F")
    }
    .padding(EdgeInsets(top: 8, leading: 4, bottom: 0, trailing: 8))
  }

  private func filter(_ name: String, _ id: String?) -> some View {
    let isOn = desk.only == id
    return Button { withAnimation(calm(SerenityLook.Motion.ease(0.3))) { desk.only = id; desk.close() }; desk.add.about = .init(projectID: id, isUndated: desk.shelf == .noDay) } label: { Text(verbatim: name).truncationMode(.middle).frame(maxWidth: 170).fixedSize(horizontal: true, vertical: false) }
      .buttonStyle(DeskFilterStyle(isOn: isOn))
      .accessibilityAddTraits(isOn ? .isSelected : [])
  }

  // MARK: The list

  @ViewBuilder
  private func list(_ shelf: TaskShelf, isNarrowed: Bool) -> some View {
    switch desk.shelf {
    case .open:
      if !isNarrowed { DeskDecisions() }
      DeskTaskGroups(groups: [shelf.late] + shelf.days + [shelf.noDay], sorts: !isNarrowed)
      if shelf.open.isEmpty { nothing(appState.tasks.contains(where: \.completed) ? "Everything is done." : "No tasks yet.", isNarrowed) }
      DeskSomeday(group: shelf.someday)
    case .late:
      DeskTaskGroups(groups: [shelf.late])
      if shelf.late.tasks.isEmpty { nothing("Nothing is late.", isNarrowed) }
    case .noDay:
      DeskTaskGroups(groups: [shelf.noDay], sorts: !isNarrowed)
      if shelf.noDay.tasks.isEmpty { nothing("Every task has a day.", isNarrowed) }
      DeskSomeday(group: shelf.someday)
    case .done:
      DeskTaskGroups(groups: shelf.done, isDone: true)
      if shelf.recent.isEmpty { nothing("Nothing finished in the last seven days.", isNarrowed) }
      if !shelf.earlier.isEmpty {
        DeskFoldRow(fold: .earlier, name: "Earlier", count: shelf.earlier.count)
        if desk.folds.contains(.earlier) {
          ForEach(shelf.earlier) { task in DeskTaskRow(task: task, place: .earlier, canPick: true).id(DeskModel.Row.task(task.id)) }
        }
      }
    }
  }

  @ViewBuilder
  private func nothing(_ text: String, _ isNarrowed: Bool) -> some View {
    if isNarrowed {
      HStack(spacing: 4) {
        Text("Nothing matches.").look(DeskText.field).foregroundStyle(DeskLook.mid)
        Button("Show everything") { withAnimation(calm(SerenityLook.Motion.ease(0.3))) { desk.only = nil; desk.wanted = "" } }.buttonStyle(DeskQuietStyle(look: .faint, padding: 10))
      }
      .padding(EdgeInsets(top: 24, leading: 14, bottom: 24, trailing: 14))
    } else {
      DeskNothing(text: text)
    }
  }
}

/// Groups of tasks under their headings.
struct DeskTaskGroups: View {
  let groups: [TaskShelf.Group]
  var isDone = false
  var namesProject = true
  /// Offers to go through what has no day, one at a time.
  var sorts = false
  @EnvironmentObject private var appState: AppState

  var body: some View {
    let today = Calendar.current.startOfDay(for: DeskNow.date(Date()))
    ForEach(groups.filter { !$0.tasks.isEmpty }) { group in
      DeskGroupHead(name: name(group.kind), count: group.tasks.count) {
        Text(DeskClock.length(group.minutes))
        if sorts, group.kind == .noDay {
          Button("Give them a day, one at a time") { appState.isInboxTriagePresented = true }.buttonStyle(DeskQuietStyle(look: .filled, height: 28, padding: 10, text: DeskText.detail)).padding(.leading, 6).padding(.vertical, -4)
        }
      }
      ForEach(group.tasks) { task in
        DeskTaskRow(task: task, place: isDone ? .done : isDue(group.kind, today) ? .today : .later, canPick: true, namesProject: namesProject)
          .id(DeskModel.Row.task(task.id))
          .transition(.opacity)
      }
    }
  }

  private func isDue(_ kind: TaskShelf.Group.Kind, _ today: Date) -> Bool { kind == .late || kind == .day(today) }

  private func name(_ kind: TaskShelf.Group.Kind) -> String {
    switch kind {
    case .late: "Late"
    case .day(let day): DeskClock.day(day, now: DeskNow.date(Date()))
    case .noDay: "No day yet"
    case .someday: "Someday"
    }
  }
}

struct DeskSomeday: View {
  let group: TaskShelf.Group
  var namesProject = true
  @EnvironmentObject private var desk: DeskModel

  var body: some View {
    if !group.tasks.isEmpty {
      DeskFoldRow(fold: .someday, name: "Someday", count: group.tasks.count)
      if desk.folds.contains(.someday) {
        ForEach(group.tasks) { task in DeskTaskRow(task: task, place: .later, canPick: true, namesProject: namesProject).id(DeskModel.Row.task(task.id)).transition(.opacity) }
      }
    }
  }
}

struct DeskFilterStyle: ButtonStyle {
  let isOn: Bool
  func makeBody(configuration: Configuration) -> some View { Shape(isOn: isOn, configuration: configuration) }

  private struct Shape: View {
    let isOn: Bool
    let configuration: Configuration
    @State private var isOver = false
    var body: some View {
      configuration.label.look(DeskText.detail).lineLimit(1).foregroundStyle(isOn || isOver ? DeskLook.ink : DeskLook.dim)
        .padding(.horizontal, 9).frame(height: 26)
        .background(isOn ? DeskLook.pressed : .clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .contentShape(Rectangle()).deskHover($isOver)
    }
  }
}

// MARK: - For you to decide

/// What Slack and GitHub suggest. Nothing becomes a task before you say so.
private struct DeskDecisions: View {
  struct Item: Identifiable {
    let id: String
    let name: String
    let note: String
    let isSlack: Bool
    var add = "Add"
    var quote: String?
    var reason: String?
    var changes: [DraftChangeRow] = []
    var link: URL?
    let accept: () async -> Void
    let leave: () async -> Void
  }

  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var desk: DeskModel
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    let items = items
    if !items.isEmpty {
      let slack = items.contains(where: \.isSlack), github = items.contains { !$0.isSlack }
      DeskGroupHead(name: "From \(slack && github ? "Slack and GitHub" : slack ? "Slack" : "GitHub"), for you to decide", count: items.count) {
        if items.count > 1 { Button("Leave all out") { leaveAll(items) }.buttonStyle(DeskQuietStyle(look: .faint, height: 20, padding: 0, text: DeskText.detail)) }
      }
      ForEach(items) { item in row(item).transition(.opacity) }
    }
  }

  private var items: [Item] {
    let suggestions = appState.pendingSuggestions, known = Set(suggestions.map(\.id))
    // A changed task, and new ones while suggestions are switched off.
    let proposals = appState.slackProposals.filter { $0.status == .pending && !known.contains("slack-\($0.id)") }
    return proposals.map { proposal in
      let task = proposal.targetTaskID.flatMap(appState.task), isUpdate = proposal.kind == .update, title = proposal.payload.title ?? task?.title ?? "Untitled"
      return Item(
        id: proposal.id, name: isUpdate ? "Change “\(task?.title ?? title)”" : title, note: "\(proposal.source.author) in #\(proposal.source.channelName), \(DeskClock.day(proposal.source.sentAt))", isSlack: true, add: isUpdate ? "Change" : "Add",
        quote: "“\(proposal.source.excerpt)”", reason: proposal.reason, changes: DraftChanges.rows(payload: proposal.payload, isUpdate: isUpdate, target: task), link: proposal.source.permalink.flatMap(URL.init(string:)),
        accept: { await appState.deskAccept(proposal) }, leave: { await appState.deskLeaveOut([proposal]) }
      )
    } + suggestions.map { suggestion in
      let proposal = appState.slackProposals.first { "slack-\($0.id)" == suggestion.id }
      return Item(
        id: suggestion.id, name: suggestion.title, note: proposal.map { "\($0.source.author) in #\($0.source.channelName), \(DeskClock.day($0.source.sentAt))" } ?? suggestion.place.replacingOccurrences(of: " · ", with: ", "),
        isSlack: suggestion.source == .slack, quote: suggestion.quote, reason: proposal?.reason, link: suggestion.url.flatMap(URL.init(string:)),
        accept: { await appState.acceptSuggestion(suggestion) }, leave: { await appState.dismissSuggestion(suggestion) }
      )
    }
  }

  private func leaveAll(_ items: [Item]) {
    Task {
      for item in items { await item.leave() }
      appState.dismissUndo()
      appState.showToast("\(items.count) left out")
    }
  }

  private func row(_ item: Item) -> some View {
    let place = DeskModel.Row.decision(item.id), isOpen = desk.open == place
    return DeskRowGround(row: place) { _ in
      VStack(alignment: .leading, spacing: 0) {
        HStack(spacing: 13) {
          SerenityIconView(.message, size: 18, line: 1.6).foregroundStyle(DeskLook.dim)
          HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(verbatim: item.name).look(isOpen ? DeskText.opened : DeskText.row).foregroundStyle(DeskLook.ink).lineLimit(isOpen ? nil : 1)
            if !isOpen { Text(verbatim: item.note).look(DeskText.detail).foregroundStyle(DeskLook.dim).lineLimit(1).layoutPriority(-1) }
            Spacer(minLength: 0)
          }
          HStack(spacing: 4) {
            Button(item.add) { Task { await item.accept() } }.buttonStyle(DeskQuietStyle(look: .filled, height: 28, padding: 10, text: DeskText.detail)).accessibilityLabel("\(item.add) \(item.name)")
            Button("Leave out") { Task { await item.leave() } }.buttonStyle(DeskQuietStyle(height: 28, padding: 10, text: DeskText.detail)).accessibilityLabel("Leave out \(item.name)")
          }
          .fixedSize()
        }
        .frame(minHeight: 44)
        if isOpen { details(item).padding(EdgeInsets(top: 0, leading: 31, bottom: 12, trailing: 0)) }
      }
      .padding(.horizontal, 14)
      .contentShape(Rectangle())
      .onTapGesture {
        withAnimation(SerenityLook.Motion.calm(SerenityLook.Motion.ease(0.3), reduceMotion)) { if isOpen { desk.close() } else { desk.show(place) } }
      }
    }
  }

  private func details(_ item: Item) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(verbatim: item.note).foregroundStyle(DeskLook.dim)
      if let quote = item.quote { Text(verbatim: quote).look(DeskText.body).foregroundStyle(DeskLook.mid).textSelection(.enabled) }
      if let reason = item.reason { Text(verbatim: reason).look(DeskText.body).foregroundStyle(DeskLook.mid) }
      ForEach(item.changes) { change in
        HStack(alignment: .firstTextBaseline, spacing: 8) {
          Text(verbatim: change.label).foregroundStyle(DeskLook.dim).frame(width: 70, alignment: .leading)
          if let before = change.before { Text(verbatim: before).strikethrough().foregroundStyle(DeskLook.dim) }
          Text(verbatim: change.after).foregroundStyle(DeskLook.ink)
        }
      }
      if let link = item.link { Link(item.isSlack ? "Open in Slack" : "Open on GitHub", destination: link).foregroundStyle(DeskLook.ink).padding(.top, 2) }
    }
    .look(DeskText.detail)
    .fixedSize(horizontal: false, vertical: true)
  }
}

extension AppState {
  func deskAccept(_ proposal: SlackProposal) async {
    let title = proposal.targetTaskID.flatMap(task)?.title ?? proposal.payload.title ?? "the task", known = Set(tasks.map(\.id))
    let before = proposal.targetTaskID.flatMap(task)
    await acceptSlackProposal(id: proposal.id)
    guard !slackProposals.contains(where: { $0.id == proposal.id }) else { return }
    let made = tasks.filter { !known.contains($0.id) }.map(\.id)
    activeToast = nil
    offerUndo(proposal.kind == .update ? "Changed \(title)" : "Added \(title)") { [weak self] in
      for id in made { await self?.deleteTask(id: id) }
      if let before { await self?.adjustTask(id: before.id) { $0 = before } }
      await self?.markSlackProposal(id: proposal.id, status: .pending)
    }
  }

  func deskLeaveOut(_ proposals: [SlackProposal]) async {
    for proposal in proposals { await dismissSlackProposal(id: proposal.id) }
    offerUndo("Left out") { [weak self] in
      for proposal in proposals { await self?.markSlackProposal(id: proposal.id, status: .pending) }
    }
  }
}

extension String {
  /// The first letter as a sentence begins.
  var sentence: String { prefix(1).uppercased() + dropFirst() }
}
