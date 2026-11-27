import Foundation
import GRDB

protocol StandupRepository {
  func fetchAll(limit: Int) throws -> [StandupEntity]
  func fetchLatest() throws -> StandupEntity?
  func fetchByID(_ id: String) throws -> StandupEntity?
  func save(_ standup: StandupEntity) throws
  func delete(id: String) throws
}

protocol AIUsageRepository {
  func fetchAll(limit: Int) throws -> [AIUsageEntity]
  func save(_ entry: AIUsageEntity) throws
  func saveMany(_ entries: [AIUsageEntity]) throws
}

protocol AIModelRateRepository {
  func fetchAll() throws -> [AIModelRateEntity]
  func fetch(provider: AIUsageProvider, model: String) throws -> AIModelRateEntity?
  func fetchAcrossProviders(model: String) throws -> [AIModelRateEntity]
  func save(_ rate: AIModelRateEntity) throws
  func saveMany(_ rates: [AIModelRateEntity]) throws
  func delete(provider: AIUsageProvider, model: String) throws
  func deleteAll() throws
}

protocol AICredentialRepository {
  func fetchAll(enabledOnly: Bool) throws -> [AICredentialEntity]
  func fetchByProvider(_ provider: AICredentialProvider, enabledOnly: Bool) throws -> [AICredentialEntity]
  func fetchByID(_ id: String) throws -> AICredentialEntity?
  func save(_ credential: AICredentialEntity) throws
  func delete(id: String) throws
  func updatePriorities(_ priorities: [(id: String, priority: Int)]) throws
  func recordSuccess(id: String, tokensUsed: Int, at timestamp: Date) throws
  func recordError(id: String, message: String, at timestamp: Date) throws
}

protocol AISettingsRepository {
  func fetch() throws -> AISettingsEntity?
  func save(_ settings: AISettingsEntity) throws
  func clear() throws
}

final class GRDBAIUsageRepository: AIUsageRepository {
  private let dbQueue: DatabaseQueue

  init(dbQueue: DatabaseQueue) {
    self.dbQueue = dbQueue
  }

  func fetchAll(limit: Int = 500) throws -> [AIUsageEntity] {
    try dbQueue.read { db in
      let rows = try Row.fetchAll(
        db,
        sql: "SELECT * FROM ai_usage ORDER BY timestamp DESC LIMIT ?;",
        arguments: [limit]
      )
      return try rows.map(Self.makeUsage(from:))
    }
  }

  func save(_ entry: AIUsageEntity) throws {
    try saveMany([entry])
  }

  func saveMany(_ entries: [AIUsageEntity]) throws {
    guard !entries.isEmpty else { return }

    try dbQueue.write { db in
      for entry in entries {
        try db.execute(
          sql: """
          INSERT INTO ai_usage (
            id,
            timestamp,
            provider,
            operation,
            model,
            prompt_tokens,
            completion_tokens,
            total_tokens,
            input_cost_usd,
            output_cost_usd,
            total_cost_usd
          ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
          ON CONFLICT(id) DO UPDATE SET
            timestamp = excluded.timestamp,
            provider = excluded.provider,
            operation = excluded.operation,
            model = excluded.model,
            prompt_tokens = excluded.prompt_tokens,
            completion_tokens = excluded.completion_tokens,
            total_tokens = excluded.total_tokens,
            input_cost_usd = excluded.input_cost_usd,
            output_cost_usd = excluded.output_cost_usd,
            total_cost_usd = excluded.total_cost_usd;
          """,
          arguments: [
            entry.id,
            CoreRepositoryCodec.encodeDate(entry.timestamp),
            entry.provider.rawValue,
            entry.operation.rawValue,
            entry.model,
            entry.promptTokens,
            entry.completionTokens,
            entry.totalTokens,
            entry.inputCostUSD,
            entry.outputCostUSD,
            entry.totalCostUSD,
          ]
        )
      }
    }
  }

