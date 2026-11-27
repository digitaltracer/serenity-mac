import Foundation
import XCTest
@testable import SerenityMac

final class AIRepositoriesTests: XCTestCase {
  func testUsageRepositorySavesAndQueries() async throws {
    let repositories = try await makeRepositorySet()
    let now = Date()

    let usage = AIUsageEntity(
      id: UUID().uuidString,
      timestamp: now,
      provider: .gemini,
      operation: .summary,
      model: "gemini-2.0-flash",
      promptTokens: 120,
      completionTokens: 80,
      totalTokens: 200,
      inputCostUSD: 0.000042,
      outputCostUSD: 0.000084,
      totalCostUSD: 0.000126
    )

    try repositories.usage.save(usage)

    let usageRows = try repositories.usage.fetchAll(limit: 10)
    XCTAssertEqual(usageRows.count, 1)
    XCTAssertEqual(usageRows.first?.totalTokens, 200)
    XCTAssertEqual(usageRows.first?.model, "gemini-2.0-flash")
    XCTAssertEqual(usageRows.first?.totalCostUSD, 0.000126)
  }

  func testOldInsightUsageRowsStillReadAsRetired() async throws {
    let repositories = try await makeRepositorySet()
    try repositories.usage.save(AIUsageEntity(id: "old", timestamp: Date(), provider: .openai, operation: .retiredInsights, promptTokens: 1, completionTokens: 1, totalTokens: 2))

    let row = try XCTUnwrap(repositories.usage.fetchAll(limit: 1).first)
    XCTAssertEqual(row.operation, .retiredInsights)
    XCTAssertEqual(row.operation.rawValue, "analyze")
    XCTAssertEqual(row.operation.label, "Insights (retired)")
  }

  func testModelRateRepositorySaveQueryAndDelete() async throws {
    let repositories = try await makeRepositorySet()
    let rate = AIModelRateEntity(
      provider: .openai,
      model: "gpt-4o-mini",
      inputUSDPerMillion: 0.15,
      outputUSDPerMillion: 0.6,
      source: .user
    )

    try repositories.modelRates.save(rate)

    let fetched = try repositories.modelRates.fetch(provider: .openai, model: "GPT-4O-MINI")
    XCTAssertEqual(fetched?.model, "gpt-4o-mini")
    XCTAssertEqual(fetched?.inputUSDPerMillion, 0.15)
    XCTAssertEqual(fetched?.outputUSDPerMillion, 0.6)
    XCTAssertEqual(fetched?.source, .user)

    let updated = AIModelRateEntity(
      provider: .openai,
      model: "gpt-4o-mini",
      inputUSDPerMillion: 0.2,
      outputUSDPerMillion: 0.8,
      source: .litellm
    )
    try repositories.modelRates.save(updated)

    XCTAssertEqual(try repositories.modelRates.fetchAll().count, 1)
    XCTAssertEqual(try repositories.modelRates.fetch(provider: .openai, model: "gpt-4o-mini")?.inputUSDPerMillion, 0.2)

    try repositories.modelRates.delete(provider: .openai, model: "gpt-4o-mini")
    XCTAssertNil(try repositories.modelRates.fetch(provider: .openai, model: "gpt-4o-mini"))
  }

  func testCostServiceSeedsCalculatesAndBackfillsUsageCosts() async throws {
    let repositories = try await makeRepositorySet()
    let now = Date()
    let usage = AIUsageEntity(
      id: UUID().uuidString,
      timestamp: now,
      provider: .gemini,
      operation: .quickadd,
      promptTokens: 100,
      completionTokens: 200,
      totalTokens: 300
    )

    try repositories.usage.save(usage)
    try AIUsageCostService.seedDefaultRatesIfNeeded(repositories: repositories)
    let backfilled = try AIUsageCostService.backfillMissingCostsIfNeeded(
      repositories: repositories,
      settings: .defaultValue
    )

    XCTAssertEqual(backfilled, 1)
    let fetched = try repositories.usage.fetchAll(limit: 1).first
    XCTAssertEqual(fetched?.model, "gemini-3-pro-preview")
    XCTAssertEqual(fetched?.inputCostUSD, 0.0002)
    XCTAssertEqual(fetched?.outputCostUSD, 0.0024)
    XCTAssertEqual(fetched?.totalCostUSD, 0.0026)

    let calculated = try AIUsageCostService.calculateCosts(
      provider: .gemini,
      model: "gemini-3-pro-preview",
      promptTokens: 100,
      completionTokens: 200,
      repositories: repositories
    )
    XCTAssertEqual(calculated.totalCostUSD, 0.0026)
  }

