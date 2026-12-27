import CloudKit
import Foundation
import GRDB
import XCTest
@testable import SerenityMac

final class WorkoutModelTests: XCTestCase {
  private let now = Date(timeIntervalSince1970: 1_800_000_000)

  private func gym(plan: WorkoutPlan? = nil) -> RoutineEntity {
    RoutineEntity(id: "gym", title: "Gym", schedule: .timesPerWeek(4), timeOfDay: .evening, archived: false, createdAt: now, updatedAt: now, kind: .workout, plan: plan)
  }

  private func push() -> WorkoutSession {
    WorkoutSession(id: "push", name: "Push", exercises: [
      PlannedExercise(id: "p1", libraryId: "0042", name: "Bench press", sets: 3, reps: 8),
      PlannedExercise(id: "p2", libraryId: nil, name: "Hammer incline press", sets: 3, reps: 10, weightStep: 5),
    ])
  }

  func testWorkoutIdComesFromRoutineAndDay() {
    let first = WorkoutEntity(routineId: "gym", day: "2026-11-29", createdAt: now, updatedAt: now)
    let second = WorkoutEntity(routineId: "gym", day: "2026-11-29", sessionId: "push", createdAt: now.addingTimeInterval(60), updatedAt: now)
    XCTAssertEqual(first.id, second.id)
    XCTAssertEqual(first.id, "workout-gym:2026-11-29")
    XCTAssertNotEqual(first.id, RoutineCheckEntity.id(routineId: "gym", day: "2026-11-29"), "never shares a CloudKit record name with the tick")
  }

  func testPlanEncodesAndDecodesWithDefaultsForMissingFields() throws {
    let plan = WorkoutPlan(sessions: [push()], syncWatchNumbers: false)
    let json = try WorkoutCodec.encode(plan)
    XCTAssertEqual(WorkoutCodec.decodePlan(json), plan)

    let sparse = WorkoutCodec.decodePlan(#"{"sessions":[{"id":"s","name":"Legs","exercises":[{"name":"Squat"}]}],"futureField":1}"#)
    XCTAssertEqual(sparse?.syncWatchNumbers, true)
    XCTAssertEqual(sparse?.sessions.first?.exercises.first?.sets, 3)
    XCTAssertEqual(sparse?.sessions.first?.exercises.first?.weightStep, 2.5)
    XCTAssertNil(WorkoutCodec.decodePlan(nil))
    XCTAssertNil(WorkoutCodec.decodePlan("not json"))
  }

  func testRoutineWithPlanAndWorkoutRoundTripThroughStorageAndSyncLedger() async throws {
    let repositories = try await makeRepositorySet()
    let routine = gym(plan: WorkoutPlan(sessions: [push()]))
    try repositories.routines.save(routine)
    XCTAssertEqual(try repositories.routines.fetchByID("gym"), routine)

    var workout = WorkoutEntity(routineId: "gym", day: "2026-11-29", sessionId: "push", sessionName: "Push", startedAt: now, note: "felt strong", createdAt: now, updatedAt: now)
    workout.log.exercises = [LoggedExercise(id: "e1", libraryId: "0042", name: "Bench press", targetSets: 3, targetReps: 8, sets: [LoggedSet(weight: 62.5, reps: 8)], plannedId: "p1")]
    workout.log.watch = WatchWorkoutNumbers(workoutUUID: "hk-1", activityType: 50, start: now, end: now.addingTimeInterval(3120), averageHeartRate: 118, peakHeartRate: 149, activeCalories: 310, trace: WatchHeartTrace(stepSeconds: 26, bpm: [98, nil, 121]), zones: [WatchHeartZone(lower: 118, upper: nil, seconds: 600)], recovery: 24)
    try repositories.workouts.save(workout)
    XCTAssertEqual(try repositories.workouts.fetchByID(workout.id), workout)

    var again = workout
    again.log.exercises[0].sets.append(LoggedSet(weight: 62.5, reps: 8))
    try repositories.workouts.save(again)
    XCTAssertEqual(try repositories.workouts.fetchAll().count, 1, "same routine and day writes the same row")

    let queued = try repositories.pendingSyncChanges.fetchPending(limit: 10).map(\.entityType)
    XCTAssertTrue(queued.contains(SyncEntityType.workout))

    try repositories.workouts.deleteAll(routineId: "gym")
    XCTAssertTrue(try repositories.workouts.fetchAll().isEmpty)
  }

  func testWorkoutAndRoutineFieldsRoundTripThroughCloudKit() throws {
    var workout = WorkoutEntity(routineId: "gym", day: "2026-11-29", sessionId: "push", sessionName: "Push", startedAt: now, endedAt: now.addingTimeInterval(2700), createdAt: now, updatedAt: now)
    workout.log.exercises = [LoggedExercise(id: "e1", libraryId: nil, name: "Hammer incline press", targetSets: 3, targetReps: 10, sets: [LoggedSet(weight: 40, reps: 10)])]
    let record = CKRecord(recordType: SyncEntityType.workout, recordID: CKRecord.ID(recordName: workout.id, zoneID: SerenityCloudKit.zoneID))
    try WorkoutSyncRecordKind.encode(workout, into: record)
    XCTAssertEqual(try WorkoutSyncRecordKind.decode(record), workout)

    let routine = gym(plan: WorkoutPlan(sessions: [push()]))
    let routineRecord = CKRecord(recordType: SyncEntityType.routine, recordID: CKRecord.ID(recordName: routine.id, zoneID: SerenityCloudKit.zoneID))
    try RoutineSyncRecordKind.encode(routine, into: routineRecord)
    XCTAssertEqual(try RoutineSyncRecordKind.decode(routineRecord), routine)

    let plainRecord = CKRecord(recordType: SyncEntityType.routine, recordID: CKRecord.ID(recordName: "walk", zoneID: SerenityCloudKit.zoneID))
    let walk = RoutineEntity(id: "walk", title: "Walk", schedule: .daily, timeOfDay: .evening, archived: false, createdAt: now, updatedAt: now)
    try RoutineSyncRecordKind.encode(walk, into: plainRecord)
    XCTAssertNil(plainRecord["kind"], "plain routines add no new fields")
    XCTAssertNil(plainRecord["planJSON"])
    XCTAssertEqual(try RoutineSyncRecordKind.decode(plainRecord), walk)
  }

  func testMigrationKeepsExistingRoutinesAsStandard() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("serenity-workout-migration-\(UUID().uuidString)").appendingPathComponent("serenity.sqlite3")
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let runner = DatabaseMigrationRunner()
    // Bring a database up to the step before workouts, then add a routine the old way.
    let dbQueue = try DatabaseQueue(path: url.path)
    var migrator = DatabaseMigrator()
    for migration in DatabaseMigrationRunner.migrations where migration.identifier < "20261129_023_workouts" {
      migrator.registerMigration(migration.identifier) { db in
        for statement in migration.statements { try db.execute(sql: statement) }
      }
    }
    try migrator.migrate(dbQueue)
    try await dbQueue.write { db in
      try db.execute(sql: "INSERT INTO routines (id, title, schedule_json, time_of_day, archived, created_at, updated_at) VALUES ('old', 'Vitamins', '{\"daily\":{}}', 'morning', 0, '2026-11-01T08:00:00.000Z', '2026-11-01T08:00:00.000Z');")
    }
    try dbQueue.close()

    let summary = try await runner.bootstrapDatabase(at: url)
    XCTAssertEqual(summary.appliedMigrations, ["20261129_023_workouts"])
    let repositories = try GRDBCoreRepositorySet.make(databasePath: url.path)
    let routine = try XCTUnwrap(try repositories.routines.fetchByID("old"))
    XCTAssertEqual(routine.kind, .standard)
    XCTAssertNil(routine.plan)
    XCTAssertTrue(try repositories.workouts.fetchAll().isEmpty)
  }

