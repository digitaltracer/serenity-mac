import AVFoundation
import Foundation

enum AIWorkflowError: Error, LocalizedError, Equatable {
  case noCredentialConfigured
  case missingCredentialSecret(String)
  case credentialNotFound(String)
  case invalidQuickCaptureResponse(String)
  case invalidSlackResponse(String)
  case invalidCaptureDraftResponse(String)
  case invalidStandupResponse(String)
  case modelCannotReadPhotos(String)

  var errorDescription: String? {
    switch self {
    case .noCredentialConfigured:
      return "No enabled AI credential is configured. Add a provider key in Settings › AI Provider."
    case .missingCredentialSecret(let id):
      return "Credential \(id) is missing its keychain secret."
    case .credentialNotFound(let id):
      return "Credential \(id) was not found."
    case .invalidQuickCaptureResponse(let reason):
      return "AI quick capture response was invalid: \(reason)"
    case .invalidSlackResponse(let reason):
      return "AI Slack response was invalid: \(reason)"
    case .invalidCaptureDraftResponse(let reason):
      return "The drafted task came back unreadable: \(reason)"
    case .invalidStandupResponse(let reason):
      return "The stand-up came back unreadable: \(reason)"
    case .modelCannotReadPhotos(let model):
      return "\(model) can't read photos. Pick a model that can in Settings › AI Provider, then try again."
    }
  }
}

struct AIProviderModelCatalog {
  static let models: [AICredentialProvider: [String]] = [
    .openai: [
      "gpt-5.5",
      "gpt-5.5-pro",
      "gpt-5.4",
      "gpt-5.4-pro",
      "gpt-5.4-mini",
      "gpt-5.4-nano",
    ],
    .gemini: [
      "gemini-3-pro-preview",
      "gemini-3-flash-preview",
      "gemini-2.5-pro",
      "gemini-2.5-flash-preview-09-2025",
      "gemini-2.5-flash",
      "gemini-2.5-flash-lite",
    ],
    .nvidia: [
      "nvidia/nemotron-3.5-lightning-30b-a3b",
      "nvidia/nemotron-nano-3-30b-a3b",
      "nvidia/nemotron-3-super-120b-a12b",
      "nvidia/nemotron-3-ultra-550b-a55b",
      "openai/gpt-oss-120b",
      "deepseek-ai/deepseek-v4-flash-0731",
    ],
    .anthropic: [
      "claude-sonnet-5",
      "claude-opus-5-5",
      "claude-opus-5",
      "claude-fable-5-1",
      "claude-opus-4-8",
      "claude-opus-4-7",
      "claude-opus-4-6",
      "claude-sonnet-4-6",
      "claude-opus-4-5",
      "claude-sonnet-4-5",
      "claude-haiku-4-5",
    ],
  ]

  /// Each provider's list opens with Serenity's pick for these short classification calls, because
  /// providers sort verified lists by name — Anthropic's newest-first put a retired model on top.
  static func defaultModel(for provider: AICredentialProvider, verifiedModels: [String]) -> String {
    let catalog = models[provider] ?? []
    guard !verifiedModels.isEmpty else {
      return catalog.first ?? ""
    }
    let curated = catalog.first { candidate in
      verifiedModels.contains { $0.caseInsensitiveCompare(candidate) == .orderedSame }
    }
    return curated ?? verifiedModels[0]
  }

  static func verifiedModels(inMetadata metadataJSON: String) -> [String] {
    AICredentialModelList(metadataJSON: metadataJSON).models
  }
}

/// The models a key was last seen to offer, kept in the credential's metadata with when they
/// were fetched, so a refresh can say what is new and devices can keep the fresher list.
struct AICredentialModelList: Equatable {
  static let modelsKey = "availableModels"
  static let fetchedAtKey = "modelsFetchedAt"
  static let newModelsKey = "newModels"
  static let newModelsAtKey = "newModelsAt"
  /// How long models added by a refresh keep their "New" tag.
  static let newTagLifetime: TimeInterval = 30 * 86_400

  var models: [String]
  var fetchedAt: Date?
  var newModels: [String]
  var newModelsAt: Date?

  init(models: [String] = [], fetchedAt: Date? = nil, newModels: [String] = [], newModelsAt: Date? = nil) {
    self.models = models
    self.fetchedAt = fetchedAt
    self.newModels = newModels
    self.newModelsAt = newModelsAt
  }

  init(metadataJSON: String) {
    let object = Self.object(metadataJSON)
    models = (object[Self.modelsKey] as? [String])?
      .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? []
    fetchedAt = (object[Self.fetchedAtKey] as? Double).map(Date.init(timeIntervalSince1970:))
    newModels = object[Self.newModelsKey] as? [String] ?? []
    newModelsAt = (object[Self.newModelsAtKey] as? Double).map(Date.init(timeIntervalSince1970:))
  }

  /// The list a refresh just fetched. Models it adds to a list the key already had are tagged new;
  /// when nothing was added, the earlier tags stay.
  init(refreshed fetched: [String], previous: AICredentialModelList, now: Date) {
    let seconds = Date(timeIntervalSince1970: now.timeIntervalSince1970.rounded(.down))
    let known = Set(previous.models.map { $0.lowercased() })
    let added = previous.models.isEmpty ? [] : fetched.filter { !known.contains($0.lowercased()) }
    models = fetched
    fetchedAt = seconds
    if added.isEmpty {
      let present = Set(fetched.map { $0.lowercased() })
      newModels = previous.newModels.filter { present.contains($0.lowercased()) }
      newModelsAt = newModels.isEmpty ? nil : previous.newModelsAt
    } else {
      newModels = added
      newModelsAt = seconds
    }
  }

  var added: [String] { newModelsAt == fetchedAt ? newModels : [] }

  func isNew(_ model: String, now: Date = Date()) -> Bool {
    guard let newModelsAt, now.timeIntervalSince(newModelsAt) < Self.newTagLifetime else { return false }
    return newModels.contains { $0.caseInsensitiveCompare(model) == .orderedSame }
  }

  func offers(_ model: String) -> Bool {
    models.contains { $0.caseInsensitiveCompare(model) == .orderedSame }
  }

  func isStale(now: Date, maxAge: TimeInterval) -> Bool {
    guard let fetchedAt else { return true }
    return now.timeIntervalSince(fetchedAt) >= maxAge
  }

  func isFresher(than other: AICredentialModelList) -> Bool {
    (fetchedAt ?? .distantPast) > (other.fetchedAt ?? .distantPast)
  }

  /// The metadata with this list in place of whatever list it held; other keys are kept.
  func writing(into metadataJSON: String) -> String {
    var object = Self.object(metadataJSON)
    for key in [Self.modelsKey, Self.fetchedAtKey, Self.newModelsKey, Self.newModelsAtKey] {
      object.removeValue(forKey: key)
    }
    if !models.isEmpty { object[Self.modelsKey] = models }
    if let fetchedAt { object[Self.fetchedAtKey] = fetchedAt.timeIntervalSince1970 }
    if !newModels.isEmpty { object[Self.newModelsKey] = newModels }
    if let newModelsAt { object[Self.newModelsAtKey] = newModelsAt.timeIntervalSince1970 }
    guard !object.isEmpty,
          let data = try? JSONSerialization.data(withJSONObject: object, options: .sortedKeys),
          let json = String(data: data, encoding: .utf8) else { return "{}" }
    return json
  }

  static func object(_ json: String) -> [String: Any] {
    guard let data = json.data(using: .utf8),
          let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
    return object
  }
}

/// What refreshing a key's model list found.
struct AICredentialModelRefresh: Equatable {
  let models: [String]
  let added: [String]
  /// The key's chosen model, when the provider no longer lists it.
  let retiredSelection: String?
  /// The key had no stored list before, so nothing can be called new.
  let isFirstList: Bool
}

struct AICredentialSelectionResult {
  let credential: AICredentialEntity
  let apiKey: String
  let model: String
}

struct AIWorkflowSnapshot {
  let credentials: [AICredentialEntity]
  let settings: AISettingsEntity
  let usage: [AIUsageEntity]
  let modelRates: [AIModelRateEntity]
  let standups: [StandupEntity]
}