  private static func makeUsage(from row: Row) throws -> AIUsageEntity {
    AIUsageEntity(
      id: row["id"],
      timestamp: try CoreRepositoryCodec.decodeDate(row["timestamp"]),
      provider: AIUsageProvider(rawValue: (row["provider"] as String?) ?? AIUsageProvider.openai.rawValue) ?? .openai,
      operation: (row["operation"] as String?).flatMap(AIUsageOperation.init(rawValue:)) ?? .retiredInsights,
      model: row["model"],
      promptTokens: row["prompt_tokens"] ?? 0,
      completionTokens: row["completion_tokens"] ?? 0,
      totalTokens: row["total_tokens"] ?? 0,
      inputCostUSD: row["input_cost_usd"],
      outputCostUSD: row["output_cost_usd"],
      totalCostUSD: row["total_cost_usd"]
    )
  }
}

final class GRDBAIModelRateRepository: AIModelRateRepository {
  private let dbQueue: DatabaseQueue

  init(dbQueue: DatabaseQueue) {
    self.dbQueue = dbQueue
  }

  func fetchAll() throws -> [AIModelRateEntity] {
    try dbQueue.read { db in
      let rows = try Row.fetchAll(
        db,
        sql: "SELECT * FROM ai_model_rates ORDER BY provider ASC, model ASC;"
      )
      return try rows.map(Self.makeRate(from:))
    }
  }

  func fetch(provider: AIUsageProvider, model: String) throws -> AIModelRateEntity? {
    let normalizedModel = Self.normalizeModel(model)
    return try dbQueue.read { db in
      guard let row = try Row.fetchOne(
        db,
        sql: """
        SELECT * FROM ai_model_rates
        WHERE provider = ? AND lower(model) = lower(?)
        ORDER BY updated_at DESC
        LIMIT 1;
        """,
        arguments: [provider.rawValue, normalizedModel]
      ) else {
        return nil
      }

      return try Self.makeRate(from: row)
    }
  }

  /// Every rate filed under this model name, most trustworthy first: a price the user typed
  /// beats one fetched from LiteLLM, which beats a compiled-in default.
  func fetchAcrossProviders(model: String) throws -> [AIModelRateEntity] {
    let normalizedModel = Self.normalizeModel(model)
    return try dbQueue.read { db in
      let rows = try Row.fetchAll(
        db,
        sql: """
        SELECT * FROM ai_model_rates
        WHERE lower(model) = lower(?)
        ORDER BY
          CASE source WHEN 'user' THEN 0 WHEN 'litellm' THEN 1 ELSE 2 END ASC,
          provider ASC;
        """,
        arguments: [normalizedModel]
      )
      return try rows.map(Self.makeRate(from:))
    }
  }

  func save(_ rate: AIModelRateEntity) throws {
    try saveMany([rate])
  }

  func saveMany(_ rates: [AIModelRateEntity]) throws {
    guard !rates.isEmpty else { return }

    try dbQueue.write { db in
      for rate in rates {
        let model = Self.normalizeModel(rate.model)
        try db.execute(
          sql: """
          INSERT INTO ai_model_rates (
            id,
            provider,
            model,
            input_usd_per_million,
            output_usd_per_million,
            source,
            updated_at
          ) VALUES (?, ?, ?, ?, ?, ?, ?)
          ON CONFLICT(provider, model) DO UPDATE SET
            input_usd_per_million = excluded.input_usd_per_million,
            output_usd_per_million = excluded.output_usd_per_million,
            source = excluded.source,
            updated_at = excluded.updated_at;
          """,
          arguments: [
            "\(rate.provider.rawValue)::\(model.lowercased())",
            rate.provider.rawValue,
            model,
            rate.inputUSDPerMillion,
            rate.outputUSDPerMillion,
            rate.source.rawValue,
            CoreRepositoryCodec.encodeDate(rate.updatedAt),
          ]
        )
      }
    }
  }

  func delete(provider: AIUsageProvider, model: String) throws {
    try dbQueue.write { db in
      try db.execute(
        sql: "DELETE FROM ai_model_rates WHERE provider = ? AND lower(model) = lower(?);",
        arguments: [provider.rawValue, Self.normalizeModel(model)]
      )
    }
  }