  private func makeRepositorySet() async throws -> GRDBCoreRepositorySet {
    let databaseURL = FileManager.default.temporaryDirectory
      .appendingPathComponent("serenity-workout-tests")
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
      .appendingPathComponent("serenity.sqlite3")
    _ = try await DatabaseMigrationRunner().bootstrapDatabase(at: databaseURL)
    return try GRDBCoreRepositorySet.make(databasePath: databaseURL.path)
  }
}

final class WorkoutLogicTests: XCTestCase {
  private let now = Date(timeIntervalSince1970: 1_800_000_000)

  private func workout(_ day: String, session: String? = "push", _ exercises: [LoggedExercise]) -> WorkoutEntity {
    WorkoutEntity(routineId: "gym", day: day, sessionId: session, sessionName: session?.capitalized, log: WorkoutLog(exercises: exercises), createdAt: now, updatedAt: now)
  }

  private func bench(_ sets: [(Double, Int)], planned: String? = "p1") -> LoggedExercise {
    LoggedExercise(libraryId: "0042", name: "Bench press", targetSets: 3, targetReps: 8, sets: sets.map { LoggedSet(weight: $0.0, reps: $0.1) }, plannedId: planned)
  }

  func testDraftPrefillsFromLastTimeBySetPosition() {
    let history = [
      workout("2026-11-20", [bench([(57.5, 8), (57.5, 8), (57.5, 8)])]),
      workout("2026-11-25", [bench([(60, 8), (60, 8), (60, 6)])]),
    ]
    var today = bench([])
    XCTAssertEqual(WorkoutLogic.draft(for: today, day: "2026-11-29", history: history), LoggedSet(weight: 60, reps: 8))
    today.sets = [LoggedSet(weight: 60, reps: 8), LoggedSet(weight: 60, reps: 8)]
    XCTAssertEqual(WorkoutLogic.draft(for: today, day: "2026-11-29", history: history), LoggedSet(weight: 60, reps: 6))
    today.sets.append(LoggedSet(weight: 62.5, reps: 5))
    XCTAssertEqual(WorkoutLogic.draft(for: today, day: "2026-11-29", history: history), LoggedSet(weight: 62.5, reps: 5), "an extra set repeats today's last")
  }