actor AIWorkflowService {
  typealias QuickCaptureGenerationHandler = (
    AIProviderEndpoint,
    String,
    String,
    String,
    String,
    [String: Any]
  ) async throws -> AIProviderTextGenerationResponse

  typealias PhotoGenerationHandler = (
    AIProviderEndpoint,
    String,
    String,
    String,
    String,
    [Data],
    [String: Any]
  ) async throws -> AIProviderTextGenerationResponse

  private let sqliteBackendAdapter: SQLiteBackendAdapter
  private let secretStore: KeychainSecretStore
  typealias ModelListFetcher = (AIProviderEndpoint, String) async throws -> [String]

  private let quickCaptureGenerator: QuickCaptureGenerationHandler
  private let photoGenerator: PhotoGenerationHandler
  private let modelFetcher: ModelListFetcher
  private var repositories: GRDBAIRepositorySet?
  private var pendingSyncStore: PendingSyncChangeStore?

  init(
    sqliteBackendAdapter: SQLiteBackendAdapter,
    secretStore: KeychainSecretStore = KeychainSecretStore(service: "com.digitaltracer.serenity.ai"),
    quickCaptureGenerator: @escaping QuickCaptureGenerationHandler = AIProviderAPIClient.generateQuickCaptureJSON,
    photoGenerator: @escaping PhotoGenerationHandler = AIProviderAPIClient.generateJSON,
    modelFetcher: @escaping ModelListFetcher = { try await AIProviderAPIClient.fetchModels(endpoint: $0, apiKey: $1) }
  ) {
    self.sqliteBackendAdapter = sqliteBackendAdapter
    self.secretStore = secretStore
    self.quickCaptureGenerator = quickCaptureGenerator
    self.photoGenerator = photoGenerator
    self.modelFetcher = modelFetcher
  }

  func modelCatalog() -> [AICredentialProvider: [String]] {
    AIProviderModelCatalog.models
  }

  func validateAPIKey(
    provider: AICredentialProvider,
    apiKey: String,
    baseURL: String? = nil
  ) async throws -> [String] {
    try await modelFetcher(AIProviderEndpoint(provider: provider, baseURL: baseURL), apiKey)
  }

  /// Asks the provider again which models the saved key offers and stores the answer. The chosen
  /// model is left as it is, even when the provider no longer lists it.
  func refreshCredentialModels(id: String, now: Date = Date()) async throws -> AICredentialModelRefresh {
    let repositories = try await requireRepositories()
    guard var credential = try repositories.credentials.fetchByID(id) else {
      throw AIWorkflowError.credentialNotFound(id)
    }
    guard let apiKey = try secretStore.secret(for: keychainKeyForCredential(id)),
          !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      throw AIProviderAPIError.invalidKey
    }
    let fetched = try await modelFetcher(endpoint(for: credential), apiKey)
    guard !fetched.isEmpty else { throw AIProviderAPIError.invalidResponse }

    // Another write may have landed while the request was out.
    credential = try repositories.credentials.fetchByID(id) ?? credential
    let previous = AICredentialModelList(metadataJSON: credential.metadataJSON)
    let list = AICredentialModelList(refreshed: fetched, previous: previous, now: now)
    credential.metadataJSON = list.writing(into: credential.metadataJSON)
    credential.updatedAt = now
    try repositories.credentials.save(credential)

    let selection = credential.modelPreference?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    return AICredentialModelRefresh(
      models: fetched,
      added: list.added,
      retiredSelection: selection.isEmpty || list.offers(selection) ? nil : selection,
      isFirstList: previous.models.isEmpty
    )
  }

  func classifyQuickCapture(
    input: String,
    credentialID: String,
    projects: [AIQuickCaptureProjectContext],
    availableTags: [String],
    now: Date = Date()
  ) async throws -> AIQuickCaptureClassification {
    let trimmedInput = input.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedInput.isEmpty else {
      throw AIWorkflowError.invalidQuickCaptureResponse("Input was empty")
    }

    let repositories = try await requireRepositories()
    let selection = try chooseCredential(id: credentialID)
    let schema = quickCaptureSchema()
    let systemPrompt = quickCaptureSystemPrompt()
    let userPrompt = quickCaptureUserPrompt(
      input: trimmedInput,
      projects: projects,
      availableTags: availableTags,
      now: now
    )

    do {
      let response = try await quickCaptureGenerator(
        endpoint(for: selection.credential),
        selection.apiKey,
        selection.model,
        systemPrompt,
        userPrompt,
        schema
      )
      do {
        let classification = try decodeQuickCaptureClassification(
          response.text,
          projects: projects,
          availableTags: availableTags
        )
        try recordUsage(
          repositories: repositories,
          selection: selection,
          operation: .quickadd,
          promptTokens: response.promptTokens,
          completionTokens: response.completionTokens
        )
        return classification
      } catch {
        let repairPrompt = repairPrompt(
          originalPrompt: userPrompt,
          invalidResponse: response.text,
          problem: "it could not be decoded: \(Self.describeDecodingFailure(error))"
        )
        let repaired = try await quickCaptureGenerator(
          endpoint(for: selection.credential),
          selection.apiKey,
          selection.model,
          systemPrompt,
          repairPrompt,
          schema
        )
        let classification = try decodeQuickCaptureClassification(
          repaired.text,
          projects: projects,
          availableTags: availableTags
        )
        try recordUsage(
          repositories: repositories,
          selection: selection,
          operation: .quickadd,
          promptTokens: response.promptTokens + repaired.promptTokens,
          completionTokens: response.completionTokens + repaired.completionTokens
        )
        return classification
      }
    } catch {
      recordFailure(error, repositories: repositories, selection: selection)
      throw error
    }
  }

  /// Runs the Slack signals through the same provider plumbing quick capture
  /// uses. A failing batch does not discard the batches that already succeeded —
  /// its signals come back named so the caller can retry just those.
  func proposeSlackDecisions(
    signals: [SlackSignal],
    credentialID: String,
    openTasks: [TaskEntity],
    projects: [AIQuickCaptureProjectContext],
    availableTags: [String],
    names: [String: String],
    ownName: String,
    now: Date = Date()
  ) async throws -> SlackDecisionOutcome {
    guard !signals.isEmpty else {
      return SlackDecisionOutcome(decisions: [], failedSignalIDs: [], lastError: nil)
    }

    let repositories = try await requireRepositories()
    let selection = try chooseCredential(id: credentialID)
    let schema = SlackProposalPlanner.schema()
    let systemPrompt = SlackProposalPlanner.systemPrompt(ownName: ownName)
    let validTaskIDs = Set(openTasks.map(\.id))

    var decisions: [SlackDecision] = []
    var failed: [String] = []
    var lastError: String?

    for batch in SlackProposalPlanner.batches(of: signals) {
      var candidates: [String: [TaskEntity]] = [:]
      for signal in batch {
        candidates[signal.id] = SlackProposalPlanner.shortlist(tasks: openTasks, for: signal)
      }

      let userPrompt = SlackProposalPlanner.userPrompt(
        signals: batch,
        candidates: candidates,
        projects: projects,
        availableTags: availableTags,
        names: names,
        now: now
      )

      do {
        let response = try await quickCaptureGenerator(
          endpoint(for: selection.credential),
          selection.apiKey,
          selection.model,
          systemPrompt,
          userPrompt,
          schema
        )
        decisions.append(
          contentsOf: try decodeSlackDecisions(
            response.text,
            signals: batch,
            projects: projects,
            validTaskIDs: validTaskIDs
          )
        )
        try recordUsage(
          repositories: repositories,
          selection: selection,
          operation: .slack,
          promptTokens: response.promptTokens,
          completionTokens: response.completionTokens
        )
      } catch {
        failed.append(contentsOf: batch.map(\.id))
        lastError = error.localizedDescription
        recordFailure(error, repositories: repositories, selection: selection)
      }
    }

    return SlackDecisionOutcome(decisions: decisions, failedSignalIDs: failed, lastError: lastError)
  }

  private func decodeSlackDecisions(
    _ text: String,
    signals: [SlackSignal],
    projects: [AIQuickCaptureProjectContext],
    validTaskIDs: Set<String>
  ) throws -> [SlackDecision] {
    let jsonText = extractJSONObject(from: text)
    guard let data = jsonText.data(using: .utf8) else {
      throw AIWorkflowError.invalidSlackResponse("Response was not UTF-8 text")
    }

    let raw: RawSlackDecisions
    do {
      raw = try JSONDecoder().decode(RawSlackDecisions.self, from: data)
    } catch {
      let reason = Self.describeDecodingFailure(error)
      AppLogger.error(
        """
        AI Slack decode failed: \(reason). \
        Payload keys: \(Self.topLevelKeys(of: data)), \(data.count) bytes.
        """
      )
      throw AIWorkflowError.invalidSlackResponse(reason)
    }

    let signalIDs = Set(signals.map(\.id))
    let activeProjectIDs = Set(projects.filter { !$0.archived }.map(\.id))

    return (raw.decisions ?? []).compactMap { rawDecision -> SlackDecision? in
      guard let signalID = rawDecision.signalId, signalIDs.contains(signalID) else { return nil }

      var action = SlackDecisionAction(rawValue: (rawDecision.action ?? "").lowercased()) ?? .ignore
      let title = rawDecision.title?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
      var targetTaskID = rawDecision.targetTaskId?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty

      // A model that invents a task id has told us it wants a change, not which
      // one — so fall back to proposing new work rather than editing at random.
      if action == .update, targetTaskID.map({ !validTaskIDs.contains($0) }) ?? true {
        targetTaskID = nil
        action = title == nil ? .ignore : .create
      }
      if action == .create, title == nil {
        action = .ignore
      }

      let description = rawDecision.description?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
      let priority = rawDecision.priority
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        .flatMap(TaskPriority.init(rawValue:))
      let projectID = rawDecision.projectId
        .flatMap { activeProjectIDs.contains($0) ? $0 : nil }

      return SlackDecision(
        signalID: signalID,
        action: action,
        targetTaskID: targetTaskID,
        payload: SlackProposalPayload(
          title: title,
          description: description,
          priority: priority,
          dueDate: parseQuickCaptureDueDate(rawDecision.dueDate),
          projectId: projectID,
          projectName: rawDecision.projectName?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
          tags: normalizeTags(rawDecision.tags ?? []),
          subtasks: normalizeList(rawDecision.subtasks ?? []),
          statusChange: SlackStatusChange(rawValue: (rawDecision.statusChange ?? "none").lowercased()) ?? .none
        ),
        confidence: min(1, max(0, rawDecision.confidence ?? 0.5)),
        reason: rawDecision.reason?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
      )
    }
  }

  /// Drafts the task behind a `/slack` or `/github` command. One call, through
  /// the same provider plumbing quick capture uses, including its repair shot
  /// when the JSON comes back malformed.
  // MARK: - Journal titles

  /// A short title for an untitled journal entry from the active model. Throws when no model is
  /// configured, so the caller can fall back to the date.
  func suggestJournalTitle(content: String) async throws -> String {
    let repositories = try await requireRepositories()
    let settings = try repositories.settings.fetch() ?? .defaultValue
    let selection = try chooseCredential(settings: settings)
    let schema: [String: Any] = [
      "title": "journal_title",
      "type": "object",
      "additionalProperties": false,
      "required": ["title"],
      "properties": ["title": ["type": "string"]],
    ]

    do {
      let response = try await quickCaptureGenerator(
        endpoint(for: selection.credential),
        selection.apiKey,
        selection.model,
        """
        Write a title for a personal journal entry: two to six words, in the writer's own words where \
        possible, sentence case, no quotes, no date and no closing punctuation.
        """,
        String(content.prefix(4_000)),
        schema
      )
      try recordUsage(
        repositories: repositories,
        selection: selection,
        operation: .quickadd,
        promptTokens: response.promptTokens,
        completionTokens: response.completionTokens
      )

      struct Payload: Decodable { let title: String }
      let text = extractJSONObject(from: response.text)
      guard let data = text.data(using: .utf8), let payload = try? JSONDecoder().decode(Payload.self, from: data) else {
        throw AIProviderAPIError.decoding
      }
      return payload.title
    } catch {
      recordFailure(error, repositories: repositories, selection: selection)
      throw error
    }
  }

  // MARK: - Voice capture

  /// The key chosen in Settings transcribes (an OpenAI key or a Custom domain one, at its own domain).
  /// With no key, or when that request fails, Apple's Speech framework transcribes on the device instead.
  func transcribeVoiceCapture(fileURL: URL) async throws -> VoiceTranscript {
    defer { try? FileManager.default.removeItem(at: fileURL) }
    let repositories = try await requireRepositories()
    let stored = VoiceTranscriptionSettings.storedSource
    let credentials = try repositories.credentials.fetchAll(enabledOnly: true)
    let source = VoiceTranscriptionSource.resolve(stored: stored, credentials: credentials)

    var fallbackReason: String? = source == .appleDictation && VoiceTranscriptionSource(storedValue: stored) != .appleDictation
      ? "No OpenAI key"
      : nil
    if case .key(let id) = source, let credential = credentials.first(where: { $0.id == id }) {
      if let key = try secretStore.secret(for: keychainKeyForCredential(credential.id)), !key.isEmpty {
        let model = VoiceTranscriptionSettings.model
        let recordedSeconds = try? await AVURLAsset(url: fileURL).load(.duration).seconds
        do {
          let result = try await VoiceTranscriptionClient.transcribe(
            fileURL: fileURL,
            apiKey: key,
            model: model,
            vocabulary: VoiceTranscriptionSettings.vocabulary,
            url: VoiceTranscriptionClient.url(for: endpoint(for: credential))
          )
          try? recordTranscriptionUsage(
            repositories: repositories,
            credential: credential,
            model: model,
            result: result,
            recordedSeconds: recordedSeconds
          )
          return VoiceTranscript(text: result.text, engine: .openAI(model))
        } catch {
          guard VoiceTranscriptionFallback.shouldFallBack(after: error) else { throw error }
          fallbackReason = "\(credential.name) failed: \(error.localizedDescription)"
        }
      } else {
        fallbackReason = "No saved key for \(credential.name)"
      }
    }

    let dictated = try await AppleSpeechTranscriber.transcribe(fileURL: fileURL, vocabulary: VoiceTranscriptionSettings.vocabulary)
    return VoiceTranscript(text: dictated.text, engine: .apple(onDevice: dictated.onDevice), fallbackReason: fallbackReason)
  }

  /// One tiny real request (half a second of silence) to see whether a key's service transcribes.
  func testVoiceTranscription(credentialID: String, model: VoiceTranscriptionModel) async throws {
    let repositories = try await requireRepositories()
    guard let credential = try repositories.credentials.fetchByID(credentialID) else {
      throw AIWorkflowError.credentialNotFound(credentialID)
    }
    guard let key = try secretStore.secret(for: keychainKeyForCredential(credential.id)), !key.isEmpty else {
      throw AIWorkflowError.missingCredentialSecret(credential.id)
    }
    do {
      _ = try await VoiceTranscriptionClient.transcribe(
        audio: VoiceTranscriptionClient.silentWAV(),
        fileName: "serenity-test.wav",
        contentType: "audio/wav",
        apiKey: key,
        model: model,
        vocabulary: "",
        url: VoiceTranscriptionClient.url(for: endpoint(for: credential))
      )
    } catch VoiceTranscriptionError.nothingHeard {
      // Silence in, nothing out: the service answered.
    }
  }

  private func recordTranscriptionUsage(
    repositories: GRDBAIRepositorySet,
    credential: AICredentialEntity,
    model: VoiceTranscriptionModel,
    result: VoiceTranscriptionResult,
    recordedSeconds: Double?
  ) throws {
    let seconds = result.billedSeconds ?? recordedSeconds.flatMap { $0.isFinite ? $0 : nil }
    let total = result.inputTokens + result.outputTokens
    try repositories.usage.save(
      AIUsageEntity(
        id: UUID().uuidString,
        timestamp: Date(),
        provider: AIUsageProvider(rawValue: credential.provider.rawValue) ?? .openai,
        operation: .transcription,
        model: model.rawValue,
        promptTokens: result.inputTokens,
        completionTokens: result.outputTokens,
        totalTokens: total,
        inputCostUSD: VoiceTranscriptionClient.cost(model: model, seconds: seconds),
        outputCostUSD: nil,
        totalCostUSD: VoiceTranscriptionClient.cost(model: model, seconds: seconds)
      )
    )
    try repositories.credentials.recordSuccess(id: credential.id, tokensUsed: total, at: Date())
  }

  /// Splits a transcript into tasks, journal lines, goal check-ins and routine ticks with the active
  /// model. With no model configured, goal check-ins are matched by unit and the rest comes back as one task.
  func splitVoiceCapture(transcript: String, context: VoiceCaptureContext, now: Date = Date()) async throws -> [VoiceCaptureItem] {
    let repositories = try await requireRepositories()
    let settings = try repositories.settings.fetch() ?? .defaultValue
    let selection: AICredentialSelectionResult
    do {
      selection = try chooseCredential(settings: settings)
    } catch AIWorkflowError.noCredentialConfigured {
      return VoiceGoalMatcher.split(transcript, goals: context.goals)
    }

    do {
      let response = try await quickCaptureGenerator(
        endpoint(for: selection.credential),
        selection.apiKey,
        selection.model,
        VoiceCaptureParser.systemPrompt(),
        VoiceCaptureParser.userPrompt(transcript: transcript, context: context, now: now),
        VoiceCaptureParser.schema()
      )
      try recordUsage(
        repositories: repositories,
        selection: selection,
        operation: .quickadd,
        promptTokens: response.promptTokens,
        completionTokens: response.completionTokens
      )
      let items = try VoiceCaptureParser.decode(response.text, context: context)
      return items.isEmpty ? [VoiceCaptureItem(kind: .task, text: transcript)] : items
    } catch {
      recordFailure(error, repositories: repositories, selection: selection)
      throw error
    }
  }

  /// Reads tasks out of photos, guided by the message sent with them. With no `credentialID` the
  /// active provider is used, as for voice.
  func readPhotoTasks(
    images: [Data],
    instruction: String,
    context: VoiceCaptureContext,
    credentialID: String? = nil,
    now: Date = Date()
  ) async throws -> [VoiceCaptureItem] {
    let repositories = try await requireRepositories()
    let selection: AICredentialSelectionResult
    if let credentialID {
      selection = try chooseCredential(id: credentialID)
    } else {
      selection = try chooseCredential(settings: try repositories.settings.fetch() ?? .defaultValue)
    }

    do {
      let response = try await photoGenerator(
        endpoint(for: selection.credential),
        selection.apiKey,
        selection.model,
        PhotoCaptureParser.systemPrompt(),
        PhotoCaptureParser.userPrompt(instruction: instruction, context: context, now: now),
        images,
        PhotoCaptureParser.schema()
      )
      try recordUsage(
        repositories: repositories,
        selection: selection,
        operation: .quickadd,
        promptTokens: response.promptTokens,
        completionTokens: response.completionTokens
      )
      return try PhotoCaptureParser.decode(response.text, context: context)
    } catch {
      let reported = PhotoCaptureParser.isImageRejection(error)
        ? AIWorkflowError.modelCannotReadPhotos(selection.model)
        : error
      recordFailure(reported, repositories: repositories, selection: selection)
      throw reported
    }
  }

  func draftCaptureCommand(
    sources: [CaptureSource],
    context: String,
    credentialID: String,
    openTasks: [TaskEntity],
    projects: [AIQuickCaptureProjectContext],
    availableTags: [String],
    now: Date = Date()
  ) async throws -> [CaptureDraft] {
    guard !sources.isEmpty else { return [] }

    let repositories = try await requireRepositories()
    let selection = try chooseCredential(id: credentialID)
    let schema = CaptureCommandDrafter.schema()
    let systemPrompt = CaptureCommandDrafter.systemPrompt()

    var candidates: [String: [TaskEntity]] = [:]
    for (index, source) in sources.enumerated() {
      candidates[CaptureCommandDrafter.key(for: index)] = CaptureCommandDrafter.candidates(
        for: source,
        tasks: openTasks
      )
    }

    let userPrompt = CaptureCommandDrafter.userPrompt(
      sources: sources,
      context: context,
      candidates: candidates,
      projects: projects,
      availableTags: availableTags,
      now: now
    )
    let validTaskIDs = Set(openTasks.map(\.id))

    do {
      let response = try await quickCaptureGenerator(
        endpoint(for: selection.credential),
        selection.apiKey,
        selection.model,
        systemPrompt,
        userPrompt,
        schema
      )

      var promptTokens = response.promptTokens
      var completionTokens = response.completionTokens
      var drafts: [CaptureDraft]

      do {
        drafts = try decodeCaptureDrafts(
          response.text,
          sources: sources,
          projects: projects,
          validTaskIDs: validTaskIDs
        )
      } catch {
        let repaired = try await quickCaptureGenerator(
          endpoint(for: selection.credential),
          selection.apiKey,
          selection.model,
          systemPrompt,
          repairPrompt(
            originalPrompt: userPrompt,
            invalidResponse: response.text,
            problem: "it could not be decoded: \(Self.describeDecodingFailure(error))"
          ),
          schema
        )
        promptTokens += repaired.promptTokens
        completionTokens += repaired.completionTokens
        drafts = try decodeCaptureDrafts(
          repaired.text,
          sources: sources,
          projects: projects,
          validTaskIDs: validTaskIDs
        )
      }

      // Logged as quickadd deliberately: `ai_usage.operation` is behind a CHECK
      // constraint that SQLite cannot widen in place, and a Cost Center row
      // label is not worth a table rebuild.
      try recordUsage(
        repositories: repositories,
        selection: selection,
        operation: .quickadd,
        promptTokens: promptTokens,
        completionTokens: completionTokens
      )

      return CaptureCommandDrafter.redirectingDuplicates(drafts, sources: sources, tasks: openTasks)
    } catch {
      recordFailure(error, repositories: repositories, selection: selection)
      throw error
    }
  }

  private func decodeCaptureDrafts(
    _ text: String,
    sources: [CaptureSource],
    projects: [AIQuickCaptureProjectContext],
    validTaskIDs: Set<String>
  ) throws -> [CaptureDraft] {
    let jsonText = extractJSONObject(from: text)
    guard let data = jsonText.data(using: .utf8) else {
      throw AIWorkflowError.invalidCaptureDraftResponse("Response was not UTF-8 text")
    }

    let raw: RawCaptureDrafts
    do {
      raw = try JSONDecoder().decode(RawCaptureDrafts.self, from: data)
    } catch {
      let reason = Self.describeDecodingFailure(error)
      AppLogger.error(
        """
        AI capture-command decode failed: \(reason). \
        Payload keys: \(Self.topLevelKeys(of: data)), \(data.count) bytes.
        """
      )
      throw AIWorkflowError.invalidCaptureDraftResponse(reason)
    }

    let activeProjectIDs = Set(projects.filter { !$0.archived }.map(\.id))

    let drafts = (raw.tasks ?? []).compactMap { rawTask -> CaptureDraft? in
      var kind = CaptureDraftKind(rawValue: (rawTask.action ?? "create").lowercased()) ?? .create
      let title = rawTask.title?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
      var targetTaskID = rawTask.targetTaskId?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty

      // A model that invents a task id has told us it wants a change, not which
      // one — so draft new work rather than editing somebody else's task.
      if kind == .update, targetTaskID.map({ !validTaskIDs.contains($0) }) ?? true {
        targetTaskID = nil
        kind = .create
      }
      // Unlike the Slack sync, there is no "ignore" here: the user asked for a
      // task. A draft with nothing to call it is the one thing we cannot use.
      if kind == .create, title == nil {
        return nil
      }

      let draft = CaptureDraft(
        kind: kind,
        targetTaskID: targetTaskID,
        payload: SlackProposalPayload(
          title: title,
          description: rawTask.description?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
          priority: rawTask.priority
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .flatMap(TaskPriority.init(rawValue:)),
          dueDate: parseQuickCaptureDueDate(rawTask.dueDate),
          projectId: rawTask.projectId.flatMap { activeProjectIDs.contains($0) ? $0 : nil },
          projectName: rawTask.projectName?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
          tags: normalizeTags(rawTask.tags ?? []),
          subtasks: normalizeList(rawTask.subtasks ?? []),
          statusChange: SlackStatusChange(rawValue: (rawTask.statusChange ?? "none").lowercased()) ?? .none
        ),
        confidence: min(1, max(0, rawTask.confidence ?? 0.5)),
        reason: rawTask.reason?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
        sourceLabel: ""
      )

      return CaptureCommandDrafter.tagged(draft, sources: sources, coveringKeys: rawTask.sourceKeys ?? [])
    }

    guard drafts.count > CaptureCommandDrafter.maxDrafts else { return drafts }

    // Splitting this far means the model found no common thread. Collapsing to
    // the most confident draft beats writing six tasks from one paste; its tags
    // still cover every source, so nothing loses its origin.
    AppLogger.info("Capture command returned \(drafts.count) tasks; collapsing to the most confident one")
    let best = drafts.max { $0.confidence < $1.confidence } ?? drafts[0]
    return [
      CaptureCommandDrafter.tagged(
        best,
        sources: sources,
        coveringKeys: sources.indices.map(CaptureCommandDrafter.key(for:))
      )
    ]
  }

  private struct RawCaptureDrafts: Decodable {
    struct Draft: Decodable {
      let sourceKeys: [String]?
      let action: String?
      let targetTaskId: String?
      let title: String?
      let description: String?
      let priority: String?
      let dueDate: String?
      let projectId: String?
      let projectName: String?
      let tags: [String]?
      let subtasks: [String]?
      let statusChange: String?
      let confidence: Double?
      let reason: String?
    }

    let tasks: [Draft]?
  }

  func fetchSnapshot(limit: Int = 200) async throws -> AIWorkflowSnapshot {
    let repositories = try await requireRepositories()
    let settings = try repositories.settings.fetch() ?? .defaultValue
    try AIUsageCostService.seedDefaultRatesIfNeeded(repositories: repositories)
    _ = try AIUsageCostService.backfillMissingCostsIfNeeded(repositories: repositories, settings: settings)
    return AIWorkflowSnapshot(
      credentials: try repositories.credentials.fetchAll(enabledOnly: false),
      settings: settings,
      usage: try repositories.usage.fetchAll(limit: limit),
      modelRates: try repositories.modelRates.fetchAll(),
      standups: try repositories.standups.fetchAll(limit: limit)
    )
  }

  func saveModelRate(_ rate: AIModelRateEntity) async throws {
    let repositories = try await requireRepositories()
    try repositories.modelRates.save(rate)
    let settings = try repositories.settings.fetch() ?? .defaultValue
    // Not filtered by provider: a custom domain's unpriced rows borrow this model's rate too.
    _ = try AIUsageCostService.backfillMissingCostsIfNeeded(
      repositories: repositories,
      settings: settings,
      model: rate.model
    )
  }

  func deleteModelRate(provider: AIUsageProvider, model: String) async throws {
    let repositories = try await requireRepositories()
    try repositories.modelRates.delete(provider: provider, model: model)
  }

  func resetModelRatesToDefaults() async throws {
    let repositories = try await requireRepositories()
    try AIUsageCostService.resetRatesToDefaults(repositories: repositories)
    let settings = try repositories.settings.fetch() ?? .defaultValue
    _ = try AIUsageCostService.backfillMissingCostsIfNeeded(repositories: repositories, settings: settings)
  }

  func refreshMissingModelRatesFromLiteLLM() async throws -> Int {
    let repositories = try await requireRepositories()
    let settings = try repositories.settings.fetch() ?? .defaultValue
    let usageRows = try repositories.usage.fetchAll(limit: 10_000)
    var savedKeys = Set<String>()

    for usage in usageRows {
      let model = AIUsageCostService.resolvedModel(for: usage, settings: settings)
      guard !model.isEmpty else { continue }
      let key = "\(usage.provider.rawValue)::\(model.lowercased())"
      guard !savedKeys.contains(key) else { continue }
      if try AIUsageCostService.resolveRate(
        provider: usage.provider,
        model: model,
        repositories: repositories
      ) != nil {
        continue
      }
      guard let rate = try await AIUsageCostService.fetchLiteLLMRate(provider: usage.provider, model: model) else {
        continue
      }
      try repositories.modelRates.save(rate)
      savedKeys.insert(key)
    }

    _ = try AIUsageCostService.backfillMissingCostsIfNeeded(repositories: repositories, settings: settings)
    return savedKeys.count
  }

  func configureCloudSync(pendingStore: PendingSyncChangeStore) {
    pendingSyncStore = pendingStore
    repositories = nil
  }

  func addCredential(
    provider: AICredentialProvider,
    name: String,
    apiKey: String,
    modelPreference: String?,
    availableModels: [String]? = nil,
    baseURL: String? = nil
  ) async throws -> AICredentialEntity {
    let repositories = try await requireRepositories()
    let now = Date()
    let id = UUID().uuidString
    let keychainKey = keychainKeyForCredential(id)

    let currentCount = try repositories.credentials.fetchAll(enabledOnly: false).count
    let credential = AICredentialEntity(
      id: id,
      provider: provider,
      name: name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "\(provider.rawValue.capitalized) Credential" : name,
      apiKeyEncrypted: "keychain://\(keychainKey)",
      modelPreference: modelPreference,
      enabled: true,
      priority: currentCount,
      metadataJSON: encodeCredentialMetadata(availableModels: availableModels, baseURL: baseURL, now: now),
      lastUsedAt: nil,
      totalRequests: 0,
      totalTokens: 0,
      successCount: 0,
      errorCount: 0,
      lastError: nil,
      lastErrorAt: nil,
      createdAt: now,
      updatedAt: now
    )

    try secretStore.setSecret(apiKey, for: keychainKey, label: AICredentialCard(credential).encoded())
    try repositories.credentials.save(credential)
    return credential
  }

  /// Brings in keys added on other devices, drops ones deleted there, moves keys saved before
  /// syncing into iCloud Keychain, and refreshes this device's cards. Secrets never leave the Keychain.
  @discardableResult
  func syncCredentialsWithKeychain(now: Date = Date()) async throws -> AICredentialSyncPlan {
    let repositories = try await requireRepositories()
    do {
      try secretStore.moveLocalItemsToICloud()
    } catch {
      AppLogger.error("Moving AI keys to iCloud Keychain failed: \(error.localizedDescription)")
    }
    let local = try repositories.credentials.fetchAll(enabledOnly: false)
    let plan = AICredentialSyncPlan.make(local: local, accounts: try secretStore.accounts())
    guard !plan.isEmpty else { return plan }

    for (id, card) in plan.imports {
      if let credential = card.credential(id: id, keychainKey: keychainKeyForCredential(id), now: now) {
        try repositories.credentials.save(credential)
      }
    }
    for (id, card) in plan.refreshes {
      guard var row = try repositories.credentials.fetchByID(id) else { continue }
      row.name = card.name
      row.modelPreference = card.modelPreference
      row.metadataJSON = AICredentialCard.addingMarker(card.metadataJSON)
      if let provider = AICredentialProvider(rawValue: card.provider) { row.provider = provider }
      row.updatedAt = now
      try repositories.credentials.save(row)
    }
    for (id, metadataJSON) in plan.adoptedModelLists {
      guard var row = try repositories.credentials.fetchByID(id) else { continue }
      row.metadataJSON = metadataJSON
      row.updatedAt = now
      try repositories.credentials.save(row)
    }
    for id in plan.removals {
      try repositories.credentials.delete(id: id)
    }
    for id in plan.cardsToWrite {
      guard let row = try repositories.credentials.fetchByID(id),
            let secret = try secretStore.secret(for: keychainKeyForCredential(id)) else { continue }
      try secretStore.setSecret(secret, for: keychainKeyForCredential(id), label: AICredentialCard(row).encoded())
    }
    for (id, card) in plan.modelListPushes {
      guard let secret = try secretStore.secret(for: keychainKeyForCredential(id)) else { continue }
      try secretStore.setSecret(secret, for: keychainKeyForCredential(id), label: card.encoded())
    }
    return plan
  }

  private func encodeCredentialMetadata(availableModels: [String]?, baseURL: String?, now: Date) -> String {
    var object: [String: Any] = [:]
    if let baseURL = baseURL?.trimmingCharacters(in: .whitespacesAndNewlines), !baseURL.isEmpty {
      object["baseURL"] = baseURL
    }
    let base = (try? JSONSerialization.data(withJSONObject: object, options: .sortedKeys))
      .flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    guard let availableModels, !availableModels.isEmpty else { return base }
    return AICredentialModelList(refreshed: availableModels, previous: AICredentialModelList(), now: now).writing(into: base)
  }

  private func endpoint(for credential: AICredentialEntity) -> AIProviderEndpoint {
    AIProviderEndpoint(
      provider: credential.provider,
      baseURL: Self.decodeCredentialBaseURL(from: credential.metadataJSON)
    )
  }

  static func decodeCredentialBaseURL(from metadataJSON: String) -> String? {
    guard
      let data = metadataJSON.data(using: .utf8),
      let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let baseURL = object["baseURL"] as? String,
      !baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    else {
      return nil
    }
    return baseURL
  }

  func updateCredential(
    id: String,
    enabled: Bool? = nil,
    name: String? = nil,
    modelPreference: String? = nil,
    priority: Int? = nil
  ) async throws -> AICredentialEntity {
    let repositories = try await requireRepositories()
    guard var credential = try repositories.credentials.fetchByID(id) else {
      throw AIWorkflowError.credentialNotFound(id)
    }

    if let enabled {
      credential.enabled = enabled
    }
    if let name {
      let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
      if !trimmed.isEmpty {
        credential.name = trimmed
      }
    }
    if let modelPreference {
      let trimmed = modelPreference.trimmingCharacters(in: .whitespacesAndNewlines)
      credential.modelPreference = trimmed.isEmpty ? nil : trimmed
    }
    if let priority {
      credential.priority = max(0, priority)
    }
    credential.updatedAt = Date()

    try repositories.credentials.save(credential)
    return credential
  }

  func deleteCredential(id: String) async throws {
    let repositories = try await requireRepositories()
    try repositories.credentials.delete(id: id)
    try secretStore.deleteSecret(for: keychainKeyForCredential(id))
  }

  func saveSettings(_ settings: AISettingsEntity) async throws {
    let repositories = try await requireRepositories()
    try repositories.settings.save(settings)
  }

  // MARK: - Stand-up

  /// The one model call a stand-up makes, and only after the board has been
  /// confirmed. Falls back to a written-here script when no provider is
  /// configured, so the feature degrades the way capture commands already do.
  func writeStandup(
    board: StandupBoard,
    instruction: String,
    length: StandupLength,
    now: Date = Date()
  ) async throws -> StandupDraft {
    let repositories = try await requireRepositories()
    let settings = try repositories.settings.fetch() ?? .defaultValue

    guard let selection = try? chooseCredential(settings: settings) else {
      return StandupDraft(
        script: StandupWriter.fallback(board: board, length: length, now: now),
        writtenByModel: false,
        provider: .local,
        promptTokens: 0,
        completionTokens: 0
      )
    }

    return try await runStandup(
      repositories: repositories,
      selection: selection,
      systemPrompt: StandupWriter.systemPrompt(),
      userPrompt: StandupWriter.userPrompt(
        board: board,
        instruction: instruction,
        length: length,
        now: now
      )
    )
  }

  /// Asks the active provider to rewrite and add to the week's findings. Nil without a key, so the
  /// review keeps Serenity's own text; the caller validates whatever comes back.
  func writeWeeklyReview(userPrompt: String) async throws -> String? {
    let repositories = try await requireRepositories()
    let settings = try repositories.settings.fetch() ?? .defaultValue
    guard let selection = try? chooseCredential(settings: settings) else { return nil }

    do {
      let response = try await quickCaptureGenerator(
        endpoint(for: selection.credential),
        selection.apiKey,
        selection.model,
        WeeklyReviewWriter.systemPrompt(),
        userPrompt,
        WeeklyReviewWriter.schema()
      )
      try recordUsage(
        repositories: repositories,
        selection: selection,
        operation: .recap,
        promptTokens: response.promptTokens,
        completionTokens: response.completionTokens
      )
      return response.text
    } catch {
      recordFailure(error, repositories: repositories, selection: selection)
      throw error
    }
  }

  /// Rewrites the stand-up that was just written, from the same confirmed
  /// facts plus what the person asked to change. No fallback: without a
  /// provider there is nobody to ask, and silently returning the unchanged
  /// script would read as the change having been made.
  func reviseStandup(
    board: StandupBoard,
    script: StandupScript,
    ask: String,
    instruction: String,
    length: StandupLength,
    now: Date = Date()
  ) async throws -> StandupDraft {
    let repositories = try await requireRepositories()
    let settings = try repositories.settings.fetch() ?? .defaultValue
    let selection = try chooseCredential(settings: settings)

    return try await runStandup(
      repositories: repositories,
      selection: selection,
      systemPrompt: StandupWriter.reviseSystemPrompt(),
      userPrompt: StandupWriter.revisePrompt(
        board: board,
        instruction: instruction,
        length: length,
        script: script,
        ask: ask,
        now: now
      )
    )
  }

  /// The one model call a stand-up makes, whether it is the first draft or a
  /// revision of it: same schema, same repair pass, same usage row.
  private func runStandup(
    repositories: GRDBAIRepositorySet,
    selection: AICredentialSelectionResult,
    systemPrompt: String,
    userPrompt: String
  ) async throws -> StandupDraft {
    let schema = StandupWriter.schema()

    do {
      let response = try await quickCaptureGenerator(
        endpoint(for: selection.credential),
        selection.apiKey,
        selection.model,
        systemPrompt,
        userPrompt,
        schema
      )

      var promptTokens = response.promptTokens
      var completionTokens = response.completionTokens
      var text = response.text
      var script: StandupScript

      do {
        script = try StandupWriter.decode(text)
      } catch {
        let repaired = try await quickCaptureGenerator(
          endpoint(for: selection.credential),
          selection.apiKey,
          selection.model,
          systemPrompt,
          repairPrompt(
            originalPrompt: userPrompt,
            invalidResponse: text,
            problem: "it could not be decoded: \(Self.describeDecodingFailure(error))"
          ),
          schema
        )
        promptTokens += repaired.promptTokens
        completionTokens += repaired.completionTokens
        text = repaired.text
        script = try StandupWriter.decode(text)
      }

      // A stand-up is read to a room. A link or a file path in the spoken text
      // is not a style slip, it is a line the person cannot say, so it is
      // worth one more pass. One only: a stand-up that reads slightly wrong
      // still beats no stand-up, so whatever comes back is kept.
      let problems = StandupWriter.speechProblems(in: script.spoken)
      if !problems.isEmpty {
        let spoken = try? await quickCaptureGenerator(
          endpoint(for: selection.credential),
          selection.apiKey,
          selection.model,
          systemPrompt,
          repairPrompt(
            originalPrompt: userPrompt,
            invalidResponse: text,
            problem: "\"spoken\" cannot be read aloud as written. \(problems.joined(separator: " ")) "
              + "Put those specifics into words in \"spoken\" and list them in \"folded\"; keep \"sections\" as it was."
          ),
          schema
        )
        if let spoken, let rewritten = try? StandupWriter.decode(spoken.text) {
          promptTokens += spoken.promptTokens
          completionTokens += spoken.completionTokens
          script = rewritten
        }
      }

      // Logged as summary deliberately: `ai_usage.operation` sits behind a
      // CHECK that SQLite cannot widen in place, and this table has already
      // been rebuilt three times. A stand-up is a generated summary of a
      // period, so the label holds.
      try recordUsage(
        repositories: repositories,
        selection: selection,
        operation: .summary,
        promptTokens: promptTokens,
        completionTokens: completionTokens
      )

      return StandupDraft(
        script: script,
        writtenByModel: true,
        provider: providerForCredential(selection.credential.provider),
        promptTokens: promptTokens,
        completionTokens: completionTokens
      )
    } catch {
      recordFailure(error, repositories: repositories, selection: selection)
      throw error
    }
  }

  func fetchLatestStandup() async throws -> StandupEntity? {
    try await requireRepositories().standups.fetchLatest()
  }

  func fetchStandups(limit: Int = 50) async throws -> [StandupEntity] {
    try await requireRepositories().standups.fetchAll(limit: limit)
  }

  func saveStandup(_ standup: StandupEntity) async throws {
    try await requireRepositories().standups.save(standup)
  }

  func deleteStandup(id: String) async throws {
    try await requireRepositories().standups.delete(id: id)
  }

  private struct RawSlackDecisions: Decodable {
    struct Decision: Decodable {
      let signalId: String?
      let action: String?
      let targetTaskId: String?
      let title: String?
      let description: String?
      let priority: String?
      let dueDate: String?
      let projectId: String?
      let projectName: String?
      let tags: [String]?
      let subtasks: [String]?
      let statusChange: String?
      let confidence: Double?
      let reason: String?
    }

    let decisions: [Decision]?
  }

  private struct RawQuickCaptureClassification: Decodable {
    var kind: AIQuickCaptureKind
    var confidence: Double?
    var newProjects: [RawQuickCaptureProject]?
    var tasks: [RawQuickCaptureTask]?
    var journal: RawQuickCaptureJournal?
  }

  private struct RawQuickCaptureTask: Decodable {
    var title: String
    var description: String?
    var priority: String?
    var dueDate: String?
    var projectId: String?
    var projectName: String?
    var tags: [String]?
    var subtasks: [String]?

    enum CodingKeys: String, CodingKey {
      case title
      case description
      case priority
      case dueDate
      case projectId
      case projectName
      case tags
      case subtasks
    }
  }

  private struct RawQuickCaptureProject: Decodable {
    var name: String
    var description: String?
  }

  private struct RawQuickCaptureJournal: Decodable {
    var title: String?
    var content: String
    var mood: String?
    var tags: [String]?
  }

  private func decodeQuickCaptureClassification(
    _ text: String,
    projects: [AIQuickCaptureProjectContext],
    availableTags: [String]
  ) throws -> AIQuickCaptureClassification {
    let jsonText = extractJSONObject(from: text)
    guard let data = jsonText.data(using: .utf8) else {
      throw AIWorkflowError.invalidQuickCaptureResponse("Response was not UTF-8 text")
    }

    let raw: RawQuickCaptureClassification
    do {
      raw = try JSONDecoder().decode(RawQuickCaptureClassification.self, from: data)
    } catch {
      let reason = Self.describeDecodingFailure(error)
      // The reply is the user's own text played back, so only its shape is logged.
      AppLogger.error(
        """
        AI quick capture decode failed: \(reason). \
        Payload keys: \(Self.topLevelKeys(of: data)), \(data.count) bytes.
        """
      )
      throw AIWorkflowError.invalidQuickCaptureResponse(reason)
    }

    let activeProjectIDs = Set(projects.filter { !$0.archived }.map(\.id))
    let activeProjectNames = Set(projects.filter { !$0.archived }.map { normalizedProjectName($0.name) }.filter { !$0.isEmpty })
    let newProjects = normalizeProjectDrafts(raw.newProjects ?? [], existingProjectNames: activeProjectNames)
    // No stated confidence routes to the preview instead of saving unreviewed.
    let confidence = min(1, max(0, raw.confidence ?? 0.5))

    switch raw.kind {
    case .tasks:
      let tasks = (raw.tasks ?? []).compactMap { rawTask -> AIQuickCaptureTaskDraft? in
        let title = rawTask.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }

        let projectID = rawTask.projectId?.trimmingCharacters(in: .whitespacesAndNewlines)
        let validProjectID = projectID.flatMap { activeProjectIDs.contains($0) ? $0 : nil }
        let projectName = rawTask.projectName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let description = rawTask.description?.trimmingCharacters(in: .whitespacesAndNewlines)
        let priority = rawTask.priority
          .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
          .flatMap(TaskPriority.init(rawValue:)) ?? .medium

        return AIQuickCaptureTaskDraft(
          title: title,
          description: description?.isEmpty == true ? nil : description,
          priority: priority,
          dueDate: parseQuickCaptureDueDate(rawTask.dueDate),
          projectId: validProjectID,
          projectName: projectName?.isEmpty == true ? nil : projectName,
          tags: normalizeTags(rawTask.tags ?? []),
          subtasks: normalizeList(rawTask.subtasks ?? [])
        )
      }
      guard !tasks.isEmpty else {
        throw AIWorkflowError.invalidQuickCaptureResponse("Task classification did not include any valid tasks")
      }
      return AIQuickCaptureClassification(
        kind: .tasks,
        confidence: confidence,
        newProjects: newProjects,
        tasks: tasks,
        journal: nil
      )

    case .journal:
      guard let rawJournal = raw.journal else {
        throw AIWorkflowError.invalidQuickCaptureResponse("Journal classification did not include a journal object")
      }
      let content = rawJournal.content.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !content.isEmpty else {
        throw AIWorkflowError.invalidQuickCaptureResponse("Journal classification did not include content")
      }
      let title = rawJournal.title?.trimmingCharacters(in: .whitespacesAndNewlines)
      let mood = rawJournal.mood
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        .flatMap(JournalMood.init(rawValue:))
      let journal = AIQuickCaptureJournalDraft(
        title: title?.isEmpty == true ? nil : title,
        content: content,
        mood: mood,
        tags: normalizeTags(rawJournal.tags ?? [])
      )
      return AIQuickCaptureClassification(kind: .journal, confidence: confidence, tasks: [], journal: journal)
    }
  }

  /// `DecodingError.localizedDescription` names neither the key nor the path, which leaves the
  /// toast unactionable and gives the repair prompt nothing to correct.
  static func describeDecodingFailure(_ error: Error) -> String {
    guard let decodingError = error as? DecodingError else {
      return error.localizedDescription
    }

    func path(_ context: DecodingError.Context) -> String {
      let keys = context.codingPath.map(\.stringValue).filter { !$0.isEmpty }
      return keys.isEmpty ? "the root object" : keys.joined(separator: ".")
    }

    switch decodingError {
    case .keyNotFound(let key, let context):
      return "missing required field '\(key.stringValue)' in \(path(context))"
    case .valueNotFound(let type, let context):
      return "field '\(path(context))' was null but must be \(type)"
    case .typeMismatch(let type, let context):
      return "field '\(path(context))' had the wrong type, expected \(type)"
    case .dataCorrupted(let context):
      return "malformed JSON at \(path(context)): \(context.debugDescription)"
    @unknown default:
      return error.localizedDescription
    }
  }

  static func topLevelKeys(of data: Data) -> String {
    guard
      let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    else {
      return "unparseable"
    }
    return object.keys.sorted().joined(separator: ", ")
  }

  private func extractJSONObject(from text: String) -> String {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard
      let start = trimmed.firstIndex(of: "{"),
      let end = trimmed.lastIndex(of: "}"),
      start <= end
    else {
      return trimmed
    }
    return String(trimmed[start...end])
  }

  private func normalizeProjectDrafts(
    _ projects: [RawQuickCaptureProject],
    existingProjectNames: Set<String>
  ) -> [AIQuickCaptureProjectDraft] {
    var seen = existingProjectNames
    var normalized: [AIQuickCaptureProjectDraft] = []
    for project in projects {
      let name = project.name.trimmingCharacters(in: .whitespacesAndNewlines)
      let key = normalizedProjectName(name)
      guard !key.isEmpty, !seen.contains(key) else { continue }
      seen.insert(key)

      let description = project.description?.trimmingCharacters(in: .whitespacesAndNewlines)
      normalized.append(
        AIQuickCaptureProjectDraft(
          name: name,
          description: description?.isEmpty == true ? nil : description
        )
      )
    }
    return normalized
  }

  private func normalizeTags(_ tags: [String]) -> [String] {
    var seen: Set<String> = []
    var normalized: [String] = []
    for tag in tags {
      let value = normalizeTag(tag)
      guard !value.isEmpty, !seen.contains(value) else { continue }
      seen.insert(value)
      normalized.append(value)
    }
    return normalized
  }

  private func normalizeTag(_ tag: String) -> String {
    tag
      .trimmingCharacters(in: .whitespacesAndNewlines)
      .trimmingCharacters(in: CharacterSet(charactersIn: "#"))
      .lowercased()
      .replacingOccurrences(of: " ", with: "-")
  }

  private func normalizedProjectName(_ name: String) -> String {
    name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
  }

  private func normalizeList(_ values: [String]) -> [String] {
    var seen: Set<String> = []
    var normalized: [String] = []
    for value in values {
      let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmed.isEmpty, !seen.contains(trimmed.lowercased()) else { continue }
      seen.insert(trimmed.lowercased())
      normalized.append(trimmed)
    }
    return normalized
  }

  private func parseQuickCaptureDueDate(_ rawDate: String?) -> Date? {
    Self.parseModelDueDate(rawDate)
  }

  /// A date with no time of day is due at the end of that day, 23:59 local — not at the midnight
  /// that starts it, which would make "due Friday" overdue all of Friday.
  static func parseModelDueDate(_ rawDate: String?, timeZone: TimeZone = .current) -> Date? {
    guard let trimmed = rawDate?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
      return nil
    }

    let fractionalFormatter = ISO8601DateFormatter()
    fractionalFormatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let date = fractionalFormatter.date(from: trimmed) {
      return date
    }

    let isoFormatter = ISO8601DateFormatter()
    if let date = isoFormatter.date(from: trimmed) {
      return date
    }

    let dateFormatter = DateFormatter()
    dateFormatter.locale = Locale(identifier: "en_US_POSIX")
    dateFormatter.timeZone = timeZone
    dateFormatter.dateFormat = "yyyy-MM-dd"
    guard let day = dateFormatter.date(from: trimmed) else { return nil }

    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    return calendar.date(bySettingHour: 23, minute: 59, second: 0, of: day)
  }

  private func quickCaptureSystemPrompt() -> String {
    """
    You classify one quick-capture input for Serenity, a private task and journal app.
    Choose exactly one mode for the whole input: tasks or journal.
    Do not require or rely on the user saying this is a journal or task list.
    If the input is actionable, split it into separate tasks. If it is reflective, emotional, observational, or narrative, return one journal entry.
    When a note mixes reflection with something to do, choose tasks if it names at least one concrete action, and carry the reflective part into that task's description; otherwise choose journal.
    Prefer the listed projects and available tags when they fit. Return null when no project fits.
    If existing tags are insufficient, create concise new tags in the task or journal tags array.
    Create a new project only when the task clearly belongs to a durable project that is not represented by an active existing project.
    For new projects, add them to newProjects and reference them from tasks by exact projectName.
    Return dueDate as an ISO 8601 string when the user implies a date or time, otherwise null. A day with no time of day is a plain yyyy-MM-dd date; it means the end of that day.
    Resolve every relative date against the current time and timezone given below, and include that
    same UTC offset in the dueDate you return — never assume UTC.
    "Tonight", "today" and "by end of day" all mean the end of the current local day, not the start
    of the next one.
    Return concise task titles. Journal content is the user's text copied verbatim: no rewording, summarising or correcting.
    confidence is the probability, from 0 to 1, that the user saves your draft without changing anything.
    """
  }

  private func quickCaptureUserPrompt(
    input: String,
    projects: [AIQuickCaptureProjectContext],
    availableTags: [String],
    now: Date
  ) -> String {
    // Archived projects are left out rather than listed with an instruction to ignore them.
    let encodedProjects = (try? jsonString(projects.filter { !$0.archived })) ?? "[]"
    let encodedTags = (try? jsonString(availableTags)) ?? "[]"
    let localFormatter = ISO8601DateFormatter()
    localFormatter.timeZone = .current
    localFormatter.formatOptions = [.withInternetDateTime]
    let nowText = localFormatter.string(from: now)

    return """
    Current time: \(nowText) (timezone \(TimeZone.current.identifier))

    Projects:
    \(encodedProjects)

    Available tags:
    \(encodedTags)

    User input:
    \(input)
    """
  }

  /// A second try at the same request. The original prompt goes back in full — input, format, length
  /// target — because a reply rewritten without it drifts from what was asked. The schema is not
  /// repeated: the provider call attaches or enforces it.
  func repairPrompt(originalPrompt: String, invalidResponse: String, problem: String) -> String {
    """
    \(originalPrompt)

    Your previous reply to this request was not usable: \(problem)

    Previous reply:
    \(invalidResponse)

    Answer the same request again as one corrected JSON object.
    """
  }

  private func quickCaptureSchema() -> [String: Any] {
    [
      "title": "quick_capture_classification",
      "type": "object",
      "additionalProperties": false,
      "required": ["kind", "confidence", "newProjects", "tasks", "journal"],
      "properties": [
        "kind": [
          "type": "string",
          "enum": ["tasks", "journal"],
        ],
        "confidence": [
          "type": "number",
          "minimum": 0,
          "maximum": 1,
        ],
        "newProjects": [
          "type": "array",
          "items": [
            "type": "object",
            "additionalProperties": false,
            "required": ["name", "description"],
            "properties": [
              "name": ["type": "string"],
              "description": ["type": ["string", "null"]],
            ],
          ],
        ],
        "tasks": [
          "type": "array",
          "items": [
            "type": "object",
            "additionalProperties": false,
            "required": ["title", "description", "priority", "dueDate", "projectId", "projectName", "tags", "subtasks"],
            "properties": [
              "title": ["type": "string"],
              "description": ["type": ["string", "null"]],
              "priority": ["type": ["string", "null"], "enum": ["low", "medium", "high", NSNull()]],
              "dueDate": ["type": ["string", "null"]],
              "projectId": ["type": ["string", "null"]],
              "projectName": ["type": ["string", "null"]],
              "tags": ["type": "array", "items": ["type": "string"]],
              "subtasks": ["type": "array", "items": ["type": "string"]],
            ],
          ],
        ],
        "journal": [
          "type": ["object", "null"],
          "additionalProperties": false,
          "required": ["title", "content", "mood", "tags"],
          "properties": [
            "title": ["type": ["string", "null"]],
            "content": ["type": "string"],
            "mood": ["type": ["string", "null"], "enum": ["happy", "neutral", "sad", "excited", "stressed", NSNull()]],
            "tags": ["type": "array", "items": ["type": "string"]],
          ],
        ],
      ],
    ]
  }

  private func jsonString<T: Encodable>(_ value: T) throws -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    let data = try encoder.encode(value)
    guard let string = String(data: data, encoding: .utf8) else {
      throw AIWorkflowError.invalidQuickCaptureResponse("Failed to encode context")
    }
    return string
  }

  private func jsonString(_ value: [String: Any]) throws -> String {
    let data = try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])
    guard let string = String(data: data, encoding: .utf8) else {
      throw AIWorkflowError.invalidQuickCaptureResponse("Failed to encode schema")
    }
    return string
  }

  private func chooseCredential(settings: AISettingsEntity) throws -> AICredentialSelectionResult {
    let repositories = try requireRepositoriesSync()
    let enabledCredentials = try repositories.credentials.fetchAll(enabledOnly: true)
      .sorted { lhs, rhs in
        if lhs.priority == rhs.priority {
          return lhs.createdAt < rhs.createdAt
        }
        return lhs.priority < rhs.priority
      }

    var ordered = enabledCredentials
    if let preferred = settings.activeProvider {
      ordered.sort { lhs, rhs in
        if lhs.provider == preferred && rhs.provider != preferred { return true }
        if lhs.provider != preferred && rhs.provider == preferred { return false }
        return lhs.priority < rhs.priority
      }
    }

    for credential in ordered {
      let keychainKey = keychainKeyForCredential(credential.id)
      if let secret = try secretStore.secret(for: keychainKey), !secret.isEmpty {
        let model = resolvedModel(for: credential, settings: settings)
        return AICredentialSelectionResult(credential: credential, apiKey: secret, model: model)
      }

      try repositories.credentials.recordError(id: credential.id, message: "Missing keychain secret", at: Date())
    }

    throw AIWorkflowError.noCredentialConfigured
  }

  private func chooseCredential(id: String) throws -> AICredentialSelectionResult {
    let repositories = try requireRepositoriesSync()
    guard let credential = try repositories.credentials.fetchByID(id), credential.enabled else {
      throw AIWorkflowError.credentialNotFound(id)
    }

    let keychainKey = keychainKeyForCredential(credential.id)
    guard let secret = try secretStore.secret(for: keychainKey), !secret.isEmpty else {
      try repositories.credentials.recordError(id: credential.id, message: "Missing keychain secret", at: Date())
      throw AIWorkflowError.missingCredentialSecret(credential.id)
    }

    let settings = try repositories.settings.fetch() ?? .defaultValue
    let model = resolvedModel(for: credential, settings: settings)
    return AICredentialSelectionResult(credential: credential, apiKey: secret, model: model)
  }

  /// Resolution order: the credential's own model, then the provider-wide setting, then the curated
  /// default when the key's verified list carries it, then that list's first entry, and only then
  /// the compiled-in catalog — which goes stale as hosted models reach end of life.
  private func resolvedModel(for credential: AICredentialEntity, settings: AISettingsEntity) -> String {
    if let preference = credential.modelPreference?.trimmingCharacters(in: .whitespacesAndNewlines),
       !preference.isEmpty {
      return preference
    }
    if let configured = settingsPreferredModel(for: credential.provider, settings: settings) {
      return configured
    }
    let verified = decodeAvailableModels(from: credential.metadataJSON)
    if !verified.isEmpty {
      return AIProviderModelCatalog.defaultModel(for: credential.provider, verifiedModels: verified)
    }
    return catalogFallbackModel(for: credential.provider)
  }

  private func settingsPreferredModel(
    for provider: AICredentialProvider,
    settings: AISettingsEntity
  ) -> String? {
    let configured: String?
    switch provider {
    case .openai:
      configured = settings.preferredModels?.openai
    case .gemini:
      configured = settings.preferredModels?.gemini
    case .anthropic:
      configured = settings.preferredModels?.anthropic
    case .nvidia:
      configured = settings.preferredModels?.nvidia
    case .custom:
      // Several custom domains share this provider, so a model belongs to a credential, not here.
      configured = nil
    }
    guard let trimmed = configured?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
      return nil
    }
    return trimmed
  }

  func decodeAvailableModels(from metadataJSON: String) -> [String] {
    AIProviderModelCatalog.verifiedModels(inMetadata: metadataJSON)
  }

  private func catalogFallbackModel(for provider: AICredentialProvider) -> String {
    if let head = AIProviderModelCatalog.models[provider]?.first {
      return head
    }
    switch provider {
    case .openai:
      return "gpt-5.5"
    case .gemini:
      return "gemini-3-pro-preview"
    case .anthropic:
      return "claude-sonnet-5"
    case .nvidia:
      return "nvidia/nemotron-3.5-lightning-30b-a3b"
    case .custom:
      // A custom domain has no compiled-in catalog; its models are whatever it verified.
      return ""
    }
  }

  /// A key that fails is marked on its credential. Unusable output is the model's fault, not the
  /// key's, so it counts as a request and is logged without touching the credential's error state.
  private func recordFailure(_ error: Error, repositories: GRDBAIRepositorySet, selection: AICredentialSelectionResult) {
    guard Self.isOutputError(error) else {
      try? repositories.credentials.recordError(id: selection.credential.id, message: error.localizedDescription, at: Date())
      return
    }
    AppLogger.error("AI output error from \(selection.model): \(error.localizedDescription)")
    try? repositories.credentials.recordOutputError(id: selection.credential.id, at: Date())
  }

  static func isOutputError(_ error: Error) -> Bool {
    switch error {
    case AIWorkflowError.invalidQuickCaptureResponse,
         AIWorkflowError.invalidSlackResponse,
         AIWorkflowError.invalidCaptureDraftResponse,
         AIWorkflowError.invalidStandupResponse,
         AIWorkflowError.modelCannotReadPhotos:
      return true
    case AIProviderAPIError.decoding, AIProviderAPIError.invalidResponse, AIProviderAPIError.incompleteResponse:
      return true
    default:
      return false
    }
  }

  private func recordUsage(
    repositories: GRDBAIRepositorySet,
    selection: AICredentialSelectionResult,
    operation: AIUsageOperation,
    promptTokens: Int,
    completionTokens: Int
  ) throws {
    let total = promptTokens + completionTokens
    let provider = usageProviderForCredential(selection.credential.provider)
    try AIUsageCostService.seedDefaultRatesIfNeeded(repositories: repositories)
    let cost = try AIUsageCostService.calculateCosts(
      provider: provider,
      model: selection.model,
      promptTokens: promptTokens,
      completionTokens: completionTokens,
      repositories: repositories
    )
    let usage = AIUsageEntity(
      id: UUID().uuidString,
      timestamp: Date(),
      provider: provider,
      operation: operation,
      model: selection.model,
      promptTokens: promptTokens,
      completionTokens: completionTokens,
      totalTokens: total,
      inputCostUSD: cost.inputCostUSD,
      outputCostUSD: cost.outputCostUSD,
      totalCostUSD: cost.totalCostUSD
    )
    try repositories.usage.save(usage)
    try repositories.credentials.recordSuccess(id: selection.credential.id, tokensUsed: total, at: Date())
  }

  private func providerForCredential(_ provider: AICredentialProvider) -> AIProvider {
    switch provider {
    case .openai:
      return .openai
    case .gemini:
      return .gemini
    case .anthropic:
      return .anthropic
    case .nvidia:
      return .nvidia
    case .custom:
      return .custom
    }
  }

  private func usageProviderForCredential(_ provider: AICredentialProvider) -> AIUsageProvider {
    switch provider {
    case .openai:
      return .openai
    case .gemini:
      return .gemini
    case .anthropic:
      return .anthropic
    case .nvidia:
      return .nvidia
    case .custom:
      return .custom
    }
  }

  private func keychainKeyForCredential(_ id: String) -> String {
    AICredentialSyncPlan.account(forCredential: id)
  }

  private func requireRepositories() async throws -> GRDBAIRepositorySet {
    if let repositories {
      return repositories
    }

    _ = try await sqliteBackendAdapter.bootstrap()
    let created = try sqliteBackendAdapter.makeAIRepositories(pendingStore: pendingSyncStore)
    repositories = created
    return created
  }

  private func requireRepositoriesSync() throws -> GRDBAIRepositorySet {
    if let repositories {
      return repositories
    }

    throw AIWorkflowError.noCredentialConfigured
  }
}

