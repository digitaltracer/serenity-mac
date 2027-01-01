import SwiftUI

/// The ground every row stands on: it answers the pointer, the arrow keys and being open.
struct DeskRowGround<Content: View>: View {
  let row: DeskModel.Row?
  var hotID: String?
  var isPicked = false
  /// Rows with their own click, such as routines, are not opened here.
  @ViewBuilder let content: (_ isActive: Bool) -> Content

  @EnvironmentObject private var desk: DeskModel
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var isOver = false
  @State private var hasLanded = true

  var body: some View {
    let isOpen = row != nil && desk.open == row, isSelected = row != nil && desk.selected == row
    content((isOver || isSelected) && !isOpen && desk.drag == nil)
      .background(ground(isOpen: isOpen, isSelected: isSelected), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
      .overlay { if isOpen { RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(DeskLook.hairline, lineWidth: 1).allowsHitTesting(false) } }
      .background {
        if !hasLanded { RoundedRectangle(cornerRadius: 10, style: .continuous).fill(DeskLook.pressed).shadow(color: .black.opacity(0.4), radius: 14, y: 12) }
      }
      .padding(.vertical, isOpen ? 6 : 0)
      .onHover { over in
        isOver = over
        if let hotID { desk.hot.over(hotID, over) }
      }
      .animation(.easeOut(duration: 0.12), value: isOver)
      .modifier(DeskFrameReader(row: row, desk: desk))
      .onChange(of: desk.landed, initial: true) { _, landed in
        guard let row, landed == row, !reduceMotion else { return }
        hasLanded = false
        withAnimation(.easeOut(duration: 0.4).delay(0.62)) { hasLanded = true }
      }
      .zIndex(isOpen || !hasLanded ? 2 : 0)
  }

  private func ground(isOpen: Bool, isSelected: Bool) -> Color {
    isOpen ? DeskLook.raised : isPicked ? DeskLook.accent.opacity(0.13) : isSelected ? DeskLook.selected : isOver ? DeskLook.hover : .clear
  }
}

/// Where a row stands on the page, kept without redrawing anything.
private struct DeskFrameReader: ViewModifier {
  let row: DeskModel.Row?
  let desk: DeskModel

  func body(content: Content) -> some View {
    content
      .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(DeskPage.space)) } action: { frame in if let row { desk.frames[row] = frame } }
      .onDisappear { if let row { desk.frames[row] = nil } }
  }
}

/// Lifts a row to put it elsewhere in the list.
private struct DeskDragging: ViewModifier {
  let task: TaskEntity
  let isOn: Bool
  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var desk: DeskModel
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  func body(content: Content) -> some View {
#if os(macOS)
    let drag = desk.drag
    content
      .opacity(drag?.id == task.id ? 0.3 : 1)
      .overlay(alignment: .top) { if let drag, drag.before == task.id { line.offset(y: -1) } }
      .overlay(alignment: .bottom) { if let drag, drag.before == nil, desk.loose.last(where: { $0 != drag.id }) == task.id { line.offset(y: 1) } }
      .gesture(DragGesture(minimumDistance: 6, coordinateSpace: .named(DeskPage.space)).onChanged(move).onEnded { _ in drop() }, including: isOn ? .all : .subviews)
#else
    content
#endif
  }

  private var line: some View { Capsule().fill(DeskLook.accent).frame(height: 2).padding(.horizontal, 14) }

  private func move(_ value: DragGesture.Value) {
    let others = desk.loose.filter { $0 != task.id }
    let before = others.first { value.location.y < desk.frames[.task($0)]?.midY ?? -.infinity }
    desk.drag = DeskModel.Drag(id: task.id, title: task.title, place: value.location, before: before)
  }

  private func drop() {
    guard let drag = desk.drag else { return }
    var order = desk.loose.filter { $0 != drag.id }
    order.insert(drag.id, at: drag.before.flatMap { order.firstIndex(of: $0) } ?? order.count)
    withAnimation(SerenityLook.Motion.calm(SerenityLook.Motion.ease(0.42), reduceMotion)) {
      desk.drag = nil
      if order != desk.loose { appState.setTodayOrder(order) }
    }
  }
}

