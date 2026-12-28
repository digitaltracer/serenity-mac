import Foundation

/// What the Gym page, a workout and the plan editor say and draw, as plain rules.
enum GymPlan {
  // MARK: Sessions

  /// Today's session when there is one, else the one after the last session done.
  static func next(_ plan: WorkoutPlan?, workouts: [WorkoutEntity], day: String) -> WorkoutSession? {
    guard let sessions = plan?.sessions, !sessions.isEmpty else { return nil }
    if let today = workouts.first(where: { $0.day == day }), let session = plan?.session(id: today.sessionId) { return session }
    let last = workouts.filter { $0.day < day && $0.sessionId != nil && !WorkoutLogic.isPrepared($0) }.max { $0.day < $1.day }
    let start = last.flatMap { w in sessions.firstIndex { $0.id == w.sessionId } }.map { $0 + 1 } ?? 0
    let order = sessions.indices.map { sessions[(start + $0) % sessions.count] }
    return order.first { !$0.exercises.isEmpty } ?? order.first
  }

  /// How long a session takes: by the pace of its own last times when known, else about five minutes a set.
  static func minutes(_ session: WorkoutSession, workouts: [WorkoutEntity] = []) -> Int {
    let sets = session.exercises.reduce(0) { $0 + $1.sets }
    let known = workouts.filter { $0.sessionId == session.id }.sorted { $0.day > $1.day }.compactMap { workout -> Double? in
      guard let minutes = minutes(of: workout), (5...240).contains(minutes) else { return nil }
      return workout.hasSets ? Double(minutes) / Double(workout.loggedSetCount) * Double(sets) : Double(minutes)
    }.prefix(3)
    if sets > 0, !known.isEmpty { return Int((known.reduce(0, +) / Double(known.count)).rounded()) }
    return estimate(session.exercises)
  }

  static func estimate(_ exercises: [PlannedExercise]) -> Int { Int((Double(exercises.reduce(0) { $0 + $1.sets }) * 4.8).rounded()) }

  /// The Watch's time, else from the start to the end.
  static func minutes(of workout: WorkoutEntity) -> Int? {
    if let watch = workout.log.watch { return watch.minutes }
    guard let start = workout.startedAt, let end = workout.endedAt, end > start else { return nil }
    return max(1, Int((end.timeIntervalSince(start) / 60).rounded()))
  }

  static func kilos(_ sets: [LoggedSet]) -> Double { sets.reduce(0) { $0 + $1.weight * Double($1.reps) } }
  static func kilos(_ workout: WorkoutEntity) -> Double { kilos(workout.log.exercises.flatMap(\.sets)) }

  /// "8.4" and "t", or "640" and "kg".
  static func lifted(_ kilos: Double) -> (number: String, unit: String) {
    kilos >= 1000 ? (String(format: "%.1f", kilos / 1000), "t") : ("\(Int(kilos.rounded()))", "kg")
  }

  // MARK: Weights

  static func lastWeight(_ key: WorkoutExerciseKey, before day: String, in workouts: [WorkoutEntity]) -> Double? {
    WorkoutLogic.lastTime(of: key, before: day, in: workouts)?.sets.map(\.weight).max().flatMap { $0 > 0 ? $0 : nil }
  }

  /// The planned weight, or what was lifted last time.
  static func weight(_ exercise: PlannedExercise, before day: String, in workouts: [WorkoutEntity]) -> Double? {
    exercise.weight ?? lastWeight(exercise.key, before: day, in: workouts)
  }

  static func note(_ exercise: PlannedExercise, before day: String, in workouts: [WorkoutEntity]) -> String {
    let was = lastWeight(exercise.key, before: day, in: workouts)
    guard let kg = exercise.weight ?? was, kg > 0 else { return group(exercise.libraryId)?.rawValue ?? "Yours" }
    let name = "\(WorkoutFormat.weight(kg)) kg"
    guard let was else { return name }
    return name + (kg > was ? ", up from \(WorkoutFormat.weight(was))" : kg < was ? ", down from \(WorkoutFormat.weight(was))" : ", same as last time")
  }

  /// "20 kg bar, 10 and 5 on each side"; nil where nobody loads plates.
  static func plates(_ libraryId: String?, kg: Double?) -> String? {
    guard let kg, let movement = MovementLibrary.shared.entry(libraryId: libraryId), let mount = MovementLibrary.shared.mount(clip: movement.id) else { return nil }
    if mount.kind == .bar, kg < mount.own { return "The bar alone is \(WorkoutFormat.weight(mount.own)) kg" }
    return MovementPlates.caption(mount, kg: kg)
  }

  static func takesWeight(_ libraryId: String?) -> Bool {
    ExerciseLibrary.shared.exercise(id: libraryId).map { ExerciseGear($0) != .bodyweight } ?? true
  }

