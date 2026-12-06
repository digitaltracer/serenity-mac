import Foundation
import XCTest
@testable import SerenityMac

/// One iCloud Keychain shared by two devices: every write is synchronizable.
private final class SharedICloudKeychain: SecretStorageBackend {
  struct Item { var data: Data; var label: Data? }
  var items: [String: Item] = [:]

  private func key(_ service: String, _ account: String) -> String { "\(service)|\(account)" }

  func set(service: String, key account: String, data: Data) throws {
    try set(service: service, key: account, data: data, label: nil)
  }

  func set(service: String, key account: String, data: Data, label: Data?) throws {
    let id = key(service, account)
    items[id] = Item(data: data, label: label ?? items[id]?.label)
  }

  func get(service: String, key account: String) throws -> Data? { items[key(service, account)]?.data }
  func delete(service: String, key account: String) throws { items.removeValue(forKey: key(service, account)) }
  func contains(service: String, key account: String) throws -> Bool { items[key(service, account)] != nil }

  func accounts(service: String) throws -> [SecretAccount] {
    items.compactMap { id, item in
      let parts = id.split(separator: "|", maxSplits: 1).map(String.init)
      guard parts.count == 2, parts[0] == service else { return nil }
      return SecretAccount(account: parts[1], synchronizable: true, label: item.label)
    }
  }
}

final class AICredentialSyncTests: XCTestCase {
  private var cleanups: [() -> Void] = []

  override func tearDown() {
    cleanups.forEach { $0() }
    cleanups = []
    super.tearDown()
  }