/// A click opens the row; with Command it chooses it, to change several at once.
private struct DeskRowTap: ViewModifier {
  let canPick: Bool
  let open: () -> Void
  let pick: () -> Void

  func body(content: Content) -> some View {
#if os(macOS)
    content
      .onTapGesture(perform: open)
      .highPriorityGesture(TapGesture().modifiers(.command).onEnded(pick), including: canPick ? .all : .subviews)
#else
    content.onTapGesture(perform: open)
#endif
  }
}

// MARK: - A task

struct DeskTaskRow: View {
  /// `earlier` is done as well, but on a day that has to be named.
  enum Place { case today, later, done, earlier }

  let task: TaskEntity
  var place = Place.today
  var isNext = false
  /// The hour of the focus booked for it, when it has no time of its own.
  var bookedHour: Double?
  var canOrder = false
  /// Several can be chosen on this page: Command and click, or from the row's menu.
  var canPick = false
  /// Off where every row is of the same project.
  var namesProject = true

  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var desk: DeskModel
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private var isMeeting: Bool { WeeklyRecap.isCalendarEvent(task) }
  private var isBehind: Bool { place == .done || place == .earlier }

  var body: some View {
    let row = DeskModel.Row.task(task.id)
    DeskRowGround(row: row, hotID: task.id, isPicked: desk.picked.contains(task.id)) { isActive in
      if desk.open == row { DeskOpenTask(task: task) } else { line(isActive).modifier(DeskDragging(task: task, isOn: canOrder)) }
    }
    .contextMenu { menu }
  }

  private func line(_ isActive: Bool) -> some View {
    let isDone = task.completed || isBehind || desk.ticking.contains(task.id), detail = detail
    return HStack(spacing: 13) {
      mark(isDone)
      HStack(alignment: .firstTextBaseline, spacing: 12) {
        Text(verbatim: task.title).look(DeskText.row)
          .foregroundStyle(isDone ? DeskLook.dim : DeskLook.ink)
          .strikethrough(isDone, color: DeskLook.dim.opacity(0.6))
          .lineLimit(1)
        if let detail, !isDone { Text(verbatim: detail.text).look(DeskText.detail).foregroundStyle(detail.isLate ? DeskLook.late : DeskLook.dim).lineLimit(1).fixedSize() }
        Spacer(minLength: 0)
      }
      if isActive { actions } else { facts }
    }
    .padding(.horizontal, 14)
    .frame(minHeight: 44)
    .contentShape(Rectangle())
    .modifier(DeskRowTap(canPick: canPick && !isMeeting, open: open, pick: { desk.pick(task.id) }))
    .animation(.easeOut(duration: 0.3), value: isDone)
    .accessibilityElement(children: .contain)
    .accessibilityLabel([task.title, detail?.text, DeskClock.length(TaskLength.minutes(of: task))].compactMap { $0 }.joined(separator: ", "))
    .accessibilityAction(named: "Open", open)
  }

  private func open() {
#if os(iOS)
    // A finger has no Command key: once one is chosen, a tap chooses the next.
    if canPick, !isMeeting, !desk.picked.isEmpty { return desk.pick(task.id) }
#endif
    withAnimation(SerenityLook.Motion.calm(SerenityLook.Motion.ease(0.3), reduceMotion)) { desk.show(.task(task.id)) }
  }

  @ViewBuilder
  private func mark(_ isDone: Bool) -> some View {
    if isMeeting {
      SerenityIconView(.plan, size: 18, line: 1.6).foregroundStyle(DeskLook.dim).accessibilityLabel("Meeting")
    } else {
      Button { desk.tick(task.id, in: appState, calm: reduceMotion) } label: { DeskTick(isOn: isDone, isNext: isNext) }
        .buttonStyle(.plain)
        .accessibilityLabel(task.completed ? "Not done: \(task.title)" : "Done: \(task.title)")
    }
  }

  private var isRunning: Bool { place == .today && appState.isFocusing(onTask: task.id) }

  private var hour: Double? {
    if isBehind, !isMeeting { return task.completedAt.map { DeskClock.hour(of: $0) } }
    guard let due = task.dueDate, DeskClock.isTimed(due), place != .today || Calendar.current.isDateInToday(due) else { return bookedHour }
    return DeskClock.hour(of: due)
  }

