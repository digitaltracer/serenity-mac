import Foundation

/// The non-secret half of an AI credential, stored as the label on its synced Keychain item so a
/// key added on one device arrives on the others with its provider, name and model.
struct AICredentialCard: Codable, Equatable {
  var provider: String
  var name: String
  var modelPreference: String?
  var priority: Int
  var metadataJSON: String
  var createdAt: Date

  /// Set in an imported credential's metadata; only those are removed when their key disappears.
  static let importedMarker = "syncedFromICloudKeychain"

  init(_ credential: AICredentialEntity) {
    provider = credential.provider.rawValue
    name = credential.name
    modelPreference = credential.modelPreference
    priority = credential.priority
    metadataJSON = Self.removingMarker(credential.metadataJSON)
    // Whole seconds, so a copy read back from the database still matches.
    createdAt = Date(timeIntervalSince1970: credential.createdAt.timeIntervalSince1970.rounded(.down))
  }

  func encoded() -> Data? {
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .secondsSince1970
    encoder.outputFormatting = .sortedKeys
    return try? encoder.encode(self)
  }

  static func decode(_ data: Data?) -> AICredentialCard? {
    guard let data else { return nil }
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .secondsSince1970
    return try? decoder.decode(AICredentialCard.self, from: data)
  }

  /// A local row for a key that arrived from another device. Usage counters start at zero here.
  func credential(id: String, keychainKey: String, now: Date) -> AICredentialEntity? {
    guard let provider = AICredentialProvider(rawValue: provider) else { return nil }
    return AICredentialEntity(
      id: id,
      provider: provider,
      name: name,
      apiKeyEncrypted: "keychain://\(keychainKey)",
      modelPreference: modelPreference,
      enabled: true,
      priority: priority,
      metadataJSON: Self.addingMarker(metadataJSON),
      lastUsedAt: nil,
      totalRequests: 0,
      totalTokens: 0,
      successCount: 0,
      errorCount: 0,
      lastError: nil,
      lastErrorAt: nil,
      createdAt: createdAt,
      updatedAt: now
    )
  }

  static func isImported(_ credential: AICredentialEntity) -> Bool {
    metadata(credential.metadataJSON)[importedMarker] as? Bool == true
  }

  private static func metadata(_ json: String) -> [String: Any] {
    guard let data = json.data(using: .utf8),
          let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
    return object
  }

  private static func json(_ object: [String: Any]) -> String {
    guard !object.isEmpty,
          let data = try? JSONSerialization.data(withJSONObject: object, options: .sortedKeys),
          let json = String(data: data, encoding: .utf8) else { return "{}" }
    return json
  }

  static func addingMarker(_ json: String) -> String {
    var object = metadata(json)
    object[importedMarker] = true
    return Self.json(object)
  }

  /// Field-wise equality, so metadata written with a different key order still matches.
  static func == (lhs: AICredentialCard, rhs: AICredentialCard) -> Bool {
    lhs.provider == rhs.provider && lhs.name == rhs.name && lhs.modelPreference == rhs.modelPreference
      && lhs.priority == rhs.priority && lhs.createdAt == rhs.createdAt
      && sameMetadata(lhs.metadataJSON, rhs.metadataJSON)
  }

  static func sameMetadata(_ lhs: String, _ rhs: String) -> Bool {
    lhs == rhs || NSDictionary(dictionary: metadata(lhs)).isEqual(to: metadata(rhs))
  }

  static func removingMarker(_ json: String) -> String {
    var object = metadata(json)
    guard object.removeValue(forKey: importedMarker) != nil else { return json }
    return Self.json(object)
  }
}

/// What to change so local AI credentials and the synced Keychain items agree.
struct AICredentialSyncPlan: Equatable {
  /// Keys from another device with no local row yet.
  var imports: [String: AICredentialCard] = [:]
  /// Imported rows whose key was deleted on the device that owns it.
  var removals: [String] = []
  /// Rows made on this device whose item has no card, or an out-of-date one.
  var cardsToWrite: [String] = []
  /// Imported rows whose owner renamed them or changed the model.
  var refreshes: [String: AICredentialCard] = [:]
  /// Rows made here whose card carries a model list another device fetched more recently.
  var adoptedModelLists: [String: String] = [:]
  /// Cards for imported rows whose own model list is the fresher one; the rest stays the owner's.
  var modelListPushes: [String: AICredentialCard] = [:]

  var isEmpty: Bool {
    imports.isEmpty && removals.isEmpty && cardsToWrite.isEmpty && refreshes.isEmpty
      && adoptedModelLists.isEmpty && modelListPushes.isEmpty
  }

  static let accountPrefix = "ai.credentials."
  static let accountSuffix = ".apiKey"

  static func account(forCredential id: String) -> String {
    "\(accountPrefix)\(id)\(accountSuffix)"
  }

  static func credentialID(fromAccount account: String) -> String? {
    guard account.hasPrefix(accountPrefix), account.hasSuffix(accountSuffix) else { return nil }
    let id = account.dropFirst(accountPrefix.count).dropLast(accountSuffix.count)
    return id.isEmpty ? nil : String(id)
  }

  /// The device that made a credential owns its card; the others mirror name, model and metadata
  /// but keep their own on/off switch and order. The model list is the exception: whichever device
  /// fetched it last wins, in both directions.
  static func make(local: [AICredentialEntity], accounts: [SecretAccount]) -> AICredentialSyncPlan {
    var plan = AICredentialSyncPlan()
    var cards: [String: AICredentialCard?] = [:]
    for item in accounts {
      guard let id = credentialID(fromAccount: item.account) else { continue }
      let card = AICredentialCard.decode(item.label)
      if let existing = cards[id], existing != nil { continue }
      cards[id] = card
    }
    let localByID = Dictionary(local.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

    for (id, card) in cards {
      guard let card else { continue }
      if let row = localByID[id] {
        guard AICredentialCard.isImported(row) else { continue }
        let rowMetadata = AICredentialCard.removingMarker(row.metadataJSON)
        let rowList = AICredentialModelList(metadataJSON: rowMetadata)
        var mirrored = card
        if rowList.isFresher(than: AICredentialModelList(metadataJSON: card.metadataJSON)) {
          mirrored.metadataJSON = rowList.writing(into: card.metadataJSON)
          plan.modelListPushes[id] = mirrored
        }
        if mirrored.name != row.name || mirrored.modelPreference != row.modelPreference
          || !AICredentialCard.sameMetadata(mirrored.metadataJSON, rowMetadata) || mirrored.provider != row.provider.rawValue {
          plan.refreshes[id] = mirrored
        }
      } else if AICredentialProvider(rawValue: card.provider) != nil {
        plan.imports[id] = card
      }
    }

    for row in local {
      let hasItem = cards.keys.contains(row.id)
      if AICredentialCard.isImported(row) {
        if !hasItem { plan.removals.append(row.id) }
      } else if hasItem {
        var row = row
        if let card = cards[row.id] ?? nil {
          let cardList = AICredentialModelList(metadataJSON: card.metadataJSON)
          if cardList.isFresher(than: AICredentialModelList(metadataJSON: row.metadataJSON)) {
            row.metadataJSON = cardList.writing(into: row.metadataJSON)
            plan.adoptedModelLists[row.id] = row.metadataJSON
          }
        }
        if (cards[row.id] ?? nil) != AICredentialCard(row) {
          plan.cardsToWrite.append(row.id)
        }
      }
    }
    plan.removals.sort()
    plan.cardsToWrite.sort()
    return plan
  }
}
