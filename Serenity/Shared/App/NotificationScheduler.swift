import Foundation
import UserNotifications

/// Anything that wants to tap the user on the shoulder. Tasks are the first
/// client; habit check-ins are the intended second, which is why nothing here
/// mentions tasks.
struct NotifiableOccurrence: Equatable, Identifiable {
  var id: String
  var fireDate: Date
  let title: String
  let body: String?
  var category: String? = nil
  var userInfo: [String: String] = [:]

  var isInFuture: Bool { fireDate > Date() }
}

/// The subset of `UNUserNotificationCenter` this needs, so reconciliation is
/// testable without the real notification service.
protocol NotificationCenterAdapter: Sendable {
  func pendingIdentifiers() async -> Set<String>
  func schedule(_ occurrence: NotifiableOccurrence) async
  func cancel(identifiers: [String]) async
  /// Fires now rather than on a schedule, replacing any earlier notification
  /// with the same identifier. The reconcile-diff model does not fit something
  /// that fires once, immediately.
  func postNow(id: String, title: String, body: String?) async
}

/// Diffs the occurrences that *should* exist against those already scheduled.
/// Cancellation falls out of the diff, so callers never have to remember to
/// unschedule when something is completed, deleted, or rescheduled — they just
/// stop including it.
actor NotificationScheduler {
  private let center: NotificationCenterAdapter

  init(center: NotificationCenterAdapter) {
    self.center = center
  }

  struct Reconciliation: Equatable {
    var added: [String] = []
    var cancelled: [String] = []
    var unchanged: [String] = []
  }

  @discardableResult
  func reconcile(_ desired: [NotifiableOccurrence]) async -> Reconciliation {
    // A past fire date would either fire immediately or be dropped; either way
    // it is noise rather than a reminder.
    let upcoming = desired.filter(\.isInFuture)
    let desiredIDs = Set(upcoming.map(\.id))
    let pending = await center.pendingIdentifiers()

    var result = Reconciliation()

    let stale = pending.subtracting(desiredIDs)
    if !stale.isEmpty {
      await center.cancel(identifiers: Array(stale))
      result.cancelled = stale.sorted()
    }

    for occurrence in upcoming {
      if pending.contains(occurrence.id) {
        result.unchanged.append(occurrence.id)
      } else {
        await center.schedule(occurrence)
        result.added.append(occurrence.id)
      }
    }

    result.unchanged.sort()
    result.added.sort()
    return result
  }
}

/// A deadline you are reminded of every day until it is done. Kept as a tag, like a length, so it needs
/// no new column and syncs with the task. The task's own day is the last one.
enum DailyReminder {
  static let tag = "remind-daily"
  /// A deadline further away stays quiet until this many days before it.
  static let longestRun = 14

  static func isOn(_ task: TaskEntity) -> Bool { task.tags.contains(tag) }

  static func tags(_ tags: [String], isOn: Bool) -> [String] { tags.filter { $0 != tag } + (isOn ? [tag] : []) }

  /// "Every day until Mon 11 Jan", or nil when no day is left to remind on before the last one.
  static func words(until last: Date?, now: Date = Date(), calendar: Calendar = .current) -> String? {
    guard let last, let away = days(from: now, to: last, calendar: calendar), away > 0 else { return nil }
    guard away > longestRun, let first = calendar.date(byAdding: .day, value: -longestRun, to: last) else {
      return "Every day until \(away == 1 ? "tomorrow" : short(last))"
    }
    return "Every day from \(short(first)) until \(short(last))"
  }

  static func body(on day: Date, until last: Date, calendar: Calendar = .current) -> String {
    let left = days(from: day, to: last, calendar: calendar) ?? 0
    return left == 1 ? "Tomorrow is the last day" : "\(left) days left, until \(short(last))"
  }

  /// Its "Tomorrow" button leaves the deadline where it is, and the last day offers none.
  static func category(for task: TaskEntity, on day: Date, calendar: Calendar = .current) -> String? {
    if WeeklyRecap.isCalendarEvent(task) { return nil }
    guard isOn(task), let due = task.dueDate else { return NudgePlan.Category.task }
    return (days(from: day, to: due, calendar: calendar) ?? 0) > 0 ? NudgePlan.Category.daily : NudgePlan.Category.lastDay
  }

  private static func days(from day: Date, to last: Date, calendar: Calendar) -> Int? {
    calendar.dateComponents([.day], from: calendar.startOfDay(for: day), to: calendar.startOfDay(for: last)).day
  }

  private static func short(_ day: Date) -> String { day.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)) }
}

enum TaskNotificationPlan {
  static let identifierPrefix = "task:"

