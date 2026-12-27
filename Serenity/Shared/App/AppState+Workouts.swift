import Foundation

extension AppState {
  func fetchWorkouts() async throws -> [WorkoutEntity] {
    guard settings.backendProfile == .sqliteLocal else { return [] }
    return try await requireSQLiteCoreRepositories().workouts.fetchAll()
  }

  // MARK: Reading

  func routine(id: String) -> RoutineEntity? {
    routines.first { $0.id == id }
  }

  func workoutDayKey(now: Date = Date()) -> String {
    RoutineDay.key(for: RoutineDay.current(now: now))
  }

  func workout(routineId: String, day: String) -> WorkoutEntity? {
    let id = WorkoutEntity.id(routineId: routineId, day: day)
    return workouts.first { $0.id == id }
  }

  func todayWorkout(routineId: String, now: Date = Date()) -> WorkoutEntity? {
    workout(routineId: routineId, day: workoutDayKey(now: now))
  }

  /// Newest first.
  func workouts(routineId: String) -> [WorkoutEntity] {
    workouts.filter { $0.routineId == routineId }.sorted { $0.day > $1.day }
  }

  /// "5 exercises · last Sat 28 Nov", for the picker and the session lists.
  func sessionSubtitle(_ session: WorkoutSession, routineId: String, now: Date = Date()) -> String {
    let count = session.exercises.count == 1 ? "1 exercise" : "\(session.exercises.count) exercises"
    guard let last = WorkoutLogic.lastDoneDay(sessionId: session.id, routineId: routineId, in: workouts) else {
      return "\(count) · not done yet"
    }
    let today = workoutDayKey(now: now)
    let label = WorkoutFormat.day(last, today: today)
    return last == today || label == "yesterday" ? "\(count) · \(label)" : "\(count) · last \(label)"
  }

  /// One line for a workout routine's row once something is logged or measured today.
  func workoutRowSummary(routineId: String, now: Date = Date()) -> String? {
    guard let workout = todayWorkout(routineId: routineId, now: now) else { return nil }
    var parts: [String] = []
    if let name = workout.sessionName, !name.isEmpty { parts.append(name) }
    if workout.hasSets { parts.append(workout.loggedSetCount == 1 ? "1 set" : "\(workout.loggedSetCount) sets") }
    if let watch = workout.log.watch {
      parts.append("\(watch.minutes) min")
      if parts.count < 3, let bpm = watch.averageHeartRate { parts.append("\(Int(bpm.rounded())) bpm") }
      if parts.count < 3, let kcal = watch.activeCalories { parts.append("\(Int(kcal.rounded())) kcal") }
    } else if let start = workout.startedAt, let end = workout.endedAt {
      parts.append("\(max(Int((end.timeIntervalSince(start) / 60).rounded()), 0)) min")
    }
    return parts.isEmpty ? nil : parts.joined(separator: " · ")
  }

  // MARK: Routine kind and plan

  func setRoutineKind(id: String, kind: RoutineKind) async {
    guard var routine = routine(id: id) else { return }
    routine.kind = kind
    if kind == .workout, routine.plan == nil { routine.plan = WorkoutPlan() }
    routine.updatedAt = Date()
    await mutateWorkoutData(failureTitle: "The routine could not be changed") { repositories in
      try repositories.routines.save(routine)
    }
  }

  func updatePlan(routineId: String, _ change: (inout WorkoutPlan) -> Void) async {
    guard var routine = routine(id: routineId) else { return }
    var plan = routine.plan ?? WorkoutPlan()
    change(&plan)
    routine.plan = plan
    routine.updatedAt = Date()
    await mutateWorkoutData(failureTitle: "The sessions could not be changed") { repositories in
      try repositories.routines.save(routine)
    }
  }

  /// New sessions start empty. Returns the new session's id.
  @discardableResult
  func createSession(routineId: String, name: String) async -> String? {
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    let session = WorkoutSession(name: trimmed.isEmpty ? "New session" : trimmed)
    await updatePlan(routineId: routineId) { $0.sessions.append(session) }
    return session.id
  }