  func testDraftIgnoresTodayAndLaterAndFallsBackToTarget() {
    let history = [workout("2026-11-29", [bench([(70, 8)])]), workout("2026-12-01", [bench([(80, 8)])])]
    XCTAssertEqual(WorkoutLogic.draft(for: bench([]), day: "2026-11-29", history: history), LoggedSet(weight: 0, reps: 8))
  }

  func testOwnExercisesMatchByNameAcrossCase() {
    let own = LoggedExercise(libraryId: nil, name: "Hammer Incline Press", targetSets: 3, targetReps: 10, sets: [LoggedSet(weight: 40, reps: 10)])
    let history = [workout("2026-11-20", [own])]
    let today = LoggedExercise(libraryId: nil, name: "hammer incline press ", targetSets: 3, targetReps: 10)
    XCTAssertEqual(WorkoutLogic.draft(for: today, day: "2026-11-29", history: history), LoggedSet(weight: 40, reps: 10))
  }

  func testLogAllSameAsLastCopiesSetsPerExercise() {
    let last = workout("2026-11-25", [bench([(60, 8), (60, 8), (60, 6)])])
    let today = workout("2026-11-29", [bench([]), LoggedExercise(libraryId: "0018", name: "Lateral raise", targetSets: 3, targetReps: 12)])
    let filled = WorkoutLogic.logAllSameAsLast(today, last: last)
    XCTAssertEqual(filled.log.exercises[0].sets.count, 3)
    XCTAssertTrue(filled.log.exercises[1].sets.isEmpty)
    XCTAssertEqual(WorkoutLogic.lastOfSession("push", routineId: "gym", before: "2026-11-29", in: [last, today]), last)
  }

  func testChangesAgainstSessionAndUpdatingIt() {
    let session = WorkoutSession(id: "push", name: "Push", exercises: [
      PlannedExercise(id: "p1", libraryId: "0042", name: "Bench press", sets: 3, reps: 8),
      PlannedExercise(id: "p2", libraryId: "0018", name: "Lateral raise", sets: 3, reps: 12),
      PlannedExercise(id: "p3", libraryId: "0170", name: "Triceps pushdown", sets: 3, reps: 10),
    ])
    let today = workout("2026-11-29", [
      bench([(60, 8)]),
      LoggedExercise(libraryId: "0017", name: "Cable lateral raise", targetSets: 3, targetReps: 12, plannedId: "p2", swappedFromName: "Lateral raise"),
      LoggedExercise(libraryId: nil, name: "Dips", targetSets: 2, targetReps: 12),
    ])
    XCTAssertEqual(WorkoutLogic.changes(in: today, against: session), [
      .swapped(from: "Lateral raise", to: "Cable lateral raise"),
      .removed("Triceps pushdown"),
      .added("Dips"),
    ])
    let updated = WorkoutLogic.session(session, updatedFrom: today)
    XCTAssertEqual(updated.exercises.map(\.name), ["Bench press", "Cable lateral raise", "Dips"])
    XCTAssertEqual(updated.exercises[1].id, "p2")
    XCTAssertEqual(updated.exercises[2].sets, 2)
    XCTAssertEqual(WorkoutLogic.changes(in: workout("2026-11-29", session.exercises.map(WorkoutLogic.loggedExercise(from:))), against: session), [])
  }

  func testProgressAgainstLastTime() {
    let history = [workout("2026-11-25", [bench([(60, 8), (60, 8), (60, 6)])])]
    XCTAssertEqual(WorkoutLogic.progress(of: bench([(62.5, 8)]), day: "2026-11-29", history: history), .heavier(2.5))
    XCTAssertEqual(WorkoutLogic.progress(of: bench([(60, 8), (60, 8), (60, 8)]), day: "2026-11-29", history: history), .moreReps(2))
    XCTAssertEqual(WorkoutLogic.progress(of: bench([(60, 8), (60, 8), (60, 6)]), day: "2026-11-29", history: history), .same)
    XCTAssertEqual(WorkoutLogic.progress(of: bench([(60, 8)]), day: "2026-11-20", history: history), .first)
    XCTAssertEqual(WorkoutFormat.progress(.heavier(2.5)), "up 2.5 kg")
  }

  func testFormatting() {
    XCTAssertEqual(WorkoutFormat.sets([LoggedSet(weight: 62.5, reps: 8), LoggedSet(weight: 62.5, reps: 8), LoggedSet(weight: 62.5, reps: 6)]), "62.5 kg × 8, 8, 6")
    XCTAssertEqual(WorkoutFormat.sets([LoggedSet(weight: 0, reps: 10)]), "10 reps")
    XCTAssertEqual(WorkoutFormat.weight(40), "40")
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    XCTAssertEqual(WorkoutFormat.day("2026-11-28", today: "2026-12-03", calendar: calendar), "Sat 28 Nov")
    XCTAssertEqual(WorkoutFormat.day("2026-12-02", today: "2026-12-03", calendar: calendar), "yesterday")
    XCTAssertEqual(WorkoutFormat.day("2026-12-03", today: "2026-12-03", calendar: calendar), "today")
  }
}

