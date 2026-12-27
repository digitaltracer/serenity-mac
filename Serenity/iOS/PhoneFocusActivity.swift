#if os(iOS)
import ActivityKit
import Foundation
import UserNotifications

/// Mirrors the running focus session as a Live Activity, and sends the time's-up and
/// "where the time went" notifications.
@MainActor
final class PhoneFocusActivityController {
  static let shared = PhoneFocusActivityController()

  private let notifications = SystemNotificationCenter()
  private var tracked: FocusBlockEntity?
  private var lastState: FocusActivityAttributes.ContentState?
  private var askedForNotifications = false
  private var endTimer: Task<Void, Never>?
  private var sending: Task<Void, Never>?

  /// In order, so that an older state never lands on a newer one.
  private func send(_ work: @escaping () async -> Void) {
    sending = Task { [sending] in
      await sending?.value
      await work()
    }
  }

  /// A tap on the Lock Screen waits for this: the app may be put to sleep as soon as the tap is answered.
  func sent() async { await sending?.value }

  func sync(_ appState: AppState, now: Date = Date()) {
    // Until the sessions load, "nothing running" is unknown, not true.
    guard appState.coreWorkflowState == .ready else { return }
    let previous = tracked
    let block = appState.activeFocusBlock
    tracked = block

    if let previous, previous.id != block?.id {
      send { [notifications] in await notifications.cancel(identifiers: [FocusEndSummary.timesUpIdentifier(blockID: previous.id)]) }
      if block == nil { announceFinish(of: previous, appState: appState) }
    }

    guard let block, PhoneFocusLiveActivityRule.shows(block, now: now) else {
      endAll()
      lastState = nil
      endTimer?.cancel()
      endTimer = nil
      return
    }

    let focus = PhoneWidgetSnapshotBuilder.focus(block, caption: appState.phoneFocusCaption(block), now: now)
    let state = FocusActivityAttributes.ContentState(focus)
    guard state != lastState || previous?.id != block.id else { return }
    lastState = state
    show(blockID: block.id, state: state)
    scheduleTimesUp(block, focus: focus)
    scheduleEnd(block, appState: appState, now: now)
  }

  /// Takes the activity down at the planned end while the app is running; otherwise it goes stale
  /// then and comes down the next time the app wakes.
  private func scheduleEnd(_ block: FocusBlockEntity, appState: AppState, now: Date) {
    endTimer?.cancel()
    guard let end = PhoneFocusLiveActivityRule.endDate(for: block, now: now) else { return }
    let delay = max(end.timeIntervalSince(now), 0) + 1
    endTimer = Task { [weak self, weak appState] in
      try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
      guard !Task.isCancelled, let self, let appState else { return }
      self.lastState = nil
      self.sync(appState)
    }
  }

  private func show(blockID: String, state: FocusActivityAttributes.ContentState) {
    guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
    let content = ActivityContent(state: state, staleDate: state.endsAt)
    let existing = Activity<FocusActivityAttributes>.activities
    for activity in existing where activity.attributes.blockID != blockID {
      send { await activity.end(nil, dismissalPolicy: .immediate) }
    }
    if let current = existing.first(where: { $0.attributes.blockID == blockID }) {
      send { await current.update(content) }
    } else {
      do {
        _ = try Activity.request(attributes: FocusActivityAttributes(blockID: blockID), content: content, pushType: nil)
      } catch {
        AppLogger.error("Focus Live Activity could not start: \(error.localizedDescription)")
      }
    }
  }

  private func endAll() {
    for activity in Activity<FocusActivityAttributes>.activities {
      send { await activity.end(nil, dismissalPolicy: .immediate) }
    }
  }

  private func scheduleTimesUp(_ block: FocusBlockEntity, focus: PhoneWidgetSnapshot.Focus) {
    let id = FocusEndSummary.timesUpIdentifier(blockID: block.id)
    send { [notifications] in await notifications.cancel(identifiers: [id]) }
    Task {
      await sent()
      guard let end = focus.endsAt, end > Date().addingTimeInterval(30), await allowed() else { return }
      let message = FocusEndSummary.timesUp(title: block.title, plannedMinutes: focus.plannedSeconds / 60)
      await notifications.schedule(NotifiableOccurrence(id: id, fireDate: end, title: message.title, body: message.body))
    }
  }

  /// Only for a session that was finished, not one deleted or one that ended on another device.
  private func announceFinish(of previous: FocusBlockEntity, appState: AppState) {
    guard let finished = appState.focusBlocks.first(where: { $0.id == previous.id }), finished.status == .done else { return }
    guard let finishedAt = finished.finishedAt, Date().timeIntervalSince(finishedAt) < 120 else { return }
    let openTasks = finished.taskIds.filter { id in appState.tasks.first { $0.id == id }?.completed == false }.count
    let message = FocusEndSummary.finished(
      title: finished.title,
      minutes: finished.loggedMinutes,
      goal: FocusEndSummary.goal(for: finished, in: appState.goalReports()),
      openTasks: openTasks
    )
    Task {
      guard await allowed() else { return }
      await notifications.postNow(id: FocusEndSummary.doneIdentifier(blockID: finished.id), title: message.title, body: message.body)
    }
  }

  /// Asks once, the first time a session needs it.
  private func allowed() async -> Bool {
    if askedForNotifications {
      let settings = await UNUserNotificationCenter.current().notificationSettings()
      return settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional
    }
    askedForNotifications = true
    return await notifications.authorizationGranted()
  }
}
#endif
