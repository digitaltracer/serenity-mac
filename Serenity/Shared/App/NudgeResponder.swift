import Foundation
import UserNotifications

/// Owns the notification buttons and routes taps on them, including ones pressed while the app is in the background.
final class NudgeResponder: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
  static let shared = NudgeResponder()

  @MainActor weak var appState: AppState?

  /// Must run before the app finishes launching, or a button that launched it is lost.
  func install() {
    guard SystemNotificationCenter().isAvailable else { return }
    let center = UNUserNotificationCenter.current()
    center.delegate = self
    center.setNotificationCategories(Self.categories)
  }

  static var categories: Set<UNNotificationCategory> {
    func action(_ id: String, _ title: String, options: UNNotificationActionOptions = []) -> UNNotificationAction {
      UNNotificationAction(identifier: id, title: title, options: options)
    }
    func category(_ id: String, _ actions: [UNNotificationAction]) -> UNNotificationCategory {
      UNNotificationCategory(identifier: id, actions: actions, intentIdentifiers: [], options: [])
    }
    typealias A = NudgePlan.Action
    typealias C = NudgePlan.Category
    return [
      category(C.task, [action(A.done, "Done"), action(A.tomorrow, "Tomorrow"), action(A.snooze, "Snooze 1 h")]),
      category(C.daily, [action(A.done, "Done"), action(A.notNow, "Tomorrow"), action(A.snooze, "Snooze 1 h")]),
      category(C.lastDay, [action(A.done, "Done"), action(A.snooze, "Snooze 1 h")]),
      category(C.routine, [action(A.done, "Done"), action(A.skip, "Skip today"), action(A.later, "Later")]),
      category(C.shutdown, [action(A.moveAll, "Move all to tomorrow")]),
      category(C.journal, [action(A.write, "Write", options: .foreground), action(A.notTonight, "Not tonight")]),
      category(C.undo, [action(A.undo, "Undo")]),
      category(C.plan, [action(A.book, "Book")]),
      category(C.focus, [action(A.start, "Start", options: .foreground), action(A.notNow, "Not now")]),
      category(C.followUp, [action(A.sayIt, "Say it", options: .foreground), action(A.nothing, "Nothing")]),
      category(C.standup, [action(A.open, "Open", options: .foreground), action(A.later, "Later")]),
    ]
  }

  /// Shows Serenity's own reminders while the app is in front, which on the Mac is most of the time.
  func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification
  ) async -> UNNotificationPresentationOptions {
    let id = notification.request.identifier
    let ownPrefixes = [TaskNotificationPlan.identifierPrefix, WeeklyReview.reminderPrefix, NudgePlan.prefix, "undo:"]
    return ownPrefixes.contains(where: id.hasPrefix) ? [.banner, .list, .sound] : []
  }

  func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
    let action = response.actionIdentifier
    var info: [String: String] = [:]
    for (key, value) in response.notification.request.content.userInfo {
      if let key = key as? String, let value = value as? String {
        info[key] = value
      }
    }
    await handle(action: action, info: info)
  }

  @MainActor
  private func handle(action: String, info: [String: String]) async {
    await appState?.handleNotificationResponse(action: action, info: info)
  }
}
