import simd
import XCTest
@testable import SerenityMac

final class MovementTests: XCTestCase {
  private let library = MovementLibrary.shared

  func testLinksPointAtRealExercisesAndClips() throws {
    XCTAssertEqual(library.linkedExerciseIds.count, 681)
    XCTAssertEqual(library.muscles.count, 22)
    for id in library.linkedExerciseIds {
      XCTAssertEqual(ExerciseLibrary.shared.exercise(id: id)?.id, id)
      let entry = try XCTUnwrap(library.entry(libraryId: id), id)
      XCTAssertFalse(entry.muscles.isEmpty, id)
    }
    XCTAssertEqual(library.entry(libraryId: "0042")?.id, "barbell-bench-press")
    XCTAssertEqual(library.entry(libraryId: "0058")?.id, "front-raise-and-pullover")
    // Same words, other way round: these two were once mixed up.
    XCTAssertEqual(library.entry(libraryId: "mk-cable-low-to-high-fly")?.id, "cable-low-to-high-fly")
    XCTAssertEqual(library.entry(libraryId: "mk-cable-high-to-low-fly")?.id, "cable-high-to-low-fly")
    XCTAssertNil(library.entry(libraryId: nil))
    XCTAssertNil(library.entry(libraryId: "not-there"))
  }

  /// A spread of rigs and gear: barbell, dumbbells, machine, bodyweight, moving parts.
  func testMovementsKeepTheBodyWhole() throws {
    for id in ["barbell-squat", "dumbbell-seated-overhead-press", "lat-pulldown", "push-up", "machine-leg-press"] {
      let clip = try library.load(id), body = MovementBody(clip), triangles = clip.rig.triangles
      for frame in [Float(0), Float(clip.frames) / 2, Float(clip.frames) - 0.5] {
        body.pose(frame)
        var torn = 0
        for t in stride(from: 0, to: triangles.count, by: 3) {
          let a = Int(triangles[t]), b = Int(triangles[t + 1])
          if !(simd_distance(body.points[a], body.points[b]) - simd_distance(clip.rig.rest[a], clip.rig.rest[b]) < 0.03) { torn += 1 }
        }
        XCTAssertLessThan(torn, 40, "\(id) at \(frame)")
        XCTAssertGreaterThan(body.points.map(\.y).min() ?? -1, -0.12, "\(id) stays above the floor")
      }
    }
  }

  func testMistakePartsFromTheRightFormOnlyWhereItDiffers() throws {
    let clip = try library.load("barbell-squat"), body = MovementBody(clip)
    let knees = body.parting("knees"), head = clip.rig.joints.firstIndex { $0.name == "head" }!
    XCTAssertGreaterThan(knees.max() ?? 0, 0.9)
    var bone = 0
    for i in 0..<clip.rig.count {
      if clip.rig.spans[i] == 1, Int(clip.rig.bones[bone]) == head { XCTAssertLessThan(knees[i], 0.2); break }
      bone += Int(clip.rig.spans[i])
    }
  }

