import CloudKit
import Foundation
import GRDB

// MARK: - Plan (stored on the routine)

/// A workout routine's named sessions, in the person's order. Kept as one JSON block on the routine.
public struct WorkoutPlan: Codable, Equatable, Sendable {
  public var sessions: [WorkoutSession]
  /// Off stops copying Apple Watch numbers into synced workouts.
  public var syncWatchNumbers: Bool

  public init(sessions: [WorkoutSession] = [], syncWatchNumbers: Bool = true) {
    self.sessions = sessions
    self.syncWatchNumbers = syncWatchNumbers
  }

  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    sessions = try c.decodeIfPresent([WorkoutSession].self, forKey: .sessions) ?? []
    syncWatchNumbers = try c.decodeIfPresent(Bool.self, forKey: .syncWatchNumbers) ?? true
  }

  public func session(id: String?) -> WorkoutSession? {
    guard let id else { return nil }
    return sessions.first { $0.id == id }
  }
}

public struct WorkoutSession: Codable, Equatable, Identifiable, Sendable {
  public var id: String
  public var name: String
  public var exercises: [PlannedExercise]

  public init(id: String = UUID().uuidString, name: String, exercises: [PlannedExercise] = []) {
    self.id = id
    self.name = name
    self.exercises = exercises
  }

  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
    name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
    exercises = try c.decodeIfPresent([PlannedExercise].self, forKey: .exercises) ?? []
  }
}

public struct PlannedExercise: Codable, Equatable, Identifiable, Sendable {
  public static let defaultWeightStep = 2.5

  public var id: String
  /// The bundled library entry; nil for one added by name.
  public var libraryId: String?
  public var name: String
  public var sets: Int
  public var reps: Int
  public var weightStep: Double
  /// The weight to lift, one for all sets; nil goes by last time.
  public var weight: Double?

  public init(id: String = UUID().uuidString, libraryId: String?, name: String, sets: Int = 3, reps: Int = 10, weightStep: Double = PlannedExercise.defaultWeightStep, weight: Double? = nil) {
    self.id = id
    self.libraryId = libraryId
    self.name = name
    self.sets = sets
    self.reps = reps
    self.weightStep = weightStep
    self.weight = weight
  }

  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
    libraryId = try c.decodeIfPresent(String.self, forKey: .libraryId)
    name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
    sets = try c.decodeIfPresent(Int.self, forKey: .sets) ?? 3
    reps = try c.decodeIfPresent(Int.self, forKey: .reps) ?? 10
    weightStep = try c.decodeIfPresent(Double.self, forKey: .weightStep) ?? Self.defaultWeightStep
    weight = try c.decodeIfPresent(Double.self, forKey: .weight)
  }

  /// Library exercises match by id, your own by name.
  public func isSameExercise(libraryId other: String?, name otherName: String) -> Bool {
    WorkoutExerciseKey(libraryId: libraryId, name: name) == WorkoutExerciseKey(libraryId: other, name: otherName)
  }
}

/// How an exercise is recognised across sessions and days.
public struct WorkoutExerciseKey: Hashable, Sendable {
  public let value: String

  public init(libraryId: String?, name: String) {
    if let libraryId, !libraryId.isEmpty {
      value = "lib:\(libraryId)"
    } else {
      value = "name:\(name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())"
    }
  }
}

// MARK: - Workout (one per routine per day)

/// What was done at the gym on one routine day. The id comes from the routine and the day, like
/// the daily tick, so two devices logging the same day write the same record.
struct WorkoutEntity: Identifiable, Equatable {
  var id: String
  var routineId: String
  /// `yyyy-MM-dd` routine day (3 AM rollover).
  var day: String
  var sessionId: String?
  /// The session's name as it was that day.
  var sessionName: String?
  var startedAt: Date?
  var endedAt: Date?
  var note: String
  var log: WorkoutLog
  var createdAt: Date
  var updatedAt: Date

  /// Prefixed so it never shares a CloudKit record name with the day's tick.
  static func id(routineId: String, day: String) -> String {
    "workout-\(routineId):\(day)"
  }

  init(
    routineId: String,
    day: String,
    sessionId: String? = nil,
    sessionName: String? = nil,
    startedAt: Date? = nil,
    endedAt: Date? = nil,
    note: String = "",
    log: WorkoutLog = WorkoutLog(),
    createdAt: Date,
    updatedAt: Date
  ) {
    self.id = Self.id(routineId: routineId, day: day)
    self.routineId = routineId
    self.day = day
    self.sessionId = sessionId
    self.sessionName = sessionName
    self.startedAt = startedAt
    self.endedAt = endedAt
    self.note = note
    self.log = log
    self.createdAt = createdAt
    self.updatedAt = updatedAt
  }

