import Foundation
import CloudKit
import GRDB

/// Stable CloudKit container + zone identifiers. The container ID matches the
/// `com.apple.developer.icloud-container-identifiers` entitlement; the zone
/// is custom (the default zone doesn't return change tokens) and acts as the
/// scope for both fetch-changes and zone subscriptions.
enum SerenityCloudKit {
  static let containerIdentifier = "iCloud.com.digitaltracer.serenity"
  static let zoneName = "SerenityZone"
  static let zoneID = CKRecordZone.ID(zoneName: zoneName, ownerName: CKCurrentUserDefaultName)
  static let zoneSubscriptionID = "serenity-zone-subscription"

  enum StateKey {
    static let zoneCreated = "cloudkit.zone.created"
    static let subscriptionCreated = "cloudkit.subscription.created"
    static let serverChangeToken = "cloudkit.serverChangeToken"
    static let initialExportCompleted = "cloudkit.initialExport.completed"
  }
}

enum CloudKitMappingError: Error, LocalizedError {
  case unsupportedRecordType(String)
  case missingField(String, recordType: String)
  case decodingFailure(String)

  var errorDescription: String? {
    switch self {
    case .unsupportedRecordType(let type):
      return "CloudKit record type \(type) is not registered for sync."
    case .missingField(let field, let type):
      return "CloudKit \(type) record is missing required field \(field)."
    case .decodingFailure(let message):
      return "CloudKit decode failed: \(message)"
    }
  }
}

/// Common shape every record adapter implements. The engine looks adapters up
/// by `entityType` (matches `SyncEntityType.*` and `recordType`) when draining
/// the pending ledger and when processing pulled CKRecords.
protocol SyncRecordKind {
  /// Stable name shared across `pending_sync_changes.entity_type`,
  /// `CKRecord.recordType`, and the `SyncEntityType.*` constants.
  var entityType: String { get }

  /// The local table; its `updated_at` settles conflicts with the server copy.
  var tableName: String { get }

  /// Writes the local entity's fields into `record`, which carries the last known server version.
  /// Returns false when the local row is gone (caller should treat as a "delete").
  func encodeLocal(id: String, into record: CKRecord) throws -> Bool

  /// Applies a CKRecord pulled from CloudKit inside the caller's transaction. Must use the
  /// repository's `applyRemote*` paths so it doesn't re-enqueue.
  func applyPulled(_ record: CKRecord, in db: Database) throws

  /// Applies a CloudKit-side delete inside the caller's transaction. Must use `applyRemote*` paths.
  func applyPulledDelete(recordName: String, in db: Database) throws
}

extension SyncRecordKind {
  func localUpdatedAt(id: String, in db: Database) throws -> Date? {
    guard let raw = try String.fetchOne(
      db,
      sql: "SELECT updated_at FROM \(tableName) WHERE id = ?;",
      arguments: [id]
    ) else {
      return nil
    }
    return try CoreRepositoryCodec.decodeDate(raw)
  }
}

// MARK: - Tasks

struct TaskSyncRecordKind: SyncRecordKind {
  let repository: SyncAwareTaskRepository

  let entityType = SyncEntityType.task
  let tableName = "tasks"

  func encodeLocal(id: String, into record: CKRecord) throws -> Bool {
    guard let task = try repository.fetchByID(id) else { return false }
    try Self.encode(task, into: record)
    return true
  }

  func applyPulled(_ record: CKRecord, in db: Database) throws {
    let task = try Self.decode(record)
    try repository.applyRemoteUpsert(task, in: db)
  }

  func applyPulledDelete(recordName: String, in db: Database) throws {
    try repository.applyRemoteDelete(id: recordName, in: db)
  }

  // MARK: encode/decode