  private var facts: some View {
    HStack(spacing: 18) {
      if namesProject, let project = appState.projects.first(where: { $0.id == task.projectId }) { Text(verbatim: project.name).foregroundStyle(DeskLook.dim).frame(maxWidth: 130, alignment: .trailing).fixedSize(horizontal: true, vertical: false) }
      Text(verbatim: isRunning ? "Now" : place == .earlier ? (task.completedAt ?? task.updatedAt).formatted(.dateTime.day().month(.abbreviated)) : isAllDay ? "All day" : hour.map(DeskClock.short) ?? DeskClock.length(TaskLength.minutes(of: task)))
        .monospacedDigit()
        .foregroundStyle(hour != nil && !isBehind ? DeskLook.ink : DeskLook.dim)
        .frame(width: 74, alignment: .trailing)
    }
    .look(DeskText.detail)
    .lineLimit(1)
  }

  private var isAllDay: Bool { isMeeting && task.dueDate.map { !DeskClock.isTimed($0) } ?? false }

  @ViewBuilder
  private var actions: some View {
    if isMeeting {
      facts
    } else {
      HStack(spacing: 0) {
        if !task.completed {
          if place == .later {
            Button("Today") { move(.on(Date())) }.buttonStyle(DeskQuietStyle(height: 32, padding: 8, text: DeskText.detail))
          } else {
            DeskIconButton(icon: .focus, label: "Focus") { focus() }
            DeskIconButton(icon: .tomorrow, label: "Move to tomorrow", hint: "Tomorrow") { move(.on(Snooze.tomorrow())) }
          }
        }
        DeskIconButton(icon: .bin, label: "Delete") { withAnimation { desk.delete(task.id, in: appState) } }
      }
      .padding(.trailing, -7)
    }
  }

  private func focus() {
    desk.close()
    // The clock is on Today.
    Task { await appState.deskFocus(task.id); if appState.selectedSection != .home { appState.setSection(.home) } }
  }

  private func move(_ day: AppState.DeskDay) {
    desk.stepAside(from: .task(task.id))
    if case .on(let date) = day, Calendar.current.isDateInTomorrow(date) { desk.folds.insert(.tomorrow) }
    Task { await appState.deskMove(task.id, to: day) }
  }

  /// One thing about it, the one that matters most.
  private var detail: (text: String, isLate: Bool)? {
    let today = Calendar.current.startOfDay(for: Date())
    if !isMeeting, let due = task.dueDate, due < today, !task.completed, place != .later { return (DeskWords.late(due), true) }
    if place == .later, Snooze.isSnoozed(task.tags) { return ("Hidden until then", false) }
    if isMeeting { return CalendarEventInfo.otherAttendees(of: task).flatMap { $0 > 0 ? ("with \($0) other\($0 == 1 ? "" : "s")", false) : nil } }
    if !task.subtasks.isEmpty { return ("\(task.subtasks.filter(\.completed).count) of \(task.subtasks.count) steps", false) }
    if let pattern = task.recurring { return (DeskWords.repeats(pattern), false) }
    if task.tags.contains("slack") { return ("Slack", false) }
    if task.tags.contains("github") { return ("GitHub", false) }
    return nil
  }

  @ViewBuilder
  private var menu: some View {
    Button("Open") { desk.show(.task(task.id)) }
    if canPick, !isMeeting { Button(desk.picked.contains(task.id) ? "Leave out of the choice" : "Choose several") { desk.pick(task.id) } }
    if !isMeeting {
      Button(task.completed ? "Not done" : "Done") { desk.tick(task.id, in: appState, calm: reduceMotion) }
      if !task.completed {
        Button("Focus") { focus() }
        Divider()
        if place == .later { Button("Today") { move(.on(Date())) } }
        Button("Tomorrow") { move(.on(Snooze.tomorrow())) }
        Button("No day yet") { move(.none) }
        Button("Someday") { move(.someday) }
        Menu("Hide until") {
          Button("Tomorrow") { Task { await appState.snoozeTask(id: task.id, until: Snooze.tomorrow()) } }
          Button("Next week") { Task { await appState.snoozeTask(id: task.id, until: PhoneTaskList.nextWeek()) } }
        }
      }
      Divider()
      Button("Delete", role: .destructive) { desk.delete(task.id, in: appState) }
    }
  }
}