struct AIUsageCostBreakdown: Equatable, Sendable {
  let inputCostUSD: Double?
  let outputCostUSD: Double?
  let totalCostUSD: Double?

  static let unavailable = AIUsageCostBreakdown(
    inputCostUSD: nil,
    outputCostUSD: nil,
    totalCostUSD: nil
  )
}

enum AIUsageCostService {
  static let liteLLMPricingURL = URL(
    string: "https://raw.githubusercontent.com/BerriAI/litellm/main/model_prices_and_context_window.json"
  )!

  private static let defaultRates: [AIModelRateEntity] = [
    AIModelRateEntity(provider: .openai, model: "gpt-5.5", inputUSDPerMillion: 5.0, outputUSDPerMillion: 30.0, source: .seeded),
    AIModelRateEntity(provider: .openai, model: "gpt-5.5-pro", inputUSDPerMillion: 30.0, outputUSDPerMillion: 180.0, source: .seeded),
    AIModelRateEntity(provider: .openai, model: "gpt-5.4", inputUSDPerMillion: 2.5, outputUSDPerMillion: 15.0, source: .seeded),
    AIModelRateEntity(provider: .openai, model: "gpt-5.4-pro", inputUSDPerMillion: 30.0, outputUSDPerMillion: 180.0, source: .seeded),
    AIModelRateEntity(provider: .openai, model: "gpt-5.4-mini", inputUSDPerMillion: 0.75, outputUSDPerMillion: 4.5, source: .seeded),
    AIModelRateEntity(provider: .openai, model: "gpt-5.4-nano", inputUSDPerMillion: 0.2, outputUSDPerMillion: 1.25, source: .seeded),
    AIModelRateEntity(provider: .anthropic, model: "claude-sonnet-5", inputUSDPerMillion: 2.0, outputUSDPerMillion: 10.0, source: .seeded),
    AIModelRateEntity(provider: .anthropic, model: "claude-opus-5-5", inputUSDPerMillion: 4.0, outputUSDPerMillion: 20.0, source: .seeded),
    AIModelRateEntity(provider: .anthropic, model: "claude-opus-5", inputUSDPerMillion: 5.0, outputUSDPerMillion: 25.0, source: .seeded),
    AIModelRateEntity(provider: .anthropic, model: "claude-fable-5-1", inputUSDPerMillion: 10.0, outputUSDPerMillion: 50.0, source: .seeded),
    AIModelRateEntity(provider: .anthropic, model: "claude-opus-4-8", inputUSDPerMillion: 5.0, outputUSDPerMillion: 25.0, source: .seeded),
    AIModelRateEntity(provider: .anthropic, model: "claude-opus-4-7", inputUSDPerMillion: 5.0, outputUSDPerMillion: 25.0, source: .seeded),
    AIModelRateEntity(provider: .anthropic, model: "claude-opus-4-6", inputUSDPerMillion: 5.0, outputUSDPerMillion: 25.0, source: .seeded),
    AIModelRateEntity(provider: .anthropic, model: "claude-sonnet-4-6", inputUSDPerMillion: 3.0, outputUSDPerMillion: 15.0, source: .seeded),
    AIModelRateEntity(provider: .anthropic, model: "claude-opus-4-5", inputUSDPerMillion: 5.0, outputUSDPerMillion: 25.0, source: .seeded),
    AIModelRateEntity(provider: .anthropic, model: "claude-sonnet-4-5", inputUSDPerMillion: 3.0, outputUSDPerMillion: 15.0, source: .seeded),
    AIModelRateEntity(provider: .anthropic, model: "claude-haiku-4-5", inputUSDPerMillion: 1.0, outputUSDPerMillion: 5.0, source: .seeded),
    AIModelRateEntity(provider: .gemini, model: "gemini-3-pro-preview", inputUSDPerMillion: 2.0, outputUSDPerMillion: 12.0, source: .seeded),
    AIModelRateEntity(provider: .gemini, model: "gemini-3-flash-preview", inputUSDPerMillion: 0.5, outputUSDPerMillion: 3.0, source: .seeded),
    AIModelRateEntity(provider: .gemini, model: "gemini-2.5-pro", inputUSDPerMillion: 1.25, outputUSDPerMillion: 10.0, source: .seeded),
    AIModelRateEntity(provider: .gemini, model: "gemini-2.5-flash-preview-09-2025", inputUSDPerMillion: 0.3, outputUSDPerMillion: 2.5, source: .seeded),
    AIModelRateEntity(provider: .gemini, model: "gemini-2.5-flash", inputUSDPerMillion: 0.3, outputUSDPerMillion: 2.5, source: .seeded),
    AIModelRateEntity(provider: .gemini, model: "gemini-2.5-flash-lite", inputUSDPerMillion: 0.1, outputUSDPerMillion: 0.4, source: .seeded),
    AIModelRateEntity(provider: .nvidia, model: "nvidia/nemotron-3.5-lightning-30b-a3b", inputUSDPerMillion: 0.1, outputUSDPerMillion: 0.4, source: .seeded),
    AIModelRateEntity(provider: .nvidia, model: "nvidia/nemotron-nano-3-30b-a3b", inputUSDPerMillion: 0.1, outputUSDPerMillion: 0.4, source: .seeded),
    AIModelRateEntity(provider: .nvidia, model: "nvidia/nemotron-3-super-120b-a12b", inputUSDPerMillion: 0.3, outputUSDPerMillion: 1.2, source: .seeded),
    AIModelRateEntity(provider: .nvidia, model: "nvidia/nemotron-3-ultra-550b-a55b", inputUSDPerMillion: 0.9, outputUSDPerMillion: 3.6, source: .seeded),
    AIModelRateEntity(provider: .nvidia, model: "openai/gpt-oss-120b", inputUSDPerMillion: 0.15, outputUSDPerMillion: 0.6, source: .seeded),
    AIModelRateEntity(provider: .nvidia, model: "deepseek-ai/deepseek-v4-flash-0731", inputUSDPerMillion: 0.27, outputUSDPerMillion: 1.1, source: .seeded),
  ]

