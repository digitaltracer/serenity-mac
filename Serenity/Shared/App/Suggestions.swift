import Foundation

/// Something aimed at you from Slack or GitHub, waiting for Add task or Dismiss.
struct Suggestion: Codable, Equatable, Identifiable {
  enum Source: String, Codable {
    case slack
    case github
  }

  let id: String
  let source: Source
  let title: String
  /// "#growth-alerts · Fri 4:12 PM" or "udp-backend · review requested".
  let place: String
  let quote: String?
  let due: Date?
  let url: String?
  let createdAt: Date

  /// The same on every device, so accepting on both still makes one task.
  var taskID: String { "suggested-\(id)" }
}

enum SuggestionDecision: String, Codable {
  case accepted
  case dismissed
}

/// The list lives in the iCloud key-value store. Only the Mac writes it; the iPhone writes its own
/// decisions under a second key, which the Mac folds in, so neither overwrites the other.
enum SuggestionStore {
  static let listKey = "serenity.suggestions.list"
  static let phoneDecisionsKey = "serenity.suggestions.phoneDecisions"
  static let maxItems = 30
  static let maxAgeDays = 14

  static func decodeList(_ stored: String?) -> [Suggestion] {
    guard let data = stored?.data(using: .utf8) else { return [] }
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .secondsSince1970
    return (try? decoder.decode([Suggestion].self, from: data)) ?? []
  }

  static func encodeList(_ list: [Suggestion]) -> String {
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .secondsSince1970
    encoder.outputFormatting = .sortedKeys
    return (try? encoder.encode(list)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
  }

  static func decodeDecisions(_ stored: Any?) -> [String: SuggestionDecision] {
    (stored as? [String: String] ?? [:]).compactMapValues(SuggestionDecision.init(rawValue:))
  }

  static func encodeDecisions(_ decisions: [String: SuggestionDecision]) -> [String: String] {
    decisions.mapValues(\.rawValue)
  }

  /// Newest first, nothing already decided, nothing older than two weeks, capped well under the store's limits.
  static func build(slack: [Suggestion], github: [Suggestion], decided: Set<String>, now: Date) -> [Suggestion] {
    let oldest = now.addingTimeInterval(-Double(maxAgeDays) * 86_400)
    var seen = Set<String>()
    return (slack + github)
      .filter { !decided.contains($0.id) && $0.createdAt >= oldest && seen.insert($0.id).inserted }
      .sorted { $0.createdAt > $1.createdAt }
      .prefix(maxItems)
      .map { $0 }
  }

  /// What still needs an answer on this device.
  static func pending(_ list: [Suggestion], decisions: [String: SuggestionDecision], existingTaskIDs: Set<String>) -> [Suggestion] {
    list.filter { decisions[$0.id] == nil && !existingTaskIDs.contains($0.taskID) }
  }

  /// The iPhone forgets decisions once the Mac has dropped those items.
  static func prunedDecisions(_ decisions: [String: SuggestionDecision], list: [Suggestion]) -> [String: SuggestionDecision] {
    let ids = Set(list.map(\.id))
    return decisions.filter { ids.contains($0.key) }
  }

  static func fromSlack(_ proposal: SlackProposal, calendar: Calendar = .current) -> Suggestion? {
    guard proposal.kind == .create, proposal.status == .pending else { return nil }
    let excerpt = proposal.source.excerpt.trimmingCharacters(in: .whitespacesAndNewlines)
    let title = (proposal.payload.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    guard !title.isEmpty || !excerpt.isEmpty else { return nil }
    let when = proposal.createdAt.formatted(.dateTime.weekday(.abbreviated).hour().minute())
    return Suggestion(
      id: "slack-\(proposal.id)",
      source: .slack,
      title: title.isEmpty ? excerpt : title,
      place: "#\(proposal.source.channelName) · \(when)",
      quote: excerpt.isEmpty ? nil : "“\(excerpt)”",
      due: proposal.payload.dueDate,
      url: proposal.source.permalink,
      createdAt: proposal.createdAt
    )
  }
}
