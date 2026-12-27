import Foundation

/// One day's workout before it begins: the plan stays, only the day takes something else.
extension WorkoutLogic {
  static func happened(_ workout: WorkoutEntity) -> Bool { workout.hasSets || workout.endedAt != nil || workout.log.watch != nil }

  /// Holds only what was swapped for the day; nobody has trained yet.
  static func isPrepared(_ workout: WorkoutEntity) -> Bool { workout.startedAt == nil && !happened(workout) }

  static func swaps(in workout: WorkoutEntity?) -> [LoggedExercise] { workout?.log.exercises.filter { $0.swappedFromName != nil && $0.plannedId != nil } ?? [] }

  /// The session with the day's swaps in it.
  static func session(_ session: WorkoutSession, on workout: WorkoutEntity?) -> WorkoutSession {
    guard let workout, workout.sessionId == session.id else { return session }
    var today = session
    for swap in swaps(in: workout) {
      guard let at = today.exercises.firstIndex(where: { $0.id == swap.plannedId }) else { continue }
      today.exercises[at].libraryId = swap.libraryId
      today.exercises[at].name = swap.name
      today.exercises[at].weight = swap.targetWeight
    }
    return today
  }

  /// One exercise in another's place for the day. Picking the planned one again takes the swap back.
  static func swapped(_ old: LoggedExercise, for picked: PickedExercise, planned: PlannedExercise?) -> LoggedExercise {
    if let planned, planned.isSameExercise(libraryId: picked.libraryId, name: picked.name) {
      var back = loggedExercise(from: planned)
      back.id = old.id
      return back
    }
    return LoggedExercise(id: old.id, libraryId: picked.libraryId, name: picked.name, targetSets: old.targetSets, targetReps: old.targetReps, plannedId: old.plannedId, swappedFromName: old.swappedFromName ?? old.name)
  }

  /// The plan as it is now, with the day's swaps, ready to train.
  static func begin(_ prepared: WorkoutEntity, session: WorkoutSession?, now: Date) -> WorkoutEntity {
    var fresh = newWorkout(routineId: prepared.routineId, session: session, day: prepared.day, now: now)
    (fresh.createdAt, fresh.note, fresh.log.watch) = (prepared.createdAt, prepared.note, prepared.log.watch)
    for swap in swaps(in: prepared) {
      guard let at = fresh.log.exercises.firstIndex(where: { $0.plannedId == swap.plannedId }) else { continue }
      fresh.log.exercises[at] = LoggedExercise(
        id: swap.id, libraryId: swap.libraryId, name: swap.name, targetSets: fresh.log.exercises[at].targetSets, targetReps: fresh.log.exercises[at].targetReps,
        targetWeight: swap.targetWeight, plannedId: swap.plannedId, swappedFromName: swap.swappedFromName
      )
    }
    return fresh
  }
}

extension AppState {
  /// Today's session with today's swaps.
  func sessionToday(routineId: String, now: Date = Date()) -> WorkoutSession? {
    let day = workoutDayKey(now: now)
    return GymPlan.next(routine(id: routineId)?.plan, workouts: workouts(routineId: routineId), day: day).map { WorkoutLogic.session($0, on: todayWorkout(routineId: routineId, now: now)) }
  }

  /// Another exercise for today only. Before the workout begins the day's record holds just that.
  func swapToday(_ plannedId: String, for picked: PickedExercise, routineId: String, sessionId: String, now: Date = Date()) async {
    guard let session = routine(id: routineId)?.plan?.session(id: sessionId) else { return }
    let day = workoutDayKey(now: now), there = workout(routineId: routineId, day: day)
    guard there?.hasSets != true || there?.sessionId == sessionId else { return }
    var workout: WorkoutEntity
    if let there, there.sessionId == sessionId { workout = there } else {
      workout = WorkoutLogic.newWorkout(routineId: routineId, session: session, day: day, now: now)
      workout.startedAt = nil
      if let there { (workout.createdAt, workout.note, workout.log.watch) = (there.createdAt, there.note, there.log.watch) }
    }
    guard let at = workout.log.exercises.firstIndex(where: { $0.plannedId == plannedId }), workout.log.exercises[at].sets.isEmpty else { return }
    workout.log.exercises[at] = WorkoutLogic.swapped(workout.log.exercises[at], for: picked, planned: session.exercises.first { $0.id == plannedId })
    if WorkoutLogic.isPrepared(workout), WorkoutLogic.swaps(in: workout).isEmpty {
      if there != nil { await deleteWorkout(id: workout.id) }
    } else {
      await saveWorkout(workout, now: now)
    }
  }