  static func seedDefaultRatesIfNeeded(repositories: GRDBAIRepositorySet) throws {
    let existing = try repositories.modelRates.fetchAll()
    let defaultKeys = Set(defaultRates.map { rate in
      "\(rate.provider.rawValue)::\(rate.model.lowercased())"
    })

    for rate in existing where rate.source == .seeded {
      let key = "\(rate.provider.rawValue)::\(rate.model.lowercased())"
      if !defaultKeys.contains(key) {
        try repositories.modelRates.delete(provider: rate.provider, model: rate.model)
      }
    }

    for defaultRate in defaultRates {
      if let current = existing.first(where: {
        $0.provider == defaultRate.provider &&
        $0.model.caseInsensitiveCompare(defaultRate.model) == .orderedSame
      }) {
        guard current.source == .seeded else { continue }
        if current.inputUSDPerMillion != defaultRate.inputUSDPerMillion ||
          current.outputUSDPerMillion != defaultRate.outputUSDPerMillion {
          try repositories.modelRates.save(defaultRate)
        }
      } else {
        try repositories.modelRates.save(defaultRate)
      }
    }
  }

  static func resetRatesToDefaults(repositories: GRDBAIRepositorySet) throws {
    try repositories.modelRates.deleteAll()
    try repositories.modelRates.saveMany(defaultRates)
  }