  func renameSession(routineId: String, sessionId: String, name: String) async {
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }
    await updatePlan(routineId: routineId) { plan in
      guard let index = plan.sessions.firstIndex(where: { $0.id == sessionId }) else { return }
      plan.sessions[index].name = trimmed
    }
  }

  func moveSessions(routineId: String, from source: IndexSet, to destination: Int) async {
    await updatePlan(routineId: routineId) { $0.sessions.move(fromOffsets: source, toOffset: destination) }
  }

  func duplicateSession(routineId: String, sessionId: String) async {
    await updatePlan(routineId: routineId) { plan in
      guard let index = plan.sessions.firstIndex(where: { $0.id == sessionId }) else { return }
      var copy = plan.sessions[index]
      copy.id = UUID().uuidString
      copy.name = "\(copy.name) copy"
      copy.exercises = copy.exercises.map { exercise in
        var fresh = exercise
        fresh.id = UUID().uuidString
        return fresh
      }
      plan.sessions.insert(copy, at: index + 1)
    }
  }

  /// Past workouts keep their own copy of the session, so history is untouched.
  func deleteSession(routineId: String, sessionId: String) async {
    await updatePlan(routineId: routineId) { $0.sessions.removeAll { $0.id == sessionId } }
  }

  func updateSession(routineId: String, sessionId: String, _ change: @escaping (inout WorkoutSession) -> Void) async {
    await updatePlan(routineId: routineId) { plan in
      guard let index = plan.sessions.firstIndex(where: { $0.id == sessionId }) else { return }
      change(&plan.sessions[index])
    }
  }

  // MARK: Planned exercises

  /// Adds an exercise to a session, before `target` or last. Returns its id, or the one already there.
  @discardableResult
  func planExercise(_ picked: PickedExercise, routineId: String, sessionId: String, before target: String? = nil) async -> String? {
    guard let session = routine(id: routineId)?.plan?.session(id: sessionId) else { return nil }
    if let existing = session.exercises.first(where: { $0.isSameExercise(libraryId: picked.libraryId, name: picked.name) }) { return existing.id }
    let planned = PlannedExercise(libraryId: picked.libraryId, name: picked.name)
    await updateSession(routineId: routineId, sessionId: sessionId) { session in
      session.exercises.insert(planned, at: session.exercises.firstIndex { $0.id == target } ?? session.exercises.count)
    }
    return planned.id
  }

  /// Keeps the sets, reps and weight step.
  func swapPlannedExercise(_ id: String, for picked: PickedExercise, routineId: String, sessionId: String) async {
    await updateSession(routineId: routineId, sessionId: sessionId) { session in
      guard let index = session.exercises.firstIndex(where: { $0.id == id }) else { return }
      session.exercises[index].libraryId = picked.libraryId
      session.exercises[index].name = picked.name
      session.exercises[index].weight = nil
    }
  }

  func removePlannedExercise(_ id: String, routineId: String, sessionId: String) async {
    guard let session = routine(id: routineId)?.plan?.session(id: sessionId),
          let index = session.exercises.firstIndex(where: { $0.id == id }) else { return }
    let removed = session.exercises[index]
    await updateSession(routineId: routineId, sessionId: sessionId) { $0.exercises.removeAll { $0.id == id } }
    offerUndo("Removed \(removed.name) from \(session.name)") { [weak self] in
      await self?.updateSession(routineId: routineId, sessionId: sessionId) { session in
        guard !session.exercises.contains(where: { $0.id == id }) else { return }
        session.exercises.insert(removed, at: min(index, session.exercises.count))
      }
    }
  }

  // MARK: Logging

  /// Starts today's workout, or returns the one already there. Picking a session replaces an
  /// unlogged start; a workout with sets keeps going.
  @discardableResult
  func startWorkout(routineId: String, sessionId: String?, now: Date = Date()) async -> WorkoutEntity? {
    guard let routine = routine(id: routineId) else { return nil }
    let day = workoutDayKey(now: now)
    let session = routine.plan?.session(id: sessionId)
    if let existing = workout(routineId: routineId, day: day), existing.hasSets || existing.sessionId == sessionId {
      guard WorkoutLogic.isPrepared(existing) else { return existing }
      await saveWorkout(WorkoutLogic.begin(existing, session: session, now: now), now: now)
      return workout(routineId: routineId, day: day)
    }
    var fresh = WorkoutLogic.newWorkout(routineId: routineId, session: session, day: day, now: now)
    if let existing = workout(routineId: routineId, day: day) {
      fresh.createdAt = existing.createdAt
      fresh.log.watch = existing.log.watch
      fresh.note = existing.note
    }
    await saveWorkout(fresh, now: now)
    return self.workout(routineId: routineId, day: day)
  }

  /// The pre-filled next set for an exercise in a workout.
  func draftSet(workout: WorkoutEntity, exerciseId: String) -> LoggedSet? {
    guard let exercise = workout.log.exercises.first(where: { $0.id == exerciseId }) else { return nil }
    return WorkoutLogic.draft(for: exercise, day: workout.day, history: workouts)
  }

  /// Saving the first set ticks the routine for the day.
  func logSet(workoutId: String, exerciseId: String, set: LoggedSet, now: Date = Date()) async {
    await changeWorkout(id: workoutId, now: now) { workout in
      guard let index = workout.log.exercises.firstIndex(where: { $0.id == exerciseId }) else { return }
      workout.log.exercises[index].sets.append(LoggedSet(weight: max(set.weight, 0), reps: max(set.reps, 0)))
    }
  }

  func removeLastSet(workoutId: String, exerciseId: String, now: Date = Date()) async {
    await changeWorkout(id: workoutId, now: now) { workout in
      guard let index = workout.log.exercises.firstIndex(where: { $0.id == exerciseId }) else { return }
      _ = workout.log.exercises[index].sets.popLast()
    }
  }

  func lastOfSession(for workout: WorkoutEntity) -> WorkoutEntity? {
    WorkoutLogic.lastOfSession(workout.sessionId, routineId: workout.routineId, before: workout.day, in: workouts)
  }

  func logAllSameAsLast(workoutId: String, now: Date = Date()) async {
    guard let workout = workouts.first(where: { $0.id == workoutId }), let last = lastOfSession(for: workout) else { return }
    await changeWorkout(id: workoutId, now: now) { current in
      current = WorkoutLogic.logAllSameAsLast(current, last: last)
    }
  }

  func addExercise(workoutId: String, libraryId: String?, name: String, sets: Int = 3, reps: Int = 10, now: Date = Date()) async {
    await changeWorkout(id: workoutId, now: now) { workout in
      workout.log.exercises.append(LoggedExercise(libraryId: libraryId, name: name, targetSets: sets, targetReps: reps))
    }
  }

  /// Applies to today only; finishing asks whether to keep it.
  func swapExercise(workoutId: String, exerciseId: String, libraryId: String?, name: String, now: Date = Date()) async {
    await changeWorkout(id: workoutId, now: now) { workout in
      guard let index = workout.log.exercises.firstIndex(where: { $0.id == exerciseId }) else { return }
      let old = workout.log.exercises[index]
      workout.log.exercises[index] = WorkoutLogic.swapped(old, for: PickedExercise(libraryId: libraryId, name: name), planned: planned(old, in: workout))
    }
  }

  private func planned(_ exercise: LoggedExercise, in workout: WorkoutEntity) -> PlannedExercise? {
    routine(id: workout.routineId)?.plan?.session(id: workout.sessionId)?.exercises.first { $0.id == exercise.plannedId }
  }

  func removeExercise(workoutId: String, exerciseId: String, now: Date = Date()) async {
    await changeWorkout(id: workoutId, now: now) { workout in
      workout.log.exercises.removeAll { $0.id == exerciseId }
    }
  }

  /// Ends the workout; with `keepChanges` the session takes today's exercises.
  func finishWorkout(workoutId: String, keepChanges: Bool, now: Date = Date()) async {
    guard let current = workouts.first(where: { $0.id == workoutId }) else { return }
    if keepChanges, let routine = routine(id: current.routineId), let session = routine.plan?.session(id: current.sessionId) {
      let updated = WorkoutLogic.session(session, updatedFrom: current)
      await updateSession(routineId: routine.id, sessionId: session.id) { $0 = updated }
    }
    await changeWorkout(id: workoutId, now: now) { workout in
      if workout.endedAt == nil { workout.endedAt = now }
    }
  }

  /// Writes a workout. Saving today's first set ticks the routine; an untick after that stays.
  func saveWorkout(_ workout: WorkoutEntity, now: Date = Date()) async {
    var updated = workout
    updated.updatedAt = now
    let wasLogged = workouts.first { $0.id == updated.id }?.hasSets ?? false
    // Only today ticks; past days are never backfilled, as with the routine circle.
    let firstSet = updated.hasSets && !wasLogged && updated.day == workoutDayKey(now: now)
    let tick = firstSet ? tickIfNeeded(routineId: updated.routineId, day: updated.day, now: now) : nil
    await mutateWorkoutData(failureTitle: "The workout could not be saved") { repositories in
      try repositories.workouts.save(updated)
      if let tick { try repositories.routineChecks.save(tick) }
    }
  }

  func deleteWorkout(id: String) async {
    await mutateWorkoutData(failureTitle: "The workout could not be deleted") { repositories in
      try repositories.workouts.delete(id: id)
    }
  }

  private func changeWorkout(id: String, now: Date, _ change: (inout WorkoutEntity) -> Void) async {
    guard var workout = workouts.first(where: { $0.id == id }) else { return }
    change(&workout)
    await saveWorkout(workout, now: now)
  }

  /// A done mark for the day when there is none yet; a skip turns into done.
  func tickIfNeeded(routineId: String, day: String, now: Date) -> RoutineCheckEntity? {
    let id = RoutineCheckEntity.id(routineId: routineId, day: day)
    let existing = routineChecks.first { $0.id == id }
    guard existing?.status != .done else { return nil }
    return RoutineCheckEntity(routineId: routineId, day: day, status: .done, createdAt: existing?.createdAt ?? now, updatedAt: now)
  }

  func mutateWorkoutData(failureTitle: String, _ change: (GRDBCoreRepositorySet) throws -> Void) async {
    guard settings.backendProfile == .sqliteLocal else {
      showError(title: failureTitle, message: Self.routinesNeedLocalStorageMessage)
      return
    }
    do {
      let repositories = try await requireSQLiteCoreRepositories()
      try change(repositories)
      routines = try repositories.routines.fetchAll()
      routineChecks = try repositories.routineChecks.fetchAll()
      workouts = try repositories.workouts.fetchAll()
      triggerICloudSync()
    } catch {
      showError(title: failureTitle, message: error.localizedDescription)
    }
  }
}

