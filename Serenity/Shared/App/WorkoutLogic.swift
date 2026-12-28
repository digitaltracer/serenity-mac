import Foundation

/// Pure rules for workouts: building a day's log, pre-filling sets from last time, and reading
/// what changed against the session.
enum WorkoutLogic {
  // MARK: Starting

  static func newWorkout(routineId: String, session: WorkoutSession?, day: String, now: Date) -> WorkoutEntity {
    WorkoutEntity(
      routineId: routineId,
      day: day,
      sessionId: session?.id,
      sessionName: session?.name,
      startedAt: now,
      log: WorkoutLog(exercises: (session?.exercises ?? []).map(loggedExercise(from:))),
      createdAt: now,
      updatedAt: now
    )
  }

  static func loggedExercise(from planned: PlannedExercise) -> LoggedExercise {
    LoggedExercise(
      libraryId: planned.libraryId,
      name: planned.name,
      targetSets: max(planned.sets, 1),
      targetReps: max(planned.reps, 1),
      targetWeight: planned.weight,
      plannedId: planned.id
    )
  }

  // MARK: History

  /// Earlier workouts, newest first, that logged this exercise.
  static func history(of key: WorkoutExerciseKey, before day: String, in workouts: [WorkoutEntity]) -> [(day: String, sets: [LoggedSet])] {
    workouts
      .filter { $0.day < day }
      .sorted { $0.day > $1.day }
      .compactMap { workout in
        let sets = workout.log.exercises.filter { $0.key == key }.flatMap(\.sets)
        return sets.isEmpty ? nil : (workout.day, sets)
      }
  }

  static func lastTime(of key: WorkoutExerciseKey, before day: String, in workouts: [WorkoutEntity]) -> (day: String, sets: [LoggedSet])? {
    history(of: key, before: day, in: workouts).first
  }

  /// The next set arrives filled in: the planned weight, or the last set done today; without a plan, last time's set at the same position, else the last set
  /// done today, else last time's final set, else the target reps with no weight.
  static func draft(for exercise: LoggedExercise, day: String, history workouts: [WorkoutEntity]) -> LoggedSet {
    let index = exercise.sets.count
    if let planned = exercise.targetWeight { return exercise.sets.last ?? LoggedSet(weight: planned, reps: exercise.targetReps) }
    let previous = lastTime(of: exercise.key, before: day, in: workouts)?.sets ?? []
    if index < previous.count { return previous[index] }
    if let today = exercise.sets.last { return today }
    if let final = previous.last { return final }
    return LoggedSet(weight: 0, reps: exercise.targetReps)
  }

  /// The latest earlier workout of the same session that logged sets.
  static func lastOfSession(_ sessionId: String?, routineId: String, before day: String, in workouts: [WorkoutEntity]) -> WorkoutEntity? {
    guard let sessionId else { return nil }
    return workouts
      .filter { $0.routineId == routineId && $0.sessionId == sessionId && $0.day < day && $0.hasSets }
      .max { $0.day < $1.day }
  }

  /// Day of the most recent workout of a session, logged or not.
  static func lastDoneDay(sessionId: String, routineId: String, before day: String? = nil, in workouts: [WorkoutEntity]) -> String? {
    workouts
      .filter { workout in
        workout.routineId == routineId && workout.sessionId == sessionId && !isPrepared(workout) && (day.map { workout.day < $0 } ?? true)
      }
      .map(\.day)
      .max()
  }

  /// "Log it all the same": every exercise gets last time's sets. Exercises last time lacked keep
  /// what is already logged.
  static func logAllSameAsLast(_ workout: WorkoutEntity, last: WorkoutEntity) -> WorkoutEntity {
    var updated = workout
    for index in updated.log.exercises.indices {
      let key = updated.log.exercises[index].key
      if let match = last.log.exercises.first(where: { $0.key == key }), !match.sets.isEmpty {
        updated.log.exercises[index].sets = match.sets
      }
    }
    if updated.log.exercises.isEmpty {
      updated.log.exercises = last.log.exercises.map { exercise in
        var copy = exercise
        copy.id = UUID().uuidString
        return copy
      }
    }
    return updated
  }

