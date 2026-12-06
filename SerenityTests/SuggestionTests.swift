import XCTest
@testable import SerenityMac

final class SuggestionTests: XCTestCase {
  private let now = Date(timeIntervalSince1970: 1_796_000_000)

  private func suggestion(_ id: String, daysAgo: Double = 0, source: Suggestion.Source = .slack, title: String? = nil) -> Suggestion {
    Suggestion(id: id, source: source, title: title ?? id, place: "#growth-alerts · Fri 4:12 PM", quote: "“can you look?”", due: nil, url: nil, createdAt: now.addingTimeInterval(-daysAgo * 86_400))
  }

  func testBuildDropsDecidedOldAndDuplicateItemsNewestFirst() {
    let list = SuggestionStore.build(
      slack: [suggestion("a", daysAgo: 1), suggestion("b", daysAgo: 20), suggestion("c", daysAgo: 2)],
      github: [suggestion("d", daysAgo: 0.5, source: .github), suggestion("a", daysAgo: 1)],
      decided: ["c"],
      now: now
    )
    XCTAssertEqual(list.map(\.id), ["d", "a"])
  }

  func testListIsCappedAndStaysFarUnderTheStoreLimit() {
    let long = String(repeating: "x", count: 400)
    let many = (0..<200).map { suggestion("s\($0)", daysAgo: Double($0) / 100, title: long) }
    let list = SuggestionStore.build(slack: many, github: [], decided: [], now: now)
    XCTAssertEqual(list.count, SuggestionStore.maxItems)
    XCTAssertLessThan(SuggestionStore.encodeList(list).utf8.count, 64 * 1024, "the store allows 1 MB in all")
    XCTAssertEqual(SuggestionStore.decodeList(SuggestionStore.encodeList(list)), list)
  }

  func testPendingLeavesOutAnsweredAndAlreadyAddedItems() {
    let list = [suggestion("a"), suggestion("b"), suggestion("c")]
    let pending = SuggestionStore.pending(list, decisions: ["a": .dismissed], existingTaskIDs: ["suggested-b"])
    XCTAssertEqual(pending.map(\.id), ["c"])
  }

  func testThePhonePrunesOnlyItsOwnDecisions() {
    let decisions: [String: SuggestionDecision] = ["a": .accepted, "gone": .dismissed]
    XCTAssertEqual(SuggestionStore.prunedDecisions(decisions, list: [suggestion("a")]), ["a": .accepted])
    XCTAssertEqual(SuggestionStore.decodeDecisions(SuggestionStore.encodeDecisions(decisions)), decisions)
  }

  func testOnlyPendingNewTaskProposalsFromSlackBecomeSuggestions() {
    let source = SlackProposalSource(channelID: "C1", channelName: "growth-alerts", messageTS: "1.0", threadTS: nil, author: "Sam", excerpt: "@you can you look at the new alert copy before Thursday?", permalink: "https://slack.example/p1")
    let create = SlackProposal(id: "p1", kind: .create, targetTaskID: nil, payload: SlackProposalPayload(title: "Review the alert copy"), confidence: 0.9, reason: nil, source: source, createdAt: now)
    let suggestion = SuggestionStore.fromSlack(create)
    XCTAssertEqual(suggestion?.id, "slack-p1")
    XCTAssertEqual(suggestion?.title, "Review the alert copy")
    XCTAssertEqual(suggestion?.quote, "“@you can you look at the new alert copy before Thursday?”")
    XCTAssertEqual(suggestion?.taskID, "suggested-slack-p1")
    XCTAssertTrue(suggestion?.place.hasPrefix("#growth-alerts · ") == true)

    var update = create
    update.kind = .update
    XCTAssertNil(SuggestionStore.fromSlack(update))
    var decided = create
    decided.status = .dismissed
    XCTAssertNil(SuggestionStore.fromSlack(decided))
  }

  func testOneTapForNewSuggestionsThenQuiet() {
    var preferences = NudgePreferences()
    preferences.suggestedTasks = true
    preferences.quieterWeekends = false
    let context = NudgePlan.Context(now: now, preferences: preferences, tasks: [], routines: [], routineChecks: [], journalEntries: [], focusBlocks: [], lastShutdownDay: nil)
    let items = [suggestion("a"), suggestion("b")]

    let nudge = NudgePlan.suggestionNudge(pending: items, firstSeen: ["a": now.addingTimeInterval(-30), "b": now], context)
    XCTAssertEqual(nudge?.title, "2 suggestions for you")
    XCTAssertEqual(nudge?.fireDate, now.addingTimeInterval(60))

    XCTAssertNil(NudgePlan.suggestionNudge(pending: items, firstSeen: ["a": now.addingTimeInterval(-13 * 3_600)], context))
    XCTAssertFalse(NudgePreferences().suggestedTasks)
  }
}

@MainActor
final class GitHubSuggestionTests: XCTestCase {
  func testReviewRequestsAndAssignmentsBecomeSuggestions() async throws {
    let store = KeychainSecretStore(service: "test.github.suggestions", backend: TestSecretBackend())
    var queries: [String] = []
    let service = GitHubIntegrationService(secretStore: store, requestHandler: { request in
      if request.url?.path == "/user" {
        return (#"{"login":"me"}"#.data(using: .utf8)!, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
      }
      let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "q" }?.value ?? ""
      queries.append(query)
      let body = #"""
      {"items":[{"id":7,"title":"Fix lead dedupe on merge","body":null,"state":"open","html_url":"https://github.com/o/udp-backend/pull/7",
        "created_at":"2026-12-05T10:00:00Z","updated_at":"2026-12-06T10:00:00Z","repository_url":"https://api.github.com/repos/o/udp-backend"}]}
      """#
      return (body.data(using: .utf8)!, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    })
    _ = try await service.addToken("ghp_x", displayName: nil)

    let items = try await service.fetchSuggestions()

    XCTAssertEqual(queries, ["is:pr is:open review-requested:me", "is:pr is:open assignee:me -author:me"])
    XCTAssertEqual(items.map(\.id), ["github-7-review", "github-7-assigned"])
    XCTAssertEqual(items.first?.title, "Review “Fix lead dedupe on merge”")
    XCTAssertEqual(items.first?.place, "udp-backend · review requested")
    XCTAssertNotNil(items.first?.due)
    XCTAssertNil(items.last?.due)
  }
}

private final class TestSecretBackend: SecretStorageBackend {
  private var values: [String: Data] = [:]
  func set(service: String, key: String, data: Data) throws { values["\(service):\(key)"] = data }
  func get(service: String, key: String) throws -> Data? { values["\(service):\(key)"] }
  func delete(service: String, key: String) throws { values.removeValue(forKey: "\(service):\(key)") }
  func contains(service: String, key: String) throws -> Bool { values["\(service):\(key)"] != nil }
}
