import Foundation

/// What the widgets and Lock Screen draw. The app writes it to the App Group; widgets never open the database.
struct PhoneWidgetSnapshot: Codable, Equatable {
  struct PlanRow: Codable, Equatable, Identifiable {
    var id: String
    var title: String
    var start: Date
    var isFocus: Bool
  }

  struct Routine: Codable, Equatable, Identifiable {
    var id: String
    var title: String
    var done: Bool
  }

  struct Goal: Codable, Equatable, Identifiable {
    var id: String
    var title: String
    var current: Double
    var target: Double
    var unit: String
    var status: String
    var isBehind: Bool
    /// Where an even pace puts it today, 0...1.
    var expectedFraction: Double?
    /// The one-tap amount, when it is logged by hand.
    var quickAmount: Double?
    var quickLabel: String?

    var fraction: Double { target > 0 ? min(max(current / target, 0), 1) : 0 }
  }

  struct Focus: Codable, Equatable {
    var id: String
    var title: String
    var caption: String
    var isPaused: Bool
    var isOpenEnded: Bool
    /// When it ends if it keeps running; nil while paused or open-ended.
    var endsAt: Date?
    /// When the clock would have started had there been no pauses; counts up for an open-ended session.
    var effectiveStart: Date
    /// Seconds left (or so far, open-ended) at the moment it was paused.
    var frozenSeconds: Double?
    var plannedSeconds: Double
  }

  /// The day as Today draws it: its hill, and what stands at a time.
  struct Day: Codable, Equatable {
    struct Slot: Codable, Equatable {
      var title: String
      var start: Date
      var end: Date
    }

    /// The hill's height every half hour, from `opens` to `closes`.
    var hill: [Double]
    var opens: Date
    var closes: Date
    var slots: [Slot]

    /// The figure over the hill, in the same words as Today's.
    func free(at date: Date) -> (minutes: Double, line: String) {
      if let now = slots.first(where: { $0.start <= date && $0.end > date }) { return (now.end.timeIntervalSince(date) / 60, "left of \(now.title)") }
      if let next = slots.first(where: { $0.start > date }) { return (next.start.timeIntervalSince(date) / 60, "free before \(next.title)") }
      return date < closes ? (closes.timeIntervalSince(date) / 60, "free for the rest of the day") : (0, "The day is over")
    }

    /// How far along the hill a moment is, 0 to 1.
    func along(_ date: Date) -> Double { min(max(date.timeIntervalSince(opens) / closes.timeIntervalSince(opens), 0), 1) }
  }

  var generatedAt: Date
  /// The routine day this was built for; a tick queued for another day is dropped.
  var dayKey: String
  var nextUp: [PlanRow]
  var laterCount: Int
  var inboxCount: Int
  var attentionLine: String?
  var routines: [Routine]
  var goals: [Goal]
  var focus: Focus?
  var day: Day?
  /// The app's own theme, so that a widget looks like the app.
  var theme: String?

  static let empty = PhoneWidgetSnapshot(
    generatedAt: .distantPast, dayKey: "", nextUp: [], laterCount: 0, inboxCount: 0,
    attentionLine: nil, routines: [], goals: [], focus: nil
  )

  var routinesDone: Int { routines.filter(\.done).count }

  /// The widget's own guess at the result, shown until the app applies the action and rewrites the snapshot.
  func applying(_ action: PhoneWidgetAction, now: Date = Date()) -> PhoneWidgetSnapshot {
    var copy = self
    switch action {
    case .setRoutine(let id, let dayKey, let done):
      guard dayKey == self.dayKey, let index = copy.routines.firstIndex(where: { $0.id == id }) else { return self }
      copy.routines[index].done = done
    case .logGoal(let id, let amount, _, _):
      guard let index = copy.goals.firstIndex(where: { $0.id == id }) else { return self }
      copy.goals[index].current += amount
    case .pauseFocus(let id):
      guard var focus, focus.id == id, !focus.isPaused else { return self }
      focus.frozenSeconds = focus.isOpenEnded ? now.timeIntervalSince(focus.effectiveStart) : (focus.endsAt ?? now).timeIntervalSince(now)
      focus.isPaused = true
      focus.endsAt = nil
      copy.focus = focus
    case .resumeFocus(let id):
      guard var focus, focus.id == id, focus.isPaused, let frozen = focus.frozenSeconds else { return self }
      if focus.isOpenEnded {
        focus.effectiveStart = now.addingTimeInterval(-frozen)
      } else {
        focus.endsAt = now.addingTimeInterval(frozen)
        focus.effectiveStart = now.addingTimeInterval(frozen - focus.plannedSeconds)
      }
      focus.isPaused = false
      focus.frozenSeconds = nil
      copy.focus = focus
    case .extendFocus(let id, let minutes):
      guard var focus, focus.id == id, !focus.isOpenEnded else { return self }
      let seconds = Double(minutes) * 60
      focus.plannedSeconds = max(60, focus.plannedSeconds + seconds)
      if let ends = focus.endsAt { focus.endsAt = ends.addingTimeInterval(seconds) }
      if let frozen = focus.frozenSeconds { focus.frozenSeconds = frozen + seconds }
      copy.focus = focus
    case .finishFocus(let id):
      guard focus?.id == id else { return self }
      copy.focus = nil
    }
    return copy
  }
}