  func testLiteLLMPricingParserConvertsPerTokenRates() throws {
    let json = """
    {
      "openai/gpt-4o-mini": {
        "litellm_provider": "openai",
        "mode": "chat",
        "input_cost_per_token": 0.00000015,
        "output_cost_per_token": 0.0000006
      }
    }
    """

    let rate = try AIUsageCostService.parseLiteLLMRate(
      provider: .openai,
      model: "gpt-4o-mini",
      data: Data(json.utf8)
    )

    XCTAssertEqual(rate?.provider, .openai)
    XCTAssertEqual(rate?.model, "gpt-4o-mini")
    XCTAssertEqual(rate?.inputUSDPerMillion, 0.15)
    XCTAssertEqual(rate?.outputUSDPerMillion, 0.6)
    XCTAssertEqual(rate?.source, .litellm)
  }

  func testLiteLLMPricingParserMatchesGeminiPreviewAlias() throws {
    let json = """
    {
      "gemini/gemini-3.1-flash-lite-preview": {
        "litellm_provider": "gemini",
        "mode": "chat",
        "input_cost_per_token": 0.00000025,
        "output_cost_per_token": 0.0000015
      }
    }
    """

    let rate = try AIUsageCostService.parseLiteLLMRate(
      provider: .gemini,
      model: "gemini-3.1-flash-lite",
      data: Data(json.utf8)
    )

    XCTAssertEqual(rate?.provider, .gemini)
    XCTAssertEqual(rate?.model, "gemini-3.1-flash-lite")
    XCTAssertEqual(rate?.inputUSDPerMillion, 0.25)
    XCTAssertEqual(rate?.outputUSDPerMillion, 1.5)
    XCTAssertEqual(rate?.source, .litellm)
  }

  func testCustomDomainIsPricedByThePublisherOfTheModelItProxies() async throws {
    let repositories = try await makeRepositorySet()
    let usage = AIUsageEntity(
      id: UUID().uuidString,
      timestamp: Date(),
      provider: .custom,
      operation: .quickadd,
      model: "gpt-5.4",
      promptTokens: 100,
      completionTokens: 200,
      totalTokens: 300
    )

    try repositories.usage.save(usage)
    try AIUsageCostService.seedDefaultRatesIfNeeded(repositories: repositories)
    let backfilled = try AIUsageCostService.backfillMissingCostsIfNeeded(
      repositories: repositories,
      settings: .defaultValue
    )

    XCTAssertEqual(backfilled, 1)
    let fetched = try repositories.usage.fetchAll(limit: 1).first
    XCTAssertEqual(fetched?.inputCostUSD, 0.00025)
    XCTAssertEqual(fetched?.outputCostUSD, 0.003)
    XCTAssertEqual(fetched?.totalCostUSD, 0.00325)
  }

  func testACustomRateOverridesThePublishedOne() async throws {
    let repositories = try await makeRepositorySet()
    try AIUsageCostService.seedDefaultRatesIfNeeded(repositories: repositories)
    try repositories.modelRates.save(
      AIModelRateEntity(
        provider: .custom,
        model: "gpt-5.4",
        inputUSDPerMillion: 10.0,
        outputUSDPerMillion: 20.0,
        source: .user
      )
    )

    let calculated = try AIUsageCostService.calculateCosts(
      provider: .custom,
      model: "gpt-5.4",
      promptTokens: 1_000_000,
      completionTokens: 1_000_000,
      repositories: repositories
    )

    XCTAssertEqual(calculated.inputCostUSD, 10.0)
    XCTAssertEqual(calculated.outputCostUSD, 20.0)
  }

  /// The fallback runs one way only: an OpenAI call must never borrow Anthropic's price sheet.
  func testAKnownProviderDoesNotBorrowAnotherProvidersRate() async throws {
    let repositories = try await makeRepositorySet()
    try AIUsageCostService.seedDefaultRatesIfNeeded(repositories: repositories)

    let calculated = try AIUsageCostService.calculateCosts(
      provider: .openai,
      model: "claude-opus-4-7",
      promptTokens: 1_000_000,
      completionTokens: 1_000_000,
      repositories: repositories
    )

    XCTAssertNil(calculated.totalCostUSD)
  }

  func testLiteLLMPricingParserFilesACustomDomainsModelUnderItsPublisher() throws {
    let json = """
    {
      "gpt-5.6-luna": {
        "litellm_provider": "openai",
        "mode": "chat",
        "input_cost_per_token": 0.0000015,
        "output_cost_per_token": 0.000006
      }
    }
    """

    let rate = try AIUsageCostService.parseLiteLLMRate(
      provider: .custom,
      model: "gpt-5.6-luna",
      data: Data(json.utf8)
    )

    XCTAssertEqual(rate?.provider, .openai)
    XCTAssertEqual(rate?.model, "gpt-5.6-luna")
    XCTAssertEqual(rate?.inputUSDPerMillion, 1.5)
    XCTAssertEqual(rate?.outputUSDPerMillion, 6.0)
  }