  var loggedSetCount: Int { log.exercises.reduce(0) { $0 + $1.sets.count } }
  var plannedSetCount: Int { log.exercises.reduce(0) { $0 + max($1.targetSets, $1.sets.count) } }
  var hasSets: Bool { loggedSetCount > 0 }
  var isFinished: Bool { endedAt != nil }
}

struct WorkoutLog: Codable, Equatable {
  var exercises: [LoggedExercise]
  /// Numbers read from the Apple Watch workout that overlaps this one.
  var watch: WatchWorkoutNumbers?

  init(exercises: [LoggedExercise] = [], watch: WatchWorkoutNumbers? = nil) {
    self.exercises = exercises
    self.watch = watch
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    exercises = try c.decodeIfPresent([LoggedExercise].self, forKey: .exercises) ?? []
    watch = try? c.decodeIfPresent(WatchWorkoutNumbers.self, forKey: .watch)
  }
}

struct LoggedExercise: Codable, Equatable, Identifiable {
  var id: String
  var libraryId: String?
  var name: String
  var targetSets: Int
  var targetReps: Int
  /// The planned weight as it was that day.
  var targetWeight: Double?
  var sets: [LoggedSet]
  /// The session exercise this one came from or stands in for; nil when added mid-workout.
  var plannedId: String?
  /// Set when it replaced a session exercise for today.
  var swappedFromName: String?

  init(
    id: String = UUID().uuidString,
    libraryId: String?,
    name: String,
    targetSets: Int,
    targetReps: Int,
    targetWeight: Double? = nil,
    sets: [LoggedSet] = [],
    plannedId: String? = nil,
    swappedFromName: String? = nil
  ) {
    self.id = id
    self.libraryId = libraryId
    self.name = name
    self.targetSets = targetSets
    self.targetReps = targetReps
    self.targetWeight = targetWeight
    self.sets = sets
    self.plannedId = plannedId
    self.swappedFromName = swappedFromName
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
    libraryId = try c.decodeIfPresent(String.self, forKey: .libraryId)
    name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
    targetSets = try c.decodeIfPresent(Int.self, forKey: .targetSets) ?? 3
    targetReps = try c.decodeIfPresent(Int.self, forKey: .targetReps) ?? 10
    targetWeight = try c.decodeIfPresent(Double.self, forKey: .targetWeight)
    sets = try c.decodeIfPresent([LoggedSet].self, forKey: .sets) ?? []
    plannedId = try c.decodeIfPresent(String.self, forKey: .plannedId)
    swappedFromName = try c.decodeIfPresent(String.self, forKey: .swappedFromName)
  }

  var key: WorkoutExerciseKey { WorkoutExerciseKey(libraryId: libraryId, name: name) }
  var isComplete: Bool { sets.count >= targetSets }
  var heaviestSet: LoggedSet? {
    sets.max { ($0.weight, $0.reps) < ($1.weight, $1.reps) }
  }
}

/// One set, in kilograms.
struct LoggedSet: Codable, Equatable {
  var weight: Double
  var reps: Int
}

/// What HealthKit measured. Rides inside the workout's JSON so it adds no CloudKit fields.
struct WatchWorkoutNumbers: Codable, Equatable {
  var workoutUUID: String
  /// `HKWorkoutActivityType` raw value.
  var activityType: UInt
  var start: Date
  var end: Date
  var averageHeartRate: Double?
  var peakHeartRate: Double?
  var activeCalories: Double?
  var trace: WatchHeartTrace?
  /// Apple's zones for this workout, easiest first (iOS 27 and later).
  var zones: [WatchHeartZone]?
  /// How far the heart rate fell in the minute after stopping.
  var recovery: Int?

  var minutes: Int { max(Int((end.timeIntervalSince(start) / 60).rounded()), 0) }
}

/// Heart rate through a workout: one average per step from its start, nil where the Watch read nothing.
struct WatchHeartTrace: Codable, Equatable {
  var stepSeconds: Int
  var bpm: [Int?]

  var readCount: Int { bpm.reduce(0) { $1 == nil ? $0 : $0 + 1 } }
}

