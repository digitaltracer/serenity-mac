import Foundation

/// What Settings says about keys and connections, for both devices.
enum SettingsWords {
  static func name(_ provider: AICredentialProvider) -> String {
    switch provider {
    case .openai: "OpenAI"
    case .gemini: "Gemini"
    case .anthropic: "Anthropic"
    case .nvidia: "NVIDIA NIM"
    case .custom: "Custom"
    }
  }

  static let providers: [AICredentialProvider] = [.anthropic, .openai, .gemini, .nvidia, .custom]

  /// The provider, or for one's own service where it is.
  static func place(_ key: AICredentialEntity) -> String {
    guard key.provider == .custom, let domain = AIWorkflowService.decodeCredentialBaseURL(from: key.metadataJSON),
          let host = URL(string: AIProviderEndpoint.normalizedCustomBase(domain) ?? "")?.host
    else { return name(key.provider) }
    return host
  }

  /// The models a key can use: its own list, or the known ones. The empty one stands for the default.
  static func models(_ key: AICredentialEntity, catalogue: [AICredentialProvider: [String]]) -> [(title: String, value: String)] {
    let list = AICredentialModelList(metadataJSON: key.metadataJSON)
    let standard = AIProviderModelCatalog.defaultModel(for: key.provider, verifiedModels: list.models)
    var all = [(standard.isEmpty ? "Default" : "Default, \(standard)", "")]
    if let chosen = key.modelPreference, !chosen.isEmpty, !list.models.isEmpty, !list.offers(chosen) { all.append(("\(chosen), no longer offered", chosen)) }
    let known = list.models.isEmpty ? catalogue[key.provider] ?? [] : list.models.filter { list.isNew($0) } + list.models.filter { !list.isNew($0) }
    all += known.map { (list.isNew($0) ? "\($0), new" : $0, $0) }
    if let chosen = key.modelPreference, !chosen.isEmpty, !all.contains(where: { $0.1 == chosen }) { all.append((chosen, chosen)) }
    return all
  }

  static func title(_ model: VoiceTranscriptionModel) -> String {
    switch model {
    case .gpt4oTranscribe: "Most accurate"
    case .gpt4oMiniTranscribe: "Faster and cheaper"
    case .whisper: "Whisper"
    }
  }

  /// Where a recording goes, and who sorts what was said.
  static func voicePrivacy(key: AICredentialEntity?, sorter: AICredentialEntity?, device: String) -> String {
    let sorting = sorter.map { "\($0.provider == .custom ? $0.name : name($0.provider)) sorts the words into tasks and notes." } ?? "The words are sorted into tasks and notes on \(device)."
    return (key.map { "Recordings go to \($0.name) and are deleted from \(device) straight after. " } ?? "Recordings stay on \(device) and are deleted straight after. ") + sorting
  }

  static let leads: [(title: String, value: Int)] = [("At the due time", 0), ("5 minutes before", 5), ("15 minutes before", 15), ("1 hour before", 60)]
  static let polls: [(title: String, value: Int)] = [("Every 5 minutes", 5), ("Every 15 minutes", 15), ("Every 30 minutes", 30), ("Every hour", 60)]

  static func ago(_ date: Date?) -> String? {
    guard let date else { return nil }
    return abs(date.timeIntervalSinceNow) < 60 ? "just now" : date.formatted(.relative(presentation: .named))
  }
}

/// A service Serenity is joined to, and how that stands.
struct Connection: Identifiable, Equatable {
  enum Service: String, CaseIterable { case google, github, slack, iCloud }

  let service: Service
  let name: String
  let line: String
  var isProblem = false
  let isConnected: Bool
  /// Can be joined in this build.
  var isPossible = true
  var id: Service { service }
}