extension AppState {
  /// Creates or updates a routine from the editor, including its kind. Returns its id once saved.
  @discardableResult
  func saveRoutine(_ routine: RoutineEntity?, title: String, schedule: RoutineSchedule, timeOfDay: RoutineTimeOfDay, kind: RoutineKind, starter: WorkoutStarter? = nil) async -> String? {
    let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else {
      showToast("It needs a name")
      return nil
    }
    let now = Date()
    var updated = routine ?? RoutineEntity(id: UUID().uuidString, title: trimmed, schedule: schedule, timeOfDay: timeOfDay, archived: false, createdAt: now, updatedAt: now)
    updated.title = trimmed
    updated.schedule = schedule
    updated.timeOfDay = timeOfDay
    updated.kind = kind
    if kind == .workout, updated.plan == nil { updated.plan = WorkoutPlan(sessions: starter?.sessions() ?? []) }
    updated.updatedAt = now
    await mutateWorkoutData(failureTitle: routine == nil ? "Failed to create routine" : "Failed to update routine") { repositories in
      try repositories.routines.save(updated)
    }
    return self.routine(id: updated.id)?.id
  }
}

extension AppState {
  /// A workout for an earlier day, set up from a session to fill in. Returns the day's workout id.
  func addPastWorkout(routineId: String, day: String, sessionId: String?, now: Date = Date()) async -> String? {
    if let existing = workout(routineId: routineId, day: day) { return existing.id }
    let session = routine(id: routineId)?.plan?.session(id: sessionId)
    var workout = WorkoutLogic.newWorkout(routineId: routineId, session: session, day: day, now: now)
    workout.startedAt = nil
    await saveWorkout(workout, now: now)
    return self.workout(routineId: routineId, day: day)?.id
  }
}