struct WatchHeartZone: Codable, Equatable {
  var lower: Int?
  var upper: Int?
  var seconds: Int
}

// MARK: - Codec

enum WorkoutCodec {
  private static let encoder: JSONEncoder = {
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    encoder.outputFormatting = [.sortedKeys]
    return encoder
  }()

  private static let decoder: JSONDecoder = {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    return decoder
  }()

  static func encode<T: Encodable>(_ value: T) throws -> String {
    String(decoding: try encoder.encode(value), as: UTF8.self)
  }

  static func decodeLog(_ json: String?) -> WorkoutLog {
    guard let json, let data = json.data(using: .utf8), !data.isEmpty else { return WorkoutLog() }
    do {
      return try decoder.decode(WorkoutLog.self, from: data)
    } catch {
      AppLogger.error("Workout log unreadable: \(error.localizedDescription)")
      return WorkoutLog()
    }
  }

  static func decodePlan(_ json: String?) -> WorkoutPlan? {
    guard let json, let data = json.data(using: .utf8), !data.isEmpty else { return nil }
    do {
      return try decoder.decode(WorkoutPlan.self, from: data)
    } catch {
      AppLogger.error("Workout plan unreadable: \(error.localizedDescription)")
      return nil
    }
  }
}

// MARK: - Storage

protocol WorkoutRepository {
  func fetchAll() throws -> [WorkoutEntity]
  func fetchByID(_ id: String) throws -> WorkoutEntity?
  func save(_ workout: WorkoutEntity) throws
  func delete(id: String) throws
}

final class GRDBWorkoutRepository: WorkoutRepository {
  let dbQueue: DatabaseQueue

  init(dbQueue: DatabaseQueue) {
    self.dbQueue = dbQueue
  }

  func fetchAll() throws -> [WorkoutEntity] {
    try dbQueue.read { db in
      try Row.fetchAll(db, sql: "SELECT * FROM workouts ORDER BY day DESC;").map(Self.makeWorkout(from:))
    }
  }

  func fetchByID(_ id: String) throws -> WorkoutEntity? {
    try dbQueue.read { db in
      try Row.fetchOne(db, sql: "SELECT * FROM workouts WHERE id = ?;", arguments: [id]).map(Self.makeWorkout(from:))
    }
  }

  func save(_ workout: WorkoutEntity) throws {
    try dbQueue.write { db in
      try save(workout, in: db)
    }
  }

  func save(_ workout: WorkoutEntity, in db: Database) throws {
    try db.execute(
      sql: """
      INSERT INTO workouts (id, routine_id, day, session_id, session_name, started_at, ended_at, note, payload_json, created_at, updated_at)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
      ON CONFLICT(id) DO UPDATE SET
        session_id = excluded.session_id,
        session_name = excluded.session_name,
        started_at = excluded.started_at,
        ended_at = excluded.ended_at,
        note = excluded.note,
        payload_json = excluded.payload_json,
        updated_at = excluded.updated_at;
      """,
      arguments: [
        workout.id,
        workout.routineId,
        workout.day,
        workout.sessionId,
        workout.sessionName,
        workout.startedAt.map(CoreRepositoryCodec.encodeDate),
        workout.endedAt.map(CoreRepositoryCodec.encodeDate),
        workout.note,
        try WorkoutCodec.encode(workout.log),
        CoreRepositoryCodec.encodeDate(workout.createdAt),
        CoreRepositoryCodec.encodeDate(workout.updatedAt),
      ]
    )
  }

  func delete(id: String) throws {
    try dbQueue.write { db in
      try delete(id: id, in: db)
    }
  }

  func delete(id: String, in db: Database) throws {
    try db.execute(sql: "DELETE FROM workouts WHERE id = ?;", arguments: [id])
  }

  private static func makeWorkout(from row: Row) throws -> WorkoutEntity {
    let startedAt: String? = row["started_at"]
    let endedAt: String? = row["ended_at"]
    var workout = WorkoutEntity(
      routineId: row["routine_id"],
      day: row["day"],
      sessionId: row["session_id"],
      sessionName: row["session_name"],
      startedAt: try startedAt.map { try CoreRepositoryCodec.decodeDate($0) },
      endedAt: try endedAt.map { try CoreRepositoryCodec.decodeDate($0) },
      note: row["note"] ?? "",
      log: WorkoutCodec.decodeLog(row["payload_json"]),
      createdAt: try CoreRepositoryCodec.decodeDate(row["created_at"]),
      updatedAt: try CoreRepositoryCodec.decodeDate(row["updated_at"])
    )
    workout.id = row["id"]
    return workout
  }
}

