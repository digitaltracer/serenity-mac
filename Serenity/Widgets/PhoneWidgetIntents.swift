import AppIntents
import WidgetKit

/// Runs a widget or Lock Screen tap. In the app process the app applies it straight away; in the
/// widget process it is queued in the App Group for the app, and the snapshot shows the result meanwhile.
enum PhoneIntentBridge {
  /// Set by the app at launch. Nil in the widget extension.
  nonisolated(unsafe) static var apply: ((PhoneWidgetAction) async -> Void)?

  static func perform(_ action: PhoneWidgetAction) async {
    let store = PhoneWidgetStore()
    if let snapshot = store.readSnapshot() {
      store.writeSnapshot(snapshot.applying(action))
    }
    if let apply {
      await apply(action)
    } else {
      store.enqueue(action)
    }
    WidgetCenter.shared.reloadAllTimelines()
  }
}

struct SetRoutineIntent: AppIntent {
  static var title: LocalizedStringResource = "Tick a routine"
  static var isDiscoverable = false

  @Parameter(title: "Routine") var routineID: String
  @Parameter(title: "Day") var dayKey: String
  @Parameter(title: "Done") var done: Bool

  init() {}

  init(routineID: String, dayKey: String, done: Bool) {
    self.routineID = routineID
    self.dayKey = dayKey
    self.done = done
  }

  func perform() async throws -> some IntentResult {
    await PhoneIntentBridge.perform(.setRoutine(id: routineID, dayKey: dayKey, done: done))
    return .result()
  }
}

struct LogGoalIntent: AppIntent {
  static var title: LocalizedStringResource = "Log goal progress"
  static var isDiscoverable = false

  @Parameter(title: "Goal") var goalID: String
  @Parameter(title: "Amount") var amount: Double

  init() {}

  init(goalID: String, amount: Double) {
    self.goalID = goalID
    self.amount = amount
  }

  func perform() async throws -> some IntentResult {
    await PhoneIntentBridge.perform(.logGoal(id: goalID, amount: amount, at: Date(), checkInID: UUID().uuidString))
    return .result()
  }
}

/// Pause, resume, five more minutes or finish. A LiveActivityIntent, so it runs in the app's process.
struct FocusControlIntent: LiveActivityIntent {
  enum Command: String, AppEnum {
    case pause
    case resume
    case extend
    case finish

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Focus control"
    static var caseDisplayRepresentations: [Command: DisplayRepresentation] = [
      .pause: "Pause",
      .resume: "Resume",
      .extend: "Five more minutes",
      .finish: "Finish",
    ]
  }

  static var title: LocalizedStringResource = "Control the focus session"
  static var isDiscoverable = false

  @Parameter(title: "Session") var blockID: String
  @Parameter(title: "Command") var command: Command

  init() {}

  init(blockID: String, command: Command) {
    self.blockID = blockID
    self.command = command
  }

  func perform() async throws -> some IntentResult {
    let action: PhoneWidgetAction
    switch command {
    case .pause: action = .pauseFocus(id: blockID)
    case .resume: action = .resumeFocus(id: blockID)
    case .extend: action = .extendFocus(id: blockID, minutes: 5)
    case .finish: action = .finishFocus(id: blockID)
    }
    await PhoneIntentBridge.perform(action)
    return .result()
  }
}