final class WorkoutProgressTests: XCTestCase {
  private var calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    calendar.firstWeekday = 2
    return calendar
  }()
  private let now = Date(timeIntervalSince1970: 1_800_000_000)

  private func bench(_ day: String, _ weight: Double, reps: Int = 8) -> WorkoutEntity {
    WorkoutEntity(routineId: "gym", day: day, log: WorkoutLog(exercises: [
      LoggedExercise(libraryId: "0042", name: "Bench press", targetSets: 1, targetReps: 8, sets: [LoggedSet(weight: weight, reps: reps)]),
    ]), createdAt: now, updatedAt: now)
  }

  func testWeeklyHeaviestAndLiftRows() {
    let workouts = [bench("2026-11-02", 55), bench("2026-11-04", 57.5), bench("2026-11-16", 60), bench("2026-11-30", 62.5)]
    let key = WorkoutExerciseKey(libraryId: "0042", name: "Bench press")
    let weeks = WorkoutProgress.weekly(key, workouts: workouts, today: "2026-12-01", weeks: 5, calendar: calendar)
    XCTAssertEqual(weeks.map(\.weight), [57.5, nil, 60, nil, 62.5])
    let rows = WorkoutProgress.lifts(workouts: workouts, today: "2026-12-01", weeks: 5, calendar: calendar)
    XCTAssertEqual(rows.count, 1)
    XCTAssertEqual(rows[0].heaviest, LoggedSet(weight: 62.5, reps: 8))
    XCTAssertEqual(rows[0].change, 5)
    XCTAssertEqual(rows[0].lastDay, "2026-11-30")
  }

  func testFlatWeeksAndVisits() {
    let workouts = [bench("2026-11-09", 70), bench("2026-11-16", 70), bench("2026-11-23", 70)]
    XCTAssertEqual(WorkoutProgress.lifts(workouts: workouts, today: "2026-11-24", weeks: 4, calendar: calendar).first?.flatWeeks, 3)
    let checks = ["2026-11-16", "2026-11-18", "2026-11-24"].map { RoutineCheckEntity(routineId: "gym", day: $0, status: .done, createdAt: now, updatedAt: now) }
      + [RoutineCheckEntity(routineId: "gym", day: "2026-11-19", status: .skipped, createdAt: now, updatedAt: now)]
    XCTAssertEqual(WorkoutProgress.visits(checks: checks, routineId: "gym", today: "2026-11-24", weeks: 2, calendar: calendar).map(\.count), [2, 1])
  }
}

