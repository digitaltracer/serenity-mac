import SwiftUI

/// How much each muscle worked this week. A set counts in proportion to how hard the exercise works the muscle.
struct MuscleWeek: Equatable {
  private(set) var sets: [String: Double] = [:]
  private(set) var total = 0
  /// Sets of exercises the person named, whose muscles nobody knows.
  private(set) var unknown = 0

  /// A clip that starts standing with the arms a little out.
  static let standing = "dumbbell-lateral-raise"

  /// Every session of a plan, once each.
  init(plan: WorkoutPlan) {
    for exercise in plan.sessions.flatMap(\.exercises) { add(exercise.sets, libraryId: exercise.libraryId) }
  }

  init(workouts: [WorkoutEntity], today: String, calendar: Calendar = .serenity) {
    guard let week = WorkoutProgress.weekStart(of: today, calendar: calendar) else { return }
    for workout in workouts where workout.day <= today && WorkoutProgress.weekStart(of: workout.day, calendar: calendar) == week {
      for exercise in workout.log.exercises where !exercise.sets.isEmpty {
        add(exercise.sets.count, libraryId: exercise.libraryId)
      }
    }
  }

  private mutating func add(_ count: Int, libraryId: String?) {
    total += count
    let shares = Self.shares(libraryId: libraryId)
    if shares.isEmpty { unknown += count }
    for (muscle, share) in shares { sets[muscle, default: 0] += share * Double(count) }
  }

  /// Most worked first.
  var rows: [(muscle: String, sets: Double)] {
    sets.map { ($0.key, $0.value) }.sorted { ($0.1, $1.0) > ($1.1, $0.0) }
  }
  var resting: [String] { MovementLibrary.shared.muscles.filter { sets[$0] == nil } }
  /// Colour strength for the body; anything trained is clearly tinted.
  var levels: [String: Float] {
    guard let top = sets.values.max(), top > 0 else { return [:] }
    return sets.mapValues { Float(0.12 + 0.88 * $0 / top) }
  }

  static func shares(libraryId: String?) -> [String: Double] {
    if let movement = MovementLibrary.shared.entry(libraryId: libraryId) {
      return Dictionary(movement.muscles.map { ($0.name, Double($0.share)) }, uniquingKeysWith: max)
    }
    guard let entry = ExerciseLibrary.shared.exercise(id: libraryId) else { return [:] }
    var out: [String: Double] = [:]
    for name in entry.secondary.flatMap(parts(of:)) { out[name] = 0.5 }
    for name in entry.muscles.flatMap(parts(of:)) { out[name] = 1 }
    return out
  }

  /// The areas on the flat body outline; hip flexors and shins have none.
  static func outline(of area: String) -> [String] {
    switch area {
    case "Front Delts": ["front-deltoids"]
    case "Side Delts": ["front-deltoids", "back-deltoids"]
    case "Rear Delts": ["back-deltoids"]
    case "Lats", "Upper Back": ["upper-back"]
    case "Traps": ["trapezius"]
    case "Quads": ["quadriceps"]
    case "Core": ["abs"]
    case "Obliques": ["obliques"]
    // The outline calls the inner thigh "abductors"; the outer hip sits with the glutes.
    case "Abductors": ["gluteal"]
    default: MuscleMap.regions(for: area)
    }
  }

  /// The library's muscle names on the body map's 22 areas.
  static func parts(of muscle: String) -> [String] {
    switch muscle {
    case "Shoulders": ["Front Delts", "Side Delts", "Rear Delts"]
    case "Back": ["Lats", "Upper Back"]
    case "Trapezius": ["Traps"]
    case "Quadriceps": ["Quads"]
    case "Core": ["Core", "Obliques"]
    default: MovementLibrary.shared.muscles.contains(muscle) ? [muscle] : []
    }
  }
}