  // MARK: Changes against the session

  enum PlanChange: Equatable {
    case swapped(from: String, to: String)
    case added(String)
    case removed(String)
  }

  static func changes(in workout: WorkoutEntity, against session: WorkoutSession) -> [PlanChange] {
    var result: [PlanChange] = []
    let logged = workout.log.exercises
    for planned in session.exercises {
      if let exercise = logged.first(where: { $0.plannedId == planned.id }) {
        if !planned.isSameExercise(libraryId: exercise.libraryId, name: exercise.name) {
          result.append(.swapped(from: planned.name, to: exercise.name))
        }
      } else {
        result.append(.removed(planned.name))
      }
    }
    for exercise in logged where exercise.plannedId == nil || !session.exercises.contains(where: { $0.id == exercise.plannedId }) {
      result.append(.added(exercise.name))
    }
    return result
  }

  /// The session rewritten to match what was done today, keeping sets × reps where it can.
  static func session(_ session: WorkoutSession, updatedFrom workout: WorkoutEntity) -> WorkoutSession {
    var updated = session
    updated.exercises = workout.log.exercises.map { exercise in
      let previous = session.exercises.first { $0.id == exercise.plannedId }
      return PlannedExercise(
        id: previous?.id ?? UUID().uuidString,
        libraryId: exercise.libraryId,
        name: exercise.name,
        sets: exercise.targetSets,
        reps: exercise.targetReps,
        weightStep: previous?.weightStep ?? PlannedExercise.defaultWeightStep,
        weight: exercise.key == previous?.key ? previous?.weight : nil
      )
    }
    return updated
  }

  // MARK: Finish summary

  enum Progress: Equatable {
    case heavier(Double)
    case moreReps(Int)
    case same
    case first
    case lighter
  }

  static func progress(of exercise: LoggedExercise, day: String, history workouts: [WorkoutEntity]) -> Progress {
    guard let now = exercise.heaviestSet else { return .same }
    guard let previous = lastTime(of: exercise.key, before: day, in: workouts) else { return .first }
    let before = previous.sets.max { ($0.weight, $0.reps) < ($1.weight, $1.reps) } ?? now
    if now.weight > before.weight { return .heavier(now.weight - before.weight) }
    if now.weight < before.weight { return .lighter }
    let repsNow = exercise.sets.filter { $0.weight == now.weight }.reduce(0) { $0 + $1.reps }
    let repsBefore = previous.sets.filter { $0.weight == before.weight }.reduce(0) { $0 + $1.reps }
    return repsNow > repsBefore ? .moreReps(repsNow - repsBefore) : .same
  }
}

// MARK: - Editing a plan

extension WorkoutPlan {
  /// Moves an exercise into another's place, in its own session or a different one. No target puts it last.
  mutating func moveExercise(_ id: String, toSession sessionId: String, at target: String? = nil) {
    guard id != target,
          let from = sessions.firstIndex(where: { $0.exercises.contains { $0.id == id } }),
          let to = sessions.firstIndex(where: { $0.id == sessionId }),
          let old = sessions[from].exercises.firstIndex(where: { $0.id == id }) else { return }
    let moved = sessions[from].exercises.remove(at: old)
    let place = sessions[to].exercises.firstIndex { $0.id == target }.map { from == to && $0 >= old ? $0 + 1 : $0 }
    sessions[to].exercises.insert(moved, at: place ?? sessions[to].exercises.count)
  }

  mutating func moveSession(_ id: String, to target: String) {
    guard let from = sessions.firstIndex(where: { $0.id == id }), let to = sessions.firstIndex(where: { $0.id == target }), from != to else { return }
    sessions.insert(sessions.remove(at: from), at: to)
  }