/// What a Watch workout changed, so Undo can put it back.
struct WatchApplyResult: Equatable {
  var routineId: String
  var day: String
  var sampleUUID: String
  var createdTick: Bool
  var createdWorkout: Bool
}

extension AppState {
  /// Ticks the routine for the Watch workout's day and keeps its numbers with the day's workout
  /// when syncing them is on.
  @discardableResult
  func applyWatchWorkout(_ sample: WatchWorkoutSample, routineId: String, now: Date = Date()) async -> WatchApplyResult {
    let day = WatchWorkoutMatching.dayKey(for: sample)
    let tick = tickIfNeeded(routineId: routineId, day: day, now: now)
    let sync = routine(id: routineId)?.plan?.syncWatchNumbers ?? true
    var record: WorkoutEntity?
    var created = false
    if sync {
      if var existing = workout(routineId: routineId, day: day) {
        if existing.log.watch != sample.numbers {
          existing.log.watch = sample.numbers
          existing.updatedAt = now
          record = existing
        }
      } else {
        record = WorkoutEntity(routineId: routineId, day: day, startedAt: sample.start, endedAt: sample.end, log: WorkoutLog(watch: sample.numbers), createdAt: now, updatedAt: now)
        created = true
      }
    }
    if tick != nil || record != nil {
      await mutateWorkoutData(failureTitle: "The workout from your Watch could not be saved") { repositories in
        if let tick { try repositories.routineChecks.save(tick) }
        if let record { try repositories.workouts.save(record) }
      }
    }
    return WatchApplyResult(routineId: routineId, day: day, sampleUUID: sample.uuid, createdTick: tick != nil, createdWorkout: created)
  }

