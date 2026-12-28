import XCTest
@testable import SerenityMac

/// Gym and Routines on the Mac: logging at once, the plan while it changes, four weeks of a routine.
@MainActor
final class DeskGymTests: XCTestCase {
  private let squat = PlannedExercise(id: "a", libraryId: "0122", name: "Barbell Squat", sets: 3, reps: 6, weight: 90)
  private let press = PlannedExercise(id: "b", libraryId: "0127", name: "Machine Leg Press", sets: 2, reps: 12, weight: 140)

  private func makeGym() async throws -> (AppState, DeskGymModel, String) {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent("serenity-desk-gym-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    addTeardownBlock { try? FileManager.default.removeItem(at: base) }
    let state = AppState(
      backendProfileManager: BackendProfileManager(defaults: UserDefaults(suiteName: "serenity.desk-gym.\(UUID().uuidString)")!, defaultsKey: "desk-gym",
        registry: BackendProfileRegistry(descriptors: BackendProfileRegistry.live.descriptors, validators: [.sqliteLocal: { .available(message: "ok") }])),
      sqliteBackendAdapter: SQLiteBackendAdapter(databaseURL: base.appendingPathComponent("gym.sqlite")), serenityCloudAdapter: nil, externalPostgresAdapter: nil)
    let made = await state.saveRoutine(nil, title: "Gym", schedule: .timesPerWeek(3), timeOfDay: .evening, kind: .workout, starter: .empty), id = try XCTUnwrap(made)
    await state.updatePlan(routineId: id) { $0.sessions = [WorkoutSession(id: "legs", name: "Legs", exercises: [self.squat, self.press]), WorkoutSession(id: "push", name: "Push")] }
    let gym = DeskGymModel()
    gym.enter(id)
    gym.follow(state)
    return (state, gym, id)
  }

  /// Changes to a plan are stored a moment later.
  private func settled(_ check: () -> Bool) async throws {
    for _ in 0..<100 where !check() { try await Task.sleep(for: .milliseconds(20)) }
    XCTAssertTrue(check())
  }

  func testLoggingAsPlannedTakesEverySet() async throws {
    let (state, gym, id) = try await makeGym()
    XCTAssertEqual(gym.tonight(state).map(\.sets.count), [3, 2])
    await state.logTonight(gym.tonight(state), routineId: id, sessionId: "legs")
    let done = try XCTUnwrap(state.todayWorkout(routineId: id))
    XCTAssertEqual(done.log.exercises.map { $0.sets.map(\.weight) }, [[90, 90, 90], [140, 140]])
    XCTAssertTrue(done.isFinished)
    XCTAssertNil(GymPlan.minutes(of: done), "nobody timed it")
    XCTAssertEqual(state.routineSummaries().first?.today, .done)
    await state.performUndo()
    XCTAssertNil(state.todayWorkout(routineId: id))
    XCTAssertNotEqual(state.routineSummaries().first?.today, .done, "Undo takes the tick back too")
  }

  func testOnlyTickedSetsAreLogged() async throws {
    let (state, gym, id) = try await makeGym()
    gym.tick(0, of: gym.tonight(state)[0], in: state)
    var item = gym.tonight(state)[0]
    item.set(1, weight: 92.5, reps: 5)
    XCTAssertEqual(item.sets.map(\.weight), [90, 92.5, 92.5], "a new weight holds for the sets still to come")
    gym.change(item, in: state)
    gym.tick(1, of: gym.tonight(state)[0], in: state)
    XCTAssertNil(gym.open)
    gym.tick(2, of: gym.tonight(state)[0], in: state)
    XCTAssertEqual(gym.open, "b", "the next exercise opens once all sets are done")
    gym.leave()
    gym.enter(id)
    XCTAssertEqual(gym.tonight(state)[0].done, 3, "looking elsewhere loses no tick")
    await state.logTonight(gym.tonight(state), routineId: id, sessionId: "legs")
    XCTAssertEqual(state.todayWorkout(routineId: id)?.log.exercises.map { $0.sets.map(\.reps) }, [[6, 5, 5], []])
  }

  func testTickedSetsOutliveTheApp() async throws {
    let (state, gym, id) = try await makeGym()
    var item = gym.tonight(state)[0]
    item.set(2, weight: 95)
    gym.change(item, in: state)
    XCTAssertNil(state.todayWorkout(routineId: id), "a changed number alone is no workout")
    gym.tick(2, of: gym.tonight(state)[0], in: state)
    gym.tick(0, of: gym.tonight(state)[1], in: state)
    XCTAssertEqual(gym.tonight(state).map { $0.sets.map(\.isDone) }, [[false, false, true], [true, false]])
    try await settled { state.todayWorkout(routineId: id)?.loggedSetCount == 2 }
    XCTAssertEqual(gym.tonight(state)[0].sets.map(\.isDone), [false, false, true], "the box that was ticked stays the one")
    let kept = try XCTUnwrap(state.todayWorkout(routineId: id))
    XCTAssertFalse(kept.isFinished)
    XCTAssertNil(kept.startedAt)
    XCTAssertEqual(state.routineSummaries().first?.today, .done, "as on the iPhone, the first set ticks the routine")
    // The app opens again.
    let later = DeskGymModel()
    later.enter(id)
    XCTAssertEqual(later.tonight(state).map(\.ticked), [[LoggedSet(weight: 95, reps: 6)], [LoggedSet(weight: 140, reps: 12)]])
    await later.log(later.tonight(state), sessionId: "legs", in: state)
    XCTAssertEqual(state.todayWorkout(routineId: id)?.isFinished, true)
    XCTAssertEqual(state.todayWorkout(routineId: id)?.loggedSetCount, 2)
    await state.performUndo()
    XCTAssertEqual(state.todayWorkout(routineId: id)?.log, kept.log, "Undo goes back to the ticks")
    XCTAssertEqual(state.todayWorkout(routineId: id)?.isFinished, false)
  }

  func testTakingTheLastTickBackLeavesNothing() async throws {
    let (state, gym, id) = try await makeGym()
    for _ in 0..<3 { gym.tick(0, of: gym.tonight(state)[0], in: state) }
    try await settled { state.todayWorkout(routineId: id)?.loggedSetCount == 1 }
    XCTAssertEqual(gym.tonight(state)[0].sets.map(\.isDone), [true, false, false], "fast clicks all count")
    gym.tick(0, of: gym.tonight(state)[0], in: state)
    try await settled { state.todayWorkout(routineId: id) == nil && state.routineSummaries().first?.today != .done }
    XCTAssertEqual(gym.tonight(state)[0].done, 0)
    // A mark that was there before stays.
    await state.toggleRoutineDone(id: id)
    gym.tick(0, of: gym.tonight(state)[0], in: state)
    try await settled { state.todayWorkout(routineId: id) != nil }
    gym.tick(0, of: gym.tonight(state)[0], in: state)
    try await settled { state.todayWorkout(routineId: id) == nil }
    XCTAssertEqual(state.routineSummaries().first?.today, .done)
  }

  func testTicksKeepTheSwapAndTakeWhatWasPlannedLater() async throws {
    let (state, gym, id) = try await makeGym()
    await state.swapToday("a", for: PickedExercise(libraryId: "0118", name: "Barbell Romanian Deadlift"), routineId: id, sessionId: "legs")
    gym.tick(0, of: gym.tonight(state)[1], in: state)
    try await settled { state.todayWorkout(routineId: id)?.hasSets == true }
    XCTAssertEqual(state.todayWorkout(routineId: id)?.log.exercises.first?.swappedFromName, "Barbell Squat")
    gym.tick(0, of: gym.tonight(state)[1], in: state)
    try await settled { state.todayWorkout(routineId: id)?.hasSets == false }
    XCTAssertEqual(gym.tonight(state)[0].exercise.name, "Barbell Romanian Deadlift")
    gym.tick(0, of: gym.tonight(state)[1], in: state)
    await state.updateSession(routineId: id, sessionId: "legs") { $0.exercises.append(PlannedExercise(id: "c", libraryId: nil, name: "Plank", sets: 1, reps: 1)) }
    gym.tick(0, of: gym.tonight(state)[2], in: state)
    try await settled { state.todayWorkout(routineId: id)?.loggedSetCount == 2 }
    XCTAssertEqual(gym.tonight(state).map(\.done), [0, 1, 1])
  }

  func testSetsLoggedOnTheIPhoneShowAsDone() async throws {
    let (state, gym, id) = try await makeGym()
    gym.tick(0, of: gym.tonight(state)[0], in: state)
    try await settled { state.todayWorkout(routineId: id)?.hasSets == true }
    let began = await state.startWorkout(routineId: id, sessionId: "legs"), workout = try XCTUnwrap(began)
    await state.logSet(workoutId: workout.id, exerciseId: workout.log.exercises[0].id, set: LoggedSet(weight: 95, reps: 6))
    XCTAssertEqual(gym.tonight(state)[0].sets.map(\.isDone), [true, true, false])
    XCTAssertEqual(gym.tonight(state)[0].sets.map(\.weight), [90, 95, 95])
  }

  func testAPlanChangesAtOnceAndCanBeTakenBack() async throws {
    let (state, gym, id) = try await makeGym()
    func names() -> [String] { state.routine(id: id)?.plan?.sessions[0].exercises.map(\.name) ?? [] }
    gym.add(PickedExercise(libraryId: "0118", name: "Barbell Romanian Deadlift"), at: 1, in: state)
    try await settled { names() == ["Barbell Squat", "Barbell Romanian Deadlift", "Machine Leg Press"] }
    await state.performUndo()
    XCTAssertEqual(names(), ["Barbell Squat", "Machine Leg Press"])
    gym.follow(state)
    XCTAssertEqual(gym.draft?.session.exercises.count, 2, "the page follows")
    gym.edit(state) { $0.change("a") { $0.weight = 100 } }
    try await settled { state.routine(id: id)?.plan?.sessions[0].exercises[0].weight == 100 }
    XCTAssertEqual(gym.tonight(state)[0].sets.first?.weight, 100, "and so does tonight")
  }

  /// Fast clicks on plus must all count, also while the first are still being stored.
  func testQuickStepsAllCount() async throws {
    let (state, gym, id) = try await makeGym()
    for i in 0..<8 {
      gym.edit(state) { $0.change("a") { $0.stepReps(1) } }
      gym.follow(state)
      if i % 3 == 0 { await Task.yield() }
    }
    try await settled { state.routine(id: id)?.plan?.sessions[0].exercises[0].reps == 14 }
    XCTAssertEqual(gym.draft?.exercise?.reps, 14)
  }

  func testPlacingAnExercise() {
    var draft = GymPlanDraft(name: "", starter: .empty)
    for name in ["A", "B", "C", "D"] { draft.toggle(PickedExercise(libraryId: nil, name: name), weight: nil) }
    func place(_ name: String, _ at: Int) -> String {
      var copy = draft
      copy.place(copy.session.exercises.first { $0.name == name }!.id, at: at)
      return copy.session.exercises.map(\.name).joined()
    }
    XCTAssertEqual(place("A", 0), "ABCD")
    XCTAssertEqual(place("A", 1), "BACD")
    XCTAssertEqual(place("A", 3), "BCDA")
    XCTAssertEqual(place("D", 0), "DABC")
    XCTAssertEqual(place("C", 1), "ACBD")
    XCTAssertEqual(place("B", 2), "ACBD")
    XCTAssertEqual(place("D", 3), "ABCD")
  }

  func testANewWorkoutIsHeldBackUntilItIsMade() async throws {
    let (state, gym, _) = try await makeGym()
    gym.make()
    XCTAssertTrue(gym.isMaking)
    gym.start(from: .empty, in: state)
    gym.add(PickedExercise(libraryId: "0042", name: "Barbell Bench Press"), in: state)
    XCTAssertEqual(state.routines.count, 1)
    XCTAssertEqual(gym.draft?.session.name, "Chest", "the session is named after what is in it")
    gym.cancelMaking(state)
    XCTAssertFalse(gym.isMaking)
    await state.performUndo()
    XCTAssertEqual(gym.draft?.session.exercises.count, 1, "Undo brings it back")
    let made = await state.make(try XCTUnwrap(gym.draft)), id = try XCTUnwrap(made)
    XCTAssertEqual(state.routine(id: id)?.title, "New workout")
    XCTAssertEqual(state.routine(id: id)?.plan?.sessions.first?.name, "Chest")
  }

  /// A plan with exercises shows only the box; the list opens on a click and stays while several are added.
  func testTheListOfExercisesOpensOnlyWhenAsked() async throws {
    let (state, gym, _) = try await makeGym()
    XCTAssertFalse(gym.showsLibrary)
    gym.openLibrary()
    gym.add(PickedExercise(libraryId: "0118", name: "Barbell Romanian Deadlift"), in: state)
    XCTAssertTrue(gym.showsLibrary)
    XCTAssertTrue(gym.escape())
    XCTAssertFalse(gym.showsLibrary)
    XCTAssertNil(gym.look, "the body goes back to the plan")

    gym.edit(state) { $0.choose(session: "push") }
    XCTAssertTrue(gym.showsLibrary, "an empty session starts with it")
    XCTAssertFalse(gym.escape(), "and there is nothing to close")
    gym.add(PickedExercise(libraryId: "0042", name: "Barbell Bench Press"), in: state)
    XCTAssertTrue(gym.showsLibrary, "the first exercise does not close it")

    gym.make()
    gym.start(from: .pushPullLegs, in: state)
    XCTAssertFalse(gym.showsLibrary)
    gym.start(from: .empty, in: state)
    XCTAssertTrue(gym.showsLibrary)
  }

  // MARK: Four weeks

  func testFourWeeksCountEveryDayTheyShow() async throws {
    let calendar = Calendar.current, now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 27, hour: 13))!, today = calendar.startOfDay(for: now)
    func check(_ back: Int, _ status: RoutineCheckStatus = .done) -> RoutineCheckEntity { RoutineCheckEntity(routineId: "w", day: RoutineDay.key(for: calendar.date(byAdding: .day, value: -back, to: today)!), status: status, createdAt: now, updatedAt: now) }
    // Made today, yet kept before, as after moving from another device.
    let walk = RoutineEntity(id: "w", title: "Walk", schedule: .daily, timeOfDay: .morning, archived: false, createdAt: now, updatedAt: now)
    let checks = (0...6).map { check($0) }, byDay = Dictionary(uniqueKeysWithValues: checks.map { ($0.day, $0.status) })
    let summary = RoutineStreaks.summary(for: walk, checks: byDay, now: now)
    XCTAssertEqual(summary.streak, 7, "the run counts every kept day that is shown")
    let month = RoutineMonth.of(summary, checks: byDay, now: now)
    XCTAssertEqual(month.days.count, 28)
    XCTAssertEqual(month.days.filter { $0.mark == .done }.count, 7)
    XCTAssertTrue(month.days.last?.isToday == true)
    XCTAssertEqual(RoutineMonth.kept([walk], checks: checks, now: now), 100)
    XCTAssertEqual(RoutineMonth.kept([walk], checks: [check(1), check(2), check(4), check(5)], now: now), 80, "a missed day counts, today still has time")
    XCTAssertEqual(RoutineMonth.kept([walk], checks: [check(1), check(2, .skipped), check(3)], now: now), 100, "a skipped day does not")
    XCTAssertNil(RoutineMonth.kept([], checks: [], now: now))
  }
}
