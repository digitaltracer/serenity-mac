import Foundation

/// A workout routine while it is being made or changed. Nothing is stored until it is saved.
struct GymPlanDraft: Equatable {
  /// Nil for one that does not exist yet.
  let routineId: String?
  var title: String
  var schedule: RoutineSchedule
  var timeOfDay: RoutineTimeOfDay
  var sessions: [WorkoutSession]
  var starter: WorkoutStarter?
  private(set) var sessionId: String
  /// The exercise that is open.
  var exerciseId: String?
  /// Sessions still called after what is in them.
  private(set) var selfNamed: Set<String> = []

  init(routine: RoutineEntity, sessionId: String? = nil, exerciseId: String? = nil) {
    routineId = routine.id
    title = routine.title
    schedule = routine.schedule
    timeOfDay = routine.timeOfDay
    sessions = routine.plan?.sessions ?? []
    if sessions.isEmpty { sessions = [WorkoutSession(name: "Session 1")] }
    let first = sessions.first { $0.id == sessionId } ?? sessions[0]
    self.sessionId = first.id
    self.exerciseId = first.exercises.contains { $0.id == exerciseId } ? exerciseId : first.exercises.first?.id
    if first.exercises.isEmpty, first.name.hasPrefix("Session ") { selfNamed = [first.id] }
  }

  init(name: String, starter: WorkoutStarter = .pushPullLegs) {
    routineId = nil
    title = name
    schedule = .timesPerWeek(3)
    timeOfDay = .evening
    sessions = []
    sessionId = ""
    start(from: starter)
  }

  mutating func start(from starter: WorkoutStarter) {
    self.starter = starter
    sessions = starter.sessions()
    schedule = .timesPerWeek(starter == .upperLower ? 4 : 3)
    selfNamed = starter == .empty ? Set(sessions.map(\.id)) : []
    choose(session: sessions[0].id)
  }

  /// What would be stored; opening another session is not a change.
  func isSame(as other: GymPlanDraft) -> Bool {
    title.trimmingCharacters(in: .whitespacesAndNewlines) == other.title.trimmingCharacters(in: .whitespacesAndNewlines)
      && schedule == other.schedule && timeOfDay == other.timeOfDay && sessions == other.sessions
  }

  // MARK: Reading

  var index: Int { sessions.firstIndex { $0.id == sessionId } ?? 0 }
  var session: WorkoutSession { sessions[index] }
  var exercise: PlannedExercise? { session.exercises.first { $0.id == exerciseId } }

  func planned(_ key: WorkoutExerciseKey) -> PlannedExercise? { session.exercises.first { $0.key == key } }

  /// "Push, Pull, Legs, Upper, Lower, Core" without those taken.
  var suggestedNames: [String] { ["Push", "Pull", "Legs", "Upper", "Lower", "Core"].filter { name in !sessions.contains { $0.name == name } } }

  // MARK: Sessions

  mutating func choose(session id: String) {
    sessionId = id
    exerciseId = session.exercises.first?.id
  }

  mutating func addSession() {
    let names = sessions.map(\.name)
    let made = WorkoutSession(name: ((sessions.count + 1)...).lazy.map { "Session \($0)" }.first { !names.contains($0) } ?? "Session")
    sessions.append(made)
    selfNamed.insert(made.id)
    choose(session: made.id)
  }

  mutating func rename(_ name: String) {
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, trimmed != session.name else { return }
    let at = index
    sessions[at].name = GymPlan.freeName(Int(trimmed) == nil ? trimmed : "Session \(trimmed)", among: sessions.enumerated().filter { $0.offset != at }.map(\.element.name))
    selfNamed.remove(sessionId)
  }

  mutating func duplicateSession() {
    let at = index
    let copy = WorkoutSession(name: GymPlan.freeName(session.name, among: sessions.map(\.name)), exercises: session.exercises.map { exercise in
      var copy = exercise
      copy.id = UUID().uuidString
      return copy
    })
    sessions.insert(copy, at: at + 1)
    choose(session: copy.id)
  }

  mutating func removeSession() {
    guard sessions.count > 1 else { return }
    let at = index
    selfNamed.remove(sessionId)
    sessions.remove(at: at)
    choose(session: sessions[min(at, sessions.count - 1)].id)
  }

  mutating func moveSession(by step: Int) {
    let at = index, to = at + step
    guard sessions.indices.contains(to) else { return }
    sessions.swapAt(at, to)
  }

  // MARK: Exercises

  /// Adds an exercise, or takes it out when it is there already.
  mutating func toggle(_ picked: PickedExercise, weight: Double?) {
    let key = WorkoutExerciseKey(libraryId: picked.libraryId, name: picked.name)
    if let there = planned(key) { return remove(there.id) }
    let made = PlannedExercise(libraryId: picked.libraryId, name: picked.name, weight: weight)
    sessions[index].exercises.append(made)
    exerciseId = made.id
    nameItself()
  }

  mutating func swap(_ id: String, for picked: PickedExercise, weight: Double?) {
    guard let at = session.exercises.firstIndex(where: { $0.id == id }) else { return }
    sessions[index].exercises[at].libraryId = picked.libraryId
    sessions[index].exercises[at].name = picked.name
    sessions[index].exercises[at].weight = weight
    exerciseId = id
    nameItself()
  }

  mutating func remove(_ id: String) {
    guard let at = session.exercises.firstIndex(where: { $0.id == id }) else { return }
    sessions[index].exercises.remove(at: at)
    if exerciseId == id { exerciseId = session.exercises.isEmpty ? nil : session.exercises[min(at, session.exercises.count - 1)].id }
    nameItself()
  }

  /// Puts an exercise in another's place.
  mutating func move(_ id: String, to target: String) {
    guard id != target, let from = session.exercises.firstIndex(where: { $0.id == id }), let to = session.exercises.firstIndex(where: { $0.id == target }) else { return }
    let moved = sessions[index].exercises.remove(at: from)
    sessions[index].exercises.insert(moved, at: to)
  }

  mutating func move(_ id: String, toSession other: String) {
    guard other != sessionId, let to = sessions.firstIndex(where: { $0.id == other }), let exercise = session.exercises.first(where: { $0.id == id }) else { return }
    remove(id)
    sessions[to].exercises.append(exercise)
  }

  mutating func change(_ id: String, _ edit: (inout PlannedExercise) -> Void) {
    guard let at = session.exercises.firstIndex(where: { $0.id == id }) else { return }
    edit(&sessions[index].exercises[at])
  }

  private mutating func nameItself() {
    guard selfNamed.contains(sessionId) else { return }
    let at = index, others = sessions.enumerated().filter { $0.offset != at }.map(\.element.name)
    if let name = GymPlan.name(for: session.exercises) { sessions[at].name = GymPlan.freeName(name, among: others) }
  }
}
