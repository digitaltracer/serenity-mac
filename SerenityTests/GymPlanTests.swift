import XCTest
@testable import SerenityMac

@MainActor
final class GymPlanTests: XCTestCase {
  private let now = Date(timeIntervalSince1970: 1_800_000_000)

  private func workout(_ day: String, _ exercises: [(String?, String, Double)]) -> WorkoutEntity {
    WorkoutEntity(routineId: "gym", day: day, log: WorkoutLog(exercises: exercises.map { id, name, kg in
      LoggedExercise(libraryId: id, name: name, targetSets: 1, targetReps: 8, sets: [LoggedSet(weight: kg, reps: 8)])
    }), createdAt: now, updatedAt: now)
  }

  // MARK: Catalogue

  func testYoursComeFirstThenCommonLiftsThenTheRest() throws {
    let catalogue = ExerciseCatalogue(
      workouts: [workout("2026-12-01", [("0122", "Barbell Squat", 90)]), workout("2026-12-05", [("0122", "Barbell Squat", 100), (nil, "Sled drag", 40)])],
      plans: [WorkoutPlan(sessions: [WorkoutSession(name: "A", exercises: [PlannedExercise(libraryId: "0211", name: "Barbell Curl")])])]
    )
    XCTAssertEqual(catalogue.entries.prefix(4).map(\.name), ["Barbell Squat", "Sled drag", "Barbell Curl", "Barbell Bench Press"])
    XCTAssertEqual(catalogue.entries[0].lastWeight, 100)
    XCTAssertEqual(catalogue.entries[0].history, "100 kg last")
    XCTAssertEqual(catalogue.entries[2].history, "in your plan")
    XCTAssertEqual(catalogue.entries.count, ExerciseLibrary.shared.exercises.count + 1)
    XCTAssertEqual(Set(catalogue.entries.map(\.id)).count, catalogue.entries.count)
    XCTAssertEqual(catalogue.results(scope: .yours).count, 3)
  }

  func testCommonLiftsAllExistAndMove() {
    XCTAssertEqual(Set(ExerciseCatalogue.common).count, ExerciseCatalogue.common.count)
    for id in ExerciseCatalogue.common {
      XCTAssertEqual(ExerciseLibrary.shared.exercise(id: id)?.id, id)
      XCTAssertNotNil(MovementLibrary.shared.entry(libraryId: id), id)
    }
  }

  func testFiltersAndSearch() {
    let catalogue = ExerciseCatalogue(workouts: [], plans: [])
    let chestCables = catalogue.results(scope: .group(.chest), gear: .cable)
    XCTAssertTrue(chestCables.contains { $0.name == "Cable Pec Fly" })
    XCTAssertTrue(chestCables.allSatisfy { ExerciseLibrary.shared.exercise(id: $0.libraryId)?.muscles.contains("Chest") == true })
    XCTAssertTrue(catalogue.results("chest cable", scope: .group(.legs)).contains { $0.name == "Cable Pec Fly" }, "typing looks everywhere")
    let sessions = WorkoutStarter.pushPullLegs.sessions()
    let push = catalogue.results(scope: .fits, areas: ExerciseCatalogue.areas(of: sessions[0].exercises)).map(\.name)
    let pull = catalogue.results(scope: .fits, areas: ExerciseCatalogue.areas(of: sessions[1].exercises)).map(\.name)
    XCTAssertTrue(push.contains("Barbell Overhead Press"))
    XCTAssertFalse(push.contains("Barbell Squat"))
    XCTAssertTrue(pull.contains("Barbell Curl"))
    XCTAssertFalse(pull.contains("Barbell Overhead Press"), "face pulls are rear shoulder")
    XCTAssertEqual(catalogue.results(scope: .fits).count, catalogue.entries.count, "an empty session fits everything")
  }