// MARK: - The task, open

struct DeskOpenTask: View {
  let task: TaskEntity
  /// On the small card in Plan, which says when it is and closes by a click beside it.
  let isCard: Bool
  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var desk: DeskModel
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  @State private var title: String
  @State private var notes: String
  @State private var tags: String
  @State private var step = ""
  @State private var stepName = ""
  @State private var hoverStep: String?

  init(task: TaskEntity, isCard: Bool = false) {
    self.task = task
    self.isCard = isCard
    _title = State(initialValue: task.title)
    _notes = State(initialValue: task.description ?? "")
    _tags = State(initialValue: AppState.ownWords(task.tags).joined(separator: ", "))
  }

  private var isMeeting: Bool { WeeklyRecap.isCalendarEvent(task) }

  var body: some View {
    HStack(alignment: .top, spacing: 13) {
      Group {
        if isMeeting {
          SerenityIconView(.plan, size: 18, line: 1.6).foregroundStyle(DeskLook.dim)
        } else {
          Button { desk.tick(task.id, in: appState, calm: reduceMotion) } label: { DeskTick(isOn: task.completed || desk.ticking.contains(task.id)) }
            .buttonStyle(.plain)
            .accessibilityLabel("Done: \(task.title)")
        }
      }
      .padding(.top, 2.5)
      VStack(alignment: .leading, spacing: 0) {
        if isMeeting {
          Text(verbatim: task.title).look(DeskText.opened).foregroundStyle(DeskLook.ink).frame(minHeight: 23)
        } else {
          DeskField(id: .title(task.id), text: $title, focus: $desk.focus, placeholder: "Name", style: DeskText.opened, lineHeight: 23, key: { key in
            guard key == .enter else { return false }
            shut()
            return true
          })
        }
        if isCard { Text(verbatim: when).look(DeskText.detail).foregroundStyle(DeskLook.dim).padding(.top, 3) }
        about.padding(.top, isCard ? 8 : 4)
        if !isMeeting {
          steps.padding(.top, 10)
          DeskComments(task: task).padding(.top, 8)
        }
        foot.padding(.top, 12)
      }
    }
    .padding(EdgeInsets(top: 14, leading: 14, bottom: 12, trailing: 14))
    .onChange(of: desk.focus) { old, _ in if old == .title(task.id) || old == .notes(task.id) || old == .tags(task.id) { keep() } }
    .onChange(of: task.title) { _, now in if desk.focus != .title(task.id) { title = now } }
    .onChange(of: task.description) { _, now in if desk.focus != .notes(task.id) { notes = now ?? "" } }
    .onDisappear(perform: keep)
  }

  /// What was typed is kept when the field is left, not at every letter: the history has one line for it.
  private func keep() {
    let id = task.id, title = title, notes = notes, tags = tags, state = appState
    Task {
      await state.deskSetWords(id, title: title, notes: notes)
      await state.deskSetTags(id, tags)
    }
  }

  private func shut() { withAnimation(SerenityLook.Motion.calm(SerenityLook.Motion.ease(0.3), reduceMotion)) { desk.close() } }

  @ViewBuilder
  private var about: some View {
    if desk.focus != .notes(task.id), DeskNotes.isRich(notes) {
      GitHubFlavoredMarkdownView(markdown: notes)
        .look(DeskText.body)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture { desk.focus = .notes(task.id) }
        .accessibilityHint("Click to edit")
    } else {
      DeskField(id: .notes(task.id), text: $notes, focus: $desk.focus, placeholder: "Notes", lineHeight: 22, color: DeskLook.mid)
    }
  }