  /// Weights changed beside today's exercises: the plan keeps them, a swapped exercise keeps its own for the day.
  func setWeights(_ weights: [String: Double], routineId: String, sessionId: String, now: Date = Date()) async {
    let today = todayWorkout(routineId: routineId, now: now), swapped = Set(WorkoutLogic.swaps(in: today).compactMap(\.plannedId))
    if var today, weights.keys.contains(where: swapped.contains) {
      for i in today.log.exercises.indices { if let id = today.log.exercises[i].plannedId, swapped.contains(id), let kg = weights[id] { today.log.exercises[i].targetWeight = kg } }
      await saveWorkout(today, now: now)
    }
    let planned = weights.filter { !swapped.contains($0.key) }
    guard !planned.isEmpty else { return }
    await updateSession(routineId: routineId, sessionId: sessionId) { session in
      for i in session.exercises.indices { if let kg = planned[session.exercises[i].id] { session.exercises[i].weight = kg } }
    }
  }

  /// Leaving with nothing logged keeps only what was swapped for the day.
  func leaveUnlogged(workoutId: String) async {
    guard var workout = workouts.first(where: { $0.id == workoutId }), !workout.hasSets else { return }
    if WorkoutLogic.swaps(in: workout).isEmpty { return await deleteWorkout(id: workoutId) }
    workout.startedAt = nil
    await saveWorkout(workout)
  }
}

// MARK: - Logging a day at once

/// One set on tonight's list, ticked or still to do.
struct GymSet: Equatable {
  var weight: Double
  var reps: Int
  var isDone = false

  var logged: LoggedSet { LoggedSet(weight: weight, reps: reps) }
}

/// An exercise of tonight with its sets, from what is logged and what is planned.
struct GymTonight: Equatable, Identifiable {
  /// The planned exercise, or the logged one when it was added on the day.
  let id: String
  var exercise: PlannedExercise
  var swappedFrom: String?
  var sets: [GymSet]

  var done: Int { sets.count(where: \.isDone) }
  var ticked: [LoggedSet] { sets.filter(\.isDone).map(\.logged) }

  static func list(_ session: WorkoutSession?, today: WorkoutEntity?, history: [WorkoutEntity], day: String) -> [GymTonight] {
    let logged = today?.log.exercises ?? []
    var list = (session?.exercises ?? []).map { planned in
      let there = logged.first { $0.plannedId == planned.id }
      return GymTonight(id: planned.id, exercise: planned, swappedFrom: there?.swappedFromName, sets: sets(there?.sets ?? [], of: planned, history: history, day: day))
    }
    // One that left the plan stays only with sets done.
    for extra in logged where !list.contains(where: { $0.id == extra.plannedId }) && (extra.plannedId == nil || !extra.sets.isEmpty) {
      let exercise = PlannedExercise(id: extra.id, libraryId: extra.libraryId, name: extra.name, sets: extra.targetSets, reps: extra.targetReps, weight: extra.targetWeight)
      list.append(GymTonight(id: extra.id, exercise: exercise, sets: sets(extra.sets, of: exercise, history: history, day: day)))
    }
    return list
  }

  private static func sets(_ done: [LoggedSet], of planned: PlannedExercise, history: [WorkoutEntity], day: String) -> [GymSet] {
    var logged = WorkoutLogic.loggedExercise(from: planned)
    logged.sets = done
    while !logged.isComplete { logged.sets.append(WorkoutLogic.draft(for: logged, day: day, history: history)) }
    return logged.sets.enumerated().map { GymSet(weight: $1.weight, reps: $1.reps, isDone: $0 < done.count) }
  }

  /// A new number holds for this set and those still to come.
  mutating func set(_ at: Int, weight: Double? = nil, reps: Int? = nil) {
    for i in sets.indices where i == at || (i > at && !sets[i].isDone) {
      if let weight { sets[i].weight = min(max(weight, 0), 999) }
      if let reps { sets[i].reps = min(max(reps, 1), 200) }
    }
  }
}

extension AppState {
  /// The day's record as a list of sets goes into it: the one under way, or a new one from the plan with the day's swaps.
  private func tonightsRecord(_ list: [GymTonight], all: Bool, routineId: String, sessionId: String?, day: String, now: Date) -> WorkoutEntity {
    let session = routine(id: routineId)?.plan?.session(id: sessionId), there = workout(routineId: routineId, day: day)
    var workout = there.flatMap { $0.hasSets || ($0.sessionId == sessionId && !WorkoutLogic.isPrepared($0)) ? $0 : nil } ?? there.map { WorkoutLogic.begin($0, session: session, now: now) } ?? WorkoutLogic.newWorkout(routineId: routineId, session: session, day: day, now: now)
    // Nobody timed it here, so no length is claimed.
    if there?.startedAt == nil { workout.startedAt = nil }
    for item in list {
      let sets = all ? item.sets.map(\.logged) : item.ticked
      if let at = workout.log.exercises.firstIndex(where: { $0.plannedId == item.id || $0.id == item.id }) {
        workout.log.exercises[at].sets = sets
      } else if !sets.isEmpty {
        // Planned after the first set was ticked.
        var added = WorkoutLogic.loggedExercise(from: item.exercise)
        added.sets = sets
        workout.log.exercises.append(added)
      }
    }
    return workout
  }

