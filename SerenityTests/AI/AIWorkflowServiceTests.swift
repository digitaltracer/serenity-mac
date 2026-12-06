import XCTest
@testable import SerenityMac

final class AIWorkflowServiceTests: XCTestCase {
  func testModelCallsFailWithoutCredentials() async throws {
    let (service, _, _) = try makeService()

    do {
      _ = try await service.suggestJournalTitle(content: "A long walk")
      XCTFail("Expected missing credential error")
    } catch let error as AIWorkflowError {
      XCTAssertEqual(error, .noCredentialConfigured)
    }
  }

  func testCredentialFailoverSkipsMissingKeychainSecret() async throws {
    let usedModel = ModelBox()
    let (service, backend, secretServiceName) = try makeService { _, _, model, _, _, _ in
      usedModel.value = model
      return AIProviderTextGenerationResponse(text: #"{"title":"A long walk"}"#, promptTokens: 5, completionTokens: 3)
    }

    let first = try await service.addCredential(
      provider: .openai,
      name: "Primary",
      apiKey: "sk-primary",
      modelPreference: "gpt-4o"
    )
    _ = try await service.addCredential(
      provider: .gemini,
      name: "Secondary",
      apiKey: "gm-secondary",
      modelPreference: "gemini-3-flash-preview"
    )

    try backend.delete(service: secretServiceName, key: "ai.credentials.\(first.id).apiKey")

    let title = try await service.suggestJournalTitle(content: "Walked to the river")
    XCTAssertEqual(title, "A long walk")
    XCTAssertEqual(usedModel.value, "gemini-3-flash-preview")

    let snapshot = try await service.fetchSnapshot(limit: 20)
    XCTAssertEqual(snapshot.usage.first?.provider, .gemini)
  }

  func testWeeklyReviewSkipsTheModelWithoutAKey() async throws {
    let (service, _, _) = try makeService { _, _, _, _, _, _ in
      XCTFail("No key, so no call")
      return AIProviderTextGenerationResponse(text: "{}", promptTokens: 0, completionTokens: 0)
    }

    let reply = try await service.writeWeeklyReview(userPrompt: "{}")
    XCTAssertNil(reply)
  }

  func testWeeklyReviewLogsUsageAsAWeeklyReview() async throws {
    let systemPrompt = ModelBox()
    let (service, _, _) = try makeService { _, _, _, system, _, _ in
      systemPrompt.value = system
      return AIProviderTextGenerationResponse(text: #"{"findings":[]}"#, promptTokens: 120, completionTokens: 30)
    }
    _ = try await service.addCredential(provider: .openai, name: "OpenAI", apiKey: "sk", modelPreference: "gpt-5.5")

    let reply = try await service.writeWeeklyReview(userPrompt: "{}")

    XCTAssertEqual(reply, #"{"findings":[]}"#)
    XCTAssertTrue(systemPrompt.value?.contains("Every number you write must appear in the records") ?? false)
    let usage = try await service.fetchSnapshot(limit: 5).usage
    XCTAssertEqual(usage.first?.operation, .recap)
    XCTAssertEqual(usage.first?.totalTokens, 150)
    XCTAssertEqual(usage.first?.operation.label, "Weekly review")
  }

  func testClassifyQuickCaptureSplitsMultipleTasksAndKeepsNewProject() async throws {
    let (service, _, _) = try makeService { _, _, _, _, _, _ in
      AIProviderTextGenerationResponse(
        text: """
        {
          "kind": "tasks",
          "confidence": 0.92,
          "newProjects": [
            {
              "name": "Home Ops",
              "description": "Household errands and appointments"
            }
          ],
          "tasks": [
            {
              "title": "Send budget report",
              "description": "Share the latest budget report",
              "priority": "high",
              "dueDate": "2026-05-18T09:00:00Z",
              "projectId": "work",
              "projectName": null,
              "tags": ["Finance", "reports"],
              "subtasks": ["Review numbers", "Email team"]
            },
            {
              "title": "Buy groceries",
              "description": null,
              "priority": null,
              "dueDate": null,
              "projectId": "archived-home",
              "projectName": "Home Ops",
              "tags": ["Errands"],
              "subtasks": []
            }
          ],
          "journal": null
        }
        """,
        promptTokens: 20,
        completionTokens: 40
      )
    }
    let credential = try await service.addCredential(provider: .openai, name: "OpenAI", apiKey: "sk-test", modelPreference: "gpt-4o")

    let classification = try await service.classifyQuickCapture(
      input: "send budget report tomorrow and buy groceries",
      credentialID: credential.id,
      projects: [
        AIQuickCaptureProjectContext(id: "work", name: "Work", description: nil, archived: false),
        AIQuickCaptureProjectContext(id: "archived-home", name: "Old Home", description: nil, archived: true),
      ],
      availableTags: ["finance"],
      now: Date()
    )

    XCTAssertEqual(classification.kind, .tasks)
    XCTAssertEqual(classification.newProjects.count, 1)
    XCTAssertEqual(classification.newProjects.first?.name, "Home Ops")
    XCTAssertEqual(classification.newProjects.first?.description, "Household errands and appointments")
    XCTAssertEqual(classification.tasks.count, 2)
    XCTAssertEqual(classification.tasks[0].projectId, "work")
    XCTAssertNil(classification.tasks[0].projectName)
    XCTAssertEqual(classification.tasks[0].priority, .high)
    XCTAssertEqual(classification.tasks[0].tags, ["finance", "reports"])
    XCTAssertNil(classification.tasks[1].projectId)
    XCTAssertEqual(classification.tasks[1].projectName, "Home Ops")
    XCTAssertEqual(classification.tasks[1].tags, ["errands"])
    XCTAssertEqual(classification.tasks[1].priority, .medium)
  }

  func testClassifyQuickCaptureReturnsSingleJournalEntry() async throws {
    let (service, _, _) = try makeService { _, _, _, _, _, _ in
      AIProviderTextGenerationResponse(
        text: """
        {
          "kind": "journal",
          "confidence": 0.88,
          "newProjects": [],
          "tasks": [],
          "journal": {
            "title": "A quieter morning",
            "content": "I felt calmer today after taking a walk before work.",
            "mood": "happy",
            "tags": ["reflection"]
          }
        }
        """,
        promptTokens: 15,
        completionTokens: 30
      )
    }
    let credential = try await service.addCredential(provider: .openai, name: "OpenAI", apiKey: "sk-test", modelPreference: "gpt-4o")

    let classification = try await service.classifyQuickCapture(
      input: "I felt calmer today after taking a walk before work.",
      credentialID: credential.id,
      projects: [],
      availableTags: [],
      now: Date()
    )

    XCTAssertEqual(classification.kind, .journal)
    XCTAssertEqual(classification.journal?.title, "A quieter morning")
    XCTAssertEqual(classification.journal?.mood, .happy)
    XCTAssertTrue(classification.tasks.isEmpty)
  }

  func testClassifyQuickCaptureRetriesMalformedJSONOnce() async throws {
    var callCount = 0
    let (service, _, _) = try makeService { _, _, _, _, _, _ in
      callCount += 1
      if callCount == 1 {
        return AIProviderTextGenerationResponse(text: "not json", promptTokens: 5, completionTokens: 5)
      }
      return AIProviderTextGenerationResponse(
        text: """
        {
          "kind": "tasks",
          "confidence": 0.81,
          "newProjects": [],
          "tasks": [
            {
              "title": "Book dentist appointment",
              "description": null,
              "priority": "medium",
              "dueDate": null,
              "projectId": null,
              "projectName": null,
              "tags": [],
              "subtasks": []
            }
          ],
          "journal": null
        }
        """,
        promptTokens: 8,
        completionTokens: 16
      )
    }
    let credential = try await service.addCredential(provider: .openai, name: "OpenAI", apiKey: "sk-test", modelPreference: "gpt-4o")

    let classification = try await service.classifyQuickCapture(
      input: "book dentist appointment",
      credentialID: credential.id,
      projects: [],
      availableTags: [],
      now: Date()
    )

    XCTAssertEqual(callCount, 2)
    XCTAssertEqual(classification.tasks.first?.title, "Book dentist appointment")
  }

  /// A bare status code makes a rejected model id or payload field unguessable, so the provider's
  /// own explanation has to reach the toast.
  func testUnexpectedStatusCarriesProviderDetail() {
    let detailed = AIProviderAPIError.unexpected(400, "invalid model id")
    XCTAssertEqual(detailed.errorDescription, "Provider returned HTTP 400: invalid model id")

    XCTAssertEqual(AIProviderAPIError.unexpected(500, nil).errorDescription, "Provider returned HTTP 500")
    XCTAssertEqual(AIProviderAPIError.unexpected(500, "").errorDescription, "Provider returned HTTP 500")
  }

  /// LiteLLM files NIM models under `nvidia_nim`; matching on the raw value would resolve no rate
  /// and log every NIM request at zero cost without surfacing an error.
  func testLiteLLMSlugMapsNvidiaOntoNvidiaNim() {
    XCTAssertEqual(AIUsageProvider.nvidia.litellmSlug, "nvidia_nim")
    XCTAssertEqual(AIUsageProvider.openai.litellmSlug, "openai")
    XCTAssertEqual(AIUsageProvider.gemini.litellmSlug, "gemini")
    XCTAssertEqual(AIUsageProvider.anthropic.litellmSlug, "anthropic")
  }

  func testNvidiaCatalogModelsAreNamespaced() {
    let models = AIProviderModelCatalog.models[.nvidia] ?? []
    XCTAssertFalse(models.isEmpty)
    for model in models {
      XCTAssertTrue(model.contains("/"), "NIM model ids are namespaced; \(model) is not")
    }
  }

  /// The generic DecodingError text names neither the field nor the path, which leaves both the
  /// toast and the repair prompt with nothing to act on.
  func testDecodingFailureNamesTheMissingField() throws {
    struct Payload: Decodable {
      let kind: String
      let confidence: Double
    }

    let missingKey = Data(#"{"confidence": 0.9}"#.utf8)
    do {
      _ = try JSONDecoder().decode(Payload.self, from: missingKey)
      XCTFail("Expected a decoding failure")
    } catch {
      let reason = AIWorkflowService.describeDecodingFailure(error)
      XCTAssertTrue(reason.contains("kind"), reason)
      XCTAssertTrue(reason.contains("missing required field"), reason)
    }

    let wrongType = Data(#"{"kind": "tasks", "confidence": "high"}"#.utf8)
    do {
      _ = try JSONDecoder().decode(Payload.self, from: wrongType)
      XCTFail("Expected a decoding failure")
    } catch {
      let reason = AIWorkflowService.describeDecodingFailure(error)
      XCTAssertTrue(reason.contains("confidence"), reason)
      XCTAssertTrue(reason.contains("wrong type"), reason)
    }

    XCTAssertEqual(
      AIWorkflowService.topLevelKeys(of: Data(#"{"b": 1, "a": 2}"#.utf8)),
      "a, b"
    )
    XCTAssertEqual(AIWorkflowService.topLevelKeys(of: Data("not json".utf8)), "unparseable")
  }

  /// Reasoning text is deliberation, not the answer. Handing it to the JSON decoder produced
  /// "malformed JSON at the root object" and hid the real cause.
  func testIncompleteResponseNamesTheReasoningOnlyReply() {
    let error = AIProviderAPIError.incompleteResponse(
      "the model returned 3819 characters of reasoning and no answer before hitting the token limit. Try a non-reasoning model."
    )
    let described = try? XCTUnwrap(error.errorDescription)
    XCTAssertEqual(
      described,
      "Provider response was incomplete: the model returned 3819 characters of reasoning and no answer before hitting the token limit. Try a non-reasoning model."
    )
  }

  func testCustomDomainGainsSchemeAndVersionSegment() {
    XCTAssertEqual(
      AIProviderEndpoint.normalizedCustomBase("https://adarshnb.com/llm/"),
      "https://adarshnb.com/llm/v1"
    )
    XCTAssertEqual(
      AIProviderEndpoint.normalizedCustomBase("adarshnb.com/llm"),
      "https://adarshnb.com/llm/v1"
    )
    XCTAssertEqual(
      AIProviderEndpoint.normalizedCustomBase("https://adarshnb.com/llm/v1/"),
      "https://adarshnb.com/llm/v1"
    )
    XCTAssertEqual(
      AIProviderEndpoint.normalizedCustomBase("http://localhost:8000"),
      "http://localhost:8000/v1"
    )
    XCTAssertNil(AIProviderEndpoint.normalizedCustomBase("   "))
  }

  func testCustomEndpointBuildsRequestURLs() throws {
    let endpoint = AIProviderEndpoint(provider: .custom, baseURL: "https://adarshnb.com/llm/")

    XCTAssertEqual(
      try endpoint.customURL(path: "/models").absoluteString,
      "https://adarshnb.com/llm/v1/models"
    )
    XCTAssertEqual(
      try endpoint.customURL(path: "/chat/completions").absoluteString,
      "https://adarshnb.com/llm/v1/chat/completions"
    )
  }

  func testCustomEndpointWithoutDomainFails() {
    let endpoint = AIProviderEndpoint(provider: .custom, baseURL: nil)

    XCTAssertThrowsError(try endpoint.customURL(path: "/models")) { error in
      XCTAssertEqual(error as? AIProviderAPIError, .missingCustomDomain)
    }
  }

  func testClassifyQuickCaptureRoutesThroughCustomDomain() async throws {
    var seenEndpoint: AIProviderEndpoint?
    var seenModel: String?
    let (service, _, _) = try makeService { endpoint, _, model, _, _, _ in
      seenEndpoint = endpoint
      seenModel = model
      return AIProviderTextGenerationResponse(
        text: """
        {
          "kind": "tasks",
          "confidence": 0.9,
          "newProjects": [],
          "tasks": [
            {
              "title": "Call the dentist",
              "description": null,
              "priority": "high",
              "dueDate": null,
              "projectId": null,
              "projectName": null,
              "tags": [],
              "subtasks": []
            }
          ],
          "journal": null
        }
        """,
        promptTokens: 12,
        completionTokens: 24
      )
    }

    let credential = try await service.addCredential(
      provider: .custom,
      name: "Home proxy",
      apiKey: "sk-custom",
      modelPreference: "gpt-5.5",
      baseURL: "https://adarshnb.com/llm/"
    )

    let classification = try await service.classifyQuickCapture(
      input: "Call the dentist",
      credentialID: credential.id,
      projects: [],
      availableTags: [],
      now: Date()
    )

    XCTAssertEqual(classification.tasks.first?.title, "Call the dentist")
    XCTAssertEqual(seenEndpoint?.provider, .custom)
    XCTAssertEqual(seenEndpoint?.baseURL, "https://adarshnb.com/llm/")
    XCTAssertEqual(seenModel, "gpt-5.5")

    let snapshot = try await service.fetchSnapshot(limit: 20)
    XCTAssertEqual(snapshot.usage.first?.provider, .custom)
    XCTAssertEqual(snapshot.usage.first?.model, "gpt-5.5")
    XCTAssertEqual(snapshot.credentials.first?.provider, .custom)
  }

  func testCustomCredentialRemembersDomainAndVerifiedModels() async throws {
    let (service, _, _) = try makeService { _, _, _, _, _, _ in
      AIProviderTextGenerationResponse(text: "{}", promptTokens: 0, completionTokens: 0)
    }

    let credential = try await service.addCredential(
      provider: .custom,
      name: "Home proxy",
      apiKey: "sk-custom",
      modelPreference: nil,
      availableModels: ["gpt-5.5", "gpt-5.6-sol"],
      baseURL: "https://adarshnb.com/llm/"
    )

    XCTAssertEqual(
      AIWorkflowService.decodeCredentialBaseURL(from: credential.metadataJSON),
      "https://adarshnb.com/llm/"
    )
    let models = await service.decodeAvailableModels(from: credential.metadataJSON)
    XCTAssertEqual(models, ["gpt-5.5", "gpt-5.6-sol"])
  }

  func testRefreshingModelsAddsNewOnesTagsThemAndKeepsTheChoice() async throws {
    let offered = ModelListBox(["gpt-5.5", "gpt-5.6", "gpt-5.6-mini"])
    let (service, _, _) = try makeService(modelFetcher: { _, key in
      XCTAssertEqual(key, "sk-test")
      return offered.models
    })
    let added = Date(timeIntervalSince1970: 1_800_000_000)
    let credential = try await service.addCredential(
      provider: .openai, name: "Work", apiKey: "sk-test", modelPreference: "gpt-5.5", availableModels: ["gpt-5.5"]
    )
    XCTAssertNotNil(AICredentialModelList(metadataJSON: credential.metadataJSON).fetchedAt, "Saving with a list stamps it")

    let refresh = try await service.refreshCredentialModels(id: credential.id, now: added)
    XCTAssertEqual(refresh.added, ["gpt-5.6", "gpt-5.6-mini"])
    XCTAssertNil(refresh.retiredSelection)
    XCTAssertFalse(refresh.isFirstList)

    let saved = try await service.fetchSnapshot(limit: 10).credentials[0]
    XCTAssertEqual(saved.modelPreference, "gpt-5.5")
    let list = AICredentialModelList(metadataJSON: saved.metadataJSON)
    XCTAssertEqual(list.models, ["gpt-5.5", "gpt-5.6", "gpt-5.6-mini"])
    XCTAssertTrue(list.isNew("gpt-5.6", now: added.addingTimeInterval(86_400)))
    XCTAssertFalse(list.isNew("gpt-5.5", now: added))
    XCTAssertFalse(list.isNew("gpt-5.6", now: added.addingTimeInterval(31 * 86_400)), "The tag fades after a month")

    let again = try await service.refreshCredentialModels(id: credential.id, now: added.addingTimeInterval(3_600))
    XCTAssertTrue(again.added.isEmpty)
    let relisted = try await service.fetchSnapshot(limit: 10).credentials[0]
    XCTAssertTrue(AICredentialModelList(metadataJSON: relisted.metadataJSON).isNew("gpt-5.6", now: added.addingTimeInterval(7_200)),
                  "A refresh that finds nothing keeps the earlier tags")
  }

  func testRefreshingFlagsAChosenModelTheProviderRetired() async throws {
    let (service, _, _) = try makeService(modelFetcher: { _, _ in ["gpt-5.6"] })
    let credential = try await service.addCredential(
      provider: .openai, name: "Work", apiKey: "sk-test", modelPreference: "gpt-5.4", availableModels: ["gpt-5.4"]
    )
    let refresh = try await service.refreshCredentialModels(id: credential.id)
    XCTAssertEqual(refresh.retiredSelection, "gpt-5.4")
    let saved = try await service.fetchSnapshot(limit: 10).credentials[0]
    XCTAssertEqual(saved.modelPreference, "gpt-5.4", "The choice is flagged, never swapped silently")
  }

  func testARejectedKeyLeavesTheStoredListAlone() async throws {
    let (service, _, _) = try makeService(modelFetcher: { _, _ in throw AIProviderAPIError.invalidKey })
    let credential = try await service.addCredential(
      provider: .custom, name: "Proxy", apiKey: "sk-test", modelPreference: nil,
      availableModels: ["gpt-5.5"], baseURL: "https://example.com/llm"
    )
    do {
      _ = try await service.refreshCredentialModels(id: credential.id)
      XCTFail("expected the refresh to fail")
    } catch {
      XCTAssertEqual(error as? AIProviderAPIError, .invalidKey)
    }
    let saved = try await service.fetchSnapshot(limit: 10).credentials[0]
    XCTAssertEqual(saved.metadataJSON, credential.metadataJSON)
  }

  func testRefreshingAKeyWithNoListLoadsOneWithoutTaggingEverythingNew() async throws {
    let (service, _, _) = try makeService(modelFetcher: { endpoint, _ in
      XCTAssertEqual(endpoint.provider, .anthropic)
      return ["claude-opus-5-5", "claude-sonnet-5"]
    })
    let credential = try await service.addCredential(
      provider: .anthropic, name: "Claude", apiKey: "sk-test", modelPreference: nil
    )
    let refresh = try await service.refreshCredentialModels(id: credential.id)
    XCTAssertTrue(refresh.isFirstList)
    XCTAssertTrue(refresh.added.isEmpty)
    let saved = try await service.fetchSnapshot(limit: 10).credentials[0]
    XCTAssertEqual(AICredentialModelList(metadataJSON: saved.metadataJSON).models, ["claude-opus-5-5", "claude-sonnet-5"])
  }

  func testRefreshMessagesSayWhatChanged() {
    let new = AICredentialModelRefresh(models: ["a", "b", "c", "d", "e"], added: ["b", "c", "d", "e"], retiredSelection: nil, isFirstList: false)
    XCTAssertEqual(AppState.modelRefreshMessage(new, name: "Work", quiet: true), "4 new models for Work: b, c, d and 1 more")
    let same = AICredentialModelRefresh(models: ["a"], added: [], retiredSelection: nil, isFirstList: false)
    XCTAssertNil(AppState.modelRefreshMessage(same, name: "Work", quiet: true))
    XCTAssertEqual(AppState.modelRefreshMessage(same, name: "Work", quiet: false), "Work is up to date · 1 model")
    let gone = AICredentialModelRefresh(models: ["a"], added: [], retiredSelection: "z", isFirstList: false)
    XCTAssertEqual(AppState.modelRefreshMessage(gone, name: "Work", quiet: true), "z is no longer offered for Work. Pick another model.")
  }

  private func makeService(
    quickCaptureGenerator: @escaping AIWorkflowService.QuickCaptureGenerationHandler = AIProviderAPIClient.generateQuickCaptureJSON,
    modelFetcher: @escaping AIWorkflowService.ModelListFetcher = { _, _ in [] }
  ) throws -> (AIWorkflowService, InMemorySecretStorageBackend, String) {
    let baseURL = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
      .appendingPathComponent("serenity-ai-tests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: baseURL, withIntermediateDirectories: true)
    let databaseURL = baseURL.appendingPathComponent("serenity.sqlite")

    let sqliteAdapter = SQLiteBackendAdapter(databaseURL: databaseURL)
    let backend = InMemorySecretStorageBackend()
    let secretServiceName = "test.ai.workflow"
    let secretStore = KeychainSecretStore(service: secretServiceName, backend: backend)
    let service = AIWorkflowService(
      sqliteBackendAdapter: sqliteAdapter,
      secretStore: secretStore,
      quickCaptureGenerator: quickCaptureGenerator,
      modelFetcher: modelFetcher
    )

    return (service, backend, secretServiceName)
  }
}

private final class ModelListBox: @unchecked Sendable {
  var models: [String]
  init(_ models: [String]) { self.models = models }
}

private final class ModelBox {
  var value: String?
}

private final class InMemorySecretStorageBackend: SecretStorageBackend {
  private var values: [String: Data] = [:]

  private func namespacedKey(service: String, key: String) -> String {
    "\(service):\(key)"
  }

  func set(service: String, key: String, data: Data) throws {
    values[namespacedKey(service: service, key: key)] = data
  }

  func get(service: String, key: String) throws -> Data? {
    values[namespacedKey(service: service, key: key)]
  }

  func delete(service: String, key: String) throws {
    values.removeValue(forKey: namespacedKey(service: service, key: key))
  }

  func contains(service: String, key: String) throws -> Bool {
    values[namespacedKey(service: service, key: key)] != nil
  }
}