  /// A date-only due date carries no meaningful time — firing at midnight would
  /// be worse than useless, so those land at `defaultHour` instead.
  static func occurrences(
    for tasks: [TaskEntity],
    leadMinutes: Int = 0,
    defaultHour: Int = 9,
    calendar: Calendar = .current
  ) -> [NotifiableOccurrence] {
    tasks.flatMap { task -> [NotifiableOccurrence] in
      guard !task.completed, let dueDate = task.dueDate else { return [] }

      let components = calendar.dateComponents([.hour, .minute], from: dueDate)
      let isDateOnly = (components.hour ?? 0) == 0 && (components.minute ?? 0) == 0
      let anchor = isDateOnly
        ? calendar.date(bySettingHour: defaultHour, minute: 0, second: 0, of: dueDate) ?? dueDate
        : dueDate

      let fireDate = calendar.date(byAdding: .minute, value: -leadMinutes, to: anchor) ?? anchor

      let isDaily = DailyReminder.isOn(task)
      let last = NotifiableOccurrence(
        id: identifierPrefix + task.id,
        fireDate: fireDate,
        title: task.title,
        body: isDateOnly ? (isDaily ? "Today is the last day" : "Due today") : "Due \(dueDate.formatted(date: .omitted, time: .shortened))",
        category: DailyReminder.category(for: task, on: dueDate, calendar: calendar),
        userInfo: [NudgePlan.Info.kind: NudgePlan.Kind.task.rawValue, NudgePlan.Info.target: task.id]
      )
      guard isDaily else { return [last] }
      let before = (1...DailyReminder.longestRun).compactMap { back -> NotifiableOccurrence? in
        guard let day = calendar.date(byAdding: .day, value: -back, to: dueDate),
              let fire = calendar.date(bySettingHour: defaultHour, minute: 0, second: 0, of: day)
        else { return nil }
        return NotifiableOccurrence(
          id: "\(identifierPrefix)\(task.id):daily:\(RoutineDay.key(for: calendar.startOfDay(for: day), calendar: calendar))",
          fireDate: fire,
          title: task.title,
          body: DailyReminder.body(on: day, until: dueDate, calendar: calendar),
          category: DailyReminder.category(for: task, on: day, calendar: calendar),
          userInfo: last.userInfo
        )
      }
      return before + [last]
    }
  }
}

/// Wraps the real notification centre. Only the identifiers this app owns are
/// touched, so a stray identifier from elsewhere is never cancelled.
struct SystemNotificationCenter: NotificationCenterAdapter {
  /// `UNUserNotificationCenter.current()` raises when the host process is not a
  /// bundled app — which is exactly what the SwiftPM test runner is. Every entry
  /// point checks this so tests and previews degrade to a no-op rather than
  /// trapping.
  var isAvailable: Bool {
    Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier != nil
  }

  func authorizationGranted() async -> Bool {
    guard isAvailable else { return false }
    let center = UNUserNotificationCenter.current()
    let settings = await center.notificationSettings()

    switch settings.authorizationStatus {
    case .authorized, .provisional:
      return true
    case .notDetermined:
      return (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
    default:
      return false
    }
  }

  func pendingIdentifiers() async -> Set<String> {
    guard isAvailable else { return [] }
    let requests = await UNUserNotificationCenter.current().pendingNotificationRequests()
    return Set(
      requests
        .map(\.identifier)
        .filter {
          $0.hasPrefix(TaskNotificationPlan.identifierPrefix) || $0.hasPrefix(WeeklyReview.reminderPrefix) || $0.hasPrefix(NudgePlan.prefix)
        }
    )
  }

  func schedule(_ occurrence: NotifiableOccurrence) async {
    guard isAvailable else { return }
    let content = Self.content(for: occurrence)
    let components = Calendar.current.dateComponents(
      [.year, .month, .day, .hour, .minute],
      from: occurrence.fireDate
    )
    let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
    let request = UNNotificationRequest(identifier: occurrence.id, content: content, trigger: trigger)

    try? await UNUserNotificationCenter.current().add(request)
  }

  private static func content(for occurrence: NotifiableOccurrence) -> UNMutableNotificationContent {
    let content = UNMutableNotificationContent()
    content.title = occurrence.title
    if let body = occurrence.body {
      content.body = body
    }
    content.sound = .default
    if let category = occurrence.category {
      content.categoryIdentifier = category
    }
    content.userInfo = occurrence.userInfo
    return content
  }

  /// Fires a notification with buttons straight away, such as the Undo after a move.
  func postNow(_ occurrence: NotifiableOccurrence) async {
    guard isAvailable else { return }
    let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
    try? await UNUserNotificationCenter.current().add(
      UNNotificationRequest(identifier: occurrence.id, content: Self.content(for: occurrence), trigger: trigger)
    )
  }

  func cancel(identifiers: [String]) async {
    guard isAvailable else { return }
    UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: identifiers)
  }

  func postNow(id: String, title: String, body: String?) async {
    guard isAvailable else { return }
    let center = UNUserNotificationCenter.current()
    center.removeDeliveredNotifications(withIdentifiers: [id])

    let content = UNMutableNotificationContent()
    content.title = title
    if let body {
      content.body = body
    }
    content.sound = .default

    let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
    try? await center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
  }
}