  func deleteAll() throws {
    try dbQueue.write { db in
      try db.execute(sql: "DELETE FROM ai_model_rates;")
    }
  }

  private static func normalizeModel(_ model: String) -> String {
    model.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private static func makeRate(from row: Row) throws -> AIModelRateEntity {
    let providerRaw = (row["provider"] as String?) ?? AIUsageProvider.openai.rawValue
    let sourceRaw = (row["source"] as String?) ?? AIModelRateSource.seeded.rawValue
    return AIModelRateEntity(
      id: row["id"],
      provider: AIUsageProvider(rawValue: providerRaw) ?? .openai,
      model: row["model"],
      inputUSDPerMillion: row["input_usd_per_million"] ?? 0,
      outputUSDPerMillion: row["output_usd_per_million"] ?? 0,
      source: AIModelRateSource(rawValue: sourceRaw) ?? .seeded,
      updatedAt: try CoreRepositoryCodec.decodeDate(row["updated_at"])
    )
  }
}

final class GRDBAICredentialRepository: AICredentialRepository {
  private let dbQueue: DatabaseQueue

  init(dbQueue: DatabaseQueue) {
    self.dbQueue = dbQueue
  }

  func fetchAll(enabledOnly: Bool = false) throws -> [AICredentialEntity] {
    try dbQueue.read { db in
      let rows: [Row]
      if enabledOnly {
        rows = try Row.fetchAll(
          db,
          sql: "SELECT * FROM ai_provider_credentials WHERE enabled = 1 ORDER BY priority ASC;"
        )
      } else {
        rows = try Row.fetchAll(db, sql: "SELECT * FROM ai_provider_credentials ORDER BY priority ASC;")
      }

      return try rows.map(Self.makeCredential(from:))
    }
  }

  func fetchByProvider(_ provider: AICredentialProvider, enabledOnly: Bool = true) throws -> [AICredentialEntity] {
    try dbQueue.read { db in
      let rows: [Row]
      if enabledOnly {
        rows = try Row.fetchAll(
          db,
          sql: "SELECT * FROM ai_provider_credentials WHERE provider = ? AND enabled = 1 ORDER BY priority ASC;",
          arguments: [provider.rawValue]
        )
      } else {
        rows = try Row.fetchAll(
          db,
          sql: "SELECT * FROM ai_provider_credentials WHERE provider = ? ORDER BY priority ASC;",
          arguments: [provider.rawValue]
        )
      }

      return try rows.map(Self.makeCredential(from:))
    }
  }

  func fetchByID(_ id: String) throws -> AICredentialEntity? {
    try dbQueue.read { db in
      guard let row = try Row.fetchOne(db, sql: "SELECT * FROM ai_provider_credentials WHERE id = ?;", arguments: [id]) else {
        return nil
      }

      return try Self.makeCredential(from: row)
    }
  }

  func save(_ credential: AICredentialEntity) throws {
    try dbQueue.write { db in
      try db.execute(
        sql: """
        INSERT INTO ai_provider_credentials (
          id,
          provider,
          name,
          api_key_encrypted,
          model_preference,
          enabled,
          priority,
          metadata,
          last_used_at,
          total_requests,
          total_tokens,
          success_count,
          error_count,
          last_error,
          last_error_at,
          created_at,
          updated_at
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET
          provider = excluded.provider,
          name = excluded.name,
          api_key_encrypted = excluded.api_key_encrypted,
          model_preference = excluded.model_preference,
          enabled = excluded.enabled,
          priority = excluded.priority,
          metadata = excluded.metadata,
          last_used_at = excluded.last_used_at,
          total_requests = excluded.total_requests,
          total_tokens = excluded.total_tokens,
          success_count = excluded.success_count,
          error_count = excluded.error_count,
          last_error = excluded.last_error,
          last_error_at = excluded.last_error_at,
          updated_at = excluded.updated_at;
        """,
        arguments: [
          credential.id,
          credential.provider.rawValue,
          credential.name,
          credential.apiKeyEncrypted,
          credential.modelPreference,
          credential.enabled ? 1 : 0,
          credential.priority,
          credential.metadataJSON,
          credential.lastUsedAt.map(CoreRepositoryCodec.encodeDate),
          credential.totalRequests,
          credential.totalTokens,
          credential.successCount,
          credential.errorCount,
          credential.lastError,
          credential.lastErrorAt.map(CoreRepositoryCodec.encodeDate),
          CoreRepositoryCodec.encodeDate(credential.createdAt),
          CoreRepositoryCodec.encodeDate(credential.updatedAt),
        ]
      )
    }
  }

