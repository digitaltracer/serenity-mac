import Foundation

/// The phone's four tabs. `AppState.selectedSection` stays the route; a tab is derived from it.
enum SerenityPhoneTab: String, CaseIterable, Identifiable {
  case home
  case actionHub
  case goals
  case journal

  var id: String { rawValue }

  var rootSection: AppSection {
    switch self {
    case .home: return .home
    case .actionHub: return .actionHub
    case .goals: return .goals
    case .journal: return .journal
    }
  }

  var title: String {
    switch self {
    case .home: return "Today"
    case .actionHub: return "Tasks"
    case .goals: return "Goals"
    case .journal: return "Journal"
    }
  }

  var systemImage: String {
    switch self {
    case .home: return "sun.max"
    case .actionHub: return "checklist"
    case .goals: return "target"
    case .journal: return "book.closed"
    }
  }

  /// Projects belong under Tasks; every section without a tab is one push from Today.
  static func containing(_ section: AppSection?) -> SerenityPhoneTab {
    switch section {
    case .actionHub, .projects: return .actionHub
    case .goals: return .goals
    case .journal: return .journal
    default: return .home
    }
  }

  /// The section a tab pushes on top of its root, if the route is one of its pushes.
  static func pushedSection(for tab: SerenityPhoneTab, selected: AppSection?) -> AppSection? {
    guard let selected, containing(selected) == tab, selected != tab.rootSection else { return nil }
    return selected
  }
}

/// What the More button on Today lists, in order. Board setup, integrations setup, Cost Center,
/// databases and the Claude connection stay on the Mac.
enum PhoneMoreMenu {
  static let sections: [AppSection] = [.routines, .review, .standup, .integrations, .settings]

  static func detail(for section: AppSection) -> String {
    switch section {
    case .routines: return "Streaks, skip, edit"
    case .review: return "Last week, step by step"
    case .standup: return "Today's script, read only"
    case .integrations: return "Status; set up on the Mac"
    case .settings: return "Appearance, App Lock, iCloud, AI keys"
    default: return ""
    }
  }
}

/// Tap versus hold-to-talk on the capture button, with slide-away-to-cancel.
struct CaptureHoldTracker: Equatable {
  enum Outcome: Equatable {
    case tap
    case finish
    case cancel
    case none
  }

  static let holdDelay: TimeInterval = 0.25
  static let cancelDistance: Double = 90

  private(set) var pressedAt: Date?
  private(set) var holding = false
  private(set) var armedToCancel = false

  var isPressed: Bool { pressedAt != nil }

  mutating func press(at date: Date) {
    guard pressedAt == nil else { return }
    pressedAt = date
    holding = false
    armedToCancel = false
  }

  /// True once, when a press has lasted long enough to start listening.
  mutating func holdBegins(at date: Date) -> Bool {
    guard let pressedAt, !holding, date.timeIntervalSince(pressedAt) >= Self.holdDelay else { return false }
    holding = true
    return true
  }

  mutating func move(width: Double, height: Double) {
    guard holding else { return }
    armedToCancel = (width * width + height * height).squareRoot() > Self.cancelDistance
  }

  mutating func release() -> Outcome {
    defer {
      pressedAt = nil
      holding = false
      armedToCancel = false
    }
    guard pressedAt != nil else { return .none }
    guard holding else { return .tap }
    return armedToCancel ? .cancel : .finish
  }
}

/// Where a typed phone capture goes: commands and `journal:` behave as on the Mac,
/// everything else is sorted into "what Serenity heard".
enum PhoneCaptureRoute: Equatable {
  case command
  case review

  static func route(_ text: String) -> PhoneCaptureRoute {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.lowercased().hasPrefix("journal:") { return .command }
    do {
      return try CaptureCommandParser.parse(trimmed) == nil ? .review : .command
    } catch {
      // A malformed /slack or /github line still belongs to the command path, which explains the problem.
      return .command
    }
  }
}

/// serenity:// links from widgets, the Lock Screen and notifications.
enum PhoneDeepLink: Equatable {
  case capture(voice: Bool)
  case today
  case focus
  case routines
  case goal(String?)

  init?(_ url: URL) {
    guard url.scheme == "serenity" else { return nil }
    let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
    switch url.host {
    case "capture":
      self = .capture(voice: items.contains { $0.name == "voice" && $0.value == "1" })
    case "today", nil:
      self = .today
    case "focus":
      self = .focus
    case "routines":
      self = .routines
    case "goals":
      self = .goal(items.first { $0.name == "id" }?.value)
    default:
      return nil
    }
  }
}
