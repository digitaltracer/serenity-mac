import XCTest
@testable import SerenityMac

final class GymRulesTests: XCTestCase {
  private let day = "2026-12-27"

  private func workout(_ day: String, session: String?, _ sets: [LoggedSet] = [], libraryId: String = "0122", minutes: Int? = nil) -> WorkoutEntity {
    let start = Date(timeIntervalSince1970: 1_000_000)
    return WorkoutEntity(
      routineId: "gym", day: day, sessionId: session, sessionName: session, startedAt: start, endedAt: minutes.map { start.addingTimeInterval(Double($0) * 60) },
      log: WorkoutLog(exercises: [LoggedExercise(libraryId: libraryId, name: "Squat", targetSets: 3, targetReps: 6, sets: sets)]), createdAt: start, updatedAt: start
    )
  }

  private func plan(_ names: [String], empty: Set<String> = []) -> WorkoutPlan {
    WorkoutPlan(sessions: names.map { WorkoutSession(id: $0, name: $0, exercises: empty.contains($0) ? [] : [PlannedExercise(libraryId: "0122", name: "Squat", sets: 4, reps: 6)]) })
  }

  func testNextSessionFollowsTheLastOneDone() {
    let all = plan(["Push", "Pull", "Legs"])
    XCTAssertNil(GymPlan.next(nil, workouts: [], day: day))
    XCTAssertEqual(GymPlan.next(all, workouts: [], day: day)?.id, "Push")
    XCTAssertEqual(GymPlan.next(all, workouts: [workout("2026-12-20", session: "Push"), workout("2026-12-24", session: "Pull")], day: day)?.id, "Legs")
    XCTAssertEqual(GymPlan.next(all, workouts: [workout("2026-12-24", session: "Legs")], day: day)?.id, "Push")
    XCTAssertEqual(GymPlan.next(all, workouts: [workout("2026-12-24", session: "Pull"), workout(day, session: "Push")], day: day)?.id, "Push", "today's own session stays")
    XCTAssertEqual(GymPlan.next(plan(["Push", "Pull", "Legs"], empty: ["Legs"]), workouts: [workout("2026-12-24", session: "Pull")], day: day)?.id, "Push", "an empty session is passed over")
  }

  func testMinutesComeFromTheSessionsOwnTimes() {
    let session = plan(["Legs"]).sessions[0]
    XCTAssertEqual(GymPlan.minutes(session), 19)
    XCTAssertEqual(GymPlan.minutes(session, workouts: [workout("2026-12-19", session: "Legs", minutes: 56), workout("2026-12-12", session: "Legs", minutes: 54), workout("2026-12-13", session: "Push", minutes: 20)]), 55)
  }

  func testNoteComparesThePlanWithLastTime() {
    let past = [workout("2026-12-19", session: "Legs", [LoggedSet(weight: 87.5, reps: 6)])]
    var exercise = PlannedExercise(libraryId: "0122", name: "Squat")
    XCTAssertEqual(GymPlan.note(exercise, before: day, in: []), "Legs")
    XCTAssertEqual(GymPlan.note(exercise, before: day, in: past), "87.5 kg, same as last time")
    exercise.weight = 90
    XCTAssertEqual(GymPlan.note(exercise, before: day, in: past), "90 kg, up from 87.5")
    XCTAssertEqual(GymPlan.note(exercise, before: day, in: []), "90 kg")
    exercise.weight = 80
    XCTAssertEqual(GymPlan.note(exercise, before: day, in: past), "80 kg, down from 87.5")
  }

  func testNamesFollowTheExercises() {
    func planned(_ ids: String...) -> [PlannedExercise] { ids.map { PlannedExercise(libraryId: $0, name: $0) } }
    XCTAssertNil(GymPlan.name(for: []))
    XCTAssertEqual(GymPlan.name(for: planned("0122")), "Legs")
    XCTAssertEqual(GymPlan.name(for: planned("mk-lat-pulldown", "0213")), "Back and arms")
    XCTAssertEqual(GymPlan.name(for: planned("0042", "0012", "0206")), "Upper body")
    XCTAssertEqual(GymPlan.name(for: planned("0042", "0012", "0122")), "Full body")
    XCTAssertEqual(GymPlan.freeName("Legs", among: ["Legs", "Legs 2"]), "Legs 3")
  }

  func testPlannedWeightTravelsAndOldPlansStillRead() throws {
    let old = #"{"sessions":[{"id":"a","name":"Legs","exercises":[{"id":"x","libraryId":"0122","name":"Squat","sets":4,"reps":6,"weightStep":2.5}]}]}"#
    let read = try XCTUnwrap(WorkoutCodec.decodePlan(old))
    XCTAssertNil(read.sessions[0].exercises[0].weight)
    var changed = read
    changed.sessions[0].exercises[0].weight = 90
    let json = try WorkoutCodec.encode(changed)
    XCTAssertEqual(WorkoutCodec.decodePlan(json), changed)

    /// What the app before this one knows of an exercise.
    struct OldPlan: Decodable { struct Session: Decodable { struct Exercise: Decodable { var id, name: String; var sets, reps: Int; var weightStep: Double }; var exercises: [Exercise] }; var sessions: [Session] }
    XCTAssertEqual(try JSONDecoder().decode(OldPlan.self, from: Data(json.utf8)).sessions[0].exercises[0].sets, 4)
  }