  /// "Session 3", skipping names already taken.
  var nextSessionName: String {
    let names = Set(sessions.map(\.name))
    return ((sessions.count + 1)...).lazy.map { "Session \($0)" }.first { !names.contains($0) } ?? "Session"
  }
}

// MARK: - Apple Watch

/// A finished Watch workout as HealthKit reports it.
struct WatchWorkoutSample: Equatable {
  var uuid: String
  var activityType: UInt
  var start: Date
  var end: Date
  var averageHeartRate: Double?
  var peakHeartRate: Double?
  var activeCalories: Double?
  var trace: WatchHeartTrace?
  var zones: [WatchHeartZone]?
  var recovery: Int?

  var numbers: WatchWorkoutNumbers {
    WatchWorkoutNumbers(
      workoutUUID: uuid,
      activityType: activityType,
      start: start,
      end: end,
      averageHeartRate: averageHeartRate,
      peakHeartRate: peakHeartRate,
      activeCalories: activeCalories,
      trace: trace,
      zones: zones,
      recovery: recovery
    )
  }
}

/// Turns heart rate readings into what a workout keeps.
enum WatchHeart {
  struct Reading: Equatable {
    var date: Date
    var bpm: Double
  }

  /// At most 120 points, so the workout's record stays small.
  static func trace(_ readings: [Reading], start: Date, end: Date) -> WatchHeartTrace? {
    let duration = end.timeIntervalSince(start)
    guard duration > 0 else { return nil }
    let step = max(Int((duration / 120).rounded(.up)), 15)
    var buckets = [[Double]](repeating: [], count: Int((duration / Double(step)).rounded(.up)))
    for reading in readings where reading.date >= start && reading.date < end {
      buckets[min(Int(reading.date.timeIntervalSince(start)) / step, buckets.count - 1)].append(reading.bpm)
    }
    let trace = WatchHeartTrace(stepSeconds: step, bpm: buckets.map { $0.isEmpty ? nil : Int(($0.reduce(0, +) / Double($0.count)).rounded()) })
    return trace.readCount > 1 ? trace : nil
  }

  /// The fall from the finish to a minute later; nil without a reading near both, or when it did not fall.
  static func recovery(_ readings: [Reading], end: Date) -> Int? {
    func closest(to date: Date, within seconds: Double) -> Double? {
      readings
        .filter { abs($0.date.timeIntervalSince(date)) <= seconds }
        .min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }?.bpm
    }
    guard let finish = closest(to: end, within: 20), let later = closest(to: end.addingTimeInterval(60), within: 15) else { return nil }
    let drop = Int((finish - later).rounded())
    return drop > 0 ? drop : nil
  }
}

extension WatchWorkoutNumbers {
  /// These numbers plus what a later read of the same Watch workout adds; nil when it adds nothing.
  func filled(from later: WatchWorkoutNumbers) -> WatchWorkoutNumbers? {
    guard later.workoutUUID == workoutUUID else { return nil }
    var result = self
    if let trace = later.trace, trace.readCount > (self.trace?.readCount ?? 0) { result.trace = trace }
    if zones == nil { result.zones = later.zones }
    if recovery == nil { result.recovery = later.recovery }
    return result == self ? nil : result
  }
}

enum WatchWorkoutMatching {
  /// `HKWorkoutActivityType` raw values that count as a gym visit: functional strength (20),
  /// traditional strength (50) and HIIT (63).
  static let gymActivityTypes: Set<UInt> = [20, 50, 63]

  static func countsAsGym(_ activityType: UInt) -> Bool {
    gymActivityTypes.contains(activityType)
  }

  enum Claim: Equatable {
    case tick(routineId: String)
    case ask(routineIds: [String])
    case none
  }