  static func calculateCosts(
    provider: AIUsageProvider,
    model: String?,
    promptTokens: Int,
    completionTokens: Int,
    repositories: GRDBAIRepositorySet
  ) throws -> AIUsageCostBreakdown {
    let model = normalizedModel(model)
    guard !model.isEmpty,
          let rate = try resolveRate(provider: provider, model: model, repositories: repositories) else {
      return .unavailable
    }

    let inputCost = (Double(promptTokens) / 1_000_000) * rate.inputUSDPerMillion
    let outputCost = (Double(completionTokens) / 1_000_000) * rate.outputUSDPerMillion
    return AIUsageCostBreakdown(
      inputCostUSD: roundToMicros(inputCost),
      outputCostUSD: roundToMicros(outputCost),
      totalCostUSD: roundToMicros(inputCost + outputCost)
    )
  }

  /// A custom domain proxies models it did not publish, so when it has no price of its own,
  /// whoever does publish that model name sets the rate. Every other provider matches only itself.
  static func resolveRate(
    provider: AIUsageProvider,
    model: String,
    repositories: GRDBAIRepositorySet
  ) throws -> AIModelRateEntity? {
    if let own = try repositories.modelRates.fetch(provider: provider, model: model) {
      return own
    }
    guard provider == .custom else { return nil }
    return try repositories.modelRates.fetchAcrossProviders(model: model).first
  }