  /// Keeps ticked sets in the day's own record while the workout goes on, so that quitting loses none.
  func keepTicks(_ list: [GymTonight], routineId: String, sessionId: String?, now: Date = Date()) async {
    let day = workoutDayKey(now: now), there = workout(routineId: routineId, day: day)
    guard there?.isFinished != true else { return }
    let workout = tonightsRecord(list, all: false, routineId: routineId, sessionId: sessionId, day: day, now: now)
    if WorkoutLogic.isPrepared(workout), WorkoutLogic.swaps(in: workout).isEmpty {
      if there != nil { await deleteWorkout(id: workout.id) }
    } else if workout.log != there?.log {
      await saveWorkout(workout, now: now)
    }
  }

  /// Puts a routine's mark for a day back to what it was.
  func putBackCheck(_ was: RoutineCheckEntity?, id: String) async {
    await mutateWorkoutData(failureTitle: "Failed to update routine") { repositories in
      if let was { try repositories.routineChecks.save(was) } else { try repositories.routineChecks.delete(id: id) }
    }
  }

  /// Logs tonight's list at once: the ticked sets, or all of it as planned when none is ticked. The routine is ticked with it.
  func logTonight(_ list: [GymTonight], routineId: String, sessionId: String?, now: Date = Date()) async {
    let day = workoutDayKey(now: now)
    var workout = tonightsRecord(list, all: !list.contains { $0.done > 0 }, routineId: routineId, sessionId: sessionId, day: day, now: now)
    guard workout.hasSets else { return }
    workout.endedAt = now
    let done = workout
    await undoable("Workout logged. \(routine(id: routineId)?.title ?? "It") is done for today", [.routine(routineId)]) {
      await saveWorkout(done, now: now)
      if let tick = tickIfNeeded(routineId: routineId, day: day, now: now) { await mutateWorkoutData(failureTitle: "The workout could not be saved") { try $0.routineChecks.save(tick) } }
    }
  }

  /// Stores a changed plan. Small steps leave no message, everything else can be taken back.
  func keep(_ draft: GymPlanDraft, message: String? = nil) async {
    guard let id = draft.routineId, var updated = routine(id: id) else { return }
    updated.title = draft.title
    updated.schedule = draft.schedule
    updated.timeOfDay = draft.timeOfDay
    var plan = updated.plan ?? WorkoutPlan()
    plan.sessions = draft.sessions
    updated.plan = plan
    if let message { await undoable(message, [.routine(id)]) { await updateRoutine(updated) } } else { await updateRoutine(updated) }
  }

  /// Makes a new workout out of a draft. Returns its id.
  @discardableResult
  func make(_ draft: GymPlanDraft) async -> String? {
    guard let id = await saveRoutine(nil, title: draft.finalTitle, schedule: draft.schedule, timeOfDay: draft.timeOfDay, kind: .workout, starter: .empty) else { return nil }
    await updatePlan(routineId: id) { $0.sessions = draft.sessions }
    offerUndo("Added \(draft.finalTitle)") { [weak self] in await self?.deleteRoutine(id: id) }
    return id
  }
}

extension GymPlanDraft {
  /// The name typed, or what it was started from.
  var finalTitle: String {
    let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
    return !name.isEmpty ? name : starter == .empty ? "New workout" : starter?.rawValue ?? "New workout"
  }
}

// MARK: - Adding and correcting

/// A workout that is over, while it is written down or put right. Nothing is stored until it is saved.
struct WorkoutCorrection: Equatable, Identifiable {
  var workout: WorkoutEntity
  let isNew: Bool
  var id: String { isNew ? "new-\(workout.routineId)" : workout.id }

  init(_ workout: WorkoutEntity) { (self.workout, isNew) = (workout, false) }

  /// One for a day that has none, filled in with what was planned; what was not done is taken out.
  init(routineId: String, session: WorkoutSession?, day: String, history: [WorkoutEntity], now: Date = Date()) {
    workout = WorkoutLogic.newWorkout(routineId: routineId, session: session, day: day, now: now)
    workout.startedAt = nil
    isNew = true
    for i in workout.log.exercises.indices {
      while !workout.log.exercises[i].isComplete { workout.log.exercises[i].sets.append(WorkoutLogic.draft(for: workout.log.exercises[i], day: day, history: history)) }
    }
  }

  var canSave: Bool { workout.hasSets || workout.log.watch != nil }

  mutating func addSet(_ exerciseId: String) {
    change(exerciseId) { $0.sets.append($0.sets.last ?? LoggedSet(weight: $0.targetWeight ?? 0, reps: $0.targetReps)) }
  }