  /// Adds what Health learned later, such as recovery, to a workout that already has this sample's numbers.
  func fillWatchNumbers(_ sample: WatchWorkoutSample, now: Date = Date()) async {
    guard var record = workouts.first(where: { $0.log.watch?.workoutUUID == sample.uuid }),
          routine(id: record.routineId)?.plan?.syncWatchNumbers ?? true,
          let filled = record.log.watch?.filled(from: sample.numbers) else { return }
    record.log.watch = filled
    record.updatedAt = now
    await mutateWorkoutData(failureTitle: "The workout from your Watch could not be saved") { repositories in
      try repositories.workouts.save(record)
    }
  }

  /// Takes back what `applyWatchWorkout` did: its tick, and its numbers or the bare workout it made.
  func undoWatchWorkout(_ result: WatchApplyResult, now: Date = Date()) async {
    let checkId = RoutineCheckEntity.id(routineId: result.routineId, day: result.day)
    var record = workout(routineId: result.routineId, day: result.day)
    let ours = record?.log.watch?.workoutUUID == result.sampleUUID
    await mutateWorkoutData(failureTitle: "The tick could not be taken back") { repositories in
      if result.createdTick { try repositories.routineChecks.delete(id: checkId) }
      guard ours, var current = record else { return }
      if result.createdWorkout, !current.hasSets {
        try repositories.workouts.delete(id: current.id)
      } else {
        current.log.watch = nil
        current.updatedAt = now
        record = current
        try repositories.workouts.save(current)
      }
    }
  }
}