  func delete(id: String) throws {
    try dbQueue.write { db in
      try db.execute(sql: "DELETE FROM ai_provider_credentials WHERE id = ?;", arguments: [id])
    }
  }

  func updatePriorities(_ priorities: [(id: String, priority: Int)]) throws {
    guard !priorities.isEmpty else { return }

    let now = CoreRepositoryCodec.encodeDate(Date())

    try dbQueue.write { db in
      for item in priorities {
        try db.execute(
          sql: "UPDATE ai_provider_credentials SET priority = ?, updated_at = ? WHERE id = ?;",
          arguments: [item.priority, now, item.id]
        )
      }
    }
  }

  func recordSuccess(id: String, tokensUsed: Int, at timestamp: Date = Date()) throws {
    let now = CoreRepositoryCodec.encodeDate(timestamp)
    try dbQueue.write { db in
      try db.execute(
        sql: """
        UPDATE ai_provider_credentials
        SET
          last_used_at = ?,
          total_requests = total_requests + 1,
          total_tokens = total_tokens + ?,
          success_count = success_count + 1,
          updated_at = ?
        WHERE id = ?;
        """,
        arguments: [now, tokensUsed, now, id]
      )
    }
  }

  /// A request whose reply was unusable: it counts, but says nothing about the key.
  func recordOutputError(id: String, at timestamp: Date = Date()) throws {
    let now = CoreRepositoryCodec.encodeDate(timestamp)
    try dbQueue.write { db in
      try db.execute(
        sql: "UPDATE ai_provider_credentials SET total_requests = total_requests + 1, updated_at = ? WHERE id = ?;",
        arguments: [now, id]
      )
    }
  }

  func recordError(id: String, message: String, at timestamp: Date = Date()) throws {
    let now = CoreRepositoryCodec.encodeDate(timestamp)
    try dbQueue.write { db in
      try db.execute(
        sql: """
        UPDATE ai_provider_credentials
        SET
          total_requests = total_requests + 1,
          error_count = error_count + 1,
          last_error = ?,
          last_error_at = ?,
          updated_at = ?
        WHERE id = ?;
        """,
        arguments: [message, now, now, id]
      )
    }
  }

  private static func makeCredential(from row: Row) throws -> AICredentialEntity {
    AICredentialEntity(
      id: row["id"],
      provider: AICredentialProvider(rawValue: (row["provider"] as String?) ?? AICredentialProvider.openai.rawValue) ?? .openai,
      name: row["name"],
      apiKeyEncrypted: row["api_key_encrypted"],
      modelPreference: row["model_preference"],
      enabled: (row["enabled"] as Int? ?? 0) == 1,
      priority: row["priority"] ?? 0,
      metadataJSON: (row["metadata"] as String?) ?? "{}",
      lastUsedAt: try CoreRepositoryCodec.decodeOptionalDate(row["last_used_at"]),
      totalRequests: row["total_requests"] ?? 0,
      totalTokens: row["total_tokens"] ?? 0,
      successCount: row["success_count"] ?? 0,
      errorCount: row["error_count"] ?? 0,
      lastError: row["last_error"],
      lastErrorAt: try CoreRepositoryCodec.decodeOptionalDate(row["last_error_at"]),
      createdAt: try CoreRepositoryCodec.decodeDate(row["created_at"]),
      updatedAt: try CoreRepositoryCodec.decodeDate(row["updated_at"])
    )
  }
}

final class GRDBAISettingsRepository: AISettingsRepository {
  private let dbQueue: DatabaseQueue
  private let settingsKey = "ai_settings"