  func testEveryMuscleIsInExactlyOneGroup() {
    for muscle in Set(ExerciseLibrary.shared.exercises.flatMap(\.muscles)) {
      XCTAssertEqual(MuscleGroup.allCases.filter { $0.muscles.contains(muscle) }.count, 1, muscle)
    }
  }

  func testOwnNameIsOfferedOnlyWhenTheLibraryLacksIt() {
    let catalogue = ExerciseCatalogue(workouts: [], plans: [])
    XCTAssertEqual(catalogue.ownName("  Tyre flip "), "Tyre flip")
    XCTAssertNil(catalogue.ownName("barbell squat"))
    XCTAssertNil(catalogue.ownName(" "))
  }

  // MARK: Plan

  func testStartersResolveEveryExercise() {
    XCTAssertEqual(WorkoutStarter.pushPullLegs.sessions().map(\.exercises.count), [5, 4, 5])
    XCTAssertEqual(WorkoutStarter.upperLower.sessions().map(\.exercises.count), [6, 5])
    XCTAssertEqual(WorkoutStarter.fullBody.sessions().map(\.exercises.count), [4, 4])
    XCTAssertEqual(WorkoutStarter.empty.sessions().map(\.exercises.count), [0])
    XCTAssertNotEqual(WorkoutStarter.empty.sessions()[0].id, WorkoutStarter.empty.sessions()[0].id)
  }

  func testMovingExercisesWithinAndBetweenSessions() {
    func made(_ ids: String) -> [PlannedExercise] { ids.map { PlannedExercise(id: String($0), libraryId: nil, name: String($0)) } }
    var plan = WorkoutPlan(sessions: [WorkoutSession(id: "1", name: "Push", exercises: made("abc")), WorkoutSession(id: "2", name: "Session 3", exercises: made("xy"))])
    func order() -> [String] { plan.sessions.map { $0.exercises.map(\.id).joined() } }
    plan.moveExercise("a", toSession: "1", at: "c")
    XCTAssertEqual(order(), ["bca", "xy"])
    plan.moveExercise("a", toSession: "1", at: "b")
    XCTAssertEqual(order(), ["abc", "xy"])
    plan.moveExercise("b", toSession: "2", at: "y")
    XCTAssertEqual(order(), ["ac", "xby"])
    plan.moveExercise("a", toSession: "2")
    XCTAssertEqual(order(), ["c", "xbya"])
    plan.moveExercise("a", toSession: "2", at: "a")
    plan.moveExercise("q", toSession: "1")
    XCTAssertEqual(order(), ["c", "xbya"])
    XCTAssertEqual(plan.nextSessionName, "Session 4")
    plan.moveSession("2", to: "1")
    XCTAssertEqual(plan.sessions.map(\.id), ["2", "1"])
  }

  func testPlannedSetsCountTowardsMuscles() {
    let week = MuscleWeek(plan: WorkoutPlan(sessions: WorkoutStarter.pushPullLegs.sessions()))
    XCTAssertEqual(week.total, 46)
    XCTAssertEqual(week.unknown, 0)
    XCTAssertGreaterThan(week.sets["Chest"] ?? 0, 6)
    XCTAssertTrue(week.resting.contains("Core"))
    for area in MovementLibrary.shared.muscles where !["Hip Flexors", "Tibialis"].contains(area) {
      XCTAssertFalse(MuscleWeek.outline(of: area).isEmpty, area)
    }
  }

  // MARK: State