  static func encode(_ task: TaskEntity, into record: CKRecord) throws {
    record["title"] = task.title as CKRecordValue
    record["description"] = task.description as CKRecordValue?
    record["completed"] = (task.completed ? 1 : 0) as CKRecordValue
    record["completedAt"] = task.completedAt as CKRecordValue?
    record["priority"] = task.priority.rawValue as CKRecordValue
    record["dueDate"] = task.dueDate as CKRecordValue?
    record["projectId"] = task.projectId as CKRecordValue?
    record["userId"] = task.userId as CKRecordValue?
    record["createdAt"] = task.createdAt as CKRecordValue
    record["updatedAt"] = task.updatedAt as CKRecordValue
    record["tagsJSON"] = try CloudKitJSONCodec.encode(task.tags) as CKRecordValue
    record["subtasksJSON"] = try CloudKitJSONCodec.encode(task.subtasks) as CKRecordValue
    record["activityJSON"] = try CloudKitJSONCodec.encode(task.activity) as CKRecordValue
    record["recurringJSON"] = try task.recurring.map { try CloudKitJSONCodec.encode($0) as CKRecordValue }
  }

  static func decode(_ record: CKRecord) throws -> TaskEntity {
    let id = record.recordID.recordName
    let title: String = try requireField(record, "title")
    let createdAt: Date = try requireField(record, "createdAt")
    let updatedAt: Date = try requireField(record, "updatedAt")
    let priorityRaw: String = (record["priority"] as? String) ?? TaskPriority.medium.rawValue

    let tags: [String] = try (record["tagsJSON"] as? String).map { try CloudKitJSONCodec.decode($0) } ?? []
    let subtasks: [TaskSubtask] = try (record["subtasksJSON"] as? String).map { try CloudKitJSONCodec.decode($0) } ?? []
    let activity: [TaskActivityEntry] = try (record["activityJSON"] as? String).map { try CloudKitJSONCodec.decode($0) } ?? []
    let recurring: TaskRecurringPattern? = try (record["recurringJSON"] as? String)
      .map { try CloudKitJSONCodec.decode($0) as TaskRecurringPattern }

    return TaskEntity(
      id: id,
      title: title,
      description: record["description"] as? String,
      completed: (record["completed"] as? Int ?? 0) != 0,
      completedAt: record["completedAt"] as? Date,
      priority: TaskPriority(rawValue: priorityRaw) ?? .medium,
      dueDate: record["dueDate"] as? Date,
      projectId: record["projectId"] as? String,
      tags: tags,
      createdAt: createdAt,
      updatedAt: updatedAt,
      subtasks: subtasks,
      recurring: recurring,
      userId: record["userId"] as? String,
      activity: activity
    )
  }
}

// MARK: - Projects

struct ProjectSyncRecordKind: SyncRecordKind {
  let repository: SyncAwareProjectRepository

  let entityType = SyncEntityType.project
  let tableName = "projects"

  func encodeLocal(id: String, into record: CKRecord) throws -> Bool {
    guard let project = try repository.fetchByID(id) else { return false }
    try Self.encode(project, into: record)
    return true
  }

  func applyPulled(_ record: CKRecord, in db: Database) throws {
    let project = try Self.decode(record)
    try repository.applyRemoteUpsert(project, in: db)
  }

  func applyPulledDelete(recordName: String, in db: Database) throws {
    try repository.applyRemoteDelete(id: recordName, in: db)
  }

  static func encode(_ project: ProjectEntity, into record: CKRecord) throws {
    record["name"] = project.name as CKRecordValue
    record["description"] = project.description as CKRecordValue?
    record["color"] = project.color as CKRecordValue
    record["icon"] = project.icon as CKRecordValue?
    record["archived"] = (project.archived ? 1 : 0) as CKRecordValue
    record["userId"] = project.userId as CKRecordValue?
    record["createdAt"] = project.createdAt as CKRecordValue
    record["updatedAt"] = project.updatedAt as CKRecordValue
  }