  /// Which workout routine a Watch workout belongs to. One candidate ticks by itself; two or more ask.
  static func claim(_ sample: WatchWorkoutSample, routines: [RoutineEntity], calendar: Calendar = .serenity) -> Claim {
    guard countsAsGym(sample.activityType) else { return .none }
    let day = RoutineDay.current(now: sample.end, calendar: calendar)
    let candidates = routines.filter { routine in
      routine.isWorkout && !routine.archived && RoutineStreaks.isScheduled(routine.schedule, on: day, calendar: calendar)
    }
    switch candidates.count {
    case 0: return .none
    case 1: return .tick(routineId: candidates[0].id)
    default: return .ask(routineIds: candidates.map(\.id))
    }
  }

  /// The routine day a Watch workout counts for (3 AM rollover).
  static func dayKey(for sample: WatchWorkoutSample, calendar: Calendar = .serenity) -> String {
    RoutineDay.key(for: RoutineDay.current(now: sample.end, calendar: calendar), calendar: calendar)
  }

  /// True when the Watch workout and the logged workout share some time, or the log has no times.
  static func overlaps(_ sample: WatchWorkoutSample, _ workout: WorkoutEntity) -> Bool {
    guard let start = workout.startedAt else { return true }
    let end = workout.endedAt ?? max(start, sample.end)
    return sample.start <= end && start <= sample.end
  }
}

// MARK: - Formatting

enum WorkoutFormat {
  static func weight(_ kg: Double) -> String {
    if kg == kg.rounded() { return String(Int(kg)) }
    return String(format: "%g", (kg * 100).rounded() / 100)
  }

  /// "62.5 kg × 8, 8, 6", or "8, 8, 6 reps" with no weight; mixed weights show the heaviest.
  static func sets(_ sets: [LoggedSet]) -> String {
    guard let top = sets.map(\.weight).max() else { return "" }
    let reps = sets.map { String($0.reps) }.joined(separator: ", ")
    return top > 0 ? "\(weight(top)) kg × \(reps)" : "\(reps) reps"
  }

  static func set(_ set: LoggedSet) -> String {
    set.weight > 0 ? "\(weight(set.weight)) kg × \(set.reps)" : "\(set.reps) reps"
  }

  static func zoneTime(_ seconds: Int) -> String {
    seconds > 0 && seconds < 60 ? "\(seconds) sec" : "\(Int((Double(seconds) / 60).rounded())) min"
  }

  /// "under 118", "118–137" or "over 171".
  static func zoneRange(_ zone: WatchHeartZone) -> String {
    switch (zone.lower, zone.upper) {
    case (let lower?, let upper?) where lower > 0: return "\(lower)–\(upper)"
    case (_, let upper?): return "under \(upper)"
    case (let lower?, nil): return "over \(lower)"
    case (nil, nil): return ""
    }
  }

  static func target(_ sets: Int, _ reps: Int) -> String {
    "\(sets) × \(reps)"
  }

  /// "today", "yesterday", or "Sat 28 Nov".
  static func day(_ key: String, today: String, calendar: Calendar = .serenity) -> String {
    if key == today { return "today" }
    guard let date = GoalReports.date(fromDayKey: key, calendar: calendar),
          let todayDate = GoalReports.date(fromDayKey: today, calendar: calendar)
    else { return key }
    if calendar.dateComponents([.day], from: date, to: todayDate).day == 1 { return "yesterday" }
    let formatter = DateFormatter()
    formatter.calendar = calendar
    formatter.locale = Locale(identifier: "en_GB")
    formatter.setLocalizedDateFormatFromTemplate("EEE d MMM")
    return formatter.string(from: date).replacingOccurrences(of: ",", with: "")
  }

  static func progress(_ progress: WorkoutLogic.Progress) -> String? {
    switch progress {
    case .heavier(let kg): return "up \(weight(kg)) kg"
    case .moreReps(let reps): return reps == 1 ? "1 more rep" : "\(reps) more reps"
    default: return nil
    }
  }
}

// MARK: - Progress

enum WorkoutProgress {
  struct WeekPoint: Equatable {
    var weekStart: Date
    /// Heaviest weight lifted that week; nil when the lift wasn't done.
    var weight: Double?
  }