final class SyncAwareWorkoutRepository: WorkoutRepository {
  private let underlying: GRDBWorkoutRepository
  private let pendingStore: PendingSyncChangeStore

  init(underlying: GRDBWorkoutRepository, pendingStore: PendingSyncChangeStore) {
    self.underlying = underlying
    self.pendingStore = pendingStore
  }

  func fetchAll() throws -> [WorkoutEntity] {
    try underlying.fetchAll()
  }

  func fetchByID(_ id: String) throws -> WorkoutEntity? {
    try underlying.fetchByID(id)
  }

  func save(_ workout: WorkoutEntity) throws {
    try underlying.dbQueue.write { db in
      try underlying.save(workout, in: db)
      try pendingStore.enqueue(entityType: SyncEntityType.workout, entityId: workout.id, operation: .upsert, in: db)
    }
  }

  func delete(id: String) throws {
    try underlying.dbQueue.write { db in
      try underlying.delete(id: id, in: db)
      try pendingStore.enqueue(entityType: SyncEntityType.workout, entityId: id, operation: .delete, in: db)
    }
  }

  /// Removes a routine's workouts along with it, queueing each deletion for sync.
  func deleteAll(routineId: String) throws {
    try underlying.dbQueue.write { db in
      let ids = try String.fetchAll(db, sql: "SELECT id FROM workouts WHERE routine_id = ?;", arguments: [routineId])
      for id in ids {
        try underlying.delete(id: id, in: db)
        try pendingStore.enqueue(entityType: SyncEntityType.workout, entityId: id, operation: .delete, in: db)
      }
    }
  }

  func applyRemoteUpsert(_ workout: WorkoutEntity, in db: Database) throws {
    try underlying.save(workout, in: db)
  }

  func applyRemoteDelete(id: String, in db: Database) throws {
    try underlying.delete(id: id, in: db)
  }
}

// MARK: - iCloud

struct WorkoutSyncRecordKind: SyncRecordKind {
  let repository: SyncAwareWorkoutRepository

  let entityType = SyncEntityType.workout
  let tableName = "workouts"

  func encodeLocal(id: String, into record: CKRecord) throws -> Bool {
    guard let workout = try repository.fetchByID(id) else { return false }
    try Self.encode(workout, into: record)
    return true
  }

  func applyPulled(_ record: CKRecord, in db: Database) throws {
    try repository.applyRemoteUpsert(try Self.decode(record), in: db)
  }

  func applyPulledDelete(recordName: String, in db: Database) throws {
    try repository.applyRemoteDelete(id: recordName, in: db)
  }

  static func encode(_ workout: WorkoutEntity, into record: CKRecord) throws {
    record["routineId"] = workout.routineId as CKRecordValue
    record["day"] = workout.day as CKRecordValue
    record["sessionId"] = workout.sessionId as CKRecordValue?
    record["sessionName"] = workout.sessionName as CKRecordValue?
    record["startedAt"] = workout.startedAt as CKRecordValue?
    record["endedAt"] = workout.endedAt as CKRecordValue?
    record["note"] = workout.note as CKRecordValue
    record["payloadJSON"] = try WorkoutCodec.encode(workout.log) as CKRecordValue
    record["createdAt"] = workout.createdAt as CKRecordValue
    record["updatedAt"] = workout.updatedAt as CKRecordValue
  }

  static func decode(_ record: CKRecord) throws -> WorkoutEntity {
    var workout = WorkoutEntity(
      routineId: try workoutField(record, "routineId"),
      day: try workoutField(record, "day"),
      sessionId: record["sessionId"] as? String,
      sessionName: record["sessionName"] as? String,
      startedAt: record["startedAt"] as? Date,
      endedAt: record["endedAt"] as? Date,
      note: record["note"] as? String ?? "",
      log: WorkoutCodec.decodeLog(record["payloadJSON"] as? String),
      createdAt: try workoutField(record, "createdAt"),
      updatedAt: try workoutField(record, "updatedAt")
    )
    workout.id = record.recordID.recordName
    return workout
  }
}

private func workoutField<T>(_ record: CKRecord, _ field: String) throws -> T {
  guard let value = record[field] as? T else {
    throw CloudKitMappingError.missingField(field, recordType: record.recordType)
  }
  return value
}