  static func decode(_ record: CKRecord) throws -> ProjectEntity {
    let id = record.recordID.recordName
    let name: String = try requireField(record, "name")
    let color: String = (record["color"] as? String) ?? "#4A90E2"
    let createdAt: Date = try requireField(record, "createdAt")
    let updatedAt: Date = try requireField(record, "updatedAt")

    return ProjectEntity(
      id: id,
      name: name,
      description: record["description"] as? String,
      color: color,
      icon: record["icon"] as? String,
      createdAt: createdAt,
      updatedAt: updatedAt,
      archived: (record["archived"] as? Int ?? 0) != 0,
      userId: record["userId"] as? String
    )
  }
}

// MARK: - Journal entries

struct JournalEntrySyncRecordKind: SyncRecordKind {
  let repository: SyncAwareJournalRepository

  let entityType = SyncEntityType.journalEntry
  let tableName = "journal_entries"

  func encodeLocal(id: String, into record: CKRecord) throws -> Bool {
    guard let entry = try repository.fetchByID(id) else { return false }
    try Self.encode(entry, into: record)
    return true
  }

  func applyPulled(_ record: CKRecord, in db: Database) throws {
    let entry = try Self.decode(record)
    try repository.applyRemoteUpsert(entry, in: db)
  }

  func applyPulledDelete(recordName: String, in db: Database) throws {
    try repository.applyRemoteDelete(id: recordName, in: db)
  }

  static func encode(_ entry: JournalEntryEntity, into record: CKRecord) throws {
    record["title"] = entry.title as CKRecordValue?
    record["content"] = entry.content as CKRecordValue
    record["date"] = entry.date as CKRecordValue
    record["pinned"] = (entry.pinned ? 1 : 0) as CKRecordValue
    record["mood"] = entry.mood?.rawValue as CKRecordValue?
    record["userId"] = entry.userId as CKRecordValue?
    record["createdAt"] = entry.createdAt as CKRecordValue
    record["updatedAt"] = entry.updatedAt as CKRecordValue
    record["tagsJSON"] = try CloudKitJSONCodec.encode(entry.tags) as CKRecordValue
    record["attachmentsJSON"] = try CloudKitJSONCodec.encode(entry.attachments) as CKRecordValue
  }

  static func decode(_ record: CKRecord) throws -> JournalEntryEntity {
    let id = record.recordID.recordName
    let content: String = try requireField(record, "content")
    let date: Date = try requireField(record, "date")
    let createdAt: Date = try requireField(record, "createdAt")
    let updatedAt: Date = try requireField(record, "updatedAt")

    let tags: [String] = try (record["tagsJSON"] as? String).map { try CloudKitJSONCodec.decode($0) } ?? []
    let attachments: [JournalAttachmentEntity] = try (record["attachmentsJSON"] as? String)
      .map { try CloudKitJSONCodec.decode($0) } ?? []
    let mood: JournalMood? = (record["mood"] as? String).flatMap(JournalMood.init(rawValue:))

    return JournalEntryEntity(
      id: id,
      title: record["title"] as? String,
      content: content,
      date: date,
      tags: tags,
      createdAt: createdAt,
      updatedAt: updatedAt,
      pinned: (record["pinned"] as? Int ?? 0) != 0,
      mood: mood,
      attachments: attachments,
      userId: record["userId"] as? String
    )
  }
}

// MARK: - Goals

struct GoalSyncRecordKind: SyncRecordKind {
  let repository: SyncAwareGoalRepository

  let entityType = SyncEntityType.goal
  let tableName = "goals"

  func encodeLocal(id: String, into record: CKRecord) throws -> Bool {
    guard let goal = try repository.fetchByID(id) else { return false }
    try Self.encode(goal, into: record)
    return true
  }

  func applyPulled(_ record: CKRecord, in db: Database) throws {
    let goal = try Self.decode(record)
    try repository.applyRemoteUpsert(goal, in: db)
  }

  func applyPulledDelete(recordName: String, in db: Database) throws {
    try repository.applyRemoteDelete(id: recordName, in: db)
  }