extension AppState {
  var connections: [Connection] {
    let google = googleIntegrationState, github = githubIntegrationState, slack = slackIntegrationState
    func line(_ parts: String?...) -> String { parts.compactMap { $0 }.joined(separator: ", ") }
    func checked(_ date: Date?, _ isOn: Bool) -> String { isOn ? SettingsWords.ago(date).map { "checked \($0)" } ?? "not checked yet" : "not checking" }

    let calendar = Connection(service: .google, name: "Google Calendar",
      line: google.lastError ?? (!googleCalendarConfigured ? "Not set up in this build" : google.connected ? line(google.userEmail ?? "Connected", checked(google.lastSyncAt, google.syncEnabled)) : "Meetings come in by themselves"),
      isProblem: google.lastError != nil, isConnected: google.connected, isPossible: googleCalendarConfigured)
    let count = github.tokens.count
    let code = Connection(service: .github, name: "GitHub",
      line: github.lastError ?? (count == 0 ? "Reviews asked of you become tasks" : line(count == 1 ? "1 token" : "\(count) tokens", checked(github.lastSyncAt, github.syncEnabled))),
      isProblem: github.lastError != nil, isConnected: count > 0)
    let watched = slackChannelsWatched
    let chat = Connection(service: .slack, name: "Slack",
      line: slack.lastError ?? (!slackConfigured ? "Not set up in this build" : slack.connected ? line(slack.teamName ?? "Connected", watched > 0 ? "\(watched) channel\(watched == 1 ? "" : "s")" : nil, checked(slack.lastSyncAt, slack.syncEnabled)) : "Suggests tasks from your messages. You decide on each"),
      isProblem: slack.lastError != nil, isConnected: slack.connected, isPossible: slackConfigured)

    let cloud: (line: String, isProblem: Bool) = switch iCloudSyncState {
    case .idle: ("Keeps your devices the same", false)
    case .syncing: ("Bringing your devices in step", false)
    case .succeeded(let date, let pending, let aside):
      (line("In step \(SettingsWords.ago(date) ?? "")", pending > 0 ? "\(pending) waiting" : nil, aside > 0 ? "\(aside) could not be applied" : nil), aside > 0)
    case .unavailable(let reason, _): (reason, true)
    case .failed(let message): (message, true)
    }
    return [calendar, code, chat, Connection(service: .iCloud, name: "iCloud", line: cloud.line, isProblem: cloud.isProblem, isConnected: !cloud.isProblem)]
  }
}

/// A key while it is added.
struct KeyForm: Equatable {
  enum Check: Equatable { case none, checking, good(models: [String]), bad(String) }

  var provider = AICredentialProvider.anthropic { didSet { if provider != oldValue { (check, model) = (.none, "") } } }
  var domain = "" { didSet { if domain != oldValue { check = .none } } }
  var key = "" { didSet { if key != oldValue { check = .none } } }
  var model = ""
  var name = ""
  var check = Check.none

  var isComplete: Bool { !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && (provider != .custom || !domain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) }
  private var typedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

  /// Two keys of one provider cannot share a name.
  func isTaken(besides keys: [AICredentialEntity]) -> Bool { keys.contains { $0.provider == provider && $0.name == typedName } }

  /// The name typed, or the provider's with a number when there is one already.
  func savedName(besides keys: [AICredentialEntity]) -> String {
    guard typedName.isEmpty else { return typedName }
    let taken = Set(keys.filter { $0.provider == provider }.map(\.name)), first = SettingsWords.name(provider)
    return taken.contains(first) ? (2...).lazy.map { "\(first) \($0)" }.first { !taken.contains($0) } ?? first : first
  }

  var models: [String] { if case .good(let models) = check { models } else { [] } }
}

extension AppState {
  func check(_ form: KeyForm) async -> KeyForm.Check {
    do {
      return .good(models: try await validateAICredentialKey(provider: form.provider, apiKey: form.key.trimmingCharacters(in: .whitespacesAndNewlines), baseURL: form.domain))
    } catch {
      return .bad((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
    }
  }

  /// Whether the key was added.
  func add(_ form: KeyForm) async -> Bool {
    let known = Set(aiCredentials.map(\.id))
    _ = await addAICredential(provider: form.provider, name: form.savedName(besides: aiCredentials), apiKey: form.key, modelPreference: form.model.isEmpty ? nil : form.model, availableModels: form.models.isEmpty ? nil : form.models, baseURL: form.domain)
    return aiCredentials.contains { !known.contains($0.id) }
  }
}