  private var steps: some View {
    VStack(alignment: .leading, spacing: 0) {
      ForEach(task.subtasks.sorted { $0.order < $1.order }) { item in
        HStack(spacing: 11) {
          if desk.focus == .stepName(item.id) {
            DeskTick(isOn: item.completed, size: 16)
            DeskField(id: .stepName(item.id), text: $stepName, focus: $desk.focus, placeholder: "Name of the step", key: { key in
              guard key == .enter else { return false }
              desk.focus = nil
              return true
            })
            .frame(minHeight: 30)
          } else {
            Button { Task { await appState.toggleSubtask(taskID: task.id, subtaskID: item.id) } } label: {
              HStack(spacing: 11) {
                DeskTick(isOn: item.completed, size: 16)
                Text(verbatim: item.title).look(DeskText.body).foregroundStyle(item.completed ? DeskLook.dim : DeskLook.ink).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
              }
              .frame(minHeight: 30)
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(item.title), \(item.completed ? "done" : "not done")")
            HStack(spacing: 0) {
              DeskIconButton(icon: .pen, label: "Rename \(item.title)", size: 26, iconSize: 14, hint: "Rename") { stepName = item.title; desk.focus = .stepName(item.id) }
              DeskIconButton(icon: .close, label: "Remove \(item.title)", size: 26, iconSize: 14, hint: "Remove") { Task { await appState.deskRemoveStep(task.id, item.id) } }
            }
#if os(macOS)
            .opacity(hoverStep == item.id ? 1 : 0)
#endif
          }
        }
        .onChange(of: desk.focus) { old, now in
          guard old == .stepName(item.id), now != old, stepName != item.title else { return }
          let name = stepName
          Task { await appState.deskRenameStep(task.id, item.id, name) }
        }
        .onHover { hoverStep = $0 ? item.id : hoverStep == item.id ? nil : hoverStep }
      }
      HStack(spacing: 11) {
        SerenityIconView(.plus, size: 16).foregroundStyle(DeskLook.dim)
        DeskField(id: .step(task.id), text: $step, focus: $desk.focus, placeholder: "Add a step", key: { key in
          guard key == .enter else { return false }
          let words = step
          step = ""
          Task { await appState.deskAddStep(task.id, words) }
          return true
        })
      }
      .frame(minHeight: 30)
    }
  }

  private var when: String {
    guard let due = task.dueDate else { return "No day yet" }
    let day = DeskClock.day(due), start = DeskClock.hour(of: due)
    return DeskClock.isTimed(due) ? "\(day), \(DeskClock.short(start)) to \(DeskClock.full(start + TaskLength.minutes(of: task) / 60))" : "\(day), \(isMeeting ? "all day" : "any time")"
  }

  private var foot: some View {
    let layout = isCard ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(alignment: .bottom, spacing: 6))
    return layout {
      if isMeeting, let due = task.dueDate {
        let start = DeskClock.hour(of: due)
        Text(isCard ? "From your calendar" : DeskClock.isTimed(due) ? "\(DeskClock.short(start)) to \(DeskClock.full(start + TaskLength.minutes(of: task) / 60)), from your calendar" : "All day, from your calendar")
          .look(DeskText.detail).foregroundStyle(DeskLook.dim).frame(height: 30)
      } else {
        SerenityFlowLayout(spacing: 6) {
          if !task.completed { DeskTaskChips(prefix: task.id, values: .init(task: task), fixed: fixed, isFilled: true, change: apply) }
          DeskField(id: .tags(task.id), text: $tags, focus: $desk.focus, placeholder: "Tags", style: DeskText.detail, lineHeight: 18, key: { key in
            guard key == .enter else { return false }
            desk.focus = nil
            return true
          })
          .padding(.horizontal, 10)
          .frame(width: tags.count > 11 ? 190 : 96, height: 28)
          .background(DeskLook.panel, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
          .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(DeskLook.hairline, lineWidth: 1).allowsHitTesting(false))
        }
      }
      if !isCard { Spacer(minLength: 8) }
      HStack(spacing: 4) {
        if !isMeeting {
          if !task.completed { DeskIconButton(icon: .focus, label: "Focus") { shut(); Task { await appState.deskFocus(task.id); if appState.selectedSection != .home { appState.setSection(.home) } } } }
          DeskIconButton(icon: .bin, label: "Delete") { withAnimation { desk.delete(task.id, in: appState) } }
        }
        if !isCard { Button("Close", action: shut).buttonStyle(DeskQuietStyle(look: .filled)).padding(.leading, 4) }
      }
      .fixedSize()
      .padding(.leading, isCard ? -7 : 0)
    }
  }