  @discardableResult
  static func backfillMissingCostsIfNeeded(
    repositories: GRDBAIRepositorySet,
    settings: AISettingsEntity,
    provider: AIUsageProvider? = nil,
    model: String? = nil
  ) throws -> Int {
    let usageRows = try repositories.usage.fetchAll(limit: 10_000)
    var updatedCount = 0
    let requestedModel = normalizedModel(model)

    for row in usageRows {
      if let provider, row.provider != provider {
        continue
      }

      let resolvedModel = resolvedModel(for: row, settings: settings)
      if !requestedModel.isEmpty,
         resolvedModel.caseInsensitiveCompare(requestedModel) != .orderedSame {
        continue
      }

      guard !resolvedModel.isEmpty else { continue }
      let hasModel = normalizedModel(row.model).caseInsensitiveCompare(resolvedModel) == .orderedSame
      if hasModel, row.totalCostUSD != nil {
        continue
      }

      let cost = try calculateCosts(
        provider: row.provider,
        model: resolvedModel,
        promptTokens: row.promptTokens,
        completionTokens: row.completionTokens,
        repositories: repositories
      )

      var updated = row
      updated.model = resolvedModel
      updated.inputCostUSD = cost.inputCostUSD
      updated.outputCostUSD = cost.outputCostUSD
      updated.totalCostUSD = cost.totalCostUSD
      try repositories.usage.save(updated)
      updatedCount += 1
    }

    return updatedCount
  }