  struct LiftRow: Equatable {
    var key: WorkoutExerciseKey
    var name: String
    var heaviest: LoggedSet
    /// Change in heaviest weight across the window; nil with only one week of data.
    var change: Double?
    /// Weeks in a row the heaviest weight has not moved, counting back from the latest.
    var flatWeeks: Int
    var lastDay: String
  }

  static func weekStart(of day: String, calendar: Calendar = .serenity) -> Date? {
    guard let date = GoalReports.date(fromDayKey: day, calendar: calendar) else { return nil }
    return calendar.dateInterval(of: .weekOfYear, for: date)?.start
  }

  static func weekStarts(endingAt today: String, count: Int, calendar: Calendar = .serenity) -> [Date] {
    guard let last = weekStart(of: today, calendar: calendar) else { return [] }
    return (0..<count).reversed().compactMap { calendar.date(byAdding: .weekOfYear, value: -$0, to: last) }
  }

  /// Heaviest set each week for one lift over the last `weeks` weeks, oldest first.
  static func weekly(_ key: WorkoutExerciseKey, workouts: [WorkoutEntity], today: String, weeks: Int = 12, calendar: Calendar = .serenity) -> [WeekPoint] {
    var best: [Date: Double] = [:]
    for workout in workouts {
      guard let start = weekStart(of: workout.day, calendar: calendar) else { continue }
      for exercise in workout.log.exercises where exercise.key == key {
        if let top = exercise.sets.map(\.weight).max() { best[start] = max(best[start] ?? 0, top) }
      }
    }
    return weekStarts(endingAt: today, count: weeks, calendar: calendar).map { WeekPoint(weekStart: $0, weight: best[$0]) }
  }

  /// Every weighted lift done in the window, most recently done first.
  static func lifts(workouts: [WorkoutEntity], today: String, weeks: Int = 12, calendar: Calendar = .serenity) -> [LiftRow] {
    guard let first = weekStarts(endingAt: today, count: weeks, calendar: calendar).first else { return [] }
    let inWindow = workouts.filter { (weekStart(of: $0.day, calendar: calendar) ?? .distantPast) >= first && $0.day <= today }
    var names: [WorkoutExerciseKey: (name: String, last: String, top: LoggedSet)] = [:]
    for workout in inWindow {
      for exercise in workout.log.exercises {
        guard let top = exercise.heaviestSet, top.weight > 0 else { continue }
        let current = names[exercise.key]
        let heavier = current.map { (top.weight, top.reps) > ($0.top.weight, $0.top.reps) } ?? true
        names[exercise.key] = (
          workout.day >= (current?.last ?? "") ? exercise.name : current!.name,
          max(workout.day, current?.last ?? ""),
          heavier ? top : current!.top
        )
      }
    }
    return names.map { key, value in
      let points = weekly(key, workouts: inWindow, today: today, weeks: weeks, calendar: calendar).compactMap(\.weight)
      var flat = 0
      if let latest = points.last {
        for weight in points.reversed() {
          if weight == latest { flat += 1 } else { break }
        }
      }
      return LiftRow(
        key: key,
        name: value.name,
        heaviest: value.top,
        change: points.count > 1 ? (points.last! - points.first!) : nil,
        flatWeeks: flat,
        lastDay: value.last
      )
    }
    .sorted { ($0.lastDay, $0.name) > ($1.lastDay, $1.name) }
  }

  /// Days ticked done each week, oldest first, for the visits chart.
  static func visits(checks: [RoutineCheckEntity], routineId: String, today: String, weeks: Int = 12, calendar: Calendar = .serenity) -> [(weekStart: Date, count: Int)] {
    var counts: [Date: Int] = [:]
    for check in checks where check.routineId == routineId && check.status == .done {
      if let start = weekStart(of: check.day, calendar: calendar) { counts[start, default: 0] += 1 }
    }
    return weekStarts(endingAt: today, count: weeks, calendar: calendar).map { ($0, counts[$0] ?? 0) }
  }
}