  static func encode(_ goal: GoalEntity, into record: CKRecord) throws {
    record["title"] = goal.title as CKRecordValue
    record["description"] = goal.description as CKRecordValue?
    record["type"] = goal.type.rawValue as CKRecordValue
    record["status"] = goal.status.rawValue as CKRecordValue
    record["priority"] = goal.priority.rawValue as CKRecordValue
    record["userId"] = goal.userId as CKRecordValue?
    record["createdAt"] = goal.createdAt as CKRecordValue
    record["updatedAt"] = goal.updatedAt as CKRecordValue
    record["configJSON"] = try CloudKitJSONCodec.encode(goal.config) as CKRecordValue
    record["progressJSON"] = try CloudKitJSONCodec.encode(goal.progress) as CKRecordValue
    record["remindersJSON"] = try CloudKitJSONCodec.encode(goal.reminders) as CKRecordValue
  }

  static func decode(_ record: CKRecord) throws -> GoalEntity {
    let id = record.recordID.recordName
    let title: String = try requireField(record, "title")
    let createdAt: Date = try requireField(record, "createdAt")
    let updatedAt: Date = try requireField(record, "updatedAt")
    let typeRaw: String = (record["type"] as? String) ?? GoalType.weeklyTasks.rawValue
    let statusRaw: String = (record["status"] as? String) ?? GoalStatus.active.rawValue
    let priorityRaw: String = (record["priority"] as? String) ?? GoalPriority.medium.rawValue

    let defaultConfig = GoalConfig(
      targetCount: nil,
      projectId: nil,
      priority: nil,
      streakDays: nil,
      targetRate: nil,
      timeframe: .weekly
    )
    let defaultProgress = GoalProgress(
      current: 0,
      target: 1,
      percentage: 0,
      isCompleted: false,
      periodStart: createdAt,
      periodEnd: updatedAt
    )
    let config: GoalConfig = try (record["configJSON"] as? String)
      .map { try CloudKitJSONCodec.decode($0) } ?? defaultConfig
    let progress: GoalProgress = try (record["progressJSON"] as? String)
      .map { try CloudKitJSONCodec.decode($0) } ?? defaultProgress
    let reminders: [GoalReminder] = try (record["remindersJSON"] as? String)
      .map { try CloudKitJSONCodec.decode($0) } ?? []

    return GoalEntity(
      id: id,
      title: title,
      description: record["description"] as? String,
      type: GoalType(rawValue: typeRaw) ?? .weeklyTasks,
      config: config,
      progress: progress,
      status: GoalStatus(rawValue: statusRaw) ?? .active,
      priority: GoalPriority(rawValue: priorityRaw) ?? .medium,
      reminders: reminders,
      createdAt: createdAt,
      updatedAt: updatedAt,
      userId: record["userId"] as? String
    )
  }
}

// MARK: - Routines

struct RoutineSyncRecordKind: SyncRecordKind {
  let repository: SyncAwareRoutineRepository

  let entityType = SyncEntityType.routine
  let tableName = "routines"

  func encodeLocal(id: String, into record: CKRecord) throws -> Bool {
    guard let routine = try repository.fetchByID(id) else { return false }
    try Self.encode(routine, into: record)
    return true
  }

  func applyPulled(_ record: CKRecord, in db: Database) throws {
    try repository.applyRemoteUpsert(try Self.decode(record), in: db)
  }

  func applyPulledDelete(recordName: String, in db: Database) throws {
    try repository.applyRemoteDelete(id: recordName, in: db)
  }

  static func encode(_ routine: RoutineEntity, into record: CKRecord) throws {
    record["title"] = routine.title as CKRecordValue
    record["scheduleJSON"] = try CloudKitJSONCodec.encode(routine.schedule) as CKRecordValue
    record["timeOfDay"] = routine.timeOfDay.rawValue as CKRecordValue
    record["archived"] = (routine.archived ? 1 : 0) as CKRecordValue
    record["createdAt"] = routine.createdAt as CKRecordValue
    record["updatedAt"] = routine.updatedAt as CKRecordValue
    record["kind"] = (routine.kind == .standard ? nil : routine.kind.rawValue) as CKRecordValue?
    record["planJSON"] = try routine.plan.map { try WorkoutCodec.encode($0) } as CKRecordValue?
  }

