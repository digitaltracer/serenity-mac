import Foundation

extension AppState {
  private static let macDecidedKey = "serenity.suggestions.decided"
  private static let firstSeenKey = "serenity.suggestions.firstSeen"

  /// What to show in Suggested on this device.
  var pendingSuggestions: [Suggestion] {
    guard nudgePreferences.suggestedTasks else { return [] }
    let decided = Set(macDecidedSuggestions.keys)
    return SuggestionStore.pending(suggestions, decisions: phoneSuggestionDecisions, existingTaskIDs: Set(tasks.map(\.id)))
      .filter { !decided.contains($0.id) }
  }

  private var macDecidedSuggestions: [String: Double] {
    UserDefaults.standard.dictionary(forKey: Self.macDecidedKey) as? [String: Double] ?? [:]
  }

  private func saveMacDecided(_ decided: [String: Double]) {
    let keep = Date().addingTimeInterval(-30 * 86_400).timeIntervalSince1970
    UserDefaults.standard.set(decided.filter { $0.value > keep }, forKey: Self.macDecidedKey)
  }

  func acceptSuggestion(_ suggestion: Suggestion) async {
    if !tasks.contains(where: { $0.id == suggestion.taskID }) {
      let description = [suggestion.quote, suggestion.url].compactMap { $0 }.joined(separator: "\n\n")
      _ = await createTask(
        title: suggestion.title,
        priority: .medium,
        dueDate: suggestion.due,
        tags: ["suggested", suggestion.source.rawValue],
        subtaskTitles: [],
        description: description,
        id: suggestion.taskID
      )
    }
    await record(.accepted, for: suggestion)
    offerUndo("Added “\(suggestion.title)”") { [weak self] in
      await self?.deleteTask(id: suggestion.taskID)
      await self?.forgetDecision(for: suggestion)
    }
  }

  func dismissSuggestion(_ suggestion: Suggestion) async {
    await record(.dismissed, for: suggestion)
    offerUndo("Dismissed “\(suggestion.title)”") { [weak self] in
      await self?.forgetDecision(for: suggestion)
    }
  }

  private func record(_ decision: SuggestionDecision, for suggestion: Suggestion) async {
    #if os(macOS)
    var decided = macDecidedSuggestions
    decided[suggestion.id] = Date().timeIntervalSince1970
    saveMacDecided(decided)
    if suggestion.source == .slack {
      await markSlackProposal(id: String(suggestion.id.dropFirst("slack-".count)), status: decision == .accepted ? .accepted : .dismissed)
    }
    rebuildSuggestions()
    #else
    var decisions = phoneSuggestionDecisions
    decisions[suggestion.id] = decision
    phoneSuggestionDecisions = decisions
    SettingsSyncCoordinator.shared.setSyncable(SuggestionStore.encodeDecisions(decisions), forKey: SuggestionStore.phoneDecisionsKey)
    #endif
    syncTaskNotifications()
  }

  private func forgetDecision(for suggestion: Suggestion) async {
    #if os(macOS)
    var decided = macDecidedSuggestions
    decided.removeValue(forKey: suggestion.id)
    saveMacDecided(decided)
    if suggestion.source == .slack {
      await markSlackProposal(id: String(suggestion.id.dropFirst("slack-".count)), status: .pending)
    }
    rebuildSuggestions()
    #else
    var decisions = phoneSuggestionDecisions
    decisions.removeValue(forKey: suggestion.id)
    phoneSuggestionDecisions = decisions
    SettingsSyncCoordinator.shared.setSyncable(SuggestionStore.encodeDecisions(decisions), forKey: SuggestionStore.phoneDecisionsKey)
    #endif
    objectWillChange.send()
  }

  /// The Mac alone writes the list: Slack proposals waiting for review plus GitHub, minus anything decided anywhere.
  func rebuildSuggestions(now: Date = Date()) {
    #if os(macOS)
    guard nudgePreferences.suggestedTasks else { return }
    let decided = Set(macDecidedSuggestions.keys).union(phoneSuggestionDecisions.keys)
    let list = SuggestionStore.build(
      slack: slackProposals.compactMap { SuggestionStore.fromSlack($0) },
      github: githubSuggestions,
      decided: decided,
      now: now
    )
    guard list != suggestions else { return }
    suggestions = list
    SettingsSyncCoordinator.shared.setSyncable(SuggestionStore.encodeList(list), forKey: SuggestionStore.listKey)
    syncTaskNotifications()
    #endif
  }

  /// A remote change to either key: the Mac folds in the iPhone's answers, the iPhone tidies its own key.
  func suggestionStoreChanged() {
    suggestions = SuggestionStore.decodeList(UserDefaults.standard.string(forKey: SuggestionStore.listKey))
    phoneSuggestionDecisions = SuggestionStore.decodeDecisions(UserDefaults.standard.object(forKey: SuggestionStore.phoneDecisionsKey))
    #if os(macOS)
    Task {
      var decided = macDecidedSuggestions
      for (id, decision) in phoneSuggestionDecisions where decided[id] == nil {
        decided[id] = Date().timeIntervalSince1970
        if id.hasPrefix("slack-") {
          await markSlackProposal(id: String(id.dropFirst("slack-".count)), status: decision == .accepted ? .accepted : .dismissed)
        }
      }
      saveMacDecided(decided)
      rebuildSuggestions()
    }
    #else
    let pruned = SuggestionStore.prunedDecisions(phoneSuggestionDecisions, list: suggestions)
    if pruned != phoneSuggestionDecisions, !suggestions.isEmpty {
      phoneSuggestionDecisions = pruned
      SettingsSyncCoordinator.shared.setSyncable(SuggestionStore.encodeDecisions(pruned), forKey: SuggestionStore.phoneDecisionsKey)
    }
    #endif
    syncTaskNotifications()
  }

  /// Records when this device first saw each suggestion, for the one-time tap about new ones.
  func suggestionFirstSeen(now: Date = Date()) -> [String: Date] {
    var seen = (UserDefaults.standard.dictionary(forKey: Self.firstSeenKey) as? [String: Double] ?? [:])
    let pending = pendingSuggestions
    var changed = false
    for suggestion in pending where seen[suggestion.id] == nil {
      seen[suggestion.id] = now.timeIntervalSince1970
      changed = true
    }
    let live = Set(suggestions.map(\.id))
    let kept = seen.filter { live.contains($0.key) }
    if changed || kept.count != seen.count {
      UserDefaults.standard.set(kept, forKey: Self.firstSeenKey)
    }
    return kept.mapValues { Date(timeIntervalSince1970: $0) }
  }
}