  static func resolvedModel(for usage: AIUsageEntity, settings: AISettingsEntity) -> String {
    let existing = normalizedModel(usage.model)
    if !existing.isEmpty {
      return existing
    }

    switch usage.provider {
    case .openai:
      return normalizedModel(settings.preferredModels?.openai ?? AIProviderModelCatalog.models[.openai]?.first)
    case .gemini:
      return normalizedModel(settings.preferredModels?.gemini ?? AIProviderModelCatalog.models[.gemini]?.first)
    case .anthropic:
      return normalizedModel(settings.preferredModels?.anthropic ?? AIProviderModelCatalog.models[.anthropic]?.first)
    case .nvidia:
      return normalizedModel(settings.preferredModels?.nvidia ?? AIProviderModelCatalog.models[.nvidia]?.first)
    case .custom:
      // Nothing to fall back on: a custom domain's model is recorded on the usage row itself.
      return ""
    }
  }

  static func fetchLiteLLMRate(provider: AIUsageProvider, model: String) async throws -> AIModelRateEntity? {
    let (data, _) = try await URLSession.shared.data(from: liteLLMPricingURL)
    return try parseLiteLLMRate(provider: provider, model: model, data: data)
  }

  static func parseLiteLLMRate(provider: AIUsageProvider, model: String, data: Data) throws -> AIModelRateEntity? {
    let object = try JSONSerialization.jsonObject(with: data)
    guard let pricing = object as? [String: Any] else { return nil }
    let normalizedProvider = provider.litellmSlug.lowercased()
    let normalizedModel = normalizedModel(model)
    let candidates = pricing.compactMap { key, value -> (String, [String: Any])? in
      guard let details = value as? [String: Any] else { return nil }
      return (key, details)
    }

    let eligible = candidates.filter { _, details in
      // A custom domain is a proxy: LiteLLM files its models under whoever publishes them.
      guard provider != .custom else { return true }
      return (details["litellm_provider"] as? String)?.lowercased() == normalizedProvider
    }
    let match = modelLookupAliases(for: normalizedModel, provider: normalizedProvider).lazy.compactMap { modelAlias in
      eligible.first { key, _ in key.lowercased() == modelAlias.lowercased() } ??
        eligible.first { key, _ in modelKeyMatches(key, model: modelAlias, provider: normalizedProvider) }
    }.first

    guard let match,
          let inputCost = doubleValue(match.1["input_cost_per_token"]),
          let outputCost = doubleValue(match.1["output_cost_per_token"]) else {
      return nil
    }

    let publisher = provider == .custom
      ? usageProvider(forLiteLLMSlug: match.1["litellm_provider"] as? String) ?? .custom
      : provider

    return AIModelRateEntity(
      provider: publisher,
      model: normalizedModel,
      inputUSDPerMillion: roundToMicros(inputCost * 1_000_000),
      outputUSDPerMillion: roundToMicros(outputCost * 1_000_000),
      source: .litellm
    )
  }