final class WatchWorkoutMatchingTests: XCTestCase {
  private var calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
  }()
  private let created = Date(timeIntervalSince1970: 1_790_000_000)

  private func routine(_ id: String, kind: RoutineKind = .workout, schedule: RoutineSchedule = .timesPerWeek(4), archived: Bool = false) -> RoutineEntity {
    RoutineEntity(id: id, title: id, schedule: schedule, timeOfDay: .evening, archived: archived, createdAt: created, updatedAt: created, kind: kind)
  }

  private func sample(type: UInt, endHour: Int = 19) -> WatchWorkoutSample {
    let end = calendar.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: endHour, minute: 30))!
    return WatchWorkoutSample(uuid: "hk", activityType: type, start: end.addingTimeInterval(-3120), end: end)
  }

  func testHeartTraceAveragesStepsAndKeepsGaps() {
    let start = created
    let readings = [(0.0, 100.0), (10, 110), (32, 130), (59, 140), (60, 90)].map { WatchHeart.Reading(date: start.addingTimeInterval($0.0), bpm: $0.1) }
    XCTAssertEqual(WatchHeart.trace(readings, start: start, end: start.addingTimeInterval(60)), WatchHeartTrace(stepSeconds: 15, bpm: [105, nil, 130, 140]))
    XCTAssertNil(WatchHeart.trace([], start: start, end: start.addingTimeInterval(60)))
    XCTAssertNil(WatchHeart.trace(readings, start: start, end: start))
    let long = (0..<1440).map { WatchHeart.Reading(date: start.addingTimeInterval(Double($0) * 5), bpm: 120) }
    XCTAssertEqual(WatchHeart.trace(long, start: start, end: start.addingTimeInterval(7200))?.bpm.count, 120)
  }

  func testRecoveryNeedsAReadingAtTheFinishAndAMinuteLater() {
    let end = created
    func reading(_ offset: Double, _ bpm: Double) -> WatchHeart.Reading { .init(date: end.addingTimeInterval(offset), bpm: bpm) }
    XCTAssertEqual(WatchHeart.recovery([reading(-5, 148), reading(30, 130), reading(62, 121)], end: end), 27)
    XCTAssertNil(WatchHeart.recovery([reading(-5, 148), reading(30, 130)], end: end))
    XCTAssertNil(WatchHeart.recovery([reading(-5, 110), reading(60, 115)], end: end), "it rose")
  }

  func testZoneText() {
    XCTAssertEqual(WorkoutFormat.zoneRange(WatchHeartZone(lower: nil, upper: 118, seconds: 0)), "under 118")
    XCTAssertEqual(WorkoutFormat.zoneRange(WatchHeartZone(lower: 118, upper: 137, seconds: 0)), "118–137")
    XCTAssertEqual(WorkoutFormat.zoneRange(WatchHeartZone(lower: 171, upper: nil, seconds: 0)), "over 171")
    XCTAssertEqual(WorkoutFormat.zoneTime(45), "45 sec")
    XCTAssertEqual(WorkoutFormat.zoneTime(0), "0 min")
    XCTAssertEqual(WorkoutFormat.zoneTime(750), "13 min")
  }

  func testOnlyStrengthFunctionalAndHIITCount() {
    XCTAssertTrue(WatchWorkoutMatching.countsAsGym(50))
    XCTAssertTrue(WatchWorkoutMatching.countsAsGym(20))
    XCTAssertTrue(WatchWorkoutMatching.countsAsGym(63))
    XCTAssertFalse(WatchWorkoutMatching.countsAsGym(37), "running")
    XCTAssertFalse(WatchWorkoutMatching.countsAsGym(52), "walking")
    XCTAssertEqual(WatchWorkoutMatching.claim(sample(type: 37), routines: [routine("gym")], calendar: calendar), .none)
  }

  func testOneWorkoutRoutineTicksAndTwoAsk() {
    let plain = routine("walk", kind: .standard)
    XCTAssertEqual(WatchWorkoutMatching.claim(sample(type: 50), routines: [plain, routine("gym")], calendar: calendar), .tick(routineId: "gym"))
    XCTAssertEqual(WatchWorkoutMatching.claim(sample(type: 50), routines: [routine("gym"), routine("climb")], calendar: calendar), .ask(routineIds: ["gym", "climb"]))
    XCTAssertEqual(WatchWorkoutMatching.claim(sample(type: 50), routines: [routine("gym", archived: true), plain], calendar: calendar), .none)
    // 3 Dec 2026 is a Thursday (weekday 5); a Monday-only routine does not claim it.
    XCTAssertEqual(WatchWorkoutMatching.claim(sample(type: 50), routines: [routine("gym", schedule: .weekdays([2]))], calendar: calendar), .none)
  }

  func testLateNightWorkoutCountsForTheEveningBefore() {
    let early = sample(type: 50, endHour: 1)
    XCTAssertEqual(WatchWorkoutMatching.dayKey(for: early, calendar: calendar), "2026-12-02")
    XCTAssertEqual(WatchWorkoutMatching.dayKey(for: sample(type: 50), calendar: calendar), "2026-12-03")
  }

  func testOverlapWithLoggedWorkout() {
    let watch = sample(type: 50)
    var logged = WorkoutEntity(routineId: "gym", day: "2026-12-03", startedAt: watch.start.addingTimeInterval(600), createdAt: created, updatedAt: created)
    XCTAssertTrue(WatchWorkoutMatching.overlaps(watch, logged))
    logged.startedAt = watch.end.addingTimeInterval(3600)
    logged.endedAt = watch.end.addingTimeInterval(7200)
    XCTAssertFalse(WatchWorkoutMatching.overlaps(watch, logged))
  }
}

final class ExerciseLibraryTests: XCTestCase {
  func testBundledLibraryMergesMoveKitWithEverkinetic() throws {
    let library = ExerciseLibrary.shared
    XCTAssertEqual(library.exercises.count, 837)
    XCTAssertEqual(library.exercises.filter { $0.source == .movekit }.count, 697)
    XCTAssertEqual(library.exercises.filter(\.drawing).count, 263)
    let ids = library.exercises.flatMap { [$0.id] + $0.formerIds }
    XCTAssertEqual(ids.count, Set(ids).count)

    // A matched exercise keeps its Everkinetic id, drawing and steps under MoveKit's name.
    let bench = try XCTUnwrap(library.exercise(id: "0042"))
    XCTAssertEqual(bench.name, "Barbell Bench Press")
    XCTAssertEqual(bench.muscles, ["Chest"])
    XCTAssertFalse(bench.steps.isEmpty)
    XCTAssertNotNil(library.drawingData(id: "0042", position: 1))
    XCTAssertNotNil(library.drawingData(id: "0042", position: 2))
    XCTAssertEqual(bench.credits, [ExerciseLibrary.dataCredit, ExerciseLibrary.credit, MovementLibrary.credit])

    // A merged duplicate still resolves, drawing included.
    XCTAssertEqual(library.exercise(id: "0010")?.id, "0033")
    XCTAssertNotNil(library.drawingData(id: "0010", position: 1))

    let swing = try XCTUnwrap(library.exercise(id: "mk-kettlebell-swing"))
    XCTAssertFalse(swing.drawing)
    XCTAssertNil(library.drawingData(id: swing.id, position: 1))
    XCTAssertEqual(swing.credits, [ExerciseLibrary.dataCredit, MovementLibrary.credit])

    let neck = try XCTUnwrap(library.exercise(id: "0001"))
    XCTAssertEqual(neck.source, .everkinetic)
    XCTAssertEqual(neck.muscles, ["Trapezius"])
    XCTAssertEqual(neck.credits, [ExerciseLibrary.credit])

    XCTAssertTrue(library.search("bench press: barbell").contains { $0.id == "0042" })
    XCTAssertTrue(library.sameMuscles(as: "0018").allSatisfy { $0.muscles.contains("Shoulders") })
    XCTAssertFalse(library.exercises.flatMap(\.steps).contains { $0.contains("<") })
  }