  /// A proxy LiteLLM has never heard of keeps the rate for itself rather than inventing a publisher.
  func testLiteLLMPricingParserKeepsAnUnknownPublisherAsCustom() throws {
    let json = """
    {
      "some-proxy/house-model": {
        "litellm_provider": "some_proxy",
        "mode": "chat",
        "input_cost_per_token": 0.000001,
        "output_cost_per_token": 0.000002
      }
    }
    """

    let rate = try AIUsageCostService.parseLiteLLMRate(
      provider: .custom,
      model: "house-model",
      data: Data(json.utf8)
    )

    XCTAssertEqual(rate?.provider, .custom)
    XCTAssertEqual(rate?.inputUSDPerMillion, 1.0)
  }

  func testRateLookupAcrossProvidersPrefersAUserEnteredPrice() async throws {
    let repositories = try await makeRepositorySet()
    try repositories.modelRates.saveMany([
      AIModelRateEntity(
        provider: .openai,
        model: "gpt-5.6-luna",
        inputUSDPerMillion: 1.0,
        outputUSDPerMillion: 2.0,
        source: .seeded
      ),
      AIModelRateEntity(
        provider: .nvidia,
        model: "gpt-5.6-luna",
        inputUSDPerMillion: 3.0,
        outputUSDPerMillion: 4.0,
        source: .user
      ),
    ])

    let matches = try repositories.modelRates.fetchAcrossProviders(model: "GPT-5.6-LUNA")

    XCTAssertEqual(matches.count, 2)
    XCTAssertEqual(matches.first?.provider, .nvidia)
    XCTAssertEqual(matches.first?.source, .user)
  }

  func testCredentialAndSettingsRepositories() async throws {
    let repositories = try await makeRepositorySet()
    let now = Date()

    let credentialA = AICredentialEntity(
      id: UUID().uuidString,
      provider: .openai,
      name: "primary",
      apiKeyEncrypted: "enc_primary",
      modelPreference: "gpt-5",
      enabled: true,
      priority: 1,
      metadataJSON: #"{}"#,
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

    let credentialB = AICredentialEntity(
      id: UUID().uuidString,
      provider: .openai,
      name: "secondary",
      apiKeyEncrypted: "enc_secondary",
      modelPreference: nil,
      enabled: true,
      priority: 0,
      metadataJSON: #"{}"#,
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

    try repositories.credentials.save(credentialA)
    try repositories.credentials.save(credentialB)

    let ordered = try repositories.credentials.fetchByProvider(.openai, enabledOnly: true)
    XCTAssertEqual(ordered.count, 2)
    XCTAssertEqual(ordered.first?.id, credentialB.id)

    try repositories.credentials.recordSuccess(id: credentialA.id, tokensUsed: 250, at: now)
    try repositories.credentials.recordError(id: credentialA.id, message: "rate_limited", at: now)

    let updatedA = try repositories.credentials.fetchByID(credentialA.id)
    XCTAssertEqual(updatedA?.totalRequests, 2)
    XCTAssertEqual(updatedA?.successCount, 1)
    XCTAssertEqual(updatedA?.errorCount, 1)
    XCTAssertEqual(updatedA?.totalTokens, 250)
    XCTAssertEqual(updatedA?.lastError, "rate_limited")

    try repositories.credentials.updatePriorities([
      (id: credentialA.id, priority: 0),
      (id: credentialB.id, priority: 2),
    ])

    let reprioritized = try repositories.credentials.fetchByProvider(.openai, enabledOnly: true)
    XCTAssertEqual(reprioritized.first?.id, credentialA.id)

    let settings = AISettingsEntity(
      activeProvider: .openai,
      preferredModels: AIPreferredModels(openai: "gpt-5", gemini: nil, anthropic: nil)
    )

    try repositories.settings.save(settings)
    let loadedSettings = try repositories.settings.fetch()
    XCTAssertEqual(loadedSettings, settings)

    try repositories.settings.clear()
    XCTAssertNil(try repositories.settings.fetch())
  }

  private func makeRepositorySet() async throws -> GRDBAIRepositorySet {
    let databaseURL = FileManager.default.temporaryDirectory
      .appendingPathComponent("serenity-macos-ai-repositories")
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
      .appendingPathComponent("serenity.sqlite3")

    let runner = DatabaseMigrationRunner()
    _ = try await runner.bootstrapDatabase(at: databaseURL)

    return try GRDBAIRepositorySet.make(databasePath: databaseURL.path)
  }
}