  static func decode(_ record: CKRecord) throws -> RoutineEntity {
    RoutineEntity(
      id: record.recordID.recordName,
      title: try requireField(record, "title"),
      schedule: try (record["scheduleJSON"] as? String).map { try CloudKitJSONCodec.decode($0) } ?? .daily,
      timeOfDay: (record["timeOfDay"] as? String).flatMap(RoutineTimeOfDay.init(rawValue:)) ?? .anytime,
      archived: (record["archived"] as? Int ?? 0) != 0,
      createdAt: try requireField(record, "createdAt"),
      updatedAt: try requireField(record, "updatedAt"),
      kind: (record["kind"] as? String).flatMap(RoutineKind.init(rawValue:)) ?? .standard,
      plan: WorkoutCodec.decodePlan(record["planJSON"] as? String)
    )
  }
}

struct RoutineCheckSyncRecordKind: SyncRecordKind {
  let repository: SyncAwareRoutineCheckRepository

  let entityType = SyncEntityType.routineCheck
  let tableName = "routine_checks"

  func encodeLocal(id: String, into record: CKRecord) throws -> Bool {
    guard let check = try repository.fetchByID(id) else { return false }
    Self.encode(check, into: record)
    return true
  }

  func applyPulled(_ record: CKRecord, in db: Database) throws {
    try repository.applyRemoteUpsert(try Self.decode(record), in: db)
  }

  func applyPulledDelete(recordName: String, in db: Database) throws {
    try repository.applyRemoteDelete(id: recordName, in: db)
  }

  static func encode(_ check: RoutineCheckEntity, into record: CKRecord) {
    record["routineId"] = check.routineId as CKRecordValue
    record["day"] = check.day as CKRecordValue
    record["status"] = check.status.rawValue as CKRecordValue
    record["createdAt"] = check.createdAt as CKRecordValue
    record["updatedAt"] = check.updatedAt as CKRecordValue
  }

  static func decode(_ record: CKRecord) throws -> RoutineCheckEntity {
    RoutineCheckEntity(
      routineId: try requireField(record, "routineId"),
      day: try requireField(record, "day"),
      status: (record["status"] as? String).flatMap(RoutineCheckStatus.init(rawValue:)) ?? .done,
      createdAt: try requireField(record, "createdAt"),
      updatedAt: try requireField(record, "updatedAt")
    )
  }
}

// MARK: - Focus blocks

struct FocusBlockSyncRecordKind: SyncRecordKind {
  let repository: SyncAwareFocusBlockRepository

  let entityType = SyncEntityType.focusBlock
  let tableName = "focus_blocks"

  func encodeLocal(id: String, into record: CKRecord) throws -> Bool {
    guard let block = try repository.fetchByID(id) else { return false }
    try Self.encode(block, into: record)
    return true
  }

  func applyPulled(_ record: CKRecord, in db: Database) throws {
    try repository.applyRemoteUpsert(try Self.decode(record), in: db)
  }

  func applyPulledDelete(recordName: String, in db: Database) throws {
    try repository.applyRemoteDelete(id: recordName, in: db)
  }

  static func encode(_ block: FocusBlockEntity, into record: CKRecord) throws {
    record["title"] = block.title as CKRecordValue
    record["start"] = block.start as CKRecordValue
    record["end"] = block.end as CKRecordValue
    record["goalId"] = block.goalId as CKRecordValue?
    record["taskIdsJSON"] = try CloudKitJSONCodec.encode(block.taskIds) as CKRecordValue
    record["status"] = block.status.rawValue as CKRecordValue
    record["startedAt"] = block.startedAt as CKRecordValue?
    record["finishedAt"] = block.finishedAt as CKRecordValue?
    record["loggedMinutes"] = block.loggedMinutes as CKRecordValue
    record["pausedAt"] = block.pausedAt as CKRecordValue?
    record["pausedSeconds"] = block.pausedSeconds as CKRecordValue
    record["journalEntryId"] = block.journalEntryId as CKRecordValue?
    record["openEnded"] = (block.isOpenEnded ? 1 : 0) as CKRecordValue
    record["createdAt"] = block.createdAt as CKRecordValue
    record["updatedAt"] = block.updatedAt as CKRecordValue
  }