  func testEveryLibraryMuscleLightsTheMap() {
    let map = MuscleMap.shared
    XCTAssertFalse(map.front.isEmpty)
    XCTAssertFalse(map.back.isEmpty)
    let regions = Set((map.front + map.back).map(\.region))
    let muscles = Set(ExerciseLibrary.shared.exercises.flatMap { $0.muscles + $0.secondary })
    for muscle in muscles where muscle != "Tibialis" {
      let lit = MuscleMap.regions(for: muscle)
      XCTAssertFalse(lit.isEmpty, muscle)
      XCTAssertTrue(Set(lit).isSubset(of: regions), muscle)
    }
    XCTAssertEqual(map.bestSide(primary: Set(MuscleMap.regions(for: "Hamstrings"))), .back)
    XCTAssertEqual(map.bestSide(primary: Set(MuscleMap.regions(for: "Chest"))), .front)
  }
}

@MainActor
final class WorkoutAppStateTests: XCTestCase {
  func testFirstSetTicksAndOneWorkoutPerDay() async throws {
    let (state, cleanup) = try makeState()
    defer { cleanup() }
    await state.createRoutine(title: "Gym", schedule: .timesPerWeek(4), timeOfDay: .evening)
    let id = try XCTUnwrap(state.routines.first?.id)
    await state.setRoutineKind(id: id, kind: .workout)
    let created = await state.createSession(routineId: id, name: "Push")
    let sessionId = try XCTUnwrap(created)
    XCTAssertTrue(state.routine(id: id)?.plan?.sessions.first?.exercises.isEmpty ?? false, "a new session starts empty")
    await state.updateSession(routineId: id, sessionId: sessionId) {
      $0.exercises = [PlannedExercise(libraryId: "0042", name: "Bench press", sets: 3, reps: 8)]
    }

    let first = await state.startWorkout(routineId: id, sessionId: sessionId)
    let started = try XCTUnwrap(first)
    XCTAssertTrue(state.routineChecks.isEmpty, "starting alone does not tick")
    let second = await state.startWorkout(routineId: id, sessionId: sessionId)
    let again = try XCTUnwrap(second)
    XCTAssertEqual(started.id, again.id)

    let exercise = try XCTUnwrap(started.log.exercises.first)
    await state.logSet(workoutId: started.id, exerciseId: exercise.id, set: LoggedSet(weight: 60, reps: 8))
    XCTAssertEqual(state.workouts.count, 1)
    XCTAssertEqual(state.routineChecks.map(\.status), [.done], "first set ticks the routine")
    XCTAssertEqual(state.todayWorkout(routineId: id)?.loggedSetCount, 1)
    await state.toggleRoutineDone(id: id)
    await state.logSet(workoutId: started.id, exerciseId: exercise.id, set: LoggedSet(weight: 60, reps: 8))
    XCTAssertTrue(state.routineChecks.isEmpty, "an untick after the first set stays")
    await state.toggleRoutineDone(id: id)

    await state.finishWorkout(workoutId: started.id, keepChanges: false)
    XCTAssertNotNil(state.todayWorkout(routineId: id)?.endedAt)

    await state.deleteRoutine(id: id)
    XCTAssertTrue(state.workouts.isEmpty)
  }

  func testWatchWorkoutTicksKeepsNumbersAndUndoes() async throws {
    let (state, cleanup) = try makeState()
    defer { cleanup() }
    await state.createRoutine(title: "Gym", schedule: .timesPerWeek(4), timeOfDay: .evening)
    let id = try XCTUnwrap(state.routines.first?.id)
    await state.setRoutineKind(id: id, kind: .workout)
    let end = Date()
    let sample = WatchWorkoutSample(uuid: "hk-1", activityType: 50, start: end.addingTimeInterval(-3120), end: end, averageHeartRate: 118, peakHeartRate: 149, activeCalories: 310)
    let day = WatchWorkoutMatching.dayKey(for: sample)

    let result = await state.applyWatchWorkout(sample, routineId: id)
    XCTAssertTrue(result.createdTick)
    XCTAssertTrue(result.createdWorkout)
    XCTAssertEqual(state.routineChecks.map(\.day), [day])
    XCTAssertEqual(state.workout(routineId: id, day: day)?.log.watch?.averageHeartRate, 118)
    XCTAssertEqual(state.workoutRowSummary(routineId: id), "52 min · 118 bpm · 310 kcal")

    await state.undoWatchWorkout(result)
    XCTAssertTrue(state.routineChecks.isEmpty)
    XCTAssertNil(state.workout(routineId: id, day: day), "the bare workout it made goes too")

    // With syncing off the tick still lands but nothing is stored.
    await state.updatePlan(routineId: id) { $0.syncWatchNumbers = false }
    let quiet = await state.applyWatchWorkout(sample, routineId: id)
    XCTAssertTrue(quiet.createdTick)
    XCTAssertFalse(quiet.createdWorkout)
    XCTAssertNil(state.workout(routineId: id, day: day))
  }