/// A tap on a widget or Lock Screen control, waiting for the app to apply it.
enum PhoneWidgetAction: Codable, Equatable {
  /// Idempotent: the routine ends up done or not, whatever it was.
  case setRoutine(id: String, dayKey: String, done: Bool)
  case logGoal(id: String, amount: Double, at: Date, checkInID: String)
  case pauseFocus(id: String)
  case resumeFocus(id: String)
  case extendFocus(id: String, minutes: Int)
  case finishFocus(id: String)
}

/// Reads and writes the snapshot and the action queue in the App Group container.
struct PhoneWidgetStore {
  static let appGroup = "group.com.digitaltracer.serenity"
  static let widgetKinds = ["SerenityToday", "SerenityRoutines", "SerenityGoal", "SerenityCapture", "SerenityFocus"]

  let directory: URL?

  init(directory: URL? = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: PhoneWidgetStore.appGroup)) {
    self.directory = directory
  }

  private var snapshotURL: URL? { directory?.appendingPathComponent("widget-snapshot.json") }
  private var actionsURL: URL? { directory?.appendingPathComponent("widget-actions.json") }

  private static let encoder: JSONEncoder = {
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .secondsSince1970
    return encoder
  }()

  private static let decoder: JSONDecoder = {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .secondsSince1970
    return decoder
  }()

  func readSnapshot() -> PhoneWidgetSnapshot? {
    guard let url = snapshotURL, let data = try? Data(contentsOf: url) else { return nil }
    return try? Self.decoder.decode(PhoneWidgetSnapshot.self, from: data)
  }

  func writeSnapshot(_ snapshot: PhoneWidgetSnapshot) {
    guard let url = snapshotURL, let data = try? Self.encoder.encode(snapshot) else { return }
    coordinate(url, writing: true) { try? data.write(to: $0, options: .atomic) }
  }

  func pendingActions() -> [PhoneWidgetAction] {
    guard let url = actionsURL else { return [] }
    var actions: [PhoneWidgetAction] = []
    coordinate(url, writing: false) { url in
      guard let data = try? Data(contentsOf: url) else { return }
      actions = (try? Self.decoder.decode([PhoneWidgetAction].self, from: data)) ?? []
    }
    return actions
  }

  func enqueue(_ action: PhoneWidgetAction) {
    guard let url = actionsURL else { return }
    coordinate(url, writing: true) { url in
      var actions = (try? Data(contentsOf: url)).flatMap { try? Self.decoder.decode([PhoneWidgetAction].self, from: $0) } ?? []
      actions.append(action)
      if let data = try? Self.encoder.encode(actions) { try? data.write(to: url, options: .atomic) }
    }
  }

  /// Hands back the queue and empties it in one step, so a tap made meanwhile is not lost.
  func drainActions() -> [PhoneWidgetAction] {
    guard let url = actionsURL else { return [] }
    var drained: [PhoneWidgetAction] = []
    coordinate(url, writing: true) { url in
      guard let data = try? Data(contentsOf: url) else { return }
      drained = (try? Self.decoder.decode([PhoneWidgetAction].self, from: data)) ?? []
      try? FileManager.default.removeItem(at: url)
    }
    return drained
  }

  private func coordinate(_ url: URL, writing: Bool, _ body: (URL) -> Void) {
    var error: NSError?
    let coordinator = NSFileCoordinator()
    if writing {
      coordinator.coordinate(writingItemAt: url, options: .forReplacing, error: &error, byAccessor: body)
    } else {
      coordinator.coordinate(readingItemAt: url, options: [], error: &error, byAccessor: body)
    }
  }
}