  /// The first line that says what to do; many begin with what the exercise is for.
  static func tip(_ libraryId: String?) -> String? {
    let lines = (ExerciseLibrary.shared.exercise(id: libraryId)?.steps ?? []).flatMap { $0.components(separatedBy: ". ") }.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ". \n")) }
    return lines.first { !$0.isEmpty && !$0.lowercased().hasPrefix("this ") && !$0.lowercased().contains("exercise for") }.map { $0 + "." }
  }

  /// What it works, and the first thing to get right.
  static func about(_ libraryId: String?) -> String? {
    guard let exercise = ExerciseLibrary.shared.exercise(id: libraryId) else { return nil }
    return [exercise.muscles.joined(separator: " and ") + ".", tip(libraryId)].compactMap { $0 }.joined(separator: " ")
  }

  // MARK: Muscles

  static func group(_ libraryId: String?) -> MuscleGroup? {
    guard let main = ExerciseLibrary.shared.exercise(id: libraryId)?.muscles.first else { return nil }
    return MuscleGroup.allCases.first { $0.muscles.contains(main) }
  }

  static func sets(_ exercises: [(libraryId: String?, sets: Int)]) -> [MuscleGroup: Int] {
    exercises.reduce(into: [:]) { sum, exercise in if let group = group(exercise.libraryId) { sum[group, default: 0] += exercise.sets } }
  }

  // MARK: Names

  /// "Back and arms", "Upper body" or "Full body", after what is in it.
  static func name(for exercises: [PlannedExercise]) -> String? {
    var groups: [MuscleGroup] = []
    for exercise in exercises { if let group = group(exercise.libraryId), !groups.contains(group) { groups.append(group) } }
    guard !groups.isEmpty else { return nil }
    if groups.count < 3 {
      let text = groups.map { $0.rawValue.lowercased() }.joined(separator: " and ")
      return text.prefix(1).uppercased() + text.dropFirst()
    }
    return groups.contains(.legs) ? "Full body" : "Upper body"
  }

  /// "Squat" for "Barbell Squat", where there is little room.
  static func shortName(_ name: String) -> String {
    var words = name.split(separator: " ").map(String.init)
    while words.count > 1, ["barbell", "dumbbell", "machine", "cable", "seated", "standing", "lying", "alternate", "ez", "bar", "smith", "single", "arm"].contains(words[0].lowercased()) { words.removeFirst() }
    let short = words.joined(separator: " ")
    return short.prefix(1).uppercased() + short.dropFirst()
  }

  static func freeName(_ name: String, among taken: [String]) -> String {
    var free = name, n = 2
    while taken.contains(free) { free = "\(name) \(n)"; n += 1 }
    return free
  }

  // MARK: The hill

  static let ground = 0.03

  private static func mound(_ u: Double, at place: Double, width: Double) -> Double { exp(-pow(u - place, 2) / (2 * width * width)) }

  /// Where a workout stands among `count` of them.
  static func place(_ index: Int, of count: Int) -> Double { (Double(index) + 0.7) / (Double(max(count, 1)) + 0.4) }

  /// Past workouts by the weight lifted, oldest first.
  static func history(_ kilos: [Double], at u: Double) -> Double {
    guard let top = kilos.max() else { return 0.06 }
    let width = min(0.3 / (Double(kilos.count) + 0.4), 0.045)
    return kilos.enumerated().reduce(0.06) { $0 + (top > 0 ? max(0.16, pow($1.element / top, 2.3) * 1.02) : 0.3) * mound(u, at: place($1.offset, of: kilos.count), width: width) }
  }

  /// A workout as it goes: flat ground, and a soft mound for each finished set, as high as it was heavy.
  static func sets(_ weights: [Double], planned: Int, top: Double, at u: Double) -> Double {
    let count = max(planned, weights.count), width = min(0.26 / (Double(count) + 0.4), 0.04)
    return weights.enumerated().reduce(ground) { sum, set in
      sum + (top > 0 && set.element > 0 ? 0.16 + 0.68 * set.element / top : 0.24) * mound(u, at: place(set.offset, of: count), width: width)
    }
  }

  /// The heart rate through a workout; gaps are bridged.
  static func heart(_ trace: WatchHeartTrace, at u: Double) -> Double {
    let read = trace.bpm.enumerated().compactMap { i, bpm in bpm.map { (Double(i) / Double(max(trace.bpm.count - 1, 1)), Double($0)) } }
    guard let low = read.map(\.1).min(), let high = read.map(\.1).max(), let first = read.first, let last = read.last else { return ground }
    func height(_ bpm: Double) -> Double { 0.14 + 0.8 * (bpm - low) / max(high - low, 20) }
    if u <= first.0 { return height(first.1) }
    guard let after = read.firstIndex(where: { $0.0 >= u }), after > 0 else { return height(last.1) }
    let a = read[after - 1], b = read[after], k = (u - a.0) / max(b.0 - a.0, 0.0001)
    return height(a.1 + (b.1 - a.1) * k * k * (3 - 2 * k))
  }

  /// Sets for each muscle group in a plan.
  static func muscles(_ sets: [MuscleGroup: Int], at u: Double) -> Double {
    let top = Double(max(12, sets.values.max() ?? 0))
    return MuscleGroup.allCases.enumerated().reduce(0.07) { $0 + Double(sets[$1.element] ?? 0) / top * 0.92 * mound(u, at: place(muscle: $1.offset), width: 0.045) }
  }

  static func place(muscle index: Int) -> Double { (Double(index) + 0.5) / Double(MuscleGroup.allCases.count) }
}

extension PlannedExercise {
  var key: WorkoutExerciseKey { WorkoutExerciseKey(libraryId: libraryId, name: name) }

  mutating func stepSets(_ delta: Int) { sets = max(1, min(12, sets + delta)) }
  mutating func stepReps(_ delta: Int) { reps = max(1, min(60, reps + delta)) }
}