  func testDamagedPackLeavesTheLibraryEmpty() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try Data("SMV1 not a pack at all".utf8).write(to: url)
    defer { try? FileManager.default.removeItem(at: url) }
    let broken = MovementLibrary(url: url)
    XCTAssertTrue(broken.clipIds.isEmpty)
    XCTAssertThrowsError(try broken.load("barbell-squat"))
  }

  // MARK: Plates

  private func mount(_ clip: String) throws -> MovementMount { try XCTUnwrap(library.mount(clip: clip)) }

  func testPlatesAddUpToTheWeight() throws {
    let bar = try mount("barbell-squat")
    XCTAssertEqual(MovementPlates.side(bar, kg: 82.5).plates, [20, 10, 1.25])
    XCTAssertEqual(MovementPlates.side(bar, kg: 20).plates, [])
    XCTAssertEqual(MovementPlates.side(bar, kg: 5).plates, [])
    XCTAssertEqual(MovementPlates.side(bar, kg: 83).rest, 0.25, accuracy: 0.0001)
    for kg in stride(from: 20.0, through: 200, by: 2.5) {
      let (plates, rest) = MovementPlates.side(bar, kg: kg)
      XCTAssertEqual(bar.own + 2 * plates.reduce(0, +), kg, accuracy: 0.0001)
      XCTAssertEqual(rest, 0, accuracy: 0.0001)
    }
    let full = MovementPlates.side(bar, kg: 900)
    XCTAssertGreaterThan(full.rest, 0, "a sleeve has an end")
    XCTAssertNil(MovementPlates.caption(bar, kg: 900))
  }

  func testCaptionsSayWhatToLoad() throws {
    XCTAssertEqual(MovementPlates.caption(try mount("barbell-squat"), kg: 82.5), "20 kg bar, 20, 10 and 1.25 on each side")
    XCTAssertEqual(MovementPlates.caption(try mount("barbell-squat"), kg: 20), "20 kg bar, no plates")
    XCTAssertEqual(MovementPlates.caption(try mount("ez-bar-preacher-curl"), kg: 30), "10 kg bar, 10 on each side")
    XCTAssertEqual(MovementPlates.caption(try mount("machine-leg-press"), kg: 120), "20, 20 and 20 on each side")
    XCTAssertNil(MovementPlates.caption(try mount("barbell-squat"), kg: 81), "no plates make 81")
    XCTAssertNil(MovementPlates.caption(try mount("barbell-squat"), kg: 0))
    XCTAssertNil(MovementPlates.caption(try mount("dumbbell-hammer-curl"), kg: 14), "gym dumbbells come made up")
    XCTAssertNil(library.mount(clip: "push-up"))
  }

  func testLoadingEndsWithTheRightPlates() throws {
    let loader = MovementLoader(mount: try mount("barbell-squat"), gearName: "bar", kg: 80, bumpers: false)
    var landed = 0
    func run() { for _ in 0..<600 where loader.advance(1 / 60, landed: { landed += 1 }) {} }
    loader.set(85, animated: true)
    XCTAssertTrue(loader.busy)
    run()
    XCTAssertFalse(loader.busy)
    XCTAssertEqual(loader.plates.map(\.weight), [20, 10, 2.5])
    XCTAssertEqual(landed, 1)
    // Changing your mind halfway still ends on the last weight.
    loader.set(100, animated: true)
    _ = loader.advance(1 / 30, landed: {})
    loader.set(60, animated: true)
    run()
    XCTAssertEqual(loader.plates.map(\.weight), [20])
    XCTAssertFalse(loader.busy)
  }

  func testStackPinFollowsTheWeight() throws {
    let loader = MovementLoader(mount: try mount("lat-pulldown"), gearName: "gym-lat-pulldown-1", kg: 50, bumpers: false)
    XCTAssertEqual(loader.hanging, 10)
    loader.set(75, animated: true)
    for _ in 0..<300 { _ = loader.advance(1 / 60, landed: {}) }
    XCTAssertEqual(loader.hanging, 15)
    XCTAssertEqual(loader.pinSlot, 5, accuracy: 0.001)
    XCTAssertEqual(MovementPlates.stackCount(kg: 0), 1)
    XCTAssertEqual(MovementPlates.stackCount(kg: 400), 20)
  }

  func testStageHoldsTheRepWhilePlatesGoOnThenCarriesOn() throws {
    let stage = MovementStage(try library.load("barbell-squat"), kg: 80)
    stage.frame = 50
    stage.setWeight(82.5)
    for _ in 0..<40 { _ = stage.advance(1 / 60) }
    XCTAssertEqual(stage.frame, 0, accuracy: 0.001)
    for _ in 0..<300 { _ = stage.advance(1 / 60) }
    XCTAssertGreaterThan(stage.frame, 0)
    XCTAssertEqual(MovementStage(stage.clip, kg: 0).loader?.plates.count, 0, "nothing logged is an empty bar")
    XCTAssertEqual(MovementStage(stage.clip).loader?.plates.map(\.weight), [20])
    // Reduce Motion: the plates are simply there.
    stage.still = true
    stage.setWeight(100)
    XCTAssertEqual(stage.loader?.plates.map(\.weight), [20, 20])
    XCTAssertEqual(stage.loader?.busy, false)
  }

  func testStageStopsAskingToDrawWhenNothingMoves() throws {
    let stage = MovementStage(try library.load("push-up"))
    stage.playing = false
    _ = stage.advance(0)
    XCTAssertFalse(stage.advance(1 / 60))
    stage.drag(10, 0)
    XCTAssertTrue(stage.advance(1 / 60))
    XCTAssertFalse(stage.advance(1 / 60))
  }

  func testRendererDrawsABody() throws {
    guard let renderer = MovementRenderer() else { throw XCTSkip("no Metal device") }
    let stage = MovementStage(try library.load("barbell-squat"), kg: 80)
    let image = try XCTUnwrap(renderer.image(stage.scene(aspect: 1), width: 120, height: 120))
    let data = try XCTUnwrap(image.dataProvider?.data as Data?)
    // Red thighs: some pixels are far redder than they are green.
    let red = stride(from: 0, to: data.count, by: 4).filter { Int(data[$0 + 2]) > 120 && Int(data[$0 + 1]) < 90 }.count
    XCTAssertGreaterThan(red, 60)
  }

  // MARK: Week

  private func workout(_ day: String, _ exercises: [(String?, String, Int)]) -> WorkoutEntity {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    return WorkoutEntity(routineId: "gym", day: day, log: WorkoutLog(exercises: exercises.map { id, name, sets in
      LoggedExercise(libraryId: id, name: name, targetSets: 3, targetReps: 8, sets: (0..<sets).map { _ in LoggedSet(weight: 60, reps: 8) })
    }), createdAt: now, updatedAt: now)
  }

  func testWeekCountsThisWeeksSetsByShare() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.firstWeekday = 2
    let workouts = [
      workout("2026-12-23", [("0042", "Barbell Bench Press", 4), (nil, "My press", 2)]),
      workout("2026-12-25", [("0122", "Barbell Squat", 3), ("0042", "Barbell Bench Press", 0)]),
      workout("2026-12-18", [("0122", "Barbell Squat", 5)]),
    ]
    let week = MuscleWeek(workouts: workouts, today: "2026-12-26", calendar: calendar)
    XCTAssertEqual(week.total, 9)
    XCTAssertEqual(week.unknown, 2)
    XCTAssertEqual(week.sets["Chest"] ?? 0, 4, accuracy: 0.001)
    XCTAssertEqual(week.sets["Triceps"] ?? 0, 2.4, accuracy: 0.001)
    XCTAssertEqual(week.sets["Quads"] ?? 0, 3, accuracy: 0.001)
    XCTAssertEqual(week.rows.first?.muscle, "Chest")
    XCTAssertEqual(week.levels["Chest"] ?? 0, 1, accuracy: 0.001)
    XCTAssertTrue(week.resting.contains("Calves"))
    XCTAssertTrue(MuscleWeek(workouts: [], today: "2026-12-26").sets.isEmpty)
  }

  func testEveryLibraryMuscleHasAPlaceOnTheBody() {
    for muscle in Set(ExerciseLibrary.shared.exercises.flatMap { $0.muscles + $0.secondary }) {
      XCTAssertFalse(MuscleWeek.parts(of: muscle).isEmpty, muscle)
      XCTAssertTrue(Set(MuscleWeek.parts(of: muscle)).isSubset(of: Set(library.muscles)), muscle)
    }
  }
}