  private var fixed: [DayShape.Entry] {
    let day = task.dueDate.map { max($0, Calendar.current.startOfDay(for: Date())) } ?? Date()
    return DayShape.make(tasks: appState.tasks, focusBlocks: appState.focusBlocks, now: day).fixed.filter { $0.id != task.id }
  }

  private func apply(_ change: DeskTaskChips.Change) {
    let id = task.id
    if case .day(let day) = change {
      shut()
      if case .on(let date) = day, Calendar.current.isDateInTomorrow(date) { desk.folds.insert(.tomorrow) }
    }
    Task {
      switch change {
      case .day(let day): await appState.deskMove(id, to: day)
      case .hour(let hour): await appState.deskSetHour(id, hour)
      case .minutes(let minutes): await appState.deskSetLength(id, minutes)
      case .project(let project): await appState.deskSetProject(id, project)
      case .priority(let priority): await appState.deskSetPriority(id, priority)
      case .repeats(let pattern): await appState.deskSetRepeat(id, pattern)
      case .remindsDaily(let isOn): await appState.deskSetRemindsDaily(id, isOn)
      }
    }
  }
}

enum DeskNotes {
  /// Plain notes are edited where they stand; ones with Markdown in them are drawn until clicked.
  static func isRich(_ notes: String) -> Bool {
    notes.range(of: #"(?m)^\s*(#{1,6}\s|[-*+]\s|\d+\.\s|>|```|\|)|\*\*|\]\(|<(img|details)|https?://"#, options: .regularExpression) != nil
  }
}

/// Comments and what happened, closed until asked for.
private struct DeskComments: View {
  let task: TaskEntity
  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var desk: DeskModel
  @State private var words = ""

  var body: some View {
    let entries = task.activity.sorted { $0.createdAt > $1.createdAt }, count = entries.filter { $0.kind == .comment }.count, isOpen = desk.comments == task.id
    VStack(alignment: .leading, spacing: 0) {
      Button { withAnimation(SerenityLook.Motion.ease(0.25)) { desk.comments = isOpen ? nil : task.id } } label: {
        HStack(spacing: 4) {
          Text("\(count == 0 ? "Comments" : count == 1 ? "1 comment" : "\(count) comments")\(entries.count > count ? " and history" : "")")
          SerenityIconView(.down, size: 14).rotationEffect(.degrees(isOpen ? 0 : -90))
        }
      }
      .buttonStyle(DeskQuietStyle(look: .faint, height: 26, padding: 0, text: DeskText.detail))
      if isOpen {
        DeskField(id: .comment(task.id), text: $words, focus: $desk.focus, placeholder: "Add a comment", style: DeskText.detail, lineHeight: 18, key: { key in
          guard key == .enter else { return false }
          let said = words.trimmingCharacters(in: .whitespacesAndNewlines)
          guard !said.isEmpty else { return true }
          words = ""
          Task { await appState.addTaskComment(taskID: task.id, text: said) }
          return true
        })
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(DeskLook.hairline, lineWidth: 1).allowsHitTesting(false))
        .padding(.top, 2)
        .padding(.bottom, 6)
        ForEach(entries) { entry in
          HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text(verbatim: entry.text).foregroundStyle(entry.kind == .comment ? DeskLook.ink : DeskLook.dim).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            Text(verbatim: "\(DeskClock.day(entry.createdAt)), \(DeskClock.full(DeskClock.hour(of: entry.createdAt)))").foregroundStyle(DeskLook.dim).fixedSize()
            if entry.kind == .comment {
              DeskIconButton(icon: .close, label: "Delete this comment", size: 22, iconSize: 12, hint: "Delete") {
                Task { await appState.undoable("Deleted the comment", [.task(task.id)]) { await appState.deleteTaskComment(taskID: task.id, commentID: entry.id) } }
              }
            }
          }
          .look(DeskText.detail)
          .frame(minHeight: 26)
        }
      }
    }
  }
}