  init(dbQueue: DatabaseQueue) {
    self.dbQueue = dbQueue
  }

  func fetch() throws -> AISettingsEntity? {
    try dbQueue.read { db in
      guard let row = try Row.fetchOne(
        db,
        sql: "SELECT value FROM secure_settings WHERE key = ? ORDER BY updated_at DESC LIMIT 1;",
        arguments: [settingsKey]
      ) else {
        return nil
      }

      return try CoreRepositoryCodec.decodeJSON(AISettingsEntity.self, from: row["value"])
    }
  }

  func save(_ settings: AISettingsEntity) throws {
    let settingsJSON = try CoreRepositoryCodec.encodeJSON(settings)
    let now = CoreRepositoryCodec.encodeDate(Date())

    try dbQueue.write { db in
      try db.execute(
        sql: """
        INSERT INTO secure_settings (key, value, created_at, updated_at)
        VALUES (?, ?, ?, ?)
        ON CONFLICT(key) DO UPDATE SET
          value = excluded.value,
          updated_at = excluded.updated_at;
        """,
        arguments: [settingsKey, settingsJSON, now, now]
      )
    }
  }

  func clear() throws {
    try dbQueue.write { db in
      try db.execute(sql: "DELETE FROM secure_settings WHERE key = ?;", arguments: [settingsKey])
    }
  }
}

final class GRDBStandupRepository: StandupRepository {
  let dbQueue: DatabaseQueue

  init(dbQueue: DatabaseQueue) {
    self.dbQueue = dbQueue
  }

  func fetchAll(limit: Int = 50) throws -> [StandupEntity] {
    try dbQueue.read { db in
      let rows = try Row.fetchAll(
        db,
        sql: "SELECT * FROM standups ORDER BY generated_at DESC LIMIT ?;",
        arguments: [limit]
      )
      return try rows.map(Self.makeStandup(from:))
    }
  }

  /// What the window anchors to, and where carry-over comes from. Ordered by
  /// when it was generated rather than by row age, so a backfilled or pulled
  /// record cannot masquerade as the most recent one.
  func fetchLatest() throws -> StandupEntity? {
    try dbQueue.read { db in
      guard let row = try Row.fetchOne(
        db,
        sql: "SELECT * FROM standups ORDER BY generated_at DESC LIMIT 1;"
      ) else {
        return nil
      }

      return try Self.makeStandup(from: row)
    }
  }

  func fetchByID(_ id: String) throws -> StandupEntity? {
    try dbQueue.read { db in
      guard let row = try Row.fetchOne(db, sql: "SELECT * FROM standups WHERE id = ?;", arguments: [id]) else {
        return nil
      }

      return try Self.makeStandup(from: row)
    }
  }

  func save(_ standup: StandupEntity) throws {
    try dbQueue.write { db in
      try save(standup, in: db)
    }
  }

  func save(_ standup: StandupEntity, in db: Database) throws {
    let folded = try CoreRepositoryCodec.encodeJSON(standup.folded)
    let items = try CoreRepositoryCodec.encodeJSON(standup.items)

    try db.execute(
      sql: """
      INSERT INTO standups (
        id,
        generated_at,
        window_start,
        window_end,
        spoken,
        paste,
        folded,
        items,
        format_instruction,
        length,
        written_by_model,
        provider,
        prompt_tokens,
        completion_tokens,
        total_tokens,
        created_at,
        updated_at
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
      ON CONFLICT(id) DO UPDATE SET
        generated_at = excluded.generated_at,
        window_start = excluded.window_start,
        window_end = excluded.window_end,
        spoken = excluded.spoken,
        paste = excluded.paste,
        folded = excluded.folded,
        items = excluded.items,
        format_instruction = excluded.format_instruction,
        length = excluded.length,
        written_by_model = excluded.written_by_model,
        provider = excluded.provider,
        prompt_tokens = excluded.prompt_tokens,
        completion_tokens = excluded.completion_tokens,
        total_tokens = excluded.total_tokens,
        updated_at = excluded.updated_at;
      """,
      arguments: [
        standup.id,
        CoreRepositoryCodec.encodeDate(standup.generatedAt),
        CoreRepositoryCodec.encodeDate(standup.windowStart),
        CoreRepositoryCodec.encodeDate(standup.windowEnd),
        standup.spoken,
        standup.paste,
        folded,
        items,
        standup.formatInstruction,
        standup.length.rawValue,
        standup.writtenByModel ? 1 : 0,
        standup.provider.rawValue,
        standup.promptTokens,
        standup.completionTokens,
        standup.totalTokens,
        CoreRepositoryCodec.encodeDate(standup.createdAt),
        CoreRepositoryCodec.encodeDate(standup.updatedAt),
      ]
    )
  }

