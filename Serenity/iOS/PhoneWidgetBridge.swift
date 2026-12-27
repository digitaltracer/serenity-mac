#if os(iOS)
import Combine
import Foundation
import WidgetKit

/// Keeps the App Group snapshot and the focus Live Activity current, and applies widget taps.
@MainActor
final class PhoneWidgetBridge {
  static let shared = PhoneWidgetBridge()

  private let store = PhoneWidgetStore()
  private weak var appState: AppState?
  private var changes: AnyCancellable?
  private var lastWritten: PhoneWidgetSnapshot?

  func start(_ appState: AppState) {
    guard self.appState == nil else { return }
    self.appState = appState
    PhoneIntentBridge.apply = { action in
      await PhoneWidgetBridge.shared.apply(action)
    }
    changes = appState.objectWillChange
      .debounce(for: .seconds(1), scheduler: RunLoop.main)
      .sink { [weak self] _ in self?.publish() }
  }

  /// Applies what the widgets queued while the app was away, then refreshes them.
  func drainQueue() async {
    let actions = store.drainActions()
    for action in actions {
      await apply(action)
    }
    publish(force: !actions.isEmpty)
  }

  func publish(force: Bool = false) {
    guard let appState else { return }
    let now = Date()
    PhoneFocusActivityController.shared.sync(appState, now: now)
    let snapshot = PhoneWidgetSnapshotBuilder.make(
      tasks: appState.unsnoozedTasks,
      focusBlocksToday: appState.focusBlocks(on: now),
      activeFocus: appState.activeFocusBlock,
      focusCaption: appState.activeFocusBlock.map(appState.phoneFocusCaption),
      routines: appState.routineSummaries(now: now),
      reports: appState.goalReports(now: now),
      inboxCount: appState.inboxTasks.count,
      day: PhoneWidgetSnapshotBuilder.day(shape(appState, now: now), now: now),
      theme: appState.themePreference.rawValue,
      now: now
    )
    var comparable = snapshot
    comparable.generatedAt = lastWritten?.generatedAt ?? snapshot.generatedAt
    guard force || comparable != lastWritten else { return }
    lastWritten = snapshot
    store.writeSnapshot(snapshot)
    WidgetCenter.shared.reloadAllTimelines()
  }

  /// The hill moves with the clock. By the half hour is enough here, so the widgets are not drawn again for nothing.
  private func shape(_ appState: AppState, now: Date) -> DayShape {
    let calendar = Calendar.current, half = 1800.0, zero = calendar.startOfDay(for: now)
    let steady = zero.addingTimeInterval((now.timeIntervalSince(zero) / half).rounded(.down) * half)
    return DayShape.make(
      tasks: appState.tasks, focusBlocks: appState.focusBlocks, routines: appState.routineSummaries(now: now),
      topThree: Set(appState.topThreeTasks(on: now).map(\.id)), order: appState.todayOrder, hours: appState.dayHours, now: steady
    )
  }

  func apply(_ action: PhoneWidgetAction) async {
    guard let appState else { return }
    await ensureLoaded(appState)
    switch action {
    case .setRoutine(let id, let dayKey, let done):
      let today = RoutineDay.key(for: RoutineDay.current())
      guard dayKey == today, let summary = appState.routineSummaries().first(where: { $0.id == id }) else { break }
      if (summary.today == .done) != done {
        await appState.toggleRoutineDone(id: id)
      }
    case .logGoal(let id, let amount, let at, _):
      await appState.checkInGoal(id: id, amount: amount, note: nil, date: at)
    case .pauseFocus(let id):
      if appState.activeFocusBlock?.id == id { await appState.pauseFocusBlock(id: id) }
    case .resumeFocus(let id):
      if appState.activeFocusBlock?.id == id { await appState.resumeFocusBlock(id: id) }
    case .extendFocus(let id, let minutes):
      if appState.activeFocusBlock?.id == id { await appState.extendFocusBlock(id: id, byMinutes: minutes) }
    case .finishFocus(let id):
      if appState.activeFocusBlock?.id == id { await appState.finishFocusBlock(id: id) }
    }
    publish(force: true)
    await PhoneFocusActivityController.shared.sent()
  }

  /// A Lock Screen tap can launch the app in the background before any scene has loaded the data.
  private func ensureLoaded(_ appState: AppState) async {
    guard appState.tasks.isEmpty, appState.routines.isEmpty, appState.goals.isEmpty, appState.focusBlocks.isEmpty else { return }
    await appState.loadBackendSelectionState()
    await appState.bootstrapLocalDatabaseIfNeeded()
    await appState.refreshCoreWorkflowData()
  }
}

extension AppState {
  /// "Work, counts toward Deep work", from the session's goal or task.
  func phoneFocusCaption(_ block: FocusBlockEntity) -> String {
    var parts: [String] = []
    if let taskId = block.taskId,
       let task = tasks.first(where: { $0.id == taskId }),
       let projectId = task.projectId,
       let project = projects.first(where: { $0.id == projectId }) {
      parts.append(project.name)
    }
    if let goalID = block.goalId, let goal = goals.first(where: { $0.id == goalID }) {
      parts.append("counts toward \(goal.title)")
    }
    let text = parts.joined(separator: ", ")
    return text.prefix(1).uppercased() + text.dropFirst()
  }
}
#endif
