import Foundation
import GRDB

struct DatabaseMigration: Sendable {
  let identifier: String
  let statements: [String]
}

struct MigrationRunSummary: Sendable {
  let databasePath: String
  let appliedMigrations: [String]
  let skippedMigrations: [String]

  var isFreshBootstrap: Bool {
    !appliedMigrations.isEmpty && skippedMigrations.isEmpty
  }
}

actor DatabaseMigrationRunner {
  private let fileManager: FileManager

  init(fileManager: FileManager = .default) {
    self.fileManager = fileManager
  }

  func bootstrapDatabase(at databaseURL: URL) throws -> MigrationRunSummary {
    try fileManager.createDirectory(
      at: databaseURL.deletingLastPathComponent(),
      withIntermediateDirectories: true
    )

    let dbQueue = try DatabaseQueue(path: databaseURL.path, configuration: Self.configuration())
    return try migrate(dbQueue, databasePath: databaseURL.path)
  }

  /// Every connection to the file gets the same setup. The busy timeout covers a lock held outside
  /// the app's one queue — a backup, the migration pass, another process.
  static func configuration() -> Configuration {
    var configuration = Configuration()
    configuration.busyMode = .timeout(5)
    configuration.prepareDatabase { db in
      try db.execute(sql: "PRAGMA foreign_keys = ON")
    }
    return configuration
  }

  static var migrationIdentifiers: [String] {
    migrations.map(\.identifier)
  }

  nonisolated func migrate(_ dbQueue: DatabaseQueue, databasePath: String) throws -> MigrationRunSummary {
    let identifiers = Self.migrations.map(\.identifier)

    let appliedBefore = try fetchAppliedMigrations(dbQueue)

    var migrator = DatabaseMigrator()
    registerMigrations(on: &migrator)
    try migrator.migrate(dbQueue)

    let appliedAfter = try fetchAppliedMigrations(dbQueue)

    let newlyApplied = identifiers.filter { !appliedBefore.contains($0) && appliedAfter.contains($0) }
    let skipped = identifiers.filter { appliedBefore.contains($0) }

    return MigrationRunSummary(
      databasePath: databasePath,
      appliedMigrations: newlyApplied,
      skippedMigrations: skipped
    )
  }

  static func defaultDatabaseURL(fileManager: FileManager = .default) throws -> URL {
    let applicationSupport = try fileManager.url(
      for: .applicationSupportDirectory,
      in: .userDomainMask,
      appropriateFor: nil,
      create: true
    )

    let databaseDirectory = applicationSupport
      .appendingPathComponent("SerenityMac", isDirectory: true)
      .appendingPathComponent("Database", isDirectory: true)

    return databaseDirectory.appendingPathComponent("serenity.sqlite3")
  }

  private nonisolated func fetchAppliedMigrations(_ dbQueue: DatabaseQueue) throws -> Set<String> {
    try dbQueue.read { db in
      let migrationTableExists = try Bool.fetchOne(
        db,
        sql: """
        SELECT EXISTS(
          SELECT 1
          FROM sqlite_master
          WHERE type = 'table' AND name = 'grdb_migrations'
        );
        """
      ) ?? false

      guard migrationTableExists else {
        return []
      }

      return Set(try String.fetchAll(db, sql: "SELECT identifier FROM grdb_migrations;"))
    }
  }

  private nonisolated func registerMigrations(on migrator: inout DatabaseMigrator) {
    for migration in Self.migrations {
      migrator.registerMigration(migration.identifier) { db in
        for statement in migration.statements {
          try db.execute(sql: statement)
        }
      }
    }
  }

  static let migrations: [DatabaseMigration] = [
    DatabaseMigration(
      identifier: "20260214_001_core_entities",
      statements: [
        """
        CREATE TABLE IF NOT EXISTS projects (
          id TEXT PRIMARY KEY,
          name TEXT NOT NULL,
          color TEXT,
          archived INTEGER NOT NULL DEFAULT 0,
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL
        );
        """,
        """
        CREATE TABLE IF NOT EXISTS tasks (
          id TEXT PRIMARY KEY,
          title TEXT NOT NULL,
          notes TEXT,
          completed INTEGER NOT NULL DEFAULT 0,
          due_at TEXT,
          project_id TEXT,
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL,
          FOREIGN KEY(project_id) REFERENCES projects(id) ON DELETE SET NULL
        );
        """,
        """
        CREATE TABLE IF NOT EXISTS journal_entries (
          id TEXT PRIMARY KEY,
          title TEXT NOT NULL,
          content TEXT NOT NULL,
          mood TEXT,
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL
        );
        """,
        """
        CREATE TABLE IF NOT EXISTS goals (
          id TEXT PRIMARY KEY,
          title TEXT NOT NULL,
          target_value REAL,
          progress_value REAL NOT NULL DEFAULT 0,
          status TEXT NOT NULL DEFAULT 'active',
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL
        );
        """,
      ]
    ),
    DatabaseMigration(
      identifier: "20260214_002_bootstrap_metadata",
      statements: [
        """
        CREATE TABLE IF NOT EXISTS app_metadata (
          key TEXT PRIMARY KEY,
          value TEXT NOT NULL,
          updated_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
        );
        """,
        "INSERT OR IGNORE INTO app_metadata (key, value) VALUES ('schema_version', '2');",
        "INSERT OR IGNORE INTO app_metadata (key, value) VALUES ('bootstrap_source', 'native-macos');",
      ]
    ),
    DatabaseMigration(
      identifier: "20260214_003_core_schema_parity",
      statements: [
        "ALTER TABLE tasks ADD COLUMN description TEXT;",
        "ALTER TABLE tasks ADD COLUMN completed_at TEXT;",
        "ALTER TABLE tasks ADD COLUMN priority TEXT NOT NULL DEFAULT 'medium';",
        "ALTER TABLE tasks ADD COLUMN due_date TEXT;",
        "ALTER TABLE tasks ADD COLUMN tags_json TEXT NOT NULL DEFAULT '[]';",
        "ALTER TABLE tasks ADD COLUMN subtasks_json TEXT NOT NULL DEFAULT '[]';",
        "ALTER TABLE tasks ADD COLUMN recurring_json TEXT;",
        "ALTER TABLE tasks ADD COLUMN user_id TEXT;",
        "UPDATE tasks SET description = notes WHERE description IS NULL;",
        "UPDATE tasks SET due_date = due_at WHERE due_date IS NULL;",
        "CREATE INDEX IF NOT EXISTS idx_tasks_project_id ON tasks(project_id);",
        "CREATE INDEX IF NOT EXISTS idx_tasks_completed ON tasks(completed);",
        "ALTER TABLE projects ADD COLUMN description TEXT;",
        "ALTER TABLE projects ADD COLUMN icon TEXT;",
        "ALTER TABLE projects ADD COLUMN user_id TEXT;",
        "CREATE INDEX IF NOT EXISTS idx_projects_archived ON projects(archived);",
        "ALTER TABLE journal_entries ADD COLUMN date TEXT;",
        "ALTER TABLE journal_entries ADD COLUMN tags_json TEXT NOT NULL DEFAULT '[]';",
        "ALTER TABLE journal_entries ADD COLUMN pinned INTEGER NOT NULL DEFAULT 0;",
        "ALTER TABLE journal_entries ADD COLUMN attachments_json TEXT NOT NULL DEFAULT '[]';",
        "ALTER TABLE journal_entries ADD COLUMN user_id TEXT;",
        "UPDATE journal_entries SET date = created_at WHERE date IS NULL;",
        "CREATE INDEX IF NOT EXISTS idx_journal_date ON journal_entries(date);",
        "CREATE INDEX IF NOT EXISTS idx_journal_pinned ON journal_entries(pinned);",
        "ALTER TABLE goals ADD COLUMN description TEXT;",
        "ALTER TABLE goals ADD COLUMN type TEXT NOT NULL DEFAULT 'weekly_tasks';",
        "ALTER TABLE goals ADD COLUMN config_json TEXT NOT NULL DEFAULT '{}';",
        "ALTER TABLE goals ADD COLUMN progress_json TEXT NOT NULL DEFAULT '{}';",
        "ALTER TABLE goals ADD COLUMN priority TEXT NOT NULL DEFAULT 'medium';",
        "ALTER TABLE goals ADD COLUMN reminders_json TEXT NOT NULL DEFAULT '[]';",
        "ALTER TABLE goals ADD COLUMN user_id TEXT;",
        "CREATE INDEX IF NOT EXISTS idx_goals_status ON goals(status);",
        "CREATE INDEX IF NOT EXISTS idx_goals_type ON goals(type);",
      ]
    ),
    DatabaseMigration(
      identifier: "20260214_004_ai_entities",
      statements: [
        """
        CREATE TABLE IF NOT EXISTS secure_settings (
          key TEXT PRIMARY KEY,
          value TEXT NOT NULL,
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL
        );
        """,
        """
        CREATE TABLE IF NOT EXISTS ai_insights (
          id TEXT PRIMARY KEY,
          provider TEXT NOT NULL CHECK (provider IN ('openai', 'gemini', 'anthropic', 'local')),
          type TEXT NOT NULL CHECK (type IN ('productivity', 'behavior', 'recommendation', 'warning')),
          title TEXT NOT NULL,
          description TEXT NOT NULL,
          confidence REAL DEFAULT 0.5,
          category TEXT NOT NULL CHECK (category IN ('tasks', 'journal', 'habits', 'goals')),
          actionable INTEGER DEFAULT 0,
          metadata TEXT DEFAULT '{}',
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL,
          user_rating INTEGER CHECK (user_rating >= 1 AND user_rating <= 5),
          dismissed INTEGER DEFAULT 0,
          marked_helpful INTEGER DEFAULT 0,
          user_notes TEXT,
          visualization_data TEXT,
          actionability_suggestions TEXT DEFAULT '[]',
          theme_id TEXT,
          is_recurring INTEGER DEFAULT 0,
          occurrence_number INTEGER DEFAULT 1
        );
        """,
        """
        CREATE TABLE IF NOT EXISTS ai_recaps (
          id TEXT PRIMARY KEY,
          provider TEXT NOT NULL CHECK (provider IN ('openai', 'gemini', 'anthropic', 'local')),
          type TEXT NOT NULL CHECK (type IN ('weekly', 'monthly')),
          title TEXT NOT NULL,
          summary TEXT NOT NULL,
          highlights TEXT DEFAULT '[]',
          challenges TEXT DEFAULT '[]',
          recommendations TEXT DEFAULT '[]',
          period TEXT NOT NULL,
          metadata TEXT DEFAULT '{}',
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL,
          viewed INTEGER DEFAULT 0,
          favorited INTEGER DEFAULT 0,
          exported INTEGER DEFAULT 0
        );
        """,
        """
        CREATE TABLE IF NOT EXISTS ai_usage (
          id TEXT PRIMARY KEY,
          timestamp TEXT NOT NULL,
          provider TEXT NOT NULL CHECK (provider IN ('openai', 'gemini', 'anthropic')),
          operation TEXT NOT NULL CHECK (operation IN ('analyze', 'recap', 'quickadd', 'summary')),
          prompt_tokens INTEGER DEFAULT 0,
          completion_tokens INTEGER DEFAULT 0,
          total_tokens INTEGER DEFAULT 0
        );
        """,
        """
        CREATE TABLE IF NOT EXISTS summaries (
          id TEXT PRIMARY KEY,
          title TEXT NOT NULL,
          content TEXT NOT NULL,
          summary_type TEXT NOT NULL CHECK(summary_type IN ('tasks', 'journal', 'combined')),
          start_date TEXT NOT NULL,
          end_date TEXT NOT NULL,
          generated_at TEXT NOT NULL,
          word_count INTEGER,
          metadata TEXT DEFAULT '{}',
          provider TEXT NOT NULL CHECK (provider IN ('openai', 'gemini', 'anthropic', 'local')),
          prompt_tokens INTEGER DEFAULT 0,
          completion_tokens INTEGER DEFAULT 0,
          total_tokens INTEGER DEFAULT 0,
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL
        );
        """,
        """
        CREATE TABLE IF NOT EXISTS ai_provider_credentials (
          id TEXT PRIMARY KEY,
          provider TEXT NOT NULL CHECK (provider IN ('openai', 'gemini', 'anthropic')),
          name TEXT NOT NULL,
          api_key_encrypted TEXT NOT NULL,
          model_preference TEXT,
          enabled INTEGER DEFAULT 1,
          priority INTEGER DEFAULT 0,
          metadata TEXT DEFAULT '{}',
          last_used_at TEXT,
          total_requests INTEGER DEFAULT 0,
          total_tokens INTEGER DEFAULT 0,
          success_count INTEGER DEFAULT 0,
          error_count INTEGER DEFAULT 0,
          last_error TEXT,
          last_error_at TEXT,
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL,
          UNIQUE(provider, name)
        );
        """,
        "CREATE INDEX IF NOT EXISTS idx_ai_insights_created_at ON ai_insights(created_at DESC);",
        "CREATE INDEX IF NOT EXISTS idx_ai_insights_category ON ai_insights(category);",
        "CREATE INDEX IF NOT EXISTS idx_ai_insights_type ON ai_insights(type);",
        "CREATE INDEX IF NOT EXISTS idx_ai_insights_theme_id ON ai_insights(theme_id);",
        "CREATE INDEX IF NOT EXISTS idx_ai_recaps_created_at ON ai_recaps(created_at DESC);",
        "CREATE INDEX IF NOT EXISTS idx_ai_recaps_type ON ai_recaps(type);",
        "CREATE INDEX IF NOT EXISTS idx_ai_usage_timestamp ON ai_usage(timestamp DESC);",
        "CREATE INDEX IF NOT EXISTS idx_summaries_type ON summaries(summary_type);",
        "CREATE INDEX IF NOT EXISTS idx_summaries_date_range ON summaries(start_date, end_date);",
        "CREATE INDEX IF NOT EXISTS idx_summaries_generated ON summaries(generated_at DESC);",
        "CREATE INDEX IF NOT EXISTS idx_ai_credentials_provider ON ai_provider_credentials(provider);",
        "CREATE INDEX IF NOT EXISTS idx_ai_credentials_enabled ON ai_provider_credentials(enabled);",
        "CREATE INDEX IF NOT EXISTS idx_ai_credentials_priority ON ai_provider_credentials(priority);",
        "INSERT OR REPLACE INTO app_metadata (key, value) VALUES ('schema_version', '3');",
      ]
    ),
    DatabaseMigration(
      identifier: "20260215_005_security_audit_events",
      statements: [
        """
        CREATE TABLE IF NOT EXISTS security_audit_events (
          id TEXT PRIMARY KEY,
          event_type TEXT NOT NULL,
          severity TEXT NOT NULL CHECK (severity IN ('info', 'warning', 'critical')),
          message TEXT NOT NULL,
          metadata_json TEXT NOT NULL DEFAULT '{}',
          created_at TEXT NOT NULL
        );
        """,
        "CREATE INDEX IF NOT EXISTS idx_security_audit_created_at ON security_audit_events(created_at DESC);",
        "CREATE INDEX IF NOT EXISTS idx_security_audit_event_type ON security_audit_events(event_type);",
        "INSERT OR REPLACE INTO app_metadata (key, value) VALUES ('schema_version', '4');",
      ]
    ),
    DatabaseMigration(
      identifier: "20260505_006_cloudkit_sync_state",
      statements: [
        """
        CREATE TABLE IF NOT EXISTS pending_sync_changes (
          id TEXT PRIMARY KEY,
          entity_type TEXT NOT NULL,
          entity_id TEXT NOT NULL,
          operation TEXT NOT NULL CHECK (operation IN ('upsert', 'delete')),
          queued_at TEXT NOT NULL,
          attempts INTEGER NOT NULL DEFAULT 0,
          last_attempt_at TEXT,
          last_error TEXT
        );
        """,
        // One pending row per (entity_type, entity_id) — successive saves coalesce.
        "CREATE UNIQUE INDEX IF NOT EXISTS idx_pending_sync_unique_target ON pending_sync_changes(entity_type, entity_id);",
        "CREATE INDEX IF NOT EXISTS idx_pending_sync_queued_at ON pending_sync_changes(queued_at);",
        """
        CREATE TABLE IF NOT EXISTS cloud_sync_state (
          key TEXT PRIMARY KEY,
          value BLOB,
          updated_at TEXT NOT NULL
        );
        """,
        "INSERT OR REPLACE INTO app_metadata (key, value) VALUES ('schema_version', '5');",
      ]
    ),
    DatabaseMigration(
      identifier: "20260517_007_ai_cost_center",
      statements: [
        "ALTER TABLE ai_usage ADD COLUMN model TEXT;",
        "ALTER TABLE ai_usage ADD COLUMN input_cost_usd REAL;",
        "ALTER TABLE ai_usage ADD COLUMN output_cost_usd REAL;",
        "ALTER TABLE ai_usage ADD COLUMN total_cost_usd REAL;",
        """
        CREATE TABLE IF NOT EXISTS ai_model_rates (
          id TEXT PRIMARY KEY,
          provider TEXT NOT NULL CHECK (provider IN ('openai', 'gemini', 'anthropic')),
          model TEXT NOT NULL,
          input_usd_per_million REAL NOT NULL DEFAULT 0,
          output_usd_per_million REAL NOT NULL DEFAULT 0,
          source TEXT NOT NULL DEFAULT 'seeded' CHECK (source IN ('seeded', 'user', 'litellm')),
          updated_at TEXT NOT NULL,
          UNIQUE(provider, model)
        );
        """,
        "CREATE INDEX IF NOT EXISTS idx_ai_model_rates_provider_model ON ai_model_rates(provider, model);",
        "CREATE INDEX IF NOT EXISTS idx_ai_usage_model ON ai_usage(provider, model);",
        "INSERT OR REPLACE INTO app_metadata (key, value) VALUES ('schema_version', '6');",
      ]
    ),
    DatabaseMigration(
      identifier: "20260901_008_nvidia_provider",
      statements: [
        // SQLite cannot alter a CHECK constraint, so each provider-constrained table is rebuilt.
        """
        CREATE TABLE ai_insights_new (
          id TEXT PRIMARY KEY,
          provider TEXT NOT NULL CHECK (provider IN ('openai', 'gemini', 'anthropic', 'nvidia', 'local')),
          type TEXT NOT NULL CHECK (type IN ('productivity', 'behavior', 'recommendation', 'warning')),
          title TEXT NOT NULL,
          description TEXT NOT NULL,
          confidence REAL DEFAULT 0.5,
          category TEXT NOT NULL CHECK (category IN ('tasks', 'journal', 'habits', 'goals')),
          actionable INTEGER DEFAULT 0,
          metadata TEXT DEFAULT '{}',
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL,
          user_rating INTEGER CHECK (user_rating >= 1 AND user_rating <= 5),
          dismissed INTEGER DEFAULT 0,
          marked_helpful INTEGER DEFAULT 0,
          user_notes TEXT,
          visualization_data TEXT,
          actionability_suggestions TEXT DEFAULT '[]',
          theme_id TEXT,
          is_recurring INTEGER DEFAULT 0,
          occurrence_number INTEGER DEFAULT 1
        );
        """,
        """
        INSERT INTO ai_insights_new (
          id, provider, type, title, description, confidence, category, actionable, metadata,
          created_at, updated_at, user_rating, dismissed, marked_helpful, user_notes,
          visualization_data, actionability_suggestions, theme_id, is_recurring, occurrence_number
        )
        SELECT
          id, provider, type, title, description, confidence, category, actionable, metadata,
          created_at, updated_at, user_rating, dismissed, marked_helpful, user_notes,
          visualization_data, actionability_suggestions, theme_id, is_recurring, occurrence_number
        FROM ai_insights;
        """,
        "DROP TABLE ai_insights;",
        "ALTER TABLE ai_insights_new RENAME TO ai_insights;",
        """
        CREATE TABLE ai_recaps_new (
          id TEXT PRIMARY KEY,
          provider TEXT NOT NULL CHECK (provider IN ('openai', 'gemini', 'anthropic', 'nvidia', 'local')),
          type TEXT NOT NULL CHECK (type IN ('weekly', 'monthly')),
          title TEXT NOT NULL,
          summary TEXT NOT NULL,
          highlights TEXT DEFAULT '[]',
          challenges TEXT DEFAULT '[]',
          recommendations TEXT DEFAULT '[]',
          period TEXT NOT NULL,
          metadata TEXT DEFAULT '{}',
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL,
          viewed INTEGER DEFAULT 0,
          favorited INTEGER DEFAULT 0,
          exported INTEGER DEFAULT 0
        );
        """,
        """
        INSERT INTO ai_recaps_new (
          id, provider, type, title, summary, highlights, challenges, recommendations, period,
          metadata, created_at, updated_at, viewed, favorited, exported
        )
        SELECT
          id, provider, type, title, summary, highlights, challenges, recommendations, period,
          metadata, created_at, updated_at, viewed, favorited, exported
        FROM ai_recaps;
        """,
        "DROP TABLE ai_recaps;",
        "ALTER TABLE ai_recaps_new RENAME TO ai_recaps;",
        """
        CREATE TABLE ai_usage_new (
          id TEXT PRIMARY KEY,
          timestamp TEXT NOT NULL,
          provider TEXT NOT NULL CHECK (provider IN ('openai', 'gemini', 'anthropic', 'nvidia')),
          operation TEXT NOT NULL CHECK (operation IN ('analyze', 'recap', 'quickadd', 'summary')),
          prompt_tokens INTEGER DEFAULT 0,
          completion_tokens INTEGER DEFAULT 0,
          total_tokens INTEGER DEFAULT 0,
          model TEXT,
          input_cost_usd REAL,
          output_cost_usd REAL,
          total_cost_usd REAL
        );
        """,
        """
        INSERT INTO ai_usage_new (
          id, timestamp, provider, operation, prompt_tokens, completion_tokens, total_tokens,
          model, input_cost_usd, output_cost_usd, total_cost_usd
        )
        SELECT
          id, timestamp, provider, operation, prompt_tokens, completion_tokens, total_tokens,
          model, input_cost_usd, output_cost_usd, total_cost_usd
        FROM ai_usage;
        """,
        "DROP TABLE ai_usage;",
        "ALTER TABLE ai_usage_new RENAME TO ai_usage;",
        """
        CREATE TABLE summaries_new (
          id TEXT PRIMARY KEY,
          title TEXT NOT NULL,
          content TEXT NOT NULL,
          summary_type TEXT NOT NULL CHECK(summary_type IN ('tasks', 'journal', 'combined')),
          start_date TEXT NOT NULL,
          end_date TEXT NOT NULL,
          generated_at TEXT NOT NULL,
          word_count INTEGER,
          metadata TEXT DEFAULT '{}',
          provider TEXT NOT NULL CHECK (provider IN ('openai', 'gemini', 'anthropic', 'nvidia', 'local')),
          prompt_tokens INTEGER DEFAULT 0,
          completion_tokens INTEGER DEFAULT 0,
          total_tokens INTEGER DEFAULT 0,
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL
        );
        """,
        """
        INSERT INTO summaries_new (
          id, title, content, summary_type, start_date, end_date, generated_at, word_count,
          metadata, provider, prompt_tokens, completion_tokens, total_tokens, created_at, updated_at
        )
        SELECT
          id, title, content, summary_type, start_date, end_date, generated_at, word_count,
          metadata, provider, prompt_tokens, completion_tokens, total_tokens, created_at, updated_at
        FROM summaries;
        """,
        "DROP TABLE summaries;",
        "ALTER TABLE summaries_new RENAME TO summaries;",
        """
        CREATE TABLE ai_provider_credentials_new (
          id TEXT PRIMARY KEY,
          provider TEXT NOT NULL CHECK (provider IN ('openai', 'gemini', 'anthropic', 'nvidia')),
          name TEXT NOT NULL,
          api_key_encrypted TEXT NOT NULL,
          model_preference TEXT,
          enabled INTEGER DEFAULT 1,
          priority INTEGER DEFAULT 0,
          metadata TEXT DEFAULT '{}',
          last_used_at TEXT,
          total_requests INTEGER DEFAULT 0,
          total_tokens INTEGER DEFAULT 0,
          success_count INTEGER DEFAULT 0,
          error_count INTEGER DEFAULT 0,
          last_error TEXT,
          last_error_at TEXT,
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL,
          UNIQUE(provider, name)
        );
        """,
        """
        INSERT INTO ai_provider_credentials_new (
          id, provider, name, api_key_encrypted, model_preference, enabled, priority, metadata,
          last_used_at, total_requests, total_tokens, success_count, error_count, last_error,
          last_error_at, created_at, updated_at
        )
        SELECT
          id, provider, name, api_key_encrypted, model_preference, enabled, priority, metadata,
          last_used_at, total_requests, total_tokens, success_count, error_count, last_error,
          last_error_at, created_at, updated_at
        FROM ai_provider_credentials;
        """,
        "DROP TABLE ai_provider_credentials;",
        "ALTER TABLE ai_provider_credentials_new RENAME TO ai_provider_credentials;",
        """
        CREATE TABLE ai_model_rates_new (
          id TEXT PRIMARY KEY,
          provider TEXT NOT NULL CHECK (provider IN ('openai', 'gemini', 'anthropic', 'nvidia')),
          model TEXT NOT NULL,
          input_usd_per_million REAL NOT NULL DEFAULT 0,
          output_usd_per_million REAL NOT NULL DEFAULT 0,
          source TEXT NOT NULL DEFAULT 'seeded' CHECK (source IN ('seeded', 'user', 'litellm')),
          updated_at TEXT NOT NULL,
          UNIQUE(provider, model)
        );
        """,
        """
        INSERT INTO ai_model_rates_new (
          id, provider, model, input_usd_per_million, output_usd_per_million, source, updated_at
        )
        SELECT
          id, provider, model, input_usd_per_million, output_usd_per_million, source, updated_at
        FROM ai_model_rates;
        """,
        "DROP TABLE ai_model_rates;",
        "ALTER TABLE ai_model_rates_new RENAME TO ai_model_rates;",
        // Indexes are dropped with their tables.
        "CREATE INDEX IF NOT EXISTS idx_ai_insights_created_at ON ai_insights(created_at DESC);",
        "CREATE INDEX IF NOT EXISTS idx_ai_insights_category ON ai_insights(category);",
        "CREATE INDEX IF NOT EXISTS idx_ai_insights_type ON ai_insights(type);",
        "CREATE INDEX IF NOT EXISTS idx_ai_insights_theme_id ON ai_insights(theme_id);",
        "CREATE INDEX IF NOT EXISTS idx_ai_recaps_created_at ON ai_recaps(created_at DESC);",
        "CREATE INDEX IF NOT EXISTS idx_ai_recaps_type ON ai_recaps(type);",
        "CREATE INDEX IF NOT EXISTS idx_ai_usage_timestamp ON ai_usage(timestamp DESC);",
        "CREATE INDEX IF NOT EXISTS idx_ai_usage_model ON ai_usage(provider, model);",
        "CREATE INDEX IF NOT EXISTS idx_summaries_type ON summaries(summary_type);",
        "CREATE INDEX IF NOT EXISTS idx_summaries_date_range ON summaries(start_date, end_date);",
        "CREATE INDEX IF NOT EXISTS idx_summaries_generated ON summaries(generated_at DESC);",
        "CREATE INDEX IF NOT EXISTS idx_ai_credentials_provider ON ai_provider_credentials(provider);",
        "CREATE INDEX IF NOT EXISTS idx_ai_credentials_enabled ON ai_provider_credentials(enabled);",
        "CREATE INDEX IF NOT EXISTS idx_ai_credentials_priority ON ai_provider_credentials(priority);",
        "CREATE INDEX IF NOT EXISTS idx_ai_model_rates_provider_model ON ai_model_rates(provider, model);",
        "INSERT OR REPLACE INTO app_metadata (key, value) VALUES ('schema_version', '7');",
      ]
    ),
    DatabaseMigration(
      identifier: "20260910_010_task_activity",
      statements: [
        "ALTER TABLE tasks ADD COLUMN activity_json TEXT NOT NULL DEFAULT '[]';",
        "INSERT OR REPLACE INTO app_metadata (key, value) VALUES ('schema_version', '8');",
      ]
    ),
    DatabaseMigration(
      identifier: "20260917_011_slack_integration",
      statements: [
        """
        CREATE TABLE ai_usage_new (
          id TEXT PRIMARY KEY,
          timestamp TEXT NOT NULL,
          provider TEXT NOT NULL CHECK (provider IN ('openai', 'gemini', 'anthropic', 'nvidia')),
          operation TEXT NOT NULL CHECK (operation IN ('analyze', 'recap', 'quickadd', 'summary', 'slack')),
          prompt_tokens INTEGER DEFAULT 0,
          completion_tokens INTEGER DEFAULT 0,
          total_tokens INTEGER DEFAULT 0,
          model TEXT,
          input_cost_usd REAL,
          output_cost_usd REAL,
          total_cost_usd REAL
        );
        """,
        """
        INSERT INTO ai_usage_new (
          id, timestamp, provider, operation, prompt_tokens, completion_tokens, total_tokens,
          model, input_cost_usd, output_cost_usd, total_cost_usd
        )
        SELECT
          id, timestamp, provider, operation, prompt_tokens, completion_tokens, total_tokens,
          model, input_cost_usd, output_cost_usd, total_cost_usd
        FROM ai_usage;
        """,
        "DROP TABLE ai_usage;",
        "ALTER TABLE ai_usage_new RENAME TO ai_usage;",
        "CREATE INDEX IF NOT EXISTS idx_ai_usage_timestamp ON ai_usage(timestamp DESC);",
        "CREATE INDEX IF NOT EXISTS idx_ai_usage_model ON ai_usage(provider, model);",
        """
        CREATE TABLE IF NOT EXISTS slack_channel_cursors (
          channel_id TEXT PRIMARY KEY,
          channel_name TEXT NOT NULL,
          last_ts TEXT,
          participated_thread_ts_json TEXT NOT NULL DEFAULT '[]',
          updated_at TEXT NOT NULL
        );
        """,
        """
        CREATE TABLE IF NOT EXISTS slack_seen_messages (
          channel_id TEXT NOT NULL,
          ts TEXT NOT NULL,
          outcome TEXT NOT NULL CHECK (outcome IN ('filtered', 'proposed', 'ignored', 'failed')),
          seen_at TEXT NOT NULL,
          PRIMARY KEY (channel_id, ts)
        );
        """,
        """
        CREATE TABLE IF NOT EXISTS slack_proposals (
          id TEXT PRIMARY KEY,
          kind TEXT NOT NULL CHECK (kind IN ('create', 'update')),
          target_task_id TEXT,
          payload_json TEXT NOT NULL,
          confidence REAL NOT NULL DEFAULT 0,
          reason TEXT,
          status TEXT NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'accepted', 'dismissed', 'superseded')),
          source_channel_id TEXT NOT NULL,
          source_channel_name TEXT NOT NULL,
          source_message_ts TEXT NOT NULL,
          source_thread_ts TEXT,
          source_author TEXT NOT NULL,
          source_excerpt TEXT NOT NULL,
          permalink TEXT,
          created_at TEXT NOT NULL,
          decided_at TEXT
        );
        """,
        "CREATE INDEX IF NOT EXISTS idx_slack_proposals_status ON slack_proposals(status, created_at DESC);",
        "CREATE INDEX IF NOT EXISTS idx_slack_proposals_thread ON slack_proposals(source_channel_id, source_thread_ts);",
        "INSERT OR REPLACE INTO app_metadata (key, value) VALUES ('schema_version', '9');",
      ]
    ),
    DatabaseMigration(
      identifier: "20260919_012_custom_provider",
      statements: [
        // SQLite cannot alter a CHECK constraint, so each provider-constrained table is rebuilt.
        """
        CREATE TABLE ai_insights_new (
          id TEXT PRIMARY KEY,
          provider TEXT NOT NULL CHECK (provider IN ('openai', 'gemini', 'anthropic', 'nvidia', 'custom', 'local')),
          type TEXT NOT NULL CHECK (type IN ('productivity', 'behavior', 'recommendation', 'warning')),
          title TEXT NOT NULL,
          description TEXT NOT NULL,
          confidence REAL DEFAULT 0.5,
          category TEXT NOT NULL CHECK (category IN ('tasks', 'journal', 'habits', 'goals')),
          actionable INTEGER DEFAULT 0,
          metadata TEXT DEFAULT '{}',
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL,
          user_rating INTEGER CHECK (user_rating >= 1 AND user_rating <= 5),
          dismissed INTEGER DEFAULT 0,
          marked_helpful INTEGER DEFAULT 0,
          user_notes TEXT,
          visualization_data TEXT,
          actionability_suggestions TEXT DEFAULT '[]',
          theme_id TEXT,
          is_recurring INTEGER DEFAULT 0,
          occurrence_number INTEGER DEFAULT 1
        );
        """,
        """
        INSERT INTO ai_insights_new (
          id, provider, type, title, description, confidence, category, actionable, metadata,
          created_at, updated_at, user_rating, dismissed, marked_helpful, user_notes,
          visualization_data, actionability_suggestions, theme_id, is_recurring, occurrence_number
        )
        SELECT
          id, provider, type, title, description, confidence, category, actionable, metadata,
          created_at, updated_at, user_rating, dismissed, marked_helpful, user_notes,
          visualization_data, actionability_suggestions, theme_id, is_recurring, occurrence_number
        FROM ai_insights;
        """,
        "DROP TABLE ai_insights;",
        "ALTER TABLE ai_insights_new RENAME TO ai_insights;",
        """
        CREATE TABLE ai_recaps_new (
          id TEXT PRIMARY KEY,
          provider TEXT NOT NULL CHECK (provider IN ('openai', 'gemini', 'anthropic', 'nvidia', 'custom', 'local')),
          type TEXT NOT NULL CHECK (type IN ('weekly', 'monthly')),
          title TEXT NOT NULL,
          summary TEXT NOT NULL,
          highlights TEXT DEFAULT '[]',
          challenges TEXT DEFAULT '[]',
          recommendations TEXT DEFAULT '[]',
          period TEXT NOT NULL,
          metadata TEXT DEFAULT '{}',
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL,
          viewed INTEGER DEFAULT 0,
          favorited INTEGER DEFAULT 0,
          exported INTEGER DEFAULT 0
        );
        """,
        """
        INSERT INTO ai_recaps_new (
          id, provider, type, title, summary, highlights, challenges, recommendations, period,
          metadata, created_at, updated_at, viewed, favorited, exported
        )
        SELECT
          id, provider, type, title, summary, highlights, challenges, recommendations, period,
          metadata, created_at, updated_at, viewed, favorited, exported
        FROM ai_recaps;
        """,
        "DROP TABLE ai_recaps;",
        "ALTER TABLE ai_recaps_new RENAME TO ai_recaps;",
        """
        CREATE TABLE ai_usage_new (
          id TEXT PRIMARY KEY,
          timestamp TEXT NOT NULL,
          provider TEXT NOT NULL CHECK (provider IN ('openai', 'gemini', 'anthropic', 'nvidia', 'custom')),
          operation TEXT NOT NULL CHECK (operation IN ('analyze', 'recap', 'quickadd', 'summary', 'slack')),
          prompt_tokens INTEGER DEFAULT 0,
          completion_tokens INTEGER DEFAULT 0,
          total_tokens INTEGER DEFAULT 0,
          model TEXT,
          input_cost_usd REAL,
          output_cost_usd REAL,
          total_cost_usd REAL
        );
        """,
        """
        INSERT INTO ai_usage_new (
          id, timestamp, provider, operation, prompt_tokens, completion_tokens, total_tokens,
          model, input_cost_usd, output_cost_usd, total_cost_usd
        )
        SELECT
          id, timestamp, provider, operation, prompt_tokens, completion_tokens, total_tokens,
          model, input_cost_usd, output_cost_usd, total_cost_usd
        FROM ai_usage;
        """,
        "DROP TABLE ai_usage;",
        "ALTER TABLE ai_usage_new RENAME TO ai_usage;",
        """
        CREATE TABLE summaries_new (
          id TEXT PRIMARY KEY,
          title TEXT NOT NULL,
          content TEXT NOT NULL,
          summary_type TEXT NOT NULL CHECK(summary_type IN ('tasks', 'journal', 'combined')),
          start_date TEXT NOT NULL,
          end_date TEXT NOT NULL,
          generated_at TEXT NOT NULL,
          word_count INTEGER,
          metadata TEXT DEFAULT '{}',
          provider TEXT NOT NULL CHECK (provider IN ('openai', 'gemini', 'anthropic', 'nvidia', 'custom', 'local')),
          prompt_tokens INTEGER DEFAULT 0,
          completion_tokens INTEGER DEFAULT 0,
          total_tokens INTEGER DEFAULT 0,
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL
        );
        """,
        """
        INSERT INTO summaries_new (
          id, title, content, summary_type, start_date, end_date, generated_at, word_count,
          metadata, provider, prompt_tokens, completion_tokens, total_tokens, created_at, updated_at
        )
        SELECT
          id, title, content, summary_type, start_date, end_date, generated_at, word_count,
          metadata, provider, prompt_tokens, completion_tokens, total_tokens, created_at, updated_at
        FROM summaries;
        """,
        "DROP TABLE summaries;",
        "ALTER TABLE summaries_new RENAME TO summaries;",
        """
        CREATE TABLE ai_provider_credentials_new (
          id TEXT PRIMARY KEY,
          provider TEXT NOT NULL CHECK (provider IN ('openai', 'gemini', 'anthropic', 'nvidia', 'custom')),
          name TEXT NOT NULL,
          api_key_encrypted TEXT NOT NULL,
          model_preference TEXT,
          enabled INTEGER DEFAULT 1,
          priority INTEGER DEFAULT 0,
          metadata TEXT DEFAULT '{}',
          last_used_at TEXT,
          total_requests INTEGER DEFAULT 0,
          total_tokens INTEGER DEFAULT 0,
          success_count INTEGER DEFAULT 0,
          error_count INTEGER DEFAULT 0,
          last_error TEXT,
          last_error_at TEXT,
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL,
          UNIQUE(provider, name)
        );
        """,
        """
        INSERT INTO ai_provider_credentials_new (
          id, provider, name, api_key_encrypted, model_preference, enabled, priority, metadata,
          last_used_at, total_requests, total_tokens, success_count, error_count, last_error,
          last_error_at, created_at, updated_at
        )
        SELECT
          id, provider, name, api_key_encrypted, model_preference, enabled, priority, metadata,
          last_used_at, total_requests, total_tokens, success_count, error_count, last_error,
          last_error_at, created_at, updated_at
        FROM ai_provider_credentials;
        """,
        "DROP TABLE ai_provider_credentials;",
        "ALTER TABLE ai_provider_credentials_new RENAME TO ai_provider_credentials;",
        """
        CREATE TABLE ai_model_rates_new (
          id TEXT PRIMARY KEY,
          provider TEXT NOT NULL CHECK (provider IN ('openai', 'gemini', 'anthropic', 'nvidia', 'custom')),
          model TEXT NOT NULL,
          input_usd_per_million REAL NOT NULL DEFAULT 0,
          output_usd_per_million REAL NOT NULL DEFAULT 0,
          source TEXT NOT NULL DEFAULT 'seeded' CHECK (source IN ('seeded', 'user', 'litellm')),
          updated_at TEXT NOT NULL,
          UNIQUE(provider, model)
        );
        """,
        """
        INSERT INTO ai_model_rates_new (
          id, provider, model, input_usd_per_million, output_usd_per_million, source, updated_at
        )
        SELECT
          id, provider, model, input_usd_per_million, output_usd_per_million, source, updated_at
        FROM ai_model_rates;
        """,
        "DROP TABLE ai_model_rates;",
        "ALTER TABLE ai_model_rates_new RENAME TO ai_model_rates;",
        // Indexes are dropped with their tables.
        "CREATE INDEX IF NOT EXISTS idx_ai_insights_created_at ON ai_insights(created_at DESC);",
        "CREATE INDEX IF NOT EXISTS idx_ai_insights_category ON ai_insights(category);",
        "CREATE INDEX IF NOT EXISTS idx_ai_insights_type ON ai_insights(type);",
        "CREATE INDEX IF NOT EXISTS idx_ai_insights_theme_id ON ai_insights(theme_id);",
        "CREATE INDEX IF NOT EXISTS idx_ai_recaps_created_at ON ai_recaps(created_at DESC);",
        "CREATE INDEX IF NOT EXISTS idx_ai_recaps_type ON ai_recaps(type);",
        "CREATE INDEX IF NOT EXISTS idx_ai_usage_timestamp ON ai_usage(timestamp DESC);",
        "CREATE INDEX IF NOT EXISTS idx_ai_usage_model ON ai_usage(provider, model);",
        "CREATE INDEX IF NOT EXISTS idx_summaries_type ON summaries(summary_type);",
        "CREATE INDEX IF NOT EXISTS idx_summaries_date_range ON summaries(start_date, end_date);",
        "CREATE INDEX IF NOT EXISTS idx_summaries_generated ON summaries(generated_at DESC);",
        "CREATE INDEX IF NOT EXISTS idx_ai_credentials_provider ON ai_provider_credentials(provider);",
        "CREATE INDEX IF NOT EXISTS idx_ai_credentials_enabled ON ai_provider_credentials(enabled);",
        "CREATE INDEX IF NOT EXISTS idx_ai_credentials_priority ON ai_provider_credentials(priority);",
        "CREATE INDEX IF NOT EXISTS idx_ai_model_rates_provider_model ON ai_model_rates(provider, model);",
        "INSERT OR REPLACE INTO app_metadata (key, value) VALUES ('schema_version', '10');",
      ]
    ),
    DatabaseMigration(
      identifier: "20260921_013_standups",
      statements: [
        // No CHECK on `provider` or `length`, deliberately. SQLite cannot alter
        // a CHECK in place, and the three rebuilds of `ai_usage` above are what
        // that costs every time a new case is added. These two columns are
        // validated where they are decoded instead.
        """
        CREATE TABLE IF NOT EXISTS standups (
          id TEXT PRIMARY KEY,
          generated_at TEXT NOT NULL,
          window_start TEXT NOT NULL,
          window_end TEXT NOT NULL,
          spoken TEXT NOT NULL,
          paste TEXT NOT NULL,
          folded TEXT NOT NULL DEFAULT '[]',
          items TEXT NOT NULL DEFAULT '[]',
          format_instruction TEXT NOT NULL DEFAULT '',
          length TEXT NOT NULL DEFAULT 'standard',
          written_by_model INTEGER NOT NULL DEFAULT 0,
          provider TEXT NOT NULL DEFAULT 'local',
          prompt_tokens INTEGER DEFAULT 0,
          completion_tokens INTEGER DEFAULT 0,
          total_tokens INTEGER DEFAULT 0,
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL
        );
        """,
        "CREATE INDEX IF NOT EXISTS idx_standups_generated ON standups(generated_at DESC);",
        "INSERT OR REPLACE INTO app_metadata (key, value) VALUES ('schema_version', '11');",
      ]
    ),
    DatabaseMigration(
      identifier: "20260923_014_cloud_sync_bookkeeping",
      statements: [
        // Only a database seeded without the sync tables lacks this; the ALTER below needs it.
        """
        CREATE TABLE IF NOT EXISTS pending_sync_changes (
          id TEXT PRIMARY KEY,
          entity_type TEXT NOT NULL,
          entity_id TEXT NOT NULL,
          operation TEXT NOT NULL CHECK (operation IN ('upsert', 'delete')),
          queued_at TEXT NOT NULL,
          attempts INTEGER NOT NULL DEFAULT 0,
          last_attempt_at TEXT,
          last_error TEXT
        );
        """,
        "CREATE UNIQUE INDEX IF NOT EXISTS idx_pending_sync_unique_target ON pending_sync_changes(entity_type, entity_id);",
        // A failed push waits before it is tried again, rather than being picked up straight away.
        "ALTER TABLE pending_sync_changes ADD COLUMN next_attempt_at TEXT;",
        // The CloudKit system fields of the last server copy seen, so a push can say which version
        // it edits and CloudKit can report a conflict.
        """
        CREATE TABLE IF NOT EXISTS cloud_sync_record_metadata (
          entity_type TEXT NOT NULL,
          entity_id TEXT NOT NULL,
          system_fields BLOB NOT NULL,
          updated_at TEXT NOT NULL,
          PRIMARY KEY (entity_type, entity_id)
        );
        """,
        // Pulled records that failed to apply. After a few tries a record is set aside, so one bad
        // record cannot hold the change token back for good.
        """
        CREATE TABLE IF NOT EXISTS cloud_sync_apply_failures (
          entity_type TEXT NOT NULL,
          entity_id TEXT NOT NULL,
          attempts INTEGER NOT NULL DEFAULT 0,
          last_error TEXT,
          set_aside INTEGER NOT NULL DEFAULT 0,
          updated_at TEXT NOT NULL,
          PRIMARY KEY (entity_type, entity_id)
        );
        """,
        "INSERT OR REPLACE INTO app_metadata (key, value) VALUES ('schema_version', '12');",
      ]
    ),
    DatabaseMigration(
      identifier: "20260923_015_github_imported_pull_requests",
      statements: [
        // Every pull request ever imported, so one whose task was deleted is not imported again.
        """
        CREATE TABLE IF NOT EXISTS github_imported_pull_requests (
          pr_id INTEGER PRIMARY KEY,
          imported_at TEXT NOT NULL
        );
        """,
        "INSERT OR REPLACE INTO app_metadata (key, value) VALUES ('schema_version', '13');",
      ]
    ),
    DatabaseMigration(
      identifier: "20261111_016_routines",
      statements: [
        """
        CREATE TABLE IF NOT EXISTS routines (
          id TEXT PRIMARY KEY,
          title TEXT NOT NULL,
          schedule_json TEXT NOT NULL,
          time_of_day TEXT NOT NULL DEFAULT 'anytime',
          archived INTEGER NOT NULL DEFAULT 0,
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL
        );
        """,
        // No foreign key: iCloud can deliver a day's check before the routine it belongs to.
        """
        CREATE TABLE IF NOT EXISTS routine_checks (
          id TEXT PRIMARY KEY,
          routine_id TEXT NOT NULL,
          day TEXT NOT NULL,
          status TEXT NOT NULL,
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL
        );
        """,
        "CREATE INDEX IF NOT EXISTS idx_routine_checks_routine_day ON routine_checks(routine_id, day);",
        "INSERT OR REPLACE INTO app_metadata (key, value) VALUES ('schema_version', '14');",
      ]
    ),
    DatabaseMigration(
      identifier: "20261111_017_focus_blocks",
      statements: [
        """
        CREATE TABLE IF NOT EXISTS focus_blocks (
          id TEXT PRIMARY KEY,
          title TEXT NOT NULL,
          start_at TEXT NOT NULL,
          end_at TEXT NOT NULL,
          goal_id TEXT,
          task_ids_json TEXT NOT NULL DEFAULT '[]',
          status TEXT NOT NULL DEFAULT 'planned',
          started_at TEXT,
          finished_at TEXT,
          logged_minutes REAL NOT NULL DEFAULT 0,
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL
        );
        """,
        "CREATE INDEX IF NOT EXISTS idx_focus_blocks_start ON focus_blocks(start_at);",
        "INSERT OR REPLACE INTO app_metadata (key, value) VALUES ('schema_version', '15');",
      ]
    ),
    DatabaseMigration(
      identifier: "20261111_018_focus_block_pauses",
      statements: [
        "ALTER TABLE focus_blocks ADD COLUMN paused_at TEXT;",
        "ALTER TABLE focus_blocks ADD COLUMN paused_seconds REAL NOT NULL DEFAULT 0;",
        "INSERT OR REPLACE INTO app_metadata (key, value) VALUES ('schema_version', '16');",
      ]
    ),
    DatabaseMigration(
      identifier: "20261112_019_focus_block_links",
      statements: [
        "ALTER TABLE focus_blocks ADD COLUMN journal_entry_id TEXT;",
        "ALTER TABLE focus_blocks ADD COLUMN open_ended INTEGER NOT NULL DEFAULT 0;",
        "INSERT OR REPLACE INTO app_metadata (key, value) VALUES ('schema_version', '17');",
      ]
    ),
    DatabaseMigration(
      identifier: "20261116_020_weekly_reviews",
      statements: [
        """
        CREATE TABLE IF NOT EXISTS weekly_reviews (
          id TEXT PRIMARY KEY,
          week_key TEXT NOT NULL,
          week_start TEXT NOT NULL,
          completed_at TEXT,
          payload_json TEXT NOT NULL DEFAULT '{}',
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL
        );
        """,
        "CREATE INDEX IF NOT EXISTS idx_weekly_reviews_week_start ON weekly_reviews(week_start);",
        "INSERT OR REPLACE INTO app_metadata (key, value) VALUES ('schema_version', '18');",
      ]
    ),
    DatabaseMigration(
      identifier: "20261127_021_transcription_usage",
      statements: [
        """
        CREATE TABLE ai_usage_new (
          id TEXT PRIMARY KEY,
          timestamp TEXT NOT NULL,
          provider TEXT NOT NULL CHECK (provider IN ('openai', 'gemini', 'anthropic', 'nvidia', 'custom')),
          operation TEXT NOT NULL CHECK (operation IN ('analyze', 'recap', 'quickadd', 'summary', 'slack', 'transcription')),
          prompt_tokens INTEGER DEFAULT 0,
          completion_tokens INTEGER DEFAULT 0,
          total_tokens INTEGER DEFAULT 0,
          model TEXT,
          input_cost_usd REAL,
          output_cost_usd REAL,
          total_cost_usd REAL
        );
        """,
        """
        INSERT INTO ai_usage_new (
          id, timestamp, provider, operation, prompt_tokens, completion_tokens, total_tokens,
          model, input_cost_usd, output_cost_usd, total_cost_usd
        )
        SELECT
          id, timestamp, provider, operation, prompt_tokens, completion_tokens, total_tokens,
          model, input_cost_usd, output_cost_usd, total_cost_usd
        FROM ai_usage;
        """,
        "DROP TABLE ai_usage;",
        "ALTER TABLE ai_usage_new RENAME TO ai_usage;",
        "CREATE INDEX IF NOT EXISTS idx_ai_usage_timestamp ON ai_usage(timestamp DESC);",
        "CREATE INDEX IF NOT EXISTS idx_ai_usage_model ON ai_usage(provider, model);",
        "INSERT OR REPLACE INTO app_metadata (key, value) VALUES ('schema_version', '19');",
      ]
    ),
    DatabaseMigration(
      identifier: "20261127_022_drop_retired_ai_tables",
      statements: [
        "DROP TABLE IF EXISTS ai_insights;",
        "DROP TABLE IF EXISTS ai_recaps;",
        "DROP TABLE IF EXISTS summaries;",
        "DELETE FROM pending_sync_changes WHERE entity_type IN ('AIInsight', 'AIRecap', 'Summary');",
        "DELETE FROM cloud_sync_record_metadata WHERE entity_type IN ('AIInsight', 'AIRecap', 'Summary');",
        "DELETE FROM cloud_sync_apply_failures WHERE entity_type IN ('AIInsight', 'AIRecap', 'Summary');",
        "INSERT OR REPLACE INTO app_metadata (key, value) VALUES ('schema_version', '20');",
      ]
    ),
    DatabaseMigration(
      identifier: "20261129_023_workouts",
      statements: [
        "ALTER TABLE routines ADD COLUMN kind TEXT;",
        "ALTER TABLE routines ADD COLUMN plan_json TEXT;",
        // No foreign key: iCloud can deliver a workout before its routine.
        """
        CREATE TABLE IF NOT EXISTS workouts (
          id TEXT PRIMARY KEY,
          routine_id TEXT NOT NULL,
          day TEXT NOT NULL,
          session_id TEXT,
          session_name TEXT,
          started_at TEXT,
          ended_at TEXT,
          note TEXT NOT NULL DEFAULT '',
          payload_json TEXT NOT NULL DEFAULT '{}',
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL
        );
        """,
        "CREATE INDEX IF NOT EXISTS idx_workouts_routine_day ON workouts(routine_id, day);",
        "INSERT OR REPLACE INTO app_metadata (key, value) VALUES ('schema_version', '21');",
      ]
    ),
  ]
}