  func delete(id: String) throws {
    try dbQueue.write { db in
      try delete(id: id, in: db)
    }
  }

  func delete(id: String, in db: Database) throws {
    try db.execute(sql: "DELETE FROM standups WHERE id = ?;", arguments: [id])
  }

  private static func makeStandup(from row: Row) throws -> StandupEntity {
    let folded: [String] = try CoreRepositoryCodec.decodeJSONOrDefault([String].self, from: row["folded"], default: [])
    let items: [StandupItem] = try CoreRepositoryCodec.decodeJSONOrDefault([StandupItem].self, from: row["items"], default: [])

    return StandupEntity(
      id: row["id"],
      generatedAt: try CoreRepositoryCodec.decodeDate(row["generated_at"]),
      windowStart: try CoreRepositoryCodec.decodeDate(row["window_start"]),
      windowEnd: try CoreRepositoryCodec.decodeDate(row["window_end"]),
      spoken: row["spoken"],
      paste: row["paste"],
      folded: folded,
      items: items,
      formatInstruction: (row["format_instruction"] as String?) ?? "",
      length: StandupLength(rawValue: (row["length"] as String?) ?? StandupLength.standard.rawValue) ?? .standard,
      writtenByModel: (row["written_by_model"] as Int? ?? 0) == 1,
      provider: AIProvider(rawValue: (row["provider"] as String?) ?? AIProvider.local.rawValue) ?? .local,
      promptTokens: row["prompt_tokens"] as Int? ?? 0,
      completionTokens: row["completion_tokens"] as Int? ?? 0,
      totalTokens: row["total_tokens"] as Int? ?? 0,
      createdAt: try CoreRepositoryCodec.decodeDate(row["created_at"]),
      updatedAt: try CoreRepositoryCodec.decodeDate(row["updated_at"])
    )
  }
}

struct GRDBAIRepositorySet {
  let usage: GRDBAIUsageRepository
  let modelRates: GRDBAIModelRateRepository
  let standups: StandupRepository
  let credentials: GRDBAICredentialRepository
  let settings: GRDBAISettingsRepository

  static func make(databasePath: String, pendingStore: PendingSyncChangeStore? = nil) throws -> GRDBAIRepositorySet {
    make(
      dbQueue: try DatabaseQueue(path: databasePath, configuration: DatabaseMigrationRunner.configuration()),
      pendingStore: pendingStore
    )
  }

  static func make(dbQueue: DatabaseQueue, pendingStore: PendingSyncChangeStore? = nil) -> GRDBAIRepositorySet {
    let standups = GRDBStandupRepository(dbQueue: dbQueue)
    let syncAwareStandups: StandupRepository = pendingStore.map {
      SyncAwareStandupRepository(underlying: standups, pendingStore: $0) as StandupRepository
    } ?? standups

    return GRDBAIRepositorySet(
      usage: GRDBAIUsageRepository(dbQueue: dbQueue),
      modelRates: GRDBAIModelRateRepository(dbQueue: dbQueue),
      standups: syncAwareStandups,
      credentials: GRDBAICredentialRepository(dbQueue: dbQueue),
      settings: GRDBAISettingsRepository(dbQueue: dbQueue)
    )
  }
}
