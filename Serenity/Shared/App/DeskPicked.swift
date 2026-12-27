import SwiftUI

/// What can be done to several tasks at once. It stands at the foot of the page while any are chosen.
struct DeskPickedBar: View {
  let tasks: [TaskEntity]
  @EnvironmentObject private var appState: AppState
  @EnvironmentObject private var desk: DeskModel
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    ZStack {
      if !tasks.isEmpty { bar.transition(.opacity.combined(with: .offset(y: 14))) }
    }
    .animation(SerenityLook.Motion.calm(SerenityLook.Motion.ease(0.3), reduceMotion), value: tasks.isEmpty)
    .padding(.bottom, 16)
  }

  private var bar: some View {
    let shape = RoundedRectangle(cornerRadius: 11, style: .continuous), isDark = scheme == .dark
    return HStack(spacing: 4) {
      Text("\(tasks.count) picked, \(DeskClock.length(TaskShelf.minutes(tasks)))").look(DeskText.style(14, .medium)).foregroundStyle(DeskLook.ink).padding(.trailing, 10)
      if tasks.contains(where: { !$0.completed }) {
        button("Done") { act("done") { state, id in if state.task(id)?.completed == false { await state.toggleTaskCompletion(id: id) } } }
        menu("Move to") { DeskDayMenu(chosen: .on(.distantPast)) { day in move(day) } }
      } else {
        button("Not done") { act("back on the list") { state, id in await state.toggleTaskCompletion(id: id) } }
      }
      menu("Project") {
        DeskProjectMenu(projects: appState.projects.filter { !$0.archived }, chosen: "") { project in
          act(project.flatMap { id in appState.projects.first { $0.id == id }?.name }.map { "moved to \($0)" } ?? "taken out of their project") { state, id in await state.adjustTask(id: id) { $0.projectId = project } }
        }
      }
      button("Delete") { act("deleted") { state, id in await state.deleteTask(id: id) } }
      DeskIconButton(icon: .close, label: "Clear the choice", size: 30, iconSize: 14, hint: "Clear") { desk.picked = [] }
    }
    .padding(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 6))
    .background(isDark ? DeskLook.floating : DeskLook.panel, in: shape)
    .overlay(shape.stroke(isDark ? Color.white.opacity(0.12) : DeskLook.hairline, lineWidth: 1))
    .shadow(color: .black.opacity(isDark ? 0.7 : 0.22), radius: 22, y: 14)
    .fixedSize()
    .accessibilityElement(children: .contain)
    .accessibilityLabel("The tasks you picked")
  }

  private func button(_ title: String, _ run: @escaping () -> Void) -> some View {
    Button(title, action: run).buttonStyle(DeskQuietStyle(height: 30, padding: 10))
  }

  private func menu<Content: View>(_ title: String, @ViewBuilder _ content: @escaping () -> Content) -> some View {
    let id = "picked-\(title)", isOpen = desk.menu?.id == id
    return Button(title) { desk.menu = isOpen ? nil : DeskMenu(id: id, content: AnyView(content())) }
      .buttonStyle(DeskQuietStyle(height: 30, padding: 10))
      .background(isOpen ? DeskLook.selected : .clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
      .anchorPreference(key: DeskMenuKey.self, value: .bounds) { isOpen ? $0 : nil }
  }

  private func move(_ day: AppState.DeskDay) {
    let message = switch day {
    case .on(let date): "moved to \(DeskClock.dayInLine(date))"
    case .none: "with no day now"
    case .someday: "kept for someday"
    }
    act(message) { state, id in
      switch day {
      case .on(let date): await state.adjustTask(id: id) { $0.dueDate = Calendar.current.startOfDay(for: date); $0.tags.removeAll { $0 == AppState.somedayTag || Snooze.isTag($0) } }
      case .none: await state.adjustTask(id: id) { $0.dueDate = nil; $0.tags.removeAll { $0 == AppState.somedayTag || Snooze.isTag($0) } }
      case .someday: await state.keepTaskForSomeday(id: id)
      }
    }
  }

  /// One change with one way back, however many there are.
  private func act(_ message: String, _ change: @escaping (AppState, String) async -> Void) {
    let ids = tasks.map(\.id), state = appState
    desk.menu = nil
    desk.close()
    desk.picked = []
    Task {
      await state.undoable("\(ids.count) task\(ids.count == 1 ? "" : "s") \(message)", ids.map { .task($0) }) {
        for id in ids { await change(state, id) }
      }
    }
  }
}