  /// Reverse of `litellmSlug`: the provider LiteLLM says publishes a model, so a rate found for a
  /// custom domain is filed under its real owner rather than masquerading as a custom price.
  private static func usageProvider(forLiteLLMSlug slug: String?) -> AIUsageProvider? {
    guard let slug = slug?.lowercased() else { return nil }
    return AIUsageProvider.allCases.first { $0 != .custom && $0.litellmSlug == slug }
  }

  private static func modelKeyMatches(_ key: String, model: String, provider: String) -> Bool {
    let normalizedKey = key.lowercased()
    let normalizedModel = model.lowercased()
    return normalizedKey == normalizedModel ||
      normalizedKey == "\(provider)/\(normalizedModel)" ||
      normalizedKey.hasSuffix("/\(normalizedModel)")
  }

  private static func modelLookupAliases(for model: String, provider: String) -> [String] {
    var aliases = [model]

    // Gemini publishes some models only under a `-preview` key, and a custom domain may proxy one.
    let mayBeGemini = provider == AIUsageProvider.gemini.rawValue || provider == AIUsageProvider.custom.rawValue
    if mayBeGemini, !model.hasSuffix("-preview") {
      aliases.append("\(model)-preview")
    }

    return aliases
  }

  private static func doubleValue(_ value: Any?) -> Double? {
    if let double = value as? Double { return double }
    if let int = value as? Int { return Double(int) }
    if let string = value as? String { return Double(string) }
    return nil
  }

  private static func normalizedModel(_ model: String?) -> String {
    model?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
  }

  private static func roundToMicros(_ value: Double) -> Double {
    (value * 1_000_000).rounded() / 1_000_000
  }
}