  func testDraftStartsAtThePlannedWeightThenFollowsTheDay() {
    let past = [workout("2026-12-19", session: "Legs", [LoggedSet(weight: 87.5, reps: 8), LoggedSet(weight: 85, reps: 5)])]
    var exercise = WorkoutLogic.loggedExercise(from: PlannedExercise(libraryId: "0122", name: "Squat", sets: 4, reps: 6, weight: 90))
    XCTAssertEqual(WorkoutLogic.draft(for: exercise, day: day, history: past), LoggedSet(weight: 90, reps: 6))
    exercise.sets = [LoggedSet(weight: 92.5, reps: 5)]
    XCTAssertEqual(WorkoutLogic.draft(for: exercise, day: day, history: past), LoggedSet(weight: 92.5, reps: 5))
    exercise.targetWeight = nil
    XCTAssertEqual(WorkoutLogic.draft(for: exercise, day: day, history: past), LoggedSet(weight: 85, reps: 5), "without a plan, last time's set at this place")
  }

  func testEveryMuscleOfTheBodyBelongsToOneGroup() {
    XCTAssertEqual(MuscleGroup.allCases.flatMap(\.areas).sorted(), MovementLibrary.shared.muscles.sorted())
    let week = MuscleWeek(workouts: [workout(day, session: "Legs", [LoggedSet(weight: 90, reps: 6)])], today: day)
    XCTAssertTrue(week.detail(.legs)?.hasPrefix("Quads 1") == true, week.detail(.legs) ?? "nothing")
    XCTAssertNil(week.detail(.chest))
    XCTAssertTrue(Set(week.levels(.legs).keys).isSubset(of: Set(MuscleGroup.legs.areas)))
    XCTAssertEqual(week.levels(nil), week.levels)
  }

  func testWorkoutHillIsFlatUntilASetIsDone() {
    let across = stride(from: 0.0, through: 1, by: 0.01)
    XCTAssertTrue(across.allSatisfy { GymPlan.sets([], planned: 10, top: 90, at: $0) == GymPlan.ground })
    let one = GymPlan.place(0, of: 10), two = GymPlan.place(1, of: 10)
    let hill = { GymPlan.sets([45, 90], planned: 10, top: 90, at: $0) }
    XCTAssertGreaterThan(hill(two), hill(one), "heavier is higher")
    XCTAssertLessThan(hill((one + two) / 2), hill(one), "each set is its own mound")
    XCTAssertEqual(hill(0.9), GymPlan.ground, accuracy: 0.001)
    XCTAssertGreaterThan(GymPlan.sets([0], planned: 3, top: 0, at: GymPlan.place(0, of: 3)), 0.2, "a set without weight still shows")
  }

  func testHeartHillFollowsTheReadings() {
    let trace = WatchHeartTrace(stepSeconds: 15, bpm: [nil, 90, 120, nil, 150, 100])
    XCTAssertGreaterThan(GymPlan.heart(trace, at: 0.8), GymPlan.heart(trace, at: 0.4))
    XCTAssertEqual(GymPlan.heart(trace, at: 0), GymPlan.heart(trace, at: 0.2), accuracy: 0.001)
  }
}

final class GymPlanDraftTests: XCTestCase {
  private let squat = PickedExercise(libraryId: "0122", name: "Squat"), curl = PickedExercise(libraryId: "0213", name: "Hammer curl"), row = PickedExercise(libraryId: "0025", name: "Row")

  func testASessionNamesItselfUntilItIsNamed() {
    var draft = GymPlanDraft(name: "Gym", starter: .empty)
    XCTAssertEqual(draft.session.name, "Session 1")
    draft.toggle(row, weight: 60)
    draft.toggle(curl, weight: nil)
    XCTAssertEqual(draft.session.name, "Back and arms")
    XCTAssertEqual(draft.exercise?.name, "Hammer curl")
    draft.rename("Friday")
    draft.toggle(squat, weight: 90)
    XCTAssertEqual(draft.session.name, "Friday")
    draft.toggle(curl, weight: nil)
    XCTAssertEqual(draft.session.exercises.map(\.name), ["Row", "Squat"], "a second tap takes it out")
    draft.addSession()
    XCTAssertEqual(draft.session.name, "Session 2")
    draft.rename("Friday")
    XCTAssertEqual(draft.session.name, "Friday 2")
    draft.rename("3")
    XCTAssertEqual(draft.session.name, "Session 3")
  }

  func testMovingAndRemoving() {
    var draft = GymPlanDraft(name: "Gym")
    XCTAssertEqual(draft.sessions.map(\.name), ["Push", "Pull", "Legs"])
    let ids = draft.session.exercises.map(\.id)
    draft.move(ids[0], to: ids[2])
    XCTAssertEqual(draft.session.exercises.map(\.id).prefix(3), [ids[1], ids[2], ids[0]])
    draft.move(ids[0], toSession: draft.sessions[2].id)
    XCTAssertEqual(draft.sessions[2].exercises.last?.id, ids[0])
    XCTAssertFalse(draft.session.exercises.contains { $0.id == ids[0] })
    draft.moveSession(by: 1)
    XCTAssertEqual(draft.sessions.map(\.name), ["Pull", "Push", "Legs"])
    draft.removeSession()
    XCTAssertEqual(draft.sessions.map(\.name), ["Pull", "Legs"])
    XCTAssertEqual(draft.session.name, "Legs")
    draft.duplicateSession()
    XCTAssertEqual(draft.session.name, "Legs 2")
    XCTAssertTrue(Set(draft.sessions[1].exercises.map(\.id)).isDisjoint(with: draft.session.exercises.map(\.id)))
  }

  func testLookingAroundIsNotAChange() {
    let start = GymPlanDraft(name: "Gym")
    var draft = start
    draft.choose(session: draft.sessions[1].id)
    XCTAssertTrue(draft.isSame(as: start))
    draft.change(draft.exerciseId ?? "") { $0.weight = 50 }
    XCTAssertFalse(draft.isSame(as: start))
  }
}
