import Foundation

enum MuscleGroup: String, CaseIterable, Identifiable {
  case chest = "Chest"
  case back = "Back"
  case shoulders = "Shoulders"
  case arms = "Arms"
  case legs = "Legs"
  case core = "Core"

  var id: String { rawValue }

  /// The library's muscle names in this group.
  var muscles: Set<String> {
    switch self {
    case .chest: ["Chest"]
    case .back: ["Back", "Trapezius", "Lower Back", "Neck"]
    case .shoulders: ["Shoulders"]
    case .arms: ["Biceps", "Triceps", "Forearms"]
    case .legs: ["Quadriceps", "Hamstrings", "Glutes", "Calves", "Adductors", "Tibialis"]
    case .core: ["Core"]
    }
  }
}

enum ExerciseGear: String, CaseIterable, Identifiable {
  case barbell = "Barbell"
  case dumbbell = "Dumbbell"
  case cable = "Cable"
  case machine = "Machine"
  case bodyweight = "Bodyweight"
  case other = "Other"

  var id: String { rawValue }

  init(_ exercise: LibraryExercise) {
    switch exercise.equipment.first ?? "" {
    case "Barbell", "Landmine", "Squat Rack": self = .barbell
    case "Dumbbell": self = .dumbbell
    case "Cable Machine": self = .cable
    case "Machine", "Smith Machine", "Sled": self = .machine
    case "", "Bodyweight", "Pull-up Bar", "Dip Bars", "Bench", "Box", "Chair", "Wall", "Pole": self = .bodyweight
    default: self = .other
    }
  }
}

/// A library exercise, or one named by the person.
struct PickedExercise: Hashable {
  var libraryId: String?
  var name: String
}

/// The exercise list in the order it is worth offering: what the person does, then common lifts, then the rest.
struct ExerciseCatalogue {
  enum Scope: Hashable {
    /// Works a main area of the session being built, or of the exercise being swapped.
    case fits
    case yours
    case all
    case group(MuscleGroup)
  }

  struct Entry: Identifiable, Equatable {
    var libraryId: String?
    var name: String
    /// Heaviest set last time; nil when never logged.
    var lastWeight: Double?
    /// Done or planned before, or named by the person.
    var isYours = false

    var key: WorkoutExerciseKey { WorkoutExerciseKey(libraryId: libraryId, name: name) }
    var id: String { key.value }
    var picked: PickedExercise { PickedExercise(libraryId: libraryId, name: name) }

    /// "82.5 kg last", "done before", "in your plan" or "new to you".
    var history: String {
      if let lastWeight, lastWeight > 0 { return "\(WorkoutFormat.weight(lastWeight)) kg last" }
      return lastWeight != nil ? "done before" : isYours ? "in your plan" : "new to you"
    }
  }

  let entries: [Entry]
  private let library: ExerciseLibrary

  init(workouts: [WorkoutEntity], plans: [WorkoutPlan], library: ExerciseLibrary = .shared) {
    self.library = library
    var yours: [Entry] = []
    var places: [WorkoutExerciseKey: Int] = [:]
    func note(_ libraryId: String?, _ name: String, _ sets: [LoggedSet]) {
      let known = library.exercise(id: libraryId)
      var entry = Entry(libraryId: known?.id ?? libraryId, name: known?.name ?? name, isYours: true)
      if let place = places[entry.key] {
        if yours[place].lastWeight == nil { yours[place].lastWeight = sets.map(\.weight).max() }
      } else {
        entry.lastWeight = sets.map(\.weight).max()
        places[entry.key] = yours.count
        yours.append(entry)
      }
    }
    for workout in workouts.sorted(by: { $0.day > $1.day }) {
      for exercise in workout.log.exercises where !exercise.sets.isEmpty { note(exercise.libraryId, exercise.name, exercise.sets) }
    }
    for exercise in plans.flatMap(\.sessions).flatMap(\.exercises) { note(exercise.libraryId, exercise.name, []) }

    func fresh(_ exercise: LibraryExercise) -> Entry? {
      let entry = Entry(libraryId: exercise.id, name: exercise.name)
      return places[entry.key] == nil ? entry : nil
    }
    let common = Set(Self.common)
    let rest = library.exercises.filter { !common.contains($0.id) }
    entries = yours
      + Self.common.compactMap { library.exercise(id: $0).flatMap(fresh) }
      + rest.filter { MovementLibrary.shared.entry(libraryId: $0.id) != nil }.compactMap(fresh)
      + rest.filter { MovementLibrary.shared.entry(libraryId: $0.id) == nil }.compactMap(fresh)
  }

  func entry(_ picked: PickedExercise) -> Entry? {
    let key = WorkoutExerciseKey(libraryId: library.exercise(id: picked.libraryId)?.id ?? picked.libraryId, name: picked.name)
    return entries.first { $0.key == key }
  }