  private func device(
    _ keychain: SharedICloudKeychain,
    models: @escaping AIWorkflowService.ModelListFetcher = { _, _ in [] }
  ) throws -> AIWorkflowService {
    let baseURL = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
      .appendingPathComponent("serenity-ai-sync-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: baseURL, withIntermediateDirectories: true)
    cleanups.append { try? FileManager.default.removeItem(at: baseURL) }
    return AIWorkflowService(
      sqliteBackendAdapter: SQLiteBackendAdapter(databaseURL: baseURL.appendingPathComponent("serenity.sqlite")),
      secretStore: KeychainSecretStore(service: "com.digitaltracer.serenity.ai", backend: keychain),
      modelFetcher: models
    )
  }

  private func models(_ service: AIWorkflowService) async throws -> [String] {
    try await AICredentialModelList(metadataJSON: service.fetchSnapshot(limit: 10).credentials[0].metadataJSON).models
  }

  func testAModelListRefreshedOnThePhoneReachesTheMacAndSticks() async throws {
    let keychain = SharedICloudKeychain()
    let mac = try device(keychain)
    let phone = try device(keychain, models: { _, _ in ["gpt-5.5", "gpt-5.6"] })

    let added = try await mac.addCredential(
      provider: .openai, name: "Work", apiKey: "sk-test", modelPreference: "gpt-5.5", availableModels: ["gpt-5.5"]
    )
    try await phone.syncCredentialsWithKeychain()
    _ = try await phone.refreshCredentialModels(id: added.id, now: Date().addingTimeInterval(60))

    let pushed = try await phone.syncCredentialsWithKeychain()
    XCTAssertEqual(Array(pushed.modelListPushes.keys), [added.id])
    XCTAssertTrue(pushed.refreshes.isEmpty, "The owner's older list must not overwrite the phone's")
    let phoneModels = try await models(phone)
    XCTAssertEqual(phoneModels, ["gpt-5.5", "gpt-5.6"])

    let adopted = try await mac.syncCredentialsWithKeychain()
    XCTAssertEqual(Array(adopted.adoptedModelLists.keys), [added.id])
    XCTAssertTrue(adopted.cardsToWrite.isEmpty, "The Mac takes the list instead of writing its old one back")
    let macModels = try await models(mac)
    XCTAssertEqual(macModels, ["gpt-5.5", "gpt-5.6"])
    let macCredential = try await mac.fetchSnapshot(limit: 10).credentials[0]
    XCTAssertEqual(macCredential.modelPreference, "gpt-5.5")

    let macSettled = try await mac.syncCredentialsWithKeychain()
    XCTAssertTrue(macSettled.isEmpty)
    let phoneSettled = try await phone.syncCredentialsWithKeychain()
    XCTAssertTrue(phoneSettled.isEmpty)
  }

  func testAModelListRefreshedOnTheOwnerReachesThePhone() async throws {
    let keychain = SharedICloudKeychain()
    let mac = try device(keychain, models: { _, _ in ["claude-opus-5-5", "claude-sonnet-5"] })
    let phone = try device(keychain)

    let added = try await mac.addCredential(
      provider: .anthropic, name: "Claude", apiKey: "sk-ant-test", modelPreference: nil, availableModels: ["claude-sonnet-5"]
    )
    try await phone.syncCredentialsWithKeychain()
    _ = try await mac.refreshCredentialModels(id: added.id, now: Date().addingTimeInterval(60))
    let written = try await mac.syncCredentialsWithKeychain()
    XCTAssertEqual(written.cardsToWrite, [added.id])

    let mirrored = try await phone.syncCredentialsWithKeychain()
    XCTAssertEqual(Array(mirrored.refreshes.keys), [added.id])
    XCTAssertTrue(mirrored.modelListPushes.isEmpty)
    let phoneModels = try await models(phone)
    XCTAssertEqual(phoneModels, ["claude-opus-5-5", "claude-sonnet-5"])
    let phoneSettled = try await phone.syncCredentialsWithKeychain()
    XCTAssertTrue(phoneSettled.isEmpty)
  }

  func testAKeyAddedOnTheMacArrivesOnThePhoneAndLeavesWhenDeleted() async throws {
    let keychain = SharedICloudKeychain()
    let mac = try device(keychain)
    let phone = try device(keychain)

    let added = try await mac.addCredential(provider: .openai, name: "Work", apiKey: "sk-test", modelPreference: "gpt-5")
    let imported = try await phone.syncCredentialsWithKeychain()
    XCTAssertEqual(Array(imported.imports.keys), [added.id])

    let phoneCredentials = try await phone.fetchSnapshot(limit: 10).credentials
    XCTAssertEqual(phoneCredentials.map(\.id), [added.id])
    XCTAssertEqual(phoneCredentials.first?.name, "Work")
    XCTAssertEqual(phoneCredentials.first?.modelPreference, "gpt-5")
    XCTAssertEqual(phoneCredentials.first.map(AICredentialCard.isImported), true)
    let phoneAgain = try await phone.syncCredentialsWithKeychain()
    XCTAssertTrue(phoneAgain.isEmpty, "Settled after one pass")
    let macAgain = try await mac.syncCredentialsWithKeychain()
    XCTAssertTrue(macAgain.isEmpty, "The Mac's own card is current")

    try await mac.deleteCredential(id: added.id)
    let removed = try await phone.syncCredentialsWithKeychain()
    XCTAssertEqual(removed.removals, [added.id])
    let afterDelete = try await phone.fetchSnapshot(limit: 10).credentials
    XCTAssertTrue(afterDelete.isEmpty)
  }

  func testARenameOnTheOwnerReachesTheOtherDeviceButItsSwitchStaysLocal() async throws {
    let keychain = SharedICloudKeychain()
    let mac = try device(keychain)
    let phone = try device(keychain)
    let added = try await mac.addCredential(provider: .anthropic, name: "Old", apiKey: "k", modelPreference: nil)
    try await phone.syncCredentialsWithKeychain()
    _ = try await phone.updateCredential(id: added.id, enabled: false)

    _ = try await mac.updateCredential(id: added.id, name: "Renamed")
    let written = try await mac.syncCredentialsWithKeychain()
    XCTAssertEqual(written.cardsToWrite, [added.id])
    let refreshed = try await phone.syncCredentialsWithKeychain()
    XCTAssertEqual(Array(refreshed.refreshes.keys), [added.id])

    let row = try await phone.fetchSnapshot(limit: 10).credentials.first
    XCTAssertEqual(row?.name, "Renamed")
    XCTAssertEqual(row?.enabled, false)
  }

  func testKeysSavedBeforeCardsGetOneWithoutTouchingTheSecret() {
    let row = AICredentialEntity(
      id: "c1", provider: .openai, name: "Legacy", apiKeyEncrypted: "keychain://ai.credentials.c1.apiKey",
      modelPreference: nil, enabled: true, priority: 0, metadataJSON: "{}", lastUsedAt: nil, totalRequests: 0,
      totalTokens: 0, successCount: 0, errorCount: 0, lastError: nil, lastErrorAt: nil,
      createdAt: Date(timeIntervalSince1970: 0), updatedAt: Date(timeIntervalSince1970: 0)
    )
    let plan = AICredentialSyncPlan.make(
      local: [row],
      accounts: [SecretAccount(account: "ai.credentials.c1.apiKey", synchronizable: true, label: nil)]
    )
    XCTAssertEqual(plan.cardsToWrite, ["c1"])
    XCTAssertTrue(plan.imports.isEmpty)
    XCTAssertTrue(plan.removals.isEmpty, "A row made here is never removed for a missing key")
  }

  func testOnlyCredentialAccountsCountAndUnknownProvidersAreSkipped() {
    XCTAssertEqual(AICredentialSyncPlan.credentialID(fromAccount: "ai.credentials.abc.apiKey"), "abc")
    XCTAssertNil(AICredentialSyncPlan.credentialID(fromAccount: "ai.credentials..apiKey"))
    XCTAssertNil(AICredentialSyncPlan.credentialID(fromAccount: "google.refreshToken"))

    var card = AICredentialCard(AICredentialEntity(
      id: "x", provider: .openai, name: "n", apiKeyEncrypted: "", modelPreference: nil, enabled: true, priority: 0,
      metadataJSON: "{}", lastUsedAt: nil, totalRequests: 0, totalTokens: 0, successCount: 0, errorCount: 0,
      lastError: nil, lastErrorAt: nil, createdAt: Date(), updatedAt: Date()
    ))
    card.provider = "someday-provider"
    let plan = AICredentialSyncPlan.make(
      local: [],
      accounts: [
        SecretAccount(account: "ai.credentials.x.apiKey", synchronizable: true, label: card.encoded()),
        SecretAccount(account: "unrelated", synchronizable: true, label: nil),
      ]
    )
    XCTAssertTrue(plan.isEmpty)
  }

  func testTheImportMarkerNeverLeaksIntoTheCard() {
    let json = AICredentialCard.addingMarker(#"{"baseURL":"https://example.com"}"#)
    XCTAssertTrue(json.contains(AICredentialCard.importedMarker))
    XCTAssertEqual(AICredentialCard.removingMarker(json), #"{"baseURL":"https:\/\/example.com"}"#)
    XCTAssertEqual(AIWorkflowService.decodeCredentialBaseURL(from: json), "https://example.com")
  }
}