  static func decode(_ record: CKRecord) throws -> FocusBlockEntity {
    FocusBlockEntity(
      id: record.recordID.recordName,
      title: try requireField(record, "title"),
      start: try requireField(record, "start"),
      end: try requireField(record, "end"),
      goalId: record["goalId"] as? String,
      taskIds: try (record["taskIdsJSON"] as? String).map { try CloudKitJSONCodec.decode($0) } ?? [],
      status: (record["status"] as? String).flatMap(FocusBlockStatus.init(rawValue:)) ?? .planned,
      startedAt: record["startedAt"] as? Date,
      finishedAt: record["finishedAt"] as? Date,
      loggedMinutes: record["loggedMinutes"] as? Double ?? 0,
      createdAt: try requireField(record, "createdAt"),
      updatedAt: try requireField(record, "updatedAt"),
      pausedAt: record["pausedAt"] as? Date,
      pausedSeconds: record["pausedSeconds"] as? Double ?? 0,
      journalEntryId: record["journalEntryId"] as? String,
      isOpenEnded: (record["openEnded"] as? Int ?? 0) != 0
    )
  }
}

// MARK: - Weekly reviews

struct WeeklyReviewSyncRecordKind: SyncRecordKind {
  let repository: SyncAwareWeeklyReviewRepository

  let entityType = SyncEntityType.weeklyReview
  let tableName = "weekly_reviews"

  func encodeLocal(id: String, into record: CKRecord) throws -> Bool {
    guard let review = try repository.fetchByID(id) else { return false }
    try Self.encode(review, into: record)
    return true
  }

  func applyPulled(_ record: CKRecord, in db: Database) throws {
    try repository.applyRemoteUpsert(try Self.decode(record), in: db)
  }

  func applyPulledDelete(recordName: String, in db: Database) throws {
    try repository.applyRemoteDelete(id: recordName, in: db)
  }

  static func encode(_ review: WeeklyReviewEntity, into record: CKRecord) throws {
    record["weekKey"] = review.weekKey as CKRecordValue
    record["weekStart"] = review.weekStart as CKRecordValue
    record["completedAt"] = review.completedAt as CKRecordValue?
    record["payloadJSON"] = try WeeklyReviewCodec.encode(review.payload) as CKRecordValue
    record["createdAt"] = review.createdAt as CKRecordValue
    record["updatedAt"] = review.updatedAt as CKRecordValue
  }

  static func decode(_ record: CKRecord) throws -> WeeklyReviewEntity {
    var review = WeeklyReviewEntity(
      weekKey: try requireField(record, "weekKey"),
      weekStart: try requireField(record, "weekStart"),
      completedAt: record["completedAt"] as? Date,
      payload: WeeklyReviewCodec.decode(record["payloadJSON"] as? String),
      createdAt: try requireField(record, "createdAt"),
      updatedAt: try requireField(record, "updatedAt")
    )
    review.id = record.recordID.recordName
    return review
  }
}

// MARK: - Stand-ups

struct StandupSyncRecordKind: SyncRecordKind {
  let repository: SyncAwareStandupRepository

  let entityType = SyncEntityType.standup
  let tableName = "standups"

  func encodeLocal(id: String, into record: CKRecord) throws -> Bool {
    guard let standup = try repository.fetchByID(id) else { return false }
    try Self.encode(standup, into: record)
    return true
  }

  func applyPulled(_ record: CKRecord, in db: Database) throws {
    let standup = try Self.decode(record)
    try repository.applyRemoteUpsert(standup, in: db)
  }