  mutating func removeSet(_ at: Int, of exerciseId: String) {
    change(exerciseId) { if $0.sets.indices.contains(at) { $0.sets.remove(at: at) } }
  }

  mutating func set(_ at: Int, of exerciseId: String, _ edit: (inout LoggedSet) -> Void) {
    change(exerciseId) { exercise in
      guard exercise.sets.indices.contains(at) else { return }
      edit(&exercise.sets[at])
      exercise.sets[at].weight = min(max(exercise.sets[at].weight, 0), 999)
      exercise.sets[at].reps = min(max(exercise.sets[at].reps, 1), 200)
    }
  }

  mutating func remove(_ exerciseId: String) { workout.log.exercises.removeAll { $0.id == exerciseId } }

  mutating func add(_ picked: [PickedExercise], history: [WorkoutEntity]) {
    for one in picked where !workout.log.exercises.contains(where: { $0.key == WorkoutExerciseKey(libraryId: one.libraryId, name: one.name) }) {
      var made = LoggedExercise(libraryId: one.libraryId, name: one.name, targetSets: 3, targetReps: 10)
      made.sets = [WorkoutLogic.draft(for: made, day: workout.day, history: history)]
      workout.log.exercises.append(made)
    }
  }

  private mutating func change(_ id: String, _ edit: (inout LoggedExercise) -> Void) {
    guard let at = workout.log.exercises.firstIndex(where: { $0.id == id }) else { return }
    edit(&workout.log.exercises[at])
  }
}

extension AppState {
  /// The workout of that day if there is one, else a new one for it.
  func correction(routineId: String, day: String, sessionId: String?, now: Date = Date()) -> WorkoutCorrection {
    if let there = workout(routineId: routineId, day: day), !WorkoutLogic.isPrepared(there) { return WorkoutCorrection(there) }
    return WorkoutCorrection(routineId: routineId, session: routine(id: routineId)?.plan?.session(id: sessionId), day: day, history: workouts, now: now)
  }

  func save(_ correction: WorkoutCorrection, now: Date = Date()) async {
    var workout = correction.workout
    workout.log.exercises.removeAll { $0.sets.isEmpty }
    if correction.isNew, workout.day == workoutDayKey(now: now) { workout.endedAt = now }
    await undoable(correction.isNew ? "Workout added" : "Workout changed", [.routine(workout.routineId)]) { await saveWorkout(workout, now: now) }
  }
}

/// An exercise to look at on its own.
struct GymDetailTarget: Identifiable, Equatable {
  var libraryId: String?
  let name: String
  var kg: Double?
  var id: String { "\(libraryId ?? "")\(name)" }

  init(libraryId: String?, name: String, kg: Double?) { (self.libraryId, self.name, self.kg) = (libraryId, name, kg) }
  init(key: WorkoutExerciseKey, name: String, kg: Double?) { self.init(libraryId: key.value.hasPrefix("lib:") ? String(key.value.dropFirst(4)) : nil, name: name, kg: kg) }
}

// MARK: - Muscles of a week

extension MuscleGroup {
  /// Its areas on the moving body.
  var areas: [String] {
    switch self {
    case .chest: ["Chest"]
    case .back: ["Lats", "Upper Back", "Traps", "Lower Back", "Neck"]
    case .shoulders: ["Front Delts", "Side Delts", "Rear Delts"]
    case .arms: ["Biceps", "Triceps", "Forearms"]
    case .legs: ["Quads", "Hamstrings", "Glutes", "Calves", "Adductors", "Abductors", "Tibialis", "Hip Flexors"]
    case .core: ["Core", "Obliques"]
    }
  }

  /// Seen from behind.
  var isBehind: Bool { self == .back }
}

extension MuscleWeek {
  /// "Quads 12 sets, glutes 7, calves 2, counting the part other exercises do"; nil for a group with one muscle, whose sets stand beside it.
  func detail(_ group: MuscleGroup) -> String? {
    let worked = group.areas.compactMap { area in sets[area].map { (area, $0) } }.sorted { $0.1 > $1.1 }
    guard !worked.isEmpty, group.areas.count > 1 else { return nil }
    let text = worked.enumerated().map { "\($1.0.lowercased()) \($1.1.formatted(.number.precision(.fractionLength(0...1))))\($0 == 0 ? ($1.1 == 1 ? " set" : " sets") : "")" }.joined(separator: ", ") + ", counting the part other exercises do"
    return text.prefix(1).uppercased() + text.dropFirst()
  }

  /// Colour for the body; with a group chosen the others go quiet.
  func levels(_ group: MuscleGroup?) -> [String: Float] {
    guard let group else { return levels }
    return levels.filter { group.areas.contains($0.key) }
  }
}