  /// Typing searches the whole list, so nothing hides behind a filter; gear still applies.
  func results(_ query: String = "", scope: Scope = .all, gear: ExerciseGear? = nil, areas: Set<String> = []) -> [Entry] {
    let words = query.lowercased().split(separator: " ").map(String.init)
    return entries.filter { entry in
      let exercise = library.exercise(id: entry.libraryId)
      if let gear, exercise.map(ExerciseGear.init) != gear { return false }
      guard words.isEmpty else {
        let text = ([entry.name] + (exercise.map { $0.aliases + $0.muscles + $0.secondary + $0.equipment } ?? ["yours"])).joined(separator: " ").lowercased()
        return words.allSatisfy { text.contains($0) }
      }
      switch scope {
      case .all: return true
      case .yours: return entry.isYours
      case .fits: return areas.isEmpty || exercise.map { !areas.isDisjoint(with: Self.areas(libraryId: $0.id)) } ?? false
      case .group(let group): return exercise.map { !group.muscles.isDisjoint(with: $0.muscles) } ?? false
      }
    }
  }

  /// What the typed text would be called as the person's own exercise; nil when the library has that name.
  func ownName(_ query: String) -> String? {
    let name = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !name.isEmpty, !entries.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else { return nil }
    return name
  }

  /// Main areas a session works, on the 22-area body: a face pull is rear shoulder, a press front.
  static func areas(of exercises: [PlannedExercise]) -> Set<String> {
    Set(exercises.flatMap { areas(libraryId: $0.libraryId) })
  }

  static func areas(libraryId: String?) -> Set<String> {
    ExerciseLibrary.shared.exercise(id: libraryId).flatMap { mainAreas[$0.id] } ?? []
  }

  private static let mainAreas: [String: Set<String>] = Dictionary(uniqueKeysWithValues: ExerciseLibrary.shared.exercises.map { exercise in
    let shares = MuscleWeek.shares(libraryId: exercise.id), top = shares.values.max() ?? 0
    return (exercise.id, Set(shares.filter { $0.value >= top * 0.9 }.keys))
  })

  /// Everyday gym lifts, offered before the drills and stretches.
  static let common = [
    "0042", "0043", "0055", "0061", "0056", "0048", "0047", "0054", "0077", "mk-cable-high-to-low-fly",
    "mk-lat-pulldown", "0025", "mk-barbell-bent-over-row-overhand", "mk-wide-grip-pull-up", "0097", "mk-dumbbell-row-unilateral", "mk-chest-supported-dumbbell-row", "0099", "0092", "0030",
    "mk-barbell-overhead-press", "0012", "0018", "0032", "mk-machine-lateral-raise", "mk-machine-face-pulls", "0006",
    "0206", "0205", "0181", "0049", "mk-ez-bar-skullcrusher", "0162",
    "0211", "0213", "0214", "0212", "mk-ez-bar-preacher-curl",
    "0122", "0127", "0138", "0142", "0121", "mk-dumbbell-bulgarian-split-squat", "mk-dumbbell-goblet-squat",
    "0118", "0119", "0117", "mk-barbell-hip-thrust", "0282", "0279",
    "mk-hanging-leg-raise", "0291", "mk-front-plank", "0103",
  ]
}

/// A ready-made set of sessions for a new workout routine, to change from there.
enum WorkoutStarter: String, CaseIterable, Identifiable {
  case pushPullLegs = "Push, pull, legs"
  case upperLower = "Upper, lower"
  case fullBody = "Full body"
  case empty = "Empty"

  var id: String { rawValue }

  /// Fresh sessions each time, so two routines never share ids.
  func sessions(library: ExerciseLibrary = .shared) -> [WorkoutSession] {
    outline.map { name, exercises in
      WorkoutSession(name: name, exercises: exercises.compactMap { id, sets, reps in
        library.exercise(id: id).map { PlannedExercise(libraryId: $0.id, name: $0.name, sets: sets, reps: reps) }
      })
    }
  }

  private var outline: [(String, [(String, Int, Int)])] {
    switch self {
    case .pushPullLegs: [
      ("Push", [("0042", 4, 8), ("0061", 3, 10), ("0012", 3, 10), ("0018", 3, 15), ("0206", 3, 12)]),
      ("Pull", [("mk-lat-pulldown", 4, 10), ("0025", 3, 10), ("mk-machine-face-pulls", 3, 15), ("0213", 3, 10)]),
      ("Legs", [("0122", 4, 6), ("0118", 3, 8), ("0127", 3, 12), ("0119", 3, 12), ("0282", 4, 15)]),
    ]
    case .upperLower: [
      ("Upper", [("0042", 4, 8), ("0025", 3, 10), ("0012", 3, 10), ("mk-lat-pulldown", 3, 10), ("0211", 3, 12), ("0206", 3, 12)]),
      ("Lower", [("0122", 4, 6), ("0118", 3, 8), ("0142", 3, 12), ("0119", 3, 12), ("0282", 4, 15)]),
    ]
    case .fullBody: [
      ("Day one", [("0122", 3, 6), ("0042", 3, 8), ("0025", 3, 10), ("mk-hanging-leg-raise", 3, 12)]),
      ("Day two", [("0099", 3, 5), ("mk-barbell-overhead-press", 3, 8), ("mk-lat-pulldown", 3, 10), ("0121", 3, 12)]),
    ]
    case .empty: [("Session 1", [])]
    }
  }
}