  func testLaterHealthReadFillsInHeartRateDetailOnce() async throws {
    let (state, cleanup) = try makeState()
    defer { cleanup() }
    await state.createRoutine(title: "Gym", schedule: .daily, timeOfDay: .evening)
    let id = try XCTUnwrap(state.routines.first?.id)
    await state.setRoutineKind(id: id, kind: .workout)
    // Whole seconds, as stored.
    let end = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down))
    var sample = WatchWorkoutSample(uuid: "hk-3", activityType: 50, start: end.addingTimeInterval(-60), end: end, averageHeartRate: 118)
    let result = await state.applyWatchWorkout(sample, routineId: id)

    sample.trace = WatchHeartTrace(stepSeconds: 15, bpm: [100, nil, 130, 125])
    sample.zones = [WatchHeartZone(lower: nil, upper: 118, seconds: 60)]
    sample.recovery = 24
    await state.fillWatchNumbers(sample)
    let stored = try XCTUnwrap(state.workouts.first)
    XCTAssertEqual(stored.log.watch, sample.numbers)

    await state.fillWatchNumbers(sample)
    XCTAssertEqual(state.workouts.first?.updatedAt, stored.updatedAt, "nothing new, nothing written")

    await state.undoWatchWorkout(result)
    await state.fillWatchNumbers(sample)
    XCTAssertTrue(state.workouts.isEmpty, "an undone workout stays gone")
  }

  func testLoggedWorkoutKeepsItsSetsWhenWatchNumbersArriveAndLeave() async throws {
    let (state, cleanup) = try makeState()
    defer { cleanup() }
    await state.createRoutine(title: "Gym", schedule: .daily, timeOfDay: .evening)
    let id = try XCTUnwrap(state.routines.first?.id)
    await state.setRoutineKind(id: id, kind: .workout)
    let started = await state.startWorkout(routineId: id, sessionId: nil)
    let workout = try XCTUnwrap(started)
    await state.addExercise(workoutId: workout.id, libraryId: "0042", name: "Bench press")
    let exercise = try XCTUnwrap(state.workouts.first?.log.exercises.first)
    await state.logSet(workoutId: workout.id, exerciseId: exercise.id, set: LoggedSet(weight: 60, reps: 8))

    let end = Date()
    let sample = WatchWorkoutSample(uuid: "hk-2", activityType: 20, start: end.addingTimeInterval(-1800), end: end, averageHeartRate: 120)
    let result = await state.applyWatchWorkout(sample, routineId: id)
    XCTAssertFalse(result.createdTick, "already ticked by the first set")
    XCTAssertEqual(state.workouts.first?.log.watch?.workoutUUID, "hk-2")
    await state.undoWatchWorkout(result)
    XCTAssertEqual(state.workouts.first?.loggedSetCount, 1)
    XCTAssertNil(state.workouts.first?.log.watch)
    XCTAssertEqual(state.routineChecks.count, 1)
  }

  func testASwapForTodayLeavesThePlan() async throws {
    let (state, cleanup) = try makeState()
    defer { cleanup() }
    await state.createRoutine(title: "Gym", schedule: .daily, timeOfDay: .evening)
    let id = try XCTUnwrap(state.routines.first?.id)
    await state.setRoutineKind(id: id, kind: .workout)
    let squat = PlannedExercise(id: "a", libraryId: "0122", name: "Barbell Squat", sets: 4, reps: 6, weight: 90), row = PlannedExercise(id: "b", libraryId: nil, name: "Sled", weight: 40)
    await state.updatePlan(routineId: id) { $0.sessions = [WorkoutSession(id: "s", name: "Legs", exercises: [squat, row]), WorkoutSession(id: "t", name: "Push", exercises: [row])] }

    await state.swapToday("a", for: PickedExercise(libraryId: "0127", name: "Machine Leg Press"), routineId: id, sessionId: "s")
    XCTAssertEqual(state.routine(id: id)?.plan?.sessions[0].exercises.map(\.name), ["Barbell Squat", "Sled"], "the plan stays")
    XCTAssertEqual(state.sessionToday(routineId: id)?.exercises.map(\.name), ["Machine Leg Press", "Sled"])
    XCTAssertEqual(state.sessionToday(routineId: id)?.exercises[0].sets, 4)
    let today = try XCTUnwrap(state.todayWorkout(routineId: id))
    XCTAssertTrue(WorkoutLogic.isPrepared(today))
    XCTAssertTrue(state.routineChecks.isEmpty, "nothing is ticked")
    XCTAssertEqual(GymPlan.next(state.routine(id: id)?.plan, workouts: state.workouts, day: "2999-01-01")?.id, "s", "a day nobody trained does not count as done")

    await state.setWeights(["a": 140, "b": 45], routineId: id, sessionId: "s")
    XCTAssertEqual(state.sessionToday(routineId: id)?.exercises.map(\.weight), [140, 45])
    XCTAssertEqual(state.routine(id: id)?.plan?.sessions[0].exercises.map(\.weight), [90, 45])

    let started = await state.startWorkout(routineId: id, sessionId: "s")
    XCTAssertEqual(started?.log.exercises.map(\.name), ["Machine Leg Press", "Sled"])
    XCTAssertEqual(started?.log.exercises.map(\.targetWeight), [140, 45], "weights changed after the swap count")
    XCTAssertNotNil(started?.startedAt)
    await state.leaveUnlogged(workoutId: today.id)
    XCTAssertEqual(state.sessionToday(routineId: id)?.exercises[0].name, "Machine Leg Press", "leaving keeps the swap")

    await state.swapToday("a", for: PickedExercise(libraryId: "0122", name: "Barbell Squat"), routineId: id, sessionId: "s")
    XCTAssertTrue(state.workouts.isEmpty, "back to the plan leaves nothing behind")
    XCTAssertEqual(state.sessionToday(routineId: id)?.exercises[0].weight, 90)
  }

  func testAPastWorkoutIsWrittenDownAndCorrected() async throws {
    let (state, cleanup) = try makeState()
    defer { cleanup() }
    await state.createRoutine(title: "Gym", schedule: .daily, timeOfDay: .evening)
    let id = try XCTUnwrap(state.routines.first?.id)
    await state.setRoutineKind(id: id, kind: .workout)
    await state.updatePlan(routineId: id) { $0.sessions = [WorkoutSession(id: "s", name: "Legs", exercises: [PlannedExercise(id: "a", libraryId: "0122", name: "Barbell Squat", sets: 2, reps: 6, weight: 90), PlannedExercise(id: "b", libraryId: nil, name: "Sled", sets: 1)])] }
    var made = state.correction(routineId: id, day: "2026-01-05", sessionId: "s")
    XCTAssertTrue(made.isNew)
    XCTAssertEqual(made.workout.log.exercises.first?.sets, [LoggedSet(weight: 90, reps: 6), LoggedSet(weight: 90, reps: 6)], "filled in from the plan")
    XCTAssertTrue(state.workouts.isEmpty, "and not stored yet")
    made.removeSet(0, of: made.workout.log.exercises[1].id)
    await state.save(made)
    XCTAssertEqual(state.workouts.first?.log.exercises.map(\.name), ["Barbell Squat"], "what was not done is left out")
    XCTAssertTrue(state.routineChecks.isEmpty, "the day's tick stays as it was")

    var again = state.correction(routineId: id, day: "2026-01-05", sessionId: nil)
    XCTAssertFalse(again.isNew, "a day that has a workout opens it")
    let first = again.workout.log.exercises[0].id
    again.set(1, of: first) { $0.weight = -5; $0.reps = 0 }
    XCTAssertEqual(again.workout.log.exercises[0].sets[1], LoggedSet(weight: 0, reps: 1), "numbers stay sensible")
    again.add([PickedExercise(libraryId: nil, name: "Sled"), PickedExercise(libraryId: "0122", name: "Barbell Squat")], history: state.workouts)
    XCTAssertEqual(again.workout.log.exercises.map(\.name), ["Barbell Squat", "Sled"], "one that is there is not added twice")
    await state.save(again)
    XCTAssertEqual(state.workouts.count, 1)
    XCTAssertEqual(state.workouts.first?.loggedSetCount, 3)
  }

  func testPastWorkoutDoesNotTickThatDay() async throws {
    let (state, cleanup) = try makeState()
    defer { cleanup() }
    await state.createRoutine(title: "Gym", schedule: .daily, timeOfDay: .evening)
    let id = try XCTUnwrap(state.routines.first?.id)
    await state.setRoutineKind(id: id, kind: .workout)
    let created = await state.addPastWorkout(routineId: id, day: "2026-01-05", sessionId: nil)
    var past = try XCTUnwrap(state.workouts.first { $0.id == created })
    past.log.exercises = [LoggedExercise(libraryId: nil, name: "Squat", targetSets: 1, targetReps: 5, sets: [LoggedSet(weight: 80, reps: 5)])]
    await state.saveWorkout(past)
    XCTAssertEqual(state.workouts.first?.loggedSetCount, 1)
    XCTAssertTrue(state.routineChecks.isEmpty, "only today's log ticks")
  }

  private func makeState() throws -> (AppState, () -> Void) {
    let baseURL = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
      .appendingPathComponent("serenity-workout-state-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: baseURL, withIntermediateDirectories: true)
    let suiteName = "serenity.workouts.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    let state = AppState(
      backendProfileManager: BackendProfileManager(
        defaults: defaults,
        defaultsKey: "workouts.backend",
        registry: BackendProfileRegistry(
          descriptors: BackendProfileRegistry.live.descriptors,
          validators: [.sqliteLocal: { .available(message: "ok") }]
        )
      ),
      sqliteBackendAdapter: SQLiteBackendAdapter(databaseURL: baseURL.appendingPathComponent("serenity.sqlite")),
      serenityCloudAdapter: nil,
      externalPostgresAdapter: nil
    )
    return (state, {
      defaults.removePersistentDomain(forName: suiteName)
      try? FileManager.default.removeItem(at: baseURL)
    })
  }
}