  func testCreatingAddingSwappingRemovingAndUndoing() async throws {
    let (state, cleanup) = try makeState()
    defer { cleanup() }
    let made = await state.saveRoutine(nil, title: "Gym", schedule: .timesPerWeek(3), timeOfDay: .morning, kind: .workout, starter: .upperLower)
    let id = try XCTUnwrap(made)
    func upper() -> WorkoutSession { state.routine(id: id)!.plan!.sessions[0] }
    XCTAssertEqual(state.routine(id: id)?.plan?.sessions.map(\.name), ["Upper", "Lower"])

    let session = upper().id
    let added = await state.planExercise(PickedExercise(libraryId: "0056", name: "Dumbbell Chest Fly"), routineId: id, sessionId: session, before: upper().exercises[1].id)
    XCTAssertEqual(upper().exercises[1].id, added)
    let again = await state.planExercise(PickedExercise(libraryId: "0056", name: "Dumbbell Chest Fly"), routineId: id, sessionId: session)
    XCTAssertEqual(again, added)
    XCTAssertEqual(upper().exercises.count, 7)

    let bench = upper().exercises[0]
    await state.swapPlannedExercise(bench.id, for: PickedExercise(libraryId: "0055", name: "Dumbbell Bench Press"), routineId: id, sessionId: session)
    XCTAssertEqual(upper().exercises[0].name, "Dumbbell Bench Press")
    XCTAssertEqual(upper().exercises[0].sets, bench.sets)

    let before = upper().exercises
    await state.removePlannedExercise(before[2].id, routineId: id, sessionId: session)
    XCTAssertEqual(upper().exercises.count, 6)
    XCTAssertEqual(state.undoToast?.message, "Removed \(before[2].name) from Upper")
    await state.performUndo()
    XCTAssertEqual(upper().exercises, before)

    // Editing the routine later never replaces its sessions.
    await state.saveRoutine(state.routine(id: id), title: "Gym", schedule: .daily, timeOfDay: .evening, kind: .workout, starter: .empty)
    XCTAssertEqual(upper().exercises, before)
  }

  /// Fast clicks on + must all count.
  func testQuickStepsAllCount() async throws {
    let (state, cleanup) = try makeState()
    defer { cleanup() }
    let made = await state.saveRoutine(nil, title: "Gym", schedule: .daily, timeOfDay: .morning, kind: .workout, starter: .fullBody)
    let id = try XCTUnwrap(made), session = try XCTUnwrap(state.routine(id: id)?.plan?.sessions.first)
    let clicks = (0..<5).map { _ in Task { await state.updateSession(routineId: id, sessionId: session.id) { $0.exercises[0].stepReps(1) } } }
    for click in clicks { await click.value }
    XCTAssertEqual(state.routine(id: id)?.plan?.sessions.first?.exercises.first?.reps, session.exercises[0].reps + 5)
  }

  func testDraggedTextComesBackWhole() {
    for drag in [GymDrag.session("s-1"), .exercise("e"), .library(PickedExercise(libraryId: "0042", name: "Bench press: bands (incline)")), .library(PickedExercise(libraryId: nil, name: "Tyre: flip"))] {
      let text: String = switch drag {
      case .session(let id): "session:\(id)"
      case .exercise(let id): "exercise:\(id)"
      case .library(let picked): "library:\(picked.libraryId ?? ""):\(picked.name)"
      }
      XCTAssertEqual(GymDrag(text), drag)
    }
    XCTAssertNil(GymDrag("https://example.com"))
  }

  private func makeState() throws -> (AppState, () -> Void) {
    let base = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true).appendingPathComponent("serenity-gym-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    let suite = "serenity.gym.\(UUID().uuidString)", defaults = UserDefaults(suiteName: suite)!
    let state = AppState(
      backendProfileManager: BackendProfileManager(defaults: defaults, defaultsKey: "gym.backend", registry: BackendProfileRegistry(
        descriptors: BackendProfileRegistry.live.descriptors,
        validators: [.sqliteLocal: { .available(message: "ok") }]
      )),
      sqliteBackendAdapter: SQLiteBackendAdapter(databaseURL: base.appendingPathComponent("serenity.sqlite")),
      serenityCloudAdapter: nil,
      externalPostgresAdapter: nil
    )
    return (state, {
      defaults.removePersistentDomain(forName: suite)
      try? FileManager.default.removeItem(at: base)
    })
  }
}