  func applyPulledDelete(recordName: String, in db: Database) throws {
    try repository.applyRemoteDelete(id: recordName, in: db)
  }

  static func encode(_ standup: StandupEntity, into record: CKRecord) throws {
    record["generatedAt"] = standup.generatedAt as CKRecordValue
    record["windowStart"] = standup.windowStart as CKRecordValue
    record["windowEnd"] = standup.windowEnd as CKRecordValue
    record["spoken"] = standup.spoken as CKRecordValue
    record["paste"] = standup.paste as CKRecordValue
    record["foldedJSON"] = try CloudKitJSONCodec.encode(standup.folded) as CKRecordValue
    record["itemsJSON"] = try CloudKitJSONCodec.encode(standup.items) as CKRecordValue
    record["formatInstruction"] = standup.formatInstruction as CKRecordValue
    record["length"] = standup.length.rawValue as CKRecordValue
    record["writtenByModel"] = (standup.writtenByModel ? 1 : 0) as CKRecordValue
    record["provider"] = standup.provider.rawValue as CKRecordValue
    record["promptTokens"] = standup.promptTokens as CKRecordValue
    record["completionTokens"] = standup.completionTokens as CKRecordValue
    record["totalTokens"] = standup.totalTokens as CKRecordValue
    record["createdAt"] = standup.createdAt as CKRecordValue
    record["updatedAt"] = standup.updatedAt as CKRecordValue
  }

  static func decode(_ record: CKRecord) throws -> StandupEntity {
    let id = record.recordID.recordName
    let generatedAt: Date = try requireField(record, "generatedAt")
    let windowStart: Date = try requireField(record, "windowStart")
    let windowEnd: Date = try requireField(record, "windowEnd")
    let spoken: String = try requireField(record, "spoken")
    let createdAt: Date = try requireField(record, "createdAt")
    let updatedAt: Date = try requireField(record, "updatedAt")
    let providerRaw: String = (record["provider"] as? String) ?? AIProvider.local.rawValue
    let lengthRaw: String = (record["length"] as? String) ?? StandupLength.standard.rawValue

    return StandupEntity(
      id: id,
      generatedAt: generatedAt,
      windowStart: windowStart,
      windowEnd: windowEnd,
      spoken: spoken,
      paste: (record["paste"] as? String) ?? spoken,
      folded: try (record["foldedJSON"] as? String).map { try CloudKitJSONCodec.decode($0) as [String] } ?? [],
      items: try (record["itemsJSON"] as? String).map { try CloudKitJSONCodec.decode($0) as [StandupItem] } ?? [],
      formatInstruction: (record["formatInstruction"] as? String) ?? "",
      length: StandupLength(rawValue: lengthRaw) ?? .standard,
      writtenByModel: (record["writtenByModel"] as? Int ?? 0) == 1,
      provider: AIProvider(rawValue: providerRaw) ?? .local,
      promptTokens: record["promptTokens"] as? Int ?? 0,
      completionTokens: record["completionTokens"] as? Int ?? 0,
      totalTokens: record["totalTokens"] as? Int ?? 0,
      createdAt: createdAt,
      updatedAt: updatedAt
    )
  }
}

// MARK: - Helpers

private func requireField<T>(_ record: CKRecord, _ field: String) throws -> T {
  guard let value = record[field] as? T else {
    throw CloudKitMappingError.missingField(field, recordType: record.recordType)
  }
  return value
}

enum CloudKitJSONCodec {
  static func encode<T: Encodable>(_ value: T) throws -> String {
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    let data = try encoder.encode(value)
    guard let string = String(data: data, encoding: .utf8) else {
      throw CloudKitMappingError.decodingFailure("non-utf8 JSON")
    }
    return string
  }

  static func decode<T: Decodable>(_ string: String) throws -> T {
    guard let data = string.data(using: .utf8) else {
      throw CloudKitMappingError.decodingFailure("non-utf8 JSON")
    }
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    return try decoder.decode(T.self, from: data)
  }
}
